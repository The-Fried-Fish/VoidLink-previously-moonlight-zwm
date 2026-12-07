import Foundation

/// Owns one app-scoped network. No VPN preferences, Network Extension or TUN FD.
/// Core work is serialized off the main thread; all client callbacks run on main.
final class EasyTierService {
    static let shared = EasyTierService()
    enum State {
        case stopped
        case starting
        /// Core running is distinct from a reachable target; inspect status.path(to:).
        case running(EasyTierStatus)
        case failed(String)
    }

    private let queue = DispatchQueue(label: "com.voidlink.easytier")
    private let core: EasyTierCore
    private var timer: DispatchSourceTimer?
    private var active = false
    private var observer: ((State) -> Void)?
    private var waiter: (target: String, deadline: DispatchTime, completion: (Result<EasyTierStatus, Error>) -> Void)?

    init(core: EasyTierCore = EasyTierBridge()) { self.core = core }

    /// Explicit start; starting twice requires stop first. Credentials stay in memory.
    /// Startup completion means core creation succeeded, not that a peer connected.
    func start(_ configuration: EasyTierConfiguration,
               onStateChange: @escaping (State) -> Void,
               completion: @escaping (Result<Void, Error>) -> Void) {
        queue.async { [self] in
            guard !active else {
                DispatchQueue.main.async { completion(.failure(EasyTierError.alreadyRunning)) }
                return
            }
            observer = onStateChange
            publish(.starting)
            do {
                try core.start(configuration)
                active = true
                let timer = DispatchSource.makeTimerSource(queue: queue)
                self.timer = timer
                timer.schedule(deadline: .now(), repeating: 1)
                timer.setEventHandler { [weak self] in self?.poll() }
                timer.resume()
                DispatchQueue.main.async { completion(.success(())) }
            } catch {
                publish(.failed(error.localizedDescription))
                observer = nil
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    /// Only a known route to the target completes this wait, never bootstrap connectivity.
    /// Callers still need to validate Sunshine, pairing and the negotiated media ports.
    func waitForPeer(_ virtualIPv4: String, timeout: TimeInterval = 20,
                     completion: @escaping (Result<EasyTierStatus, Error>) -> Void) {
        queue.async { [self] in
            guard active else {
                DispatchQueue.main.async { completion(.failure(EasyTierError.notRunning)) }
                return
            }
            guard timeout.isFinite, timeout > 0, timeout <= 300 else {
                DispatchQueue.main.async { completion(.failure(EasyTierError.invalidConfiguration("Timeout must be between 0 and 300 seconds."))) }
                return
            }
            finishWait(.failure(CancellationError()))
            waiter = (virtualIPv4, .now() + timeout, completion)
            poll()
        }
    }

    func stop(completion: (() -> Void)? = nil) {
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            core.stop()
            active = false
            finishWait(.failure(CancellationError()))
            publish(.stopped)
            observer = nil
            DispatchQueue.main.async { completion?() }
        }
    }

    private func poll() {
        guard active else { return }
        do {
            let status = try core.status()
            if status.phase == .failed {
                fail(EasyTierError.core(status.error ?? "EasyTier stopped unexpectedly."))
                return
            }
            if status.phase == .running { publish(.running(status)) }
            if let waiter {
                if status.path(to: waiter.target) != .unknown { finishWait(.success(status)) }
                else if DispatchTime.now() >= waiter.deadline { finishWait(.failure(EasyTierError.timedOut)) }
            }
        } catch { fail(error) }
    }

    private func fail(_ error: Error) {
        // Reporting an error must not destroy a live instance. Peer recovery is
        // owned by the core; stopping/replacing it requires an explicit action.
        finishWait(.failure(error))
        publish(.failed(error.localizedDescription))
    }

    private func publish(_ state: State) {
        guard let observer else { return }
        // FIFO main-queue delivery preserves stop/start ordering; no callbacks from Rust.
        DispatchQueue.main.async { observer(state) }
    }

    private func finishWait(_ result: Result<EasyTierStatus, Error>) {
        guard let waiter else { return }
        self.waiter = nil
        DispatchQueue.main.async { waiter.completion(result) }
    }

    deinit {
        timer?.cancel()
        let core = self.core
        queue.async { core.stop() }
        if let completion = waiter?.completion {
            DispatchQueue.main.async { completion(.failure(CancellationError())) }
        }
    }
}
