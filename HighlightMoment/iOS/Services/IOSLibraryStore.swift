#if os(iOS)
//
//  IOSLibraryStore.swift
//  HighlightMoment
//
//  iOS V1 精彩库持久化存储、按场次隔离的撤销栈与球员分组状态管理
//

import Foundation
import SwiftUI
import VideoAnalysisSDK

@MainActor
final class IOSLibraryStore: ObservableObject {
    static let shared = IOSLibraryStore()

    @Published private(set) var clips: [IOSClipItem] = []
    @Published private(set) var sessions: [IOSSessionAggregate] = []
    @Published private(set) var groupingMetas: [String: SessionGroupingMeta] = [:]
    @Published private(set) var runningGrouping: [String: (done: Int, total: Int)] = [:]
    @Published private(set) var queuedGrouping: Set<String> = []
    @Published private(set) var failedGroupingMessages: [String: String] = [:]
    @Published private(set) var undoRevision: Int = 0

    private let libraryFileURL: URL
    private let groupingStore: SessionGroupingStore
    private var undoStacksBySession: [String: ReviewUndoStack] = [:]
    private var undoCountsBySession: [String: Int] = [:]
    private let maxUndoDepth = 50

    init(
        libraryFileURL: URL? = nil,
        groupingFileURL: URL? = nil
    ) {
        let root = IOSAppPaths.appSupportRoot
        self.libraryFileURL = libraryFileURL ?? root.appendingPathComponent("library.json")
        self.groupingStore = SessionGroupingStore(
            fileURL: groupingFileURL ?? root.appendingPathComponent("grouping_meta.json")
        )
        reload()
    }

    // MARK: - Load & Persist

    func reload() {
        groupingMetas = groupingStore.load()

        if let data = try? Data(contentsOf: libraryFileURL) {
            let decoder = JSONDecoder()
            if let envelope = try? decoder.decode(IOSLibraryPersistenceModel.self, from: data) {
                clips = envelope.clips
            } else if let legacyArray = try? decoder.decode([IOSClipItem].self, from: data) {
                clips = legacyArray
            } else {
                clips = []
            }
        } else {
            clips = []
        }

        rebuildSessions()
    }

    private func persistLibrary() {
        let dir = libraryFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let envelope = IOSLibraryPersistenceModel(version: 1, clips: clips)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(envelope) else { return }
        try? data.write(to: libraryFileURL, options: .atomic)
    }

    private func persistGroupingMetas() {
        let dir = groupingStore.fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        groupingStore.save(groupingMetas)
    }

    // MARK: - Ingestion

    func ingestAnalyzedClips(sessionName: String, payloads: [IOSAnalyzedClipPayload]) {
        let trimmedSession = sessionName.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedSession = trimmedSession.isEmpty ? "Session" : trimmedSession
        guard !payloads.isEmpty else { return }

        var existingByID: [UUID: Int] = [:]
        var existingByPath: [String: Int] = [:]
        for (idx, clip) in clips.enumerated() {
            existingByID[clip.id] = idx
            existingByPath[clip.relativeVideoPath] = idx
        }

        var nextFallbackNumber = (clips.filter { $0.sessionName == resolvedSession }.map(\.clipNumber).max() ?? 0) + 1

        for payload in payloads {
            let initialStatus: ClipSelectionStatus = payload.verdict == .ambiguous ? .pending : .keep
            let resolvedDate: Date = payload.timestamp > 1_000_000_000
                ? Date(timeIntervalSince1970: payload.timestamp)
                : Date()
            let clipNumber = payload.clipNumber > 0 ? payload.clipNumber : nextFallbackNumber
            if payload.clipNumber <= 0 { nextFallbackNumber += 1 }

            if let matchIdx = existingByID[payload.id] ?? existingByPath[payload.relativeVideoPath] {
                var updated = clips[matchIdx]
                updated.sessionName = resolvedSession
                updated.relativeVideoPath = payload.relativeVideoPath
                updated.clipNumber = clipNumber
                updated.duration = payload.duration
                updated.timestamp = payload.timestamp
                updated.goalTimestamp = payload.goalTimestamp
                updated.leadTime = payload.leadTime
                updated.trailTime = payload.trailTime
                updated.rotate180 = payload.rotate180
                updated.rimBox = payload.rimBox
                updated.sourceVideoRelativePath = payload.sourceVideoRelativePath
                updated.verdict = payload.verdict
                clips[matchIdx] = updated
            } else {
                let item = IOSClipItem(
                    id: payload.id,
                    sessionName: resolvedSession,
                    relativeVideoPath: payload.relativeVideoPath,
                    clipNumber: clipNumber,
                    duration: payload.duration,
                    timestamp: payload.timestamp,
                    goalTimestamp: payload.goalTimestamp,
                    leadTime: payload.leadTime,
                    trailTime: payload.trailTime,
                    rotate180: payload.rotate180,
                    rimBox: payload.rimBox,
                    sourceVideoRelativePath: payload.sourceVideoRelativePath,
                    selectionStatus: initialStatus,
                    selectionStatusBeforeExclusion: nil,
                    verdict: payload.verdict,
                    createdAt: resolvedDate
                )
                clips.append(item)
                let newIndex = clips.count - 1
                existingByID[item.id] = newIndex
                existingByPath[item.relativeVideoPath] = newIndex
            }
        }

        sortClips()
        persistLibrary()
        rebuildSessions()
    }

