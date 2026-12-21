import Foundation
import Upload

/// Sends signed requests on an ephemeral session that keeps no cookies or cache and never follows a redirect,
/// so a signed request only ever reaches the host it was signed for.
nonisolated enum UploadTransport {
    struct Response: Sendable {
        let status: Int
        let body: Data
    }

    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.tlsMinimumSupportedProtocolVersion = .TLSv12
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 6 * 3600
        return URLSession(configuration: configuration, delegate: TaskDelegate(progress: nil), delegateQueue: nil)
    }()

    static func send(_ signed: SignedRequest, file: URL? = nil, data: Data? = nil, progress: (@Sendable (Double) -> Void)? = nil) async throws -> Response {
        var request = URLRequest(url: signed.url)
        request.httpMethod = signed.method
        for (name, value) in signed.headers { request.setValue(value, forHTTPHeaderField: name) }
        let delegate = TaskDelegate(progress: progress)
        let (body, response): (Data, URLResponse)
        if let file {
            (body, response) = try await session.upload(for: request, fromFile: file, delegate: delegate)
        } else if let data {
            (body, response) = try await session.upload(for: request, from: data, delegate: delegate)
        } else {
            (body, response) = try await session.data(for: request, delegate: delegate)
        }
        return Response(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: body)
    }

    /// An unsigned GET, to check that a public link opens.
    static func fetch(_ url: URL) async throws -> Response {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        let (body, response) = try await session.data(for: request, delegate: TaskDelegate(progress: nil))
        return Response(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: body)
    }

    private final class TaskDelegate: NSObject, URLSessionTaskDelegate, Sendable {
        let progress: (@Sendable (Double) -> Void)?

        init(progress: (@Sendable (Double) -> Void)?) {
            self.progress = progress
        }

        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
            guard totalBytesExpectedToSend > 0 else { return }
            progress?(Double(totalBytesSent) / Double(totalBytesExpectedToSend))
        }
    }
}
