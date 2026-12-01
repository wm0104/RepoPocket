// PRODUCTION_COMMON

// Only observation plumbing and ImageIO are substituted in this portable state/transport fixture.
// The separate Apple fixture executes the real image preparation implementation.
protocol ObservableObject {}
@propertyWrapper struct Published<Value> {
    var wrappedValue: Value
    init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
}
enum RefreshFailure {
    static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }
}
enum AccountStore { static var activeID = "fixture"; static var generation = UUID() }
enum CredentialStore { static func read(account: String) -> String { "fixture-token" } }
struct GitHubMessage: Decodable { let message: String }
enum CommentPhotoPreparation {
    static func prepare(_ selection: PhotoLibrarySelection) throws -> [CommentPhotoAttachment] {
        let owner = try CommentPhotoFiles(selection)
        return try selection.files.map { file in
            try Task.checkCancellation()
            let bytes = try FileManager.default.attributesOfItem(atPath: file.path)[.size] as! NSNumber
            return CommentPhotoAttachment(file: file, contentType: "image/png", byteCount: bytes.int64Value,
                                          alt: file.deletingPathExtension().lastPathComponent, owner: owner)
        }
    }
}
@MainActor final class GitHub {
    let accountID = AccountStore.activeID
    private let accountGeneration = AccountStore.generation
    private let session: URLSession
    var isCurrentSession: Bool { accountID == AccountStore.activeID && accountGeneration == AccountStore.generation }
    init() {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PhotoProtocol.self]; config.urlCache = nil
        session = URLSession(configuration: config)
    }
    func requireWriteAccess(_ repo: String) async throws { preconditionFailure("Photos must use the attachment permission gate") }
    func communityRead(_ path: String) async throws -> Data { preconditionFailure("Unexpected workflow read") }
    // PRODUCTION_REQUEST
    // PRODUCTION_CHECK
    // PRODUCTION_UPLOAD
    // PRODUCTION_MUTATE
}
// PRODUCTION_DRAFT

private struct PhotoReply {
    let code: Int
    let body: String
    var held = false
}
private final class PhotoProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var replies: [PhotoReply] = []
    private static var requests: [URLRequest] = []
    private static var held: [(PhotoProtocol, PhotoReply)] = []
    private var stopped = false
    static func reset(_ values: [PhotoReply]) {
        lock.lock(); defer { lock.unlock() }
        precondition(held.isEmpty); requests = []; replies = values
    }
    static var captured: [URLRequest] { lock.lock(); defer { lock.unlock() }; return requests }
    static func releaseHeld() {
        lock.lock(); let pending = held; held = []; lock.unlock()
        pending.forEach { $0.0.deliver($0.1) }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var captured = request
        captured.httpBody = Self.body(request)
        Self.lock.lock()
        Self.requests.append(captured)
        precondition(!Self.replies.isEmpty, "Unexpected request \(request.httpMethod!) \(request.url!)")
        let reply = Self.replies.removeFirst()
        if reply.held { Self.held.append((self, reply)) }
        Self.lock.unlock()
        if !reply.held { deliver(reply) }
    }
    private func deliver(_ reply: PhotoReply) {
        Self.lock.lock(); let cancelled = stopped; Self.lock.unlock()
        guard !cancelled else { return }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.code, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() { Self.lock.lock(); stopped = true; Self.lock.unlock() }
    private static func body(_ request: URLRequest) -> Data? {
        if let bytes = request.httpBody { return bytes }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open(); defer { stream.close() }
        var bytes = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            bytes.append(contentsOf: buffer.prefix(count))
        }
        return bytes
    }
}

