import Foundation
import JavaScriptCore

struct PromptSettings: Codable {
    var connection = "auto"
    var executable = ""
    var model = "qwen2.5:7b"
    var python = ""
    var library = ""
    var disabled: [String] = []
    var suggestOnline: Bool?
    var knowledge: [KnowledgeSlot]?

    static let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Quick Check", isDirectory: true)
    static let file = directory.appendingPathComponent("optimizer.json")
    static var assets: URL { Bundle.main.resourceURL!.appendingPathComponent("optimizer") }

    static func load(from file: URL = Self.file) -> Self {
        guard let data = try? Data(contentsOf: file),
            let saved = try? JSONDecoder().decode(Self.self, from: data)
        else { return Self() }
        return (try? saved.slots().applying(to: saved)) ?? saved
    }

    func slots(assets: URL = Self.assets) throws -> PromptSlots {
        let folder = library.isEmpty ? assets : URL(fileURLWithPath: library)
        return PromptSlots(methods: try PromptEditor.methods(at: folder), settings: self)
    }

    func save(to file: URL = Self.file) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(slots().applying(to: self)).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    var codex: String? {
        let candidates = [
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            "/Applications/Codex.app/Contents/Resources/codex", "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
        ]
        return (executable.isEmpty ? candidates : [executable]).first(where: FileManager.default.isExecutableFile)
    }

    var route: PromptRoute? {
        let d = UserDefaults.standard
        if connection == "api" || connection == "auto",
            let base = d.string(forKey: ProviderSettings.endpointKey),
            let model = d.string(forKey: ProviderSettings.modelKey), !model.isEmpty,
            let url = try? ProviderSettings.chatEndpoint(baseURL: base),
            connection == "api" || url.port == 8317 && ProviderSettings.loopbackHosts.contains(url.host ?? "")
        {
            return .api(base, model, url)
        }
        if connection == "cli", !executable.isEmpty, FileManager.default.isExecutableFile(atPath: executable) {
            return .cli(executable, false)
        }
        if ["auto", "codex"].contains(connection), let codex { return .cli(codex, true) }
        return nil
    }

    static var setupText: String {
        """
        请帮我配置 Quick Check 提示词优化器。先备份 \(file.path)，保留未改字段。配置为 UTF-8 JSON，缺失时用
        {"connection":"codex","executable":"","model":"qwen2.5:7b","python":"","library":"","disabled":[]}
        先用 codex login status 核实本人已登录，在 executable 写入绝对路径。用临时目录和模拟账号、回环假服务验证 app-server --stdio 的 initialize、thread/start（isolatedDynamicTools、ephemeral 均 true，environments 与 dynamicTools 为空）、turn/start、item/completed 及取消，确认无工具、搜索、历史。若不支持，接入本人已登录且支持关闭工具、历史、搜索和重试的 Agent，connection 改为 cli，executable 填可信适配器绝对路径，无命令行参数。适配器 stdin 接收一份 JSON {system,user}，user 为含 text 的 JSON 字符串，stdout 返回正文或 {body,refs}。用自编模拟材料检查输入、一次输出、终止与超时，不请求真实推理，不写入凭据。完成后重新点联网。
        """
    }
}

enum PromptRoute {
    case api(String, String, URL)
    case cli(String, Bool)

    var isAvailable: Bool {
        guard case .cli(let path, let isCodex) = self else { return true }
        guard FileManager.default.isExecutableFile(atPath: path) else { return false }
        guard isCodex else { return true }
        let check = Process()
        check.executableURL = URL(fileURLWithPath: path)
        check.arguments = ["login", "status"]
        check.standardInput = FileHandle.nullDevice
        check.standardOutput = FileHandle.nullDevice
        check.standardError = FileHandle.nullDevice
        let complete = DispatchSemaphore(value: 0)
        check.terminationHandler = { _ in complete.signal() }
        do { try check.run() } catch { return false }
        guard complete.wait(timeout: .now() + 2) == .success else {
            if check.isRunning { check.terminate() }
            return false
        }
        return check.terminationStatus == 0
    }

    var name: String {
        switch self {
        case .api(_, let model, let url):
            let host = url.host ?? ""
            return (url.port == 8317 && ProviderSettings.loopbackHosts.contains(host) ? "LocalAiMux" : host)
                + " · " + model
        case .cli(let path, let codex): return codex ? "Codex" : URL(fileURLWithPath: path).lastPathComponent
        }
    }
}

struct PromptOutput: Decodable {
    struct Reference: Decodable {
        struct Link: Decodable {
            let id, title, summary, url: String
        }
        let name, quote, why: String
        let links: [Link]
    }
    let body, note: String
    let refs: [Reference]
    var question: String?
    var keep: Bool?
    var draft: Bool?
    var status: String?
    var failed: Bool?
    var selection: String?
    var local: Bool?
}

struct PromptPacket: Codable {
    let system, user: String
}

final class PromptEditor {
    private let selection: String
    private let context: JSContext
    private let instance: JSValue
    struct Method: Codable {
        let id, name, when, why, action, check, avoid: String
        let sources: [String]
    }
    static func read(_ file: String, at base: URL) throws -> String {
        try String(contentsOf: base.appendingPathComponent(file), encoding: .utf8)
    }

