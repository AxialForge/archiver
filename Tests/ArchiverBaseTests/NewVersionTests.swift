@testable import ArchiverBase
import Foundation
import Testing

@Suite struct NewVersionTests {
    private func read(_ tag: String, url: String = "https://github.com/AxialForge/archiver/releases/tag/v1", more: String = "") -> String? {
        NewVersion.read(Data(#"{"tag_name":"\#(tag)","html_url":"\#(url)"\#(more)}"#.utf8), current: "0.9.0")?.version
    }

    @Test func onlyRealNewerVersionsCount() {
        #expect(read("v0.10.0") == "0.10.0", "ten is more than nine")
        #expect(read("v1.0") == "1.0")
        for tag in ["v0.9.0", "v0.9", "0.8.9", "v1.0-beta", "latest", "", "v1..2", "v99999999.0"] { #expect(read(tag) == nil, "\(tag)") }
        #expect(read("v2.0", more: #","prerelease":true"#) == nil)
    }

    @Test func linksToOtherPlacesAreRefused() {
        #expect(read("v2.0", url: "https://evil.example/archiver") == nil)
        #expect(read("v2.0", url: "https://github.com/AxialForge/archiver.evil/releases/") == nil)
        #expect(NewVersion.read(Data("<html>".utf8), current: "0.9.0") == nil)
    }
}
