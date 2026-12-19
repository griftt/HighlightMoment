//
//  OpenAICompatibleVLMStrategy.swift
//  VideoAnalysisSDK
//
//  内置通用多模态策略：兼容 OpenAI Chat Completions 视觉协议
//  （可对接 Qwen-VL / GPT-4o / 豆包 / 自建 OpenAI 兼容网关）
//

import Foundation

public struct OpenAICompatibleVLMStrategy: GoalDecisionStrategy {
    public static let promptVersion = "2026-12-19-vlm-v1"

    public let endpointURL: URL
    public let apiKey: String
    public let model: String
    public let maxConcurrency: Int
    public let extraHeaders: [String: String]
    private let transport: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    public var id: String { "openai-compatible-vlm" }

    public var capabilities: GoalDecisionCapabilities {
        GoalDecisionCapabilities(
            supportedMedia: [.keyframeGrid, .keyframeSequence],
            preferredMedia: .keyframeGrid,
            maxConcurrency: maxConcurrency,
            supportsOutcomeClassification: true
        )
    }

    public var cacheFingerprint: String {
        "\(id)|\(endpointURL.absoluteString)|\(model)|\(Self.promptVersion)"
    }

    public init(
        endpointURL: URL,
        apiKey: String,
        model: String,
        maxConcurrency: Int = 4,
        extraHeaders: [String: String] = [:],
        transport: (@Sendable (URLRequest) async throws -> (Data, HTTPURLResponse))? = nil
    ) {
        self.endpointURL = endpointURL
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.model = model
        self.maxConcurrency = max(1, maxConcurrency)
        self.extraHeaders = extraHeaders
        self.transport = transport ?? Self.defaultTransport
    }

    public func evaluate(_ request: GoalDecisionRequest) async throws -> GoalDecisionAnswer {
        let imageItems: [[String: Any]]
        switch request.media {
        case .keyframeGrid(let data, let mimeType, _):
            imageItems = [Self.imageContentItem(data: data, mimeType: mimeType)]
        case .keyframeSequence(let frames, let mimeType):
            imageItems = frames.map { Self.imageContentItem(data: $0, mimeType: mimeType) }
        case .videoClip:
            throw GoalDecisionError.unsupportedMedia(.videoClip)
        }

        let promptText = """
        这是一组按时间顺序排列的篮球篮筐特写连续帧（无声）。请判断篮球是否有效投进目标篮筐得分。
        仅返回严格 JSON，不要包含额外解释：
        {"probability": 0.0到1.0之间的小数, "outcome": "made_swish_or_clean"|"made_bank_or_bounce"|"rim_or_board_miss"|"grazed_or_passed_outside"|"no_shot_or_unclear"}
        判定标准：球从篮圈上方进入并穿过篮圈落出球网底端、球网明显撑开或抖动算进球；打铁弹开、擦筐外侧或从篮筐前后掠过不算进球。
        """

        var content: [[String: Any]] = [["type": "text", "text": promptText]]
        content.append(contentsOf: imageItems)

        let payload: [String: Any] = [
            "model": model,
            "temperature": 0.0,
            "response_format": ["type": "json_object"],
            "messages": [
                [
                    "role": "user",
                    "content": content,
                ]
            ],
        ]

        var urlRequest = URLRequest(url: endpointURL)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = request.timeout
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        for (k, v) in extraHeaders {
            urlRequest.setValue(v, forHTTPHeaderField: k)
        }
        urlRequest.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response): (Data, HTTPURLResponse)
        do {
            (data, response) = try await transport(urlRequest)
        } catch let error as GoalDecisionError {
            throw error
        } catch {
            throw GoalDecisionError.retryable(message: "VLM 网络请求失败: \(error.localizedDescription)")
        }

        if !(200...299).contains(response.statusCode) {
            let text = String(data: data, encoding: .utf8) ?? ""
            if [400, 401, 403, 404].contains(response.statusCode) {
                throw GoalDecisionError.fatal(
                    message: "VLM 拒绝请求 (HTTP \(response.statusCode)): \(text.prefix(300))",
                    statusCode: response.statusCode
                )
            }
            throw GoalDecisionError.retryable(
                message: "VLM 暂时不可用 (HTTP \(response.statusCode)): \(text.prefix(300))",
                statusCode: response.statusCode
            )
        }
        return try Self.parseChatResponse(data: data)
    }

    public static func parseChatResponse(data: Data) throws -> GoalDecisionAnswer {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw GoalDecisionError.invalidResponse(message: "OpenAI VLM 响应缺少 choices[0].message.content")
        }
        let cleaned = extractJSONObject(from: content)
        guard let jsonData = cleaned.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
              let prob = (parsed["probability"] as? NSNumber)?.doubleValue,
              (0.0...1.0).contains(prob) else {
            throw GoalDecisionError.invalidResponse(message: "VLM 返回的 JSON 无法解析 probability: \(content.prefix(200))")
        }
        let outcome = (parsed["outcome"] as? String).flatMap(GoalDecisionOutcome.init(rawValue:))
        let usage = root["usage"] as? [String: Any]
        let inputTokens = (usage?["prompt_tokens"] as? NSNumber)?.intValue ?? 0
        let totalTokens = (usage?["total_tokens"] as? NSNumber)?.intValue ?? 0
        return GoalDecisionAnswer(
            probability: (prob * 1_000_000).rounded() / 1_000_000,
            outcome: outcome,
            inputTokens: inputTokens,
            totalTokens: totalTokens
        )
    }

    private static func imageContentItem(data: Data, mimeType: String) -> [String: Any] {
        [
            "type": "image_url",
            "image_url": [
                "url": "data:\(mimeType);base64,\(data.base64EncodedString())"
            ],
        ]
    }

    private static func extractJSONObject(from text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = trimmed.firstIndex(of: "{"), let end = trimmed.lastIndex(of: "}") {
            return String(trimmed[start...end])
        }
        return trimmed
    }

    private static let defaultTransport: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse) = { req in
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw GoalDecisionError.invalidResponse(message: "非 HTTP 响应")
        }
        return (data, http)
    }
}
