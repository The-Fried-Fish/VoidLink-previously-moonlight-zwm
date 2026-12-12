import Foundation
import Darwin

/// All instances are confined to EasyTierService's serial queue.
protocol EasyTierCore: AnyObject {
    func start(_ configuration: EasyTierConfiguration) throws
    func status() throws -> EasyTierStatus
    func stop()
}

enum EasyTierError: Error, LocalizedError {
    case invalidConfiguration(String)
    case core(String)
    case alreadyRunning
    case notRunning
    case timedOut

    var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let reason), .core(let reason):
            return reason
        case .alreadyRunning: return "EasyTier is already running.".localized
        case .notRunning: return "EasyTier is not running.".localized
        case .timedOut: return "Timed out waiting for the EasyTier peer.".localized
        }
    }
}

struct EasyTierConfiguration: Codable {
    let networkName: String
    let networkSecret: String
    var hostname: String
    /// A unique address in the PC's EasyTier subnet, e.g. 10.144.144.3/24.
    let virtualIPv4: String
    /// Bootstrap endpoints. Their presence does not imply the PC is reachable.
    let peers: [String]
    let forwards: [EasyTierPortForward]
    var diagnosticLogging = false
    var encryptionAlgorithm: String? = nil
    var enableEncryption: Bool? = nil
    var toml: String? = nil

    enum CodingKeys: String, CodingKey {
        case networkName = "network_name", networkSecret = "network_secret"
        case hostname, virtualIPv4 = "virtual_ipv4", peers, forwards
        case diagnosticLogging = "diagnostic_logging"
        case toml
        case encryptionAlgorithm = "encryption_algorithm", enableEncryption = "enable_encryption"
    }
}

struct EasyTierStatus: Decodable {
    struct NatInfo: Decodable {
        let udpNat: String
        let tcpNat: String
        let publicIPs: [String]
        let updatedUnixSeconds: Int64
        let minPort: UInt32
        let maxPort: UInt32
        enum CodingKeys: String, CodingKey {
            case udpNat = "udp_nat", tcpNat = "tcp_nat", publicIPs = "public_ips"
            case updatedUnixSeconds = "updated_unix_s", minPort = "min_port", maxPort = "max_port"
        }
    }
    struct PunchPolicy: Decodable {
        let disableP2P: Bool
        let lazyP2P: Bool
        let needP2P: Bool
        let disableUDP: Bool
        let disableTCP: Bool
        enum CodingKeys: String, CodingKey {
            case disableP2P = "disable_p2p", lazyP2P = "lazy_p2p", needP2P = "need_p2p"
            case disableUDP = "disable_udp_hole_punching", disableTCP = "disable_tcp_hole_punching"
        }
    }
    struct PeerPolicy: Decodable {
        let disableP2P: Bool
        let needP2P: Bool
        let isPublicServer: Bool
        enum CodingKeys: String, CodingKey {
            case disableP2P = "disable_p2p", needP2P = "need_p2p", isPublicServer = "is_public_server"
        }
    }
    struct NativeLog: Decodable {
        let sequence: UInt64
        let level: String
        let target: String
        let message: String
        let fields: [String: String]
    }
    struct Diagnostics: Decodable {
        let loggerStatus: String
        let localNat: NatInfo?
        let punchPolicy: PunchPolicy
        let nativeLogs: [NativeLog]
        enum CodingKeys: String, CodingKey {
            case loggerStatus = "logger_status", localNat = "local_nat"
            case punchPolicy = "punch_policy", nativeLogs = "native_logs"
        }
    }
    enum Phase: String, Decodable { case starting, running, failed }
    enum Path: String, Decodable { case direct, relayed, unknown }
    struct Tunnel: Decodable {
        struct Address: Decodable { let url: String }
        let tunnelType: String
        let remoteAddress: Address?
        let resolvedRemoteAddress: Address?
        enum CodingKeys: String, CodingKey {
            case tunnelType = "tunnel_type", remoteAddress = "remote_addr"
            case resolvedRemoteAddress = "resolved_remote_addr"
        }
    }
    struct Node: Decodable {
        let peerNat: NatInfo?
        let peerPolicy: PeerPolicy?
        let version: String?
        let hostname: String?
        let tunnels: [Tunnel]?
        let peerID: UInt32
        let ipv4: String?
        let path: Path
        /// Available only for a direct peer connection, never a relay RTT estimate.
        let latencyMilliseconds: Double?
        enum CodingKeys: String, CodingKey {
            case peerNat = "peer_nat", peerPolicy = "peer_policy"
            case version, hostname, tunnels, peerID = "peer_id", ipv4, path, latencyMilliseconds = "latency_ms"
        }
    }
    var diagnostics: Diagnostics? = nil
    let abiVersion: UInt32
    let phase: Phase
    let error: String?
    let nodes: [Node]
    enum CodingKeys: String, CodingKey { case diagnostics, abiVersion = "abi_version", phase, error, nodes }

    func path(to virtualIPv4: String) -> Path {
        guard phase == .running else { return .unknown }
        return nodes.first { $0.ipv4 == virtualIPv4 }?.path ?? .unknown
    }
}

