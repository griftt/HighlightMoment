#if os(iOS) && DEBUG
//
//  IOSDemoPreviewData.swift
//  HighlightMoment
//
//  仅在 DEBUG 下显式传入 `-hm-demo-screen <splash|empty|home|games|me|guide|import|analysis|workspace|review|export>` 时激活，
//  用于 Simulator 全 10 页 1:1 视觉验收；正常启动完全不触碰任何数据与缓存。
//

import Foundation
import UIKit
import VideoAnalysisSDK

enum IOSDemoScreen: String {
    case splash
    case empty
    case home
    case games
    case me
    case guide
    case importFlow = "import"
    case analysis
    case workspace
    case review
    case export

    static var active: IOSDemoScreen? {
        let args = ProcessInfo.processInfo.arguments
        guard let idx = args.firstIndex(of: "-hm-demo-screen"),
              args.indices.contains(idx + 1) else {
            return nil
        }
        return IOSDemoScreen(rawValue: args[idx + 1])
    }
}

@MainActor
enum IOSDemoPreviewData {
    private static var hasSeededImages = false

    static let primarySessionName = "周末半场 5v5"
    static let secondarySessionName = "夜场全场实战"
    static let tertiarySessionName = "周三公园热身赛"

    static func seedInMemoryImagesIfNeeded() {
        guard !hasSeededImages else { return }
        hasSeededImages = true

        let scenes: [(relPath: String, topTint: UIColor, rimTint: UIColor, ballPos: CGPoint)] = [
            ("Clips/demo/goal_1.mp4", UIColor(red: 0.24, green: 0.11, blue: 0.04, alpha: 1), UIColor(red: 1.0, green: 0.42, blue: 0.10, alpha: 1), CGPoint(x: 0.47, y: 0.34)),
            ("Clips/demo/goal_2.mp4", UIColor(red: 0.20, green: 0.10, blue: 0.05, alpha: 1), UIColor(red: 0.96, green: 0.38, blue: 0.06, alpha: 1), CGPoint(x: 0.54, y: 0.29)),
            ("Clips/demo/goal_3.mp4", UIColor(red: 0.25, green: 0.12, blue: 0.05, alpha: 1), UIColor(red: 1.0, green: 0.48, blue: 0.16, alpha: 1), CGPoint(x: 0.50, y: 0.35)),
            ("Clips/demo/goal_4.mp4", UIColor(red: 0.21, green: 0.10, blue: 0.04, alpha: 1), UIColor(red: 1.0, green: 0.42, blue: 0.10, alpha: 1), CGPoint(x: 0.48, y: 0.32)),
            ("Clips/demo/goal_5.mp4", UIColor(red: 0.23, green: 0.11, blue: 0.05, alpha: 1), UIColor(red: 0.98, green: 0.44, blue: 0.12, alpha: 1), CGPoint(x: 0.52, y: 0.30)),
            ("Clips/demo/goal_6.mp4", UIColor(red: 0.26, green: 0.12, blue: 0.04, alpha: 1), UIColor(red: 1.0, green: 0.45, blue: 0.14, alpha: 1), CGPoint(x: 0.49, y: 0.35)),
            ("Clips/demo/goal_7.mp4", UIColor(red: 0.27, green: 0.13, blue: 0.05, alpha: 1), UIColor(red: 1.0, green: 0.42, blue: 0.10, alpha: 1), CGPoint(x: 0.51, y: 0.31)),
            ("Clips/demo/night_1.mp4", UIColor(red: 0.18, green: 0.09, blue: 0.05, alpha: 1), UIColor(red: 0.95, green: 0.40, blue: 0.08, alpha: 1), CGPoint(x: 0.50, y: 0.33)),
            ("Clips/demo/park_1.mp4", UIColor(red: 0.22, green: 0.11, blue: 0.06, alpha: 1), UIColor(red: 1.0, green: 0.50, blue: 0.18, alpha: 1), CGPoint(x: 0.48, y: 0.32))
        ]

        for scene in scenes {
            let img = renderWarmCourtFrame(
                topColor: scene.topTint,
                accentColor: scene.rimTint,
                ballCenterFraction: scene.ballPos
            )
            IOSThumbnailCache.setImage(img, forRelativePath: scene.relPath)
        }

        let avatars: [(relPath: String, number: String, bg: UIColor)] = [
            ("Avatars/demo_p1.jpg", "23", UIColor(red: 1.0, green: 0.42, blue: 0.10, alpha: 1)),
            ("Avatars/demo_p2.jpg", "7", UIColor(red: 0.23, green: 0.51, blue: 0.96, alpha: 1)),
            ("Avatars/demo_p3.jpg", "11", UIColor(red: 0.09, green: 0.64, blue: 0.29, alpha: 1))
        ]
        for avatar in avatars {
            let img = renderJerseyAvatar(number: avatar.number, bg: avatar.bg)
            IOSAvatarImageCache.setImage(img, forRelativePath: avatar.relPath)
        }
    }

