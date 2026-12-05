import Foundation

/// Pure status formatting shared by the in-App probe and host tests.
/// A public endpoint confirms direct connectivity, not the NAT traversal mechanism.
enum EasyTierProbeDiagnostics {
    static func endpoint(_ tunnel: EasyTierStatus.Tunnel) -> String {
        guard let value = tunnel.resolvedRemoteAddress?.url ?? tunnel.remoteAddress?.url,
              var url = URLComponents(string: value) else { return "unknown" }
        url.user = nil
        url.password = nil
        url.path = ""
        url.query = nil
        url.fragment = nil
        return url.string ?? "unknown"
    }

    static func endpointKind(_ endpoint: String) -> String {
        guard let host = URLComponents(string: endpoint)?.host?
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased() else { return "unknown" }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let octets = parts.compactMap { UInt8($0) }
        if parts.count == 4 && octets.count == 4 {
            let a = octets[0], b = octets[1], c = octets[2]
            if a == 0 || a == 127 || a >= 224 { return "unknown" }
            if a == 10 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168)
                || (a == 169 && b == 254) || (a == 100 && (64...127).contains(b)) {
                return "private_ipv4"
            }
            if (a == 192 && b == 0) || (a == 198 && (b == 18 || b == 19))
                || (a == 198 && b == 51 && c == 100) || (a == 203 && b == 0 && c == 113) {
                return "unknown"
            }
            return "public_ipv4"
        }
        if host.contains(":") {
            if host.hasPrefix("::ffff:") { return endpointKind("udp://" + host.dropFirst(7)) }
            if host == "::" || host == "::1" || host.hasPrefix("ff") || host.hasPrefix("2001:db8:") { return "unknown" }
            if host.hasPrefix("fc") || host.hasPrefix("fd")
                || ["fe8", "fe9", "fea", "feb"].contains(where: { host.hasPrefix($0) }) { return "private_ipv6" }
            return "ipv6"
        }
        return "unresolved"
    }

    static func details(_ node: EasyTierStatus.Node) -> String {
        let tunnels = (node.tunnels ?? []).map {
            let remote = endpoint($0)
            return "transport=\($0.tunnelType) remote=\(remote) kind=\(endpointKind(remote))"
        }.sorted().joined(separator: " | ")
        let latency = node.latencyMilliseconds.map { String(format: "%.2f", $0) } ?? "unknown"
        return "peer_id=\(node.peerID) target=\(node.ipv4 ?? "unknown") hostname=\(node.hostname ?? "unknown") version=\(node.version ?? "unknown") route=\(node.path.rawValue) rtt_ms=\(latency) tunnels=[\(tunnels)]"
    }

    static func natDetails(_ nat: EasyTierStatus.NatInfo?) -> String {
        guard let nat else { return "state=pending" }
        return "udp_nat=\(nat.udpNat) tcp_nat=\(nat.tcpNat) public_ips=\(nat.publicIPs.joined(separator: ",")) ports=\(nat.minPort)-\(nat.maxPort) updated_unix_s=\(nat.updatedUnixSeconds)"
    }

    static func signature(_ node: EasyTierStatus.Node?) -> String {
        guard let node else { return "missing" }
        return "\(node.peerID)|\(node.hostname ?? "")|\(node.path.rawValue)|" +
            (node.tunnels ?? []).map { "\($0.tunnelType):\(endpoint($0))" }.sorted().joined(separator: "|")
    }
}

/// Serialized, bounded JSON-lines journal. No packet payloads or configuration
/// documents are recorded. A snapshot is copied after all prior writes complete.
@objc(VLEasyTierStabilityLog)
final class EasyTierStabilityLog: NSObject {
    static let shared = EasyTierStabilityLog()
    private let queue = DispatchQueue(label: "com.voidlink.easytier.stability-log", qos: .utility)
    private let contextLock = NSLock()
    private var session: String?
    private var secrets = Set<String>()
    private let directory: URL
    private let maximumBytes: UInt64
    private let retainedFiles: Int
    private var handle: FileHandle?
    private var byteCount: UInt64 = 0
    private var sequence: UInt64 = 0
    private var writeFailures = 0
    private let runID = UUID().uuidString
    private let formatter = ISO8601DateFormatter()

