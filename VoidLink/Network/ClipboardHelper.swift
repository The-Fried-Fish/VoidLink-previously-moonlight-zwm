//
//  ClipboardHelper.swift
//  VoidLink
//
//  Created by True砖家 on 2026/12/2.
//  Copyright © 2026 True砖家 on Bilibili. All rights reserved.
//

import Foundation

/// The latest RTSP clipboard advertisement belongs to a specific host. Serverinfo
/// does not expose these flags; unknown hosts must not inherit another host's bits.
struct FSClipboardHostCapabilities: Codable {
    let text: Bool
    let image: Bool
    var supportsSettings: Bool {
#if os(tvOS)
        return false
#else
        return text && image
#endif
    }
    static func load(for hostID: String, defaults: UserDefaults = .standard) -> Self {
        guard !hostID.isEmpty, let data = defaults.data(forKey: "VoidLink.clipboard.capabilities." + hostID),
              let value = try? JSONDecoder().decode(Self.self, from: data) else { return Self(text: false, image: false) }
        return value
    }
    func save(for hostID: String, defaults: UserDefaults = .standard) {
        guard !hostID.isEmpty, let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: "VoidLink.clipboard.capabilities." + hostID)
    }
}

/// Defaults belong to a host. Session-only changes never write these values back.
struct FSClipboardHostPreferences {
    var textImagesEnabled = true
    var filesEnabled = false // Incoming host offers only; explicit sending is independent.
    var largeTransferLimitMBps: Double = 10

    static let transferRateRange: ClosedRange<Double> = 0.2...100
    static func clampedRate(_ value: Double) -> Double {
        value.isFinite ? min(transferRateRange.upperBound, max(transferRateRange.lowerBound, value)) : 10
    }
    var bytesPerSecond: Int64 { Int64((Self.clampedRate(largeTransferLimitMBps) * 1_000_000).rounded()) }
    var effectiveTextImagesEnabled: Bool {
#if os(tvOS)
        return false
#else
        return textImagesEnabled
#endif
    }
    var effectiveFilesEnabled: Bool {
#if os(tvOS)
        return false
#else
        return filesEnabled
#endif
    }

}

struct FSClipboardSessionPolicy {
    let textImagesEnabled: Bool
    private(set) var filesEnabled: Bool
    let bytesPerSecond: Int64
    init(preferences: FSClipboardHostPreferences) {
        textImagesEnabled = preferences.effectiveTextImagesEnabled
        filesEnabled = preferences.effectiveFilesEnabled
        bytesPerSecond = preferences.bytesPerSecond
    }
    var fileSendingEnabled: Bool {
#if os(tvOS)
        return false
#else
        return true
#endif
    }
    func acceptsIncoming(kind: UInt8, referenceMIME: String? = nil) -> Bool {
        switch kind {
        case 1, 2: return textImagesEnabled
        case 3: return referenceMIME == FSClipboardWire.fileOfferMIME ? filesEnabled : textImagesEnabled
        case 4: return filesEnabled
        case 5: return fileSendingEnabled // The host is pulling a file offered by this client.
        default: return false
        }
    }

    mutating func toggleFiles() {
#if os(tvOS)
        filesEnabled = false
#else
        filesEnabled.toggle()
#endif
    }
}

/// Observes clipboard changes during a streaming session. UIKit dependencies are
/// supplied by the session so foreground recovery and echo suppression can be tested.
final class FSClipboardChangeMonitor {
    private let center: NotificationCenter
    private let changeNotifications: [Notification.Name]
    private let activationNotification: Notification.Name
    private let isActive: () -> Bool
    private let changeCount: () -> Int
    private let onChange: () -> Void
    private let syncOnStart: Bool
    private var observers: [NSObjectProtocol] = []
    private var lastChangeCount: Int?
    private var pendingOwnChangeCount: Int?
    private var initialSyncPending = false
    private var writingClipboard = false

    init(center: NotificationCenter = .default, changeNotifications: [Notification.Name],
         activationNotification: Notification.Name, isActive: @escaping () -> Bool,
         changeCount: @escaping () -> Int, syncOnStart: Bool = true, onChange: @escaping () -> Void) {
        self.center = center
        self.changeNotifications = changeNotifications
        self.activationNotification = activationNotification
        self.isActive = isActive
        self.changeCount = changeCount
        self.onChange = onChange
        self.syncOnStart = syncOnStart
    }

    deinit { observers.forEach(center.removeObserver) }

    func start() {
        guard observers.isEmpty else { return }
        lastChangeCount = changeCount()
        initialSyncPending = syncOnStart
        for name in changeNotifications + [activationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.inspectClipboard()
            })
        }
        inspectClipboard()
    }

    func stop() {
        observers.forEach(center.removeObserver)
        observers.removeAll()
        initialSyncPending = false
        pendingOwnChangeCount = nil
    }

    /// Manual sends also consume the current change, so its notification won't resend it.
    func recordCurrentChange() {
        lastChangeCount = changeCount()
        pendingOwnChangeCount = nil
        initialSyncPending = false
    }

    /// A remote clipboard write must not become a local copy sent back to the host.
    func performOwnWrite(_ write: () -> Void) {
        let before = changeCount()
        writingClipboard = true
        write()
        writingClipboard = false
        let after = changeCount()
        lastChangeCount = after
        initialSyncPending = false
        // UIKit can defer incrementing changeCount until the event loop ends.
        // Consume that one deferred increment, while preserving subsequent local copies.
        pendingOwnChangeCount = after == before ? before &+ 1 : nil
    }

    private func inspectClipboard() {
        guard !observers.isEmpty, !writingClipboard, isActive() else { return }
        let count = changeCount()
        guard initialSyncPending || count != lastChangeCount else { return }
        if count == pendingOwnChangeCount {
            lastChangeCount = count
            pendingOwnChangeCount = nil
            initialSyncPending = false
            return
        }
        lastChangeCount = count
        pendingOwnChangeCount = nil
        initialSyncPending = false
        onChange()
    }
}

/// A monotonic deadline keeps the receive prompt independent of timer jitter.
struct FSClipboardReceiveTiming {
    let startedAt: TimeInterval
    func remainingSeconds(at now: TimeInterval) -> Int { max(0, Int(ceil(10 - (now - startedAt)))) }
}

struct FSClipboardDownloadMeter {
    let total: UInt64
    private(set) var completed: UInt64 = 0
    private var samples: [(time: TimeInterval, bytes: UInt64)]
    private(set) var bytesPerSecond: Double = 0
    init(total: UInt64, now: TimeInterval) { self.total = total; samples = [(now, 0)] }
    mutating func record(_ bytes: UInt64) { completed = min(total, max(completed, bytes)) }
    mutating func sample(at now: TimeInterval) {
        guard let previous = samples.last, now - previous.time >= 0.2 else { return }
        samples.append((now, completed))
        let cutoff = now - 1
        while samples.count > 2, samples[1].time <= cutoff { samples.removeFirst() }
        guard let baseline = samples.first, now > baseline.time else { return }
        bytesPerSecond = Double(completed - baseline.bytes) / (now - baseline.time)
    }
    var fraction: Float { total == 0 ? 1 : Float(Double(completed) / Double(total)) }
    var megabytesPerSecond: Double { bytesPerSecond / 1_000_000 }
}

/// Writes into the folder chosen with an opening document picker. No export picker
/// is used. All filesystem work and scope release run on the session's I/O queue.
final class FSClipboardFolderWriter {
    private let folder: URL
    private var scoped: Bool
    private var paths: [String] = []
    private var createdDirectories: [String] = []
    private var createdFiles: [String] = []
    private var closed = false

    init(folder: URL) {
        self.folder = folder
        scoped = folder.startAccessingSecurityScopedResource()
    }
    deinit { if scoped { folder.stopAccessingSecurityScopedResource() } }

