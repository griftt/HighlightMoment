//
//  ThemeManagerTests.swift
//  HighlightMomentTests
//

import XCTest
@testable import HighlightMoment

final class ThemeManagerTests: XCTestCase {

    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "ThemeManagerTests.\(UUID().uuidString)"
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
    func testDefaultsAndPersistence() {
        let manager = ThemeManager(defaults: defaults)
        XCTAssertEqual(manager.currentTheme, .courtOrange)
        XCTAssertTrue(manager.enableMatrixBackground)
        XCTAssertEqual(AppTheme.allCases.count, 4)

        manager.select(.obsidianCyan)
        manager.enableMatrixBackground = false

        let reloaded = ThemeManager(defaults: defaults)
        XCTAssertEqual(reloaded.currentTheme, .obsidianCyan)
        XCTAssertFalse(reloaded.enableMatrixBackground)
    }

    func testAllThemesHaveDistinctPalettes() {
        let palettes = AppTheme.allCases.map(\.palette)
        for i in 0..<palettes.count {
            for j in (i + 1)..<palettes.count {
                XCTAssertNotEqual(palettes[i], palettes[j])
            }
        }
    }
}
