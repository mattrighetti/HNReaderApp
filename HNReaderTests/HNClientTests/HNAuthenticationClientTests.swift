import Darwin
import XCTest

@testable import HNReader

final class HNAuthenticationClientTests: XCTestCase {
    private var cookieStorage: HTTPCookieStorage!
    private var defaults: UserDefaults!
    private var defaultsSuite: String!
    private var session: URLSession!
    private let loginURL = URL(string: "https://auth.hnreader.test/login")!

    override func setUp() {
        super.setUp()

        cookieStorage = HTTPCookieStorage.sharedCookieStorage(
            forGroupContainerIdentifier: "HNAuthenticationClientTests-\(UUID().uuidString)"
        )
        defaultsSuite = "HNAuthenticationClientTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: defaultsSuite)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = cookieStorage
        configuration.protocolClasses = [HNAuthenticationTestProtocol.self]
        session = URLSession(configuration: configuration)
    }

    override func tearDown() {
        session.invalidateAndCancel()
        session = nil
        cookieStorage = nil
        defaults.removePersistentDomain(forName: defaultsSuite)
        defaults = nil
        defaultsSuite = nil
        HNAuthenticationTestProtocol.handler = nil
        super.tearDown()
    }

    func testLoginSubmitsEncodedCredentialsAndStoresSession() async throws {
        HNAuthenticationTestProtocol.handler = { [loginURL] request in
            XCTAssertEqual(request.url, loginURL)
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(
                request.value(forHTTPHeaderField: "Content-Type"),
                "application/x-www-form-urlencoded; charset=utf-8"
            )
            XCTAssertEqual(request.value(forHTTPHeaderField: "Origin"), "https://auth.hnreader.test")

            let fields = Self.formFields(in: request)
            XCTAssertEqual(fields["acct"], "alice")
            XCTAssertEqual(fields["pw"], "a password+&=")
            XCTAssertEqual(fields["goto"], "news")

            return Self.response(
                for: request,
                headers: ["Set-Cookie": "user=session-token; Path=/; Secure; HttpOnly"]
            )
        }

        let client = makeClient()
        let account = try await client.login(username: "  alice\n", password: "a password+&=")

        XCTAssertEqual(account, HNAuthenticatedAccount(username: "alice"))
        let hasActiveSession = await client.hasActiveSession()
        XCTAssertTrue(hasActiveSession)
        XCTAssertEqual(cookieStorage.cookies(for: loginURL)?.first { $0.name == "user" }?.value, "session-token")
        let restoredAccount = await client.currentAccount()
        XCTAssertEqual(restoredAccount, account)
    }

    func testMissingCredentialsDoesNotMakeARequest() async {
        HNAuthenticationTestProtocol.handler = { request in
            XCTFail("Unexpected request to \(request.url?.absoluteString ?? "unknown URL")")
            return Self.response(for: request)
        }

        let client = makeClient()

        await XCTAssertThrowsAuthenticationError(.credentialsRequired) {
            _ = try await client.login(username: " ", password: "password")
        }
        await XCTAssertThrowsAuthenticationError(.credentialsRequired) {
            _ = try await client.login(username: "alice", password: "")
        }
    }

    func testCookieStorageUsesDefaultQoSForUserInitiatedAuthentication() async throws {
        let recordingStorage = RecordingCookieStorage(backingStorage: cookieStorage)
        let client = HNAuthenticationClient(
            session: session,
            cookieStorage: recordingStorage,
            loginURL: loginURL,
            defaults: defaults
        )
        HNAuthenticationTestProtocol.handler = { request in
            Self.response(
                for: request,
                headers: ["Set-Cookie": "user=new-session; Path=/; Secure; HttpOnly"]
            )
        }

        let account = try await Task.detached(priority: .userInitiated) {
            try await client.login(username: "alice", password: "password")
        }.value
        XCTAssertEqual(account, HNAuthenticatedAccount(username: "alice"))

        await Task.detached(priority: .userInitiated) {
            await client.logout()
        }.value
        let restoredAccount = await client.currentAccount()
        XCTAssertNil(restoredAccount)

        let accesses = recordingStorage.accesses
        XCTAssertEqual(Set(accesses.map(\.operation)), ["read", "write", "delete"])
        XCTAssertTrue(accesses.allSatisfy { $0.qos == QOS_CLASS_DEFAULT })
        XCTAssertTrue(accesses.allSatisfy { !$0.isMainThread })
    }

