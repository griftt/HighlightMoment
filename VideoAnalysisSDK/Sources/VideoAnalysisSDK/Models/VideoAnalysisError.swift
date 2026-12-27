//
//  VideoAnalysisError.swift
//  VideoAnalysisSDK
//
//  错误定义

import Foundation

/// 视频分析错误
public enum VideoAnalysisError: LocalizedError {
    case modelNotFound(String)
    case modelLoadFailed(String)
    case videoLoadFailed(String)
    case videoTrackNotFound
    case readerCreationFailed(String)
    case exportFailed(String)
    case invalidTimeRange
    case cancelled
    case timeout
    case unknown(String)

    /// Structured machine-readable error code for programmatic handling and localization.
    public var code: String {
        switch self {
        case .modelNotFound:
            return "model_not_found"
        case .modelLoadFailed:
            return "model_load_failed"
        case .videoLoadFailed:
            return "video_load_failed"
        case .videoTrackNotFound:
            return "video_track_not_found"
        case .readerCreationFailed:
            return "reader_creation_failed"
        case .exportFailed:
            return "export_failed"
        case .invalidTimeRange:
            return "invalid_time_range"
        case .cancelled:
            return "cancelled"
        case .timeout:
            return "timeout"
        case .unknown:
            return "unknown"
        }
    }

    public var errorDescription: String? {
        switch self {
        case .modelNotFound(let name):
            return VideoAnalysisLocalization.format(
                "video_analysis.error.model_not_found",
                default: "Model not found: %@",
                name
            )
        case .modelLoadFailed(let reason):
            return VideoAnalysisLocalization.format(
                "video_analysis.error.model_load_failed",
                default: "Failed to load model: %@",
                reason
            )
        case .videoLoadFailed(let reason):
            return VideoAnalysisLocalization.format(
                "video_analysis.error.video_load_failed",
                default: "Failed to load video: %@",
                reason
            )
        case .videoTrackNotFound:
            return VideoAnalysisLocalization.string(
                "video_analysis.error.video_track_not_found",
                default: "Video track not found"
            )
        case .readerCreationFailed(let reason):
            return VideoAnalysisLocalization.format(
                "video_analysis.error.reader_creation_failed",
                default: "Failed to create video reader: %@",
                reason
            )
        case .exportFailed(let reason):
            return VideoAnalysisLocalization.format(
                "video_analysis.error.export_failed",
                default: "Export failed: %@",
                reason
            )
        case .invalidTimeRange:
            return VideoAnalysisLocalization.string(
                "video_analysis.error.invalid_time_range",
                default: "Invalid time range"
            )
        case .cancelled:
            return VideoAnalysisLocalization.string(
                "video_analysis.error.cancelled",
                default: "Operation cancelled"
            )
        case .timeout:
            return VideoAnalysisLocalization.string(
                "video_analysis.error.timeout",
                default: "Operation timed out"
            )
        case .unknown(let reason):
            return VideoAnalysisLocalization.format(
                "video_analysis.error.unknown",
                default: "Unknown error: %@",
                reason
            )
        }
    }
}
