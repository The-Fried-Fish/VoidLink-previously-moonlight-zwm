import Foundation

@objc(VLDiscoveryProbeResult) @objcMembers
final class DiscoveryProbeResult: NSObject {
    let response: AnyObject
    let address: String
    let physical: Bool
    init(response: AnyObject, address: String, physical: Bool) {
        self.response = response; self.address = address; self.physical = physical
    }
}

/// One host discovery round. An ET response may publish immediately, while
/// physical requests keep their original timeout. A physical result always wins.
@objc(VLDiscoveryProbeRace) @objcMembers
final class DiscoveryProbeRace: NSObject {
    private struct Request { let physical: Bool; let cancel: () -> Void }
    private let condition = NSCondition()
    private var requests: [UUID: Request] = [:]
    private var physicalResult: DiscoveryProbeResult?
    private var overlayResult: DiscoveryProbeResult?
    private var physicalFinished = false
    private var overlayFinished = false
    private var physicalDelivered = false
    private var overlayDelivered = false
    private var cancelled = false

    @objc(canProbePhysical:)
    func canProbe(physical: Bool) -> Bool {
        condition.lock(); defer { condition.unlock() }
        return !cancelled && (physical || physicalResult == nil)
    }
    @objc(addCancellation:physical:)
    func addCancellation(_ cancel: @escaping () -> Void, physical: Bool) -> UUID? {
        condition.lock()
        let token: UUID?
        if !cancelled && (physical || physicalResult == nil) {
            token = UUID(); requests[token!] = Request(physical: physical, cancel: cancel)
        } else { token = nil }
        condition.unlock()
        if token == nil { cancel() }
        return token
    }
    func removeCancellation(_ token: UUID) {
        condition.lock(); requests.removeValue(forKey: token); condition.unlock()
    }
    @objc(submitResponse:address:physical:)
    func submit(response: AnyObject, address: String, physical: Bool) {
        var cancel: [() -> Void] = []
        condition.lock()
        if !cancelled && physicalResult == nil && (physical || overlayResult == nil) {
            let result = DiscoveryProbeResult(response: response, address: address, physical: physical)
            if physical {
                physicalResult = result
                let tokens = requests.filter { !$0.value.physical }.map(\.key)
                for token in tokens { if let request = requests.removeValue(forKey: token) { cancel.append(request.cancel) } }
            } else { overlayResult = result }
            condition.broadcast()
        }
        condition.unlock()
        // HttpManager cancellation may reenter the coordinator. Never call it locked.
        cancel.forEach { $0() }
    }
    @objc(finishPhysical:)
    func finish(physical: Bool) {
        condition.lock()
        if physical { physicalFinished = true } else { overlayFinished = true }
        condition.broadcast(); condition.unlock()
    }
    /// Consumed by the existing discovery worker, which serializes host updates.
    func nextResult() -> DiscoveryProbeResult? {
        condition.lock(); defer { condition.unlock() }
        while !cancelled {
            if let result = physicalResult, !physicalDelivered {
                physicalDelivered = true; return result
            }
            if let result = overlayResult, !overlayDelivered, physicalResult == nil {
                overlayDelivered = true; return result
            }
            if physicalFinished && overlayFinished { return nil }
            condition.wait()
        }
        return nil
    }
    func cancel() {
        condition.lock()
        cancelled = true
        let pending = Array(requests.values); requests.removeAll()
        condition.broadcast(); condition.unlock()
        pending.forEach { $0.cancel() }
    }
}

/// Shared gate for the independent ET node scanner and known-host workers.
/// Pausing probes does not stop the overlay, NAT keepalives or media forwarding.
@objc(VLDiscoveryProbeGate) @objcMembers
final class DiscoveryProbeGate: NSObject {
    private struct Request { let uuid: String?; let cancel: () -> Void }
    private let lock = NSLock()
    private var active = false
    private var physicalHosts = Set<String>()
    private var pausedHosts = Set<String>()
    private var requests: [UUID: Request] = [:]
    private func allowed(_ uuid: String?) -> Bool {
        active && (uuid?.isEmpty != false || (!physicalHosts.contains(uuid!) && !pausedHosts.contains(uuid!)))
    }
    private func removeBlocked() -> [Request] {
        let tokens = requests.filter { !allowed($0.value.uuid) }.map(\.key)
        return tokens.compactMap { requests.removeValue(forKey: $0) }
    }
    @objc(setDiscoveryActive:)
    func setDiscoveryActive(_ active: Bool) {
        lock.lock(); self.active = active
        let pending = removeBlocked(); lock.unlock()
        pending.forEach { $0.cancel() }
    }
    func cancelProbesForResume() {
        lock.lock()
        let pending = Array(requests.values)
        requests.removeAll()
        lock.unlock()
        pending.forEach { $0.cancel() }
    }
    @objc(setPhysicalOnline:hostUUID:)
    func setPhysicalOnline(_ online: Bool, hostUUID: String?) {
        guard let key = hostUUID?.lowercased(), !key.isEmpty else { return }
        lock.lock()
        if online { physicalHosts.insert(key) } else { physicalHosts.remove(key) }
        let pending = removeBlocked(); lock.unlock()
        pending.forEach { $0.cancel() }
    }
    @objc(setPaused:hostUUID:)
    func setPaused(_ paused: Bool, hostUUID: String?) {
        guard let key = hostUUID?.lowercased(), !key.isEmpty else { return }
        lock.lock()
        if paused { pausedHosts.insert(key) } else { pausedHosts.remove(key) }
        let pending = removeBlocked(); lock.unlock()
        pending.forEach { $0.cancel() }
    }
    @objc(isPhysicalOnlineForHostUUID:)
    func isPhysicalOnline(hostUUID: String?) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return hostUUID.map { physicalHosts.contains($0.lowercased()) } ?? false
    }
    @objc(shouldProbeHostUUID:)
    func shouldProbe(hostUUID: String?) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return allowed(hostUUID?.lowercased())
    }
    @objc(beginProbeForHostUUID:cancellation:)
    func beginProbe(hostUUID: String?, cancellation: @escaping () -> Void) -> UUID? {
        lock.lock()
        let key = hostUUID?.lowercased()
        let token: UUID?
        if allowed(key) {
            token = UUID(); requests[token!] = Request(uuid: key, cancel: cancellation)
        } else { token = nil }
        lock.unlock()
        if token == nil { cancellation() }
        return token
    }
    @discardableResult
    func finishProbe(_ token: UUID) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let request = requests.removeValue(forKey: token) else { return false }
        return allowed(request.uuid)
    }
}

