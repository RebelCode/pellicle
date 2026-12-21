import Foundation
import OSLog
import UniformTypeIdentifiers
import Upload

/// Why an upload didn't happen, in words fit for a toast. Never carries a key, a signature or a presigned link.
enum UploadFailure: Error, Equatable {
    case notSetUp(String)
    case noSecret
    case unreadable
    case tooLarge
    case refused(String)
    case network(String)
    case cancelled

    var message: String {
        switch self {
        case .notSetUp(let problem): problem
        case .noSecret: "Add the secret key in Upload settings."
        case .unreadable: "The file couldn\u{2019}t be read."
        case .tooLarge: "Files over 5 GB can\u{2019}t be uploaded in one go."
        case .refused(let summary): "The storage refused it (\(summary))."
        case .network(let summary): "Couldn\u{2019}t reach the storage (\(summary))."
        case .cancelled: "Upload cancelled."
        }
    }

    /// True when Settings is where it gets fixed.
    var needsSettings: Bool {
        switch self {
        case .notSetUp, .noSecret: true
        default: false
        }
    }
}

struct UploadResult {
    let key: String
    let link: URL
    /// Nil for a public link.
    let expiresAt: Date?
    let attempts: Int
}

/// Uploads files to the storage set in Settings: signs each attempt afresh, retries what's worth retrying and
/// makes the link. Logs only the host's status codes, never keys, signatures or links.
final class UploadService {
    static let shared = UploadService()

    var retry = UploadRetry()
    static let largestUpload: Int64 = 5 << 30

    #if DEBUG
    private(set) var debugLastAttempts = 0
    private(set) var debugLastKey: String?
    #endif

    private let settings = SettingsStore.shared
    private let secret = UploadSecret.shared

    /// The destination and the key to sign with, or what's missing.
    func credentials() -> Result<(UploadDestination.Resolved, String), UploadFailure> {
        switch settings.uploadDestination.resolve() {
        case .failure(let problem): return .failure(.notSetUp(problem.message))
        case .success(let destination):
            guard let key = secret.read() else { return .failure(.noSecret) }
            return .success((destination, key))
        }
    }

    var isSetUp: Bool {
        (try? settings.uploadDestination.resolve().get()) != nil && secret.isSaved
    }

    func upload(file: URL, name: String?, progress: (@Sendable (Double) -> Void)? = nil) async -> Result<UploadResult, UploadFailure> {
        let (destination, secretKey): (UploadDestination.Resolved, String)
        switch credentials() {
        case .failure(let failure): return .failure(failure)
        case .success(let pair): (destination, secretKey) = pair
        }
        guard let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int64 else { return .failure(.unreadable) }
        guard size <= Self.largestUpload else { return .failure(.tooLarge) }
        guard let hash = try? await Task.detached(priority: .userInitiated, operation: { try PayloadHash.of(fileAt: file) }).value else {
            return .failure(.unreadable)
        }
        var generator = SystemRandomNumberGenerator()
        let key = ObjectKey.make(
            prefix: destination.prefix, name: settings.uploadRandomNames ? nil : name, fileExtension: file.pathExtension, using: &generator
        )
        let contentType = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let sent = await send(
            { S3Requests.put(key: key, payloadHash: hash, contentType: contentType, destination: destination, secret: secretKey, date: $0) },
            file: file, destination: destination, secretKey: secretKey, progress: progress
        )
        #if DEBUG
        debugLastKey = key
        #endif
        switch sent {
        case .failure(let failure): return .failure(failure)
        case .success(let attempts):
            if let link = destination.publicLink(forKey: key) {
                return .success(UploadResult(key: key, link: link, expiresAt: nil, attempts: attempts))
            }
            let now = Date()
            let link = S3Requests.presignedLink(key: key, destination: destination, secret: secretKey, date: now)
            return .success(UploadResult(key: key, link: link, expiresAt: now.addingTimeInterval(TimeInterval(destination.linkLifetime)), attempts: attempts))
        }
    }