    func prepare(offer: FSFileOffer, cancellation: FSClipboardCancellation) throws {
        try cancellation.check()
        try coordinate { root in
            guard try root.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
                throw FSClipboardError.invalid("The selected destination is not a folder")
            }
            var roots: [String: String] = [:]
            var reserved = Set<String>()
            for entry in offer.entries where !entry.path.contains("/") {
                var name = entry.path, suffix = 2
                while FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path) || reserved.contains(FSClipboardWire.pathKey(name)) {
                    name = Self.collisionName(entry.path, directory: entry.dir, suffix: suffix)
                    suffix += 1
                }
                reserved.insert(FSClipboardWire.pathKey(name)); roots[entry.path] = name
            }
            for entry in offer.entries {
                try cancellation.check()
                try FSClipboardWire.validatePath(entry.path)
                let components = entry.path.split(separator: "/").map(String.init)
                guard let first = components.first, let mapped = roots[first] else { throw FSClipboardError.invalid("Invalid file hierarchy") }
                let relative = ([mapped] + components.dropFirst()).joined(separator: "/")
                let destination = root.appendingPathComponent(relative)
                if entry.dir {
                    // Every directory belongs to a newly allocated root, never an existing user folder.
                    guard !FileManager.default.fileExists(atPath: destination.path) else { throw FSClipboardError.invalid("Destination already exists") }
                    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
                    createdDirectories.append(relative)
                }
                paths.append(relative)
            }
        }
    }

    func store(_ temporaryFile: URL, index: Int, cancellation: FSClipboardCancellation) throws {
        try cancellation.check()
        guard paths.indices.contains(index), !closed else { throw FSClipboardError.invalid("File transfer session ended") }
        try coordinate { root in
            try cancellation.check()
            let target = root.appendingPathComponent(paths[index])
            guard !FileManager.default.fileExists(atPath: target.path) else { throw FSClipboardError.invalid("Destination already exists") }
            // FileManager moves across volumes too. Coordination materializes provider-backed folders.
            try FileManager.default.moveItem(at: temporaryFile, to: target)
            createdFiles.append(paths[index])
        }
    }

    func close(removingPartialFiles: Bool) {
        guard !closed else { return }
        closed = true
        if removingPartialFiles {
            try? coordinate { root in
                for file in createdFiles.reversed() { try? FileManager.default.removeItem(at: root.appendingPathComponent(file)) }
                // Only remove empty directories, preserving anything added by the user during a transfer.
                for path in createdDirectories.reversed() {
                    let directory = root.appendingPathComponent(path)
                    if (try? FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty) == true {
                        try? FileManager.default.removeItem(at: directory)
                    }
                }
            }
        }
        if scoped { folder.stopAccessingSecurityScopedResource(); scoped = false }
    }

    private func coordinate(_ operation: (URL) throws -> Void) throws {
        var coordinationError: NSError?, operationError: Error?
        NSFileCoordinator().coordinate(writingItemAt: folder, options: .forMerging, error: &coordinationError) { root in
            do { try operation(root) } catch { operationError = error }
        }
        if let error = operationError ?? coordinationError { throw error }
    }

    static func collisionName(_ name: String, directory: Bool, suffix: Int) -> String {
        guard !directory, let dot = name.lastIndex(of: "."), dot != name.startIndex else { return "\(name) (\(suffix))" }
        return "\(name[..<dot]) (\(suffix))\(name[dot...])"
    }
}

#if canImport(UIKit) && !os(tvOS)
import UIKit
import UniformTypeIdentifiers
import ImageIO

@objc final class FoundationClipboardSession: NSObject {
    @objc private(set) static var current: FoundationClipboardSession?
    private let http: FSClipboardHTTP
    fileprivate let hostID: String
    private var policy: FSClipboardSessionPolicy
    private let io = DispatchQueue(label: "VoidLink.FoundationClipboard.files", qos: .utility)
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("VoidLink-FS-session-\(UUID().uuidString)", isDirectory: true)
    private var active = false
    private var ended = false
    private var clipboardMonitor: FSClipboardChangeMonitor?
    private var expiryTimer: Timer?
    private var transferEpoch = UUID()
    private var incomingOfferEpoch = UUID()
    private var revision: UInt64 = 0
    private var clipboardToken: UInt32 = 0
    private var clipboardText: Data?
    private var clipboardPNG: Data?
    private var clipboardApply: DispatchWorkItem?
    private var receivedOffer: FSFileOffer?
    private var offers: [LocalOffer] = []
    private var pendingPulls = Set<String>()
    private var receiveJob: FSClipboardReceiveJob?
    private var sendJob: FSClipboardSendJob?
    private var fileTransferUI: FSClipboardFileTransferUI?
    private var receiving: Bool { receiveJob != nil }
    private var preparing = false
    private var filePreparation: FSClipboardCancellation?
    private var uploadedProgress = FSFileProgress()
    private var sendingOfferID: String?
    var available: Bool { active && !ended }
    var fileReceiveEnabled: Bool { available && policy.filesEnabled }
    var textImageSyncEnabled: Bool { available && policy.textImagesEnabled }
    var canSendFiles: Bool { available && policy.fileSendingEnabled }
    var canChooseFiles: Bool { canSendFiles && !preparing }

    struct LocalOffer {
        let manifest: FSFileOffer
        let urls: [URL]
    }

    @objc(initWithConfig:)
    init(config: StreamConfiguration) {
        hostID = config.hostUUID ?? config.host ?? ""
        policy = FSClipboardSessionPolicy(preferences: DataManager().hostClipboardPreferences(forHostUUID: config.hostUUID ?? ""))
        http = FSClipboardHTTP(address: config.host, httpsPort: config.httpsPort, serverCert: config.serverCert)!
        http.requiresPinnedServer = true
        http.transferRateLimitBytesPerSecond = policy.bytesPerSecond
        super.init()
    }