/// Admission is shared by discovery, pairing and the complete stream lifetime.
/// Its lock also serializes the final recovery decision against a new activity.
final class EasyTierRecoveryGate {
    private let lock = NSLock()
    private var enabled = false
    private var blocks = Set<String>()
    private var labels: [String: String] = [:]
    private var idleSince: TimeInterval?
    private let idleGrace: TimeInterval = 10

    func setEnabled(_ enabled: Bool, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        lock.lock(); defer { lock.unlock() }
        if self.enabled != enabled {
            self.enabled = enabled
            idleSince = enabled && blocks.isEmpty ? now : nil
        }
    }
    func setBlocked(_ blocked: Bool, key: String, reason: String? = nil, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        lock.lock(); defer { lock.unlock() }
        if blocked { blocks.insert(key); labels[key] = reason ?? key; idleSince = nil }
        else {
            labels.removeValue(forKey: key)
            if blocks.remove(key) != nil && blocks.isEmpty && enabled { idleSince = now }
        }
    }
    func blockingReason(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> String {
        lock.lock(); defer { lock.unlock() }
        if !enabled { return "discovery_stopped" }
        if !blocks.isEmpty { return "critical_activity:" + labels.values.sorted().joined(separator: ",") }
        if let idleSince, now - idleSince >= idleGrace { return "idle" }
        return "idle_grace"
    }
    @discardableResult
    func performIfIdle(now: TimeInterval = ProcessInfo.processInfo.systemUptime, _ action: () -> Void) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard enabled, blocks.isEmpty, let idleSince, now - idleSince >= idleGrace else { return false }
        action()
        return true
    }
}

/// Per-network recovery budget survives replacing a runtime. Only an explicit
/// configuration/enable action resets the three-attempt budget.
struct EasyTierRecoveryPolicy {
    enum Fault: String { case failed, invalidHandle, unresponsive }
    private(set) var attempts = 0
    private(set) var awaitingStart = false
    private(set) var fault: Fault?
    private var firstFailure: TimeInterval?
    private var failures = 0
    private var lastTraffic: TimeInterval
    private var due: TimeInterval?
    var exhausted: Bool { attempts >= 3 && fault != nil }

    init(now: TimeInterval = ProcessInfo.processInfo.systemUptime) { lastTraffic = now }
    mutating func recordHealthy() {
        fault = nil; firstFailure = nil; failures = 0; due = nil
    }
    mutating func cancelPending() { recordHealthy() }
    mutating func recordTraffic(now: TimeInterval) {
        lastTraffic = now
        if fault == .unresponsive { recordHealthy() }
    }
    mutating func recordFault(_ fault: Fault, now: TimeInterval) {
        if self.fault != fault {
            self.fault = fault; firstFailure = now; failures = 0; due = nil
        }
        failures += 1
        guard due == nil, attempts < 3 else { return }
        let confirmed: Bool
        switch fault {
        case .failed: confirmed = failures >= 2
        case .invalidHandle: confirmed = true
        case .unresponsive:
            confirmed = failures >= 6 && now - (firstFailure ?? now) >= 60 && now - lastTraffic >= 60
        }
        if confirmed { due = now + [15.0, 30.0, 60.0][attempts] }
    }
    mutating func commitRestart(now: TimeInterval) -> Bool {
        guard !awaitingStart, attempts < 3, let due, now >= due else { return false }
        if fault == .unresponsive && now - lastTraffic < 60 { return false }
        attempts += 1; awaitingStart = true
        recordHealthy()
        return true
    }
    func decisionReason(now: TimeInterval) -> String {
        if exhausted { return "budget_exhausted" }
        if awaitingStart { return "awaiting_shutdown_or_start" }
        guard fault != nil else { return "no_fault" }
        guard let due else { return "confirming_fault" }
        return now < due ? "backoff" : "ready"
    }
    func diagnosticDetails(now: TimeInterval) -> String {
        "fault=\(fault?.rawValue ?? "none") failures=\(failures) fault_age_s=\(Int(now - (firstFailure ?? now))) traffic_silence_s=\(Int(now - lastTraffic)) due_in_s=\(due.map { max(0, Int($0 - now)) } ?? -1) attempts=\(attempts) awaiting_start=\(awaitingStart)"
    }
    mutating func didStart() { awaitingStart = false }
}
