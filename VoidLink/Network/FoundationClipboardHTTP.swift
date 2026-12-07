#if !os(tvOS)
import Foundation

/// Debug knob: bytes per second. Uploads share one budget per session; 0 = unlimited.
/// Set before starting a transfer; both receive and send progress use this cap.
enum FSClipboardDebug {
    static var transferRateLimitBytesPerSecond: Int64 = 10_000_000 // Debug fallback: 10 MB/s; 0 disables it.
}

// Reuse HttpManager's paired client identity, strict server certificate pinning,
// address/IPv6 handling and redirect rejection. Never use the WebUI admin port.
final class FSClipboardHTTP: HttpManager, URLSessionDataDelegate, @unchecked Sendable {
    enum Category: Hashable { case clipboard, files }
    // Host settings override the debug fallback for this session only.
    var transferRateLimitBytesPerSecond: Int64?
    private final class UploadBody {
        let data: Data
        let input: InputStream
        let output: OutputStream
        var offset = 0
        var provided = false
        init(data: Data) throws {
            var input: InputStream?, output: OutputStream?
            Stream.getBoundStreams(withBufferSize: 1024 * 1024, inputStream: &input, outputStream: &output)
            guard let input, let output else { throw FSClipboardError.invalid("Unable to create upload stream") }
            self.data = data; self.input = input; self.output = output
        }
    }

    private final class Pending {
        let task: URLSessionTask
        let epoch: UUID
        let category: Category
        let url: URL
        let handle: FileHandle
        let limit: Int64
        let exactSize: Int64?
        let rate: Int64
        var received: Int64 = 0 // Bytes actually committed to disk.
        var networkReceived: Int64 = 0
        var chunks: [Data] = []
        var chunkOffset = 0
        var bufferedBytes = 0
        var networkCompleted = false
        var downloadTimer: DispatchSourceTimer?
        var downloadBudget: FSClipboardDownloadBudget
        var lastProgressTime: TimeInterval = 0
        var uploaded: Int64 = 0
        var response: HTTPURLResponse?
        var failure: Error?
        var upload: UploadBody?
        var downloadPaused = false
        let progress: (Int64, Int64) -> Void
        let completion: (Result<URL, Error>) -> Void
        init(task: URLSessionTask, epoch: UUID, category: Category, url: URL, handle: FileHandle, limit: Int64, exactSize: Int64?, rate: Int64,
             progress: @escaping (Int64, Int64) -> Void, completion: @escaping (Result<URL, Error>) -> Void) {
            self.task = task; self.epoch = epoch; self.category = category; self.url = url; self.handle = handle; self.limit = limit; self.exactSize = exactSize
            self.rate = rate; self.progress = progress; self.completion = completion
            self.downloadBudget = FSClipboardDownloadBudget(bytesPerSecond: rate, now: ProcessInfo.processInfo.systemUptime)
        }
    }