    // MARK: - Queries

    func clips(
        inSession sessionName: String,
        filter: IOSClipFilter = .all,
        playerGroupId: String? = nil
    ) -> [IOSClipItem] {
        clips
            .filter { clip in
                guard clip.sessionName == sessionName else { return false }
                switch filter {
                case .all:
                    break
                case .keep:
                    guard clip.selectionStatus == .keep else { return false }
                case .pending:
                    guard clip.selectionStatus == .pending else { return false }
                case .excluded:
                    guard clip.selectionStatus == .excluded else { return false }
                }
                if let playerGroupId {
                    guard clip.playerGroupId == playerGroupId else { return false }
                }
                return true
            }
            .sorted(by: Self.stableClipOrder)
    }

    func players(inSession sessionName: String) -> [IOSPlayerGroup] {
        let sessionClips = clips.filter { $0.sessionName == sessionName }
        let meta = groupingMetas[sessionName] ?? SessionGroupingMeta()
        let manualMap = Dictionary(uniqueKeysWithValues: meta.manualGroups.map { ($0.groupId, $0) })

        var clipsByGroup: [String: [IOSClipItem]] = [:]
        for clip in sessionClips {
            if let gid = clip.playerGroupId, !gid.isEmpty {
                clipsByGroup[gid, default: []].append(clip)
            }
        }

        let allGroupIds = Set(clipsByGroup.keys).union(manualMap.keys)
        return allGroupIds.map { gid in
            let groupClips = clipsByGroup[gid] ?? []
            let manual = manualMap[gid]
            let displayName = manual?.displayName
                ?? groupClips.compactMap(\.displayPlayerName).first
                ?? gid
            let avatarRelative = manual?.avatarPath
                ?? groupClips.compactMap(\.playerAvatarRelativePath).first
            let slot = manual?.slot ?? meta.slots[gid]
            let needsReviewCount = groupClips.filter(\.playerNeedsReview).count

            return IOSPlayerGroup(
                groupId: gid,
                displayName: displayName,
                avatarRelativePath: avatarRelative,
                slot: slot,
                isManual: manual != nil,
                clipCount: groupClips.count,
                needsReviewCount: needsReviewCount
            )
        }
        .sorted { lhs, rhs in
            switch (lhs.slot, rhs.slot) {
            case let (l?, r?) where l != r:
                return l < r
            case (.some, nil):
                return true
            case (nil, .some):
                return false
            default:
                return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
            }
        }
    }

    // MARK: - Selection Status & Scoped Undo

    func setSelectionStatus(
        _ status: ClipSelectionStatus,
        for clipId: UUID,
        inSession sessionName: String
    ) {
        guard let idx = clips.firstIndex(where: { $0.id == clipId && (sessionName.isEmpty || $0.sessionName == sessionName) }) else {
            return
        }
        let current = clips[idx]
        guard current.selectionStatus != status else { return }

        let effectiveSession = current.sessionName
        let previousStatus = current.selectionStatus
        let previousBeforeExclusion = current.selectionStatusBeforeExclusion

        let nextBeforeExclusion: ClipSelectionStatus?
        if status == .excluded {
            nextBeforeExclusion = previousStatus == .excluded ? previousBeforeExclusion : previousStatus
        } else {
            nextBeforeExclusion = nil
        }

        pushUndoAction(
            .selection(
                clipId: current.id,
                from: previousStatus,
                to: status,
                beforeExclusion: previousBeforeExclusion
            ),
            forSession: effectiveSession
        )

        clips[idx].selectionStatus = status
        clips[idx].selectionStatusBeforeExclusion = nextBeforeExclusion
        persistLibrary()
        rebuildSessions()
    }

    func canUndo(inSession sessionName: String) -> Bool {
        (undoCountsBySession[sessionName] ?? 0) > 0
    }

