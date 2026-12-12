#if canImport(UIKit) && !os(tvOS)
import Foundation
import UIKit
import Security

struct EasyTierNetworkProfile: Codable {
    let id: String
    var configuration: EasyTierConfiguration
    var enabled: Bool
    var name: String? = nil
    var fileName: String? = nil
    var displayName: String { "\(configuration.networkName) [\(fileName ?? LocalizationHelper.localizedString(forKey: "未记录文件名"))]" }

    init(configuration: EasyTierConfiguration, name: String? = nil, fileName: String? = nil) {
        // Saved configurations are independent, even within the same ET network.
        id = UUID().uuidString
        self.configuration = configuration
        self.name = name
        self.fileName = fileName
        enabled = true
    }
}

/// One runtime per private network. HTTP endpoints and negotiated media ports
/// are owned by the runtime, never stored as physical host addresses.
@objc(EasyTierNetworkManager) final class EasyTierNetworkManager: NSObject {
    @objc static let shared = EasyTierNetworkManager()
    @objc static let changedNotification = "EasyTierNetworksChanged"
    @objc let discoveryProbeGate = DiscoveryProbeGate()

    private final class Runtime {
        let core = EasyTierBridge()
        var forwards: [EasyTierPortForward] = []
        var running = false
        var startAttempted = false
        var failed = false
        var ready = false
        var hasPeers = false
        var reconnecting = false
        var status = LocalizationHelper.localizedString(forKey: "正在连接")
        // var lastNativeSequence: UInt64 = 0
        var statusTimeouts = 0
        // var lastSample: TimeInterval = 0
        // var recoveryLogSignature = ""
        // var lastRecoveryLog: TimeInterval = 0
    }
    private final class Endpoint {
        let profileID: String
        let ipv4: String
        let peerID: UInt32
        let http: UInt16
        var https: UInt16
        var remoteHTTPS: UInt16 = 0
        var uuid: String?
        var available = true
        var path = EasyTierStatus.Path.unknown
        var directTransport: String?
        var probing = false
        var hasAttemptedProbe = false
        var lastVerifiedUptime: TimeInterval = 0
        // Probe spacing is elapsed time; avoid wall-clock changes and Date operator back-deployment.
        var nextProbeUptime: TimeInterval = 0
        var media: [String: UInt16] = [:]
        var address: String { "127.0.0.1:\(http)" }
        init(profileID: String, ipv4: String, peerID: UInt32, http: UInt16, https: UInt16) {
            self.profileID = profileID; self.ipv4 = ipv4; self.peerID = peerID
            self.http = http; self.https = https
        }
    }

    private let queue = DispatchQueue(label: "com.voidlink.easytier.networks")
    private let queueKey = DispatchSpecificKey<Bool>()
    private let shutdownQueue = DispatchQueue(label: "com.voidlink.easytier.shutdown", attributes: .concurrent)
    private var stoppingNetworks = Set<String>()
    private let recoveryGate = EasyTierRecoveryGate()
    private var recoveryPolicies: [String: EasyTierRecoveryPolicy] = [:]
    private let probes = OperationQueue()
    private var timer: DispatchSourceTimer?
    private struct ResumeCheck {
        let hosts: Set<String>
        let started: TimeInterval
        var failures: [String: Int] = [:]
        var lastHealthyUptime: TimeInterval = 0
        var discoveryReports: [String: (success: Bool, time: TimeInterval)] = [:]
        var nextLog: TimeInterval = 0
        var restarted = false
    }
    private var resumeChecks: [String: ResumeCheck] = [:]
    private var sleepingHosts: [String: Set<String>] = [:]
    private var slept = false
    private var probeEpoch = UUID()
    private var lifecycleObservers: [NSObjectProtocol] = []

    private var profiles: [EasyTierNetworkProfile] = []
    private var runtimes: [String: Runtime] = [:]
    private var endpoints: [String: Endpoint] = [:]
    private var knownVirtualIPsByHost: [String: String] = [:]
    private struct RegistryEntry { let https: UInt16; let uuid: String?; let available: Bool; let path: EasyTierStatus.Path; let directTransport: String?; let virtualIP: String }
    private let registryLock = NSLock()
    private var registry: [String: RegistryEntry] = [:]
    private var retiredAddresses = Set<String>()
    private var rowsSnapshot: [(id: String, name: String, enabled: Bool, status: String)] = []
    private var discoveryTitleSnapshot: String?
    private var discoveryTitleSession = ""
    private var discoverySummaryUntilUptime: TimeInterval?
    // private var lastPoll: TimeInterval = 0
    private var nextPort: UInt16 = 21000
    private weak var discovery: DiscoveryManager?
    private var loaded = false
    private var storageError: String?
    private var suppressedHosts = Set<String>()
    private static let keychainService = "com.voidlink.easytier.networks"

