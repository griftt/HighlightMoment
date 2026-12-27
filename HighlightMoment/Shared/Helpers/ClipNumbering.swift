import Foundation

enum SessionNameResolver {
    static func resolve(sessionOverride: String?, folderName: String) -> String {
        let trimmed = sessionOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, !trimmed.isEmpty { return trimmed }
        return folderName
    }
}

enum ClipNumbering {
    static func numbers(
        for clips: [HighlightClip],
        sourceVideoOrder: [String]
    ) -> [UUID: Int] {
        let orderIndex = Dictionary(
            sourceVideoOrder.enumerated().map { ($0.element, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
        let sorted = clips.sorted { a, b in
            let ao = a.sourceVideoURL.map { orderIndex[$0.path] ?? Int.max } ?? Int.max
            let bo = b.sourceVideoURL.map { orderIndex[$0.path] ?? Int.max } ?? Int.max
            if ao != bo { return ao < bo }
            let ag = a.goalTimestamp ?? .greatestFiniteMagnitude
            let bg = b.goalTimestamp ?? .greatestFiniteMagnitude
            if ag != bg { return ag < bg }
            return a.videoURL.path < b.videoURL.path
        }
        return Dictionary(uniqueKeysWithValues: sorted.enumerated().map { ($0.element.id, $0.offset + 1) })
    }
}