    /// Puts a small file and deletes it again; with a public link address, also checks the link opens.
    func testConnection() async -> Result<String, UploadFailure> {
        let (destination, secretKey): (UploadDestination.Resolved, String)
        switch credentials() {
        case .failure(let failure): return .failure(failure)
        case .success(let pair): (destination, secretKey) = pair
        }
        var generator = SystemRandomNumberGenerator()
        let key = destination.prefix + ".pellicle-test-\(ObjectKey.random(using: &generator)).txt"
        let body = Data("Pellicle connection test\n".utf8)
        let hash = SigV4.sha256Hex(body)
        let put = await send(
            { S3Requests.put(key: key, payloadHash: hash, contentType: "text/plain", destination: destination, secret: secretKey, date: $0) },
            data: body, destination: destination, secretKey: secretKey, progress: nil
        )
        if case .failure(let failure) = put { return .failure(failure) }
        var linkNote = ""
        if let link = destination.publicLink(forKey: key) {
            let opened = try? await UploadTransport.fetch(link)
            if opened?.status == 200, opened?.body == body {
                linkNote = " Public links open."
            } else {
                linkNote = " The public link address didn\u{2019}t open the file (\(opened.map { "HTTP \($0.status)" } ?? "no answer")); check it points at this bucket."
            }
        }
        let deleted = await send(
            { S3Requests.delete(key: key, destination: destination, secret: secretKey, date: $0) },
            destination: destination, secretKey: secretKey, progress: nil
        )
        if case .failure(let failure) = deleted {
            return .failure(.refused("uploading works, removing the test file didn\u{2019}t: \(failure.message)"))
        }
        return .success("Connected: uploaded and removed a test file.\(linkNote)")
    }

    /// Sends one request, signed again for every attempt, retrying dropped connections and server errors.
    private func send(
        _ sign: (Date) -> SignedRequest, file: URL? = nil, data: Data? = nil, destination: UploadDestination.Resolved, secretKey: String,
        progress: (@Sendable (Double) -> Void)?
    ) async -> Result<Int, UploadFailure> {
        var attempt = 0
        while true {
            attempt += 1
            #if DEBUG
            debugLastAttempts = attempt
            #endif
            guard !Task.isCancelled else { return .failure(.cancelled) }
            let request = sign(Date())
            let outcome: UploadRetry.Outcome
            let failure: UploadFailure
            do {
                let response = try await UploadTransport.send(request, file: file, data: data, progress: progress)
                Logger.pellicle.info("Upload \(request.method, privacy: .public) to \(destination.host, privacy: .private): HTTP \(response.status, privacy: .public), attempt \(attempt, privacy: .public)")
                if (200..<300).contains(response.status) { return .success(attempt) }
                outcome = .status(response.status)
                failure = .refused(UploadDiagnostics.summary(status: response.status, body: response.body, redacting: [secretKey, destination.accessKeyID]))
            } catch let error as URLError {
                if error.code == .cancelled { return .failure(.cancelled) }
                Logger.pellicle.error("Upload to \(destination.host, privacy: .private) failed: URLError \(error.code.rawValue, privacy: .public), attempt \(attempt, privacy: .public)")
                outcome = .transport(error.code)
                failure = .network(Self.describe(error.code))
            } catch is CancellationError {
                return .failure(.cancelled)
            } catch {
                return .failure(.network("an unexpected error"))
            }
            guard retry.shouldRetry(after: outcome, attempt: attempt) else { return .failure(failure) }
            try? await Task.sleep(for: .seconds(retry.delay(after: attempt)))
        }
    }

    private static func describe(_ code: URLError.Code) -> String {
        switch code {
        case .timedOut: "it timed out"
        case .notConnectedToInternet: "this Mac is offline"
        case .cannotFindHost, .dnsLookupFailed: "the endpoint\u{2019}s host wasn\u{2019}t found"
        case .cannotConnectToHost: "the endpoint didn\u{2019}t answer"
        case .networkConnectionLost: "the connection dropped"
        case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot,
             .secureConnectionFailed: "its TLS certificate wasn\u{2019}t trusted"
        case .appTransportSecurityRequiresSecureConnection: "it needs https"
        default: "network error \(code.rawValue)"
        }
    }
}