    static var demoHeroPreviewImage: UIImage {
        seedInMemoryImagesIfNeeded()
        return IOSThumbnailCache.image(forRelativePath: "Clips/demo/goal_7.mp4")
            ?? renderWarmCourtFrame(
                topColor: UIColor(red: 0.27, green: 0.13, blue: 0.05, alpha: 1),
                accentColor: UIColor(red: 1.0, green: 0.42, blue: 0.10, alpha: 1),
                ballCenterFraction: CGPoint(x: 0.51, y: 0.31)
            )
    }

    static var demoImportDraft: IOSStudioImportDraft {
        IOSStudioImportDraft(
            sessionName: primarySessionName,
            segments: [
                IOSVideoSegment(relativePath: "Clips/demo/goal_7.mp4", fileName: "IMG_5102_上半场.MOV", duration: 745, sourceKind: .photos),
                IOSVideoSegment(relativePath: "Clips/demo/goal_6.mp4", fileName: "IMG_5103_下半场.MOV", duration: 682, sourceKind: .photos)
            ],
            mergeAsSameGame: true,
            rotate180: false,
            cameraMode: .fixed
        )
    }

    static var demoCheckpoint: IOSAnalysisCheckpoint {
        IOSAnalysisCheckpoint(
            sessionName: tertiarySessionName,
            segments: [
                IOSVideoSegment(relativePath: "Imports/demo_seg1.mp4", fileName: "IMG_4821.MOV", duration: 920, sourceKind: .photos),
                IOSVideoSegment(relativePath: "Imports/demo_seg2.mp4", fileName: "IMG_4822.MOV", duration: 640, sourceKind: .photos)
            ],
            currentSegmentIndex: 0,
            lastProcessedTime: 540,
            lockedRimBox: nil,
            nextClipIndex: 5,
            mergeAsSameGame: true,
            rotate180: false,
            cameraModeRaw: CameraMode.fixed.rawValue,
            sensitivityRaw: DetectionSensitivity.highRecall.rawValue,
            detectedEventTimestamps: [64, 152, 241, 355],
            exportedClipRelativePaths: [
                "Clips/demo/goal_1.mp4",
                "Clips/demo/goal_2.mp4",
                "Clips/demo/goal_3.mp4",
                "Clips/demo/goal_4.mp4"
            ],
            updatedAt: Date().addingTimeInterval(-18 * 60)
        )
    }