    @objc func start() {
        DispatchQueue.main.async { [self] in
            guard !self.ended, self.clipboardMonitor == nil else { return }
            let capabilities = FoundationClipboardUI.negotiatedCapabilities()
            capabilities.save(for: self.hostID)
            self.active = capabilities.text || capabilities.image
            FoundationClipboardSession.current = self
            FoundationClipboardUI.refreshHostFileCopyWidgets()
            self.expiryTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.expireOffers() }
            if self.textImageSyncEnabled { self.startClipboardSync() }
        }
    }

    @objc func stop() {
        stop(completion: nil)
    }

    // Native termination callbacks must never synchronously wait for UIKit.
    // Connection chains native teardown after this completion so clipboard
    // producers are stopped before common-c's input queues are destroyed.
    @objc(stopWithCompletion:)
    func stop(completion: (() -> Void)?) {
        let cleanup = { [self] in
            finish()
            completion?()
        }
        if Thread.isMainThread { cleanup() }
        else { DispatchQueue.main.async(execute: cleanup) }
    }

    private func finish() {
        guard !ended else { return }
        ended = true; active = false; revision &+= 1
        filePreparation?.cancel(); filePreparation = nil
        clipboardMonitor?.stop(); clipboardMonitor = nil
        expiryTimer?.invalidate(); expiryTimer = nil
        clipboardApply?.cancel(); clipboardApply = nil
        http.stop()
        transferEpoch = UUID()
        cancelActiveDownload()
        fileTransferUI?.finishSession(); fileTransferUI = nil
        sendJob = nil
        offers.removeAll(); receivedOffer = nil
        if FoundationClipboardSession.current === self { FoundationClipboardSession.current = nil }
        FoundationClipboardUI.refreshHostFileCopyWidgets()
        let directory = root
        io.async { try? FileManager.default.removeItem(at: directory) }
    }


    private func removeOfferFiles(_ offer: LocalOffer) {
        guard let url = offer.urls.first else { return }
        var directory = url
        for _ in offer.manifest.entries[0].path.split(separator: "/") { directory.deleteLastPathComponent() }
        let obsolete = directory
        io.async { try? FileManager.default.removeItem(at: obsolete) }
    }

    private func expireOffers() {
        let expired = offers.filter { $0.manifest.expires <= Date() }
        offers.removeAll { $0.manifest.expires <= Date() }
        expired.forEach(removeOfferFiles)
        if let job = sendJob, expired.contains(where: { $0.manifest.id == job.id }) {
            finishSending(for: job.id, error: FSClipboardError.invalid("The file offer has expired. Choose files again."))
        }
    }

    private func fail(_ error: Error) {
        guard available else { return }
        NSLog("Foundation clipboard: %@", error.localizedDescription)
    }
    private func ensureActive() throws {
        guard active && !ended else { throw FSClipboardError.invalid("Clipboard session unavailable") }
    }

    func toggleFileSyncForSession() {
        guard available else { return }
        policy.toggleFiles()
        incomingOfferEpoch = UUID()
        if !policy.filesEnabled {
            receivedOffer = nil
            fileTransferUI?.suppressIncomingOffers()
        }
        FoundationClipboardUI.refreshHostFileCopyWidgets()
    }

    func cancelFileTransfers() {
        guard available else { return }
        transferEpoch = UUID()
        sendJob = nil
        fileTransferUI?.cancelTransferUI()
        // Invalidate job identity before HTTP cancellation callbacks can run.
        cancelActiveDownload()
        http.cancelTransfers(category: .files)
        filePreparation?.cancel(); filePreparation = nil
        preparing = false; pendingPulls.removeAll()
        offers.forEach(removeOfferFiles); offers.removeAll()
        receivedOffer = nil; uploadedProgress = FSFileProgress(); sendingOfferID = nil
    }

    private func startClipboardSync() {
        let monitor = FSClipboardChangeMonitor(
            changeNotifications: [UIPasteboard.changedNotification, UIPasteboard.removedNotification],
            activationNotification: UIApplication.didBecomeActiveNotification,
            isActive: { UIApplication.shared.applicationState == .active },
            changeCount: { UIPasteboard.general.changeCount },
            syncOnStart: GenericUtils.hasShownClipboardReadAuthorizationTip(),
            onChange: { [weak self] in self?.sendClipboard() }
        )
        clipboardMonitor = monitor
        // Before the first guidance prompt, wait for an actual clipboard change.
        // Afterwards retain the existing initial sync and foreground recovery.
        monitor.start()
    }

    private func sendClipboard() {
        guard textImageSyncEnabled, FoundationClipboardUI.canReadSystemClipboard(beforeContinuing: { [weak self] in
            self?.sendClipboard()
        }) else { return }
        do { try ensureActive() } catch { fail(error); return }
        clipboardMonitor?.recordCurrentChange()
        revision &+= 1
        let rev = revision
        // Do not turn local file URLs into text or send their paths to the host.
        if UIPasteboard.general.hasURLs, UIPasteboard.general.urls?.contains(where: { $0.isFileURL }) == true {
            return
        }
        if UIPasteboard.general.hasImages {
            guard LiGetHostFeatureFlags() & UInt32(LI_FF_CLIPBOARD_IMAGE) != 0,
                  let image = UIPasteboard.general.image,
                  image.size.width * image.scale * image.size.height * image.scale <= 32 * 1024 * 1024 else {
                fail(FSClipboardError.invalid("Clipboard image is unsupported or too large")); return
            }
            io.async { [self] in
                let data = image.pngData()
                DispatchQueue.main.async { [self] in
                    guard self.active, rev == self.revision, let data else { return }
                    self.send(kind: 2, payload: data, mime: "image/png", revision: rev)
                }
            }
        } else if let text = UIPasteboard.general.string, !text.contains("\0") {
            guard LiGetHostFeatureFlags() & UInt32(LI_FF_CLIPBOARD_TEXT) != 0 else { return }
            send(kind: 1, payload: Data(text.utf8), mime: "text/plain;charset=utf-8", revision: rev)
        }
    }

    private func send(kind: UInt8, payload: Data, mime: String, revision rev: UInt64? = nil,
                      completion: ((Bool) -> Void)? = nil) {
        guard kind == 4 ? canSendFiles : textImageSyncEnabled else { completion?(false); return }
        let sendEpoch = transferEpoch
        if payload.count < 60_000 {
            do { try sendFrame(kind: kind, data: payload); completion?(true) }
            catch { fail(error); completion?(false) }
            return
        }
        guard payload.count <= FSClipboardWire.maxBlob else {
            fail(FSClipboardError.invalid("Clipboard content exceeds 64 MiB")); completion?(false); return
        }
        http.transfer(path: "/api/v1/clipboard/blob", body: payload, headers: ["X-Clipboard-Mime": mime], limit: 16_384, category: kind == 4 ? .files : .clipboard) { [weak self] result in
            guard let self else { if case .success(let url) = result { try? FileManager.default.removeItem(at: url) }; return }
            do {
                let url = try result.get()
                defer { try? FileManager.default.removeItem(at: url) }
                guard self.active, (kind != 4 || sendEpoch == self.transferEpoch), rev == nil || rev == self.revision else { completion?(false); return }
                let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
                guard let id = object?["id"] as? String,
                      FSClipboardWire.matches(id, "^[A-Za-z0-9_-]{1,128}$") else { throw FSClipboardError.invalid("Invalid clipboard blob") }
                let reference = try JSONSerialization.data(withJSONObject: ["id": id, "mime": mime, "size": payload.count])
                try self.sendFrame(kind: 3, data: reference)
                completion?(true)
            } catch { if self.active, kind != 4 || sendEpoch == self.transferEpoch { self.fail(error) }; completion?(false) }
        }
    }

    private func sendFrame(kind: UInt8, data: Data) throws {
        try ensureActive()
        let frame = try FSClipboardWire.encode(kind: kind, payload: data)
        let result = frame.withUnsafeBytes { LiSendClipboardData($0.bindMemory(to: UInt8.self).baseAddress, Int32(frame.count)) }
        guard result == 0 else { throw FSClipboardError.invalid("Unable to send clipboard message (\(result))") }
    }

    @objc(receiveData:)
    func receive(_ frame: Data) {
        DispatchQueue.main.async { [self] in
            guard self.active, !self.ended else { return }
            do {
                let message = try FSClipboardWire.decode(frame)
                let reference = message.kind == 3 ? try self.decodeReference(message.payload) : nil
                guard self.policy.acceptsIncoming(kind: message.kind, referenceMIME: reference?.mime) else { return }
                if message.kind == 5 { self.servePull(try FSFilePull.parse(message.payload)); return }
                // Same-token text + PNG are one compound clipboard value. File offers always replace it.
                if message.token == 0 || message.token != self.clipboardToken || message.kind == 4 {
                    self.revision &+= 1; self.clipboardText = nil; self.clipboardPNG = nil
                    self.clipboardToken = message.token
                }
                let rev = self.revision
                if let reference { self.fetchReference(reference, revision: rev) }
                else { try self.accept(kind: message.kind, data: message.payload, revision: rev) }
            } catch { self.fail(error) }
        }
    }

    private struct Reference: Decodable { let id: String; let mime: String; let size: Int64 }
    private func decodeReference(_ data: Data) throws -> Reference {
        let ref = try JSONDecoder().decode(Reference.self, from: data)
        guard FSClipboardWire.matches(ref.id, "^[A-Za-z0-9_-]{1,128}$"),
              (0...Int64(FSClipboardWire.maxBlob)).contains(ref.size),
              ["image/png", "text/plain", "text/plain;charset=utf-8", FSClipboardWire.fileOfferMIME].contains(ref.mime) else {
            throw FSClipboardError.invalid("Invalid clipboard reference")
        }
        return ref
    }

    private func fetchReference(_ ref: Reference, revision rev: UInt64) {
        let isFileOffer = ref.mime == FSClipboardWire.fileOfferMIME
        let requestEpoch = transferEpoch
        let offerEpoch = incomingOfferEpoch
        http.transfer(path: "/api/v1/clipboard/blob/\(ref.id)", limit: ref.size, exactSize: ref.size,
                      category: isFileOffer ? .files : .clipboard) { [weak self] result in
            do {
                let url = try result.get(); defer { try? FileManager.default.removeItem(at: url) }
                guard let self, self.active, rev == self.revision,
                      !isFileOffer || (requestEpoch == self.transferEpoch && offerEpoch == self.incomingOfferEpoch) else { return }
                let kind: UInt8 = ref.mime == FSClipboardWire.fileOfferMIME ? 4 : (ref.mime == "image/png" ? 2 : 1)
                try self.accept(kind: kind, data: Data(contentsOf: url), revision: rev)
            } catch {
                if let self, self.revision == rev, !isFileOffer || (requestEpoch == self.transferEpoch && offerEpoch == self.incomingOfferEpoch) { self.fail(error) }
            }
        }
    }

    private func accept(kind: UInt8, data: Data, revision rev: UInt64) throws {
        guard active, rev == revision else { return }
        switch kind {
        case 4:
            guard fileReceiveEnabled else { return }
            let offer = try FSFileOffer.parse(data)
            receivedOffer = offer
            fileTransferUI?.offer(offer)
        case 1:
            guard textImageSyncEnabled else { return }
            guard let text = String(data: data, encoding: .utf8), !text.contains("\0") else { throw FSClipboardError.invalid("Invalid clipboard text") }
            clipboardText = data
            scheduleClipboardApply(revision: rev)
        case 2:
            guard textImageSyncEnabled else { return }
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = props[kCGImagePropertyPixelWidth] as? Double,
                  let height = props[kCGImagePropertyPixelHeight] as? Double,
                  width > 0, height > 0, width * height <= 32 * 1024 * 1024,
                  CGImageSourceGetType(source) as String? == "public.png" else { throw FSClipboardError.invalid("Invalid or oversized PNG") }
            clipboardPNG = data
            scheduleClipboardApply(revision: rev)
        default: break
        }
    }

    private func scheduleClipboardApply(revision rev: UInt64) {
        clipboardApply?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.active, self.revision == rev else { return }
            self.copyHostClipboard()
        }
        clipboardApply = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    private func copyHostClipboard() {
        guard textImageSyncEnabled else { return }
        var item: [String: Any] = [:]
        if let clipboardText, let text = String(data: clipboardText, encoding: .utf8) { item[UTType.utf8PlainText.identifier] = text }
        if let clipboardPNG { item[UTType.png.identifier] = clipboardPNG }
        guard !item.isEmpty else { return }
        clipboardMonitor?.performOwnWrite {
            UIPasteboard.general.setItems([item], options: [.localOnly: true])
        }
    }

    @discardableResult
    func chooseFiles(from presenter: UIViewController, delegate: UIDocumentPickerDelegate, folders: Bool) -> UIDocumentPickerViewController? {
        guard canSendFiles, !preparing, presenter.presentedViewController == nil else { return nil }
        // Folder selection requires folder-only mode; in file mode folders remain navigable.
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: folders ? [.folder] : [.item], asCopy: false)
        picker.allowsMultipleSelection = true
        picker.delegate = delegate; picker.modalPresentationStyle = .formSheet
        // Clear the HUD and pending button highlights before the system picker takes focus.
        GamepadNavigationIllustrationHud.finishHudDetach()
        presenter.present(picker, animated: true)
        return picker
    }

    func offerFiles(_ selected: [URL]) {
        guard canSendFiles else { return }
        do { try ensureActive() } catch { fail(error); return }
        guard !selected.isEmpty, !preparing else { return }
        preparing = true
        let preparationEpoch = transferEpoch
        let cancellation = FSClipboardCancellation(); filePreparation = cancellation
        let id = FSClipboardWire.identifier(), directory = root.appendingPathComponent("outgoing-\(UUID().uuidString)")
        sendJob = FSClipboardSendJob(id: id, total: 0, phase: "Preparing files…".localized)
        fileTransferUI?.sendingStarted()
        io.async { [self] in
            do {
                var entries: [FSFileEntry] = [], urls: [URL] = []
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                func append(_ source: URL, relative: String) throws {
                    try cancellation.check()
                    let values = try source.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey])
                    guard values.isSymbolicLink != true else { throw FSClipboardError.invalid("Symbolic links cannot be sent") }
                    guard entries.count < 10_000 else { throw FSClipboardError.invalid("Too many files") }
                    try FSClipboardWire.validatePath(relative)
                    let destination = directory.appendingPathComponent(relative)
                    let isDir = values.isDirectory == true
                    guard isDir || values.isRegularFile == true else { throw FSClipboardError.invalid("Unsupported file") }
                    if isDir { try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true) }
                    else {
                        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
                            throw FSClipboardError.invalid("Unable to prepare file")
                        }
                        let input = try FileHandle(forReadingFrom: source)
                        defer { try? input.close() }
                        let output = try FileHandle(forWritingTo: destination)
                        defer { try? output.close() }
                        while true {
                            try cancellation.check()
                            guard let chunk = try input.read(upToCount: 1024 * 1024), !chunk.isEmpty else { break }
                            try output.write(contentsOf: chunk)
                        }
                    }
                    let size = isDir ? 0 : (try destination.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
                    entries.append(FSFileEntry(path: relative, size: UInt64(size), dir: isDir,
                        mtime: Int64(values.contentModificationDate?.timeIntervalSince1970 ?? 0)))
                    urls.append(destination)
                    if isDir {
                        for child in try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                            try append(child, relative: relative + "/" + child.lastPathComponent)
                        }
                    }
                }
                for url in selected {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let coordinator = NSFileCoordinator()
                    var coordinationError: NSError?, readError: Error?
                    coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &coordinationError) { readable in
                        do { try append(readable, relative: url.lastPathComponent) } catch { readError = error }
                    }
                    if let error = coordinationError ?? readError as NSError? { throw error }
                }
                struct Manifest: Encodable {
                    let version = 2; let type = "files"; let source = "clipboard"; let expires_in = 3600
                    let id: String; let total_size: UInt64; let files: [FSFileEntry]
                }
                let total = entries.reduce(UInt64(0)) { $0 + $1.size }
                let data = try JSONEncoder().encode(Manifest(id: id, total_size: total, files: entries))
                let manifest = try FSFileOffer.parse(data)
                DispatchQueue.main.async { [self] in
                    guard preparationEpoch == self.transferEpoch else { self.io.async { try? FileManager.default.removeItem(at: directory) }; return }
                    self.preparing = false
                    guard self.active else { self.io.async { try? FileManager.default.removeItem(at: directory) }; return }
                    self.expireOffers()
                    while self.offers.count >= 4 { self.removeOfferFiles(self.offers.removeFirst()) }
                    self.offers.append(LocalOffer(manifest: manifest, urls: urls))
                    self.send(kind: 4, payload: data, mime: FSClipboardWire.fileOfferMIME) { success in
                        guard self.transferEpoch == preparationEpoch, self.sendJob?.id == id else { return }
                        if success {
                            self.sendingOfferID = id; self.uploadedProgress = FSFileProgress()
                            self.sendJob = FSClipboardSendJob(id: id, total: total,
                                phase: "Paste in the host's File Explorer to start sending.".localized)
                        } else {
                            self.finishSending(for: id, error: FSClipboardError.invalid("Unable to offer files to the host"))
                        }
                    }
                }
            } catch {
                try? FileManager.default.removeItem(at: directory)
                DispatchQueue.main.async {
                    guard self.transferEpoch == preparationEpoch else { return }
                    self.preparing = false
                    if self.active { self.fail(error); self.finishSending(for: id, error: error) }
                }
            }
        }
    }

    private func servePull(_ pull: FSFilePull) {
        guard canSendFiles else { return }
        guard pendingPulls.count < 32, pendingPulls.insert(pull.ticket).inserted else { return }
        let pullEpoch = transferEpoch
        let offer = offers.first { $0.manifest.id == pull.id && $0.manifest.expires > Date() }
        let localURL = offer.flatMap { $0.urls.indices.contains(pull.index) ? $0.urls[pull.index] : nil }
        let entry = offer.flatMap { $0.manifest.entries.indices.contains(pull.index) ? $0.manifest.entries[pull.index] : nil }
        io.async { [self] in
            var data = Data(), failure: String?
            do {
                guard let localURL, let entry, !entry.dir else { throw FSClipboardError.invalid("not_found") }
                guard pull.offset <= entry.size else { throw FSClipboardError.invalid("range") }
                let handle = try FileHandle(forReadingFrom: localURL)
                defer { try? handle.close() }
                guard try handle.seekToEnd() == entry.size else { throw FSClipboardError.invalid("changed") }
                try handle.seek(toOffset: pull.offset)
                let count = Int(min(pull.length, entry.size - pull.offset))
                data = try handle.read(upToCount: count) ?? Data()
                guard data.count == count else { throw FSClipboardError.invalid("gone") }
            } catch { failure = (error as? FSClipboardError).map { _ in error.localizedDescription } ?? "gone" }
            let chunk = data, problem = failure
            DispatchQueue.main.async { [self] in
                guard self.active, self.transferEpoch == pullEpoch else { return }
                if let offer, self.sendingOfferID != pull.id || self.sendJob == nil {
                    self.sendingOfferID = pull.id; self.uploadedProgress = FSFileProgress()
                    self.sendJob = FSClipboardSendJob(id: pull.id, total: offer.manifest.total, phase: "Sending files".localized)
                    self.fileTransferUI?.sendingStarted()
                }
                if self.sendJob?.id == pull.id {
                    self.sendJob?.phase = LocalizationHelper.localizedString(forKey: "Sending %@", entry?.path ?? "")
                }
                self.http.transfer(path: "/api/v1/file-transfer/chunk/\(pull.ticket)", body: chunk,
                    headers: problem.map { ["X-File-Transfer-Error": $0] } ?? [:], limit: 16_384,
                    progress: { [weak self] _, uploaded in
                        guard let self, self.transferEpoch == pullEpoch, self.sendingOfferID == pull.id, problem == nil else { return }
                        let done = self.uploadedProgress.including(index: pull.index, offset: pull.offset, length: UInt64(uploaded))
                        if self.sendJob?.id == pull.id { self.sendJob?.meter.record(done) }
                    }) { result in
                        if case .success(let url) = result, self.transferEpoch != pullEpoch { try? FileManager.default.removeItem(at: url); return }
                        guard self.transferEpoch == pullEpoch else { return }
                        self.pendingPulls.remove(pull.ticket)
                        if case .success(let url) = result {
                            try? FileManager.default.removeItem(at: url)
                            if problem == nil, self.sendingOfferID == pull.id {
                                self.uploadedProgress.record(index: pull.index, offset: pull.offset, length: UInt64(chunk.count))
                                let done = self.uploadedProgress.bytes
                                if self.sendJob?.id == pull.id { self.sendJob?.meter.record(done) }
                                if done == offer?.manifest.total { self.finishSending(for: pull.id, error: nil) }
                            } else if let problem {
                                let error = FSClipboardError.invalid("Unable to send file: \(problem)")
                                self.fail(error)
                                if self.sendJob?.id == pull.id { self.finishSending(for: pull.id, error: error) }
                            }
                        } else if case .failure(let error) = result {
                            self.fail(error)
                            if self.sendJob?.id == pull.id { self.finishSending(for: pull.id, error: error) }
                        }
                    }
            }
        }
    }

    func attachFileTransferUI(to presenter: UIViewController) {
        guard available else { return }
        if fileTransferUI == nil { fileTransferUI = FSClipboardFileTransferUI(session: self) }
        fileTransferUI?.attach(to: presenter)
        if fileReceiveEnabled, let receivedOffer, receivedOffer.expires > Date() { fileTransferUI?.offer(receivedOffer) }
    }

    func requestSendFiles() {
        guard available else { return }
        fileTransferUI?.chooseFilesToSend()
    }

    private func finishSending(for id: String, error: Error?) {
        guard sendJob?.id == id else { return }
        sendJob = nil
        fileTransferUI?.sendingFinished(error: error)
    }

    fileprivate func sendSnapshot() -> FSClipboardTransferSnapshot? {
        guard let job = sendJob else { return nil }
        job.meter.sample(at: ProcessInfo.processInfo.systemUptime)
        return FSClipboardTransferSnapshot(progress: job.meter.total == 0 ? 0 : job.meter.fraction,
            detail: "\(Self.bytes(job.meter.completed)) / \(Self.bytes(job.meter.total))",
            speed: String(format: "%.2f MB/s", job.meter.megabytesPerSecond), phase: job.phase)
    }

    fileprivate func downloadHostFiles(_ offer: FSFileOffer, to folder: URL) {
        guard fileReceiveEnabled else { return }
        do { try ensureActive() } catch { fail(error); return }
        guard !receiving, offer.expires > Date() else {
            fileTransferUI?.downloadFinished(error: FSClipboardError.invalid("The host file offer has expired. Copy the files again.")); return
        }
        let job = FSClipboardReceiveJob(offer: offer, folder: folder)
        receiveJob = job
        fileTransferUI?.downloadStarted()
        io.async { [self] in
            do {
                try job.writer.prepare(offer: offer, cancellation: job.cancellation)
                DispatchQueue.main.async { [self] in
                    guard available, receiveJob === job else { return }
                    downloadNextFile(job, index: 0, completed: 0)
                }
            } catch {
                DispatchQueue.main.async { [self] in self.failDownload(job, error: error) }
            }
        }
    }

    private func downloadNextFile(_ job: FSClipboardReceiveJob, index: Int, completed: UInt64) {
        guard available, receiveJob === job else { return }
        guard index < job.offer.entries.count else {
            io.async { [self] in
                job.writer.close(removingPartialFiles: false)
                DispatchQueue.main.async { [self] in
                    guard self.receiveJob === job else { return }
                    receiveJob = nil
                    fileTransferUI?.downloadFinished(error: nil)
                }
            }
            return
        }
        let entry = job.offer.entries[index]
        if entry.dir {
            DispatchQueue.main.async { [self] in downloadNextFile(job, index: index + 1, completed: completed) }
            return
        }
        job.phase = LocalizationHelper.localizedString(forKey: "Receiving %@", entry.path)
        http.transfer(path: job.offer.route(index: index), limit: Int64(entry.size), exactSize: Int64(entry.size),
            progress: { [weak self] received, _ in
                guard let self, self.receiveJob === job else { return }
                job.meter.record(completed + UInt64(received))
            }) { [weak self] result in
                do {
                    let temporaryFile = try result.get()
                    guard let self, self.available, self.receiveJob === job else {
                        try? FileManager.default.removeItem(at: temporaryFile); return
                    }
                    job.phase = "Saving files…".localized
                    self.io.async { [self] in
                        defer { try? FileManager.default.removeItem(at: temporaryFile) }
                        do {
                            try job.writer.store(temporaryFile, index: index, cancellation: job.cancellation)
                            DispatchQueue.main.async { [self] in
                                guard self.receiveJob === job else { return }
                                job.meter.record(completed + entry.size)
                                self.downloadNextFile(job, index: index + 1, completed: completed + entry.size)
                            }
                        } catch {
                            DispatchQueue.main.async { [self] in self.failDownload(job, error: error) }
                        }
                    }
                } catch { self?.failDownload(job, error: error) }
            }
    }

    private func failDownload(_ job: FSClipboardReceiveJob, error: Error) {
        guard self.receiveJob === job else { return }
        receiveJob = nil; job.cancellation.cancel()
        io.async { job.writer.close(removingPartialFiles: true) }
        fail(error)
        fileTransferUI?.downloadFinished(error: error)
    }

    private func cancelActiveDownload() {
        guard let job = receiveJob else { return }
        receiveJob = nil; job.cancellation.cancel()
        io.async { job.writer.close(removingPartialFiles: true) }
        fileTransferUI?.downloadFinished(error: FSClipboardError.invalid("Transfer cancelled"))
    }

    fileprivate func receiveSnapshot() -> FSClipboardTransferSnapshot? {
        guard let job = receiveJob else { return nil }
        job.meter.sample(at: ProcessInfo.processInfo.systemUptime)
        return FSClipboardTransferSnapshot(progress: job.meter.fraction,
            detail: "\(Self.bytes(job.meter.completed)) / \(Self.bytes(job.offer.total))",
            speed: String(format: "%.2f MB/s", job.meter.megabytesPerSecond), phase: job.phase)
    }

    static func bytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(min(value, UInt64(Int64.max))), countStyle: .file)
    }
}

