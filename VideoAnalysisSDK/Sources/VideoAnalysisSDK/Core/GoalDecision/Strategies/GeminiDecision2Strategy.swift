//
//  GeminiDecision2Strategy.swift
//  VideoAnalysisSDK
//
//  内置策略：Google Gemini Decision 2（原生 MP4 慢放无声视频裁决）
//

import Foundation

public struct GeminiDecision2Strategy: GoalDecisionStrategy {
    public static let defaultEndpoint = URL(string: "https://generativelanguage.googleapis.com/v1beta/decisions")!
    public static let defaultModel = "gemini-decision-2"
    public static let defaultResolution = "high"
    public static let promptVersion = "2026-12-19-v4"

    public let apiKey: String
    public let model: String
    public let resolution: String
    public let endpointURL: URL
    public let maxConcurrency: Int
    private let transport: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    public var id: String { "gemini-decision-2" }

    public var capabilities: GoalDecisionCapabilities {
        GoalDecisionCapabilities(
            supportedMedia: [.videoClip],
            preferredMedia: .videoClip,
            maxConcurrency: maxConcurrency,
            supportsOutcomeClassification: true
        )
    }

    public var cacheFingerprint: String {
        "\(id)|\(model)|\(Self.promptVersion)|\(resolution)"
    }

    public init(
        apiKey: String,
        model: String = GeminiDecision2Strategy.defaultModel,
        resolution: String = GeminiDecision2Strategy.defaultResolution,
        endpointURL: URL = GeminiDecision2Strategy.defaultEndpoint,
        maxConcurrency: Int = 4,
        transport: (@Sendable (URLRequest) async throws -> (Data, HTTPURLResponse))? = nil
    ) {
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = model
        self.resolution = resolution
        self.endpointURL = endpointURL
        self.maxConcurrency = max(1, maxConcurrency)
        self.transport = transport ?? Self.defaultTransport
    }

    public func evaluate(_ request: GoalDecisionRequest) async throws -> GoalDecisionAnswer {
        guard !apiKey.isEmpty else {
            throw GoalDecisionError.fatal(message: "Gemini Decision API Key 为空")
        }
        guard case .videoClip(let url, let mimeType) = request.media else {
            switch request.media {
            case .videoClip:
                fatalError("unreachable")
            case .keyframeGrid:
                throw GoalDecisionError.unsupportedMedia(.keyframeGrid)
            case .keyframeSequence:
                throw GoalDecisionError.unsupportedMedia(.keyframeSequence)
            }
        }
        let clipData: Data
        do {
            clipData = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw GoalDecisionError.invalidResponse(message: "无法读取送审视频: \(error.localizedDescription)")
        }

        let payload = Self.buildPayload(
            clipData: clipData,
            mimeType: mimeType,
            model: model,
            resolution: resolution
        )
        let body = try JSONSerialization.data(withJSONObject: payload)

        var urlRequest = URLRequest(url: endpointURL)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = request.timeout
        urlRequest.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = body

        let (data, response): (Data, HTTPURLResponse)
        do {
            (data, response) = try await transport(urlRequest)
        } catch let error as GoalDecisionError {
            throw error
        } catch {
            throw GoalDecisionError.retryable(message: "Decision API 网络请求失败: \(error.localizedDescription)")
        }

        if !(200...299).contains(response.statusCode) {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw Self.classifyHTTPError(statusCode: response.statusCode, body: text)
        }
        return try Self.parseResponse(data: data)
    }

