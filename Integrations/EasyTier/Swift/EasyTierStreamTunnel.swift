import Foundation

struct EasyTierPortForward: Codable, Equatable {
    enum Transport: String, Codable { case tcp, udp }
    let proto: Transport
    let localPort: UInt16
    let remoteIPv4: String
    let remotePort: UInt16
    enum CodingKeys: String, CodingKey {
        case proto, localPort = "local_port", remoteIPv4 = "remote_ipv4", remotePort = "remote_port"
    }
}

/// A validated forwarding plan. Activation is explicit via EasyTierService.start().
/// Does not mutate the existing host database, USB session or active stream.
struct EasyTierStreamTunnel {
    /// TCP ports may be remapped. Media ports must preserve negotiated server ports
    /// until common-c gains a per-channel endpoint override.
    struct Ports {
        var http: UInt16 = 47989
        var https: UInt16 = 47984
        var rtsp: UInt16 = 48010
        var video: UInt16 = 47998
        var audio: UInt16 = 48000
        var control: UInt16 = 47999
        /// Set from the host's configuration; there is no assumed microphone default.
        var microphone: UInt16?
        var localHTTP: UInt16 = 47989
        var localHTTPS: UInt16 = 47984
        var localRTSP: UInt16 = 48010
    }
    let remoteIPv4: String
    let ports: Ports
    let forwards: [EasyTierPortForward]
    var hostAddress: String { "127.0.0.1:\(ports.localHTTP)" }
    var httpsPort: UInt16 { ports.localHTTPS }
    // Conservative initial WAN packet size; validate against actual path MTU on device.
    var suggestedPacketSize: Int { 1024 }

    init(remoteIPv4: String, ports: Ports = Ports()) throws {
        let octets = remoteIPv4.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4,
              octets.allSatisfy({ part in
                  guard let value = UInt8(part) else { return false }
                  return String(value) == part
              }), let first = UInt8(octets[0]), first > 0, first != 127, first < 224 else {
            throw EasyTierError.invalidConfiguration("A unicast PC virtual IPv4 address is required.".localized)
        }
        self.remoteIPv4 = remoteIPv4
        self.ports = ports
        var rules = [EasyTierPortForward]()
        func add(_ proto: EasyTierPortForward.Transport, _ local: UInt16, _ remote: UInt16) throws {
            guard local != 0, remote != 0,
                  !rules.contains(where: { $0.proto == proto && $0.localPort == local }) else {
                throw EasyTierError.invalidConfiguration("Forward ports must be nonzero and unique per protocol.".localized)
            }
            rules.append(EasyTierPortForward(proto: proto, localPort: local, remoteIPv4: remoteIPv4, remotePort: remote))
        }
        try add(.tcp, ports.localHTTP, ports.http)
        try add(.tcp, ports.localHTTPS, ports.https)
        try add(.tcp, ports.localRTSP, ports.rtsp)
        try add(.udp, ports.video, ports.video)
        try add(.udp, ports.audio, ports.audio)
        try add(.udp, ports.control, ports.control)
        if let microphone = ports.microphone { try add(.udp, microphone, microphone) }
        forwards = rules
    }

    /// Reject unexpected RTSP endpoints instead of silently mapping the wrong service.
    func localRTSPSessionURL(_ remoteURL: String) throws -> String {
        guard var url = URLComponents(string: remoteURL),
              ["rtsp", "rtspenc"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil, url.user == nil, url.password == nil,
              url.port == Int(ports.rtsp) else {
            throw EasyTierError.invalidConfiguration("RTSP URL does not match the configured forwarding port.".localized)
        }
        url.host = "127.0.0.1"
        url.port = Int(ports.localRTSP)
        guard let value = url.string else { throw EasyTierError.invalidConfiguration("Invalid RTSP URL.".localized) }
        return value
    }
}
