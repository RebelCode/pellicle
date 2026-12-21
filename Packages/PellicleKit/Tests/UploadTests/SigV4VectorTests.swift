import Foundation
import Testing
@testable import Upload

/// The SigV4 test suite AWS publishes in awslabs/aws-c-auth (tests/aws-signing-test-suite/v4), with its
/// credentials removed from each context.json; they're AWS's documented example keys, given here.
struct SigV4VectorTests {
    static let credentials = SigV4.Credentials(accessKeyID: "AKIDEXAMPLE", secretAccessKey: "wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY")

    struct Vector: CustomTestStringConvertible {
        let name: String
        let folder: URL
        var testDescription: String { name }

        func text(_ file: String) throws -> String {
            try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
        }
    }

    static let vectors: [Vector] = {
        guard let root = Bundle.module.url(forResource: "Vectors", withExtension: nil),
              let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return [] }
        return names.sorted().map { Vector(name: $0, folder: root.appendingPathComponent($0)) }
    }()

    struct Context: Decodable {
        let region: String
        let service: String
        let timestamp: String
        let sign_body: Bool
        let expiration_in_seconds: Int
    }

    struct Parsed {
        var method = ""
        var path = ""
        var query: [SigV4.Item] = []
        var headers: [SigV4.Item] = []
        var body = Data()
    }

    static func parse(_ text: String) -> Parsed {
        var parsed = Parsed()
        let sections = text.components(separatedBy: "\n\n")
        let lines = sections[0].components(separatedBy: "\n")
        let requestLine = lines[0]
        let firstSpace = requestLine.firstIndex(of: " ")!
        parsed.method = String(requestLine[..<firstSpace])
        let target = String(requestLine[requestLine.index(after: firstSpace)...].dropLast(" HTTP/1.1".count))
        let parts = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        parsed.path = String(parts[0]).removingPercentEncoding ?? String(parts[0])
        if parts.count > 1 {
            parsed.query = parts[1].split(separator: "&").map { pair in
                let halves = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let name = String(halves[0]).removingPercentEncoding ?? String(halves[0])
                let value = halves.count > 1 ? (String(halves[1]).removingPercentEncoding ?? String(halves[1])) : ""
                return SigV4.Item(name, value)
            }
        }
        for line in lines.dropFirst() where !line.isEmpty {
            let colon = line.firstIndex(of: ":")!
            parsed.headers.append(SigV4.Item(String(line[..<colon]), String(line[line.index(after: colon)...])))
        }
        if sections.count > 1 { parsed.body = Data(sections.dropFirst().joined(separator: "\n\n").utf8) }
        return parsed
    }

    @Test func theSuiteIsThere() {
        #expect(Self.vectors.count >= 20, "found \(Self.vectors.count) vectors")
    }

    @Test(arguments: vectors) func headerSigning(_ vector: Vector) throws {
        let context = try JSONDecoder().decode(Context.self, from: Data(try vector.text("context.json").utf8))
        let date = try #require(ISO8601DateFormatter().date(from: context.timestamp))
        let request = Self.parse(try vector.text("request.txt"))
        let payloadHash = SigV4.sha256Hex(request.body)
        var headers = request.headers + [SigV4.Item("X-Amz-Date", SigV4.timeStamp(date))]
        if context.sign_body { headers.append(SigV4.Item("x-amz-content-sha256", payloadHash)) }
        let signer = SigV4(credentials: Self.credentials, region: context.region, service: context.service)
        let signing = SigV4.Request(method: request.method, path: request.path, query: request.query, headers: headers, payloadHash: payloadHash)

        let canonical = signer.canonicalRequest(signing)
        #expect(canonical == (try vector.text("header-canonical-request.txt")))
        let toSign = signer.stringToSign(canonicalRequest: canonical, date: date)
        #expect(toSign == (try vector.text("header-string-to-sign.txt")))
        let signature = try vector.text("header-signature.txt").trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(signer.signature(stringToSign: toSign, date: date) == signature)
        #expect(signer.authorization(for: signing, date: date).hasSuffix("Signature=\(signature)"))
    }

    @Test(arguments: vectors) func presigning(_ vector: Vector) throws {
        let context = try JSONDecoder().decode(Context.self, from: Data(try vector.text("context.json").utf8))
        let date = try #require(ISO8601DateFormatter().date(from: context.timestamp))
        let request = Self.parse(try vector.text("request.txt"))
        let signer = SigV4(credentials: Self.credentials, region: context.region, service: context.service)
        let unsigned = SigV4.Request(method: request.method, path: request.path, query: request.query, headers: request.headers, payloadHash: SigV4.sha256Hex(request.body))
        let query = signer.presignedQuery(for: unsigned, date: date, expires: context.expiration_in_seconds)
        var withoutSignature = unsigned
        withoutSignature.query = query.filter { $0.name != "X-Amz-Signature" }
        #expect(signer.canonicalRequest(withoutSignature) == (try vector.text("query-canonical-request.txt")))
        let signature = try vector.text("query-signature.txt").trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(query.last == SigV4.Item("X-Amz-Signature", signature))
    }

    @Test func aChangedSecretChangesEverySignature() throws {
        let vector = try #require(Self.vectors.first { $0.name == "get-vanilla" })
        let date = try #require(ISO8601DateFormatter().date(from: "2015-08-30T12:36:00Z"))
        let request = Self.parse(try vector.text("request.txt"))
        let wrong = SigV4(credentials: SigV4.Credentials(accessKeyID: "AKIDEXAMPLE", secretAccessKey: "not-the-key"), region: "us-east-1", service: "service")
        let signing = SigV4.Request(method: "GET", path: request.path, headers: request.headers + [SigV4.Item("X-Amz-Date", SigV4.timeStamp(date))], payloadHash: SigV4.emptyPayloadHash)
        let toSign = wrong.stringToSign(canonicalRequest: wrong.canonicalRequest(signing), date: date)
        #expect(wrong.signature(stringToSign: toSign, date: date) != (try vector.text("header-signature.txt")).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// The worked examples in the Amazon S3 API reference, which use S3's own path rules and UNSIGNED-PAYLOAD.
struct S3DocumentationExampleTests {
    static let credentials = SigV4.Credentials(accessKeyID: "AKIAIOSFODNN7EXAMPLE", secretAccessKey: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY")
    static let date = ISO8601DateFormatter().date(from: "2013-05-24T00:00:00Z")!

    @Test func getObjectWithARange() {
        let signer = SigV4(credentials: Self.credentials, region: "us-east-1")
        let request = SigV4.Request(method: "GET", path: "/test.txt", headers: [
            SigV4.Item("Host", "examplebucket.s3.amazonaws.com"), SigV4.Item("Range", "bytes=0-9"),
            SigV4.Item("x-amz-content-sha256", SigV4.emptyPayloadHash), SigV4.Item("x-amz-date", "20130524T000000Z"),
        ], payloadHash: SigV4.emptyPayloadHash)
        #expect(SigV4.sha256Hex(Data(signer.canonicalRequest(request).utf8)) == "7344ae5b7ee6c3e7e6b0fe0640412a37625d1fbfff95c48bbb2dc43964946972")
        #expect(signer.authorization(for: request, date: Self.date) == "AWS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/20130524/us-east-1/s3/aws4_request, SignedHeaders=host;range;x-amz-content-sha256;x-amz-date, Signature=f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41")
    }

    @Test func presignedGet() throws {
        let destination = try UploadDestination(
            endpoint: "https://s3.amazonaws.com", region: "us-east-1", bucket: "examplebucket", accessKeyID: Self.credentials.accessKeyID,
            addressing: .virtualHosted, linkLifetime: 86400
        ).resolve().get()
        let link = S3Requests.presignedLink(key: "test.txt", destination: destination, secret: Self.credentials.secretAccessKey, date: Self.date)
        #expect(link.absoluteString == "https://examplebucket.s3.amazonaws.com/test.txt?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Credential=AKIAIOSFODNN7EXAMPLE%2F20130524%2Fus-east-1%2Fs3%2Faws4_request&X-Amz-Date=20130524T000000Z&X-Amz-Expires=86400&X-Amz-SignedHeaders=host&X-Amz-Signature=aeeed9bbccd4d02ee5c0109b86d86835f995330da4c265957d157751f604d404")
    }
}
