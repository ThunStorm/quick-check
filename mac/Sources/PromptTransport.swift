import Darwin
import Foundation

// No shell. Only static flags and a locally selected model directory are arguments.
final class PromptPipe: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe(), output = Pipe()
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var lines: AsyncLineSequence<FileHandle.AsyncBytes>.AsyncIterator
    private var deadline: DispatchWorkItem?
    private let lock = NSLock()
    private var closed = false
    private var expired = false

    init(_ executable: String, args: [String], seconds: Double = 90) throws {
        lines = output.fileHandleForReading.bytes.lines.makeAsyncIterator()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        process.currentDirectoryURL = folder
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        let timer = DispatchWorkItem { [weak self] in self?.close(timeout: true) }
        deadline = timer
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: timer)
    }

    func close(timeout: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return }
        closed = true
        expired = timeout
        deadline?.cancel()
        if process.isRunning {
            process.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { [process] in
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }
        try? input.fileHandleForWriting.close()
        try? FileManager.default.removeItem(at: folder)
    }
    deinit { close() }

    func send(_ object: Any, eof: Bool = false) throws {
        try Task.checkCancellation()
        try input.fileHandleForWriting.write(
            contentsOf: JSONSerialization.data(withJSONObject: object) + Data([10]))
        if eof { try input.fileHandleForWriting.close() }
    }

    func next() async throws -> String? {
        try Task.checkCancellation()
        let line = try await lines.next()
        try Task.checkCancellation()
        if lock.withLock({ expired }) { throw URLError(.timedOut) }
        return line
    }

    func response(_ packet: PromptPacket, codex: Bool, editor: PromptEditor) async throws -> String {
        try await withTaskCancellationHandler {
            defer { close() }
            var text = ""
            if codex {
                try send(editor.rpc(NSNull(), packet: packet))
            } else {
                try send(["system": packet.system, "user": packet.user], eof: true)
            }
            while let line = try await next() {
                if !codex {
                    text += (text.isEmpty ? "" : "\n") + line
                    continue
                }
                let event = try JSONSerialization.jsonObject(with: Data(line.utf8))
                let action = try editor.rpc(event, packet: packet)
                if action["failed"] as? Bool == true { throw URLError(.cannotConnectToHost) }
                if action["method"] != nil { try send(action) }
                if let answer = action["text"] as? String { text = answer }
                if action["done"] as? Bool == true { return text }
            }
            guard !codex else { throw TranslationError.emptyResult }
            return text
        } onCancel: {
            self.close()
        }
    }
}

enum PromptTransport {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 90
        config.timeoutIntervalForRequest = 90
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    private static func json(_ url: URL, _ body: [String: Any]? = nil, key: String = "") async throws -> [String:
        Any]
    {
        var request = URLRequest(url: url, timeoutInterval: body == nil ? 3 : 90)
        if let body {
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if !key.isEmpty { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        try Task.checkCancellation()
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw TranslationError.emptyResult }
        switch http.statusCode {
        case 200..<300: break
        case 401, 403: throw TranslationError.unauthorized
        case 429: throw TranslationError.rateLimit
        default: throw TranslationError.http(http.statusCode)
        }
        guard let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TranslationError.emptyResult
        }
        return value
    }

    static func chat(_ provider: ProviderSettings, packet: PromptPacket) async throws -> String {
        let response = try await json(
            provider.endpoint,
            [
                "model": provider.model, "stream": false,
                "messages": [
                    ["role": "system", "content": packet.system], ["role": "user", "content": packet.user],
                ],
            ],
            key: provider.apiKey)
        guard let choices = response["choices"] as? [[String: Any]],
            let message = choices.first?["message"] as? [String: Any],
            let answer = message["content"] as? String,
            !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw TranslationError.emptyResult }
        return answer
    }

    static func online(_ route: PromptRoute, packet: PromptPacket, editor: PromptEditor) async throws -> String {
        switch route {
        case .api(let base, let model, let url):
            let key = try await APIKeyStore.read(for: url, allowInteraction: true)
            return try await chat(ProviderSettings(baseURL: base, model: model, apiKey: key), packet: packet)
        case .cli(let file, let codex):
            let flags = [
                "app-server", "--stdio", "-c", "history.persistence=\"none\"", "-c", "web_search=\"disabled\"",
                "-c", "model_provider=\"openai\"", "-c", "model_max_retries=0", "-c", "stream_max_retries=0",
                "--disable", "hooks", "--disable", "apps", "--disable", "plugins",
            ]
            let pipe = try PromptPipe(file, args: codex ? flags : [])
            return try await pipe.response(packet, codex: codex, editor: editor)
        }
    }

    static func models() async throws -> [String] {
        let data = try await json(URL(string: "http://127.0.0.1:11434/api/tags")!)
        let models = data["models"] as? [[String: Any]] ?? []
        return models.compactMap {
            guard let name = $0["name"] as? String, !name.lowercased().contains("cloud"),
                $0["remote_host"] == nil, ($0["size"] as? Int ?? 0) > 100_000_000,
                ($0["details"] as? [String: Any])?["format"] as? String == "gguf"
            else { return nil }
            return name
        }
    }

    enum Local {
        case ollama(String)
        case mlx(PromptPipe)
        func close() { if case .mlx(let pipe) = self { pipe.close() } }
        func ask(_ p: PromptPacket) async throws -> String {
            switch self {
            case .ollama(let model):
                let body: [String: Any] = [
                    "model": model, "system": p.system, "prompt": p.user,
                    "stream": false, "format": "json", "keep_alive": "3m", "think": false,
                    "options": ["temperature": 0.1, "num_ctx": 8192, "num_predict": 2048] as [String: Any],
                ]
                let value = try await json(URL(string: "http://127.0.0.1:11434/api/generate")!, body)
                guard let answer = value["response"] as? String, value["done_reason"] as? String != "length"
                else { throw TranslationError.emptyResult }
                return answer
            case .mlx(let pipe):
                return try await withTaskCancellationHandler {
                    try pipe.send(["system": p.system, "user": p.user])
                    guard let line = try await pipe.next(),
                        let obj = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: String],
                        let text = obj["answer"]
                    else { throw TranslationError.emptyResult }
                    return text
                } onCancel: {
                    pipe.close()
                }
            }
        }
    }

    static func localModel(_ settings: PromptSettings) async throws -> Local {
        if settings.model.hasPrefix("/"), !settings.python.isEmpty,
            let script = Bundle.main.url(forResource: "mlx_worker", withExtension: "py")
        {
            return .mlx(try PromptPipe(settings.python, args: ["-I", script.path, settings.model]))
        }
        guard try await models().contains(settings.model) else { throw TranslationError.notConfigured }
        return .ollama(settings.model)
    }
}
