import Foundation
import Testing
@testable import HighlightMomentIOS

struct IOSBundleResourceTests {
    @Test("iOS App Bundle 包含全部 4 个已编译 CoreML 模型 (.mlmodelc)")
    func allFourCompiledCoreMLModelsExistInMainBundle() throws {
        let requiredModels = [
            "best",
            "dinov2_vits14",
            "osnet_x1_0_msmt17",
            "yolo11n-pose"
        ]

        for modelName in requiredModels {
            let modelURL = try #require(
                Bundle.main.url(forResource: modelName, withExtension: "mlmodelc"),
                "缺少已编译 CoreML 模型 \(modelName).mlmodelc"
            )
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: modelURL.path, isDirectory: &isDirectory)
            #expect(exists && isDirectory.boolValue, "\(modelName).mlmodelc 必须是有效目录")
        }
    }

    @Test("iOS App Bundle 包含中英双语 .lproj 及 InfoPlist/Localizable 字符串表")
    func bilingualLprojResourcesExistInMainBundle() throws {
        for language in ["en", "zh-Hans"] {
            let lprojPath = try #require(
                Bundle.main.path(forResource: language, ofType: "lproj"),
                "缺少 \(language).lproj 本地化目录"
            )
            let langBundle = try #require(Bundle(path: lprojPath))

            let localizableURL = langBundle.url(forResource: "Localizable", withExtension: "strings")
            #expect(localizableURL != nil, "\(language).lproj 缺少 Localizable.strings")

            let infoPlistURL = try #require(
                langBundle.url(forResource: "InfoPlist", withExtension: "strings"),
                "\(language).lproj 缺少 InfoPlist.strings"
            )
            let dict = try #require(
                NSDictionary(contentsOf: infoPlistURL) as? [String: String],
                "\(language).lproj/InfoPlist.strings 解析失败"
            )
            #expect(!(dict["CFBundleDisplayName"] ?? "").isEmpty)
            #expect(!(dict["NSPhotoLibraryUsageDescription"] ?? "").isEmpty)
            #expect(!(dict["NSPhotoLibraryAddUsageDescription"] ?? "").isEmpty)
        }
    }

    @Test("iOS App Bundle 包含合规的 PrivacyInfo.xcprivacy 隐私清单")
    func privacyManifestExistsAndDeclaresRequiredReasons() throws {
        let privacyURL = try #require(
            Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"),
            "Bundle.main 缺少 PrivacyInfo.xcprivacy"
        )
        let data = try Data(contentsOf: privacyURL)
        let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        let manifest = try #require(plist as? [String: Any])

        #expect(manifest["NSPrivacyTracking"] as? Bool == false)
        let collected = try #require(manifest["NSPrivacyCollectedDataTypes"] as? [Any])
        #expect(collected.isEmpty)

        let apiTypes = try #require(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        var reasonsByCategory: [String: Set<String>] = [:]
        for entry in apiTypes {
            if let category = entry["NSPrivacyAccessedAPIType"] as? String,
               let reasons = entry["NSPrivacyAccessedAPITypeReasons"] as? [String] {
                reasonsByCategory[category] = Set(reasons)
            }
        }

        #expect(reasonsByCategory["NSPrivacyAccessedAPICategoryUserDefaults"]?.contains("CA92.1") == true)
        #expect(reasonsByCategory["NSPrivacyAccessedAPICategoryFileTimestamp"]?.contains("C617.1") == true)
    }
}
