import CryptoKit
import Foundation

/// AWS Signature Version 4, the request signing S3 and every store that speaks its API checks.
public struct SigV4: Sendable {
    public struct Credentials: Sendable {
        public var accessKeyID: String
        public var secretAccessKey: String

        public init(accessKeyID: String, secretAccessKey: String) {
            self.accessKeyID = accessKeyID
            self.secretAccessKey = secretAccessKey
        }
    }

    /// A request as it goes out. The path and query are written plainly; signing encodes them the way S3 does,
    /// each path segment once and never normalised.
    public struct Request: Sendable {
        public var method: String
        public var path: String
        public var query: [Item]
        /// In the order they're sent; a name given more than once is signed as one header with its values joined.
        public var headers: [Item]
        /// Hex SHA-256 of the body, or UNSIGNED-PAYLOAD for a presigned link.
        public var payloadHash: String

        public init(method: String, path: String, query: [Item] = [], headers: [Item], payloadHash: String) {
            self.method = method
            self.path = path
            self.query = query
            self.headers = headers
            self.payloadHash = payloadHash
        }
    }

    public struct Item: Sendable, Equatable {
        public var name: String
        public var value: String

        public init(_ name: String, _ value: String) {
            self.name = name
            self.value = value
        }
    }

    public static let algorithm = "AWS4-HMAC-SHA256"
    public static let unsignedPayload = "UNSIGNED-PAYLOAD"
    public static let longestPresignedLifetime = 604_800

    public var credentials: Credentials
    public var region: String
    public var service: String

    public init(credentials: Credentials, region: String, service: String = "s3") {
        self.credentials = credentials
        self.region = region
        self.service = service
    }

    // MARK: Steps

    public func canonicalRequest(_ request: Request) -> String {
        let headers = Self.canonicalHeaders(request.headers)
        return [
            request.method.uppercased(),
            Self.canonicalPath(request.path),
            Self.canonicalQuery(request.query),
            headers.map { "\($0.name):\($0.value)\n" }.joined(),
            headers.map(\.name).joined(separator: ";"),
            request.payloadHash,
        ].joined(separator: "\n")
    }

    public func scope(at date: Date) -> String {
        "\(Self.dayStamp(date))/\(region)/\(service)/aws4_request"
    }

    public func stringToSign(canonicalRequest: String, date: Date) -> String {
        [Self.algorithm, Self.timeStamp(date), scope(at: date), Self.sha256Hex(Data(canonicalRequest.utf8))].joined(separator: "\n")
    }

    public func signature(stringToSign: String, date: Date) -> String {
        var key = SymmetricKey(data: Data("AWS4\(credentials.secretAccessKey)".utf8))
        for part in [Self.dayStamp(date), region, service, "aws4_request"] {
            key = SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: Data(part.utf8), using: key)))
        }
        return Self.hex(HMAC<SHA256>.authenticationCode(for: Data(stringToSign.utf8), using: key))
    }

    // MARK: Signing

    /// The Authorization header for a request whose headers already carry its x-amz-date.
    public func authorization(for request: Request, date: Date) -> String {
        let canonical = canonicalRequest(request)
        let signed = Self.canonicalHeaders(request.headers).map(\.name).joined(separator: ";")
        let signature = signature(stringToSign: stringToSign(canonicalRequest: canonical, date: date), date: date)
        return "\(Self.algorithm) Credential=\(credentials.accessKeyID)/\(scope(at: date)), SignedHeaders=\(signed), Signature=\(signature)"
    }

    /// The request's query with the presigning parameters and the signature added, for a link that works
    /// without credentials until it expires.
    public func presignedQuery(for request: Request, date: Date, expires seconds: Int) -> [Item] {
        var unsigned = request
        let signed = Self.canonicalHeaders(request.headers).map(\.name).joined(separator: ";")
        unsigned.query += [
            Item("X-Amz-Algorithm", Self.algorithm),
            Item("X-Amz-Credential", "\(credentials.accessKeyID)/\(scope(at: date))"),
            Item("X-Amz-Date", Self.timeStamp(date)),
            Item("X-Amz-Expires", String(min(max(seconds, 1), Self.longestPresignedLifetime))),
            Item("X-Amz-SignedHeaders", signed),
        ]
        let signature = signature(stringToSign: stringToSign(canonicalRequest: canonicalRequest(unsigned), date: date), date: date)
        return unsigned.query + [Item("X-Amz-Signature", signature)]
    }

    // MARK: Encoding

    public static func canonicalPath(_ path: String) -> String {
        let encoded = path.split(separator: "/", omittingEmptySubsequences: false).map { uriEncode(String($0)) }.joined(separator: "/")
        return encoded.isEmpty ? "/" : encoded
    }

    public static func canonicalQuery(_ items: [Item]) -> String {
        items.map { (uriEncode($0.name), uriEncode($0.value)) }
            .sorted { $0.0 == $1.0 ? $0.1.utf8.lexicographicallyPrecedes($1.1.utf8) : $0.0.utf8.lexicographicallyPrecedes($1.0.utf8) }
            .map { "\($0.0)=\($0.1)" }
            .joined(separator: "&")
    }

    /// Lowercased names in byte order, each value trimmed with inner runs of spaces made one, repeated names joined by commas.
    static func canonicalHeaders(_ headers: [Item]) -> [Item] {
        var order: [String] = []
        var values: [String: [String]] = [:]
        for header in headers {
            let name = header.name.lowercased().trimmingCharacters(in: .whitespaces)
            let value = header.value.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
            if values[name] == nil { order.append(name) }
            values[name, default: []].append(value)
        }
        return order.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }.map { Item($0, values[$0, default: []].joined(separator: ",")) }
    }

    private static let unreserved = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~".utf8)

    /// Percent-encodes every byte but the unreserved ones, in upper-case hex, slashes included.
    public static func uriEncode(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.utf8.count)
        for byte in text.utf8 {
            if unreserved.contains(byte) {
                out.append(Character(Unicode.Scalar(byte)))
            } else {
                out += String(format: "%%%02X", byte)
            }
        }
        return out
    }

    // MARK: Hashing and dates

    public static func sha256Hex(_ data: Data) -> String {
        hex(SHA256.hash(data: data))
    }

    public static let emptyPayloadHash = sha256Hex(Data())

    static func hex<D: Sequence>(_ bytes: D) -> String where D.Element == UInt8 {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = format
        return formatter
    }

    /// 20150830T123600Z
    public static func timeStamp(_ date: Date) -> String {
        formatter("yyyyMMdd'T'HHmmss'Z'").string(from: date)
    }

    /// 20150830
    public static func dayStamp(_ date: Date) -> String {
        formatter("yyyyMMdd").string(from: date)
    }

    public static func date(fromTimeStamp text: String) -> Date? {
        formatter("yyyyMMdd'T'HHmmss'Z'").date(from: text)
    }
}

/// Hashes a file in pieces, so a long recording is never read into memory whole.
public enum PayloadHash {
    public static func of(fileAt url: URL, chunkSize: Int = 1 << 20) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return SigV4.hex(hasher.finalize())
    }
}
