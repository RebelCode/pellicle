#if DEBUG
import AppKit
import OSLog
import Upload
import Utilities

extension DebugSelfTest {
    // MARK: Upload

    /// Uploads against MockS3 on 127.0.0.1: signing headers, retries, links, History, the card's progress, the
    /// failure toast's Retry, the URL route, and that the secret key is nowhere in settings, backups or logs.
    static func upload() async {
        let started = Date()
        var generator = SystemRandomNumberGenerator()
        let secretValue = "pellicle-secret-" + ObjectKey.random(using: &generator)
        let accessKeyID = "AKIDPELLICLESELFTEST"
        let mock = MockS3(accessKeyID: accessKeyID, secret: secretValue, region: "auto", bucket: "shots")
        let port: UInt16
        do {
            port = try await mock.start()
        } catch {
            check("mock S3 listens on 127.0.0.1", false, "\(error)")
            return
        }
        check("mock S3 listens on 127.0.0.1", port > 0, "port \(port)")
        defer { mock.stop() }

        let settings = SettingsStore.shared
        let service = UploadService.shared
        let controller = UploadController.shared
        service.retry = UploadRetry(maxAttempts: 3, baseDelay: 0.05)
        settings.uploadEndpoint = "http://127.0.0.1:\(port)"
        settings.uploadRegion = "auto"
        settings.uploadBucket = "shots"
        settings.uploadAccessKeyID = accessKeyID
        settings.uploadPrefix = "self test"
        settings.uploadPublicURL = ""
        settings.uploadLinkLifetime = 3600
        settings.uploadRandomNames = true
        check("not set up without the secret key", !service.isSetUp, "")
        UploadSecret.shared.save(secretValue)
        check("set up once the key is saved", service.isSetUp, "")

        // Endpoint rules.
        let remoteHTTP = UploadDestination(endpoint: "http://s3.example.com", bucket: "shots", accessKeyID: "AKID").resolve()
        let localHTTP = UploadDestination(endpoint: "http://localhost:9000", bucket: "shots", accessKeyID: "AKID").resolve()
        check("plain http to another host is refused, localhost is allowed", remoteHTTP == .failure(.insecureEndpoint) && (try? localHTTP.get()) != nil, "\(remoteHTTP)")

        // Test Connection.
        let test = await service.testConnection()
        let testRequests = mock.seen.map { "\($0.method) \($0.status)" }
        check("Test Connection puts a file and deletes it", (try? test.get()) != nil && testRequests == ["PUT 200", "DELETE 204"] && mock.objects.isEmpty,
              "\(test) \(testRequests)")

        // A card: menus, progress, link, History.
        let capture = Capture(kind: .image(pattern(width: 240, height: 160), scale: 2))
        HistoryStore.shared.add(capture)
        QuickAccessController.shared.show(capture)
        guard let card = await waitFor(3, { QuickAccessController.shared.cardView(for: capture.id) }) else {
            check("card shows", false, "")
            return
        }
        check("the card's menu offers Upload and Copy Link", card.debugMenuTitles.contains("Upload and Copy Link"), "\(card.debugMenuTitles)")
        check("the Share menu lists Upload and Copy Link first", Sharing.debugServiceTitles([URL(fileURLWithPath: "/tmp/a.png")], upload: {}).first == Sharing.uploadTitle
              && !Sharing.debugServiceTitles([URL(fileURLWithPath: "/tmp/a.png")], upload: nil).contains(Sharing.uploadTitle), "")
        let before = mock.seen.count
        card.upload()
        let shown = card.debugProgressShown
        check("the card shows upload progress", shown?.title == "Uploading" && card.isBusy, "\(String(describing: shown))")
        let finished = await waitFor(10) { controller.isUploading(capture.id) ? nil : true } ?? false
        check("the upload finishes", finished, "")
        let reported = await waitFor(2) { controller.debugProgress.last == 1 ? true : nil } ?? false
        check("the transport reported progress up to 100%", reported, "\(controller.debugProgress)")
        let put = mock.seen.dropFirst(before).first { $0.method == "PUT" }
        let day = SigV4.dayStamp(Date())
        let authorization = put?.headers["authorization"] ?? ""
        check("the PUT carries SigV4 headers", authorization.hasPrefix("AWS4-HMAC-SHA256 Credential=\(accessKeyID)/\(day)/auto/s3/aws4_request, SignedHeaders=host;x-amz-content-sha256;x-amz-date, Signature=")
              && put?.headers["x-amz-date"]?.count == 16 && put?.headers["x-amz-content-sha256"] == put?.bodyHash, String(authorization.prefix(120)))
        check("the mock verified its signature", put?.signatureValid == true && put?.status == 200, "\(put?.status ?? 0)")
        let key = service.debugLastKey ?? ""
        let random = key.hasPrefix("self test/") ? key.dropFirst("self test/".count).dropLast(".png".count) : ""
        check("the name is random and in the folder", key.hasSuffix(".png") && random.count == ObjectKey.randomLength && random.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }, key)
        let link = controller.debugLastLink
        check("without a public address the link is presigned", link?.query?.contains("X-Amz-Signature=") == true && link?.query?.contains("X-Amz-Expires=3600") == true, "")
        if let link {
            let opened = try? await UploadTransport.fetch(link)
            check("the presigned link opens the upload", opened?.status == 200 && opened?.body == mock.objects[key], "HTTP \(opened?.status ?? 0)")
            let tampered = URL(string: link.absoluteString.replacingOccurrences(of: "X-Amz-Expires=3600", with: "X-Amz-Expires=3601"))!
            let refused = try? await UploadTransport.fetch(tampered)
            check("control: an altered link is refused", refused?.status == 403, "HTTP \(refused?.status ?? 0)")
        }
        check("the link is on the pasteboard", UploadController.pasteboard.string(forType: .string) == link?.absoluteString, "")
        let remembered = await waitFor(5) { HistoryStore.shared.record(for: capture.id)?.upload?.link == link?.absoluteString ? true : nil } ?? false
        check("History remembers the link", remembered, HistoryStore.shared.record(for: capture.id)?.upload?.link.prefix(40).description ?? "nil")
        let closed = await waitFor(3) { QuickAccessController.shared.cardView(for: capture.id) == nil ? true : nil } ?? false
        check("the card closes after its upload", closed, "")