    init(directory: URL? = nil, maximumBytes: UInt64 = 8 * 1024 * 1024, retainedFiles: Int = 8) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EasyTierLogs", isDirectory: true)
        self.maximumBytes = maximumBytes
        self.retainedFiles = max(2, retainedFiles)
        super.init()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        append("[ETLog] event=RUN_BEGIN app_version=\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") ?? "unknown") build=\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") ?? "unknown") os=\(ProcessInfo.processInfo.operatingSystemVersionString) core=2.6.4 max_log_bytes=\(maximumBytes * UInt64(self.retainedFiles))")
    }

    func registerSecret(_ secret: String) {
        guard !secret.isEmpty else { return }
        contextLock.lock(); secrets.insert(secret); contextLock.unlock()
    }
    @objc(recordEvent:details:)
    static func recordEvent(_ event: String, details: String) {
        shared.append("[ETStream] event=\(event) \(details)")
    }
    @objc(recordMessage:)
    static func recordMessage(_ message: String) { shared.append(message) }

    @objc(beginSession:)
    static func beginSession(_ details: String) -> String {
        let id = UUID().uuidString
        shared.contextLock.lock(); shared.session = id; shared.contextLock.unlock()
        shared.append("[ETStream] event=SESSION_BEGIN \(details)", sessionID: id)
        return id
    }
    @objc(endSession:reason:)
    static func endSession(_ id: String?, reason: String) {
        guard let id else { return }
        shared.contextLock.lock()
        let active = shared.session == id
        if active { shared.session = nil }
        shared.contextLock.unlock()
        if active { shared.append("[ETStream] event=SESSION_END reason=\(reason) auto_resume=false", sessionID: id) }
    }
    func append(_ message: String, sessionID: String? = nil) {
        contextLock.lock(); let session = sessionID ?? self.session; contextLock.unlock()
        let date = Date()
        let uptime = ProcessInfo.processInfo.systemUptime
        queue.async {
            do {
                try self.openIfNeeded()
                self.sequence += 1
                let object: [String: Any] = ["timestamp": self.formatter.string(from: date), "uptime_s": uptime,
                    "run_id": self.runID, "session_id": session ?? NSNull(), "seq": self.sequence,
                    "message": self.redact(message)]
                var data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
                data.append(10)
                if self.byteCount > 0 && self.byteCount + UInt64(data.count) > self.maximumBytes {
                    try self.rotate()
                }
                try self.handle?.write(contentsOf: data)
                self.byteCount += UInt64(data.count)
            } catch {
                self.writeFailures += 1
                try? self.handle?.close(); self.handle = nil
                if self.writeFailures == 1 { NSLog("[ETLog] event=WRITE_FAILED") }
            }
        }
    }
    private func redact(_ message: String) -> String {
        contextLock.lock(); let secrets = secrets.sorted { $0.count > $1.count }; contextLock.unlock()
        var result = message
        for secret in secrets { result = result.replacingOccurrences(of: secret, with: "<redacted>") }
        result = result.replacingOccurrences(of: #"(?i)(network_secret|password|authorization|rikey|pin|token)\s*[:=]\s*("[^"]*"|'[^']*'|[^\s,;]+)"#,
            with: "$1=<redacted>", options: .regularExpression)
        result = result.replacingOccurrences(of: #"(://)[^/\s@]+@"#, with: "$1<redacted>@", options: .regularExpression)
        return String(result.prefix(16384))
    }
    private var current: URL { directory.appendingPathComponent("current.log") }
    private func openIfNeeded() throws {
        guard handle == nil else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: current.path) { FileManager.default.createFile(atPath: current.path, contents: nil) }
        handle = try FileHandle(forWritingTo: current)
        byteCount = try handle!.seekToEnd()
    }
    private func archives() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("segment-") && $0.pathExtension == "log" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    private func rotate() throws {
        try handle?.synchronize(); try handle?.close(); handle = nil
        let stamp = String(format: "%.6f", Date().timeIntervalSince1970)
        try FileManager.default.moveItem(at: current, to: directory.appendingPathComponent("segment-\(stamp)-\(UUID().uuidString).log"))
        let old = try archives()
        for url in old.prefix(max(0, old.count - retainedFiles + 1)) { try FileManager.default.removeItem(at: url) }
        try openIfNeeded()
    }
    func snapshot(completion: @escaping (Result<URL, Error>) -> Void) {
        append("[ETLog] event=EXPORT_REQUEST")
        queue.async {
            do {
                try self.openIfNeeded(); try self.handle?.synchronize()
                let exports = FileManager.default.temporaryDirectory.appendingPathComponent("EasyTierLogExports", isDirectory: true)
                try FileManager.default.createDirectory(at: exports, withIntermediateDirectories: true)
                // Keep only a few disposable export copies; persistent source logs remain.
                let previous = try FileManager.default.contentsOfDirectory(at: exports, includingPropertiesForKeys: nil).sorted { $0.lastPathComponent < $1.lastPathComponent }
                for url in previous.prefix(max(0, previous.count - 2)) { try? FileManager.default.removeItem(at: url) }
                let name = "VoidLink-Stability-\(self.formatter.string(from: Date()).replacingOccurrences(of: ":", with: "-"))-\(UUID().uuidString.prefix(6)).log"
                let target = exports.appendingPathComponent(name)
                FileManager.default.createFile(atPath: target.path, contents: nil)
                let output = try FileHandle(forWritingTo: target)
                defer { try? output.close() }
                let header: [String: Any] = ["type": "export_metadata", "format": "jsonl", "write_failures": self.writeFailures,
                    "retention_bytes": self.maximumBytes * UInt64(self.retainedFiles), "note": "Bounded rolling history; native log gaps are explicitly reported. Video network drops are frames, not UDP packet loss."]
                var data = try JSONSerialization.data(withJSONObject: header, options: [.sortedKeys]); data.append(10)
                try output.write(contentsOf: data)
                for source in try self.archives() + [self.current] {
                    let input = try FileHandle(forReadingFrom: source)
                    defer { try? input.close() }
                    while let chunk = try input.read(upToCount: 512 * 1024), !chunk.isEmpty { try output.write(contentsOf: chunk) }
                }
                try output.synchronize()
                completion(.success(target))
            } catch { completion(.failure(error)) }
        }
    }
}