/// The bundled payload is loaded only on supported systems and stays loaded
/// for the process lifetime, including while native runtime threads are exiting.
private final class EasyTierPayload {
    typealias ABIVersion = @convention(c) () -> UInt32
    typealias Start = @convention(c) (UnsafePointer<CChar>?, UnsafeMutablePointer<OpaquePointer?>?, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32
    typealias Status = @convention(c) (OpaquePointer?, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32
    typealias ImportConfig = @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32
    typealias SetForwards = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32
    typealias Stop = @convention(c) (OpaquePointer?) -> Void
    typealias FreeString = @convention(c) (UnsafeMutablePointer<CChar>?) -> Void

    static let loaded: Result<EasyTierPayload, Error> = Result { try EasyTierPayload() }
    let abiVersion: ABIVersion
    let start: Start
    let status: Status
    let importConfig: ImportConfig
    let setForwards: SetForwards
    let stop: Stop
    let freeString: FreeString

    private init() throws {
        guard #available(iOS 15.0, *) else {
            throw EasyTierError.core("EasyTier requires iOS 15 or later.".localized)
        }
        guard let path = Bundle.main.privateFrameworksURL?
            .appendingPathComponent("VoidLinkEasyTierPayload.framework/VoidLinkEasyTierPayload").path,
              let library = dlopen(path, RTLD_NOW | RTLD_LOCAL) else {
            let reason = dlerror().map { String(cString: $0) } ?? "Payload is missing.".localized
            throw EasyTierError.core(LocalizationHelper.localizedString(forKey: "Cannot load EasyTier: %@", reason))
        }
        func symbol<T>(_ name: String, as type: T.Type) throws -> T {
            guard let address = dlsym(library, name) else {
                throw EasyTierError.core(LocalizationHelper.localizedString(forKey: "EasyTier payload symbol is missing: %@", name))
            }
            return unsafeBitCast(address, to: type)
        }
        do {
            abiVersion = try symbol("vl_et_abi_version", as: ABIVersion.self)
            start = try symbol("vl_et_start", as: Start.self)
            status = try symbol("vl_et_status", as: Status.self)
            importConfig = try symbol("vl_et_import_config", as: ImportConfig.self)
            setForwards = try symbol("vl_et_set_forwards", as: SetForwards.self)
            stop = try symbol("vl_et_stop", as: Stop.self)
            freeString = try symbol("vl_et_free_string", as: FreeString.self)
            guard abiVersion() == 1 else { throw EasyTierError.core("Unsupported EasyTier bridge ABI.".localized) }
        } catch {
            dlclose(library)
            throw error
        }
    }
}

final class EasyTierBridge: EasyTierCore {
    private var handle: OpaquePointer?
    private var payload: EasyTierPayload?

    func start(_ configuration: EasyTierConfiguration) throws {
        guard handle == nil else { throw EasyTierError.alreadyRunning }
        let api = try EasyTierPayload.loaded.get()
        let data = try JSONEncoder().encode(configuration)
        guard let json = String(data: data, encoding: .utf8) else {
            throw EasyTierError.invalidConfiguration("Configuration must be UTF-8.".localized)
        }
        var error: UnsafeMutablePointer<CChar>?
        defer { api.freeString(error) }
        let result = json.withCString { api.start($0, &handle, &error) }
        guard result == 0, handle != nil else {
            throw EasyTierError.core(error.map { String(cString: $0) } ?? "Cannot start EasyTier.".localized)
        }
        payload = api
    }

    func status() throws -> EasyTierStatus {
        guard let handle, let api = payload else { throw EasyTierError.notRunning }
        var json: UnsafeMutablePointer<CChar>?
        var error: UnsafeMutablePointer<CChar>?
        defer { api.freeString(json); api.freeString(error) }
        guard api.status(handle, &json, &error) == 0, let json else {
            throw EasyTierError.core(error.map { String(cString: $0) } ?? "Cannot query EasyTier.".localized)
        }
        let status = try JSONDecoder().decode(EasyTierStatus.self, from: Data(String(cString: json).utf8))
        guard status.abiVersion == 1 else {
            throw EasyTierError.core("Unsupported EasyTier status ABI.".localized)
        }
        return status
    }

    func setForwards(_ forwards: [EasyTierPortForward]) throws {
        guard let handle, let api = payload else { throw EasyTierError.notRunning }
        let data = try JSONEncoder().encode(forwards)
        var error: UnsafeMutablePointer<CChar>?
        defer { api.freeString(error) }
        let result = String(decoding: data, as: UTF8.self).withCString { api.setForwards(handle, $0, &error) }
        guard result == 0 else { throw EasyTierError.core(error.map { String(cString: $0) } ?? "Forwarding update failed".localized) }
    }

    static func importConfiguration(_ toml: String, localIPv4: String = "") throws -> EasyTierConfiguration {
        let api = try EasyTierPayload.loaded.get()
        var json: UnsafeMutablePointer<CChar>?
        var error: UnsafeMutablePointer<CChar>?
        defer { api.freeString(json); api.freeString(error) }
        let result = toml.withCString { text in localIPv4.withCString { api.importConfig(text, $0, &json, &error) } }
        guard result == 0, let json else {
            throw EasyTierError.core(error.map { String(cString: $0) } ?? "Import failed".localized)
        }
        return try JSONDecoder().decode(EasyTierConfiguration.self, from: Data(String(cString: json).utf8))
    }

    func stop() {
        if let handle, let api = payload { api.stop(handle) }
        handle = nil
        payload = nil
    }

    deinit { stop() }
}
