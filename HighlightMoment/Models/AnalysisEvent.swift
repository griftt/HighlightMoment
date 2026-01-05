//
//  AnalysisEvent.swift
//  HighlightMoment
//
//  Created by grifft wu on 2025/11/29.
//

// Models/AnalysisEvent.swift
import Foundation
import UIKit
//enum AnalysisEvent {
//    case calibrating(currentSamples: Int, targetSamples: Int)
//    case calibrated(box: CGRect)
//    case goalDetected(timestamp: TimeInterval)
//}
/// 定义了业务逻辑层会抛出的事件
enum AnalysisEvent {
    case calibrating(currentSamples: Int, targetSamples: Int) // 正在校准
    case calibrated(box: CGRect)                             // 校准完成
    case goalDetected(timestamp: TimeInterval)               // 进球逻辑触发
}
