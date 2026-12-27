//
//  ModelCacheEvictionTests.swift
//  VideoAnalysisSDKTests
//
//  Verifies VideoAnalysisSDK model cache eviction and on-demand reload behavior.

import XCTest
import CoreML
@testable import VideoAnalysisSDK

final class ModelCacheEvictionTests: XCTestCase {

    override func setUp() {
        super.setUp()
        VideoAnalysisSDK.clearModelCache()
        VideoAnalysisSDK.resetModelLoader()
    }

    override func tearDown() {
        VideoAnalysisSDK.clearModelCache()
        VideoAnalysisSDK.resetModelLoader()
        super.tearDown()
    }

    func testLoadCachedModelReusesCachedInstanceAcrossStandardizedPaths() throws {
        var loadCount = 0
        VideoAnalysisSDK.modelLoader = { _, _ in
            loadCount += 1
            return MLModel()
        }

        let baseDir = FileManager.default.temporaryDirectory
        let url1 = baseDir.appendingPathComponent("best.mlmodelc")
        let url2 = baseDir
            .appendingPathComponent("subdir")
            .appendingPathComponent("..")
            .appendingPathComponent("best.mlmodelc")

        let first = try VideoAnalysisSDK.loadCachedModel(contentsOf: url1)
        let second = try VideoAnalysisSDK.loadCachedModel(contentsOf: url2)

        XCTAssertEqual(loadCount, 1)
        XCTAssertTrue(first === second, "Standardized equivalent URLs must hit the same cached MLModel")
        XCTAssertEqual(VideoAnalysisSDK.cachedModelCount, 1)
        XCTAssertTrue(VideoAnalysisSDK.isModelCached(contentsOf: url1))
    }

    func testReleaseCachedModelEvictsOnlyTargetReleasesMemoryAndReloadsOnDemand() throws {
        var loadCounts: [URL: Int] = [:]
        VideoAnalysisSDK.modelLoader = { url, _ in
            loadCounts[url, default: 0] += 1
            return MLModel()
        }

        let dir = FileManager.default.temporaryDirectory
        let urlA = dir.appendingPathComponent("model_a.mlmodelc").standardizedFileURL
        let urlB = dir.appendingPathComponent("model_b.mlmodelc").standardizedFileURL

        weak var weakModelA: MLModel?
        let modelB: MLModel = try autoreleasepool {
            let loadedA = try VideoAnalysisSDK.loadCachedModel(contentsOf: urlA)
            weakModelA = loadedA
            let loadedB = try VideoAnalysisSDK.loadCachedModel(contentsOf: urlB)
            XCTAssertEqual(VideoAnalysisSDK.cachedModelCount, 2)
            XCTAssertTrue(VideoAnalysisSDK.isModelCached(contentsOf: urlA))
            XCTAssertTrue(VideoAnalysisSDK.isModelCached(contentsOf: urlB))

            VideoAnalysisSDK.releaseCachedModel(contentsOf: urlA)
            return loadedB
        }

        XCTAssertNil(weakModelA, "Evicted model must not be retained by VideoAnalysisSDK model cache")
        XCTAssertFalse(VideoAnalysisSDK.isModelCached(contentsOf: urlA))
        XCTAssertTrue(VideoAnalysisSDK.isModelCached(contentsOf: urlB))
        XCTAssertEqual(VideoAnalysisSDK.cachedModelCount, 1)

        // Model B remains cached without reloading
        let cachedB = try VideoAnalysisSDK.loadCachedModel(contentsOf: urlB)
        XCTAssertTrue(cachedB === modelB)
        XCTAssertEqual(loadCounts[urlB], 1)

        // Model A reloads on demand after eviction
        let reloadedA = try VideoAnalysisSDK.loadCachedModel(contentsOf: urlA)
        XCTAssertEqual(loadCounts[urlA], 2)
        XCTAssertTrue(VideoAnalysisSDK.isModelCached(contentsOf: urlA))
        XCTAssertEqual(VideoAnalysisSDK.cachedModelCount, 2)
        _ = reloadedA
    }

    func testClearModelCacheEvictsAllEntriesAndAllowsReload() throws {
        var loadCount = 0
        VideoAnalysisSDK.modelLoader = { _, _ in
            loadCount += 1
            return MLModel()
        }

        let dir = FileManager.default.temporaryDirectory
        let urlA = dir.appendingPathComponent("clear_a.mlmodelc")
        let urlB = dir.appendingPathComponent("clear_b.mlmodelc")

        weak var weakA: MLModel?
        weak var weakB: MLModel?
        try autoreleasepool {
            let a = try VideoAnalysisSDK.loadCachedModel(contentsOf: urlA)
            let b = try VideoAnalysisSDK.loadCachedModel(contentsOf: urlB)
            weakA = a
            weakB = b
            XCTAssertEqual(VideoAnalysisSDK.cachedModelCount, 2)
            VideoAnalysisSDK.clearModelCache()
        }

        XCTAssertEqual(VideoAnalysisSDK.cachedModelCount, 0)
        XCTAssertFalse(VideoAnalysisSDK.isModelCached(contentsOf: urlA))
        XCTAssertFalse(VideoAnalysisSDK.isModelCached(contentsOf: urlB))
        XCTAssertNil(weakA, "clearModelCache must drop strong references to all cached models")
        XCTAssertNil(weakB, "clearModelCache must drop strong references to all cached models")

        let reloadedA = try VideoAnalysisSDK.loadCachedModel(contentsOf: urlA)
        let reloadedB = try VideoAnalysisSDK.loadCachedModel(contentsOf: urlB)
        XCTAssertEqual(loadCount, 4)
        XCTAssertEqual(VideoAnalysisSDK.cachedModelCount, 2)
        _ = (reloadedA, reloadedB)
    }

    func testReleaseUncachedModelDoesNotAffectOtherEntries() throws {
        VideoAnalysisSDK.modelLoader = { _, _ in MLModel() }

        let dir = FileManager.default.temporaryDirectory
        let cachedURL = dir.appendingPathComponent("kept.mlmodelc")
        let missingURL = dir.appendingPathComponent("not_cached.mlmodelc")

        _ = try VideoAnalysisSDK.loadCachedModel(contentsOf: cachedURL)
        VideoAnalysisSDK.releaseCachedModel(contentsOf: missingURL)

        XCTAssertEqual(VideoAnalysisSDK.cachedModelCount, 1)
        XCTAssertTrue(VideoAnalysisSDK.isModelCached(contentsOf: cachedURL))
    }
}