    @discardableResult
    func undo(inSession sessionName: String) -> UUID? {
        guard let action = popUndoAction(forSession: sessionName) else {
            return nil
        }

        var restoredClipId: UUID?

        switch action {
        case .selection(let clipId, let from, _, let beforeExclusion):
            if let idx = clips.firstIndex(where: { $0.id == clipId && $0.sessionName == sessionName }) {
                clips[idx].selectionStatus = from
                clips[idx].selectionStatusBeforeExclusion = beforeExclusion
                restoredClipId = clipId
            }

        case .assignment(let before):
            applyAssignmentSnapshot(before, inSession: sessionName)
            restoredClipId = before.clipId

        case .batchAssignment(let beforeList):
            for snap in beforeList {
                applyAssignmentSnapshot(snap, inSession: sessionName)
            }
            restoredClipId = beforeList.first?.clipId

        case .merge(let actionSession, let snapshot, let removedManualGroups, let previousSlots):
            guard actionSession == sessionName else { break }
            var meta = groupingMetas[sessionName] ?? SessionGroupingMeta()
            meta.slots = previousSlots
            meta.nextSlot = max(0, (previousSlots.values.max() ?? -1) + 1)
            for group in removedManualGroups where !meta.manualGroups.contains(where: { $0.groupId == group.groupId }) {
                meta.manualGroups.append(group)
            }
            groupingMetas[sessionName] = meta
            for snap in snapshot {
                applyAssignmentSnapshot(snap, inSession: sessionName, updateMetaSlots: false)
            }
            restoredClipId = snapshot.first?.clipId

        case .addPlayer(let actionSession, let groupId, let previousAssignment):
            guard actionSession == sessionName else { break }
            var meta = groupingMetas[sessionName] ?? SessionGroupingMeta()
            meta.removeManualGroup(groupId)
            groupingMetas[sessionName] = meta
            if let prev = previousAssignment {
                applyAssignmentSnapshot(prev, inSession: sessionName)
                restoredClipId = prev.clipId
            }

        case .deletePlayer(let actionSession, let group, let before):
            guard actionSession == sessionName else { break }
            if let group {
                restoreManualGroup(group, inSession: sessionName)
            }
            for snap in before {
                applyAssignmentSnapshot(snap, inSession: sessionName)
            }
            restoredClipId = before.first?.clipId
        }

        pruneEmptyAutoSlots(inSession: sessionName)
        persistLibrary()
        persistGroupingMetas()
        rebuildSessions()
        return restoredClipId
    }

    // MARK: - Player Assignment, Merge & Manual Players

    func assignPlayer(
        groupId: String?,
        name: String?,
        source: PlayerAssignmentSource = .manual,
        toClipId clipId: UUID
    ) {
        guard let idx = clips.firstIndex(where: { $0.id == clipId }) else { return }
        let current = clips[idx]
        let session = current.sessionName
        var meta = groupingMetas[session] ?? SessionGroupingMeta()

        let snapshot = makeSnapshot(for: current, meta: meta)
        pushUndoAction(.assignment(before: snapshot), forSession: session)

        let effectiveSource: PlayerAssignmentSource = groupId == nil ? .auto : source
        let resolvedName: String?
        let resolvedAvatar: String?

        if let groupId {
            let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let trimmedName, !trimmedName.isEmpty {
                resolvedName = trimmedName
            } else if let manualName = meta.manualGroups.first(where: { $0.groupId == groupId })?.displayName {
                resolvedName = manualName
            } else if let existingName = clips.first(where: { $0.sessionName == session && $0.playerGroupId == groupId })?.playerGroupName {
                resolvedName = existingName
            } else {
                resolvedName = groupId
            }

            resolvedAvatar = meta.manualGroups.first(where: { $0.groupId == groupId })?.avatarPath
                ?? clips.first(where: { $0.sessionName == session && $0.playerGroupId == groupId })?.playerAvatarRelativePath
                ?? current.playerAvatarRelativePath

            _ = meta.allocateSlot(for: groupId)
        } else {
            resolvedName = nil
            resolvedAvatar = nil
        }

        clips[idx].playerGroupId = groupId
        clips[idx].playerGroupName = resolvedName
        clips[idx].playerNeedsReview = false
        clips[idx].playerAvatarRelativePath = resolvedAvatar
        clips[idx].playerAssignmentSource = effectiveSource

        groupingMetas[session] = meta
        pruneEmptyAutoSlots(inSession: session)
        persistLibrary()
        persistGroupingMetas()
        rebuildSessions()
    }