private struct FSClipboardTransferSnapshot {
    let progress: Float
    let detail: String
    let speed: String
    let phase: String
}

private final class FSClipboardSendJob {
    let id: String
    var meter: FSClipboardDownloadMeter
    var phase: String
    init(id: String, total: UInt64, phase: String) {
        self.id = id; self.phase = phase
        meter = FSClipboardDownloadMeter(total: total, now: ProcessInfo.processInfo.systemUptime)
    }
}

private final class FSClipboardReceiveJob {
    let offer: FSFileOffer
    let writer: FSClipboardFolderWriter
    let cancellation = FSClipboardCancellation()
    var meter: FSClipboardDownloadMeter
    var phase = "Preparing download…".localized
    init(offer: FSFileOffer, folder: URL) {
        self.offer = offer
        writer = FSClipboardFolderWriter(folder: folder)
        meter = FSClipboardDownloadMeter(total: offer.total, now: ProcessInfo.processInfo.systemUptime)
    }
}

/// A compact subview, with no full-screen backdrop or modal presentation. Only
/// touches inside this card are consumed; the rest of the stream remains usable.
private final class FSClipboardFloatingCard: UIVisualEffectView {
    private let compact = PublicUtils.isIPhone
    private var metricsRow: UIStackView?
    private let titleLabel = UILabel()
    private let summaryLabel = UILabel()
    private let countdownLabel = UILabel()
    private let speedLabel = UILabel()
    private let detailLabel = UILabel()
    private let progressView = UIProgressView(progressViewStyle: .default)
    private let acceptButton = UIButton(type: .system)
    private let dismissButton = UIButton(type: .system)
    var onAccept: (() -> Void)?
    var onDismiss: (() -> Void)?
    var onCancel: (() -> Void)?

