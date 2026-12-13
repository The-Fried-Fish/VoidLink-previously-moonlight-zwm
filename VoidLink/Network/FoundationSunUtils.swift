import Foundation

/// Foundation Sunshine extensions over the existing paired HTTPS transport.
@objc final class FoundationSunUtils: NSObject {
    private static let bitrateQueue = DispatchQueue(label: "VoidLink.FoundationBitrate", qos: .userInitiated)

    @objc(fetchDisplaysForHost:completion:)
    @discardableResult
    static func fetchDisplays(for host: TemporaryHost, completion: @escaping (Data?, NSError?) -> Void) -> HttpManager {
        let manager = HttpManager(host: host)!
        DispatchQueue.global(qos: .userInitiated).async {
            // The deadline includes HTTPS port discovery and the display request.
            let deadline = DispatchTime.now() + 8
            let response = FoundationDisplaysResponse()
            let request = manager.makeHTTPSRequest(path: "/displays", queryItems: [], timeout: 5)
            manager.executeRequestSynchronously(
                HttpRequest.make(response: response, request: request),
                deadline: deadline.rawValue
            )
            let error: NSError? = response.statusCode == 200 ? nil : NSError(
                domain: "FoundationDisplays",
                code: response.statusCode,
                userInfo: [NSLocalizedDescriptionKey: response.statusMessage ?? "Unable to query displays"]
            )
            DispatchQueue.main.async {
                completion(error == nil ? response.data : nil, error)
            }
        }
        return manager
    }

    @objc(requestBitrateAtAddress:httpsPort:serverCert:requiresPinnedServer:bitrate:completion:)
    static func requestBitrate(
        at address: String?, httpsPort: UInt16, serverCert: Data?,
        requiresPinnedServer: Bool, bitrate bitrateKbps: Int, completion: @escaping (Bool) -> Void
    ) -> FoundationRuntimeBitrateRequest {
        let cancellation = FoundationRuntimeBitrateRequest()
        let deadline = DispatchTime.now() + .seconds(8)
        bitrateQueue.async {
            let accepted = FoundationSunUtils.sendBitrate(
                to: address, httpsPort: httpsPort, serverCert: serverCert,
                requiresPinnedServer: requiresPinnedServer, bitrate: bitrateKbps,
                deadline: deadline, cancellation: cancellation
            )
            DispatchQueue.main.async { completion(accepted) }
        }
        return cancellation
    }

    private static func sendBitrate(
        to address: String?, httpsPort: UInt16, serverCert: Data?,
        requiresPinnedServer: Bool, bitrate: Int, deadline: DispatchTime,
        cancellation: FoundationRuntimeBitrateRequest
    ) -> Bool {
        guard DispatchTime.now() < deadline,
              let address, !address.isEmpty, let serverCert,
              let manager = HttpManager(address: address, httpsPort: httpsPort, serverCert: serverCert),
              cancellation.attach(manager) else { return false }
        manager.requiresPinnedServer = requiresPinnedServer
        guard DispatchTime.now() < deadline else { return false }
        let items = [
            URLQueryItem(name: "clientname", value: "VoidLink"),
            URLQueryItem(name: "bitrate", value: String(bitrate))
        ]
        guard let request = manager.makeHTTPSRequest(
            path: "/bitrate", queryItems: items, timeout: 8, deadline: deadline.rawValue
        ), DispatchTime.now() < deadline else { return false }
        let response = HttpResponse()
        manager.executeRequestSynchronously(HttpRequest.make(response: response, request: request), deadline: deadline.rawValue)

        // Other GameStream responses keep the existing numeric status parser.
        return response.statusCode == 200 && response.xmlStatusCode == "200" && response.getStringTag("bitrate") == "1"
    }

    @objc(targetDisplayQueryItemsForConfig:)
    static func targetDisplayQueryItems(for config: StreamConfiguration) -> [URLQueryItem] {
        let strategy = HostDisplayStrategy(rawValue: config.displayStrategy) ?? .only
        var items = [URLQueryItem(name: "customScreenMode", value: String(strategy.rawValue))]
        switch HostTargetDisplay(rawValue: config.targetDisplay) ?? .automatic {
        case .automatic:
            break
        case .physical:
            items.append(URLQueryItem(name: "useVdd", value: "0"))
            if let id = config.physicalDisplayID, !id.isEmpty {
                items.append(URLQueryItem(name: "display_name", value: id))
            }
        case .virtual:
            items.append(URLQueryItem(name: "useVdd", value: "1"))
        }
        return items
    }
}

@objc final class FoundationRuntimeBitrateRequest: NSObject {
    private let lock = NSLock()
    private var manager: HttpManager?
    private var cancelled = false

    fileprivate func attach(_ manager: HttpManager) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled else { return false }
        self.manager = manager
        return true
    }

    @objc func cancel() {
        lock.lock()
        cancelled = true
        let manager = self.manager
        self.manager = nil
        lock.unlock()
        manager?.cancelRequests()
    }
}

private final class FoundationDisplaysResponse: HttpResponse {
    override func populate(with data: Data!) {
        self.data = data
        guard let data,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = json["status_code"] as? Int else {
            statusCode = NSURLErrorCannotParseResponse
            statusMessage = "Invalid display response"
            return
        }
        statusCode = status
        statusMessage = json["status_message"] as? String
    }
}