    private let callbackQueue = DispatchQueue(label: "VoidLink.FoundationClipboard.HTTPS")
    private lazy var worker: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "VoidLink.FoundationClipboard.HTTPS"
        queue.maxConcurrentOperationCount = 1
        queue.underlyingQueue = callbackQueue
        return queue
    }()
    private var pending: [Int: Pending] = [:] // owned exclusively by worker
    private var uploadTimer: DispatchSourceTimer?
    private var uploadBudget: FSClipboardDownloadBudget?
    private var uploadRate: Int64 = 0
    private var uploadTurn = 0
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 24 * 3600
        config.httpMaximumConnectionsPerHost = 4
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config, delegate: self, delegateQueue: worker)
    }()
    private var epochs: [Category: UUID] = [.clipboard: UUID(), .files: UUID()] // main queue
    private var stopped = false // accessed on main

    func transfer(path: String, body: Data? = nil, headers: [String: String] = [:],
                  limit: Int64, exactSize: Int64? = nil, category: Category? = nil,
                  progress: @escaping (Int64, Int64) -> Void = { _, _ in },
                  completion: @escaping (Result<URL, Error>) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !stopped, let request = makeHTTPSRequest(path: path, queryItems: [], timeout: 60) else {
            completion(.failure(FSClipboardError.invalid("File transfer session ended"))); return
        }
        var outgoing = request
        outgoing.httpMethod = body == nil ? "GET" : "POST"
        let rate = max(0, transferRateLimitBytesPerSecond ?? FSClipboardDebug.transferRateLimitBytesPerSecond)
        let streamBody = rate > 0 && body?.isEmpty == false
        if streamBody { outgoing.setValue(String(body!.count), forHTTPHeaderField: "Content-Length") }
        else { outgoing.httpBody = body }
        outgoing.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        outgoing.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        headers.forEach { outgoing.setValue($1, forHTTPHeaderField: $0) }
        let task: URLSessionTask = streamBody ? session.uploadTask(withStreamedRequest: outgoing) : session.dataTask(with: outgoing)
        let requestCategory = category ?? (path.hasPrefix("/api/v1/file-transfer/") ? .files : .clipboard)
        let requestEpoch = epochs[requestCategory]!
        worker.addOperation {
            do {
                guard self.pending.count < 36 else { throw FSClipboardError.invalid("Too many concurrent transfers") }
                let upload = try streamBody ? UploadBody(data: body!) : nil
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("VoidLink-FS-\(UUID().uuidString)")
                guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
                    throw FSClipboardError.invalid("Unable to create transfer file")
                }
                let handle = try FileHandle(forWritingTo: url)
                let state = Pending(task: task, epoch: requestEpoch, category: requestCategory, url: url, handle: handle, limit: limit,
                    exactSize: exactSize, rate: rate, progress: progress, completion: completion)
                state.upload = upload
                self.pending[task.taskIdentifier] = state
                task.resume()
            } catch {
                task.cancel()
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    func cancelTransfers(category: Category? = nil) {
        dispatchPrecondition(condition: .onQueue(.main))
        for key in [Category.clipboard, .files] where category == nil || key == category { epochs[key] = UUID() }
        // Queue cancellation before delivering callbacks: a callback may start a new request.
        worker.addOperation {
            for state in Array(self.pending.values) where category == nil || state.category == category {
                state.task.cancel()
                self.finishRequest(state, error: FSClipboardError.invalid("File transfer cancelled"))
            }
        }
    }

    func stop() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !stopped else { return }
        stopped = true
        cancelTransfers()
        session.invalidateAndCancel() // includes suspended tasks; didComplete closes/removes files
    }

    override func urlSession(_ session: URLSession, task: URLSessionTask,
                    needNewBodyStream completionHandler: @escaping (InputStream?) -> Void) {
        guard let state = pending[task.taskIdentifier], let upload = state.upload, !upload.provided else {
            completionHandler(nil); return
        }
        upload.provided = true
        upload.output.open()
        completionHandler(upload.input)
        if uploadTimer == nil {
            if uploadBudget == nil || uploadRate != state.rate {
                uploadRate = state.rate
                uploadBudget = FSClipboardDownloadBudget(bytesPerSecond: state.rate, now: ProcessInfo.processInfo.systemUptime)
            }
            let timer = DispatchSource.makeTimerSource(queue: callbackQueue)
            uploadTimer = timer
            timer.schedule(deadline: .now(), repeating: .milliseconds(20), leeway: .milliseconds(2))
            timer.setEventHandler { [weak self] in self?.pumpUploads() }
            timer.resume()
        }
    }

    private func pumpUploads() {
        let uploads = pending.values.filter { $0.upload?.provided == true }.sorted { $0.task.taskIdentifier < $1.task.taskIdentifier }
        guard !uploads.isEmpty else { stopUploadTimerIfIdle(); return }
        // Limit the whole session, including concurrent host chunk pulls. Reading
        // from this bounded stream is the only way URLSession obtains body bytes.
        let available = uploads.reduce(0) { result, state in
            guard let upload = state.upload, upload.output.hasSpaceAvailable else { return result }
            return result + upload.data.count - upload.offset
        }
        let rate = uploads.map(\.rate).min() ?? uploadRate
        if uploadRate != rate {
            uploadRate = rate
            uploadBudget = FSClipboardDownloadBudget(bytesPerSecond: rate, now: ProcessInfo.processInfo.systemUptime)
        }
        var budget = uploadBudget?.take(available: available, at: ProcessInfo.processInfo.systemUptime) ?? 0
        let start = uploadTurn % uploads.count
        uploadTurn = (start + 1) % uploads.count
        for index in 0..<uploads.count {
            let state = uploads[(start + index) % uploads.count]
            guard let upload = state.upload else { continue }
            while budget > 0 && upload.output.hasSpaceAvailable && upload.offset < upload.data.count {
                let count = min(budget, min(16 * 1024, upload.data.count - upload.offset))
                let written = upload.data.withUnsafeBytes { bytes in
                    upload.output.write(bytes.bindMemory(to: UInt8.self).baseAddress!.advanced(by: upload.offset), maxLength: count)
                }
                if written < 0 {
                    state.task.cancel()
                    finishRequest(state, error: upload.output.streamError ?? FSClipboardError.invalid("Unable to send file data"))
                    break
                }
                guard written > 0 else { break }
                upload.offset += written; budget -= written
            }
            if upload.offset == upload.data.count { upload.output.close(); state.upload = nil }
        }
        stopUploadTimerIfIdle()
    }

    private func stopUploadTimerIfIdle() {
        guard !pending.values.contains(where: { $0.upload?.provided == true }) else { return }
        uploadTimer?.setEventHandler {}; uploadTimer?.cancel(); uploadTimer = nil
        // Preserve the shared byte budget across successive chunk requests.
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let state = pending[dataTask.taskIdentifier], let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              response.expectedContentLength < 0 || response.expectedContentLength <= state.limit,
              state.exactSize == nil || response.expectedContentLength < 0 || response.expectedContentLength == state.exactSize else {
            pending[dataTask.taskIdentifier]?.failure = FSClipboardError.invalid("File transfer rejected or file size changed (HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0))")
            completionHandler(.cancel); return
        }
        state.response = http
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let state = pending[dataTask.taskIdentifier] else { return }
        guard data.count <= state.limit - state.networkReceived else {
            state.failure = FSClipboardError.invalid("File transfer exceeded its advertised size")
            dataTask.cancel(); finishRequest(state, error: state.failure); return
        }
        state.networkReceived += Int64(data.count)
        if state.rate == 0 {
            do {
                try state.handle.write(contentsOf: data)
                state.received += Int64(data.count)
                reportProgress(state)
            } catch { dataTask.cancel(); finishRequest(state, error: error) }
            return
        }
        // Apply backpressure immediately, then commit small pieces on a short
        // timer. CFNetwork may have already delivered a large buffered batch.
        state.chunks.append(data); state.bufferedBytes += data.count
        if !state.downloadPaused { state.downloadPaused = true; dataTask.suspend() }
        if state.downloadTimer == nil {
            let timer = DispatchSource.makeTimerSource(queue: callbackQueue)
            state.downloadTimer = timer
            timer.schedule(deadline: .now(), repeating: .milliseconds(20), leeway: .milliseconds(2))
            timer.setEventHandler { [weak self, weak state] in
                guard let self, let state, self.pending[state.task.taskIdentifier] === state else { return }
                self.drainDownload(state)
            }
            timer.resume()
        }
    }

    private func drainDownload(_ state: Pending) {
        var budget = state.downloadBudget.take(available: state.bufferedBytes, at: ProcessInfo.processInfo.systemUptime)
        do {
            while budget > 0, let chunk = state.chunks.first {
                let count = min(budget, min(64 * 1024, chunk.count - state.chunkOffset))
                try state.handle.write(contentsOf: chunk.subdata(in: state.chunkOffset..<(state.chunkOffset + count)))
                state.chunkOffset += count; state.bufferedBytes -= count
                state.received += Int64(count); budget -= count
                if state.chunkOffset == chunk.count { state.chunks.removeFirst(); state.chunkOffset = 0 }
            }
            reportProgress(state)
            if state.bufferedBytes == 0 {
                state.downloadTimer?.setEventHandler {}; state.downloadTimer?.cancel(); state.downloadTimer = nil
                if state.networkCompleted { finishRequest(state, error: nil) }
                else if state.downloadPaused { state.downloadPaused = false; state.task.resume() }
            }
        } catch { state.task.cancel(); finishRequest(state, error: error) }
    }

    private func reportProgress(_ state: Pending, force: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        guard force || now - state.lastProgressTime >= 0.1 else { return }
        state.lastProgressTime = now
        let received = state.received, uploaded = state.uploaded
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.stopped, self.epochs[state.category] == state.epoch else { return }
            state.progress(received, uploaded)
        }
    }

    override func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard let state = pending[task.taskIdentifier] else { return }
        state.uploaded = totalBytesSent
        reportProgress(state)
    }

    override func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let state = pending[task.taskIdentifier] else { return }
        state.networkCompleted = true
        if let failure = state.failure ?? error { finishRequest(state, error: failure) }
        else if state.bufferedBytes == 0 { finishRequest(state, error: nil) }
        // Otherwise drainDownload owns completion after the buffered bytes reach disk.
    }

    private func finishRequest(_ state: Pending, error: Error?) {
        guard pending.removeValue(forKey: state.task.taskIdentifier) === state else { return }
        state.downloadTimer?.setEventHandler {}; state.downloadTimer?.cancel(); state.downloadTimer = nil
        state.chunks.removeAll(); state.bufferedBytes = 0
        state.upload?.output.close(); state.upload = nil
        stopUploadTimerIfIdle()
        try? state.handle.close()
        let failure = state.failure ?? error
            ?? (state.response == nil ? FSClipboardError.invalid("Missing HTTP response") : nil)
            ?? (state.exactSize != nil && state.exactSize != state.received ? FSClipboardError.invalid("Incomplete file transfer") : nil)
        if let failure {
            try? FileManager.default.removeItem(at: state.url)
            DispatchQueue.main.async { state.completion(.failure(failure)) }
        } else {
            reportProgress(state, force: true)
            // Neither direction needs a completion delay: the bytes themselves
            // have already passed through the upload or download budget.
            DispatchQueue.main.async { [self] in
                guard !self.stopped, self.epochs[state.category] == state.epoch else {
                    try? FileManager.default.removeItem(at: state.url)
                    state.completion(.failure(FSClipboardError.invalid("File transfer cancelled")))
                    return
                }
                state.completion(.success(state.url))
            }
        }
    }
}
#endif