    static var demoSessions: [IOSSessionAggregate] {
        seedInMemoryImagesIfNeeded()
        return [
            IOSSessionAggregate(
                name: primarySessionName,
                clipCount: 6,
                keepCount: 6,
                pendingCount: 0,
                excludedCount: 0,
                playerCount: 3,
                reviewPlayerCount: 0,
                totalDuration: 38,
                sessionDate: Date().addingTimeInterval(-2 * 3600),
                coverClipURL: IOSAppPaths.resolve(relativePath: "Clips/demo/goal_7.mp4"),
                playerAvatarURLs: [
                    IOSAppPaths.resolve(relativePath: "Avatars/demo_p1.jpg"),
                    IOSAppPaths.resolve(relativePath: "Avatars/demo_p2.jpg"),
                    IOSAppPaths.resolve(relativePath: "Avatars/demo_p3.jpg")
                ],
                groupingState: .done(players: 3, reviewPlayers: 0, failedMessage: nil)
            ),
            IOSSessionAggregate(
                name: secondarySessionName,
                clipCount: 11,
                keepCount: 11,
                pendingCount: 0,
                excludedCount: 0,
                playerCount: 3,
                reviewPlayerCount: 0,
                totalDuration: 68,
                sessionDate: Date().addingTimeInterval(-26 * 3600),
                coverClipURL: IOSAppPaths.resolve(relativePath: "Clips/demo/night_1.mp4"),
                playerAvatarURLs: [
                    IOSAppPaths.resolve(relativePath: "Avatars/demo_p1.jpg"),
                    IOSAppPaths.resolve(relativePath: "Avatars/demo_p2.jpg"),
                    IOSAppPaths.resolve(relativePath: "Avatars/demo_p3.jpg")
                ],
                groupingState: .done(players: 3, reviewPlayers: 0, failedMessage: nil)
            ),
            IOSSessionAggregate(
                name: tertiarySessionName,
                clipCount: 8,
                keepCount: 8,
                pendingCount: 0,
                excludedCount: 0,
                playerCount: 0,
                reviewPlayerCount: 0,
                totalDuration: 52,
                sessionDate: Date().addingTimeInterval(-54 * 3600),
                coverClipURL: IOSAppPaths.resolve(relativePath: "Clips/demo/park_1.mp4"),
                playerAvatarURLs: [],
                groupingState: .notStarted(manualCount: 0)
            )
        ]
    }

    static var demoPlayers: [IOSPlayerGroup] {
        seedInMemoryImagesIfNeeded()
        return [
            IOSPlayerGroup(groupId: "demo-p1", displayName: "23号 阿杰", avatarRelativePath: "Avatars/demo_p1.jpg", slot: 1, isManual: false, clipCount: 3, needsReviewCount: 0),
            IOSPlayerGroup(groupId: "demo-p2", displayName: "7号 小林", avatarRelativePath: "Avatars/demo_p2.jpg", slot: 2, isManual: false, clipCount: 2, needsReviewCount: 0),
            IOSPlayerGroup(groupId: "demo-p3", displayName: "11号 大伟", avatarRelativePath: "Avatars/demo_p3.jpg", slot: 3, isManual: false, clipCount: 1, needsReviewCount: 0)
        ]
    }

    private static let demoClipIDs: [UUID] = [
        UUID(uuidString: "11111111-1111-1111-1111-111111111101")!,
        UUID(uuidString: "11111111-1111-1111-1111-111111111102")!,
        UUID(uuidString: "11111111-1111-1111-1111-111111111103")!,
        UUID(uuidString: "11111111-1111-1111-1111-111111111104")!,
        UUID(uuidString: "11111111-1111-1111-1111-111111111105")!,
        UUID(uuidString: "11111111-1111-1111-1111-111111111106")!
    ]