    static func methods(at folder: URL) throws -> [Method] {
        let list = try JSONDecoder().decode([Method].self, from: Data(read("methods.json", at: folder).utf8))
        guard !list.isEmpty, list.allSatisfy({ !$0.id.isEmpty && !$0.name.isEmpty && !$0.action.isEmpty }),
            Set(list.map(\.id)).count == list.count
        else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return list
    }

    init(_ text: String, settings: PromptSettings, assets: URL = PromptSettings.assets) throws {
        guard let js = JSContext() else { throw CocoaError(.executableNotLoadable) }
        context = js
        let custom = URL(fileURLWithPath: settings.library)
        let folder = !settings.library.isEmpty && (try? Self.methods(at: custom)) != nil ? custom : assets
        let slots = PromptSlots(methods: try Self.methods(at: folder), settings: settings)
        selection = slots.summary
        let methods = try JSONSerialization.jsonObject(with: JSONEncoder().encode(slots.active))
        let sources =
            (try? JSONSerialization.jsonObject(with: Data(Self.read("sources.json", at: folder).utf8)))
            as? [String: Any] ?? [:]
        let data: [String: Any] = [
            "raw": text, "methods": methods, "sources": sources,
            "knowledge": slots.notes.map(\.text),
            "online": try Self.read("online.txt", at: assets),
            "intent": try Self.read("intent.txt", at: assets),
            "improvement": try Self.read("improvement.txt", at: assets),
        ]
        js.evaluateScript(try Self.read("editor.js", at: assets))
        guard let value = js.objectForKeyedSubscript("editor")?.call(withArguments: [data]),
            js.exception == nil
        else { throw CocoaError(.fileReadCorruptFile) }
        instance = value
    }

    func call<T: Decodable>(_ name: String, _ args: [Any] = []) throws -> T {
        guard let v = instance.invokeMethod(name, withArguments: args), context.exception == nil,
            !v.isNull, !v.isUndefined, let obj = v.toObject()
        else { throw TranslationError.emptyResult }
        return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: obj))
    }

    func rpc(_ event: Any, packet: PromptPacket) throws -> [String: Any] {
        let p = ["system": packet.system, "user": packet.user]
        guard let result = context.objectForKeyedSubscript("codexMessage")?.call(withArguments: [event, p]),
            context.exception == nil, let dictionary = result.toDictionary() as? [String: Any]
        else {
            throw TranslationError.emptyResult
        }
        return dictionary
    }

    struct Step: Decodable {
        let id: String
        let packet: PromptPacket
    }

    func local(settings: PromptSettings, raw: String) async throws -> PromptOutput {
        if var kept: PromptOutput = try? call("special") {
            kept.local = true
            kept.status = kept.note
            return kept
        }
        let noteBytes = settings.knowledge?.filter(\.enabled).reduce(0) { $0 + $1.text.utf8.count } ?? 0
        if !settings.model.isEmpty, raw.utf8.count + noteBytes < 12000 {
            do {
                let model = try await PromptTransport.localModel(settings)
                defer { model.close() }
                let summary = try await model.ask(call("plan"))
                try Task.checkCancellation()
                let next: Step = try call("detail", [summary])
                let rewrite = try await model.ask(next.packet)
                var result: PromptOutput = try call("finish", [next.id, rewrite])
                result.local = true
                result.status = result.draft == true ? "本地模型 · 初稿" : "本地模型"
                return result
            } catch { try Task.checkCancellation() }
        }
        var result: PromptOutput = try call("fallback")
        result.local = true
        result.status = "本地规则 · 未使用模型"
        if settings.knowledge?.contains(where: \.enabled) == true {
            result.status = "本地规则 · 未使用模型或知识"
        }
        return result
    }

    static func run(
        _ raw: String, settings: PromptSettings, route: PromptRoute?, previous: PromptOutput?,
        assets: URL = PromptSettings.assets
    ) async throws -> PromptOutput {
        let editor = try PromptEditor(raw, settings: settings, assets: assets)
        guard let route else {
            var result = try await editor.local(settings: settings, raw: raw)
            result.selection = editor.selection
            return result
        }
        do {
            let packet: PromptPacket = try editor.call("request")
            let text = try await PromptTransport.online(route, packet: packet, editor: editor)
            try Task.checkCancellation()
            var result: PromptOutput = try editor.call("receive", [text])
            result.local = false
            result.status = route.name
            result.selection = editor.selection
            return result
        } catch {
            try Task.checkCancellation()
            let reason =
                (error as? URLError)?.code == .timedOut
                ? "联网超时" : ((error as? TranslationError)?.localizedDescription ?? "连接失败")
            var result: PromptOutput
            if let previous {
                result = previous
            } else {
                result = try await editor.local(settings: settings, raw: raw)
                result.selection = editor.selection
            }
            let localStatus = result.failed == true ? "本地结果" : (result.status ?? "本地")
            result.failed = true
            result.status = reason + " · " + localStatus
            return result
        }
    }
}