    func confirmPlayer(forClipId clipId: UUID) {
        guard let clip = clips.first(where: { $0.id == clipId }) else { return }
        assignPlayer(
            groupId: clip.playerGroupId,
            name: clip.displayPlayerName,
            source: .manual,
            toClipId: clipId
        )
    }

    func mergePlayers(
        sourceGroupId: String,
        targetGroupId: String,
        inSession sessionName: String
    ) {
        guard sourceGroupId != targetGroupId else { return }
        var meta = groupingMetas[sessionName] ?? SessionGroupingMeta()
        let previousSlots = meta.slots

        let targetManual = meta.manualGroups.first(where: { $0.groupId == targetGroupId })
        let targetName = targetManual?.displayName
            ?? clips.first(where: { $0.sessionName == sessionName && $0.playerGroupId == targetGroupId })?.displayPlayerName
            ?? targetGroupId
        let targetAvatar = targetManual?.avatarPath
            ?? clips.first(where: { $0.sessionName == sessionName && $0.playerGroupId == targetGroupId })?.playerAvatarRelativePath

        var snapshots: [AssignmentSnapshot] = []
        var didModify = false

        for idx in clips.indices {
            let clip = clips[idx]
            guard clip.sessionName == sessionName else { continue }
            guard let gid = clip.playerGroupId, gid == sourceGroupId || gid == targetGroupId else { continue }

            snapshots.append(makeSnapshot(for: clip, meta: meta))

            clips[idx].playerGroupId = targetGroupId
            clips[idx].playerGroupName = targetName
            clips[idx].playerNeedsReview = false
            clips[idx].playerAvatarRelativePath = targetAvatar ?? clip.playerAvatarRelativePath
            clips[idx].playerAssignmentSource = .manual
            didModify = true
        }

        let removedManualGroups = meta.manualGroups.filter { $0.groupId == sourceGroupId }
        guard didModify || !removedManualGroups.isEmpty else { return }

        meta.removeManualGroup(sourceGroupId)
        _ = meta.allocateSlot(for: targetGroupId)
        groupingMetas[sessionName] = meta

        pushUndoAction(
            .merge(
                session: sessionName,
                snapshot: snapshots,
                removedManualGroups: removedManualGroups,
                previousSlots: previousSlots
            ),
            forSession: sessionName
        )

        persistLibrary()
        persistGroupingMetas()
        rebuildSessions()
    }

    func renamePlayer(
        groupId: String,
        newName: String,
        inSession sessionName: String
    ) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        var changedClips = false
        for idx in clips.indices where clips[idx].sessionName == sessionName && clips[idx].playerGroupId == groupId {
            clips[idx].playerGroupName = trimmed
            clips[idx].playerAssignmentSource = .manual
            changedClips = true
        }

        var changedMeta = false
        var meta = groupingMetas[sessionName] ?? SessionGroupingMeta()
        if let mIdx = meta.manualGroups.firstIndex(where: { $0.groupId == groupId }) {
            if meta.manualGroups[mIdx].displayName != trimmed {
                meta.manualGroups[mIdx].displayName = trimmed
                groupingMetas[sessionName] = meta
                changedMeta = true
            }
        }