    init() {
        super.init(effect: UIBlurEffect(style: .systemMaterial))
        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerRadius = compact ? 11 : 16; layer.masksToBounds = true
        layer.borderWidth = 0.5; layer.borderColor = UIColor.separator.cgColor
        titleLabel.font = .systemFont(ofSize: compact ? 12 : 15, weight: .semibold)
        titleLabel.numberOfLines = compact ? 1 : 2
        summaryLabel.font = .systemFont(ofSize: compact ? 10 : 13)
        summaryLabel.numberOfLines = compact ? 1 : 2
        summaryLabel.lineBreakMode = .byTruncatingMiddle
        countdownLabel.font = .monospacedDigitSystemFont(ofSize: compact ? 9 : 12, weight: .medium)
        countdownLabel.textColor = .secondaryLabel
        speedLabel.font = .monospacedDigitSystemFont(ofSize: compact ? 14 : 20, weight: .semibold)
        detailLabel.font = .monospacedDigitSystemFont(ofSize: compact ? 9.5 : 12, weight: .regular)
        detailLabel.textColor = .secondaryLabel
        detailLabel.numberOfLines = compact ? 1 : 2
        progressView.progressTintColor = .systemTeal
        acceptButton.setTitle("Receive".localized, for: .normal)
        acceptButton.setTitleColor(.tertiaryLabel, for: .disabled)
        acceptButton.titleLabel?.font = .systemFont(ofSize: compact ? 12 : 14, weight: .semibold)
        acceptButton.addTarget(self, action: #selector(accept), for: .touchUpInside)
        dismissButton.titleLabel?.font = .systemFont(ofSize: compact ? 12 : 14)
        dismissButton.addTarget(self, action: #selector(dismissCard), for: .touchUpInside)
        let buttons = UIStackView(arrangedSubviews: [acceptButton, dismissButton])
        buttons.spacing = compact ? 4 : 16
        buttons.distribution = .fillEqually
        buttons.heightAnchor.constraint(equalToConstant: compact ? 26 : 36).isActive = true
        let stack: UIStackView
        if compact {
            // Put actions in the title row to leave on-screen controls below
            // the card accessible without shrinking the file name or metrics.
            buttons.widthAnchor.constraint(equalToConstant: 92).isActive = true
            titleLabel.adjustsFontSizeToFitWidth = true; titleLabel.minimumScaleFactor = 0.8
            titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let header = UIStackView(arrangedSubviews: [titleLabel, buttons])
            header.axis = .horizontal; header.alignment = .center; header.spacing = 6
            let metrics = UIStackView(arrangedSubviews: [speedLabel, detailLabel])
            metrics.axis = .horizontal; metrics.alignment = .firstBaseline; metrics.spacing = 6
            speedLabel.adjustsFontSizeToFitWidth = true; speedLabel.minimumScaleFactor = 0.85
            speedLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            detailLabel.adjustsFontSizeToFitWidth = true; detailLabel.minimumScaleFactor = 0.75
            detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            detailLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
            metricsRow = metrics
            stack = UIStackView(arrangedSubviews: [header, summaryLabel, countdownLabel, metrics, progressView])
        } else {
            stack = UIStackView(arrangedSubviews: [titleLabel, summaryLabel, countdownLabel, speedLabel, progressView, detailLabel, buttons])
        }
        stack.axis = .vertical; stack.spacing = compact ? 3 : 8; stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        let horizontalInset: CGFloat = compact ? 10 : 16
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: horizontalInset),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -horizontalInset),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: compact ? 6 : 14),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: compact ? -6 : -12)
        ])
        accessibilityIdentifier = "clipboard.fileReceiveCard"
        acceptButton.accessibilityIdentifier = "clipboard.receiveFiles"
        dismissButton.accessibilityIdentifier = "clipboard.dismissFileCard"
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func showOffer(_ offer: FSFileOffer, remaining: Int) {
        metricsRow?.isHidden = false
        summaryLabel.numberOfLines = compact ? 1 : 2
        titleLabel.text = "Receive files from host?".localized
        let names = offer.entries.filter { !$0.path.contains("/") }.map(\.path)
        summaryLabel.text = names.prefix(3).joined(separator: ", ") + (names.count > 3 ? "…" : "")
        detailLabel.text = LocalizationHelper.localizedString(forKey: "%lld items · %@", Int64(offer.entries.count), FoundationClipboardSession.bytes(offer.total))
        detailLabel.isHidden = false
        countdownLabel.isHidden = false
        setCountdown(remaining)
        progressView.isHidden = true; speedLabel.isHidden = true; acceptButton.isHidden = false
        acceptButton.isEnabled = true
        acceptButton.setTitle("Receive".localized, for: .normal)
        dismissButton.setTitle("Cancel".localized, for: .normal)
    }
    func setCountdown(_ seconds: Int) { countdownLabel.text = LocalizationHelper.localizedString(forKey: "Closes in %d s", seconds) }
    func showProgress(_ snapshot: FSClipboardTransferSnapshot, sending: Bool) {
        metricsRow?.isHidden = false
        summaryLabel.numberOfLines = compact && !sending ? 1 : 2
        titleLabel.text = (sending ? "Sending files to host" : "Receiving host files").localized
        summaryLabel.text = snapshot.phase
        detailLabel.text = snapshot.detail; detailLabel.isHidden = false
        countdownLabel.isHidden = true; acceptButton.isHidden = false
        acceptButton.isEnabled = !sending
        acceptButton.setTitle("Cancel".localized, for: .normal)
        speedLabel.text = snapshot.speed; speedLabel.isHidden = false
        progressView.isHidden = false; progressView.setProgress(snapshot.progress, animated: true)
        dismissButton.setTitle("Dismiss".localized, for: .normal)
    }
    func showError(_ error: Error, sending: Bool = false) {
        metricsRow?.isHidden = true
        summaryLabel.numberOfLines = 2
        titleLabel.text = (sending ? "File sending failed" : "File download failed").localized
        summaryLabel.text = NSLocalizedString(error.localizedDescription, comment: "")
        countdownLabel.isHidden = true; speedLabel.isHidden = true; progressView.isHidden = true
        detailLabel.isHidden = true; acceptButton.isHidden = true
        dismissButton.setTitle("Dismiss".localized, for: .normal)
    }
    @objc private func accept() { if progressView.isHidden { onAccept?() } else { onCancel?() } }
    @objc private func dismissCard() { onDismiss?() }
}

