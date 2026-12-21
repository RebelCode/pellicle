import Foundation
import Testing
@testable import Upload

struct UploadDestinationTests {
    static func destination(_ endpoint: String, bucket: String = "shots", addressing: UploadDestination.Addressing = .path, publicURL: String = "", prefix: String = "") -> UploadDestination {
        UploadDestination(endpoint: endpoint, region: "auto", bucket: bucket, accessKeyID: "AKID", prefix: prefix, publicBaseURL: publicURL, addressing: addressing)
    }

    @Test func httpsAndLocalHttpOnly() {
        #expect((try? Self.destination("https://abc.r2.cloudflarestorage.com").resolve().get()) != nil)
        #expect((try? Self.destination("s3.us-west-004.backblazeb2.com").resolve().get())?.scheme == "https")
        #expect((try? Self.destination("http://localhost:9000").resolve().get()) != nil)
        #expect((try? Self.destination("http://127.0.0.1:9000").resolve().get()) != nil)
        #expect((try? Self.destination("http://[::1]:9000").resolve().get())?.endpointAuthority == "[::1]:9000")
        #expect(Self.destination("http://s3.example.com").resolve() == .failure(.insecureEndpoint))
        #expect(Self.destination("http://127.0.0.2").resolve() == .failure(.insecureEndpoint))
        #expect(Self.destination("http://localhost.example.com").resolve() == .failure(.insecureEndpoint))
        #expect(Self.destination("ftp://s3.example.com").resolve() == .failure(.invalidEndpoint))
        #expect(Self.destination("https://user:pass@s3.example.com").resolve() == .failure(.invalidEndpoint))
        #expect(Self.destination("https://s3.example.com/shots").resolve() == .failure(.endpointHasPath))
        #expect(Self.destination("https://s3.example.com/?x=1").resolve() == .failure(.endpointHasPath))
        #expect(Self.destination("").resolve() == .failure(.noEndpoint))
    }

    @Test func thePublicLinkAddressMustBeSecureToo() {
        #expect(Self.destination("https://s3.example.com", publicURL: "http://cdn.example.com").resolve() == .failure(.insecurePublicURL))
        #expect(Self.destination("https://s3.example.com", publicURL: "https://cdn.example.com/?a=b").resolve() == .failure(.invalidPublicURL))
        #expect(Self.destination("https://s3.example.com", publicURL: "not a url").resolve() == .failure(.invalidPublicURL))
    }

    @Test func bucketNames() {
        #expect(Self.destination("https://s3.example.com", bucket: "my-shots.2026").resolve() != .failure(.invalidBucket))
        for bad in ["ab", "Shots", "-shots", "shots-", "a..b", "sh/ots", "sh ots", String(repeating: "a", count: 64)] {
            #expect(Self.destination("https://s3.example.com", bucket: bad).resolve() == .failure(.invalidBucket), "\(bad)")
        }
        #expect(Self.destination("https://s3.example.com", bucket: "my.shots", addressing: .virtualHosted).resolve() == .failure(.invalidBucket))
    }

    @Test func addresses() throws {
        let path = try Self.destination("https://s3.example.com:443", prefix: "team shots").resolve().get()
        #expect(path.host == "s3.example.com")
        #expect(path.objectURL(forKey: "team shots/a b.png").absoluteString == "https://s3.example.com/shots/team%20shots/a%20b.png")
        let hosted = try Self.destination("https://s3.example.com", addressing: .virtualHosted).resolve().get()
        #expect(hosted.host == "shots.s3.example.com")
        #expect(hosted.objectURL(forKey: "k.png").absoluteString == "https://shots.s3.example.com/k.png")
        let local = try Self.destination("http://127.0.0.1:9000").resolve().get()
        #expect(local.host == "127.0.0.1:9000")
    }

