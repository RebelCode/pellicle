import Foundation
import UniformTypeIdentifiers

public enum UploadContentType {
    private static let shown: [UTType] = [.png, .jpeg, .gif, .webP, .heic, .heif, .tiff, .bmp, .mpeg4Movie, .quickTimeMovie]

    /// Pictures and movies keep their type, so a link opens them in the browser. Anything else, such as an SVG
    /// that could run script on the bucket's domain, is sent as plain bytes and downloads instead.
    public static func forFile(extension fileExtension: String) -> String {
        guard let type = UTType(filenameExtension: fileExtension.lowercased()), shown.contains(type) else { return "application/octet-stream" }
        return type.preferredMIMEType ?? "application/octet-stream"
    }
}

/// A request ready to send: method, address and every header but Host, which URLSession writes from the address.
public struct SignedRequest: Sendable {
    public var method: String
    public var url: URL
    public var headers: [String: String]
}

/// The three S3 calls uploading needs, signed with SigV4. Only host, x-amz-content-sha256 and x-amz-date are
/// signed, the headers every S3-compatible store reads the same way.
public enum S3Requests {
    public static func put(
        key: String, payloadHash: String, contentType: String, destination: UploadDestination.Resolved, secret: String, date: Date
    ) -> SignedRequest {
        var request = signed(method: "PUT", key: key, payloadHash: payloadHash, destination: destination, secret: secret, date: date)
        request.headers["Content-Type"] = contentType
        return request
    }

    public static func delete(key: String, destination: UploadDestination.Resolved, secret: String, date: Date) -> SignedRequest {
        signed(method: "DELETE", key: key, payloadHash: SigV4.emptyPayloadHash, destination: destination, secret: secret, date: date)
    }

    /// A GET link that works without credentials for the destination's link lifetime.
    public static func presignedLink(key: String, destination: UploadDestination.Resolved, secret: String, date: Date) -> URL {
        let signer = signer(destination, secret: secret)
        let request = SigV4.Request(
            method: "GET", path: destination.path(forKey: key), headers: [SigV4.Item("host", destination.host)], payloadHash: SigV4.unsignedPayload
        )
        return destination.objectURL(forKey: key, query: signer.presignedQuery(for: request, date: date, expires: destination.linkLifetime))
    }

    private static func signed(method: String, key: String, payloadHash: String, destination: UploadDestination.Resolved, secret: String, date: Date) -> SignedRequest {
        let stamp = SigV4.timeStamp(date)
        let request = SigV4.Request(
            method: method, path: destination.path(forKey: key),
            headers: [SigV4.Item("host", destination.host), SigV4.Item("x-amz-content-sha256", payloadHash), SigV4.Item("x-amz-date", stamp)],
            payloadHash: payloadHash
        )
        let authorization = signer(destination, secret: secret).authorization(for: request, date: date)
        return SignedRequest(
            method: method, url: destination.objectURL(forKey: key),
            headers: ["x-amz-content-sha256": payloadHash, "x-amz-date": stamp, "Authorization": authorization]
        )
    }

    private static func signer(_ destination: UploadDestination.Resolved, secret: String) -> SigV4 {
        SigV4(credentials: SigV4.Credentials(accessKeyID: destination.accessKeyID, secretAccessKey: secret), region: destination.region)
    }
}

/// When a failed upload is worth another go: dropped connections, timeouts, throttling and server errors.
/// A refusal such as a wrong key or a missing bucket fails at once.
public struct UploadRetry: Sendable {
    public var maxAttempts: Int
    public var baseDelay: Double

    public init(maxAttempts: Int = 3, baseDelay: Double = 0.8) {
        self.maxAttempts = max(1, maxAttempts)
        self.baseDelay = max(0, baseDelay)
    }

    public enum Outcome: Sendable, Equatable {
        case status(Int)
        case transport(URLError.Code)
    }

    public func shouldRetry(after outcome: Outcome, attempt: Int) -> Bool {
        guard attempt < maxAttempts else { return false }
        switch outcome {
        case .status(let status): return Self.isRetryable(status: status)
        case .transport(let code): return Self.retryableCodes.contains(code)
        }
    }

    /// Seconds to wait before the attempt after this one: the base, then twice that.
    public func delay(after attempt: Int) -> Double {
        baseDelay * pow(2, Double(max(attempt - 1, 0)))
    }

    public static func isRetryable(status: Int) -> Bool {
        status == 408 || status == 429 || [500, 502, 503, 504].contains(status)
    }

    private static let retryableCodes: Set<URLError.Code> = [
        .timedOut, .networkConnectionLost, .cannotConnectToHost, .notConnectedToInternet, .dnsLookupFailed, .cannotFindHost,
    ]
}

/// Error text that can reach a person or a log: S3's own error code and message, never the request it echoes,
/// with the keys and signatures taken out.
public enum UploadDiagnostics {
    public static func summary(status: Int, body: Data, redacting secrets: [String]) -> String {
        let text = String(decoding: body.prefix(16 << 10), as: UTF8.self)
        let code = element("Code", in: text)
        let message = element("Message", in: text)
        var summary = "HTTP \(status)"
        if let code { summary += " \(code)" }
        if let message { summary += ": \(message)" }
        return redact(summary, secrets: secrets)
    }

    /// Replaces each secret, and anything shaped like a signature or credential parameter, with [redacted].
    public static func redact(_ text: String, secrets: [String]) -> String {
        var text = text
        for secret in secrets where secret.count >= 4 {
            text = text.replacingOccurrences(of: secret, with: "[redacted]")
        }
        for pattern in ["(Signature=)[0-9a-fA-F]+", "(X-Amz-Signature=)[^&\\s]+", "(Credential=)[^,&\\s]+", "(X-Amz-Credential=)[^&\\s]+"] {
            text = text.replacingOccurrences(of: pattern, with: "$1[redacted]", options: .regularExpression)
        }
        return text
    }

    private static func element(_ name: String, in text: String) -> String? {
        guard let open = text.range(of: "<\(name)>"), let close = text.range(of: "</\(name)>", range: open.upperBound..<text.endIndex) else { return nil }
        let value = text[open.upperBound..<close.lowerBound].unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        let clean = String(String.UnicodeScalarView(value)).trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? nil : String(clean.prefix(200))
    }
}