/// Sending and receiving share picker delegation, floating cards and progress UI.
/// All file-transfer UI belongs to this session helper. StreamFrameViewController only attaches it after the connection starts.
private final class FSClipboardFileTransferUI: NSObject, UIDocumentPickerDelegate {
    private weak var session: FoundationClipboardSession?
    private weak var presenter: UIViewController?
    private var card: FSClipboardFloatingCard?
    private var timer: Timer?
    private var noticeDismissal: DispatchWorkItem?
    private var pendingOffer: FSFileOffer?
    private var promptedOffer: FSFileOffer?
    private var pickerOffer: FSFileOffer?
    private var picker: UIDocumentPickerViewController?
    private weak var sendModeSheet: UIAlertController?
    private weak var pickerPresenter: UIViewController?
    private var seenOffers: [String] = []
    private var promptTiming: FSClipboardReceiveTiming?
    private var downloading = false
    private var sending = false
    private var sendingDismissed = false
    private var pickingFilesToSend = false
    private var progressDismissed = false
    private var ended = false

    init(session: FoundationClipboardSession) { self.session = session; super.init() }
    deinit { timer?.invalidate(); noticeDismissal?.cancel() }

    func attach(to presenter: UIViewController) {
        self.presenter = presenter
        showPendingOffer()
    }