        if changedClips { persistLibrary() }
        if changedMeta { persistGroupingMetas() }
        if changedClips || changedMeta { rebuildSessions() }
    }

    func deletePlayerGroup(
        groupId: String,
        inSession sessionName: String
    ) {
        var meta = groupingMetas[sessionName] ?? SessionGroupingMeta()
        let manualGroup = meta.manualGroups.first(where: { $0.groupId == groupId })

        var snapshots: [AssignmentSnapshot] = []
        for idx in clips.indices where clips[idx].sessionName == sessionName && clips[idx].playerGroupId == groupId {
            snapshots.append(makeSnapshot(for: clips[idx], meta: meta))
            clips[idx].playerGroupId = nil
            clips[idx].playerGroupName = nil
            clips[idx].playerNeedsReview = true
            clips[idx].playerAssignmentSource = .auto
        }

        guard manualGroup != nil || !snapshots.isEmpty else { return }

        meta.removeManualGroup(groupId)
        groupingMetas[sessionName] = meta

        pushUndoAction(
            .deletePlayer(session: sessionName, group: manualGroup, before: snapshots),
            forSession: sessionName
        )

        persistLibrary()
        persistGroupingMetas()
        rebuildSessions()
    }

    @discardableResult
    func addManualPlayer(
        name: String,
        inSession sessionName: String,
        assignToClipId clipId: UUID? = nil,
        avatarData: Data? = nil
    ) -> IOSPlayerGroup? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let validation = ManualPlayerDraft.validate(name: trimmed, existing: [])
        if case .failure = validation {
            return nil
        }

        var meta = groupingMetas[sessionName] ?? SessionGroupingMeta()
        let groupId = "manual-\(UUID().uuidString)"
        let slot = meta.allocateSlot(for: groupId)

        var avatarRelativePath: String?
        if let avatarData, !avatarData.isEmpty {
            avatarRelativePath = saveAvatarData(avatarData, sessionName: sessionName, fileKey: groupId)
        }

        let manualGroup = ManualPlayerGroup(
            groupId: groupId,
            displayName: trimmed,
            avatarPath: avatarRelativePath,
            slot: slot
        )
        meta.manualGroups.append(manualGroup)

        var previousAssignment: AssignmentSnapshot?
        if let clipId, let idx = clips.firstIndex(where: { $0.id == clipId && $0.sessionName == sessionName }) {
            let current = clips[idx]
            previousAssignment = makeSnapshot(for: current, meta: meta)
            clips[idx].playerGroupId = groupId
            clips[idx].playerGroupName = trimmed
            clips[idx].playerNeedsReview = false
            clips[idx].playerAvatarRelativePath = avatarRelativePath ?? current.playerAvatarRelativePath
            clips[idx].playerAssignmentSource = .manual
        }

        groupingMetas[sessionName] = meta
        pushUndoAction(
            .addPlayer(session: sessionName, groupId: groupId, previousAssignment: previousAssignment),
            forSession: sessionName
        )

        persistLibrary()
        persistGroupingMetas()
        rebuildSessions()

        let assignedCount = clips.filter { $0.sessionName == sessionName && $0.playerGroupId == groupId }.count
        return IOSPlayerGroup(
            groupId: groupId,
            displayName: trimmed,
            avatarRelativePath: avatarRelativePath,
            slot: slot,
            isManual: true,
            clipCount: assignedCount,
            needsReviewCount: 0
        )
    }

    // MARK: - Session Management

    func deleteSession(_ sessionName: String) {
        let removedClips = clips.filter { $0.sessionName == sessionName }
        clips.removeAll { $0.sessionName == sessionName }

        let clipsRootPath = IOSAppPaths.clipsDirectory.standardizedFileURL.path
        let avatarsRootPath = IOSAppPaths.appSupportRoot.appendingPathComponent("Avatars").standardizedFileURL.path

        for clip in removedClips {
            let clipURL = clip.videoURL.standardizedFileURL
            if clipURL.path.hasPrefix(clipsRootPath) {
                try? FileManager.default.removeItem(at: clipURL)
            }
            if let avatarURL = clip.playerAvatarURL?.standardizedFileURL,
               avatarURL.path.hasPrefix(avatarsRootPath) {
                try? FileManager.default.removeItem(at: avatarURL)
            }
        }

        if let meta = groupingMetas.removeValue(forKey: sessionName) {
            for manual in meta.manualGroups {
                if let rel = manual.avatarPath, !rel.isEmpty {
                    let avatarURL = IOSAppPaths.resolve(relativePath: rel).standardizedFileURL
                    if avatarURL.path.hasPrefix(avatarsRootPath) {
                        try? FileManager.default.removeItem(at: avatarURL)
                    }
                }
            }
        }

        undoStacksBySession.removeValue(forKey: sessionName)
        undoCountsBySession.removeValue(forKey: sessionName)
        runningGrouping.removeValue(forKey: sessionName)
        queuedGrouping.remove(sessionName)
        failedGroupingMessages.removeValue(forKey: sessionName)
        undoRevision &+= 1

        persistLibrary()
        persistGroupingMetas()
        rebuildSessions()
    }

    @discardableResult
    func renameSession(from oldName: String, to newName: String) -> Bool {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != oldName else { return false }
        guard !clips.contains(where: { $0.sessionName == trimmed }) else { return false }
        guard groupingMetas[trimmed] == nil else { return false }

        var changed = false
        for idx in clips.indices where clips[idx].sessionName == oldName {
            clips[idx].sessionName = trimmed
            changed = true
        }

        if let oldMeta = groupingMetas.removeValue(forKey: oldName) {
            groupingMetas[trimmed] = oldMeta
            changed = true
        }
        if let stack = undoStacksBySession.removeValue(forKey: oldName) {
            undoStacksBySession[trimmed] = stack
        }
        if let count = undoCountsBySession.removeValue(forKey: oldName) {
            undoCountsBySession[trimmed] = count
        }
        if let progress = runningGrouping.removeValue(forKey: oldName) {
            runningGrouping[trimmed] = progress
        }
        if queuedGrouping.remove(oldName) != nil {
            queuedGrouping.insert(trimmed)
        }
        if let failed = failedGroupingMessages.removeValue(forKey: oldName) {
            failedGroupingMessages[trimmed] = failed
        }

        guard changed else { return false }
        persistLibrary()
        persistGroupingMetas()
        rebuildSessions()
        return true
    }

    // MARK: - Grouping Lifecycle Hooks (Used by IOSPlayerGroupingService)

    func markGroupingQueued(sessionName: String) {
        failedGroupingMessages.removeValue(forKey: sessionName)
        queuedGrouping.insert(sessionName)
        rebuildSessions()
    }

    func updateGroupingProgress(sessionName: String, done: Int, total: Int) {
        queuedGrouping.remove(sessionName)
        failedGroupingMessages.removeValue(forKey: sessionName)
        runningGrouping[sessionName] = (done: done, total: total)
        rebuildSessions()
    }

    func markGroupingFailed(sessionName: String, message: String) {
        queuedGrouping.remove(sessionName)
        runningGrouping.removeValue(forKey: sessionName)
        failedGroupingMessages[sessionName] = message
        rebuildSessions()
    }

    func applyGroupingResult(
        _ result: ShooterGroupingResult,
        forSession sessionName: String,
        replaceManual: Bool,
        avatarRelativePathsByClipId: [UUID: String]
    ) {
        queuedGrouping.remove(sessionName)
        runningGrouping.removeValue(forKey: sessionName)
        failedGroupingMessages.removeValue(forKey: sessionName)

        var meta = groupingMetas[sessionName] ?? SessionGroupingMeta()
        let sessionClips = clips.filter { $0.sessionName == sessionName }

        // 记录旧分组对应的片段集合，用于槽位继承
        var oldClipSets: [String: Set<UUID>] = [:]
        var oldDisplayNames: [String: String] = [:]
        for clip in sessionClips {
            if let gid = clip.playerGroupId {
                oldClipSets[gid, default: []].insert(clip.id)
                if let name = clip.playerGroupName {
                    oldDisplayNames[gid] = name
                }
            }
        }

        var resultByClipId: [UUID: ShooterGroupingItemResult] = [:]
        var newClipSets: [String: Set<UUID>] = [:]
        for item in result.items {
            guard let uuid = UUID(uuidString: item.clipId) else { continue }
            resultByClipId[uuid] = item
            if let gid = item.groupId {
                newClipSets[gid, default: []].insert(uuid)
            }
        }

        let inheritedOldByNew = SlotInheritance.matches(old: oldClipSets, new: newClipSets)
        let manualIds = Set(meta.manualGroups.map(\.groupId))

        // 计算稳定的新 groupId -> slot 映射
        var assignedGroupIds = Set<String>()
        var resolvedSlotByNewGroup: [String: Int] = [:]
        for (newGid, oldGid) in inheritedOldByNew {
            if let oldSlot = meta.slots[oldGid] {
                resolvedSlotByNewGroup[newGid] = oldSlot
            }
        }

        meta.pruneSlots(keeping: manualIds)
        for (newGid, preferredSlot) in resolvedSlotByNewGroup where !meta.slots.values.contains(preferredSlot) {
            meta.slots[newGid] = preferredSlot
            meta.nextSlot = max(meta.nextSlot, preferredSlot + 1)
        }

        // 为未继承到槽位的新分组分配有序槽位
        for newGid in newClipSets.keys.sorted() {
            if meta.slots[newGid] == nil {
                _ = meta.allocateSlot(for: newGid)
            }
            assignedGroupIds.insert(newGid)
        }

        // 按槽位生成稳定展示名（保留继承自旧组的人工命名或默认编号）
        var displayNameByGroupId: [String: String] = [:]
        for newGid in assignedGroupIds {
            if let oldGid = inheritedOldByNew[newGid],
               let oldName = oldDisplayNames[oldGid],
               !oldName.isEmpty {
                displayNameByGroupId[newGid] = oldName
            } else if let slot = meta.slots[newGid] {
                displayNameByGroupId[newGid] = Self.defaultPlayerDisplayName(slot: slot)
            } else {
                displayNameByGroupId[newGid] = newGid
            }
        }

        for idx in clips.indices where clips[idx].sessionName == sessionName {
            let clip = clips[idx]
            guard PlayerGroupingPolicy.shouldApply(
                source: clip.playerAssignmentSource,
                replaceManual: replaceManual
            ) else {
                continue
            }
            guard let item = resultByClipId[clip.id] else { continue }
            let avatarRel = avatarRelativePathsByClipId[clip.id] ?? clip.playerAvatarRelativePath
            if let gid = item.groupId {
                clips[idx].playerGroupId = gid
                clips[idx].playerGroupName = displayNameByGroupId[gid] ?? gid
                clips[idx].playerNeedsReview = item.needsReview
                clips[idx].playerAvatarRelativePath = avatarRel
                clips[idx].playerAssignmentSource = .auto
            } else {
                clips[idx].playerGroupId = nil
                clips[idx].playerGroupName = nil
                clips[idx].playerNeedsReview = true
                clips[idx].playerAvatarRelativePath = avatarRel
                clips[idx].playerAssignmentSource = .auto
            }
        }

        meta.lastGroupedAt = Date()
        groupingMetas[sessionName] = meta
        pruneEmptyAutoSlots(inSession: sessionName)

        persistLibrary()
        persistGroupingMetas()
        rebuildSessions()
    }

    // MARK: - Private Helpers

    private func pushUndoAction(_ action: ReviewAction, forSession session: String) {
        let stack = undoStacksBySession[session] ?? ReviewUndoStack()
        stack.push(action)
        undoStacksBySession[session] = stack
        undoCountsBySession[session] = min(maxUndoDepth, (undoCountsBySession[session] ?? 0) + 1)
        undoRevision &+= 1
    }

    private func popUndoAction(forSession session: String) -> ReviewAction? {
        guard let stack = undoStacksBySession[session],
              let action = stack.undo() else {
            undoCountsBySession[session] = 0
            return nil
        }
        undoCountsBySession[session] = max(0, (undoCountsBySession[session] ?? 1) - 1)
        undoRevision &+= 1
        return action
    }

    private func makeSnapshot(for clip: IOSClipItem, meta: SessionGroupingMeta) -> AssignmentSnapshot {
        AssignmentSnapshot(
            clipId: clip.id,
            groupId: clip.playerGroupId,
            groupName: clip.playerGroupName,
            avatarPath: clip.playerAvatarRelativePath,
            needsReview: clip.playerNeedsReview,
            slot: clip.playerGroupId.flatMap { meta.slots[$0] },
            source: clip.playerAssignmentSource
        )
    }

    private func applyAssignmentSnapshot(
        _ snapshot: AssignmentSnapshot,
        inSession session: String,
        updateMetaSlots: Bool = true
    ) {
        guard let idx = clips.firstIndex(where: { $0.id == snapshot.clipId && $0.sessionName == session }) else {
            return
        }
        clips[idx].playerGroupId = snapshot.groupId
        clips[idx].playerGroupName = snapshot.groupName
        clips[idx].playerNeedsReview = snapshot.needsReview
        clips[idx].playerAvatarRelativePath = snapshot.avatarPath
        clips[idx].playerAssignmentSource = snapshot.source

        if updateMetaSlots, let gid = snapshot.groupId, let slot = snapshot.slot {
            var meta = groupingMetas[session] ?? SessionGroupingMeta()
            meta.slots[gid] = slot
            meta.nextSlot = max(meta.nextSlot, slot + 1)
            groupingMetas[session] = meta
        }
    }

    private func restoreManualGroup(_ group: ManualPlayerGroup, inSession session: String) {
        var meta = groupingMetas[session] ?? SessionGroupingMeta()
        var restored = group
        if let existing = meta.slots[group.groupId] {
            restored.slot = existing
        } else if let requested = group.slot {
            if (0...9).contains(requested), !meta.slots.values.contains(requested) {
                meta.slots[group.groupId] = requested
                meta.nextSlot = max(meta.nextSlot, requested + 1)
                restored.slot = requested
            } else {
                restored.slot = meta.allocateSlot(for: group.groupId)
            }
        }
        if !meta.manualGroups.contains(where: { $0.groupId == group.groupId }) {
            meta.manualGroups.append(restored)
        }
        groupingMetas[session] = meta
    }

    private func pruneEmptyAutoSlots(inSession session: String) {
        guard var meta = groupingMetas[session] else { return }
        let manualIds = Set(meta.manualGroups.map(\.groupId))
        let usedIds = Set(clips.lazy.filter { $0.sessionName == session }.compactMap(\.playerGroupId))
        let activeIds = manualIds.union(usedIds)
        let staleCount = meta.slots.keys.filter { !activeIds.contains($0) }.count
        guard staleCount > 0 else { return }
        meta.pruneSlots(keeping: activeIds)
        groupingMetas[session] = meta
    }

    private func saveAvatarData(_ data: Data, sessionName: String, fileKey: String) -> String? {
        let safeSession = Self.sanitizePathComponent(sessionName)
        let safeFile = Self.sanitizePathComponent(fileKey)
        let dir = IOSAppPaths.appSupportRoot
            .appendingPathComponent("Avatars", isDirectory: true)
            .appendingPathComponent(safeSession, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileURL = dir.appendingPathComponent("\(safeFile).jpg")
        do {
            try data.write(to: fileURL, options: .atomic)
            return IOSAppPaths.relativePath(for: fileURL)
        } catch {
            return nil
        }
    }

    private func rebuildSessions() {
        let grouped = Dictionary(grouping: clips, by: \.sessionName)
        let allSessionNames = Set(grouped.keys).union(groupingMetas.keys)

        sessions = allSessionNames.compactMap { sessionName in
            let sessionClips = (grouped[sessionName] ?? []).sorted(by: Self.stableClipOrder)
            let meta = groupingMetas[sessionName] ?? SessionGroupingMeta()
            // 仅当既有片段或已有手动分组/运行任务时展示场次
            guard !sessionClips.isEmpty
                    || !meta.manualGroups.isEmpty
                    || runningGrouping[sessionName] != nil
                    || queuedGrouping.contains(sessionName) else {
                return nil
            }

            let derivedGroups = Set(sessionClips.compactMap(\.playerGroupId))
            let manualGroups = meta.manualGroups.map(\.groupId)
            let allGroupIds = derivedGroups.union(manualGroups)
            let reviewGroupIds = Set(sessionClips.filter(\.playerNeedsReview).compactMap(\.playerGroupId))
            let reviewPlayers = allGroupIds.intersection(reviewGroupIds).count

            let state: IOSSessionGroupingState
            if let progress = runningGrouping[sessionName] {
                state = .running(done: progress.done, total: progress.total)
            } else if queuedGrouping.contains(sessionName) {
                state = .queued
            } else if let failed = failedGroupingMessages[sessionName] {
                state = .done(players: allGroupIds.count, reviewPlayers: reviewPlayers, failedMessage: failed)
            } else if meta.lastGroupedAt != nil {
                state = .done(players: allGroupIds.count, reviewPlayers: reviewPlayers, failedMessage: nil)
            } else {
                state = .notStarted(manualCount: meta.manualGroups.count)
            }

            let sessionDate = sessionClips.map(\.createdAt).max() ?? meta.lastGroupedAt ?? Date.distantPast
            let coverURL = sessionClips.first?.videoURL

            var seenAvatarPaths = Set<String>()
            let avatarURLs: [URL] = (
                sessionClips.compactMap(\.playerAvatarRelativePath)
                    + meta.manualGroups.compactMap(\.avatarPath)
            )
            .filter { !$0.isEmpty && seenAvatarPaths.insert($0).inserted }
            .map { IOSAppPaths.resolve(relativePath: $0) }

            return IOSSessionAggregate(
                name: sessionName,
                clipCount: sessionClips.count,
                keepCount: sessionClips.filter { $0.selectionStatus == .keep }.count,
                pendingCount: sessionClips.filter { $0.selectionStatus == .pending }.count,
                excludedCount: sessionClips.filter { $0.selectionStatus == .excluded }.count,
                playerCount: allGroupIds.count,
                reviewPlayerCount: reviewPlayers,
                totalDuration: sessionClips.reduce(0) { $0 + $1.duration },
                sessionDate: sessionDate,
                coverClipURL: coverURL,
                playerAvatarURLs: avatarURLs,
                groupingState: state
            )
        }
        .sorted { lhs, rhs in
            if lhs.sessionDate != rhs.sessionDate {
                return lhs.sessionDate > rhs.sessionDate
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private func sortClips() {
        clips.sort(by: Self.stableClipOrder)
    }

    private static func stableClipOrder(_ lhs: IOSClipItem, _ rhs: IOSClipItem) -> Bool {
        if lhs.clipNumber != rhs.clipNumber {
            return lhs.clipNumber < rhs.clipNumber
        }
        if lhs.goalTimestamp != rhs.goalTimestamp {
            return lhs.goalTimestamp < rhs.goalTimestamp
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    private static func defaultPlayerDisplayName(slot: Int) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        if slot >= 0 && slot < letters.count {
            return "#\(slot + 1) \(letters[slot])"
        }
        return "#\(slot + 1)"
    }

    private static func sanitizePathComponent(_ value: String) -> String {
        let invalid = CharacterSet(charactersIn: "/:*?\"<>|\\")
        let cleaned = value.components(separatedBy: invalid).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !cleaned.allSatisfy({ $0 == "." }) else {
            return "default"
        }
        return String(cleaned.prefix(40))
    }
}
#endif
