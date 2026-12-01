// SPDX-License-Identifier: AGPL-3.0-only
// All HTTP is intercepted by URLProtocol. No hardware, installer or live network.
import Foundation

final class MockReleaseProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var code = 200
    private static var body = Data()
    private static var fields: [String:String] = [:]
    private static var failure: Error?
    private static var seen: [URLRequest] = []
    static func configure(_ code: Int = 200, _ body: Data = Data(),
                          headers: [String:String] = [:], error: Error? = nil) {
        lock.lock(); defer { lock.unlock() }
        self.code = code; self.body = body; fields = headers; failure = error; seen = []
    }
    static var requests: [URLRequest] {
        lock.lock(); defer { lock.unlock() }; return seen
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock()
        Self.seen.append(request)
        let code = Self.code, body = Self.body, fields = Self.fields, failure = Self.failure
        Self.lock.unlock()
        precondition(request.url == ReleaseClient.endpoint, "Unexpected outbound URL")
        precondition(request.value(forHTTPHeaderField:"Authorization") == nil, "No token may be sent")
        if let failure = failure { client?.urlProtocol(self,didFailWithError:failure); return }
        let response = HTTPURLResponse(url:request.url!,statusCode:code,httpVersion:nil,headerFields:fields)!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct UpdateTests {
    static func fixture(tag: String = "v1.4.10", prerelease: Bool = false, draft: Bool = false,
                        host: String = "github.com", package: Bool = true) -> Data {
        let name = "MagicBayLTE-1.4.10-macOS-Intel.pkg"
        let object: [String:Any] = ["tag_name":tag,"prerelease":prerelease,"draft":draft,
            "html_url":"https://\(host)/Zachery-Liu/MagicBayLTE/releases/tag/\(tag)","body":"Release notes",
            "assets":package ? [["name":name,"state":"uploaded",
                "browser_download_url":"https://\(host)/Zachery-Liu/MagicBayLTE/releases/download/\(tag)/\(name)"]] : []]
        return try! JSONSerialization.data(withJSONObject:object)
    }
    static func rejects(_ data: Data) {
        do { _ = try ReleaseClient.decode(data); fatalError("Untrusted release accepted") } catch {}
    }
    @MainActor static func finish(_ model: UpdateModel) async throws {
        let deadline = Date().addingTimeInterval(5)
        while model.checking && Date() < deadline { try await Task.sleep(nanoseconds:10_000_000) }
        precondition(!model.checking,"Update request did not finish")
    }
    @MainActor static func checkAutomaticPrompts(client: ReleaseClient) async throws {
        let suite = "MagicBayLTE.UpdatePromptTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var shown: [ReleaseVersion] = []
        let present: @MainActor (UpdateModel) -> Void = { model in
            let update = model.release!
            precondition(model.message.contains(update.version.description))
            shown.append(update.version)
        }
        let first = ReleaseVersion("1.4.10")!
        let second = ReleaseVersion("1.4.11")!
        let model = UpdateModel(defaults: defaults, client: client, presentAutomaticUpdate: present)
        MockReleaseProtocol.configure(200, fixture(), headers: ["ETag": "\"release-1\""])
        model.checkIfDue()
        try await finish(model)
        precondition(shown == [first])

        let relaunched = UpdateModel(defaults: defaults, client: client, presentAutomaticUpdate: present)
        defaults.removeObject(forKey: "updates.lastAttempt")
        MockReleaseProtocol.configure(304)
        relaunched.checkIfDue()
        try await finish(relaunched)
        precondition(shown == [first] && relaunched.hasUpdate)

        defaults.removeObject(forKey: "updates.lastAttempt")
        MockReleaseProtocol.configure(200, fixture(tag: "v1.4.11", package: false))
        relaunched.checkIfDue()
        relaunched.automatic = false
        try await finish(relaunched)
        precondition(shown == [first] && relaunched.release?.version == second)

        defaults.removeObject(forKey: "updates.lastAttempt")
        relaunched.automatic = true
        try await finish(relaunched)
        precondition(shown == [first, second])

        MockReleaseProtocol.configure(200, fixture(tag: "v1.4.12", package: false))
        relaunched.check()
        try await finish(relaunched)
        precondition(shown == [first, second] && relaunched.release?.version == ReleaseVersion("1.4.12"))

        defaults.removeObject(forKey: "updates.lastAttempt")
        MockReleaseProtocol.configure(200, fixture(prerelease: true))
        relaunched.checkIfDue()
        try await finish(relaunched)
        precondition(shown == [first, second])
    }
    @MainActor static func main() async throws {
        if CommandLine.arguments.contains("--live") {
            let result = try await ReleaseClient(currentVersion:"1.4.4").check(cached:nil,etag:nil)
            if let release = result.release {
                print("LIVE: latest official \(release.version), Intel package \(release.package == nil ? "absent" : "present")")
            } else { print("LIVE: no official release") }
            return
        }
        precondition(ReleaseVersion("1.4.10")! > ReleaseVersion("1.4.9")!)
        precondition(ReleaseVersion("2.0.0")! > ReleaseVersion("1.99.99")!)
        precondition(ReleaseVersion("v1.4.4+build.13")! == ReleaseVersion("1.4.4")!)
        for value in ["", "1.4", "1.4.4-beta.1", "1.04.4", "1.4.-1", "1.4.4/evil", "1.4.4+", "1.4.4++x"] {
            precondition(ReleaseVersion(value) == nil)
        }
        let now = Date()
        precondition(UpdatePolicy.isDue(enabled:true,lastAttempt:nil,now:now))
        precondition(!UpdatePolicy.isDue(enabled:false,lastAttempt:nil,now:now))
        precondition(!UpdatePolicy.isDue(enabled:true,lastAttempt:now.addingTimeInterval(-86399),now:now))
        precondition(UpdatePolicy.isDue(enabled:true,lastAttempt:now.addingTimeInterval(-86400),now:now))
        precondition(UpdatePolicy.isDue(enabled:true,lastAttempt:now.addingTimeInterval(3600),now:now))
        let valid = fixture()
        let decoded = try ReleaseClient.decode(valid)
        precondition(decoded.version == ReleaseVersion("1.4.10") && decoded.package != nil)
        let withoutPackage = try ReleaseClient.decode(fixture(package:false))
        precondition(withoutPackage.package == nil)
        rejects(fixture(prerelease:true)); rejects(fixture(draft:true))
        rejects(fixture(tag:"v1.4.10-rc.1")); rejects(fixture(host:"github.com.evil.invalid"))
        rejects(Data("not JSON".utf8)); rejects(Data(repeating:0,count:1_048_577))
        precondition(ReleaseClient.githubURL("https://github.com@evil.invalid/foo",path:"/foo") == nil)
        precondition(ReleaseClient.githubURL("http://github.com/foo",path:"/foo") == nil)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockReleaseProtocol.self]
        let session = URLSession(configuration:config)
        defer { session.invalidateAndCancel() }
        let client = ReleaseClient(currentVersion:"1.4.4",session:session)
        MockReleaseProtocol.configure(200,valid,headers:["ETag":"\"release-1\""])
        let response = try await client.check(cached:nil,etag:nil)
        precondition(response.release == decoded && response.data == valid && response.etag == "\"release-1\"")
        precondition(MockReleaseProtocol.requests.first?.value(forHTTPHeaderField:"If-None-Match") == nil)
        MockReleaseProtocol.configure(304)
        let reused = try await client.check(cached:valid,etag:"\"release-1\"")
        precondition(reused.release == decoded)
        precondition(MockReleaseProtocol.requests.first?.value(forHTTPHeaderField:"If-None-Match") == "\"release-1\"")
        MockReleaseProtocol.configure(200,valid)
        _ = try await client.check(cached:Data("broken".utf8),etag:"\"release-1\"")
        precondition(MockReleaseProtocol.requests.first?.value(forHTTPHeaderField:"If-None-Match") == nil)
        MockReleaseProtocol.configure(404)
        let empty = try await client.check(cached:nil,etag:nil)
        precondition(empty.release == nil && empty.data == nil)
        for code in [403,429,500] {
            MockReleaseProtocol.configure(code)
            do { _ = try await client.check(cached:nil,etag:nil); fatalError("HTTP error accepted") }
            catch is ReleaseError {} catch { throw error }
        }

        let suite = "MagicBayLTE.UpdateTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        defaults.set(false,forKey:"updates.automatic")
        let model = UpdateModel(defaults:defaults,client:client)
        MockReleaseProtocol.configure(200,valid)
        model.checkIfDue()
        precondition(MockReleaseProtocol.requests.isEmpty && !model.checking)
        model.check(); model.check()  // Manual check bypasses opt-out; requests never overlap.
        try await finish(model)
        precondition(MockReleaseProtocol.requests.count == 1 && model.hasUpdate && model.lastChecked != nil)
        let restored = UpdateModel(defaults:defaults,client:client)
        precondition(restored.hasUpdate && !restored.automatic)
        restored.automatic = true  // A just-completed manual check consumes today's automatic check.
        precondition(!restored.checking)
        let newerClient = ReleaseClient(currentVersion:"1.4.10",session:session)
        let current = UpdateModel(defaults:defaults,client:newerClient)
        precondition(!current.hasUpdate)
        let ahead = UpdateModel(defaults:defaults,client:ReleaseClient(currentVersion:"1.5.0",session:session))
        precondition(!ahead.hasUpdate)  // Never offer a downgrade from cached metadata.
        MockReleaseProtocol.configure(200,valid)
        current.check(); try await finish(current)
        precondition(!current.hasUpdate && current.message == "已是最新正式版本。")
        MockReleaseProtocol.configure(error:URLError(.notConnectedToInternet))
        model.check(); try await finish(model)
        precondition(model.hasUpdate && model.message.contains("暂时无法连接"))
        MockReleaseProtocol.configure(404)
        model.check(); try await finish(model)
        precondition(!model.hasUpdate && model.message.contains("没有正式发行版"))
        precondition(defaults.data(forKey:"updates.cached") == nil)
        try await checkAutomaticPrompts(client: client)
        print("PASS: one automatic popup per version across relaunch, newer releases, opt-out in flight and manual checks")
        print("PASS: numeric versions, stable-only releases, trusted links, daily schedule/opt-out, ETag/304, HTTP/offline errors, single request, cached updates and current-version suppression")
    }
}