    func offer(_ offer: FSFileOffer) {
        guard !ended, offer.expires > Date(), !seenOffers.contains(offer.id) else { return }
        seenOffers.append(offer.id)
        if seenOffers.count > 16 { seenOffers.removeFirst() }
        pendingOffer = offer
        showPendingOffer()
    }

    func suppressIncomingOffers() {
        pendingOffer = nil
        if promptedOffer != nil { dismissPrompt() }
    }

    private func showPendingOffer() {
        guard !ended, !downloading, !sending, picker == nil, sendModeSheet == nil, let presenter,
              let offer = pendingOffer, offer.expires > Date(), session?.fileReceiveEnabled == true else { return }
        removeCard()
        pendingOffer = nil; promptedOffer = offer
        promptTiming = FSClipboardReceiveTiming(startedAt: ProcessInfo.processInfo.systemUptime)
        let view = mountCard(in: presenter.view)
        view.showOffer(offer, remaining: 10)
        view.onAccept = { [weak self] in
            guard let self, let offer = self.promptedOffer, let presenter = self.presenter else { return }
            self.chooseDestination(for: offer, from: presenter)
        }
        view.onDismiss = { [weak self] in self?.dismissPrompt() }
        startTimer { [weak self] in
            guard let self, let timing = self.promptTiming else { return }
            let remaining = timing.remainingSeconds(at: ProcessInfo.processInfo.systemUptime)
            if remaining == 0 { self.dismissPrompt() }
            else {
                self.card?.setCountdown(remaining)
                if let card = self.card { card.superview?.bringSubviewToFront(card) }
            }
        }
    }

    private func dismissPrompt() {
        promptedOffer = nil; promptTiming = nil
        removeCard()
    }

    func chooseFilesToSend() {
        guard !ended, picker == nil, sendModeSheet == nil, let presenter,
              presenter.presentedViewController == nil else { return }
        if downloading || sending {
            if downloading { progressDismissed = false } else { sendingDismissed = false }
            resumeTransferUI()
            return
        }
        guard session?.canChooseFiles == true else { return }
        dismissPrompt()
        let sheet = UIAlertController(title: "Send Files".localized, message: nil, preferredStyle: .actionSheet)
        for (title, folders) in [("Choose Files", false), ("Choose Folders", true)] {
            sheet.addAction(UIAlertAction(title: title.localized, style: .default) { [weak self, weak sheet] _ in
                guard let self else { return }
                AlertControllerUtil.afterActionDismissal(of: sheet) { [weak self] in
                    self?.sendModeSheet = nil
                    self?.openSendPicker(folders: folders)
                }
            })
        }
        sheet.addAction(UIAlertAction(title: "Cancel".localized, style: .cancel) { [weak self, weak sheet] _ in
            AlertControllerUtil.afterActionDismissal(of: sheet) { [weak self] in
                self?.sendModeSheet = nil
                self?.showPendingOffer()
            }
        })
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        sendModeSheet = sheet
        presenter.present(sheet, animated: true)
    }

    private func openSendPicker(folders: Bool) {
        guard !ended, !downloading, !sending, picker == nil, let presenter,
              presenter.presentedViewController == nil, session?.canChooseFiles == true else { return }
        guard let picker = session?.chooseFiles(from: presenter, delegate: self, folders: folders) else { return }
        pickingFilesToSend = true; self.picker = picker; pickerPresenter = presenter
    }