    public static func buildPayload(
        clipData: Data,
        mimeType: String = "video/mp4",
        model: String = defaultModel,
        resolution: String = defaultResolution
    ) -> [String: Any] {
        [
            "model": model,
            "input": [
                [
                    "type": "video",
                    "data": clipData.base64EncodedString(),
                    "mime_type": mimeType,
                    "resolution": resolution,
                ]
            ],
            "questions": [
                "is_goal": [
                    "type": "noul",
                    "instructions": (
                        "请判断该无声视频片段中篮球是否有效投进目标篮筐得分。"
                        + "以下均属于有效进球：空心入网、打板后落入篮筐、碰篮圈颠动后最终掉进篮网、"
                        + "以及上篮/补篮/扣篮把球送过篮圈。"
                        + "请重点依据三类视觉证据判断："
                        + "1) 轨迹：球从篮圈上方进入并穿过篮圈内部向下落出球网底端（落网后被篮下球员接住发球仍算进球）；"
                        + "2) 球网：球穿过时球网被明显撑开、翻起或向两侧剧烈抖动（注意排除微风或篮架轻震）；"
                        + "3) 球后反应：球垂直落在篮下、球员平静捡球发球或退防，而非向篮筐外弹开引发争抢篮板。"
                        + "以下明确不算进球：打铁或打板后弹开未落入网内；球仅擦到篮圈外侧、"
                        + "或从篮筐前方/后方/侧面掠过未穿过篮圈内部（即使视觉上与篮网短暂重叠）；"
                        + "三不沾；球在进筐前被封盖或接走。"
                        + "注意：正面或远景视角下，切勿仅凭球靠近篮网或短暂重合就判进球，必须确认球真正从篮圈上方穿过网底。"
                    ),
                ],
                "outcome": [
                    "type": "choice",
                    "instructions": "仅根据画面视觉证据，目标篮筐附近最可能发生了什么？",
                    "criteria": [
                        "made_swish_or_clean": "明确进球：空心入网、上篮或扣篮直接穿过篮圈内部落出球网",
                        "made_bank_or_bounce": "明确进球：打板或碰篮圈颠动后，最终穿过篮圈落入球网得分",
                        "rim_or_board_miss": "未进球：打铁或打板后弹开，未穿过篮圈落出球网",
                        "grazed_or_passed_outside": "未进球：球从篮筐侧面、前方、后方掠过或擦到篮圈外侧掉落，未穿过篮圈内部",
                        "no_shot_or_unclear": "无有效投篮、球在进筐前被封盖或接走，或严重遮挡无法判断",
                    ],
                ],
            ],
        ]
    }

    public static func parseResponse(data: Data) throws -> GoalDecisionAnswer {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let answers = root["answers"] as? [String: Any],
              let isGoal = answers["is_goal"] as? [String: Any],
              let rawProb = (isGoal["noul"] as? NSNumber)?.doubleValue else {
            throw GoalDecisionError.invalidResponse(message: "Gemini Decision 响应格式异常")
        }
        guard (0.0...1.0).contains(rawProb) else {
            throw GoalDecisionError.invalidResponse(message: "Decision 概率超出范围: \(rawProb)")
        }

        let outcomeBlock = answers["outcome"] as? [String: Any]
        let rawChoice = outcomeBlock?["choice"] as? String
        let outcome = rawChoice.flatMap(GoalDecisionOutcome.init(rawValue:))

        var outcomeProbs: [String: Double] = [:]
        if let probs = outcomeBlock?["probabilities"] as? [String: Any] {
            for (k, v) in probs {
                if let num = (v as? NSNumber)?.doubleValue {
                    outcomeProbs[k] = num
                }
            }
        }
        let confidence = (isGoal["confidence"] as? NSNumber)?.doubleValue
        let usage = root["usage"] as? [String: Any]
        let inputTokens = (usage?["input_tokens"] as? NSNumber)?.intValue
            ?? (usage?["total_input_tokens"] as? NSNumber)?.intValue
            ?? (usage?["inputTokens"] as? NSNumber)?.intValue
            ?? 0
        let totalTokens = (usage?["total_tokens"] as? NSNumber)?.intValue
            ?? (usage?["totalTokens"] as? NSNumber)?.intValue
            ?? 0

        return GoalDecisionAnswer(
            probability: (rawProb * 1_000_000).rounded() / 1_000_000,
            outcome: outcome,
            outcomeProbabilities: outcomeProbs,
            confidence: confidence,
            inputTokens: inputTokens,
            totalTokens: totalTokens
        )
    }

    public static func classifyHTTPError(statusCode: Int, body: String) -> GoalDecisionError {
        let lowered = body.lowercased()
        let spendingMarkers = [
            "spending cap", "spending limit", "monthly spending",
            "billing account", "budget exhausted", "budget exceeded",
        ]
        if [400, 401, 403, 404].contains(statusCode)
            || spendingMarkers.contains(where: { lowered.contains($0) }) {
            return .fatal(
                message: "Decision API 拒绝请求 (HTTP \(statusCode)): \(body.prefix(300))",
                statusCode: statusCode
            )
        }
        if [408, 409, 425, 429].contains(statusCode) || statusCode >= 500 {
            return .retryable(
                message: "Decision API 暂时不可用 (HTTP \(statusCode)): \(body.prefix(300))",
                statusCode: statusCode
            )
        }
        return .invalidResponse(message: "Decision API 错误 (HTTP \(statusCode)): \(body.prefix(300))")
    }

    private static let defaultTransport: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse) = { req in
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw GoalDecisionError.invalidResponse(message: "非 HTTP 响应")
        }
        return (data, http)
    }
}
