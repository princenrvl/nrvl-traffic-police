import XCTest
@testable import TrafficCore

final class UpdateTests: XCTestCase {
    func reply(tag: String, asset: String = "Traffic-Police-9.dmg", digest: String? = "sha256:AB12", body: String = "- New: caps\n\n**Install:** drag it") -> Data {
        try! JSONSerialization.data(withJSONObject: [
            "tag_name": tag, "body": body, "html_url": "https://github.com/x/y/releases/tag/\(tag)",
            "assets": [["name": asset, "digest": digest as Any? ?? NSNull(), "browser_download_url": "https://github.com/x/y/\(asset)"]],
        ])
    }

    func testOffersOnlyNewerVersions() {
        XCTAssertEqual(availableUpdate(in: reply(tag: "v0.3.0"), current: "0.2.0")?.version, "0.3.0")
        XCTAssertEqual(availableUpdate(in: reply(tag: "v0.10.0"), current: "0.9.0")?.version, "0.10.0", "10 is newer than 9")
        XCTAssertNil(availableUpdate(in: reply(tag: "v0.2.0"), current: "0.2.0"))
        XCTAssertNil(availableUpdate(in: reply(tag: "v0.1.9"), current: "0.2.0"))
    }

    func testNotesAndChecksum() {
        let u = availableUpdate(in: reply(tag: "v1.0.0"), current: "0.2.0")
        XCTAssertEqual(u?.notes, "- New: caps", "manual install steps are left out")
        XCTAssertEqual(u?.sha256, "ab12")
    }

    func testRefusesReleaseItCannotCheck() {
        XCTAssertNil(availableUpdate(in: reply(tag: "v1.0.0", asset: "source.zip"), current: "0.2.0"))
        XCTAssertNil(availableUpdate(in: reply(tag: "v1.0.0", digest: nil), current: "0.2.0"))
        XCTAssertNil(availableUpdate(in: Data("nope".utf8), current: "0.2.0"))
    }
}