    static var demoClips: [IOSClipItem] {
        seedInMemoryImagesIfNeeded()
        return [
            IOSClipItem(id: demoClipIDs[0], sessionName: primarySessionName, relativeVideoPath: "Clips/demo/goal_1.mp4", clipNumber: 1, duration: 6.0, timestamp: 48, goalTimestamp: 48, leadTime: 4, trailTime: 2, rotate180: false, selectionStatus: .keep, playerGroupId: "demo-p1", playerGroupName: "23号 阿杰", playerAvatarRelativePath: "Avatars/demo_p1.jpg"),
            IOSClipItem(id: demoClipIDs[1], sessionName: primarySessionName, relativeVideoPath: "Clips/demo/goal_2.mp4", clipNumber: 2, duration: 7.0, timestamp: 132, goalTimestamp: 132, leadTime: 4, trailTime: 2, rotate180: false, selectionStatus: .keep, playerGroupId: "demo-p2", playerGroupName: "7号 小林", playerAvatarRelativePath: "Avatars/demo_p2.jpg"),
            IOSClipItem(id: demoClipIDs[2], sessionName: primarySessionName, relativeVideoPath: "Clips/demo/goal_3.mp4", clipNumber: 3, duration: 6.0, timestamp: 215, goalTimestamp: 215, leadTime: 4, trailTime: 2, rotate180: false, selectionStatus: .keep, playerGroupId: "demo-p1", playerGroupName: "23号 阿杰", playerAvatarRelativePath: "Avatars/demo_p1.jpg"),
            IOSClipItem(id: demoClipIDs[3], sessionName: primarySessionName, relativeVideoPath: "Clips/demo/goal_4.mp4", clipNumber: 4, duration: 6.0, timestamp: 304, goalTimestamp: 304, leadTime: 4, trailTime: 2, rotate180: false, selectionStatus: .keep, playerGroupId: "demo-p3", playerGroupName: "11号 大伟", playerAvatarRelativePath: "Avatars/demo_p3.jpg"),
            IOSClipItem(id: demoClipIDs[4], sessionName: primarySessionName, relativeVideoPath: "Clips/demo/goal_5.mp4", clipNumber: 5, duration: 7.0, timestamp: 412, goalTimestamp: 412, leadTime: 4, trailTime: 2, rotate180: false, selectionStatus: .keep, playerGroupId: "demo-p2", playerGroupName: "7号 小林", playerAvatarRelativePath: "Avatars/demo_p2.jpg"),
            IOSClipItem(id: demoClipIDs[5], sessionName: primarySessionName, relativeVideoPath: "Clips/demo/goal_6.mp4", clipNumber: 6, duration: 6.0, timestamp: 509, goalTimestamp: 509, leadTime: 4, trailTime: 2, rotate180: false, selectionStatus: .keep, playerGroupId: "demo-p1", playerGroupName: "23号 阿杰", playerAvatarRelativePath: "Avatars/demo_p1.jpg")
        ]
    }

    static var demoProgressState: IOSAnalysisProgressState {
        IOSAnalysisProgressState(
            progress: 0.64,
            currentSegmentIndex: 1,
            totalSegments: 2,
            currentFPS: 24.8,
            goalsDetected: 7,
            estimatedRemainingSeconds: 42,
            stageKey: "ios_analysis_stage_analyz",
            isKeepAwakeActive: true,
            isPaused: false,
            thermalLevel: .nominal
        )
    }

    static var demoLiveGoalFeed: IOSLiveDetectedGoalFeed {
        seedInMemoryImagesIfNeeded()
        var feed = IOSLiveDetectedGoalFeed()
        let timestamps: [TimeInterval] = [48, 132, 215, 304, 412, 509, 625]
        for (idx, ts) in timestamps.enumerated() {
            let num = idx + 1
            feed.append(
                IOSAnalyzedClipPayload(
                    sessionName: primarySessionName,
                    relativeVideoPath: "Clips/demo/goal_\(num).mp4",
                    clipNumber: num,
                    duration: num == 5 ? 7.0 : 6.0,
                    timestamp: ts,
                    goalTimestamp: ts,
                    leadTime: 4.0,
                    trailTime: 2.0,
                    rotate180: false,
                    verdict: .made
                )
            )
        }
        return feed
    }

