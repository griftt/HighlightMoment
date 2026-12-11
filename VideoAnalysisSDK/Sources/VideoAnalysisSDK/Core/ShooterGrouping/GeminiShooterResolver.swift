//
//  GeminiShooterResolver.swift
//  VideoAnalysisSDK
//
//  Set-of-Mark (SoM) 编号框 + Gemini 视觉大模型兜底找进球人
//

import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

public struct GeminiShooterResolution: Sendable, Equatable {
    public let trackId: Int
    public let shotTimestamp: TimeInterval
    public let confidence: String
    public let reason: String

    public init(trackId: Int, shotTimestamp: TimeInterval, confidence: String, reason: String) {
        self.trackId = trackId
        self.shotTimestamp = shotTimestamp
        self.confidence = confidence
        self.reason = reason
    }
}

public enum GeminiShooterResolver {
    struct FrameOverlayRecord {
        let timestamp: TimeInterval
        let ballBox: CGRect?
        let persons: [TrackedPerson]
    }

    struct ParsedPayload: Decodable {
        let shooter_box_id: Int?
        let shot_timestamp: Double?
        let confidence: String?
        let reason: String?
    }

    /// 抽取进球前 6 帧绘制编号框（1, 2, 3... 对应 trackId），拼成 3x2 分镜图发给 Gemini 选出真正进球人。
    static func resolve(
        asset: AVAsset,
        goalTimestamp: TimeInterval,
        records: [FrameOverlayRecord],
        config: GeminiShooterConfig
    ) async -> GeminiShooterResolution? {
        guard config.isValid, !records.isEmpty else { return nil }

        let winStart = max(0.2, goalTimestamp - 2.3)
        let winEnd = max(winStart + 0.4, goalTimestamp + 0.05)
        let windowRecords = records.filter { $0.timestamp >= winStart && $0.timestamp <= winEnd }
        guard !windowRecords.isEmpty else { return nil }

        // 均匀挑选最多 12 帧（约每 0.2s 一帧，完整覆盖起跳、出手与球飞向篮筐）
        let maxFrames = 12
        let pickedRecords: [FrameOverlayRecord]
        if windowRecords.count <= maxFrames {
            pickedRecords = windowRecords
        } else {
            let step = Double(windowRecords.count - 1) / Double(maxFrames - 1)
            pickedRecords = (0..<maxFrames).map { windowRecords[Int(round(Double($0) * step))] }
        }

        // 建立稳定的编号映射：boxId (1...N) <-> trackId（按出现频次降序分配，最多 12 人）
        var trackCounts: [Int: Int] = [:]
        for rec in pickedRecords {
            for p in rec.persons {
                trackCounts[p.trackId, default: 0] += 1
            }
        }
        let sortedTrackIds = trackCounts
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(12)
            .map(\.key)
        guard !sortedTrackIds.isEmpty else { return nil }

        var trackToBoxId: [Int: Int] = [:]
        var boxIdToTrack: [Int: Int] = [:]
        for (idx, tid) in sortedTrackIds.enumerated() {
            let boxId = idx + 1
            trackToBoxId[tid] = boxId
            boxIdToTrack[boxId] = tid
        }

        let frameJPEGs = renderHighResAnnotatedFrames(
            asset: asset,
            records: pickedRecords,
            trackToBoxId: trackToBoxId
        )
        guard !frameJPEGs.isEmpty else { return nil }

        let timestampsDesc = pickedRecords.map { String(format: "%.1fs", $0.timestamp) }.joined(separator: ", ")
        let boxIdsDesc = boxIdToTrack.keys.sorted().map(String.init).joined(separator: ", ")
        let prompt = """
        You are analyzing \(frameJPEGs.count) sequential high-resolution basketball highlight frames in chronological order (timestamps: \(timestampsDesc); the ball goes through the hoop around t=\(String(format: "%.1f", goalTimestamp))s).
        Each player has a persistent numbered bounding box across frames (IDs: \(boxIdsDesc)). The basketball is highlighted in cyan if detected.

        Task: Identify which numbered player (`shooter_box_id`) actually took the shot / layup / putback that scored this basket.
        Rules:
        - Follow the ball backward from the hoop to the player who released it with a shooting/layup motion.
        - Do NOT pick a defender contesting near the hoop, a passer earlier in the play, or a bystander.
        - If a player shot a 3-pointer/jumper and another player tipped/put it back in, pick whoever scored the final basket.
        - If you genuinely cannot tell, return `null` for `shooter_box_id`.

        Respond ONLY with valid JSON:
        {"shooter_box_id": <int or null>, "shot_timestamp": <float or null>, "confidence": "high"|"medium"|"low", "reason": "<brief 1-sentence explanation>"}
        """

        do {
            let rawText = try await callGeminiAPI(
                imagesJPEG: frameJPEGs,
                prompt: prompt,
                config: config
            )
            guard let parsed = parseResponseJSON(rawText) else {
                print("⚠️ [GeminiShooter] JSON 解析失败: \(rawText.prefix(200))")
                return nil
            }
            guard let boxId = parsed.shooter_box_id,
                  let trackId = boxIdToTrack[boxId] else {
                print("⚠️ [GeminiShooter] 未锁定 boxId (raw=\(rawText.prefix(200)), validBoxes=\(boxIdToTrack.keys.sorted()))")
                return nil
            }
            let fallbackShotTime = max(winStart, goalTimestamp - 0.8)
            let shotTime = parsed.shot_timestamp.map { min(goalTimestamp, max(0.0, $0)) } ?? fallbackShotTime
            let conf = (parsed.confidence ?? "medium").lowercased()
            let reason = parsed.reason ?? ""
            print("✅ [GeminiShooter] box=\(boxId)->track=\(trackId) shot=\(String(format: "%.2f", shotTime))s conf=\(conf) reason=\(reason)")
            return GeminiShooterResolution(
                trackId: trackId,
                shotTimestamp: shotTime,
                confidence: conf,
                reason: reason
            )
        } catch {
            print("⚠️ [GeminiShooter] API 请求失败: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - 纯 AI 方案：基于射手头像网格图做全局聚类分组

    private struct GroupingBatchPayload: Decodable {
        let groups: [[Int]]?
    }

    private struct IncrementalGroupingPayload: Decodable {
        let assignments: [String: String]?
    }

    /// 纯 AI 分组：将每个片段裁出的射手头像拼接成带编号网格图，交由 Gemini 按人物服装/发型/体型完成同一人分组（不经过 OSNet）。
    public static func clusterShooterAvatars(
        items: [(clipId: String, avatarJPEG: Data)],
        config: GeminiShooterConfig
    ) async -> (assignments: [String: String], groupCount: Int) {
        guard config.isValid, !items.isEmpty else { return ([:], 0) }
        if items.count == 1 {
            return ([items[0].clipId: ShooterClusterer.playerLabel(for: 0)], 1)
        }

        let batchSize = 20
        var clusters: [[(clipId: String, avatarJPEG: Data)]] = []

        // 第一批（最多 20 人）：全量聚类
        let firstBatch = Array(items.prefix(batchSize))
        if let gridJPEG = renderAvatarGridJPEG(
            references: [],
            candidates: firstBatch.enumerated().map { (label: "#\($0.offset + 1)", jpeg: $0.element.avatarJPEG) }
        ) {
            let prompt = """
            You are grouping basketball shooters across \(firstBatch.count) highlight clips.
            Each tile shows a cropped shooter labeled #1 to #\(firstBatch.count).
            Group tiles that belong to the SAME person based on jersey color/style/number, shorts/pants color, shoes/socks, hairstyle, and build.
            Rules:
            - Do NOT split the same player into different groups just because of camera distance, lighting, or facing angle (front/side/back).
            - Players wearing clearly different jersey colors (e.g. black vs white, or sleeveless vs long pants) MUST be in different groups.
            - Every number from 1 to \(firstBatch.count) must appear in exactly one group.

            Respond ONLY with valid JSON:
            {"groups": [[1, 3], [2], ...]}
            """
            if let raw = try? await callGeminiAPI(imageJPEG: gridJPEG, prompt: prompt, config: config),
               let parsedGroups = parseGroupingGroupsJSON(raw, maxIndex: firstBatch.count) {
                for idGroup in parsedGroups {
                    let members = idGroup.compactMap { idx -> (clipId: String, avatarJPEG: Data)? in
                        guard idx >= 1 && idx <= firstBatch.count else { return nil }
                        return firstBatch[idx - 1]
                    }
                    if !members.isEmpty { clusters.append(members) }
                }
                // 兜底把漏掉的编号各自独立成组
                let assignedIds = Set(parsedGroups.flatMap { $0 })
                for i in 1...firstBatch.count where !assignedIds.contains(i) {
                    clusters.append([firstBatch[i - 1]])
                }
            }
        }

        if clusters.isEmpty {
            clusters = firstBatch.map { [$0] }
        }

        // 后续批次（每批最多 18 人）：与已有组代表头像比对归入或新建分组
        var offset = firstBatch.count
        let followBatchSize = 18
        while offset < items.count {
            let end = min(items.count, offset + followBatchSize)
            let batch = Array(items[offset..<end])
            let refs: [(label: String, jpeg: Data)] = clusters.enumerated().map {
                (label: "G\($0.offset + 1)", jpeg: $0.element[0].avatarJPEG)
            }
            let cands: [(label: String, jpeg: Data)] = batch.enumerated().map {
                (label: "#\($0.offset + 1)", jpeg: $0.element.avatarJPEG)
            }

            var handled = false
            if let gridJPEG = renderAvatarGridJPEG(references: refs, candidates: cands) {
                let refNames = refs.map(\.label).joined(separator: ", ")
                let prompt = """
                Top section shows existing player groups (\(refNames)).
                Bottom section shows new shooters labeled #1 to #\(batch.count).
                Assign each new shooter ("1"..."\(batch.count)") to an existing group (e.g. "G1") if it is the SAME person (matching jersey, shorts/pants, shoes, hair), OR a new group label ("N1", "N2", ...) if it is a new player (use the same "N1" for multiple new tiles that are the same new player).

                Respond ONLY with valid JSON:
                {"assignments": {"1": "G1", "2": "N1"}}
                """
                if let raw = try? await callGeminiAPI(imageJPEG: gridJPEG, prompt: prompt, config: config),
                   let map = parseIncrementalGroupingJSON(raw) {
                    handled = true
                    var newGroups: [String: [(clipId: String, avatarJPEG: Data)]] = [:]
                    for (idx, item) in batch.enumerated() {
                        let key = "\(idx + 1)"
                        let target = (map[key] ?? map["#\(key)"] ?? "N_FALLBACK_\(idx)").uppercased()
                        if target.hasPrefix("G"),
                           let gIdx = Int(target.dropFirst()),
                           gIdx >= 1 && gIdx <= clusters.count {
                            clusters[gIdx - 1].append(item)
                        } else {
                            newGroups[target, default: []].append(item)
                        }
                    }
                    for key in newGroups.keys.sorted() {
                        if let grp = newGroups[key], !grp.isEmpty {
                            clusters.append(grp)
                        }
                    }
                }
            }
            if !handled {
                for item in batch { clusters.append([item]) }
            }
            offset = end
        }

        // 按命中片段数降序命名 Player_A / Player_B ...
        clusters.sort { $0.count > $1.count }
        var assignments: [String: String] = [:]
        for (idx, grp) in clusters.enumerated() {
            let label = ShooterClusterer.playerLabel(for: idx)
            for member in grp {
                assignments[member.clipId] = label
            }
        }
        print("✅ [GeminiGrouping] 纯 AI 分组完成: \(items.count) 球 -> \(clusters.count) 位球员")
        return (assignments, clusters.count)
    }

    public static func parseGroupingGroupsJSON(_ text: String, maxIndex: Int) -> [[Int]]? {
        let cleaned = extractJSONObjectString(text)
        guard let data = cleaned.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(GroupingBatchPayload.self, from: data),
              let groups = decoded.groups else {
            return nil
        }
        var seen = Set<Int>()
        var result: [[Int]] = []
        for grp in groups {
            var cleanGrp: [Int] = []
            for id in grp where id >= 1 && id <= maxIndex && !seen.contains(id) {
                seen.insert(id)
                cleanGrp.append(id)
            }
            if !cleanGrp.isEmpty { result.append(cleanGrp) }
        }
        return result.isEmpty ? nil : result
    }

    public static func parseIncrementalGroupingJSON(_ text: String) -> [String: String]? {
        let cleaned = extractJSONObjectString(text)
        guard let data = cleaned.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(IncrementalGroupingPayload.self, from: data) else {
            return nil
        }
        return decoded.assignments
    }

    private static func extractJSONObjectString(_ text: String) -> String {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            if let firstNewline = cleaned.firstIndex(of: "\n") {
                cleaned = String(cleaned[cleaned.index(after: firstNewline)...])
            }
            if let endFence = cleaned.range(of: "```", options: .backwards) {
                cleaned = String(cleaned[..<endFence.lowerBound])
            }
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let start = cleaned.firstIndex(of: "{"), let end = cleaned.lastIndex(of: "}") {
            cleaned = String(cleaned[start...end])
        }
        return cleaned
    }

    private static func renderAvatarGridJPEG(
        references: [(label: String, jpeg: Data)],
        candidates: [(label: String, jpeg: Data)]
    ) -> Data? {
        let cols = 5
        let cellW = 280
        let cellH = 360
        let refRows = references.isEmpty ? 0 : Int(ceil(Double(references.count) / Double(cols)))
        let candRows = Int(ceil(Double(candidates.count) / Double(cols)))
        let dividerH = references.isEmpty ? 0 : 28
        let canvasW = cols * cellW
        let canvasH = (refRows + candRows) * cellH + dividerH
        guard canvasW > 0, canvasH > 0 else { return nil }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: canvasW,
            height: canvasH,
            bitsPerComponent: 8,
            bytesPerRow: canvasW * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.setFillColor(CGColor(red: 0.09, green: 0.09, blue: 0.11, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

        func drawCells(_ list: [(label: String, jpeg: Data)], startTopY: Int, badgeColor: CGColor) {
            for (i, item) in list.enumerated() {
                let col = i % cols
                let row = i / cols
                let x = CGFloat(col * cellW)
                // CGContext 原点在左下角
                let topY = startTopY + row * cellH
                let y = CGFloat(canvasH - topY - cellH)
                let cellRect = CGRect(x: x + 6, y: y + 6, width: CGFloat(cellW - 12), height: CGFloat(cellH - 12))

                ctx.setFillColor(CGColor(red: 0.14, green: 0.14, blue: 0.17, alpha: 1.0))
                ctx.fill(cellRect)

                if let src = CGImageSourceCreateWithData(item.jpeg as CFData, nil),
                   let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                    let iw = CGFloat(img.width)
                    let ih = CGFloat(img.height)
                    let scale = min(cellRect.width / max(1, iw), (cellRect.height - 22) / max(1, ih))
                    let dw = iw * scale
                    let dh = ih * scale
                    let dx = cellRect.minX + (cellRect.width - dw) * 0.5
                    let dy = cellRect.minY + (cellRect.height - 22 - dh) * 0.5
                    ctx.draw(img, in: CGRect(x: dx, y: dy, width: dw, height: dh))
                }

                let badgeRect = CGRect(x: cellRect.minX + 4, y: cellRect.maxY - 22, width: 46, height: 18)
                ctx.setFillColor(badgeColor)
                ctx.fill(badgeRect)
                drawLabel(item.label, in: badgeRect, ctx: ctx, textColor: .black)
            }
        }

        if !references.isEmpty {
            drawCells(
                references,
                startTopY: 0,
                badgeColor: CGColor(red: 0.30, green: 0.85, blue: 0.55, alpha: 1.0)
            )
            let divY = CGFloat(canvasH - refRows * cellH - dividerH)
            ctx.setFillColor(CGColor(red: 0.25, green: 0.25, blue: 0.30, alpha: 1.0))
            ctx.fill(CGRect(x: 0, y: divY + 12, width: CGFloat(canvasW), height: 2))
        }

        drawCells(
            candidates,
            startTopY: refRows * cellH + dividerH,
            badgeColor: CGColor(red: 1.0, green: 0.62, blue: 0.15, alpha: 1.0)
        )

        guard let outImage = ctx.makeImage() else { return nil }
        let outData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(outData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, outImage, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return outData as Data
    }

    /// 验证 Gemini API Key 与连通性
    public static func testConnection(config: GeminiShooterConfig) async -> Result<String, Error> {
        guard config.isValid else {
            return .failure(NSError(domain: "GeminiShooterResolver", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "请先填写 Gemini API Key"
            ]))
        }
        do {
            let text = try await callGeminiAPI(
                imageJPEG: nil,
                prompt: "Reply with exact JSON: {\"ok\": true}",
                config: config
            )
            return .success("连接成功：\(text.prefix(80))")
        } catch {
            return .failure(error)
        }
    }

    /// 调用模型列表接口（Gemini /v1beta/models 或 OpenAI 兼容 /v1/models）
    public static func fetchAvailableModels(config: GeminiShooterConfig) async -> Result<[String], Error> {
        guard config.isValid else {
            return .failure(NSError(domain: "GeminiShooterResolver", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "请先填写 API Key"
            ]))
        }
        if config.provider == .openAICompatible {
            return await fetchOpenAICompatibleModels(config: config)
        }
        let base = config.baseURL.hasSuffix("/") ? String(config.baseURL.dropLast()) : config.baseURL
        let encodedKey = config.apiKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? config.apiKey
        guard let url = URL(string: "\(base)/v1beta/models?key=\(encodedKey)&pageSize=100") else {
            return .failure(NSError(domain: "GeminiShooterResolver", code: -2, userInfo: [
                NSLocalizedDescriptionKey: "无效的 Gemini Base URL"
            ]))
        }

        var request = URLRequest(url: url, timeoutInterval: config.timeoutSeconds)
        request.httpMethod = "GET"

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResp = response as? HTTPURLResponse else {
                return .failure(NSError(domain: "GeminiShooterResolver", code: -3, userInfo: [
                    NSLocalizedDescriptionKey: "未收到有效 HTTP 响应"
                ]))
            }
            guard (200...299).contains(httpResp.statusCode) else {
                let errBody = String(data: data, encoding: .utf8) ?? ""
                return .failure(NSError(domain: "GeminiShooterResolver", code: httpResp.statusCode, userInfo: [
                    NSLocalizedDescriptionKey: "Gemini HTTP \(httpResp.statusCode): \(errBody.prefix(240))"
                ]))
            }
            let models = parseModelsListJSON(data)
            return .success(models)
        } catch {
            return .failure(error)
        }
    }

    /// 解析 /v1beta/models 返回的 JSON，过滤出支持 generateContent 的 Gemini 视觉/多模态模型
    public static func parseModelsListJSON(_ data: Data) -> [String] {
        struct ModelsResponse: Decodable {
            struct ModelItem: Decodable {
                let name: String
                let supportedGenerationMethods: [String]?
            }
            let models: [ModelItem]?
        }
        guard let decoded = try? JSONDecoder().decode(ModelsResponse.self, from: data),
              let items = decoded.models else {
            return []
        }

        let filtered = items.compactMap { item -> String? in
            let methods = item.supportedGenerationMethods ?? []
            guard methods.isEmpty || methods.contains("generateContent") else { return nil }
            let shortName = item.name.hasPrefix("models/")
                ? String(item.name.dropFirst("models/".count))
                : item.name
            let lower = shortName.lowercased()
            guard lower.contains("gemini") else { return nil }
            // 排除纯 embedding / aqa / imagen / veo / tts / image-preview 等非文本视觉推理模型
            if lower.contains("embedding")
                || lower.contains("aqa")
                || lower.contains("imagen")
                || lower.contains("veo")
                || lower.contains("-tts")
                || lower.contains("-image") {
                return nil
            }
            return shortName
        }

        // 去重并按推荐顺序排列
        var seen = Set<String>()
        return filtered.filter { seen.insert($0).inserted }.sorted { a, b in
            let aScore = modelSortPriority(a)
            let bScore = modelSortPriority(b)
            if aScore != bScore { return aScore < bScore }
            return a > b
        }
    }

    private static func modelSortPriority(_ id: String) -> Int {
        let lower = id.lowercased()
        if lower == "gemini-flash-latest" { return 0 }
        if lower == "gemini-3-flash-preview" { return 1 }
        if lower == "gemini-3.1-flash-lite" { return 2 }
        if lower == "gemini-2.5-flash" { return 3 }
        if lower == "gemini-2.5-pro" { return 4 }
        if lower.contains("flash") { return 5 }
        return 6
    }

    /// 解析 Gemini 返回文本中的 JSON（兼容纯 JSON 或 ```json ... ``` 包裹）
    public static func parseResponseJSON(_ text: String) -> (shooter_box_id: Int?, shot_timestamp: Double?, confidence: String?, reason: String?)? {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```") {
            if let firstNewline = cleaned.firstIndex(of: "\n") {
                cleaned = String(cleaned[cleaned.index(after: firstNewline)...])
            }
            if let endFence = cleaned.range(of: "```", options: .backwards) {
                cleaned = String(cleaned[..<endFence.lowerBound])
            }
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // 提取第一个 { ... } 块兜底
        if let start = cleaned.firstIndex(of: "{"), let end = cleaned.lastIndex(of: "}") {
            cleaned = String(cleaned[start...end])
        }
        guard let data = cleaned.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(ParsedPayload.self, from: data) else {
            return nil
        }
        return (decoded.shooter_box_id, decoded.shot_timestamp, decoded.confidence, decoded.reason)
    }

    // MARK: - 网络请求

    private static func callGeminiAPI(
        imageJPEG: Data?,
        prompt: String,
        config: GeminiShooterConfig
    ) async throws -> String {
        try await callGeminiAPI(imagesJPEG: imageJPEG.map { [$0] } ?? [], prompt: prompt, config: config)
    }

    private static func callGeminiAPI(
        imagesJPEG: [Data],
        prompt: String,
        config: GeminiShooterConfig
    ) async throws -> String {
        if config.provider == .openAICompatible {
            return try await callOpenAICompatibleAPI(imagesJPEG: imagesJPEG, prompt: prompt, config: config)
        }
        let base = config.baseURL.hasSuffix("/") ? String(config.baseURL.dropLast()) : config.baseURL
        let encodedModel = config.model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? config.model
        let encodedKey = config.apiKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? config.apiKey
        guard let url = URL(string: "\(base)/v1beta/models/\(encodedModel):generateContent?key=\(encodedKey)") else {
            throw NSError(domain: "GeminiShooterResolver", code: -2, userInfo: [
                NSLocalizedDescriptionKey: "无效的 Gemini Base URL"
            ])
        }

        var parts: [[String: Any]] = [["text": prompt]]
        for imageJPEG in imagesJPEG {
            parts.append([
                "inline_data": [
                    "mime_type": "image/jpeg",
                    "data": imageJPEG.base64EncodedString()
                ]
            ])
        }

        let body: [String: Any] = [
            "contents": [
                ["parts": parts]
            ],
            "generationConfig": [
                "temperature": 0.1,
                "responseMimeType": "application/json"
            ]
        ]

        var request = URLRequest(url: url, timeoutInterval: config.timeoutSeconds)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        // 对 429 / 503 瞬时限流或高负载自动退避重试最多 2 次
        var data = Data()
        var response: URLResponse?
        for attempt in 0..<3 {
            let result = try await URLSession.shared.data(for: request)
            data = result.0
            response = result.1
            if let http = response as? HTTPURLResponse,
               (http.statusCode == 429 || http.statusCode == 503),
               attempt < 2 {
                try? await Task.sleep(nanoseconds: UInt64(1_000_000_000 * (attempt + 1)))
                continue
            }
            break
        }
        guard let httpResp = response as? HTTPURLResponse else {
            throw NSError(domain: "GeminiShooterResolver", code: -3, userInfo: [
                NSLocalizedDescriptionKey: "未收到有效 HTTP 响应"
            ])
        }
        guard (200...299).contains(httpResp.statusCode) else {
            let errBody = String(data: data, encoding: .utf8) ?? ""
            throw NSError(domain: "GeminiShooterResolver", code: httpResp.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "Gemini HTTP \(httpResp.statusCode): \(errBody.prefix(240))"
            ])
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let resParts = content["parts"] as? [[String: Any]] else {
            throw NSError(domain: "GeminiShooterResolver", code: -4, userInfo: [
                NSLocalizedDescriptionKey: "Gemini 返回结构异常"
            ])
        }

        if let usage = json["usageMetadata"] as? [String: Any] {
            let pt = usage["promptTokenCount"] as? Int ?? 0
            let ct = usage["candidatesTokenCount"] as? Int ?? 0
            let tt = usage["totalTokenCount"] as? Int ?? 0
            print("📊 [GeminiUsage] model=\(config.model) prompt=\(pt) output=\(ct) total=\(tt)")
        }

        let text = resParts.compactMap { $0["text"] as? String }.joined(separator: "\n")
        return text
    }

    // MARK: - OpenAI 兼容 / DeepSeek 视觉接口（/v1/chat/completions & /v1/models）

    private static func fetchOpenAICompatibleModels(config: GeminiShooterConfig) async -> Result<[String], Error> {
        let base = config.baseURL.hasSuffix("/") ? String(config.baseURL.dropLast()) : config.baseURL
        let endpoint = base.hasSuffix("/v1") ? "\(base)/models" : "\(base)/v1/models"
        guard let url = URL(string: endpoint) else {
            return .failure(NSError(domain: "GeminiShooterResolver", code: -2, userInfo: [
                NSLocalizedDescriptionKey: "无效的 Base URL"
            ]))
        }
        var request = URLRequest(url: url, timeoutInterval: config.timeoutSeconds)
        request.httpMethod = "GET"
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResp = response as? HTTPURLResponse else {
                return .failure(NSError(domain: "GeminiShooterResolver", code: -3, userInfo: [
                    NSLocalizedDescriptionKey: "未收到有效 HTTP 响应"
                ]))
            }
            guard (200...299).contains(httpResp.statusCode) else {
                let errBody = String(data: data, encoding: .utf8) ?? ""
                return .failure(NSError(domain: "GeminiShooterResolver", code: httpResp.statusCode, userInfo: [
                    NSLocalizedDescriptionKey: "HTTP \(httpResp.statusCode): \(errBody.prefix(240))"
                ]))
            }
            struct OpenAIModelsResp: Decodable {
                struct Item: Decodable { let id: String }
                let data: [Item]?
            }
            let decoded = try? JSONDecoder().decode(OpenAIModelsResp.self, from: data)
            let ids = (decoded?.data ?? []).map(\.id)
            return .success(ids)
        } catch {
            return .failure(error)
        }
    }