func easyTierLog(_ format: String, _ arguments: CVarArg...) {
    let message = String(format: format, arguments: arguments)
    NSLog("%@", message)
    EasyTierStabilityLog.shared.append(message)
}

#if canImport(UIKit) && !os(tvOS)
import UIKit
#endif

#if canImport(UIKit) && !os(tvOS)
@objc(EasyTierLogExporter) final class EasyTierLogExporter: NSObject {
    @objc(presentFrom:anchor:)
    static func present(from presenter: UIViewController, anchor: UIBarButtonItem) {
        anchor.isEnabled = false
        EasyTierStabilityLog.shared.snapshot { [weak presenter, weak anchor] result in
            DispatchQueue.main.async {
                anchor?.isEnabled = true
                guard let presenter, presenter.viewIfLoaded?.window != nil else { return }
                switch result {
                case .success(let url):
                    let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
                    picker.popoverPresentationController?.barButtonItem = anchor
                    presenter.present(picker, animated: true)
                case .failure(let error):
                    let alert = UIAlertController(title: LocalizationHelper.localizedString(forKey: "Log Export Failed"),
                        message: error.localizedDescription, preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: LocalizationHelper.localizedString(forKey: "Ok"), style: .default))
                    presenter.present(alert, animated: true)
                }
            }
        }
    }
}
#endif

/// Temporary, console-only foreground recovery diagnostics. Never log raw TOML,
/// secrets, certificates or key material; no persistent file logger is enabled.
func etResumeLog(_ event: String, _ details: String) {
    // NSLog("[ETResume] event=%@ %@", event, details)
}
