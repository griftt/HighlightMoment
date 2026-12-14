//
//  GlobalTagStoreTests.swift
//  HighlightMomentTests
//

import XCTest
@testable import HighlightMoment

final class GlobalTagStoreTests: XCTestCase {

    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "GlobalTagStoreTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        if let suiteName {
            defaults.removePersistentDomain(forName: suiteName)
        }
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    @MainActor
    func testDefaultTagsAndPersistenceAcrossInstances() {
        let store = GlobalTagStore(defaults: defaults, storageKey: "test.tags")
        XCTAssertEqual(store.tags, GlobalTagStore.defaultTags)

        let added = store.addTag("  后撤步三分  ")
        XCTAssertEqual(added, "后撤步三分")
        XCTAssertTrue(store.tags.contains("后撤步三分"))

        // 大小写不敏感防重
        let duplicate = store.addTag("后撤步三分")
        XCTAssertEqual(duplicate, "后撤步三分")
        XCTAssertEqual(store.tags.filter { $0 == "后撤步三分" }.count, 1)

        // 新实例可跨视频/跨启动读取同一套全局标签
        let reloaded = GlobalTagStore(defaults: defaults, storageKey: "test.tags")
        XCTAssertTrue(reloaded.tags.contains("后撤步三分"))

        reloaded.removeTag("后撤步三分")
        XCTAssertFalse(reloaded.tags.contains("后撤步三分"))
    }

    func testClipMetadataDecodesLegacyWithoutTags() throws {
        let legacyJSON = #"{"rotate180":true,"playerGroupId":"Player_A"}"#
        let data = try XCTUnwrap(legacyJSON.data(using: .utf8))
        let decoded = try JSONDecoder().decode(ClipMetadataEntry.self, from: data)
        XCTAssertEqual(decoded.tags, [])
        XCTAssertEqual(decoded.playerGroupId, "Player_A")
    }

    func testClipMetadataRoundTripsTags() throws {
        let entry = ClipMetadataEntry(tags: ["三分", "压哨绝杀"])
        let data = try JSONEncoder().encode(entry)
        let decoded = try JSONDecoder().decode(ClipMetadataEntry.self, from: data)
        XCTAssertEqual(decoded.tags, ["三分", "压哨绝杀"])
    }
}