    private static func callOpenAICompatibleAPI(
        imagesJPEG: [Data],
        prompt: String,
        config: GeminiShooterConfig
    ) async throws -> String {
        let base = config.baseURL.hasSuffix("/") ? String(config.baseURL.dropLast()) : config.baseURL
        let endpoint = base.hasSuffix("/v1") ? "\(base)/chat/completions" : "\(base)/v1/chat/completions"
        guard let url = URL(string: endpoint) else {
            throw NSError(domain: "GeminiShooterResolver", code: -2, userInfo: [
                NSLocalizedDescriptionKey: "无效的 Base URL"
            ])
        }

        let userContent: Any
        if !imagesJPEG.isEmpty {
            var contentItems: [[String: Any]] = [["type": "text", "text": prompt]]
            for imageJPEG in imagesJPEG {
                let dataURI = "data:image/jpeg;base64,\(imageJPEG.base64EncodedString())"
                contentItems.append(["type": "image_url", "image_url": ["url": dataURI, "detail": "high"]])
            }
            userContent = contentItems
        } else {
            userContent = prompt
        }

        let body: [String: Any] = [
            "model": config.model,
            "temperature": 0.1,
            "messages": [
                ["role": "user", "content": userContent]
            ]
        ]

        var request = URLRequest(url: url, timeoutInterval: config.timeoutSeconds)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        var data = Data()
        var response: URLResponse?
        for attempt in 0..<3 {
            let result = try await URLSession.shared.data(for: request)
            data = result.0
            response = result.1
            if let http = response as? HTTPURLResponse,
               (http.statusCode == 429 || http.statusCode == 503),
               attempt < 2 {
                try? await Task.sleep(nanoseconds: UInt64(1_000_000_000 * (attempt + 1)))
                continue
            }
            break
        }

        guard let httpResp = response as? HTTPURLResponse else {
            throw NSError(domain: "GeminiShooterResolver", code: -3, userInfo: [
                NSLocalizedDescriptionKey: "未收到有效 HTTP 响应"
            ])
        }
        guard (200...299).contains(httpResp.statusCode) else {
            let errBody = String(data: data, encoding: .utf8) ?? ""
            throw NSError(domain: "GeminiShooterResolver", code: httpResp.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "HTTP \(httpResp.statusCode): \(errBody.prefix(260))"
            ])
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let text = message["content"] as? String else {
            throw NSError(domain: "GeminiShooterResolver", code: -4, userInfo: [
                NSLocalizedDescriptionKey: "OpenAI 兼容接口返回结构异常"
            ])
        }
        if let usage = json["usage"] as? [String: Any] {
            let pt = usage["prompt_tokens"] as? Int ?? 0
            let ct = usage["completion_tokens"] as? Int ?? 0
            let tt = usage["total_tokens"] as? Int ?? (pt + ct)
            print("📊 [AIUsage] model=\(config.model) prompt=\(pt) output=\(ct) total=\(tt)")
        }
        return text
    }

