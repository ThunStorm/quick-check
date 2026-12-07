import AppKit
import OSLog
import ServiceManagement

@MainActor
private final class QuickCheckApp: NSObject, NSApplicationDelegate {
    private let logger = Logger(subsystem: "com.thunstorm.quickcheck", category: "MenuBar")
    private var status: NSStatusItem?
    private var controller: PanelController?
    private var pendingStatusSearch: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        registerLoginItem()
        installMenu()
        installStatusItem()
        showSearch()
    }

    private func registerLoginItem() {
        let key = "loginItem.registered"
        guard Bundle.main.bundleURL.standardizedFileURL.path == "/Applications/Quick Check.app" else { return }
        do {
            if !UserDefaults.standard.bool(forKey: key) {
                try SMAppService.mainApp.register()
                UserDefaults.standard.set(true, forKey: key)
            }
            logger.notice("Login item status: \(SMAppService.mainApp.status.rawValue)")
        } catch {
            logger.error("Login item registration failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: 28)
        guard let button = item.button else { return }
        let template = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "png").flatMap(NSImage.init(contentsOf:))
        template?.size = NSSize(width: 24, height: 24)
        let fallback = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Quick Check")
        if let image = template ?? fallback {
            image.isTemplate = true
            button.image = image
        } else {
            button.title = "⌕"
        }
        button.toolTip = "Quick Check"
        button.setAccessibilityLabel("Quick Check")
        button.target = self
        button.action = #selector(statusButtonPressed)
        button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        status = item
    }

    @objc private func statusButtonPressed() {
        logger.notice("Status button pressed")
        pendingStatusSearch?.cancel()
        pendingStatusSearch = Task { [weak self] in
            // Present after the status button finishes handling the click.
            let clock = ContinuousClock()
            let deadline = clock.now + .seconds(1)
            repeat {
                try? await Task.sleep(for: .milliseconds(25))
                guard !Task.isCancelled else { return }
            } while NSEvent.pressedMouseButtons != 0 && clock.now < deadline
            self?.lookupController()?.show(anchoredToStatusItem: true)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSearch()
        return false
    }

    private func lookupController() -> PanelController? {
        if controller == nil, let url = Bundle.main.url(forResource: "dictionary", withExtension: "sqlite3") {
            let wordNet = Bundle.main.url(forResource: "wordnet", withExtension: "sqlite3")
            controller = PanelController(statusButton: status?.button,
                                         dictionary: LocalDictionary(url: url, wordNetURL: wordNet))
        }
        return controller
    }

    private func showSearch() {
        DispatchQueue.main.async { [weak self] in
            self?.lookupController()?.show()
        }
    }

    private func installMenu() {
        let mainMenu = NSMenu()
        let editItem = mainMenu.addItem(withTitle: "编辑", action: nil, keyEquivalent: "")
        let edit = NSMenu(title: "编辑")
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        NSApp.mainMenu = mainMenu
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = QuickCheckApp()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}
