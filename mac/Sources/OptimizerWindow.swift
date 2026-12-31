import AppKit
import UniformTypeIdentifiers

@MainActor
final class OptimizerWindow: NSObject {
    private let window = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 520, height: 608),
        styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
    private let mode = NSSegmentedControl(
        labels: ["本地", "联网"], trackingMode: .selectOne, target: nil, action: nil)
    private let connection = NSPopUpButton()
    private let keys = ["auto", "api", "codex", "cli"]
    private let active = NSTextField(labelWithString: "")
    private let path = NSTextField()
    private let model = NSComboBox()
    private let python = NSTextField()
    private let library = NSTextField()
    private let suggest = NSButton(checkboxWithTitle: "本地初稿下方显示联网优化建议", target: nil, action: nil)
    let methodMenu = NSPopUpButton(frame: .zero, pullsDown: true)
    let knowledgeMenu = NSPopUpButton(frame: .zero, pullsDown: true)
    let summary = NSTextView()
    private var current: PromptSettings
    private(set) var slots: PromptSlots
    private var discovery: Task<Void, Never>?
    private let rows = NSStackView()

    private let file: URL

    init(_ initial: PromptSettings, online: Bool, file: URL = PromptSettings.file) throws {
        self.file = file
        var config = initial
        if (try? config.slots()) == nil { config.library = "" }
        current = config
        slots = try config.slots()
        super.init()
        window.title = "提示词优化"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        mode.selectedSegment = online ? 1 : 0
        connection.addItems(withTitles: [
            "自动（优先已配置的 LocalAiMux）", "翻译接口 / LocalAiMux", "Codex · 隔离会话", "兼容 CLI · JSON 标准输入",
        ])
        connection.selectItem(at: keys.firstIndex(of: config.connection) ?? 0)
        connection.target = self
        connection.action = #selector(refreshConnection)
        path.stringValue = config.executable
        path.placeholderString = "Codex 自动探测，其他 CLI 须填可信的绝对路径"
        model.stringValue = config.model
        model.placeholderString = "留空仅用规则，或填本机 Ollama 模型名"
        model.toolTip = "复用已安装模型。选择 MLX 目录后请指定已有的 Python 环境，不会自动下载模型。"
        python.stringValue = config.python
        python.placeholderString = "可选，已安装 mlx_lm 的 Python 绝对路径"
        library.stringValue = config.library
        library.placeholderString = "留空使用内置资料"
        library.target = self
        library.action = #selector(updateLibrary)
        suggest.state = config.suggestOnline == false ? .off : .on
        active.lineBreakMode = .byTruncatingMiddle
        active.textColor = .secondaryLabelColor
        refreshConnection()
        build()
        synchronize()
    }

    private func button(_ title: String, _ action: Selector) -> NSButton {
        NSButton(title: title, target: self, action: action)
    }

    private func horizontal(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.distribution = .fill
        stack.alignment = .centerY
        stack.spacing = 8
        return stack
    }

    // All sections share the window's content guides. A single column and one row pitch
    // keep labels, compound fields, menus and the selection summary on the same grid.
    private func row(_ title: String, _ field: NSView, height: CGFloat = 24) {
        let label = NSTextField(labelWithString: title)
        label.alignment = .right
        label.widthAnchor.constraint(equalToConstant: 80).isActive = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        if !title.isEmpty { field.setAccessibilityLabel(title) }
        let line = horizontal([label, field])
        line.spacing = 12
        if height > 24 { line.alignment = .top }
        line.heightAnchor.constraint(equalToConstant: height).isActive = true
        rows.addArrangedSubview(line)
        field.trailingAnchor.constraint(equalTo: line.trailingAnchor).isActive = true
        line.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
    }

    private func build() {
        let root = window.contentView!
        let heading = NSTextField(labelWithString: "提示词优化")
        heading.font = .systemFont(ofSize: 15, weight: .semibold)
        let subtitle = NSTextField(
            wrappingLabelWithString: "每次启动使用本地模式。联网仅在提交时发送原话、指导及启用的方法和知识，可能消耗账号额度。只选择可信的本地模型与程序。")
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.textColor = .secondaryLabelColor
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.widthAnchor.constraint(equalToConstant: 52).isActive = true
        icon.heightAnchor.constraint(equalTo: icon.widthAnchor).isActive = true
        let intro = NSStackView(views: [heading, subtitle])
        intro.orientation = .vertical
        intro.alignment = .leading
        intro.spacing = 4
        subtitle.widthAnchor.constraint(equalTo: intro.widthAnchor).isActive = true
        let header = horizontal([icon, intro])
        header.spacing = 12
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 8
        row("本次运行", mode)
        active.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        active.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let changeModel = button("切换联网模型…", #selector(switchModel))
        let connectionRow = horizontal([active, changeModel])
        changeModel.trailingAnchor.constraint(equalTo: connectionRow.trailingAnchor).isActive = true
        row("当前连接", connectionRow)
        row("联网方式", connection)
        row("Agent 路径", path)
        row("本地模型", model)
        row("MLX 解释器", python)
        row("资料目录", library)
        row("", suggest)
        let divider = NSBox()
        divider.boxType = .separator
        rows.addArrangedSubview(divider)
        divider.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
        let selectors = horizontal([methodMenu, knowledgeMenu])
        selectors.distribution = .fillEqually
        for control in [methodMenu, knowledgeMenu] {
            control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            control.autoenablesItems = false
        }
        methodMenu.setAccessibilityLabel("优化方法")
        knowledgeMenu.setAccessibilityLabel("知识插槽")
        row("插槽组合", selectors)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        summary.drawsBackground = false
        summary.isEditable = false
        summary.isVerticallyResizable = true
        summary.autoresizingMask = [.width]
        summary.font = .systemFont(ofSize: 12)
        summary.textContainer?.widthTracksTextView = true
        summary.textContainer?.lineFragmentPadding = 0
        summary.setAccessibilityLabel("已启用插槽")
        scroll.documentView = summary
        row("已启用", scroll, height: 112)
        let hint = NSTextField(labelWithString: "可多选综合，至少保留一种方法。悬停查看适用范围。")
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: 11)
        row("", hint, height: 16)
        let save = button("保存", #selector(saveSettings))
        save.keyEquivalent = "\r"
        let cancel = button("取消", #selector(cancelSettings))
        cancel.keyEquivalent = "\u{1b}"
        let spacer = NSView()
        let actions = horizontal([
            button("导入资料…", #selector(importLibrary)), button("选择 MLX 模型…", #selector(importModel)), spacer,
            cancel, save,
        ])
        for b in [save, cancel] { b.widthAnchor.constraint(equalToConstant: 78).isActive = true }
        let guide = NSLayoutGuide()
        root.addLayoutGuide(guide)
        let inset: CGFloat = 24
        NSLayoutConstraint.activate([
            guide.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: inset),
            guide.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -inset),
        ])
        for section in [header, rows, actions] {
            root.addSubview(section)
            section.translatesAutoresizingMaskIntoConstraints = false
            section.leadingAnchor.constraint(equalTo: guide.leadingAnchor).isActive = true
            section.trailingAnchor.constraint(equalTo: guide.trailingAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: root.topAnchor, constant: inset),
            rows.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 20),
            actions.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -inset),
            actions.topAnchor.constraint(greaterThanOrEqualTo: rows.bottomAnchor, constant: 10),
        ])
    }

    @objc private func refreshConnection() {
        current.connection = keys[connection.indexOfSelectedItem]
        current.executable = path.stringValue
        active.stringValue = current.route?.name ?? "未连接 · 请配置翻译接口"
        active.toolTip = active.stringValue
    }

    @objc private func switchModel() {
        ProviderPreferences().show(modelsOnly: true)
        refreshConnection()
    }

    private func reset(_ picker: NSPopUpButton, title: String) -> NSMenu {
        picker.removeAllItems()
        picker.addItem(withTitle: title)
        picker.title = title
        let menu = picker.menu!
        menu.autoenablesItems = false
        return menu
    }

    private func synchronize() {
        let methods = reset(methodMenu, title: "优化方法 · \(slots.active.count)/\(slots.methods.count)")
        let head = methods.addItem(
            withTitle: current.library.isEmpty ? "Lauren Tan 方法 · 项目解读" : "导入的方法 · 项目解读", action: nil,
            keyEquivalent: "")
        head.isEnabled = false
        for m in slots.methods {
            let item = methods.addItem(withTitle: m.name, action: #selector(toggleMethod(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = m.id
            item.state = slots.disabled.contains(m.id) ? .off : .on
            item.isEnabled = slots.canToggle(m.id)
            item.toolTip =
                item.isEnabled ? [m.when, m.action, m.check, m.avoid].joined(separator: "\n") : "至少保留一种优化方法"
        }
        let notes = reset(knowledgeMenu, title: "知识 · \(slots.notes.count)/\(slots.knowledge.count)")
        for note in slots.knowledge {
            let item = notes.addItem(
                withTitle: note.name, action: #selector(toggleKnowledge(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = note.id
            item.state = note.enabled ? .on : .off
            item.toolTip = String(note.text.prefix(300))
        }
        notes.addItem(.separator())
        notes.addItem(withTitle: "导入知识文本…", action: #selector(importKnowledge), keyEquivalent: "").target = self
        let custom = slots.knowledge.filter { note in !KnowledgeSlot.examples.contains { $0.id == note.id } }
        if !custom.isEmpty {
            let remove = NSMenu()
            for note in custom {
                let item = remove.addItem(
                    withTitle: note.name, action: #selector(removeKnowledge(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = note.id
            }
            notes.addItem(withTitle: "移除已导入知识", action: nil, keyEquivalent: "").submenu = remove
        }
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = 6
        window.contentView?.layoutSubtreeIfNeeded()
        let stride = knowledgeMenu.frame.minX - methodMenu.frame.minX
        style.tabStops = [NSTextTab(textAlignment: .left, location: stride)]
        let names = slots.active.map(\.name) + slots.notes.map { "知识 · " + $0.name }
        let content = NSMutableAttributedString()
        var startRow = true
        for (index, name) in names.enumerated() {
            let title = "• " + name
            let wide =
                (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width
                >= methodMenu.frame.width
            let value = (index == 0 ? "" : (startRow || wide ? "\n" : "\t")) + title
            startRow = wide || !startRow
            content.append(
                NSAttributedString(
                    string: value,
                    attributes: [
                        .paragraphStyle: style, .font: NSFont.systemFont(ofSize: 12),
                        .foregroundColor: index < slots.active.count
                            ? NSColor.labelColor : NSColor.controlAccentColor,
                    ]))
        }
        summary.textStorage?.setAttributedString(content)
        summary.toolTip = slots.summary
        summary.scrollRangeToVisible(NSRange(location: 0, length: 0))
    }

    @objc func toggleMethod(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        slots.toggleMethod(id)
        synchronize()
    }

    @objc private func toggleKnowledge(_ sender: NSMenuItem) {
        guard let i = slots.knowledge.firstIndex(where: { $0.id == sender.representedObject as? String }) else {
            return
        }
        slots.knowledge[i].enabled.toggle()
        synchronize()
    }

    @objc private func removeKnowledge(_ sender: NSMenuItem) {
        slots.knowledge.removeAll { $0.id == sender.representedObject as? String }
        synchronize()
    }

    func addKnowledge(_ files: [URL]) throws {
        let imports = try files.map(KnowledgeSlot.imported)
        for note in imports where !slots.knowledge.contains(where: { $0.text == note.text }) {
            var name = note.name
            var suffix = 2
            while slots.knowledge.contains(where: { $0.name == name }) {
                name = "\(note.name) (\(suffix))"
                suffix += 1
            }
            slots.knowledge.append(KnowledgeSlot(id: note.id, name: name, text: note.text))
        }
        synchronize()
    }

    @objc private func importKnowledge() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.plainText, UTType(filenameExtension: "md") ?? .text]
        picker.allowsMultipleSelection = true
        picker.message = "选择 UTF-8 文本或 Markdown。保存时会在本机保留文本副本，导入后默认停用。"
        if picker.runModal() == .OK {
            do { try addKnowledge(picker.urls) } catch { NSAlert(error: error).runModal() }
        }
    }

    private func folder() -> URL? {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        return picker.runModal() == .OK ? picker.url : nil
    }

    @objc private func importModel() {
        if let url = folder() { model.stringValue = url.path }
    }

    @objc private func importLibrary() {
        if let url = folder() {
            library.stringValue = url.path
            updateLibrary()
        }
    }

    @objc private func updateLibrary() {
        guard current.library != library.stringValue else { return }
        do {
            var next = slots.applying(to: current)
            next.library = library.stringValue
            slots = try next.slots()
            current = next
            synchronize()
        } catch {
            library.stringValue = current.library
            NSAlert(error: error).runModal()
        }
    }

    @objc private func saveSettings() {
        if current.library != library.stringValue {
            let requested = library.stringValue
            updateLibrary()
            if current.library != requested { return }
        }
        refreshConnection()
        current.model = model.stringValue
        current.python = python.stringValue
        current.suggestOnline = suggest.state == .on
        current = slots.applying(to: current)
        do {
            try current.save(to: file)
            NSApp.stopModal(withCode: .OK)
        } catch { NSAlert(error: error).runModal() }
    }

    @objc private func cancelSettings() { NSApp.stopModal(withCode: .cancel) }

    func run() -> (PromptSettings, Bool)? {
        discovery = Task.detached { [weak self] in
            guard let names = try? await PromptTransport.models(), !Task.isCancelled else { return }
            RunLoop.main.perform(inModes: [.modalPanel]) { [weak self] in
                MainActor.assumeIsolated { self?.model.addItems(withObjectValues: names) }
            }
        }
        defer {
            discovery?.cancel()
            window.orderOut(nil)
        }
        window.center()
        let response = NSApp.runModal(for: window)
        return response == .OK ? (current, mode.selectedSegment == 1) : nil
    }
}
