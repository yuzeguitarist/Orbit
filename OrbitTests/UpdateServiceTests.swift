import Foundation
import Testing
@testable import Orbit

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
        #expect(release.downloadURL.absoluteString == "https://example.com/Orbit.dmg")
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

    @Test func onlyOrbitsOwnDeveloperCanReplaceIt() {
        // Validly signed, but by Apple and for another app.
        #expect(throws: UpdateError.self) {
            try UpdateInstaller.verify(URL(filePath: "/System/Applications/Calculator.app"), isNewerThan: "0.1")
        }
        #expect(throws: UpdateError.self) {
            try UpdateInstaller.verify(URL.temporaryDirectory.appending(path: UUID().uuidString), isNewerThan: "0.1")
        }
    }
}