@main private struct PhotoTests {
    static let first = "https://github.com/user-attachments/assets/11111111-1111-1111-1111-111111111111"
    static let second = "https://github.com/user-attachments/assets/22222222-2222-2222-2222-222222222222"
    static let access = PhotoReply(code: 200, body: #"{"id":42,"permissions":{"push":true}}"#)
    static let denied = PhotoReply(code: 200, body: #"{"id":42,"permissions":{"push":false}}"#)
    static func asset(_ value: String, held: Bool = false) -> PhotoReply {
        PhotoReply(code: 201, body: "{\"url\":\"" + value + "\"}", held: held)
    }
    static func expect(_ value: @autoclosure () throws -> Bool) rethrows { let result = try value(); precondition(result) }
    @MainActor static func drain(_ draft: CollaborationPhotoDraft) async throws {
        let deadline = Date().addingTimeInterval(10)
        while draft.busy { precondition(Date() < deadline); try await Task.sleep(nanoseconds: 1_000_000) }
    }
    @MainActor static func waitRequests(_ count: Int) async throws {
        let deadline = Date().addingTimeInterval(10)
        while PhotoProtocol.captured.count < count { precondition(Date() < deadline); try await Task.sleep(nanoseconds: 1_000_000) }
    }
    @MainActor static func add(_ names: [String], to draft: CollaborationPhotoDraft, api: GitHub, base: URL) async throws {
        let selection = try PhotoLibrarySelection()
        for name in names {
            let file = base.appendingPathComponent(name)
            try Data([137, 80, 78, 71, 13, 10, 26, 10, UInt8(selection.files.count + 1)]).write(to: file)
            try selection.copy(file, suggestedName: name, preferredExtension: "png", check: {})
        }
        draft.prepare(selection, api: api); try await drain(draft)
        precondition(draft.error.isEmpty)
    }
    @MainActor static func send(_ draft: CollaborationPhotoDraft, api: GitHub, number: Int? = 4, title: String = "", reply: CommentReplyContext? = nil,
                                completed: @escaping () -> Void = {}) {
        draft.send(api: api, repo: "o/r", number: number, title: title, replyContext: reply, send: { submittedText in
            _ = try await api.communityMutate("o/r", action: number.map { .comment($0) } ?? .createIssue, title: title, text: submittedText)
        }, completed: completed)
    }
    static func postedBody() throws -> [String: Any] {
        let request = PhotoProtocol.captured.last!
        return try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
    }
    @MainActor static func main() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let api = GitHub(), draft = CollaborationPhotoDraft()
        PhotoProtocol.reset([])
        try await add(["one.png"], to: draft, api: api, base: base)
        try await add(["two.png"], to: draft, api: api, base: base)
        precondition(draft.photos.count == 2 && PhotoProtocol.captured.isEmpty)
        let firstFile = draft.photos[0].file
        let firstBytes = try Data(contentsOf: firstFile)
        draft.text = "editable draft"
        PhotoProtocol.reset([access, asset(first), access, .init(code: 500, body: #"{"message":"offline"}"#)])
        var completions = 0
        send(draft, api: api) { completions += 1 }
        send(draft, api: api) { preconditionFailure("Repeated send was accepted") }
        try await drain(draft)
        precondition(completions == 0 && draft.photos.count == 1 && draft.text.contains(first) && !draft.text.contains(second))
        precondition(draft.error.contains("未发送评论") && draft.error.contains("已保留"))
        let requests = PhotoProtocol.captured
        precondition(requests.count == 4 && requests.allSatisfy { $0.url!.host != "api.github.com" || $0.httpMethod == "GET" })
        let upload = requests[1]
        precondition(upload.url!.scheme == "https" && upload.url!.host == "uploads.github.com" && upload.url!.path == "/user-attachments/assets")
        let query = URLComponents(url: upload.url!, resolvingAgainstBaseURL: false)!.queryItems!
        precondition(Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value!) }) == ["name": "one.png", "content_type": "image/png", "repository_id": "42"])
        precondition(upload.httpMethod == "POST" && upload.value(forHTTPHeaderField: "Content-Type") == "application/octet-stream")
        precondition(upload.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-token" && upload.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
        precondition(upload.value(forHTTPHeaderField: "Content-Length") == String(firstBytes.count))
        #if os(Linux)
        // swift-corelibs URLProtocol drops upload-from-file bodies; Darwin must assert the actual streamed bytes.
        if let body = upload.httpBody { precondition(body == firstBytes) }
        #else
        precondition(upload.httpBody == firstBytes, "Upload must stream the original file bytes")
        #endif
        draft.text += "\nuser edit before retry"
        PhotoProtocol.reset([access, asset(second), .init(code: 201, body: "{}")])
        send(draft, api: api) { completions += 1 }; try await drain(draft)
        precondition(completions == 1 && draft.photos.isEmpty && draft.text.contains("user edit before retry"))
        precondition(draft.text.components(separatedBy: first).count == 2 && draft.text.contains(second))
        precondition(PhotoProtocol.captured.count == 3 && PhotoProtocol.captured[1].url!.query!.contains("two.png"))
        try expect(try postedBody()["body"] as? String == draft.text)
        precondition(!FileManager.default.fileExists(atPath: firstFile.path), "Uploaded queue entries must release owned originals")

        // Denied attachments do not block ordinary comments and never create an asset.
        let readOnly = CollaborationPhotoDraft(), readAPI = GitHub()
        PhotoProtocol.reset([denied]); await readOnly.checkAccess(api: readAPI, repo: "o/r")
        precondition(!readOnly.canChoosePhotos && readOnly.accessReason == CommentPhotoRules.permissionHelp)
        readOnly.text = "plain text"
        PhotoProtocol.reset([.init(code: 201, body: "{}")]); send(readOnly, api: readAPI); try await drain(readOnly)
        precondition(PhotoProtocol.captured.count == 1 && PhotoProtocol.captured[0].url!.path == "/repos/o/r/issues/4/comments")
        try await add(["denied.png"], to: readOnly, api: readAPI, base: base)
        PhotoProtocol.reset([denied]); send(readOnly, api: readAPI); try await drain(readOnly)
        precondition(PhotoProtocol.captured.count == 1 && PhotoProtocol.captured.allSatisfy { $0.httpMethod == "GET" })
        precondition(readOnly.photos.count == 1 && readOnly.text == "plain text")
        PhotoProtocol.reset([.init(code: 200, body: #"{"id":42}"#)])
        send(readOnly, api: readAPI); try await drain(readOnly)
        precondition(PhotoProtocol.captured.count == 1 && PhotoProtocol.captured[0].httpMethod == "GET" && readOnly.photos.count == 1)
        let cancelledAccess = CollaborationPhotoDraft()
        PhotoProtocol.reset([PhotoReply(code: 200, body: access.body, held: true)])
        let accessTask = Task { await cancelledAccess.checkAccess(api: readAPI, repo: "o/r") }
        try await waitRequests(1); cancelledAccess.cancel(); PhotoProtocol.releaseHeld(); await accessTask.value
        precondition(!cancelledAccess.canChoosePhotos)

        // Photo-only comments and quoted replies go through the same final body rules.
        for quoted in [false, true] {
            let photoOnly = CollaborationPhotoDraft()
            try await add(["only.png"], to: photoOnly, api: api, base: base)
            let reply = quoted ? CommentReplyContext(id: 7, login: "alice", body: "original quote", url: nil) : nil
            _ = try photoOnly.submission(repo: "o/r", number: 4, title: "", replyContext: reply, reservingPhotos: true)
            PhotoProtocol.reset([access, asset(first), .init(code: 201, body: "{}")])
            send(photoOnly, api: api, reply: reply); try await drain(photoOnly)
            let body = try postedBody()["body"] as! String
            precondition(body.contains("![only](" + first + ")") && !photoOnly.busy && photoOnly.error.isEmpty)
            precondition(!quoted || (body.contains("回复 @alice") && body.contains("> original quote") && body.contains("#issuecomment-7")))
        }
        let titleOnly = CollaborationPhotoDraft()
        PhotoProtocol.reset([.init(code: 201, body: "{}")]); send(titleOnly, api: api, number: nil, title: "title only"); try await drain(titleOnly)
        try expect(try postedBody()["body"] as? String == "")
        try expect(try postedBody()["title"] as? String == "title only")
        precondition(PhotoProtocol.captured.last!.url!.path == "/repos/o/r/issues")

        // Budget every pending URL and escaped alt before the first write, including the quote.
        let budget = CollaborationPhotoDraft()
        try await add(["budget.png"], to: budget, api: api, base: base)
        budget.text = String(repeating: "a", count: 59_500)
        PhotoProtocol.reset([]); send(budget, api: api); precondition(!budget.busy && !budget.error.isEmpty && PhotoProtocol.captured.isEmpty)
        send(budget, api: api, number: nil, title: ""); precondition(PhotoProtocol.captured.isEmpty)
        budget.text = String(repeating: "中", count: 20_000)
        send(budget, api: api); precondition(PhotoProtocol.captured.isEmpty)
        let quote = CommentReplyContext(id: 7, login: "alice", body: String(repeating: "q", count: 8_000), url: nil)
        budget.text = String(repeating: "a", count: 52_000)
        send(budget, api: api, reply: quote); precondition(PhotoProtocol.captured.isEmpty)
        budget.remove(budget.photos[0].id); precondition(budget.photos.isEmpty)
        precondition(CommentPhotoRules.markdown(alt: "a\\[b]\r\nc", url: first) == "![a\\\\\\[b\\]  c](" + first + ")")
        for value in ["http://github.com/user-attachments/assets/id", "https://example.com/user-attachments/assets/id", "https://github.com@evil.com/user-attachments/assets/id", "https://u@github.com/user-attachments/assets/id", first + "?token=x", first + "#frag", "https://github.com:444/user-attachments/assets/id", "https://github.com/other/assets/id", "https://github.com/user-attachments/assets/a%29", "https://github.com/user-attachments/assets/a/b", String(repeating: "a", count: 513)] {
            do { _ = try CommentPhotoRules.validatedAssetURL(value); preconditionFailure("Unsafe returned URL accepted: \(value)") } catch {}
        }

        // No stale upload success can append text or send a comment after cancellation/account change.
        for accountChange in [false, true] {
            let pending = CollaborationPhotoDraft(), pendingAPI = GitHub()
            try await add(["held.png"], to: pending, api: pendingAPI, base: base)
            pending.text = "preserve"
            PhotoProtocol.reset([access, asset(first, held: true)])
            send(pending, api: pendingAPI) { preconditionFailure("Cancelled submission completed") }
            try await waitRequests(2)
            if accountChange { AccountStore.activeID = "other"; AccountStore.generation = UUID() }
            else { pending.cancel() }
            PhotoProtocol.releaseHeld()
            for _ in 0..<30 { try await Task.sleep(nanoseconds: 1_000_000) }
            precondition(pending.text == "preserve" && pending.photos.count == 1 && PhotoProtocol.captured.count == 2)
            if accountChange { pending.cancel(); AccountStore.activeID = "fixture"; AccountStore.generation = UUID() }
        }
        let finalAPI = GitHub(), unknown = CollaborationPhotoDraft()
        try await add(["unknown.png"], to: unknown, api: finalAPI, base: base)
        PhotoProtocol.reset([access, asset(first), .init(code: 503, body: #"{"message":"unconfirmed"}"#)])
        send(unknown, api: finalAPI); try await drain(unknown)
        precondition(unknown.photos.isEmpty && unknown.text.contains(first) && unknown.error.contains("先刷新讨论核实"))
        precondition(PhotoProtocol.captured.count == 3)
        PhotoProtocol.reset([.init(code: 201, body: "{}")]); send(unknown, api: finalAPI); try await drain(unknown)
        precondition(PhotoProtocol.captured.count == 1 && PhotoProtocol.captured[0].url!.host == "api.github.com")
        let invalid = CollaborationPhotoDraft()
        try await add(["bad-url.png"], to: invalid, api: finalAPI, base: base)
        PhotoProtocol.reset([access, asset("https://evil.com/image.png")]); send(invalid, api: finalAPI); try await drain(invalid)
        precondition(invalid.photos.count == 1 && invalid.text.isEmpty && PhotoProtocol.captured.count == 2)
        PhotoProtocol.reset([access, .init(code: 200, body: "{\"url\":\"" + first + "\"}")]); send(invalid, api: finalAPI); try await drain(invalid)
        precondition(invalid.photos.count == 1 && invalid.text.isEmpty && PhotoProtocol.captured.count == 2)
        let policy = OfficialUpdateRedirectPolicy()
        let session = URLSession(configuration: .ephemeral)
        let task = session.dataTask(with: URL(string: "https://uploads.github.com/user-attachments/assets")!)
        var allowed = true
        policy.urlSession(session, task: task, willPerformHTTPRedirection: HTTPURLResponse(url: task.originalRequest!.url!, statusCode: 302, httpVersion: nil, headerFields: nil)!, newRequest: URLRequest(url: URL(string: "https://evil.com/")!)) { allowed = $0 != nil }
        precondition(!allowed); task.cancel(); session.invalidateAndCancel()
        print("PASS production attachment HTTP request/bytes (Darwin), permission zero writes, sequential failure/retry, photo-only and quoted bodies, title-only issue, budget/escaping/URL validation, cancellation/account switch, uncertain comment without automatic retry")
    }
}