    @Test func publicLinks() throws {
        let resolved = try Self.destination("https://s3.example.com", publicURL: "https://cdn.example.com/media/").resolve().get()
        #expect(resolved.publicLink(forKey: "shots/x y.png")?.absoluteString == "https://cdn.example.com/media/shots/x%20y.png")
        let none = try Self.destination("https://s3.example.com").resolve().get()
        #expect(none.publicLink(forKey: "a.png") == nil)
    }

    @Test func presignedLinkLifetimeIsClamped() throws {
        var destination = Self.destination("https://s3.example.com")
        destination.linkLifetime = 99_999_999
        #expect(try destination.resolve().get().linkLifetime == SigV4.longestPresignedLifetime)
        destination.linkLifetime = 1
        #expect(try destination.resolve().get().linkLifetime == 60)
    }
}

struct ObjectKeyTests {
    struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    @Test func randomNamesAreLongAndDistinct() {
        var generator = SystemRandomNumberGenerator()
        let keys = (0..<500).map { _ in ObjectKey.make(prefix: "shots", name: nil, fileExtension: "PNG", using: &generator) }
        #expect(Set(keys).count == keys.count)
        for key in keys {
            #expect(key.hasPrefix("shots/") && key.hasSuffix(".png"))
            let name = key.dropFirst("shots/".count).dropLast(".png".count)
            #expect(name.count == ObjectKey.randomLength && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) })
        }
    }

    @Test func aSeededGeneratorGivesTheSameName() {
        var one = Seeded(state: 7)
        var two = Seeded(state: 7)
        #expect(ObjectKey.random(using: &one) == ObjectKey.random(using: &two))
    }

    @Test func keptNamesAreMadeSafe() throws {
        var generator = Seeded(state: 1)
        let kept = ObjectKey.make(prefix: "", name: "Pellicle 2026-12-21 at 10.00", fileExtension: "png", using: &generator)
        let tag = try #require(kept.wholeMatch(of: /Pellicle-2026-12-21-at-10\.00-([A-Za-z0-9]+)\.png/)).1
        #expect(tag.count == ObjectKey.tagLength)
        #expect(ObjectKey.make(prefix: "", name: "../../etc/passwd", fileExtension: "p/n g", using: &generator).wholeMatch(of: /etcpasswd-[A-Za-z0-9]{6}\.png/) != nil)
        #expect(ObjectKey.make(prefix: "", name: "日本", fileExtension: "gif", using: &generator).count == ObjectKey.randomLength + 4)
    }

    @Test func keptNamesNeverRepeat() {
        var generator = SystemRandomNumberGenerator()
        let keys = (0..<200).map { _ in ObjectKey.make(prefix: "", name: "favicon", fileExtension: "png", using: &generator) }
        #expect(Set(keys).count == keys.count)
        #expect(!keys.contains("favicon.png"))
    }

    @Test func prefixes() {
        #expect(ObjectKey.sanitizedPrefix("") == "")
        #expect(ObjectKey.sanitizedPrefix("/shots/") == "shots/")
        #expect(ObjectKey.sanitizedPrefix("../a/./b//c/..") == "a/b/c/")
        #expect(ObjectKey.sanitizedPrefix("a\u{0}b/\u{7}") == "ab/")
    }
}

struct UploadRetryTests {
    @Test func retriesOnlyWhatMightWorkNextTime() {
        let retry = UploadRetry(maxAttempts: 3)
        #expect(retry.shouldRetry(after: .status(503), attempt: 1))
        #expect(retry.shouldRetry(after: .status(429), attempt: 2))
        #expect(!retry.shouldRetry(after: .status(503), attempt: 3))
        #expect(!retry.shouldRetry(after: .status(403), attempt: 1))
        #expect(!retry.shouldRetry(after: .status(404), attempt: 1))
        #expect(!retry.shouldRetry(after: .status(501), attempt: 1))
        #expect(retry.shouldRetry(after: .transport(.networkConnectionLost), attempt: 1))
        #expect(!retry.shouldRetry(after: .transport(.serverCertificateUntrusted), attempt: 1))
        #expect(!retry.shouldRetry(after: .transport(.cancelled), attempt: 1))
    }

