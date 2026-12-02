import Foundation

// FS reference: edd3e438, clipboard bridge + file_transfer/file_transfer_pull.
enum FSClipboardError: LocalizedError {
    case invalid(String)
    var errorDescription: String? {
        switch self { case .invalid(let message): return message }
    }
}

enum FSClipboardWire {
    static let maxFrame = 65_500
    static let maxBlob = 64 * 1024 * 1024
    static let fileOfferMIME = "application/vnd.sunshine.file-offer+json"
    static let maxJSONInteger: UInt64 = 9_007_199_254_740_991

    static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) != nil
    }

    static func encode(kind: UInt8, payload: Data, token: UInt32 = 0) throws -> Data {
        guard (1...5).contains(kind), payload.count <= maxFrame - 10 else {
            throw FSClipboardError.invalid("Clipboard message is too large")
        }
        var frame = Data([1, kind])
        for value in [token, UInt32(payload.count)] {
            frame.append(contentsOf: (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) })
        }
        frame.append(payload)
        return frame
    }

    static func decode(_ frame: Data) throws -> (kind: UInt8, token: UInt32, payload: Data) {
        let bytes = [UInt8](frame.prefix(10))
        guard frame.count >= 10, frame.count <= maxFrame, bytes[0] == 1,
              (1...5).contains(bytes[1]) else { throw FSClipboardError.invalid("Invalid clipboard frame") }
        func uint32(_ offset: Int) -> UInt32 {
            (0..<4).reduce(0) { $0 | UInt32(bytes[offset + $1]) << ($1 * 8) }
        }
        guard uint32(6) == frame.count - 10 else { throw FSClipboardError.invalid("Invalid clipboard length") }
        return (bytes[1], uint32(2), Data(frame.dropFirst(10)))
    }

    static func validatePath(_ path: String) throws {
        guard !path.isEmpty, path.utf16.count <= 259 else { throw FSClipboardError.invalid("Invalid file path") }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        for part in parts {
            let component = String(part)
            let base = component.split(separator: ".", omittingEmptySubsequences: false).first.map(String.init) ?? ""
            guard !component.isEmpty, component != ".", component != "..",
                  !component.hasSuffix("."), !component.hasSuffix(" "),
                  component.unicodeScalars.allSatisfy({ $0.value >= 32 && !"\\:*?\"<>|".unicodeScalars.contains($0) }),
                  !matches(base.uppercased(), "^(CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])$") else {
                throw FSClipboardError.invalid("Unsupported file name: \(component)")
            }
        }
    }

    static func pathKey(_ path: String) -> String {
        path.precomposedStringWithCanonicalMapping.lowercased()
    }

    static func identifier() -> String {
        (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "").lowercased()
    }
}

struct FSFileEntry: Codable, Equatable {
    let path: String
    let size: UInt64
    let dir: Bool
    let mtime: Int64?
}

struct FSFileOffer {
    let id: String
    let entries: [FSFileEntry]
    let legacy: Bool
    let total: UInt64
    let expires: Date

    static func parse(_ data: Data, now: Date = Date()) throws -> FSFileOffer {
        struct Manifest: Decodable {
            var id: String
            var type: String?
            var version: Int?
            var files: [FSFileEntry]?
            var name: String?
            var size: UInt64?
            var download_url: String?
            var total_size: UInt64?
            var expires_in: UInt64?
        }
        guard data.count <= FSClipboardWire.maxBlob else { throw FSClipboardError.invalid("File list is too large") }
        let value = try JSONDecoder().decode(Manifest.self, from: data)
        guard FSClipboardWire.matches(value.id, "^[0-9a-f]{64}$"),
              value.type == nil || ["file", "files"].contains(value.type!),
              value.version == nil || value.version == 2 else { throw FSClipboardError.invalid("Invalid file offer") }
        let legacy = value.files == nil
        let entries: [FSFileEntry]
        if let files = value.files { entries = files }
        else {
            guard value.type != "files", let name = value.name, !name.contains("/"), let size = value.size,
                  value.download_url == "/api/v1/file-transfer/\(value.id)" else {
                throw FSClipboardError.invalid("Invalid single-file offer")
            }
            entries = [FSFileEntry(path: name, size: size, dir: false, mtime: nil)]
        }
        guard !entries.isEmpty, entries.count <= 10_000 else { throw FSClipboardError.invalid("Too many files") }
        var seen = Set<String>(), directories = Set<String>()
        var total: UInt64 = 0
        for entry in entries {
            try FSClipboardWire.validatePath(entry.path)
            let key = FSClipboardWire.pathKey(entry.path)
            guard seen.insert(key).inserted, entry.size <= FSClipboardWire.maxJSONInteger,
                  !entry.dir || entry.size == 0 else { throw FSClipboardError.invalid("Invalid or duplicate file") }
            let parent = entry.path.split(separator: "/").dropLast().joined(separator: "/")
            guard parent.isEmpty || directories.contains(FSClipboardWire.pathKey(parent)) else {
                throw FSClipboardError.invalid("Missing parent folder")
            }
            guard total <= FSClipboardWire.maxJSONInteger - entry.size else { throw FSClipboardError.invalid("Files are too large") }
            total += entry.size
            if entry.dir { directories.insert(key) }
        }
        guard value.total_size == nil || value.total_size == total else { throw FSClipboardError.invalid("Invalid total size") }
        return FSFileOffer(id: value.id, entries: entries, legacy: legacy, total: total,
                           expires: now.addingTimeInterval(TimeInterval(min(value.expires_in ?? 3600, 3600))))
    }

