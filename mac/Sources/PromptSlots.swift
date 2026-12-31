import Foundation

struct KnowledgeSlot: Codable, Equatable {
    let id: String
    let name: String
    let text: String
    var enabled = false

    static let examples = [
        KnowledgeSlot(id: "accessibility", name: "界面无障碍", text: "界面里的状态变化若只用颜色区分，部分用户会错过。可以用文字、形状或辅助功能标签传达同一信息。"),
        KnowledgeSlot(id: "metrics", name: "数据口径", text: "比较比例时，观察周期、分母和去重方式会改变读数。缺失数据不等于零。"),
    ]

    static func imported(from file: URL) throws -> KnowledgeSlot {
        let text = try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains("\0") else { throw CocoaError(.fileReadCorruptFile) }
        return KnowledgeSlot(id: UUID().uuidString, name: file.lastPathComponent, text: text)
    }
}

// Both the menu and the submission path use this projection, including legacy or hand-edited settings.
struct PromptSlots {
    let methods: [PromptEditor.Method]
    private(set) var disabled: Set<String>
    var knowledge: [KnowledgeSlot]

    init(methods: [PromptEditor.Method], settings: PromptSettings) {
        self.methods = methods
        disabled = Set(settings.disabled)
        knowledge = settings.knowledge ?? KnowledgeSlot.examples
        if let first = methods.first, methods.allSatisfy({ disabled.contains($0.id) }) {
            disabled.remove(first.id)
        }
    }

    var active: [PromptEditor.Method] { methods.filter { !disabled.contains($0.id) } }
    var notes: [KnowledgeSlot] { knowledge.filter(\.enabled) }
    func canToggle(_ id: String) -> Bool { disabled.contains(id) || active.count > 1 }

    mutating func toggleMethod(_ id: String) {
        guard methods.contains(where: { $0.id == id }), canToggle(id) else { return }
        if !disabled.insert(id).inserted { disabled.remove(id) }
    }

    func applying(to config: PromptSettings) -> PromptSettings {
        var next = config
        next.disabled = disabled.sorted()
        next.knowledge = knowledge
        return next
    }

    var summary: String {
        let selected = active.map(\.name) + notes.map(\.name)
        return selected.joined(separator: " · ")
    }
}
