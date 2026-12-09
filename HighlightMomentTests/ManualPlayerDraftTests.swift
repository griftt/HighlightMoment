import Testing
@testable import HighlightMoment

struct ManualPlayerDraftTests {
    @Test("空名字被拒绝")
    func rejectsEmpty() {
        guard case .failure(.emptyName) = ManualPlayerDraft.validate(name: "   ", existing: []) else {
            Issue.record("空名字应返回 .emptyName")
            return
        }
    }

    @Test("重名给出提示但允许")
    func warnsDuplicate() {
        guard case .success(.some(.duplicateName)) = ManualPlayerDraft.validate(name: "张三", existing: ["张三"]) else {
            Issue.record("重名应返回 .duplicateName")
            return
        }
    }

    @Test("超过 20 字被拒绝")
    func rejectsTooLong() {
        let name = String(repeating: "球", count: 21)
        guard case .failure(.tooLong) = ManualPlayerDraft.validate(name: name, existing: []) else {
            Issue.record("超过 20 字应返回 .tooLong")
            return
        }
    }

    @Test("合法且不重名返回 success(nil)")
    func acceptsUniqueName() {
        guard case .success(nil) = ManualPlayerDraft.validate(name: "李四", existing: ["张三"]) else {
            Issue.record("合法不重名应返回 .success(nil)")
            return
        }
    }

    @Test("名称两端空白会被裁剪后再比较重名")
    func trimsBeforeComparingExisting() {
        guard case .success(.some(.duplicateName)) = ManualPlayerDraft.validate(name: "  张三  ", existing: ["张三"]) else {
            Issue.record("裁剪后与已有名称相同应返回 .duplicateName")
            return
        }
    }

    @Test("带空白的唯一名称裁剪后允许创建")
    func acceptsPaddedUniqueName() {
        guard case .success(nil) = ManualPlayerDraft.validate(name: "  王五\n", existing: ["张三"]) else {
            Issue.record("裁剪后不重名应返回 .success(nil)")
            return
        }
    }
}
