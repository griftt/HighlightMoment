//
//  UpdateCheckerTests.swift
//  HighlightMomentTests
//

import XCTest
@testable import HighlightMoment

final class UpdateCheckerTests: XCTestCase {

    // MARK: - 版本号

    func testVersionOrdering() {
        XCTAssertLessThan(VersionNumber("0.0.1")!, VersionNumber("0.1.0")!)
        XCTAssertLessThan(VersionNumber("1.9.9")!, VersionNumber("1.10.0")!)
        XCTAssertLessThan(VersionNumber("1.0")!, VersionNumber("1.0.1")!)
    }

    func testVersionNormalization() {
        XCTAssertEqual(VersionNumber("v1.2.0"), VersionNumber("1.2"))
        XCTAssertEqual(VersionNumber("1.2.0-beta.3"), VersionNumber("1.2.0"))
        XCTAssertEqual(VersionNumber("1.2.0+build5"), VersionNumber("1.2"))
        XCTAssertFalse(VersionNumber("1.2")! < VersionNumber("1.2.0")!)
    }

    func testInvalidVersionStrings() {
        XCTAssertNil(VersionNumber(""))
        XCTAssertNil(VersionNumber("v"))
        XCTAssertNil(VersionNumber("latest"))
        XCTAssertNil(VersionNumber("1.x"))
    }

    // MARK: - 清单解析

    func testDecodeSimpleManifest() {
        let json = """
        { "version": "1.3.0", "downloadURL": "https://example.com/HighlightMoment-1.3.0.dmg" }
        """.data(using: .utf8)!

        let manifest = UpdateManifest.decode(from: json)
        XCTAssertEqual(manifest?.version, "1.3.0")
        XCTAssertEqual(manifest?.downloadURL.absoluteString, "https://example.com/HighlightMoment-1.3.0.dmg")
        XCTAssertEqual(manifest?.isDirectDownload, true)
    }

    func testDecodeGitHubReleasePrefersDMGAsset() {
        let json = """
        {
          "tag_name": "v1.4.0",
          "html_url": "https://github.com/griftt/HighlightMoment/releases/tag/v1.4.0",
          "body": "Bug fixes",
          "assets": [
            { "name": "notes.txt", "browser_download_url": "https://example.com/notes.txt" },
            { "name": "HighlightMoment-1.4.0.dmg", "browser_download_url": "https://example.com/HighlightMoment-1.4.0.dmg" }
          ]
        }
        """.data(using: .utf8)!

        let manifest = UpdateManifest.decode(from: json)
        XCTAssertEqual(manifest?.version, "v1.4.0")
        XCTAssertEqual(manifest?.downloadURL.absoluteString, "https://example.com/HighlightMoment-1.4.0.dmg")
        XCTAssertEqual(manifest?.notes, "Bug fixes")
        XCTAssertEqual(manifest?.isDirectDownload, true)
    }

    func testDecodeGitHubReleaseWithoutAssetsFallsBackToReleasePage() {
        let json = """
        {
          "tag_name": "v1.5.0",
          "html_url": "https://github.com/griftt/HighlightMoment/releases/tag/v1.5.0",
          "assets": []
        }
        """.data(using: .utf8)!

        let manifest = UpdateManifest.decode(from: json)
        XCTAssertEqual(manifest?.downloadURL.absoluteString, "https://github.com/griftt/HighlightMoment/releases/tag/v1.5.0")
        XCTAssertEqual(manifest?.isDirectDownload, false)
    }

    func testDecodeRejectsInsecureOrMalformedPayloads() {
        XCTAssertNil(UpdateManifest.decode(from: Data("not json".utf8)))

        let insecure = """
        { "version": "1.0.0", "downloadURL": "http://example.com/app.dmg" }
        """.data(using: .utf8)!
        XCTAssertNil(UpdateManifest.decode(from: insecure))

        let missingVersion = """
        { "downloadURL": "https://example.com/app.dmg" }
        """.data(using: .utf8)!
        XCTAssertNil(UpdateManifest.decode(from: missingVersion))
    }
}
