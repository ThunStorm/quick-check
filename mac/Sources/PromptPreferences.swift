import AppKit

@MainActor
enum PromptPreferences {
    static func show(_ initial: PromptSettings, online: Bool) -> (PromptSettings, Bool)? {
        do { return try OptimizerWindow(initial, online: online).run() } catch {
            NSAlert(error: error).runModal()
            return nil
        }
    }

    static func confirm(_ route: PromptRoute?, settings: PromptSettings) -> Bool {
        let alert = NSAlert()
        if let route, route.isAvailable {
            alert.messageText = "联网优化 · " + route.name
            alert.informativeText = "提交时仅发送原话、改写指导和启用的方法，可能消耗账号额度。"
            if let notes = settings.knowledge?.filter(\.enabled), !notes.isEmpty {
                alert.informativeText += "\n还将发送下列知识全文，请确认不含敏感信息。\n" + notes.map(\.name).joined(separator: "、")
            }
            alert.addButton(withTitle: "继续")
            alert.addButton(withTitle: "取消")
            return alert.runModal() == .alertFirstButtonReturn
        }
        alert.messageText = "暂未连接，仍使用本地模式"
        alert.informativeText = "复制这段话发给你电脑上的 Agent，配置完成后再点联网。"
        alert.addButton(withTitle: "复制配置提示词")
        alert.addButton(withTitle: "关闭")
        if alert.runModal() == .alertFirstButtonReturn {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(PromptSettings.setupText, forType: .string)
        }
        return false
    }

    static func references(_ result: PromptOutput, raw: String, previous: PromptOutput?) -> NSAttributedString {
        let text = NSMutableAttributedString()
        func add(_ value: String, heading: Bool = false, link: URL? = nil) {
            var attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13, weight: heading ? .semibold : .regular),
                .foregroundColor: NSColor.labelColor,
            ]
            if let link { attrs[.link] = link }
            text.append(NSAttributedString(string: value + "\n", attributes: attrs))
        }
        if let status = result.status { add(status + "\n", heading: true) }
        if let selection = result.selection { add("已启用插槽 · " + selection + "\n") }
        if result.refs.isEmpty { add(result.note) }
        for reference in result.refs {
            add(reference.name + " · 项目解读", heading: true)
            add("「" + reference.quote + "」")
            add(reference.why + "\n")
            for source in reference.links {
                add(source.id + " · " + source.title, link: URL(string: source.url))
                add(source.summary + "\n")
            }
        }
        if let previous, result.local == false {
            add("本地对照", heading: true)
            add((previous.question ?? previous.body) + "\n")
        }
        add("原话", heading: true)
        add(raw)
        return text
    }

    static func showText(_ content: NSAttributedString) {
        let alert = NSAlert()
        alert.messageText = "参考与对照"
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 425, height: 310))
        let text = NSTextView(frame: scroll.bounds)
        text.isEditable = false
        text.isSelectable = true
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textStorage?.setAttributedString(content)
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        alert.accessoryView = scroll
        alert.addButton(withTitle: "关闭")
        alert.runModal()
    }
}
