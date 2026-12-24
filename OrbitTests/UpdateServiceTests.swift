import Foundation
import Testing
import os.lock
@testable import Orbit

/// Answers with the queued bodies, then behaves as if the Mac were offline.
private final class ReleaseStub: URLProtocol, @unchecked Sendable {
    static let bodies = OSAllocatedUnfairLock(initialState: [String]())

    static let hosts = OSAllocatedUnfairLock(initialState: [String]())

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.hosts.withLock { [host = request.url?.host() ?? ""] in $0.append(host) }
        guard let body = Self.bodies.withLock({ $0.isEmpty ? nil : $0.removeFirst() }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

struct UpdateServiceTests {
    private func release(tag: String = "v1.8", asset: String = "Orbit.dmg", digest: String? = "sha256:ABC123", scheme: String = "https") throws -> OrbitRelease {
        let digestField = digest.map { #","digest":"\#($0)""# } ?? ""
        return try OrbitRelease(gitHubResponse: Data("""
        {"tag_name":"\(tag)","html_url":"https://github.com/yuzeguitarist/Orbit/releases/tag/\(tag)","assets":[
          {"name":"notes.txt","browser_download_url":"https://example.com/notes.txt"},
          {"name":"\(asset)","browser_download_url":"\(scheme)://example.com/Orbit.dmg"\(digestField)}]}
        """.utf8))
    }

    @Test func readsTheReleaseThatGitHubPublishes() throws {
        let release = try release()
        #expect(release.version == "1.8")
        // The address from the feed comes first, and GitHub itself is the fallback.
        #expect(release.downloadURLs.map(\.absoluteString) == [
            "https://example.com/Orbit.dmg", "https://github.com/yuzeguitarist/Orbit/releases/download/v1.8/Orbit.dmg",
        ])
        #expect(release.sha256 == "abc123")
    }

    @Test func rejectsReleasesThatCannotBeVerified() {
        #expect(throws: UpdateError.self) { try release(asset: "Orbit.zip") }
        #expect(throws: UpdateError.self) { try release(digest: nil) }
        #expect(throws: UpdateError.self) { try release(digest: "md5:abc") }
        #expect(throws: UpdateError.self) { try release(scheme: "http") }
        #expect(throws: DecodingError.self) { try OrbitRelease(gitHubResponse: Data("{}".utf8)) }
    }

    @Test(arguments: [
        ("1.8", "1.7", true), ("1.10", "1.9", true), ("2.0", "1.9.9", true), ("1.7.1", "1.7", true),
        ("1.7", "1.7", false), ("1.7.0", "1.7", false), ("1.7", "1.7.1", false), ("1.6", "1.7", false),
        ("1.8-beta", "1.7", false), ("", "1.7", false), ("1.8", "dev", false),
    ])
    func comparesVersionsNumerically(candidate: String, current: String, isNewer: Bool) {
        #expect(OrbitRelease.isVersion(candidate, newerThan: current) == isNewer)
    }

    @Test func aTagAndItsAppMustNameTheSameVersion() {
        #expect(OrbitRelease.isVersion("1.8", sameAs: "1.8"))
        #expect(OrbitRelease.isVersion("1.8.0", sameAs: "1.8"))
        for other in ["1.7", "1.8.1", "18", "1.8-beta", ""] {
            #expect(!OrbitRelease.isVersion("1.8", sameAs: other))
        }
        #expect(!OrbitRelease.isVersion("beta", sameAs: "beta"))
    }

    @Test func onlyOrbitsOwnDeveloperCanReplaceIt() {
        // Validly signed, but by Apple and for another app.
        #expect(throws: UpdateError.self) {
            try UpdateInstaller.verify(URL(filePath: "/System/Applications/Calculator.app"), version: "1", isNewerThan: "0.1")
        }
        #expect(throws: UpdateError.self) {
            try UpdateInstaller.verify(URL.temporaryDirectory.appending(path: UUID().uuidString), version: "1", isNewerThan: "0.1")
        }
    }

    @Test @MainActor func aFailedCheckKeepsTheUpdateAlreadyFound() async {
        let key = OrbitConfig.DefaultsKey.lastUpdateCheck
        let lastCheck = OrbitConfig.defaults.object(forKey: key)
        defer { OrbitConfig.defaults.set(lastCheck, forKey: key) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ReleaseStub.self]
        let updates = UpdateService(session: URLSession(configuration: config))

        await updates.check(isAutomatic: true)
        #expect(updates.state == .idle)
        // GitHub is asked only when neither proxy has a usable answer.
        let hosts = ReleaseStub.hosts.withLock { $0 }
        #expect(Set(hosts.dropLast()) == ["orbit-update-proxy.deckclip.app", "orbit-update-proxy-cn.deckclip.app"])
        #expect(hosts.count == 3 && hosts.last == "api.github.com")
        await updates.check()
        #expect(updates.state == .failed(URLError(.notConnectedToInternet).localizedDescription, release: nil))

        ReleaseStub.bodies.withLock {
            $0 = [#"{"tag_name":"v99.0","html_url":"https://example.com","assets":[{"name":"Orbit.dmg","browser_download_url":"https://example.com/Orbit.dmg","digest":"sha256:ab"}]}"#]
        }
        ReleaseStub.hosts.withLock { $0 = [] }
        await updates.check()
        #expect(updates.availableRelease?.version == "99.0")
        // One usable answer is enough, even while the other route is down.
        #expect(!ReleaseStub.hosts.withLock { $0 }.contains("api.github.com"))
        #expect(!updates.isCheckDue)
        // A relaunch forgets the release, so it has to look again without waiting a day.
        #expect(UpdateService(session: .shared).isCheckDue)
        let found = updates.state
        for isAutomatic in [true, false] {
            await updates.check(isAutomatic: isAutomatic)
            #expect(updates.state == found)
        }

        ReleaseStub.bodies.withLock {
            $0 = [#"{"tag_name":"v0","html_url":"https://example.com","assets":[{"name":"Orbit.dmg","browser_download_url":"https://example.com/Orbit.dmg","digest":"sha256:ab"}]}"#]
        }
        // GitHub is authoritative: a release that was withdrawn is no longer offered.
        await updates.check()
        #expect(updates.state == .upToDate)
        #expect(!UpdateService(session: .shared).isCheckDue)
    }

    @Test @MainActor func aReleaseStaysKnownWhileItInstallsAndAfterAFailure() throws {
        let release = try release()
        for state in [UpdateService.State.available(release), .installing(release), .failed("", release: release)] {
            #expect(state.release == release)
        }
        for state in [UpdateService.State.idle, .checking, .upToDate, .installed, .failed("", release: nil)] {
            #expect(state.release == nil)
        }
    }
}