        // A control for the mock itself: a request signed with another key must fail.
        if let destination = try? settings.uploadDestination.resolve().get() {
            let forged = S3Requests.put(key: "forged.png", payloadHash: SigV4.emptyPayloadHash, contentType: "image/png", destination: destination, secret: "not-the-key", date: Date())
            let answer = try? await UploadTransport.send(forged, data: Data())
            check("control: a wrong key is refused", answer?.status == 403 && mock.seen.last?.signatureValid == false && mock.objects["forged.png"] == nil, "HTTP \(answer?.status ?? 0)")
        }

        // Retries.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-upload-\(UUID().uuidString).png")
        _ = try? OutputService.shared.save(Capture(kind: .image(pattern(width: 64, height: 64), scale: 1)), to: file)
        mock.failNextPuts([503, 503])
        let retried = await service.upload(file: file, name: nil)
        check("two 503s are retried and the third attempt lands", (try? retried.get())?.attempts == 3 && service.debugLastAttempts == 3, "\(retried)")
        mock.failNextPuts([403])
        let refused = await service.upload(file: file, name: nil)
        check("control: a 403 isn't retried", service.debugLastAttempts == 1 && { if case .failure(.refused) = refused { true } else { false } }(), "\(refused)")

        // The failure toast, and its Retry.
        mock.failNextPuts([403])
        let messagesBefore = HUD.debugMessages.count
        controller.upload(file: file, historyID: nil, name: nil)
        _ = await waitFor(5) { controller.debugLastFailure == nil ? nil : true }
        let toast = HUD.debugMessages.dropFirst(messagesBefore).last ?? ""
        check("a failure says why", toast.hasPrefix("Couldn\u{2019}t upload: The storage refused it (HTTP 403 AccessDenied"), toast)
        let firstLink = controller.debugLastLink
        HUD.debugPerformAction()
        let recovered = await waitFor(5) { controller.debugLastLink != firstLink ? true : nil } ?? false
        check("Retry on the toast uploads it", recovered && controller.debugLastFailure == nil, "\(String(describing: controller.debugLastFailure))")

        // What a refusal shows leaves out the request the store echoed.
        mock.failNextPuts([])
        settings.uploadAccessKeyID = "AKIDSOMEONEELSE"
        let echoed = await service.upload(file: file, name: nil)
        let echoText = { if case .failure(let failure) = echoed { failure.message } else { "" } }()
        check("an echoed request is kept out of the message", echoText.contains("SignatureDoesNotMatch") && !echoText.contains("AKIDSOMEONEELSE") && !echoText.contains("StringToSign"), echoText)
        settings.uploadAccessKeyID = accessKeyID

