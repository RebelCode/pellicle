import Foundation

/// Where uploads go: the person's own bucket on any store that speaks the S3 API, as typed in Settings.
/// The secret key isn't part of it; it lives in the Keychain and is handed in only to sign.
public struct UploadDestination: Equatable, Sendable {
    public enum Addressing: String, CaseIterable, Sendable {
        /// https://endpoint/bucket/key, which every S3-compatible store accepts.
        case path
        /// https://bucket.endpoint/key, which some AWS buckets require.
        case virtualHosted
    }

    public var endpoint: String
    public var region: String
    public var bucket: String
    public var accessKeyID: String
    public var prefix: String
    /// Where uploaded files can be opened without credentials, such as a custom domain; empty for presigned links.
    public var publicBaseURL: String
    public var addressing: Addressing
    /// How long a presigned link works, in seconds, when there's no public base URL.
    public var linkLifetime: Int

    public static let defaultRegion = "us-east-1"
    public static let defaultLinkLifetime = 7 * 24 * 3600

    public init(
        endpoint: String = "", region: String = "", bucket: String = "", accessKeyID: String = "", prefix: String = "",
        publicBaseURL: String = "", addressing: Addressing = .path, linkLifetime: Int = Self.defaultLinkLifetime
    ) {
        self.endpoint = endpoint
        self.region = region
        self.bucket = bucket
        self.accessKeyID = accessKeyID
        self.prefix = prefix
        self.publicBaseURL = publicBaseURL
        self.addressing = addressing
        self.linkLifetime = linkLifetime
    }

    public enum Problem: Error, Equatable, Sendable {
        case noEndpoint
        case invalidEndpoint
        case insecureEndpoint
        case endpointHasPath
        case invalidRegion
        case noBucket
        case invalidBucket
        case noAccessKey
        case invalidAccessKey
        case invalidPublicURL
        case insecurePublicURL

        public var message: String {
            switch self {
            case .noEndpoint: "Enter the endpoint your storage gives for its S3 API."
            case .invalidEndpoint: "The endpoint isn\u{2019}t a web address."
            case .insecureEndpoint: "The endpoint has to use https. Plain http is only allowed for this Mac (localhost)."
            case .endpointHasPath: "Leave the bucket and any path out of the endpoint."
            case .invalidRegion: "The region can only have letters, digits and hyphens."
            case .noBucket: "Enter the bucket name."
            case .invalidBucket: "Bucket names are 3 to 63 lowercase letters, digits, dots, hyphens or underscores."
            case .noAccessKey: "Enter the access key ID."
            case .invalidAccessKey: "The access key ID can only have letters, digits and a few symbols."
            case .invalidPublicURL: "The public link address isn\u{2019}t a web address."
            case .insecurePublicURL: "The public link address has to use https."
            }
        }
    }

    /// The destination checked and ready to sign for.
    public struct Resolved: Equatable, Sendable {
        public let scheme: String
        /// The endpoint's host with its port when it isn't the scheme's default.
        public let endpointAuthority: String
        public let region: String
        public let bucket: String
        public let accessKeyID: String
        /// Empty, or folders ending in a slash.
        public let prefix: String
        public let publicBase: URL?
        public let addressing: Addressing
        public let linkLifetime: Int

        /// What the Host header carries, the way URLSession writes it.
        public var host: String {
            addressing == .virtualHosted ? "\(bucket).\(endpointAuthority)" : endpointAuthority
        }

        /// The object's path as signed, unencoded.
        public func path(forKey key: String) -> String {
            addressing == .virtualHosted ? "/\(key)" : "/\(bucket)/\(key)"
        }

        public func objectURL(forKey key: String, query: [SigV4.Item] = []) -> URL {
            var text = "\(scheme)://\(host)\(SigV4.canonicalPath(path(forKey: key)))"
            if !query.isEmpty {
                text += "?" + query.map { "\(SigV4.uriEncode($0.name))=\(SigV4.uriEncode($0.value))" }.joined(separator: "&")
            }
            return URL(string: text)!
        }

        /// The public link for an object, when there's a public base URL.
        public func publicLink(forKey key: String) -> URL? {
            guard let publicBase else { return nil }
            var base = publicBase.absoluteString
            while base.hasSuffix("/") { base.removeLast() }
            return URL(string: base + SigV4.canonicalPath("/" + key))
        }
    }

