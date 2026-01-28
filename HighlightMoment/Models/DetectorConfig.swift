//
//  DetectorConfig.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//

import Foundation
import SwiftUI

struct DetectorConfig {
    var confThresRim: Float
    var confThresBall: Float
    var frameSkip: Int
    var shotWindow: TimeInterval
    var shotCooldown: TimeInterval
    var debugMode: Bool
    
    // 默认配置
    static let `default` = DetectorConfig(
        confThresRim: 0.15,
        confThresBall: 0.15,
        frameSkip: 3,
        shotWindow: 2.5,
        shotCooldown: 3.0,
        debugMode: true
    )
}
