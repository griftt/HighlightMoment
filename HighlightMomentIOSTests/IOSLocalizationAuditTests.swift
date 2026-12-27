import Foundation
import Testing
@testable import HighlightMomentIOS

@MainActor
struct IOSLocalizationAuditTests {
    private func loadIOSLocalizableDict(language: String) throws -> [String: String] {
        let lprojPath = try #require(
            Bundle.main.path(forResource: language, ofType: "lproj"),
            "Bundle.main 缺少 \(language).lproj"
        )
        let langBundle = try #require(Bundle(path: lprojPath))
        let stringsURL = try #require(
            langBundle.url(forResource: "IOSLocalizable", withExtension: "strings"),
            "\(language).lproj 缺少 IOSLocalizable.strings"
        )
        return try #require(
            NSDictionary(contentsOf: stringsURL) as? [String: String],
            "\(language).lproj/IOSLocalizable.strings 解析失败"
        )
    }

    @Test("en.lproj 与 zh-Hans.lproj 的 IOSLocalizable.strings 键集合 100% 一致且无空值")
    func englishAndChineseIOSLocalizableStringsHaveIdenticalNonEmptyKeys() throws {
        let enDict = try loadIOSLocalizableDict(language: "en")
        let zhDict = try loadIOSLocalizableDict(language: "zh-Hans")

        let enKeys = Set(enDict.keys)
        let zhKeys = Set(zhDict.keys)

        let missingInZh = enKeys.subtracting(zhKeys).sorted()
        let missingInEn = zhKeys.subtracting(enKeys).sorted()

        #expect(missingInZh.isEmpty, "zh-Hans 缺少键: \(missingInZh)")
        #expect(missingInEn.isEmpty, "en 缺少键: \(missingInEn)")
        #expect(enKeys.count >= 194, "期望至少 194 个 ios_* 本地化键，实际为 \(enKeys.count)")

        let emptyEnKeys = enDict.compactMap { key, value in
            value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? key : nil
        }.sorted()
        let emptyZhKeys = zhDict.compactMap { key, value in
            value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? key : nil
        }.sorted()

        #expect(emptyEnKeys.isEmpty, "en 存在空值键: \(emptyEnKeys)")
        #expect(emptyZhKeys.isEmpty, "zh-Hans 存在空值键: \(emptyZhKeys)")
    }

    @Test("IOSLocalization 运行时在 en 与 zh-Hans 下均可正确读取全部 ios_* 键")
    func iosLocalizationResolvesAllKeysAtRuntime() throws {
        let enDict = try loadIOSLocalizableDict(language: "en")
        let zhDict = try loadIOSLocalizableDict(language: "zh-Hans")

        let manager = LocalizationManager.shared
        let originalLanguage = manager.currentLanguage
        defer { manager.switchLanguage(to: originalLanguage) }

        manager.switchLanguage(to: "en")
        for (key, expected) in enDict {
            #expect(IOSLocalization.t(key) == expected, "en 运行时读取失败: \(key)")
        }

        manager.switchLanguage(to: "zh-Hans")
        for (key, expected) in zhDict {
            #expect(IOSLocalization.t(key) == expected, "zh-Hans 运行时读取失败: \(key)")
        }
    }
}