    public func resolve() -> Result<Resolved, Problem> {
        let endpointURL: URL
        switch Self.parseEndpoint(endpoint) {
        case .success(let url): endpointURL = url
        case .failure(let problem): return .failure(problem)
        }
        let region = region.trimmingCharacters(in: .whitespaces).isEmpty ? Self.defaultRegion : region.trimmingCharacters(in: .whitespaces)
        guard region.count <= 32, region.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return .failure(.invalidRegion) }
        let bucket = bucket.trimmingCharacters(in: .whitespaces)
        guard !bucket.isEmpty else { return .failure(.noBucket) }
        guard Self.isValidBucket(bucket, addressing: addressing) else { return .failure(.invalidBucket) }
        let accessKeyID = accessKeyID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !accessKeyID.isEmpty else { return .failure(.noAccessKey) }
        guard accessKeyID.count <= 256, accessKeyID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.+=".contains($0)) }) else {
            return .failure(.invalidAccessKey)
        }
        var publicBase: URL?
        let publicText = publicBaseURL.trimmingCharacters(in: .whitespaces)
        if !publicText.isEmpty {
            guard let url = URL(string: publicText), let scheme = url.scheme?.lowercased(), let host = url.host, !host.isEmpty,
                  url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return .failure(.invalidPublicURL) }
            guard scheme == "https" || (scheme == "http" && Self.isLoopback(host)) else { return .failure(.insecurePublicURL) }
            publicBase = url
        }
        var authority = endpointURL.host!.contains(":") ? "[\(endpointURL.host!)]" : endpointURL.host!.lowercased()
        let scheme = endpointURL.scheme!.lowercased()
        if let port = endpointURL.port, !(scheme == "https" && port == 443) && !(scheme == "http" && port == 80) {
            authority += ":\(port)"
        }
        return .success(Resolved(
            scheme: scheme, endpointAuthority: authority, region: region, bucket: bucket, accessKeyID: accessKeyID,
            prefix: ObjectKey.sanitizedPrefix(prefix), publicBase: publicBase, addressing: addressing,
            linkLifetime: min(max(linkLifetime, 60), SigV4.longestPresignedLifetime)
        ))
    }

    /// The endpoint as a URL: https, or http only to this Mac, with no credentials, path, query or fragment.
    /// A bare host gets https.
    public static func parseEndpoint(_ text: String) -> Result<URL, Problem> {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .failure(.noEndpoint) }
        if !text.contains("://") { text = "https://" + text }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(), let host = url.host, !host.isEmpty else {
            return .failure(.invalidEndpoint)
        }
        guard url.user == nil, url.password == nil else { return .failure(.invalidEndpoint) }
        guard scheme == "https" || (scheme == "http" && isLoopback(host)) else {
            return scheme == "http" ? .failure(.insecureEndpoint) : .failure(.invalidEndpoint)
        }
        guard url.path.isEmpty || url.path == "/", url.query == nil, url.fragment == nil else { return .failure(.endpointHasPath) }
        return .success(url)
    }

    public static func isLoopback(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return host == "localhost" || host == "127.0.0.1" || host == "::1"
    }

    public static func isValidBucket(_ name: String, addressing: Addressing) -> Bool {
        guard (3...63).contains(name.count), let first = name.first, let last = name.last,
              first.isASCII && (first.isLowercase || first.isNumber), last.isASCII && (last.isLowercase || last.isNumber) else { return false }
        let allowed: String = addressing == .virtualHosted ? "-" : "-._"
        return name.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || allowed.contains($0)) } && !name.contains("..")
    }
}

/// Object names. Random ones by default, so a link can't be guessed from another one.
public enum ObjectKey {
    public static let randomLength = 22
    public static let tagLength = 6
    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")

    /// 22 characters from 62, about 131 bits.
    public static func random<G: RandomNumberGenerator>(using generator: inout G) -> String {
        random(length: randomLength, using: &generator)
    }

    /// The key for a file: the prefix, then a random name or the file's own name made safe, then its extension.
    /// A kept name ends in a short random tag, so an upload never replaces an object that's already there.
    public static func make<G: RandomNumberGenerator>(prefix: String, name: String?, fileExtension: String, using generator: inout G) -> String {
        let ext = String(fileExtension.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(8))
        let kept = name.map(sanitizedName).flatMap { $0.isEmpty ? nil : $0 }
        let base = kept.map { "\($0)-\(random(length: tagLength, using: &generator))" } ?? random(using: &generator)
        return sanitizedPrefix(prefix) + base + (ext.isEmpty ? "" : ".\(ext)")
    }

    private static func random<G: RandomNumberGenerator>(length: Int, using generator: inout G) -> String {
        String((0..<length).map { _ in alphabet[Int.random(in: 0..<alphabet.count, using: &generator)] })
    }

    /// Folders with empty, "." and ".." parts dropped and control characters removed, ending in a slash.
    public static func sanitizedPrefix(_ raw: String) -> String {
        let parts = raw.split(separator: "/").map { part in
            String(part.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && $0 != "\\" })
                .trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty && $0 != "." && $0 != ".." }
        let joined = parts.joined(separator: "/")
        return joined.isEmpty ? "" : String(joined.prefix(200)) + "/"
    }

    /// Letters, digits, hyphens, underscores and dots, with spaces as hyphens; at most 120 characters.
    public static func sanitizedName(_ name: String) -> String {
        let mapped = name.map { $0 == " " ? "-" : $0 }.filter { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }
        var text = String(mapped.prefix(120))
        while text.hasPrefix(".") { text.removeFirst() }
        return text
    }
}