    // MARK: - Set-of-Mark 高清逐帧绘制（1280x720）

    private static func renderHighResAnnotatedFrames(
        asset: AVAsset,
        records: [FrameOverlayRecord],
        trackToBoxId: [Int: Int]
    ) -> [Data] {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)

        let frameW = 1280
        let frameH = 720
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        let palette: [(CGFloat, CGFloat, CGFloat)] = [
            (1.0, 0.45, 0.15),
            (0.20, 0.85, 0.45),
            (0.95, 0.80, 0.15),
            (0.85, 0.35, 0.95),
            (0.30, 0.70, 1.0),
            (1.0, 0.30, 0.45)
        ]

        var results: [Data] = []
        for rec in records.prefix(12) {
            let cmTime = CMTime(seconds: rec.timestamp, preferredTimescale: 600)
            guard let cgFrame = try? generator.copyCGImage(at: cmTime, actualTime: nil),
                  let ctx = CGContext(
                      data: nil,
                      width: frameW,
                      height: frameH,
                      bitsPerComponent: 8,
                      bytesPerRow: frameW * 4,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { continue }

            let fullRect = CGRect(x: 0, y: 0, width: frameW, height: frameH)
            ctx.draw(cgFrame, in: fullRect)

            // 绘制人物编号框
            for person in rec.persons {
                guard let boxId = trackToBoxId[person.trackId] else { continue }
                let norm = person.box
                let rx = norm.minX * CGFloat(frameW)
                let rw = norm.width * CGFloat(frameW)
                let rh = norm.height * CGFloat(frameH)
                let ry = (1.0 - norm.maxY) * CGFloat(frameH)
                let boxRect = CGRect(x: rx, y: ry, width: rw, height: rh)

                let rgb = palette[(boxId - 1) % palette.count]
                let strokeColor = CGColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 0.95)
                ctx.setStrokeColor(strokeColor)
                ctx.setLineWidth(2.5)
                ctx.stroke(boxRect)

                let badgeRect = CGRect(x: rx, y: min(CGFloat(frameH) - 22, ry + rh), width: 28, height: 20)
                ctx.setFillColor(strokeColor)
                ctx.fill(badgeRect)
                drawLabel("\(boxId)", in: badgeRect, ctx: ctx, textColor: .black)
            }

            // 绘制篮球高亮框
            if let ball = rec.ballBox {
                let bx = ball.minX * CGFloat(frameW)
                let bw = max(14, ball.width * CGFloat(frameW))
                let bh = max(14, ball.height * CGFloat(frameH))
                let by = (1.0 - ball.maxY) * CGFloat(frameH)
                ctx.setStrokeColor(CGColor(red: 0.0, green: 0.95, blue: 1.0, alpha: 1.0))
                ctx.setLineWidth(3.0)
                ctx.stroke(CGRect(x: bx, y: by, width: bw, height: bh))
            }

            // 左上角时间戳标签
            let tsRect = CGRect(x: 12, y: CGFloat(frameH) - 36, width: 92, height: 24)
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.78))
            ctx.fill(tsRect)
            drawLabel(String(format: "t=%.1fs", rec.timestamp), in: tsRect, ctx: ctx, textColor: .white)

            guard let outImage = ctx.makeImage() else { continue }
            let outData = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(outData, UTType.jpeg.identifier as CFString, 1, nil) else {
                continue
            }
            CGImageDestinationAddImage(dest, outImage, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            if CGImageDestinationFinalize(dest) {
                results.append(outData as Data)
            }
        }
        return results
    }

    private static func drawLabel(_ text: String, in rect: CGRect, ctx: CGContext, textColor: PlatformColor) {
        #if os(macOS)
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .bold),
            .foregroundColor: textColor
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let size = str.size()
        let pt = CGPoint(
            x: rect.minX + (rect.width - size.width) * 0.5,
            y: rect.minY + (rect.height - size.height) * 0.5
        )
        str.draw(at: pt)
        NSGraphicsContext.restoreGraphicsState()
        #else
        UIGraphicsPushContext(ctx)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedSystemFont(ofSize: 11, weight: .bold),
            .foregroundColor: textColor
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let size = str.size()
        let pt = CGPoint(
            x: rect.minX + (rect.width - size.width) * 0.5,
            y: rect.minY + (rect.height - size.height) * 0.5
        )
        ctx.saveGState()
        ctx.translateBy(x: 0, y: rect.minY * 2 + rect.height)
        ctx.scaleBy(x: 1, y: -1)
        str.draw(at: pt)
        ctx.restoreGState()
        UIGraphicsPopContext()
        #endif
    }

    #if os(macOS)
    private typealias PlatformColor = NSColor
    #else
    private typealias PlatformColor = UIColor
    #endif
}