    func route(index: Int) -> String {
        "/api/v1/file-transfer/\(id)" + (legacy ? "" : "/\(index)")
    }
}

struct FSFilePull: Decodable {
    let ticket: String
    let id: String
    let index: Int
    let offset: UInt64
    let length: UInt64

    static func parse(_ data: Data) throws -> FSFilePull {
        let pull = try JSONDecoder().decode(FSFilePull.self, from: data)
        guard FSClipboardWire.matches(pull.ticket, "^[0-9a-f]{32}$"),
              FSClipboardWire.matches(pull.id, "^[0-9a-f]{64}$"),
              (0..<10_000).contains(pull.index), pull.offset <= FSClipboardWire.maxJSONInteger,
              pull.length > 0, pull.length <= 4 * 1024 * 1024 else { throw FSClipboardError.invalid("Invalid file chunk request") }
        return pull
    }
}

// Average pacing debt, shared by downloads and uploads. 0 disables the debug cap.
struct FSClipboardPacing {
    static func delay(bytes: Int64, elapsed: TimeInterval, bytesPerSecond: Int64) -> TimeInterval {
        guard bytesPerSecond > 0 else { return 0 }
        return max(0, Double(bytes) / Double(bytesPerSecond) - elapsed)
    }
}

// Unique acknowledged bytes: seeks, retries and overlapping chunk pulls must not
// make a progress bar claim an entire file was sent after reading its last byte.
struct FSFileProgress {
    private var ranges: [Int: [Range<UInt64>]] = [:]
    var bytes: UInt64 { ranges.values.flatMap { $0 }.reduce(0) { $0 + $1.upperBound - $1.lowerBound } }
    mutating func record(index: Int, offset: UInt64, length: UInt64) {
        guard length > 0, offset <= FSClipboardWire.maxJSONInteger,
              length <= FSClipboardWire.maxJSONInteger - offset else { return }
        let sorted = ((ranges[index] ?? []) + [offset..<(offset + length)]).sorted { $0.lowerBound < $1.lowerBound }
        var merged: [Range<UInt64>] = []
        for range in sorted {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else { merged.append(range) }
        }
        ranges[index] = merged
    }
    func including(index: Int, offset: UInt64, length: UInt64) -> UInt64 {
        var copy = self
        copy.record(index: index, offset: offset, length: length)
        return copy.bytes
    }
}

final class FSClipboardCancellation {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    func check() throws {
        lock.lock(); let value = cancelled; lock.unlock()
        if value { throw FSClipboardError.invalid("Transfer cancelled") }
    }
}

/// Byte budget for short disk-write ticks. Idle time earns at most 100 ms of
/// credit, so network buffering or stalls cannot turn into seconds-long bursts.
struct FSClipboardDownloadBudget {
    private let rate: Int64
    private let capacity: Double
    private var credit: Double = 0
    private var previousTime: TimeInterval
    init(bytesPerSecond: Int64, now: TimeInterval) {
        rate = max(0, bytesPerSecond)
        capacity = max(1, min(Double(max(0, bytesPerSecond)) * 0.1, 4 * 1024 * 1024))
        previousTime = now
    }
    mutating func take(available: Int, at now: TimeInterval) -> Int {
        guard rate > 0 else { return available }
        credit = min(capacity, credit + max(0, now - previousTime) * Double(rate))
        previousTime = max(previousTime, now)
        let bytes = Int(min(Double(available), floor(credit)))
        credit -= Double(bytes)
        return bytes
    }
}
