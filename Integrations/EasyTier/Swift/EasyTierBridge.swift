import Foundation
import VoidLinkEasyTier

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
            return reason.replacingOccurrences(of: "EasyTier", with: "ET", options: .caseInsensitive)
        case .alreadyRunning: return "ET is already running."
        case .notRunning: return "ET is not running."
        case .timedOut: return "Timed out waiting for the ET peer."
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

final class EasyTierBridge: EasyTierCore {
    private var handle: OpaquePointer?

    func start(_ configuration: EasyTierConfiguration) throws {
        guard handle == nil else { throw EasyTierError.alreadyRunning }
        guard vl_et_abi_version() == UInt32(VL_ET_ABI_VERSION) else {
            throw EasyTierError.core("Unsupported ET bridge ABI.")
        }
        let data = try JSONEncoder().encode(configuration)
        guard let json = String(data: data, encoding: .utf8) else {
            throw EasyTierError.invalidConfiguration("Configuration must be UTF-8.")
        }
        var error: UnsafeMutablePointer<CChar>?
        defer { vl_et_free_string(error) }
        let result = json.withCString { vl_et_start($0, &handle, &error) }
        guard result == 0, handle != nil else {
            throw EasyTierError.core(error.map { String(cString: $0) } ?? "Cannot start ET.")
        }
    }

    func status() throws -> EasyTierStatus {
        guard let handle else { throw EasyTierError.notRunning }
        var json: UnsafeMutablePointer<CChar>?
        var error: UnsafeMutablePointer<CChar>?
        defer { vl_et_free_string(json); vl_et_free_string(error) }
        guard vl_et_status(handle, &json, &error) == 0, let json else {
            throw EasyTierError.core(error.map { String(cString: $0) } ?? "Cannot query ET.")
        }
        let status = try JSONDecoder().decode(EasyTierStatus.self, from: Data(String(cString: json).utf8))
        guard status.abiVersion == UInt32(VL_ET_ABI_VERSION) else {
            throw EasyTierError.core("Unsupported ET status ABI.")
        }
        return status
    }

    func setForwards(_ forwards: [EasyTierPortForward]) throws {
        guard let handle else { throw EasyTierError.notRunning }
        let data = try JSONEncoder().encode(forwards)
        var error: UnsafeMutablePointer<CChar>?
        defer { vl_et_free_string(error) }
        let result = String(decoding: data, as: UTF8.self).withCString { vl_et_set_forwards(handle, $0, &error) }
        guard result == 0 else { throw EasyTierError.core(error.map { String(cString: $0) } ?? "Forwarding update failed") }
    }

    static func importConfiguration(_ toml: String, localIPv4: String = "") throws -> EasyTierConfiguration {
        var json: UnsafeMutablePointer<CChar>?
        var error: UnsafeMutablePointer<CChar>?
        defer { vl_et_free_string(json); vl_et_free_string(error) }
        let result = toml.withCString { text in localIPv4.withCString { vl_et_import_config(text, $0, &json, &error) } }
        guard result == 0, let json else {
            throw EasyTierError.core(error.map { String(cString: $0) } ?? "Import failed")
        }
        return try JSONDecoder().decode(EasyTierConfiguration.self, from: Data(String(cString: json).utf8))
    }

    func stop() {
        if let handle { vl_et_stop(handle) }
        handle = nil
    }

    deinit { stop() }
}