        // A public address.
        settings.uploadPublicURL = "http://127.0.0.1:\(port)/public"
        let publicUpload = await service.upload(file: file, name: nil)
        let publicLink = try? publicUpload.get().link
        let expected = "http://127.0.0.1:\(port)/public/self%20test/"
        check("with a public address the link is built from it", publicLink?.absoluteString.hasPrefix(expected) == true && publicLink?.query == nil && (try? publicUpload.get())?.expiresAt == nil,
              publicLink?.absoluteString ?? "nil")
        if let publicLink {
            let opened = try? await UploadTransport.fetch(publicLink)
            check("the public link opens the upload", opened?.status == 200 && opened?.body == (try? Data(contentsOf: file)), "HTTP \(opened?.status ?? 0)")
        }
        let publicTest = await service.testConnection()
        check("Test Connection checks public links", (try? publicTest.get())?.contains("Public links open") == true, "\(publicTest)")
        settings.uploadPublicURL = ""

        // Kept names, when random names are off.
        settings.uploadRandomNames = false
        _ = await service.upload(file: file, name: "Team shot 1")
        let keptKey = service.debugLastKey ?? ""
        _ = await service.upload(file: file, name: "Team shot 1")
        check("names are kept when asked, made safe, with a tag so nothing is replaced",
              keptKey.wholeMatch(of: /self test\/Team-shot-1-[A-Za-z0-9]{6}\.png/) != nil && service.debugLastKey != keptKey && mock.objects[keptKey] != nil, keptKey)
        settings.uploadRandomNames = true

        // Content types: pictures open in the browser, anything else downloads.
        let pngType = mock.seen.last { $0.method == "PUT" && $0.status == 200 }?.headers["content-type"]
        let svg = FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-upload-\(UUID().uuidString).svg")
        try? Data("<svg xmlns=\"http://www.w3.org/2000/svg\"><script>alert(1)</script></svg>".utf8).write(to: svg)
        _ = await service.upload(file: svg, name: nil)
        let svgType = mock.seen.last { $0.method == "PUT" }?.headers["content-type"]
        check("a PNG goes up as image/png and an SVG as plain bytes", pngType == "image/png" && svgType == "application/octet-stream", "\(pngType ?? "nil") \(svgType ?? "nil")")
        try? FileManager.default.removeItem(at: svg)

        // A capture a link started is still being delivered when the person does something themselves: it still
        // asks, because where it started travels with it.
        let confirmation = UploadConfirmation.shared
        let automated = Capture(kind: .image(pattern(width: 120, height: 90), scale: 2))
        let automatedBefore = mock.objects.count
        let automatedDelivery = Task { await AppCoordinator.shared.deliver(automated, then: .upload, userInitiated: false) }
        AppCoordinator.shared.perform(.togglePins, userInitiated: true)
        await automatedDelivery.value
        try? await Task.sleep(for: .milliseconds(300))
        let prompt = confirmation.pending
        check("control: a link's capture asks even when the person acts while it's under way",
              prompt != nil && mock.objects.count == automatedBefore && prompt?.host == "127.0.0.1:\(port)", "\(prompt?.name ?? "no prompt")")
        check("the prompt names the file and the storage, with Upload off at first",
              confirmation.debugPanel?.isVisible == true && !confirmation.debugUploadEnabled && prompt?.name.isEmpty == false, "")

        // A second request can't take the open prompt's place.
        if case .run(let work) = URLRouter.automation(for: "upload", value: { $0 == "file" ? file.path : nil }, activate: false) { work() }
        check("a second request is dropped, not swapped in", confirmation.pending?.id == prompt?.id && confirmation.pending?.name == prompt?.name,
              confirmation.pending?.name ?? "nil")

        // Clicks too soon, or for a prompt that's gone, do nothing.
        confirmation.debugPress(upload: true)
        let early = prompt.map { confirmation.answer($0.id, upload: true, at: $0.shownAt + .milliseconds(200)) } ?? true
        let stale = prompt.map { confirmation.answer(UUID(), upload: true, at: $0.shownAt + .seconds(2)) } ?? true
        check("Upload ignores clicks in its first moment and for other prompts", !early && !stale && confirmation.pending != nil && mock.objects.count == automatedBefore, "")
        let enabled = await waitFor(2) { confirmation.debugUploadEnabled ? true : nil } ?? false
        confirmation.debugPress(upload: true)
        let landed = await waitFor(10) { HistoryStore.shared.record(for: automated.id)?.upload != nil ? true : nil } ?? false
        check("after the pause, Upload uploads it and History remembers the link",
              enabled && confirmation.pending == nil && landed && mock.objects.count == automatedBefore + 1, "")

