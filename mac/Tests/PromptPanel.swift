// Appended to Panel.swift only in the test executable, never in the application.
extension PanelController {
    @MainActor func checkPrompt(base: String) async throws {
        let config = try LocalAiMuxConfiguration.parse(
            """
            {"baseURL":"\(base)/v1","apiKey":"lmx_fixture","model":"codebuddy/hy4flash-free"}
            """)
        let url = try ProviderSettings.chatEndpoint(baseURL: config.baseURL)
        let mock = PromptRoute.api(config.baseURL, config.model, url)
        APIKeyStore.useForSession(config.apiKey, endpoint: url)
        let clipboard = NSPasteboard.withUniqueName()
        defer { clipboard.releaseGlobally() }
        promptSettings = PromptSettings(model: "")
        func enter(_ text: String) {
            input.string = text
            textDidChange(Notification(name: NSText.didChangeNotification, object: input))
        }
        func waitForResult() async throws {
            for _ in 0..<600 where pendingEngine != nil { try await Task.sleep(for: .milliseconds(10)) }
            precondition(pendingEngine == nil && promptResult != nil, "no result")
        }
        func verify(_ expected: String) {
            copy(to: clipboard)
            precondition(result.string == expected && clipboard.string(forType: .string) == expected)
            precondition(!copyButton.isHidden && !resultScroll.frame.intersects(copyButton.frame))
            precondition(optimizeButton.frame.maxX < sourceCount.frame.minX)
            precondition(!aiButton.frame.intersects(replyButton.frame))
        }
        func snapshot(_ file: String) throws {
            surface.layoutSubtreeIfNeeded()
            if let rep = surface.bitmapImageRepForCachingDisplay(in: surface.bounds) {
                panel.displayIfNeeded()
                let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
                ctx.setFillColor(NSColor.windowBackgroundColor.cgColor)
                ctx.fill(surface.bounds)
                surface.layer?.render(in: ctx)
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
            }
        }
        precondition(onlineRoute == nil)
        togglePin()
        show()
        enter("请简化收货手续")
        optimizeButton.performClick(nil)
        try await waitForResult()
        let local = result.string
        verify(local)
        precondition(promptResult?.refs.first?.name == "做减法，保住价值")
        try snapshot("local.png")
        submitPrompt(mock)
        try await waitForResult()
        verify("请依据复核成本简化收货手续。")
        let notes = PromptPreferences.references(promptResult!, raw: original, previous: localResult)
        precondition(notes.string.contains(local) && notes.string.contains("复核成本") && notes.string.contains("V07"))
        precondition(onlineRoute == nil && localResult?.body == local)
        try snapshot("remote.png")
        let agent = CommandLine.arguments[2]
        for codex in [false, true] {
            enter("测试适配器")
            submitPrompt(.cli(agent, codex))
            try await waitForResult()
            verify("请检查适配器的回复。")
        }
        enter("模拟取消")
        submitPrompt(.cli(agent, true))
        try await Task.sleep(for: .milliseconds(160))
        stopEdit()
        precondition(pendingEngine == nil && promptResult == nil)
        onlineRoute = mock
        for (input, output) in [
            ("你好", "你好"), ("  请整理\n值班表  ", "请按交班时间整理值班表。"),
            ("请照录整段原话。", "请照录整段原话。"), ("你好，帮我写邀请函。", "请起草邀请函。"),
            ("请保留原稿，分析语气。", "保留原稿，分析语气。"),
        ] {
            enter(input)
            optimizeButton.performClick(nil)
            try await waitForResult()
            verify(output)
            precondition(onlineRoute != nil)
        }
        enter("帮我弄一下")
        optimize()
        try await waitForResult()
        precondition(promptResult?.question != nil && copyButton.isHidden && result.string.isEmpty)
        for fail in ["空回复", "未授权", "限流", "跳转", "断开"] {
            enter(fail)
            optimize()
            try await waitForResult()
            precondition(promptResult?.local == true && notice.stringValue.contains("本地规则"))
        }
        enter("延迟取消")
        optimize()
        try await Task.sleep(for: .milliseconds(120))
        cancelButton.performClick(nil)
        precondition(pendingEngine == nil && input.string == "延迟取消")
        enter("延迟修改")
        optimize()
        try await Task.sleep(for: .milliseconds(120))
        enter("晚上好")
        toggleMode()
        optimize()
        try await waitForResult()
        try await Task.sleep(for: .milliseconds(800))
        verify("晚上好")
        input.setMarkedText(
            "ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: 0, length: 0)
        )
        optimize()
        precondition(pendingEngine == nil)
        input.unmarkText()
        enter("请简化收货手续")
        promptSettings.model = "unavailable-fixture"
        optimize()
        try await waitForResult()
        verify(local)
        precondition(promptResult?.status?.contains("未使用模型") == true)
        promptSettings.model = ""
        enter("请简化收货手续")
        optimize()
        try await waitForResult()
        promptSettings.suggestOnline = false
        render()
        precondition(notice.isHidden && !referencesButton.isHidden)
        try snapshot("compact.png")
        let defaults = UserDefaults.standard
        defaults.set(config.baseURL, forKey: ProviderSettings.endpointKey)
        defaults.set(config.model, forKey: ProviderSettings.modelKey)
        defer {
            defaults.removeObject(forKey: ProviderSettings.endpointKey)
            defaults.removeObject(forKey: ProviderSettings.modelKey)
        }
        onlineRoute = mock
        promptSettings.connection = "api"
        promptSettings.model = "qwen3.5:9b"
        let tempFile = URL(fileURLWithPath:"profile/optimizer.json")
        let settings = try OptimizerWindow(promptSettings, online: true, file:tempFile)
        let noteFile = URL(fileURLWithPath: "dispatch.md")
        try "交货统计包含返工时间".write(to: noteFile, atomically: true, encoding: .utf8)
        let verifyPreferences = Timer(timeInterval: 0.35, repeats: false) { _ in
            MainActor.assumeIsolated {
                guard let window = NSApp.modalWindow, let view = window.contentView else {
                    preconditionFailure("missing settings")
                }
                func children(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(children) }
                let views = children(view)
                func screenshot(_ file: String) {
                    view.layoutSubtreeIfNeeded()
                    window.displayIfNeeded()
                    let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                    let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
                    ctx.setFillColor(NSColor.windowBackgroundColor.cgColor)
                    ctx.fill(view.bounds)
                    view.layer?.render(in: ctx)
                    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file))
                }
                precondition(view.bounds.size == NSSize(width: 520, height: 608))
                let primary = views.filter {
                    $0 is NSSegmentedControl || $0 is NSComboBox
                        || type(of: $0) == NSTextField.self && ($0 as! NSTextField).isEditable
                        || ($0 as? NSPopUpButton)?.pullsDown == false
                }
                let frames = primary.map { $0.convert($0.bounds, to: view) }
                precondition(frames.count >= 6 && frames.allSatisfy { $0.minX == 116 && $0.maxX == 496 })
                let y = frames.map(\.midY).sorted()
                precondition(
                    zip(y, y.dropFirst()).allSatisfy { ($1 - $0).truncatingRemainder(dividingBy: 32) == 0 })
                let sections = view.subviews.compactMap { $0 as? NSStackView }
                precondition(
                    sections.count == 3 && sections.allSatisfy { $0.frame.minX == 24 && $0.frame.maxX == 496 })
                print("520x608, aligned fields", frames.count, "gutter 24, pitch 32")
                screenshot("rendered.png")
                let methods = settings.methodMenu
                let notes = settings.knowledgeMenu
                func click(_ picker: NSPopUpButton, _ name: String) {
                    let menu = picker.menu!
                    let index = menu.indexOfItem(withTitle: name)
                    precondition(index > 0 && menu.items[index].isEnabled)
                    menu.performActionForItem(at: index)
                }
                @MainActor func checkSlots() {
                    let selected = [methods, notes].flatMap {
                        $0.menu!.items.filter { $0.state == .on }.map(\.title)
                    }
                    precondition(
                        !settings.slots.active.isEmpty
                            && selected.joined(separator: " · ") == settings.slots.summary)
                    for name in selected { precondition(settings.summary.string.contains(name)) }
                    precondition(methods.title.contains("\(settings.slots.active.count)/"))
                    precondition(notes.title.contains("\(settings.slots.notes.count)/"))
                }
                checkSlots()
                try! settings.addKnowledge([noteFile])
                precondition(notes.item(withTitle: "dispatch.md")?.state == .off)
                click(notes, "dispatch.md")
                click(notes, "数据口径")
                click(notes, "界面无障碍")
                click(notes, "界面无障碍")
                checkSlots()
                for m in settings.slots.methods where m.id != "M5" {
                    click(methods, m.name)
                    checkSlots()
                }
                let last = methods.item(withTitle: "做减法，保住价值")!
                precondition(!last.isEnabled && last.state == .on)
                settings.toggleMethod(last)
                precondition(settings.slots.active.map(\.id) == ["M5"])
                checkSlots()
                click(methods, "回到依据，分清事实与推测")
                precondition(methods.item(withTitle: last.title)!.isEnabled)
                checkSlots()
                screenshot("combination.png")
                let pick = Timer(timeInterval: 0.6, repeats: false) { _ in
                    MainActor.assumeIsolated {
                        let picker = NSApp.modalWindow!.contentView!
                        let elements = children(picker)
                        let combo = elements.compactMap { $0 as? NSComboBox }.first!
                        precondition(combo.numberOfItems == 2 && combo.stringValue == config.model)
                        precondition(
                            elements.compactMap { $0 as? NSTextField }.contains { $0.stringValue.contains("未列出") })
                        combo.selectItem(at: 0)
                        combo.stringValue = combo.itemObjectValue(at: 0) as! String
                        elements.compactMap { $0 as? NSButton }.first { $0.title == "保存" }!.performClick(nil)
                    }
                }
                RunLoop.main.add(pick, forMode: .modalPanel)
                views.compactMap { $0 as? NSButton }.first { $0.title == "切换联网模型…" }!.performClick(nil)
                precondition(
                    views.compactMap { $0 as? NSTextField }.contains { $0.stringValue.contains("hy4.1-flash") })
                checkSlots()
                views.compactMap { $0 as? NSButton }.first { $0.title == "保存" }!.performClick(nil)
            }
        }
        RunLoop.main.add(verifyPreferences, forMode: .modalPanel)
        precondition(settings.run()?.1 == true)
        refreshProviderRoute()
        precondition(onlineRoute?.name.contains("hy4.1-flash") == true)
        promptSettings = PromptSettings.load(from:tempFile)
        let reloaded = try promptSettings.slots()
        precondition(reloaded.summary == settings.slots.summary && reloaded.notes.count == 2)
        promptSettings.model = ""
        var invalid = promptSettings
        invalid.disabled = settings.slots.methods.map(\.id)
        let repaired = try invalid.slots()
        precondition(repaired.active.count == 1)
        let sample = try PromptEditor("综合测试", settings: promptSettings)
        let localPlan: PromptPacket = try sample.call("plan")
        let detail: PromptEditor.Step = try sample.call("detail", ["{}"])
        for p in [localPlan, detail.packet] {
            precondition(p.user.contains("交货统计") && p.user.contains("分母") && !p.user.contains("用颜色"))
            precondition(p.system.contains("M5") && p.system.contains("M6") && !p.system.contains("M1 ·"))
        }
        print("Method guard, multiple knowledge slots, model switch and local packets passed")
        togglePin()
        enter("综合测试")
        optimize()
        let token = generation
        try await Task.sleep(for: .milliseconds(150))
        let leavePicker = Timer(timeInterval: 0.3, repeats: false) { _ in
            MainActor.assumeIsolated { NSApp.abortModal() }
        }
        RunLoop.main.add(leavePicker, forMode: .modalPanel)
        switchModel()
        precondition(generation == token && pendingEngine == .prompt && panel.isVisible)
        refreshPreferences()
        try await waitForResult()
        verify("请对照原始依据核实交货统计，把复核和返工也算入成本。")
        precondition(promptResult?.refs.count == 2 && generation == token)
        try snapshot("combined-output.png")
        dismiss(restoreFocus: false)
        show()
        refreshPreferences()
        verify("请对照原始依据核实交货统计，把复核和返工也算入成本。")
        enter("隐藏中完成")
        optimize()
        let hidden = generation
        try await Task.sleep(for: .milliseconds(100))
        dismiss(restoreFocus: false)
        try await waitForResult()
        show()
        verify("请按相同口径核实交货时间。")
        precondition(generation == hidden)
        print("In-flight return and hidden completion passed; generation unchanged", token, hidden)
        dismiss(restoreFocus: false)
        print("AppKit, private pasteboard, loopback, IME and stale-result checks passed")
    }
}

@main enum PromptUITests {
    @MainActor static func main() {
        _ = NSApplication.shared
        NSApp.applicationIconImage = NSImage(contentsOfFile:"AppIcon.png")
        NSApp.setActivationPolicy(.accessory)
        let panel = PanelController(
            statusButton: nil, dictionary: LocalDictionary(url: URL(fileURLWithPath: "dictionary.sqlite3")))
        Task {
            do {
                try await panel.checkPrompt(base: CommandLine.arguments[1])
                exit(0)
            } catch {
                print(error)
                exit(2)
            }
        }
        NSApp.run()
    }
}
