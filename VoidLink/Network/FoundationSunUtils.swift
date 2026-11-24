import Foundation

/// Foundation Sunshine extensions over the existing paired HTTPS transport.
@objc final class FoundationSunUtils: NSObject {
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

    @objc(requestBitrateForHost:bitrate:clientName:)
    static func requestBitrate(for host: TemporaryHost, bitrate bitrateKbps: Int, clientName: String) -> Int {
        let manager = HttpManager(host: host)!
        let items = [
            URLQueryItem(name: "clientname", value: clientName),
            URLQueryItem(name: "bitrate", value: String(bitrateKbps))
        ]
        let response = HttpResponse()
        let request = manager.makeHTTPSRequest(path: "/bitrate", queryItems: items, timeout: 60)
        manager.executeRequestSynchronously(HttpRequest.make(response: response, request: request))
        return response.statusCode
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