        // And the other way round: the person's own capture doesn't ask when a link fires during it.
        let own = Capture(kind: .image(pattern(width: 100, height: 80), scale: 2))
        let ownBefore = mock.objects.count
        let ownDelivery = Task { await AppCoordinator.shared.deliver(own, then: .upload, userInitiated: true) }
        AppCoordinator.shared.perform(.togglePins, userInitiated: false)
        await ownDelivery.value
        let ownLanded = await waitFor(10) { HistoryStore.shared.record(for: own.id)?.upload != nil ? true : nil } ?? false
        check("the person's own capture uploads straight away even when a link fires during it",
              ownLanded && confirmation.pending == nil && mock.objects.count == ownBefore + 1, "")

        // The URL route, behind the automation gate.
        let blocked = AutomationLink.evaluate(route: "upload", allowed: false) { true }
        check("the upload link is blocked with automation off", { if case .blocked = blocked { true } else { false } }(), "")
        let countBefore = mock.objects.count
        if case .run(let work) = URLRouter.automation(for: "upload", value: { $0 == "file" ? file.path : nil }, activate: false) {
            work()
            let routePrompt = confirmation.pending
            check("control: pellicle://upload asks before anything goes out",
                  routePrompt?.name == file.lastPathComponent && mock.objects.count == countBefore, routePrompt?.name ?? "no prompt")
            confirmation.debugPress(upload: false)
            try? await Task.sleep(for: .milliseconds(300))
            check("Don\u{2019}t Upload sends nothing", confirmation.pending == nil && mock.objects.count == countBefore, "")
            work()
            _ = await waitFor(2) { confirmation.debugUploadEnabled ? true : nil }
            confirmation.debugPress(upload: true)
            let routed = await waitFor(5) { mock.objects.count > countBefore ? true : nil } ?? false
            check("pellicle://upload?file= uploads the file once confirmed", routed, "")
        } else {
            check("pellicle://upload?file= uploads the file", false, "no run")
        }
        let text = FileManager.default.temporaryDirectory.appendingPathComponent("pellicle-upload-\(UUID().uuidString).txt")
        try? Data("x".utf8).write(to: text)
        if case .invalid = URLRouter.automation(for: "upload", value: { $0 == "file" ? text.path : nil }, activate: false) {
            check("the upload link only takes images and movies", true, "")
        } else {
            check("the upload link only takes images and movies", false, "")
        }
        try? FileManager.default.removeItem(at: text)

        // The secret key is nowhere it shouldn't be.
        let defaults = settings.storage.dictionaryRepresentation()
        check("control: the search finds a planted key", Self.contains(["planted": ["deep": Data(secretValue.utf8)]], secretValue), "")
        check("the secret key isn't in settings", !Self.contains(defaults, secretValue), "\(defaults.count) keys searched")
        let backup = (try? SettingsBackup.encode(SettingsBackup.Contents(preferences: defaults))) ?? Data()
        let decoded = try? SettingsBackup.decode(backup)
        let uploadKeys = decoded.map { Set($0.preferences.keys).intersection(SettingsBackup.leftOut) } ?? ["unreadable"]
        check("the secret key isn't in a backup, nor any upload setting", backup.count > 100 && backup.firstRange(of: Data(secretValue.utf8)) == nil && uploadKeys.isEmpty,
              "\(backup.count) bytes, upload keys \(uploadKeys.sorted())")
        let logged = Self.loggedMessages(since: started)
        check("the secret key and signatures stay out of the log", logged.count > 3 && !logged.contains { $0.contains(secretValue) || $0.contains("X-Amz-Signature") || $0.contains("Signature=") },
              "\(logged.count) log lines searched")
        check("control: the log search sees upload lines", logged.contains { $0.hasPrefix("Upload PUT") }, "")

        try? FileManager.default.removeItem(at: file)
        UploadSecret.shared.remove()
        UploadController.pasteboard.releaseGlobally()
        info("requests", "\(mock.seen.count) seen by the mock, \(mock.objects.count) objects kept")
    }

    /// True when the text appears in any string or data value, however deep.
    private static func contains(_ value: Any, _ text: String) -> Bool {
        switch value {
        case let string as String: return string.contains(text)
        case let data as Data: return data.firstRange(of: Data(text.utf8)) != nil
        case let array as [Any]: return array.contains { contains($0, text) }
        case let dictionary as [String: Any]: return dictionary.contains { $0.key.contains(text) || contains($0.value, text) }
        default: return false
        }
    }

    private static func loggedMessages(since date: Date) -> [String] {
        guard let store = try? OSLogStore(scope: .currentProcessIdentifier),
              let entries = try? store.getEntries(at: store.position(date: date)) else { return [] }
        return entries.compactMap { ($0 as? OSLogEntryLog)?.composedMessage }
    }
}
#endif