    func testBadLoginIsReportedAsInvalidCredentials() async {
        HNAuthenticationTestProtocol.handler = { request in
            Self.response(for: request, body: "<html><body>Bad login.</body></html>")
        }

        let client = makeClient()
        await XCTAssertThrowsAuthenticationError(.invalidCredentials) {
            _ = try await client.login(username: "alice", password: "wrong")
        }
        let hasActiveSession = await client.hasActiveSession()
        XCTAssertFalse(hasActiveSession)
    }

    func testCaptchaResponseIsReportedAsValidationRequired() async {
        HNAuthenticationTestProtocol.handler = { request in
            Self.response(
                for: request,
                body: #"<html><body>Validation required.<div class="g-recaptcha"></div></body></html>"#
            )
        }

        let client = makeClient()
        await XCTAssertThrowsAuthenticationError(.validationRequired) {
            _ = try await client.login(username: "alice", password: "password")
        }
    }

    func testServerErrorIncludesStatusCode() async {
        HNAuthenticationTestProtocol.handler = { request in
            Self.response(for: request, statusCode: 503)
        }

        let client = makeClient()
        await XCTAssertThrowsAuthenticationError(.server(statusCode: 503)) {
            _ = try await client.login(username: "alice", password: "password")
        }
    }

    func testFailedLoginRestoresPreviousSession() async throws {
        let previousCookie = try XCTUnwrap(
            HTTPCookie(properties: [
                .domain: "auth.hnreader.test",
                .path: "/",
                .name: "user",
                .value: "previous-token",
                .secure: "TRUE",
            ])
        )
        cookieStorage.setCookie(previousCookie)
        defaults.set("alice", forKey: "hnAuthenticationUsername")
        HNAuthenticationTestProtocol.handler = { request in
            Self.response(for: request, body: "Bad login.")
        }

        let client = makeClient()
        await XCTAssertThrowsAuthenticationError(.invalidCredentials) {
            _ = try await client.login(username: "bob", password: "wrong")
        }

        XCTAssertEqual(cookieStorage.cookies(for: loginURL)?.first { $0.name == "user" }?.value, "previous-token")
        let hasActiveSession = await client.hasActiveSession()
        XCTAssertTrue(hasActiveSession)
        let restoredAccount = await client.currentAccount()
        XCTAssertEqual(restoredAccount, HNAuthenticatedAccount(username: "alice"))
    }

    func testLogoutRemovesOnlyHackerNewsSessionCookie() async throws {
        let authCookie = try XCTUnwrap(
            HTTPCookie(properties: [
                .domain: "auth.hnreader.test",
                .path: "/",
                .name: "user",
                .value: "session-token",
                .secure: "TRUE",
            ])
        )
        let unrelatedCookie = try XCTUnwrap(
            HTTPCookie(properties: [
                .domain: "auth.hnreader.test",
                .path: "/",
                .name: "preferences",
                .value: "compact",
                .secure: "TRUE",
            ])
        )
        cookieStorage.setCookie(authCookie)
        cookieStorage.setCookie(unrelatedCookie)
        defaults.set("alice", forKey: "hnAuthenticationUsername")

        let client = makeClient()
        await client.logout()

        let cookies = cookieStorage.cookies(for: loginURL) ?? []
        XCTAssertNil(cookies.first { $0.name == "user" })
        XCTAssertEqual(cookies.first { $0.name == "preferences" }?.value, "compact")
        let restoredAccount = await client.currentAccount()
        XCTAssertNil(restoredAccount)
    }

    func testUpvotedCommentsUsesAuthenticatedEndpointAndParsesPage() async throws {
        try installSession(username: "alice")
        HNAuthenticationTestProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/upvoted")
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)
            XCTAssertEqual(query?.queryItems?.first { $0.name == "id" }?.value, "alice")
            XCTAssertEqual(query?.queryItems?.first { $0.name == "comments" }?.value, "t")
            XCTAssertEqual(query?.queryItems?.first { $0.name == "p" }?.value, "2")