    @Test func backsOff() {
        let retry = UploadRetry(maxAttempts: 3, baseDelay: 0.5)
        #expect(retry.delay(after: 1) == 0.5)
        #expect(retry.delay(after: 2) == 1)
    }
}

struct UploadDiagnosticsTests {
    @Test func summariesKeepTheCodeAndDropTheEcho() {
        let body = Data("""
        <?xml version="1.0"?><Error><Code>SignatureDoesNotMatch</Code><Message>The request signature we calculated does not match</Message>\
        <AWSAccessKeyId>AKIDSECRETISH</AWSAccessKeyId><StringToSign>AWS4-HMAC-SHA256 ...</StringToSign><CanonicalRequest>PUT /x</CanonicalRequest></Error>
        """.utf8)
        let summary = UploadDiagnostics.summary(status: 403, body: body, redacting: ["AKIDSECRETISH"])
        #expect(summary == "HTTP 403 SignatureDoesNotMatch: The request signature we calculated does not match")
    }

    @Test func redactsSecretsAndSignatures() {
        let text = "secret topsecretvalue Credential=AKID/20260101/auto/s3/aws4_request, Signature=abc123 https://x/?X-Amz-Signature=ff00&X-Amz-Credential=AKID%2F1"
        let redacted = UploadDiagnostics.redact(text, secrets: ["topsecretvalue", ""])
        #expect(!redacted.contains("topsecretvalue") && !redacted.contains("abc123") && !redacted.contains("ff00") && !redacted.contains("AKID"))
        #expect(UploadDiagnostics.redact("nothing here", secrets: ["key"]) == "nothing here")
    }

    @Test func aMessageCanBreakNothing() {
        let summary = UploadDiagnostics.summary(status: 500, body: Data("<Message>\u{1B}[31mred</Message>".utf8), redacting: [])
        #expect(summary == "HTTP 500: [31mred")
    }
}

struct S3RequestTests {
    @Test func putIsSignedOverTheBodyHash() throws {
        let destination = try UploadDestination(endpoint: "http://127.0.0.1:9000", region: "auto", bucket: "shots", accessKeyID: "AKID").resolve().get()
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let hash = SigV4.sha256Hex(Data("hello".utf8))
        let request = S3Requests.put(key: "a.png", payloadHash: hash, contentType: "image/png", destination: destination, secret: "s3cr3t-value", date: date)
        #expect(request.method == "PUT")
        #expect(request.url.absoluteString == "http://127.0.0.1:9000/shots/a.png")
        #expect(request.headers["x-amz-content-sha256"] == hash)
        #expect(request.headers["x-amz-date"] == SigV4.timeStamp(date))
        let authorization = try #require(request.headers["Authorization"])
        #expect(authorization.hasPrefix("AWS4-HMAC-SHA256 Credential=AKID/\(SigV4.dayStamp(date))/auto/s3/aws4_request, SignedHeaders=host;x-amz-content-sha256;x-amz-date, Signature="))
        #expect(!request.headers.values.contains { $0.contains("s3cr3t-value") })
        #expect(!request.url.absoluteString.contains("s3cr3t-value"))
        let other = S3Requests.put(key: "a.png", payloadHash: hash, contentType: "image/png", destination: destination, secret: "another", date: date)
        #expect(other.headers["Authorization"] != authorization)
    }
}

struct UploadContentTypeTests {
    @Test(arguments: [("png", "image/png"), ("JPG", "image/jpeg"), ("gif", "image/gif"), ("mp4", "video/mp4"), ("mov", "video/quicktime")])
    func picturesAndMoviesKeepTheirType(ext: String, type: String) {
        #expect(UploadContentType.forFile(extension: ext) == type)
    }

    @Test(arguments: ["svg", "html", "xml", "pdf", "", "exe"])
    func anythingElseDownloads(ext: String) {
        #expect(UploadContentType.forFile(extension: ext) == "application/octet-stream")
    }
}