    private static var clientHostname: String {
        let defaults = UserDefaults.standard
        let key = "com.voidlink.easytier.hostnameSuffix"
        var suffix = defaults.integer(forKey: key)
        if !(100...999).contains(suffix) {
            suffix = Int.random(in: 100...999)
            defaults.set(suffix, forKey: key)
        }
        let device = PublicUtils.hardwareModelName.components(separatedBy: .whitespacesAndNewlines).joined()
        return "voidlink-\(device)-\(suffix)"
    }
    private override init() {
        super.init()
        queue.setSpecific(key: queueKey, value: true)
        probes.maxConcurrentOperationCount = 4
        probes.qualityOfService = .utility
        lifecycleObservers.append(NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.queue.async { self?.prepareForSleep() }
        })
        lifecycleObservers.append(NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.queue.async { self?.checkAfterSleep() }
        })
    }
    private func prepareForSleep() {
        let now = ProcessInfo.processInfo.systemUptime
        slept = true
        sleepingHosts.removeAll()
        resumeChecks.removeAll()
        for endpoint in endpoints.values where endpoint.available && endpoint.lastVerifiedUptime > 0 && now - endpoint.lastVerifiedUptime < 60 {
            guard let uuid = endpoint.uuid?.lowercased(), !discoveryProbeGate.isPhysicalOnline(hostUUID: uuid) else { continue }
            sleepingHosts[endpoint.profileID, default: []].insert(uuid)
        }
        // etResumeLog("BACKGROUND", "networks=\(sleepingHosts.count) hosts=\(sleepingHosts.values.reduce(0) { $0 + $1.count })")
    }
    private func checkAfterSleep() {
        guard slept else { return }
        slept = false
        probeEpoch = UUID()
        discoveryProbeGate.cancelProbesForResume()
        probes.cancelAllOperations()
        let now = ProcessInfo.processInfo.systemUptime
        for (id, hosts) in sleepingHosts {
            resumeChecks[id] = ResumeCheck(hosts: hosts, started: now)
        }
        sleepingHosts.removeAll()
        for endpoint in endpoints.values { endpoint.probing = false; endpoint.nextProbeUptime = 0 }
        // etResumeLog("FOREGROUND", "checks=\(resumeChecks.count)")
        poll()
    }
    private func recordResumeProbe(_ endpoint: Endpoint, success: Bool, status: Int, elapsedMS: Int) {
        if success { endpoint.lastVerifiedUptime = ProcessInfo.processInfo.systemUptime }
        guard let uuid = endpoint.uuid?.lowercased(), var check = resumeChecks[endpoint.profileID], check.hosts.contains(uuid) else { return }
        if success {
            // etResumeLog("VERIFIED", "network=\(endpoint.profileID) ip=\(endpoint.ipv4) path=\(endpoint.path.rawValue) http=\(status) ms=\(elapsedMS)")
            check.failures[uuid] = 0
            check.lastHealthyUptime = ProcessInfo.processInfo.systemUptime
            resumeChecks[endpoint.profileID] = check
        } else {
            check.failures[uuid, default: 0] += 1
            let count = check.failures[uuid]!
            if count == 1 || count % 5 == 0 {
                // etResumeLog("PROBE_FAILED", "network=\(endpoint.profileID) ip=\(endpoint.ipv4) local_port=\(endpoint.http) path=\(endpoint.path.rawValue) http=\(status) ms=\(elapsedMS) count=\(count)")
            }
            resumeChecks[endpoint.profileID] = check
        }
    }
    @objc(reportDiscoveryProbeForAddress:success:status:scheme:elapsedMS:)
    func reportDiscoveryProbe(forAddress address: String, success: Bool, status: Int, scheme: String, elapsedMS: Int) {
        queue.async {
            guard let endpoint = self.endpoints.values.first(where: { $0.address == address }),
                  let uuid = endpoint.uuid?.lowercased(), var check = self.resumeChecks[endpoint.profileID],
                  check.hosts.contains(uuid) else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let previous = check.discoveryReports[uuid]
            if success {
                endpoint.lastVerifiedUptime = now
                check.lastHealthyUptime = now
                check.failures[uuid] = 0
            }
            if previous == nil || previous?.success != success || now - (previous?.time ?? 0) >= 10 {
                // etResumeLog("DISCOVERY_PROBE", "network=\(endpoint.profileID) ip=\(endpoint.ipv4) success=\(success) scheme=\(scheme) http=\(status) ms=\(elapsedMS) path=\(endpoint.path.rawValue) https_port=\(endpoint.https)")
                check.discoveryReports[uuid] = (success, now)
            }
            self.resumeChecks[endpoint.profileID] = check
        }
    }
    private func considerResumeRecovery(_ id: String, runtime: Runtime) {
        guard !slept, runtimes[id] === runtime, var check = resumeChecks[id] else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // A physical route already working is sufficient; never disrupt it.
        if check.hosts.contains(where: { discoveryProbeGate.isPhysicalOnline(hostUUID: $0) }) {
            resumeChecks.removeValue(forKey: id)
            // etResumeLog("PHYSICAL_AVAILABLE", "network=\(id)")
            return
        }
        let targets = endpoints.values.filter { $0.profileID == id && $0.uuid.map { check.hosts.contains($0.lowercased()) } == true }
        let reachable = targets.filter { $0.available }
        let allFailed = check.hosts.allSatisfy { (check.failures[$0] ?? 0) >= 6 }
        // If other peers work but the host route is gone, treat it as a remote
        // offline host, not evidence that this instance requires a restart.
        let suspect = !runtime.hasPeers || (!reachable.isEmpty && allFailed)
        if now >= check.nextLog {
            check.nextLog = now + 10
            resumeChecks[id] = check
            // etResumeLog("CHECK", "network=\(id) age_s=\(Int(now-check.started)) silence_s=\(Int(now - max(check.started, check.lastHealthyUptime))) peers=\(runtime.hasPeers) targets=\(targets.count) reachable=\(reachable.count) all_failed=\(allFailed) suspect=\(suspect) gate=\(recoveryGate.blockingReason())")
        }
        if now - check.started >= 180 {
            resumeChecks.removeValue(forKey: id)
            // etResumeLog("EXPIRED", "network=\(id)")
            return
        }
        guard !check.restarted, now - max(check.started, check.lastHealthyUptime) >= 60, suspect, !stoppingNetworks.contains(id) else { return }
        recoveryGate.performIfIdle {
            // Continue observing the result, but never restart twice within
            // the same foreground check.
            check.restarted = true
            resumeChecks[id] = check
            // etResumeLog("RESTART", "network=\(id) reason=\(runtime.hasPeers ? "forwarding_unverified" : "no_peers")")
            stop(id, preserveRecovery: true)
            let replacement = Runtime()
            replacement.reconnecting = true
            runtimes[id] = replacement
        }
    }
    private func sync<T>(_ work: () -> T) -> T {
        DispatchQueue.getSpecific(key: queueKey) == true ? work() : queue.sync(execute: work)
    }
    private func publishRegistry() {
        let current = Dictionary(uniqueKeysWithValues: endpoints.values.map {
            ($0.address, RegistryEntry(https: $0.https, uuid: $0.uuid, available: $0.available, path: $0.path, directTransport: $0.directTransport, virtualIP: $0.ipv4))
        })
        registryLock.lock()
        retiredAddresses.formUnion(registry.keys)
        registry = current
        registryLock.unlock()
    }
    private func notify() {
        let rows = profiles.map { ($0.id, $0.displayName, $0.enabled,
            stoppingNetworks.contains($0.id) ? ($0.enabled ? LocalizationHelper.localizedString(forKey: "等待重新连接…") : LocalizationHelper.localizedString(forKey: "正在停用…")) :
                (runtimes[$0.id]?.status ?? ($0.enabled ? LocalizationHelper.localizedString(forKey: "等待连接") : LocalizationHelper.localizedString(forKey: "已停用")))) }
        let enabled = profiles.filter { $0.enabled }
        let retrying = enabled.filter {
            runtimes[$0.id]?.reconnecting == true
        }.count
        let connected = enabled.filter { runtimes[$0.id]?.hasPeers == true }.count
        let found = Set(endpoints.values.filter { $0.available }.compactMap {
            guard let uuid = $0.uuid?.lowercased(), !suppressedHosts.contains(uuid) else { return nil as String? }
            return uuid
        }).count
        // A completed summary lasts two seconds. Routine polls never restart
        // it; configuration changes or an actual retry begin a new cycle.
        let session = enabled.map(\.id).sorted().joined(separator: ":")
        if session != discoveryTitleSession {
            discoveryTitleSession = session
            discoverySummaryUntilUptime = nil
        }
        let title: String?
        if enabled.isEmpty { title = nil }
        else if enabled.contains(where: { runtimes[$0.id]?.failed == true }) {
            let exhausted = enabled.contains { recoveryPolicies[$0.id]?.exhausted == true }
            title = LocalizationHelper.localizedString(forKey: exhausted ?
                "ET error — disable and enable the network" : "ET error — waiting for idle recovery...")
        }
        else if retrying > 0 {
            discoverySummaryUntilUptime = nil
            title = LocalizationHelper.localizedString(forKey: retrying == enabled.count ?
                "ET reconnecting..." : "Some ET networks reconnecting...")
        }
        else if let until = discoverySummaryUntilUptime {
            title = ProcessInfo.processInfo.systemUptime < until ? LocalizationHelper.localizedString(forKey: "ET found %d hosts", found) : nil
        }
        else if found > 0 {
            discoverySummaryUntilUptime = ProcessInfo.processInfo.systemUptime + 2
            title = LocalizationHelper.localizedString(forKey: "ET found %d hosts", found)
            queue.asyncAfter(deadline: .now() + 2) { [weak self] in self?.notify() }
        }
        else if connected == 0 { title = LocalizationHelper.localizedString(forKey: "Connecting to ET networks...") }
        else if connected < enabled.count { title = LocalizationHelper.localizedString(forKey: "Connecting remaining ET networks...") }
        else { title = LocalizationHelper.localizedString(forKey: "Searching LAN & ET hosts...") }
        registryLock.lock(); rowsSnapshot = rows; discoveryTitleSnapshot = title; registryLock.unlock()
        DispatchQueue.main.async { NotificationCenter.default.post(name: Notification.Name(Self.changedNotification), object: nil) }
    }
    /// Cached aggregate state; the title never blocks on the ET runtime queue.
    @objc var discoveryTitle: String? {
        registryLock.lock(); defer { registryLock.unlock() }
        return discoveryTitleSnapshot
    }
    private func load() {
        guard #available(iOS 15.0, *) else { return }
        guard !loaded else { return }
        loaded = true
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService, kSecAttrAccount as String: "profiles",
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        let code = SecItemCopyMatching(query as CFDictionary, &result)
        if code == errSecSuccess, let data = result as? Data {
            do { profiles = try JSONDecoder().decode([EasyTierNetworkProfile].self, from: data) }
            catch { storageError = LocalizationHelper.localizedString(forKey: "无法读取已保存的ET 网络配置") }
        } else if code != errSecItemNotFound { storageError = LocalizationHelper.localizedString(forKey: "无法读取钥匙串配置（%d）", code) }
        guard storageError == nil else { return }
        var needsSave = false
        // Migrate client hostnames and legacy multi-enabled lists without losing entries.
        let hostname = Self.clientHostname
        let selected = profiles.last(where: { $0.enabled })?.id
        for index in profiles.indices {
            if profiles[index].configuration.hostname != hostname {
                profiles[index].configuration.hostname = hostname; needsSave = true
            }
            let enabled = profiles[index].id == selected
            if profiles[index].enabled != enabled {
                profiles[index].enabled = enabled; needsSave = true
            }
        }
        if needsSave {
            do { try save() } catch { storageError = LocalizationHelper.localizedString(forKey: "无法保存ET 网络配置") }
        }
    }
    private func save() throws {
        let data = try JSONEncoder().encode(profiles)
        let key: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keychainService, kSecAttrAccount as String: "profiles"]
        var code = SecItemUpdate(key as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if code == errSecItemNotFound {
            var item = key
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            code = SecItemAdd(item as CFDictionary, nil)
        }
        guard code == errSecSuccess else { throw EasyTierError.core(LocalizationHelper.localizedString(forKey: "无法保存ET 网络配置（%d）", code)) }
    }

    @objc(attachDiscovery:) func attachDiscovery(_ manager: DiscoveryManager) {
        guard #available(iOS 15.0, *) else { return }
        queue.async {
            self.discovery = manager
            self.load()
            // for profile in self.profiles { EasyTierStabilityLog.shared.registerSecret(profile.configuration.networkSecret) }
            /* Diagnostics disabled: easyTierLog("[ETDiscovery] event=ATTACHED") */
            guard self.timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now(), repeating: 1)
            timer.setEventHandler { [weak self] in self?.poll() }
            self.timer = timer; timer.resume()
        }
    }

    @objc(setDiscoveryActive:)
    func setDiscoveryActive(_ active: Bool) {
        /* Diagnostics disabled: easyTierLog("[ETDiscovery] event=DISCOVERY_ACTIVE active=%@", active ? "true" : "false") */
        recoveryGate.setEnabled(active)
        if !active { cancelPendingRecoveries() }
        discoveryProbeGate.setDiscoveryActive(active)
        if active { wakeProbes(hostUUID: nil) }
    }
    @objc(setDiscoveryPaused:forHostUUID:)
    func setDiscoveryPaused(_ paused: Bool, forHostUUID uuid: String?) {
        if let uuid { recoveryGate.setBlocked(paused, key: "host:" + uuid.lowercased()) }
        if paused { cancelPendingRecoveries() }
        discoveryProbeGate.setPaused(paused, hostUUID: uuid)
        if !paused { wakeProbes(hostUUID: uuid) }
    }
    @objc(setPhysicalOnline:forHostUUID:)
    func setPhysicalOnline(_ online: Bool, forHostUUID uuid: String?) {
        let wasOnline = discoveryProbeGate.isPhysicalOnline(hostUUID: uuid)
        discoveryProbeGate.setPhysicalOnline(online, hostUUID: uuid)
        if wasOnline != online {
            /* Diagnostics disabled: easyTierLog("[ETDiscovery] event=%@ uuid=%@", online ? "PHYSICAL_ONLY" : "PARALLEL_PROBE", uuid ?? "unknown") */
        }
        if !online { wakeProbes(hostUUID: uuid) }
    }
    @objc(beginCriticalActivity:)
    func beginCriticalActivity(_ reason: String) -> UUID {
        let token = UUID()
        recoveryGate.setBlocked(true, key: token.uuidString, reason: reason)
        cancelPendingRecoveries()
        /* Diagnostics disabled: easyTierLog("[ETRecovery] event=ACTIVITY_BEGIN activity_id=%@ reason=%@", token.uuidString, reason) */
        return token
    }
    @objc(endCriticalActivity:)
    func endCriticalActivity(_ token: UUID?) {
        guard let token else { return }
        recoveryGate.setBlocked(false, key: token.uuidString)
        /* Diagnostics disabled: easyTierLog("[ETRecovery] event=ACTIVITY_END activity_id=%@ remaining=%@", token.uuidString, recoveryGate.blockingReason()) */
    }
    private func cancelPendingRecoveries() {
        queue.async {
            for id in Array(self.recoveryPolicies.keys) {
                if self.recoveryPolicies[id]?.fault != nil {
                    /* Diagnostics disabled: easyTierLog("[ETRecovery] event=PENDING_CANCELLED network_id=%@ reason=critical_activity_or_discovery_stop", id) */
                }
                self.recoveryPolicies[id]?.cancelPending()
            }
        }
    }
    private func recordRecoveryFault(_ fault: EasyTierRecoveryPolicy.Fault, id: String) {
        var policy = recoveryPolicies[id] ?? EasyTierRecoveryPolicy()
        policy.recordFault(fault, now: ProcessInfo.processInfo.systemUptime)
        recoveryPolicies[id] = policy
    }
    private func considerRecovery(_ id: String, runtime: Runtime) {
        guard runtimes[id] === runtime, profiles.contains(where: { $0.id == id && $0.enabled }),
              var policy = recoveryPolicies[id] else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard policy.fault != nil || policy.awaitingStart else {
            // if !runtime.recoveryLogSignature.isEmpty { /* Diagnostics disabled: easyTierLog("[ETRecovery] event=RESOLVED network_id=%@", id) */ }
            // runtime.recoveryLogSignature = ""
            return
        }
        let gateReason = recoveryGate.blockingReason(now: now)
        let reason = policy.exhausted ? "budget_exhausted" :
            stoppingNetworks.contains(id) ? "shutdown_in_progress" :
            endpoints.values.contains(where: { $0.profileID == id && $0.probing }) ? "service_probe_in_flight" :
            gateReason != "idle" ? gateReason : policy.decisionReason(now: now)
        // let signature = "\(reason)|\(policy.fault?.rawValue ?? "none")|\(policy.attempts)"
        // if signature != runtime.recoveryLogSignature || now - runtime.lastRecoveryLog >= 10 {
            // /* Diagnostics disabled: easyTierLog("[ETRecovery] event=DECISION network_id=%@ reason=%@ %@", id, reason, policy.diagnosticDetails(now: now)) */
            // runtime.recoveryLogSignature = signature; runtime.lastRecoveryLog = now
        // }
        if policy.exhausted { runtime.status = LocalizationHelper.localizedString(forKey: "自动恢复次数已达上限，请停用后重新启用"); return }
        guard reason == "ready" else { return }
        recoveryGate.performIfIdle {
            // let fault = policy.fault?.rawValue ?? "unknown"
            guard policy.commitRestart(now: ProcessInfo.processInfo.systemUptime) else { return }
            recoveryPolicies[id] = policy
            // etResumeLog("POLICY_RESTART", "network=\(id) \(policy.diagnosticDetails(now: now))")
            /* Diagnostics disabled: easyTierLog("[ETRecovery] event=RESTART reason=%@ attempt=%d network_id=%@", fault, policy.attempts, id) */
            stop(id, preserveRecovery: true)
        }
    }
    private func wakeProbes(hostUUID: String?) {
        queue.async {
            for endpoint in self.endpoints.values where hostUUID == nil || endpoint.uuid?.caseInsensitiveCompare(hostUUID!) == .orderedSame {
                endpoint.nextProbeUptime = 0
            }
        }
    }

    func networkRows() -> [(id: String, name: String, enabled: Bool, status: String)] {
        registryLock.lock(); defer { registryLock.unlock() }
        return rowsSnapshot
    }
    func importNetwork(toml: String, fileName: String?, completion: @escaping (String?) -> Void) {
        guard #available(iOS 15.0, *) else {
            DispatchQueue.main.async { completion("ET requires iOS 15 or later.") }
            return
        }
        queue.async {
            self.load()
            do {
                if let error = self.storageError { throw EasyTierError.core(error) }
                var config = try EasyTierBridge.importConfiguration(toml)
                config.diagnosticLogging = false
                config.hostname = Self.clientHostname
                // EasyTierStabilityLog.shared.registerSecret(config.networkSecret)
                let profile = EasyTierNetworkProfile(configuration: config, fileName: fileName ?? "手动输入.toml")
                let old = self.profiles
                for index in self.profiles.indices { self.profiles[index].enabled = false }
                self.profiles.append(profile)
                do { try self.save() } catch { self.profiles = old; throw error }
                self.stopUnselectedNetworks()
                self.poll(); self.notify()
                DispatchQueue.main.async { completion(nil) }
            } catch { DispatchQueue.main.async { completion(error.localizedDescription) } }
        }
    }
    func setEnabled(_ enabled: Bool, id: String, completion: @escaping (String?) -> Void) {
        guard #available(iOS 15.0, *) else {
            DispatchQueue.main.async { completion("ET requires iOS 15 or later.") }
            return
        }
        queue.async {
            self.load()
            guard let index = self.profiles.firstIndex(where: { $0.id == id }) else {
                DispatchQueue.main.async { completion(LocalizationHelper.localizedString(forKey: "网络已不存在，请刷新后重试")) }
                return
            }
            let old = self.profiles
            if enabled {
                for position in self.profiles.indices { self.profiles[position].enabled = position == index }
            } else { self.profiles[index].enabled = false }
            do {
                try self.save()
                self.stopUnselectedNetworks()
                // Publish the persisted choice before any core startup/status work.
                self.notify()
                /* Diagnostics disabled: easyTierLog("[ETDiscovery] event=NETWORK_ENABLED enabled=%@", enabled ? "true" : "false") */
                DispatchQueue.main.async { completion(nil) }
                if enabled { self.poll() }
            } catch {
                self.profiles = old; self.notify()
                /* Diagnostics disabled: easyTierLog("[ETDiscovery] event=NETWORK_SAVE_FAILED") */
                DispatchQueue.main.async { completion(error.localizedDescription) }
            }
        }
    }
    func removeNetwork(_ id: String, completion: @escaping (String?) -> Void) {
        queue.async {
            let old = self.profiles; self.profiles.removeAll { $0.id == id }
            do {
                try self.save(); self.stop(id); self.notify()
                DispatchQueue.main.async { completion(nil) }
            } catch { self.profiles = old; DispatchQueue.main.async { completion(error.localizedDescription) } }
        }
    }
    private func stopUnselectedNetworks() {
        let selected = Set(profiles.filter(\.enabled).map(\.id))
        for id in Array(runtimes.keys) where !selected.contains(id) { stop(id) }
    }
    private func stop(_ id: String, preserveRecovery: Bool = false) {
        if !preserveRecovery { recoveryPolicies.removeValue(forKey: id) }
        let runtime = runtimes.removeValue(forKey: id)
        endpoints = endpoints.filter { $0.value.profileID != id }
        publishRegistry()
        guard let runtime else { return }
        stoppingNetworks.insert(id)
        // Detached runtimes have no remaining callers. Shutdown may join native
        // threads; it must not block another network or publishing the new state.
        shutdownQueue.async {
            // let began = ProcessInfo.processInfo.systemUptime
            /* Diagnostics disabled: easyTierLog("[ETDiscovery] event=NETWORK_STOP_BEGIN network_id=%@ automatic=%@", id, preserveRecovery ? "true" : "false") */
            runtime.core.stop()
            // etResumeLog("CORE_STOPPED", "network=\(id)")
            /* Diagnostics disabled: easyTierLog("[ETDiscovery] event=NETWORK_STOP_END network_id=%@ elapsed_ms=%.1f", id, (ProcessInfo.processInfo.systemUptime - began) * 1000) */
            self.queue.async {
                self.stoppingNetworks.remove(id)
                self.notify()
                if self.profiles.contains(where: { $0.enabled }) { self.poll() }
            }
        }
    }
    private func allocate(_ runtime: Runtime, ip: String, remote: UInt16, tcp: Bool) throws -> UInt16 {
        guard remote > 0 else { throw EasyTierError.invalidConfiguration("Invalid remote port") }
        for _ in 0..<32 {
            if nextPort >= 60000 { nextPort = 21000 }
            let local = nextPort; nextPort += 1
            let rule = EasyTierPortForward(proto: tcp ? .tcp : .udp, localPort: local, remoteIPv4: ip, remotePort: remote)
            do {
                try runtime.core.setForwards(runtime.forwards + [rule])
                runtime.forwards.append(rule)
                return local
            } catch {
                // Restore the last committed configuration after a bind failure.
                try? runtime.core.setForwards(runtime.forwards)
            }
        }
        throw EasyTierError.core(LocalizationHelper.localizedString(forKey: "没有可用的本地转发端口"))
    }

    private func refreshKnownVirtualIPs() {
        var addresses: [String: String] = [:]
        for host in DataManager().getHosts() {
            if let ip = host.virtualIP, !ip.isEmpty {
                addresses[host.uuid.lowercased()] = ip
            }
        }
        knownVirtualIPsByHost = addresses
    }
    private func poll() {
        guard #available(iOS 15.0, *) else { return }
        // Finish releasing old listeners before starting a newly selected profile.
        guard stoppingNetworks.isEmpty else { notify(); return }
        // let now = ProcessInfo.processInfo.systemUptime
        // let pollGap = lastPoll > 0 ? now - lastPoll : 0
        // lastPoll = now
        // if pollGap > 4 { /* Diagnostics disabled: easyTierLog("[ETDiagnostics] event=POLL_DELAY gap_ms=%.1f expected_ms=2000", pollGap * 1000) */ }
        for profile in profiles where profile.enabled {
            guard !stoppingNetworks.contains(profile.id) else { continue }
            let runtime = runtimes[profile.id] ?? Runtime()
            runtimes[profile.id] = runtime
            defer {
                considerRecovery(profile.id, runtime: runtime)
                considerResumeRecovery(profile.id, runtime: runtime)
            }
            if !runtime.startAttempted {
                if recoveryPolicies[profile.id]?.awaitingStart == true {
                    runtime.reconnecting = true
                    var admitted = false
                    recoveryGate.performIfIdle { admitted = true }
                    guard admitted else { runtime.status = LocalizationHelper.localizedString(forKey: "等待空闲后恢复网络"); continue }
                }
                runtime.startAttempted = true
                refreshKnownVirtualIPs()
                do {
                    if recoveryPolicies[profile.id]?.awaitingStart == true {
                        var result: Result<Void, Error>?
                        recoveryGate.performIfIdle { result = Result { try runtime.core.start(profile.configuration) } }
                        guard let result else { runtime.startAttempted = false; continue }
                        try result.get()
                        recoveryPolicies[profile.id]?.didStart()
                    } else { try runtime.core.start(profile.configuration) }
                    runtime.running = true
                    // etResumeLog("CORE_STARTED", "network=\(profile.id)")
                    /* Diagnostics disabled: easyTierLog("[ETDiscovery] event=CORE_STARTED network_id=%@ recovery_attempt=%d", profile.id, recoveryPolicies[profile.id]?.attempts ?? 0) */
                } catch {
                    runtime.failed = true
                    runtime.status = LocalizationHelper.localizedString(forKey: "启动失败，等待空闲恢复")
                    recoveryPolicies[profile.id]?.didStart()
                    /* Diagnostics disabled: easyTierLog("[ETDiscovery] event=NETWORK_START_FAILED network=%@ recovery=idle_only", profile.configuration.networkName) */
                }
            }
            guard runtime.running else { recordRecoveryFault(.failed, id: profile.id); continue }
            do {
                // let queryStarted = ProcessInfo.processInfo.systemUptime
                let snapshot: EasyTierStatus
                do {
                    snapshot = try runtime.core.status()
                    if runtime.statusTimeouts > 0 {
                        /* Diagnostics disabled: easyTierLog("[ETDiscovery] event=STATUS_RECOVERED network=%@ timeouts=%d", profile.configuration.networkName, runtime.statusTimeouts) */
                    }
                    runtime.statusTimeouts = 0
                } catch EasyTierError.core(let reason) where reason == "status query timed out" {
                    // A delayed management RPC does not prove the data tunnel
                    // has failed. Preserve live peers, port forwards and media.
                    runtime.statusTimeouts += 1
                    if resumeChecks[profile.id] != nil && (runtime.statusTimeouts == 1 || runtime.statusTimeouts % 5 == 0) {
                        // etResumeLog("STATUS_TIMEOUT", "network=\(profile.id) count=\(runtime.statusTimeouts)")
                    }
                    recordRecoveryFault(.unresponsive, id: profile.id)
                    /* Diagnostics disabled: easyTierLog("[ETDiscovery] event=STATUS_TIMEOUT network=%@ count=%d core_preserved=true", profile.configuration.networkName, runtime.statusTimeouts) */
                    continue
                }
                // let entries = snapshot.diagnostics?.nativeLogs ?? []
                // if let first = entries.first, runtime.lastNativeSequence > 0 && first.sequence > runtime.lastNativeSequence + 1 {
                    // easyTierLog("[ETDiagnostics] event=NATIVE_LOG_GAP network_id=%@ missing=%llu", profile.id, first.sequence - runtime.lastNativeSequence - 1)
                // }
                // if now - runtime.lastSample >= 10 {
                    // runtime.lastSample = now
                    // easyTierLog("[ETDiagnostics] event=NETWORK_SAMPLE network_id=%@ phase=%@ api_ms=%.1f poll_gap_ms=%.1f nodes=%d thermal=%d low_power=%@ logger=%@", profile.id, snapshot.phase.rawValue,
                        // (ProcessInfo.processInfo.systemUptime - queryStarted) * 1000, pollGap * 1000, snapshot.nodes.count,
                        // ProcessInfo.processInfo.thermalState.rawValue, ProcessInfo.processInfo.isLowPowerModeEnabled ? "true" : "false", snapshot.diagnostics?.loggerStatus ?? "unavailable")
                    // if let diagnostics = snapshot.diagnostics {
                        // easyTierLog("[ETDiagnostics] event=NAT_SAMPLE network_id=%@ %@ disable_p2p=%@ lazy_p2p=%@ need_p2p=%@ disable_udp=%@ disable_tcp=%@", profile.id,
                            // EasyTierProbeDiagnostics.natDetails(diagnostics.localNat), String(diagnostics.punchPolicy.disableP2P), String(diagnostics.punchPolicy.lazyP2P), String(diagnostics.punchPolicy.needP2P), String(diagnostics.punchPolicy.disableUDP), String(diagnostics.punchPolicy.disableTCP))
                    // }
                    // for node in snapshot.nodes.prefix(64) { easyTierLog("[ETDiagnostics] event=NODE_SAMPLE network_id=%@ %@", profile.id, EasyTierProbeDiagnostics.details(node)) }
                    // if snapshot.nodes.count > 64 { easyTierLog("[ETDiagnostics] event=NODE_SAMPLE_TRUNCATED total=%d limit=64", snapshot.nodes.count) }
                // }
                // for entry in entries where entry.sequence > runtime.lastNativeSequence {
                    // runtime.lastNativeSequence = entry.sequence
                    // if entry.message == "UDP_FORWARD_RX" || entry.message == "UDP_FORWARD_TX" {
                        // recoveryPolicies[profile.id]?.recordTraffic(now: ProcessInfo.processInfo.systemUptime)
                    // }
                    // if ["ERROR", "WARN"].contains(entry.level) ||
                        // (entry.level == "INFO" &&
                         // (entry.target.hasPrefix("easytier::peers::peer_conn") ||
                          // entry.target.hasPrefix("easytier::connector") ||
                          // entry.target.hasPrefix("easytier::common::stun") || entry.target == "easytier::tunnel::udp" || entry.target == "easytier::no_tun")) ||
                        // (entry.level == "DEBUG" && entry.target.hasPrefix("easytier::connector") &&
                         // ["fail", "error", "timeout"].contains(where: { entry.message.localizedCaseInsensitiveContains($0) })) {
                        // let fields = entry.fields.keys.sorted().map { "\($0)=\(entry.fields[$0]!)" }.joined(separator: " ")
                        // easyTierLog("[ETLink] event=CORE network=%@ seq=%llu level=%@ source=%@ message=%@ %@",
                              // profile.configuration.networkName, entry.sequence, entry.level, entry.target, entry.message, fields)
                    // }
                    // if entry.message == "UDP_FORWARD_RX" || entry.message == "UDP_FORWARD_TX" ||
                        // (entry.target.hasPrefix("easytier::gateway::socks5") && ["ERROR", "WARN"].contains(entry.level)) {
                        // let fields = entry.fields.keys.sorted().map { "\($0)=\(entry.fields[$0]!)" }.joined(separator: " ")
                        // easyTierLog("[ETMedia] event=%@ network=%@ %@", entry.message, profile.configuration.networkName, fields)
                    // }
                // }
//
                if snapshot.phase == .failed {
                    if !runtime.failed {
                        /* Diagnostics disabled: easyTierLog("[ETDiscovery] event=CORE_FAILED network=%@ recovery=idle_only", profile.configuration.networkName) */
                    }
                    recordRecoveryFault(.failed, id: profile.id)
                    runtime.failed = true; runtime.ready = false; runtime.hasPeers = false; runtime.reconnecting = false
                    runtime.status = LocalizationHelper.localizedString(forKey: "核心异常，等待空闲恢复")
                    for endpoint in endpoints.values where endpoint.profileID == profile.id { endpoint.available = false }
                    continue
                }
                recoveryPolicies[profile.id]?.recordHealthy()
                guard snapshot.phase == .running else { continue }
                runtime.failed = false
                runtime.ready = true
                let hasPeers = snapshot.nodes.contains { $0.path != .unknown }
                if runtime.hasPeers && !hasPeers { runtime.reconnecting = true }
                runtime.hasPeers = hasPeers
                if hasPeers { runtime.reconnecting = false }
                let nodes = snapshot.nodes.filter { $0.ipv4 != nil && $0.path != .unknown && $0.peerPolicy?.isPublicServer != true }
                let nodeIPs = Set(nodes.compactMap(\.ipv4))
                let preferredIPs = nodeIPs.intersection(Set(knownVirtualIPsByHost.values))
                let preferredNodes = nodes.filter { $0.ipv4.map(preferredIPs.contains) ?? false }
                let remainingNodes = nodes.filter { !($0.ipv4.map(preferredIPs.contains) ?? false) }
                runtime.status = LocalizationHelper.localizedString(forKey: "%ld 个节点 · %ld 个直连", nodes.count, nodes.filter { $0.path == .direct }.count)
                for endpoint in endpoints.values where endpoint.profileID == profile.id {
                    let available = nodes.contains { $0.ipv4 == endpoint.ipv4 }
                    if endpoint.available != available { /* Diagnostics disabled: easyTierLog("[ETDiscovery] event=NODE_AVAILABILITY network_id=%@ ip=%@ available=%@ last_path=%@", profile.id, endpoint.ipv4, String(available), endpoint.path.rawValue) */ }
                    endpoint.available = available
                }
                for node in preferredNodes + remainingNodes {
                    guard let ip = node.ipv4 else { continue }
                    let key = profile.id + ":" + ip
                    let endpoint: Endpoint
                    if let existing = endpoints[key], existing.peerID == node.peerID { endpoint = existing }
                    else {
                        if let old = endpoints.removeValue(forKey: key) {
                            old.available = false
                            let rules = runtime.forwards.filter { $0.remoteIPv4 != ip }
                            try runtime.core.setForwards(rules); runtime.forwards = rules
                            publishRegistry()
                        }
                        let http = try allocate(runtime, ip: ip, remote: 47989, tcp: true)
                        endpoint = Endpoint(profileID: profile.id, ipv4: ip, peerID: node.peerID, http: http, https: 0)
                        endpoints[key] = endpoint
                        /* Diagnostics disabled: easyTierLog("[ETDiscovery] event=NODE network=%@ ip=%@ path=%@", profile.configuration.networkName, ip, node.path.rawValue) */
                    }
                    // Same aggregation as EasyTier iOS StatusView.firstLineText.
                    let types = (node.tunnels ?? []).map(\.tunnelType)
                    let protocols = Array(Set(types)).sorted().joined(separator: "&").uppercased()
                    endpoint.directTransport = node.path == .direct && !protocols.isEmpty ? protocols : nil
                    if endpoint.path != node.path {
                        // let previous = endpoint.path
                        endpoint.path = node.path
                        /* Diagnostics disabled: easyTierLog("[ETDiscovery] event=PEER_PATH network=%@ ip=%@ previous_path=%@ path=%@ rtt_ms=%@",
                            profile.configuration.networkName, ip, previous.rawValue, node.path.rawValue,
                            node.latencyMilliseconds.map { String(format: "%.2f", $0) } ?? "unknown") */
                    }
                    publishRegistry()
                    let now = ProcessInfo.processInfo.systemUptime
                    if !endpoint.probing && now >= endpoint.nextProbeUptime && discoveryProbeGate.shouldProbe(hostUUID: endpoint.uuid) {
                        scheduleProbe(endpoint, delay: endpoint.hasAttemptedProbe ? 0 : 0.3,
                                      preferred: preferredIPs.contains(ip))
                    }
                }
            } catch {
                // Polling and endpoint allocation are observers/users of the
                // instance, not owners of its lifetime. Never tear down live
                // tunnels or forwarding rules in response to these errors.
                if case EasyTierError.notRunning = error { recordRecoveryFault(.invalidHandle, id: profile.id) }
                runtime.status = LocalizationHelper.localizedString(forKey: "状态或端口更新异常，保留当前连接")
                /* Diagnostics disabled: easyTierLog("[ETDiscovery] event=NETWORK_POLL_ERROR network=%@ core_preserved=true auto_restart=false", profile.configuration.networkName) */
            }
        }
        publishRegistry()
        notify()
    }

    // Called only on the management queue. Delays do not occupy a probe worker.
    private func scheduleProbe(_ endpoint: Endpoint, delay: TimeInterval, preferred: Bool) {
        guard !endpoint.probing else { return }
        endpoint.probing = true
        let epoch = probeEpoch
        queue.asyncAfter(deadline: .now() + delay) { [weak self, weak endpoint] in
            guard let self, let endpoint, self.probeEpoch == epoch else { return }
            guard self.endpoints.values.contains(where: { $0 === endpoint }), endpoint.available,
                  self.discoveryProbeGate.shouldProbe(hostUUID: endpoint.uuid) else {
                endpoint.probing = false
                return
            }
            endpoint.hasAttemptedProbe = true
            self.probe(endpoint, preferred: preferred)
        }
    }

    private func retryProbe(_ endpoint: Endpoint) {
        endpoint.probing = false
        endpoint.nextProbeUptime = ProcessInfo.processInfo.systemUptime + 1
        guard endpoints.values.contains(where: { $0 === endpoint }), endpoint.available,
              discoveryProbeGate.shouldProbe(hostUUID: endpoint.uuid) else { return }
        scheduleProbe(endpoint, delay: 1, preferred: knownVirtualIPsByHost.values.contains(endpoint.ipv4))
    }

    private func probe(_ endpoint: Endpoint, preferred: Bool) {
        let address = endpoint.address
        let knownUUID = endpoint.uuid
        let httpsPort = endpoint.https
        let epoch = probeEpoch
        let operation = BlockOperation { [weak self, weak endpoint] in
            guard let self, let endpoint else { return }
            let http = HttpManager(address: address, httpsPort: httpsPort, serverCert: nil)!
            guard let token = self.discoveryProbeGate.beginProbe(hostUUID: knownUUID, cancellation: { http.cancelRequests() }) else {
                self.queue.async { if self.probeEpoch == epoch { endpoint.probing = false } }
                return
            }
            let began = ProcessInfo.processInfo.systemUptime
            let response = ServerInfoResponse()
            http.executeRequestSynchronously(HttpRequest.make(response: response, request: http.newHttpServerInfoRequest(true)))
            guard self.discoveryProbeGate.finishProbe(token) else {
                self.queue.async { if self.probeEpoch == epoch { endpoint.probing = false } }
                return
            }
            if response.isStatusOk() {
                self.queue.async {
                    guard self.probeEpoch == epoch, self.endpoints.values.contains(where: { $0 === endpoint }) else { return }
                    self.recoveryPolicies[endpoint.profileID]?.recordTraffic(now: ProcessInfo.processInfo.systemUptime)
                }
            }
            let uuid = response.getStringTag("uniqueid")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let valid = response.isStatusOk() && UUID(uuidString: uuid) != nil &&
                !(response.getStringTag("SunshineVersion") ?? "").isEmpty &&
                !(response.getStringTag("appversion") ?? "").isEmpty
            let host: TemporaryHost? = valid ? TemporaryHost() : nil
            if let host {
                host.activeAddress = address
                response.populateHost(host)
                host.virtualIP = endpoint.ipv4
                host.state = .online
                // Unauthenticated discovery proves reachability, never pairing.
                // Merging preserves an existing host's pinned certificate/state.
                host.pairState = PairState(rawValue: 1)!
                // A discovered HTTPS port can differ from the Sunshine default.
                let remoteHTTPS = Int(response.getStringTag("HttpsPort") ?? "47984") ?? 47984
                self.queue.async {
                    guard self.probeEpoch == epoch else { return }
                    var completed = false
                    defer {
                        if completed {
                            endpoint.probing = false
                            endpoint.nextProbeUptime = ProcessInfo.processInfo.systemUptime + 20
                        } else {
                            self.retryProbe(endpoint)
                        }
                    }
                    guard self.endpoints.values.contains(where: { $0 === endpoint }), endpoint.available,
                          !self.suppressedHosts.contains(uuid.lowercased()) else { return }
                    if let expected = endpoint.uuid, expected.caseInsensitiveCompare(uuid) != .orderedSame {
                        /* Diagnostics disabled: easyTierLog("[ETDiscovery] event=IDENTITY_CHANGED ip=%@", endpoint.ipv4) */
                        return
                    }
                    guard (1...65535).contains(remoteHTTPS), let runtime = self.runtimes[endpoint.profileID] else { return }
                    if endpoint.https == 0 || endpoint.remoteHTTPS != UInt16(remoteHTTPS) {
                        do {
                            let oldPort = endpoint.https
                            // Bind a new port first; don't race cancellation of an
                            // old listener by immediately rebinding its address.
                            endpoint.https = try self.allocate(runtime, ip: endpoint.ipv4, remote: UInt16(remoteHTTPS), tcp: true)
                            endpoint.remoteHTTPS = UInt16(remoteHTTPS)
                            if oldPort != 0 {
                                let rules = runtime.forwards.filter { !($0.proto == .tcp && $0.localPort == oldPort) }
                                if (try? runtime.core.setForwards(rules)) != nil { runtime.forwards = rules }
                            }
                        } catch { return }
                    }
                    completed = true
                    endpoint.uuid = uuid
                    self.recordResumeProbe(endpoint, success: true, status: Int(response.statusCode), elapsedMS: Int((ProcessInfo.processInfo.systemUptime - began) * 1000))
                    self.knownVirtualIPsByHost[uuid.lowercased()] = endpoint.ipv4
                    self.publishRegistry()
                    host.httpsPort = endpoint.https
                    // The first probe of an unknown ET node learns its UUID.
                    // Keep that binding for fast fallback, but never publish a
                    // late ET result after physical discovery has taken over.
                    // DiscoveryManager caches virtualIP even if physical owns the route;
                    // its gate still prevents an ET result from taking over that route.
                    /* Diagnostics disabled: easyTierLog("[ETDiscovery] event=SUNSHINE name=%@ uuid=%@ ip=%@", host.name, uuid, endpoint.ipv4) */
                    let discovery = self.discovery
                    DispatchQueue.global(qos: .utility).async { discovery?.ingestEasyTierHost(host) }
                }
            } else {
                self.queue.async {
                    guard self.probeEpoch == epoch else { return }
                    self.recordResumeProbe(endpoint, success: false, status: Int(response.statusCode), elapsedMS: Int((ProcessInfo.processInfo.systemUptime - began) * 1000))
                    self.retryProbe(endpoint)
                }
            }
        }
        operation.queuePriority = preferred ? .high : .normal
        probes.addOperation(operation)
    }

    @objc(isEasyTierAddress:) func isEasyTierAddress(_ address: String?) -> Bool {
        guard let address else { return false }
        registryLock.lock(); defer { registryLock.unlock() }
        return registry[address] != nil || retiredAddresses.contains(address)
    }
    /// Read the selected endpoint, not another route belonging to the same host.
    func path(forAddress address: String?) -> EasyTierStatus.Path? {
        guard let address else { return nil }
        registryLock.lock(); defer { registryLock.unlock() }
        guard let entry = registry[address], entry.available else { return nil }
        return entry.path
    }
    func directTransport(forAddress address: String?) -> String? {
        guard let address else { return nil }
        registryLock.lock(); defer { registryLock.unlock() }
        guard let entry = registry[address], entry.available, entry.path == .direct else { return nil }
        return entry.directTransport
    }
    @objc(virtualIPForAddress:)
    func virtualIP(forAddress address: String?) -> String? {
        guard let address else { return nil }
        registryLock.lock(); defer { registryLock.unlock() }
        guard let entry = registry[address], entry.available else { return nil }
        return entry.virtualIP
    }
    @objc(httpsPortForAddress:) func httpsPort(forAddress address: String?) -> UInt16 {
        guard let address else { return 0 }
        registryLock.lock(); defer { registryLock.unlock() }
        return registry[address]?.https ?? 0
    }
    @objc(addressesForHostUUID:) func addresses(forHostUUID uuid: String?) -> [String] {
        guard let uuid else { return [] }
        registryLock.lock(); defer { registryLock.unlock() }
        return registry.filter { $0.value.available && $0.value.uuid?.caseInsensitiveCompare(uuid) == .orderedSame }.map(\.key).sorted()
    }
    @objc(suppressHostUUID:) func suppressHostUUID(_ uuid: String) {
        sync {
            suppressedHosts.insert(uuid.lowercased())
            knownVirtualIPsByHost.removeValue(forKey: uuid.lowercased())
        }
    }
    @objc(mapPortForAddress:remotePort:tcp:)
    func mapPort(forAddress address: String, remotePort: UInt16, tcp: Bool) -> UInt16 {
        sync {
            guard let endpoint = endpoints.values.first(where: { $0.address == address }), endpoint.available,
                  let runtime = runtimes[endpoint.profileID], runtime.ready else { return 0 }
            let key = "\(tcp ? "tcp" : "udp"):\(remotePort)"
            if let mapped = endpoint.media[key] { return mapped }
            do {
                let mapped = try allocate(runtime, ip: endpoint.ipv4, remote: remotePort, tcp: tcp)
                endpoint.media[key] = mapped
                /* Diagnostics disabled: easyTierLog("[ETStream] event=MAP ip=%@ proto=%@ remote=%u local=%u", endpoint.ipv4, tcp ? "tcp" : "udp", remotePort, mapped) */
                return mapped
            } catch { return 0 }
        }
    }
    @objc(prepareRTSPForAddress:sessionURL:)
    func prepareRTSP(forAddress address: String, sessionURL: String?) -> String? {
        guard let sessionURL, var url = URLComponents(string: sessionURL),
              ["rtsp", "rtspenc"].contains(url.scheme?.lowercased() ?? ""),
              (1...65535).contains(url.port ?? 48010) else { return nil }
        let port = mapPort(forAddress: address, remotePort: UInt16(url.port ?? 48010), tcp: true)
        guard port != 0 else { return nil }
        url.host = "127.0.0.1"; url.port = Int(port)
        return url.string
    }
}
#endif