    func chooseDestination(for offer: FSFileOffer, from presenter: UIViewController) {
        guard !ended, picker == nil, !downloading, !sending, session?.fileReceiveEnabled == true else { return }
        progressDismissed = false
        guard offer.expires > Date() else {
            downloadFinished(error: FSClipboardError.invalid("The host file offer has expired. Copy the files again.")); return
        }
        // Opening a folder grants its URL. It does not export or copy any file.
        guard presenter.presentedViewController == nil else { return }
        dismissPrompt()
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = self; picker.modalPresentationStyle = .formSheet
        pickerOffer = offer; self.picker = picker; pickerPresenter = presenter
        presenter.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard controller === picker else { return }
        if pickingFilesToSend {
            pickingFilesToSend = false; picker = nil; pickerPresenter = nil
            guard !ended else { return }
            session?.offerFiles(urls)
            return
        }
        guard let offer = pickerOffer else { return }
        picker = nil; pickerOffer = nil
        guard !ended, let folder = urls.first else { return }
        if let pickerPresenter, pickerPresenter !== presenter {
            let container = pickerPresenter.navigationController ?? pickerPresenter
            container.presentingViewController?.dismiss(animated: true)
        }
        pickerPresenter = nil
        session?.downloadHostFiles(offer, to: folder)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        guard controller === picker else { return }
        picker = nil; pickerOffer = nil; pickerPresenter = nil; pickingFilesToSend = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.showPendingOffer() }
    }

    func downloadStarted() {
        guard !ended else { return }
        removeCard(); promptedOffer = nil; promptTiming = nil
        progressDismissed = false
        downloading = true
        renderProgress()
        startTimer { [weak self] in self?.renderProgress() }
    }

    func sendingStarted() {
        guard !ended else { return }
        sending = true; sendingDismissed = false
        if !downloading {
            removeCard(); promptedOffer = nil; promptTiming = nil
            renderProgress()
            startTimer { [weak self] in self?.renderProgress() }
        }
    }

    private func renderProgress() {
        guard !ended, let presenter else { return }
        let snapshot: FSClipboardTransferSnapshot?
        if downloading {
            guard !progressDismissed else { return }
            snapshot = session?.receiveSnapshot()
        } else {
            guard sending, !sendingDismissed else { return }
            snapshot = session?.sendSnapshot()
        }
        guard let snapshot else { return }
        let view = mountCard(in: presenter.view)
        view.showProgress(snapshot, sending: !downloading)
        view.onAccept = nil
        view.onCancel = { [weak self] in self?.session?.cancelFileTransfers() }
        view.onDismiss = { [weak self] in
            guard let self else { return }
            if self.downloading { self.progressDismissed = true }
            else { self.sendingDismissed = true }
            self.removeCard() // Hiding a card leaves the transfer running.
        }
    }

    func downloadFinished(error: Error?) {
        let wasDismissed = progressDismissed
        downloading = false; promptTiming = nil; promptedOffer = nil
        removeCard()
        guard !ended else { return }
        if let error, !wasDismissed { showTransferError(error, sending: false) }
        else { resumeTransferUI() }
    }

    func sendingFinished(error: Error?) {
        let wasDismissed = sendingDismissed
        sending = false
        guard !ended, !downloading else { return }
        removeCard()
        if let error, !wasDismissed { showTransferError(error, sending: true) }
        else { resumeTransferUI() }
    }

    private func resumeTransferUI() {
        guard !ended else { return }
        if sending || downloading {
            renderProgress()
            startTimer { [weak self] in self?.renderProgress() }
        } else { showPendingOffer() }
    }

    private func showTransferError(_ error: Error, sending: Bool) {
        guard !ended, let presenter else { return }
        removeCard()
        let view = mountCard(in: presenter.view)
        view.showError(error, sending: sending)
        view.onDismiss = { [weak self] in self?.removeCard(); self?.resumeTransferUI() }
        let work = DispatchWorkItem { [weak self] in self?.removeCard(); self?.resumeTransferUI() }
        noticeDismissal = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    }

    func cancelTransferUI() {
        // Closing progress here deliberately suppresses a cancellation error card.
        progressDismissed = true; sendingDismissed = true; sending = false
        pickingFilesToSend = false
        downloading = false; promptTiming = nil; promptedOffer = nil; pendingOffer = nil
        removeCard()
        sendModeSheet?.dismiss(animated: false); sendModeSheet = nil
        if let picker { picker.delegate = nil; picker.dismiss(animated: false) }
        picker = nil; pickerOffer = nil; pickerPresenter = nil
    }

    func finishSession() {
        ended = true
        removeCard()
        sendModeSheet?.dismiss(animated: false); sendModeSheet = nil
        if let picker { picker.delegate = nil; picker.dismiss(animated: false) }
        picker = nil; pickerOffer = nil; pickerPresenter = nil; pendingOffer = nil
        session = nil; presenter = nil
    }

    private func mountCard(in root: UIView) -> FSClipboardFloatingCard {
        if let card { root.bringSubviewToFront(card); return card }
        noticeDismissal?.cancel(); noticeDismissal = nil
        let view = FSClipboardFloatingCard()
        root.addSubview(view)
        let compact = PublicUtils.isIPhone
        let width = view.widthAnchor.constraint(equalToConstant: compact ? 340 * 2 / 3 : 340)
        width.priority = .defaultHigh
        let inset: CGFloat = compact ? 8 : 12
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor, constant: inset),
            view.trailingAnchor.constraint(equalTo: root.safeAreaLayoutGuide.trailingAnchor, constant: -inset),
            view.leadingAnchor.constraint(greaterThanOrEqualTo: root.safeAreaLayoutGuide.leadingAnchor, constant: inset),
            view.bottomAnchor.constraint(lessThanOrEqualTo: root.safeAreaLayoutGuide.bottomAnchor, constant: -inset),
            width
        ])
        card = view
        return view
    }

    private func startTimer(_ update: @escaping () -> Void) {
        timer?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { _ in update() }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func removeCard() {
        timer?.invalidate(); timer = nil
        noticeDismissal?.cancel(); noticeDismissal = nil
        card?.removeFromSuperview(); card = nil
    }
}

@objc final class FoundationClipboardUI: NSObject {
    // Keep the stream presenter even for unsupported hosts, so all action callers
    // (toolbox and on-screen widgets) can use the same capability check and notice.
    private static weak var streamPresenter: UIViewController?

    fileprivate static func negotiatedCapabilities() -> FSClipboardHostCapabilities {
        let flags = LiGetHostFeatureFlags()
        return FSClipboardHostCapabilities(text: flags & UInt32(LI_FF_CLIPBOARD_TEXT) != 0,
                                           image: flags & UInt32(LI_FF_CLIPBOARD_IMAGE) != 0)
    }

    static func supportsClipboardSettings(for hostID: String) -> Bool {
        guard !hostID.isEmpty else { return false }
        if FoundationClipboardSession.current?.hostID == hostID {
            return negotiatedCapabilities().supportsSettings
        }
        return FSClipboardHostCapabilities.load(for: hostID).supportsSettings
    }

    @objc static var fileSyncEnabled: Bool { FoundationClipboardSession.current?.fileReceiveEnabled ?? false }

    fileprivate static func refreshHostFileCopyWidgets() {
        for widget in OnScreenWidgetView.mapping.values where widget.cmdString == "HOSTFILECOPY" {
            widget.setupAtrributedText()
        }
    }

    fileprivate static func canReadSystemClipboard(beforeContinuing: @escaping () -> Void) -> Bool {
        GenericUtils.canReadSystemClipboard(in: streamPresenter, beforeContinuing: beforeContinuing)
    }

    @objc static func sendFiles() {
        guard let session = supportedSession() else { return }
        session.requestSendFiles()
    }

    @objc static func toggleFileSyncForSession() {
        guard let session = supportedSession() else { return }
        let previouslyEnabled = session.fileReceiveEnabled
        session.toggleFileSyncForSession()
        guard session.fileReceiveEnabled != previouslyEnabled else { return }
        let message = session.fileReceiveEnabled
            ? "You can now copy files from the host.".localized
            : "Responses to host file copy requests are now disabled.".localized
        DispatchQueue.main.async {
            let controller = (streamPresenter as? StreamFrameViewController) ?? StreamFrameViewController.sharedInstance()
            controller?.updateTransientHUDText(message, position: .center, duration: 1)
        }
    }

    private static func supportedSession() -> FoundationClipboardSession? {
        // Session availability is based on the negotiated host clipboard flags,
        // independent of the user's text/image and incoming-file preferences.
        guard let session = FoundationClipboardSession.current, session.available else {
            if let presenter = streamPresenter {
                AlertControllerUtil.autoCompletion = true
                AlertControllerUtil.showAlert(in: presenter, title: "",
                    message: "Only supports Foundation Sunshine.".localized,
                    withCancel: false, buttonTitle: "", countdown: 1)
            }
            return nil
        }
        return session
    }

    @objc(attachToStreamViewController:)
    static func attach(to presenter: UIViewController) {
        streamPresenter = presenter
        FoundationClipboardSession.current?.attachFileTransferUI(to: presenter)
    }
}
#endif