    private static func renderWarmCourtFrame(
        topColor: UIColor,
        accentColor: UIColor,
        ballCenterFraction: CGPoint
    ) -> UIImage {
        let size = CGSize(width: 640, height: 360)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext

            // 温暖电影感球馆光影背景
            let bgColors = [
                accentColor.withAlphaComponent(0.68).cgColor,
                topColor.cgColor,
                UIColor(red: 0.04, green: 0.03, blue: 0.03, alpha: 1).cgColor
            ] as CFArray
            if let radial = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: bgColors, locations: [0.0, 0.42, 1.0]) {
                cg.drawRadialGradient(
                    radial,
                    startCenter: CGPoint(x: size.width * 0.80, y: size.height * 0.16),
                    startRadius: 0,
                    endCenter: CGPoint(x: size.width * 0.72, y: size.height * 0.25),
                    endRadius: size.width * 0.85,
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
            }

            // 木地板透视区
            cg.setFillColor(UIColor(red: 0.11, green: 0.07, blue: 0.04, alpha: 0.85).cgColor)
            cg.fill(CGRect(x: 0, y: size.height * 0.62, width: size.width, height: size.height * 0.38))

            // 灯光光束线
            cg.setStrokeColor(UIColor(red: 1.0, green: 0.72, blue: 0.47, alpha: 0.48).cgColor)
            cg.setLineWidth(4)
            cg.move(to: CGPoint(x: size.width * 0.18, y: size.height * 0.33))
            cg.addLine(to: CGPoint(x: size.width * 0.92, y: size.height * 0.62))
            cg.strokePath()

            // 地板三分弧
            cg.setStrokeColor(UIColor(red: 1.0, green: 0.82, blue: 0.68, alpha: 0.22).cgColor)
            cg.setLineWidth(2.4)
            cg.addArc(center: CGPoint(x: size.width * 0.5, y: size.height * 0.66), radius: 210, startAngle: 0, endAngle: .pi, clockwise: false)
            cg.strokePath()

            // 篮板与篮筐
            let boardRect = CGRect(x: size.width * 0.38, y: size.height * 0.17, width: size.width * 0.24, height: size.height * 0.25)
            cg.setFillColor(UIColor.white.withAlphaComponent(0.05).cgColor)
            cg.fill(boardRect)
            cg.setStrokeColor(UIColor(red: 1.0, green: 0.95, blue: 0.91, alpha: 0.78).cgColor)
            cg.setLineWidth(3)
            cg.stroke(boardRect)

            let innerRect = CGRect(x: size.width * 0.45, y: size.height * 0.26, width: size.width * 0.10, height: size.height * 0.12)
            cg.setStrokeColor(UIColor(red: 1.0, green: 0.72, blue: 0.47, alpha: 0.9).cgColor)
            cg.setLineWidth(2.5)
            cg.stroke(innerRect)

            let rimY = size.height * 0.39
            cg.setStrokeColor(accentColor.cgColor)
            cg.setLineWidth(5.5)
            cg.move(to: CGPoint(x: size.width * 0.458, y: rimY))
            cg.addLine(to: CGPoint(x: size.width * 0.542, y: rimY))
            cg.strokePath()

            // 篮网
            cg.setStrokeColor(UIColor(red: 1.0, green: 0.92, blue: 0.85, alpha: 0.56).cgColor)
            cg.setLineWidth(1.6)
            for i in 0...4 {
                let topX = size.width * (0.465 + CGFloat(i) * 0.0175)
                let botX = size.width * (0.476 + CGFloat(i) * 0.012)
                cg.move(to: CGPoint(x: topX, y: rimY + 2))
                cg.addLine(to: CGPoint(x: botX, y: rimY + 38))
            }
            cg.strokePath()

            // 飞入篮筐的篮球
            let ballCenter = CGPoint(x: size.width * ballCenterFraction.x, y: size.height * ballCenterFraction.y)
            let ballR: CGFloat = 17
            let ballRect = CGRect(x: ballCenter.x - ballR, y: ballCenter.y - ballR, width: ballR * 2, height: ballR * 2)
            cg.setFillColor(accentColor.cgColor)
            cg.fillEllipse(in: ballRect)
            cg.setStrokeColor(UIColor(red: 0.30, green: 0.10, blue: 0.02, alpha: 0.75).cgColor)
            cg.setLineWidth(2)
            cg.strokeEllipse(in: ballRect)
        }
    }

    private static func renderJerseyAvatar(number: String, bg: UIColor) -> UIImage {
        let size = CGSize(width: 120, height: 120)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            bg.setFill()
            UIBezierPath(ovalIn: CGRect(origin: .zero, size: size)).fill()

            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 44, weight: .bold),
                .foregroundColor: UIColor.white
            ]
            let text = NSString(string: number)
            let textSize = text.size(withAttributes: attrs)
            let origin = CGPoint(
                x: (size.width - textSize.width) / 2,
                y: (size.height - textSize.height) / 2
            )
            text.draw(at: origin, withAttributes: attrs)
        }
    }
}
#endif
