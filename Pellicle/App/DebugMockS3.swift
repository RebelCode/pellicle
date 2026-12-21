#if DEBUG
import Foundation
import Network
import Synchronization
import Upload

/// An S3 stand-in on 127.0.0.1 for the upload self-test. It checks each request's SigV4 signature with the
/// secret it was given, keeps objects in memory, serves presigned and public links, and fails on cue.
/// Nothing leaves this Mac.
nonisolated final class MockS3: Sendable {
    struct Seen: Sendable {
        let method: String
        let path: String
        let query: [SigV4.Item]
        let headers: [String: String]
        let bodyHash: String
        let signatureValid: Bool
        let status: Int
    }

    private struct State {
        var objects: [String: Data] = [:]
        var seen: [Seen] = []
        var failNextPuts: [Int] = []
        var listener: NWListener?
    }

    let accessKeyID: String
    let region: String
    let bucket: String
    private let secret: String
    private let state = Mutex(State())
    private let queue = DispatchQueue(label: "com.rebelcode.pellicle.mock-s3")

    init(accessKeyID: String, secret: String, region: String, bucket: String) {
        self.accessKeyID = accessKeyID
        self.secret = secret
        self.region = region
        self.bucket = bucket
    }

    var objects: [String: Data] { state.withLock { $0.objects } }
    var seen: [Seen] { state.withLock { $0.seen } }

    /// The statuses the next PUTs answer with before they're accepted again.
    func failNextPuts(_ statuses: [Int]) {
        state.withLock { $0.failNextPuts = statuses }
    }

    /// Listens on 127.0.0.1 only, on a free port, and returns it.
    func start() async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        parameters.acceptLocalOnly = true
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
        let ready = Mutex<CheckedContinuation<UInt16, Error>?>(nil)
        return try await withCheckedThrowingContinuation { continuation in
            ready.withLock { $0 = continuation }
            listener.stateUpdateHandler = { update in
                switch update {
                case .ready:
                    ready.withLock { $0?.resume(returning: listener.port?.rawValue ?? 0); $0 = nil }
                case .failed(let error):
                    ready.withLock { $0?.resume(throwing: error); $0 = nil }
                default:
                    break
                }
            }
            state.withLock { $0.listener = listener }
            listener.start(queue: queue)
        }
    }

    func stop() {
        state.withLock {
            $0.listener?.cancel()
            $0.listener = nil
        }
    }

    // MARK: Serving

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let request = Self.parse(buffer) {
                let (status, headers, body) = self.respond(to: request)
                var head = "HTTP/1.1 \(status) \(status < 300 ? "OK" : "Error")\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
                for (name, value) in headers { head += "\(name): \(value)\r\n" }
                connection.send(content: Data((head + "\r\n").utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                self.receive(on: connection, buffer: buffer)
            }
        }
    }

    private struct Request {
        let method: String
        let rawPath: String
        let rawQuery: String
        let headers: [String: String]
        let body: Data
    }

    /// A whole request, once the headers and Content-Length bytes of body have arrived.
    private static func parse(_ data: Data) -> Request? {
        guard let end = data.firstRange(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let line = head[0].split(separator: " ")
        guard line.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for header in head.dropFirst() {
            guard let colon = header.firstIndex(of: ":") else { continue }
            headers[header[..<colon].lowercased()] = header[header.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let body = data[end.upperBound...]
        guard body.count >= length else { return nil }
        let target = String(line[1])
        let parts = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        return Request(
            method: String(line[0]), rawPath: String(parts[0]), rawQuery: parts.count > 1 ? String(parts[1]) : "",
            headers: headers, body: Data(body.prefix(length))
        )
    }

    private func respond(to request: Request) -> (Int, [String: String], Data) {
        let path = request.rawPath.removingPercentEncoding ?? request.rawPath
        let query = request.rawQuery.split(separator: "&").map { pair -> SigV4.Item in
            let halves = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { String($0).removingPercentEncoding ?? String($0) }
            return SigV4.Item(halves[0], halves.count > 1 ? halves[1] : "")
        }
        let bodyHash = SigV4.sha256Hex(request.body)
        let objectKey = path.hasPrefix("/\(bucket)/") ? String(path.dropFirst(bucket.count + 2)) : nil

        func finish(_ status: Int, _ body: Data = Data(), valid: Bool) -> (Int, [String: String], Data) {
            let seen = Seen(method: request.method, path: path, query: query, headers: request.headers, bodyHash: bodyHash, signatureValid: valid, status: status)
            state.withLock { $0.seen.append(seen) }
            return (status, status == 200 && request.method == "PUT" ? ["ETag": "\"\(bodyHash.prefix(32))\""] : [:], body)
        }

        // A public link: the public base is /public on this server, and needs no signature.
        if request.method == "GET", path.hasPrefix("/public/") {
            let key = String(path.dropFirst("/public/".count))
            guard let object = objects[key] else { return finish(404, Self.error("NoSuchKey", "The specified key does not exist."), valid: true) }
            return finish(200, object, valid: true)
        }
        guard let objectKey else { return finish(404, Self.error("NoSuchBucket", "The specified bucket does not exist."), valid: false) }

        if query.contains(where: { $0.name == "X-Amz-Signature" }) {
            guard request.method == "GET", presignedLinkIsValid(path: path, query: query, host: request.headers["host"] ?? "") else {
                return finish(403, Self.error("AccessDenied", "Request has expired or the signature does not match."), valid: false)
            }
            guard let object = objects[objectKey] else { return finish(404, Self.error("NoSuchKey", "The specified key does not exist."), valid: true) }
            return finish(200, object, valid: true)
        }

        let valid = signatureIsValid(request, path: path, query: query)
        guard valid else {
            // Real stores echo the request they checked; the app must keep that out of what it shows.
            return finish(403, Self.error("SignatureDoesNotMatch", "The request signature we calculated does not match the signature you provided.",
                                          extra: "<AWSAccessKeyId>\(accessKeyID)</AWSAccessKeyId><StringToSign>AWS4-HMAC-SHA256</StringToSign>"), valid: false)
        }
        switch request.method {
        case "PUT":
            guard request.headers["x-amz-content-sha256"] == bodyHash else {
                return finish(400, Self.error("XAmzContentSHA256Mismatch", "The provided 'x-amz-content-sha256' header does not match what was computed."), valid: true)
            }
            let failure: Int? = state.withLock { state in state.failNextPuts.isEmpty ? nil : state.failNextPuts.removeFirst() }
            if let failure {
                return finish(failure, Self.error(failure == 503 ? "SlowDown" : "AccessDenied", failure == 503 ? "Please reduce your request rate." : "Access Denied"), valid: true)
            }
            state.withLock { $0.objects[objectKey] = request.body }
            return finish(200, valid: true)
        case "DELETE":
            state.withLock { _ = $0.objects.removeValue(forKey: objectKey) }
            return finish(204, valid: true)
        case "GET":
            guard let object = objects[objectKey] else { return finish(404, Self.error("NoSuchKey", "The specified key does not exist."), valid: true) }
            return finish(200, object, valid: true)
        default:
            return finish(405, Self.error("MethodNotAllowed", "The specified method is not allowed."), valid: true)
        }
    }

    /// Recomputes the Authorization header from what arrived, with the headers it says it signed.
    private func signatureIsValid(_ request: Request, path: String, query: [SigV4.Item]) -> Bool {
        guard let authorization = request.headers["authorization"], let stamp = request.headers["x-amz-date"],
              let date = SigV4.date(fromTimeStamp: stamp), let hash = request.headers["x-amz-content-sha256"],
              let signedPart = authorization.range(of: "SignedHeaders=") else { return false }
        let signedNames = authorization[signedPart.upperBound...].prefix { $0 != "," }.split(separator: ";").map(String.init)
        guard authorization.hasPrefix("AWS4-HMAC-SHA256 Credential=\(accessKeyID)/") else { return false }
        let headers = signedNames.map { SigV4.Item($0, request.headers[$0] ?? "") }
        let signer = SigV4(credentials: SigV4.Credentials(accessKeyID: accessKeyID, secretAccessKey: secret), region: region)
        let expected = signer.authorization(for: SigV4.Request(method: request.method, path: path, query: query, headers: headers, payloadHash: hash), date: date)
        return expected == authorization
    }

    private func presignedLinkIsValid(path: String, query: [SigV4.Item], host: String) -> Bool {
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        guard let stamp = value("X-Amz-Date"), let date = SigV4.date(fromTimeStamp: stamp), let expires = value("X-Amz-Expires").flatMap(Int.init),
              let signature = value("X-Amz-Signature"), value("X-Amz-Credential")?.hasPrefix("\(accessKeyID)/") == true,
              date.addingTimeInterval(TimeInterval(expires)) > Date() else { return false }
        let signer = SigV4(credentials: SigV4.Credentials(accessKeyID: accessKeyID, secretAccessKey: secret), region: region)
        let unsigned = SigV4.Request(
            method: "GET", path: path, query: query.filter { $0.name != "X-Amz-Signature" }, headers: [SigV4.Item("host", host)], payloadHash: SigV4.unsignedPayload
        )
        return signer.signature(stringToSign: signer.stringToSign(canonicalRequest: signer.canonicalRequest(unsigned), date: date), date: date) == signature
    }

    private static func error(_ code: String, _ message: String, extra: String = "") -> Data {
        Data("<?xml version=\"1.0\" encoding=\"UTF-8\"?><Error><Code>\(code)</Code><Message>\(message)</Message>\(extra)</Error>".utf8)
    }
}
#endif