            return Self.response(
                for: request,
                body: """
                    <table>
                      <tr class='athing comtr' id='101'><td>First comment</td></tr>
                      <tr id="ignored"><td>Not an item</td></tr>
                      <tr id="202" class="athing comtr"><td>Second comment</td></tr>
                    </table>
                    <a href="upvoted?id=alice&amp;comments=t&amp;p=3" class="morelink">More</a>
                    """
            )
        }

        let page = try await makeClient().upvotedItems(
            username: "alice",
            kind: .comments,
            page: 2
        )

        XCTAssertEqual(page, HNUpvotedPage(ids: [101, 202], hasMore: true))
    }

    func testUpvotedSubmissionsOmitsCommentKindAndDetectsLastPage() async throws {
        try installSession(username: "alice")
        HNAuthenticationTestProtocol.handler = { request in
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)
            XCTAssertNil(query?.queryItems?.first { $0.name == "comments" })
            XCTAssertNil(query?.queryItems?.first { $0.name == "p" })
            return Self.response(
                for: request,
                body: #"<tr class="athing submission" id="303"><td>Story</td></tr>"#
            )
        }

        let page = try await makeClient().upvotedItems(
            username: "alice",
            kind: .submissions
        )

        XCTAssertEqual(page, HNUpvotedPage(ids: [303], hasMore: false))
    }

    func testUpvotesRequiresMatchingAuthenticatedAccount() async throws {
        try installSession(username: "alice")
        HNAuthenticationTestProtocol.handler = { request in
            XCTFail("Unexpected request to \(request.url?.absoluteString ?? "unknown URL")")
            return Self.response(for: request)
        }

        await XCTAssertThrowsAuthenticationError(.notAuthenticated) {
            _ = try await self.makeClient().upvotedItems(
                username: "bob",
                kind: .submissions
            )
        }
    }

    func testLoginPageResponseReportsExpiredSession() async throws {
        try installSession(username: "alice")
        HNAuthenticationTestProtocol.handler = { request in
            Self.response(
                for: request,
                body: #"<form method="post" action="login"><input name="acct"></form>"#
            )
        }

        await XCTAssertThrowsAuthenticationError(.notAuthenticated) {
            _ = try await self.makeClient().upvotedItems(
                username: "alice",
                kind: .submissions
            )
        }
    }

    private func makeClient() -> HNAuthenticationClient {
        HNAuthenticationClient(
            session: session,
            cookieStorage: cookieStorage,
            loginURL: loginURL,
            defaults: defaults
        )
    }

    private func installSession(username: String) throws {
        let cookie = try XCTUnwrap(
            HTTPCookie(properties: [
                .domain: "auth.hnreader.test",
                .path: "/",
                .name: "user",
                .value: "session-token",
                .secure: "TRUE",
            ])
        )
        cookieStorage.setCookie(cookie)
        defaults.set(username, forKey: "hnAuthenticationUsername")
    }

    private func XCTAssertThrowsAuthenticationError(
        _ expectedError: HNAuthenticationError,
        operation: () async throws -> Void,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            try await operation()
            XCTFail("Expected \(expectedError)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? HNAuthenticationError, expectedError, file: file, line: line)
        }
    }

    private static func formFields(in request: URLRequest) -> [String: String] {
        guard
            let body = bodyData(in: request),
            let query = String(data: body, encoding: .utf8),
            let items = URLComponents(string: "?\(query)")?.queryItems
        else {
            return [:]
        }

        return Dictionary(
            uniqueKeysWithValues: items.compactMap { item in
                item.value.map { (item.name, $0) }
            })
    }

    private static func bodyData(in request: URLRequest) -> Data? {
        if let body = request.httpBody {
            return body
        }

        guard let stream = request.httpBodyStream else {
            return nil
        }

        stream.open()
        defer { stream.close() }

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1_024)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count >= 0 else {
                return nil
            }
            if count == 0 {
                break
            }
            data.append(buffer, count: count)
        }
        return data
    }

    private static func response(
        for request: URLRequest,
        statusCode: Int = 200,
        headers: [String: String] = [:],
        body: String = "<html><body>signed in</body></html>"
    ) -> (HTTPURLResponse, Data) {
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )!
        return (response, Data(body.utf8))
    }
}

private final class RecordingCookieStorage: HTTPCookieStorage, @unchecked Sendable {
    struct Access {
        let operation: String
        let qos: qos_class_t
        let isMainThread: Bool
    }

    private let backingStorage: HTTPCookieStorage
    private let lock = NSLock()
    private var recordedAccesses: [Access] = []

    init(backingStorage: HTTPCookieStorage) {
        self.backingStorage = backingStorage
        super.init()
    }

    var accesses: [Access] {
        lock.withLock { recordedAccesses }
    }

    override var cookies: [HTTPCookie]? {
        record("read")
        return backingStorage.cookies
    }

    override func setCookie(_ cookie: HTTPCookie) {
        record("write")
        backingStorage.setCookie(cookie)
    }

    override func deleteCookie(_ cookie: HTTPCookie) {
        record("delete")
        backingStorage.deleteCookie(cookie)
    }

    private func record(_ operation: String) {
        let access = Access(
            operation: operation,
            qos: qos_class_self(),
            isMainThread: Thread.isMainThread
        )
        lock.withLock { recordedAccesses.append(access) }
    }
}

private final class HNAuthenticationTestProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let handler = Self.handler else {
            XCTFail("HNAuthenticationTestProtocol requires a handler")
            return
        }

        let (response, data) = handler(request)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
