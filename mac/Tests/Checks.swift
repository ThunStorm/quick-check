import Foundation

private struct CheckFailure: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
}

private func check(_ condition: @autoclosure () -> Bool, _ description: String) throws {
    if !condition() { throw CheckFailure(reason: description) }
}

@main
enum Checks {
    static func main() async throws {
        let arguments = CommandLine.arguments
        let dictionaryURL = URL(fileURLWithPath: arguments[1])
        let wordNetURL = dictionaryURL.deletingLastPathComponent().appendingPathComponent("wordnet.sqlite3")
        let dictionary = LocalDictionary(url: dictionaryURL, wordNetURL: wordNetURL)
        var session = LookupSession()
        let now = Date(timeIntervalSince1970: 100)
        let zhEn = Direction(source: .chinese, target: .english)
        let en = Direction(source: .english, target: .chinese)
        let ja = Direction(source: .japanese, target: .chinese)
        let zhJa = Direction(source: .chinese, target: .japanese)

        try check(session.direction(for: "我是", dictionary: dictionary) == zhEn,
                  "Characters shared by both Chinese scripts use the configured primary script")
        try check(session.direction(for: "我是学生", dictionary: dictionary) == zhEn, "Simplified script is recognized")
        let traditionalToSimplified = Direction(source: .traditionalChinese, target: .chinese)
        let simplifiedToTraditional = Direction(source: .chinese, target: .traditionalChinese)
        try check(session.direction(for: "我是學生", dictionary: dictionary) == traditionalToSimplified,
                  "Traditional script routes to the Simplified primary")
        try check(session.direction(for: "繁體", dictionary: dictionary) == traditionalToSimplified,
                  "Traditional script is kept when the dictionary also contains its spelling")
        try check(traditionalToSimplified.convertChineseScript("我是學生。") == "我是学生。"
                  && simplifiedToTraditional.convertChineseScript("我是学生。") == "我是學生。",
                  "Both script conversions run locally and keep punctuation")
        try check(zhEn.convertChineseScript("我是学生") == nil, "Translation to English does not use script conversion")
        var traditionalPrimary = LookupSession(settings: .init(primary: .traditionalChinese))
        let traditionalToEnglish = Direction(source: .traditionalChinese, target: .english)
        try check(traditionalPrimary.direction(for: "我是", dictionary: dictionary) == traditionalToEnglish,
                  "Shared characters use Traditional when it is the primary language")
        try check(dictionary.search("繁體", direction: traditionalToEnglish).hasContent,
                  "Traditional source spellings remain available in the bilingual dictionary")
        traditionalPrimary.select(.chinese)
        try check(traditionalPrimary.direction(for: "我是", dictionary: dictionary).isAlreadyInTarget,
                  "Shared characters already match a manually selected Chinese script")

        try check(session.direction(for: "草稿", dictionary: dictionary) == zhEn, "Chinese → English in automatic mode")
        try check(dictionary.lookup("草稿", direction: zhEn).contains { $0.meaning.contains("draft") }, "Chinese gloss")
        try check(session.direction(for: "deadline", dictionary: dictionary) == en, "English → Chinese in automatic mode")
        try check(dictionary.lookup(" ＤＥＡＤＬＩＮＥ ", direction: en).first?.meaning.contains("截止") == true,
                  "English lookup normalizes width, case and whitespace")
        try check(session.direction(for: "領収書", dictionary: dictionary) == ja, "Japanese Han spelling → Chinese")
        try check(dictionary.lookup("領収書", direction: ja).first?.meaning.contains("收据") == true, "Japanese gloss")
        try check(session.direction(for: "てがみ", dictionary: dictionary) == ja, "Kana in automatic mode")
        try check(session.direction(for: "love", dictionary: dictionary) == en, "Short English word → Chinese")
        for (phrase, meaning) in [("Console panel", "控制台面板"), ("Settings panel", "设置面板"),
                                  ("Status bar", "状态栏"), ("Browser inspector", "浏览器检查器")] {
            try check(session.direction(for: phrase, dictionary: dictionary) == en, "English interface phrase: \(phrase)")
            try check(dictionary.search(phrase, direction: en).rows.first?.meaning == meaning,
                      "Interface translation: \(phrase)")
            try check(dictionary.lookup(meaning, direction: zhEn).contains { $0.meaning == phrase.lowercased() },
                      "Chinese to English interface lookup: \(meaning)")
        }
        try check(dictionary.lookup("Console display", direction: en).isEmpty
                  && session.direction(for: "Console display", dictionary: dictionary) == en,
                  "Dictionary tokens support lower-confidence English phrases without an exact entry")
        try check(session.direction(for: "Console de jeu", dictionary: dictionary) ==
                  Direction(source: .french, target: .chinese), "Confident French is not overridden by English dictionary tokens")
        let console = dictionary.search("console", direction: en, settings: .init(useWordNet: false))
        try check(console.plainText == "控制台、操作台；游戏主机；靠墙桌  名词\n安慰、宽慰、抚慰  动词",
                  "Console shows both parts of speech with synonyms grouped on each line")
        for (word, technical, general) in [("port", "端口", "港口"), ("terminal", "终端", "航站楼"),
                                           ("shell", "命令解释器", "外壳"), ("thread", "线程", "细线")] {
            let result = dictionary.search(word, direction: en, settings: .init(useWordNet: false))
            try check(result.plainText.contains(technical) && result.plainText.contains(general),
                      "Polysemous \(word) retains technical and general meanings")
        }
        let draft = dictionary.search("draft", direction: en, settings: .init(useWordNet: false))
        try check(draft.displayRows.first?.meaning == "草稿、草案；气流",
                  "Synonyms share a line without conflating two meanings of draft")
        let love = DictionaryResult(entries: dictionary.lookup("love", direction: en))
        try check(love.rows.count == 6 && love.rows.first?.plainText == "爱意  名词"
                  && love.rows.last?.plainText == "喜欢  动词", "One result per gloss, with part of speech")
        let possessive = session.direction(for: "我的。", dictionary: dictionary)
        try check(possessive == zhEn, "Possessive phrase gets the default second language")
        let mine = DictionaryResult(entries: dictionary.lookup("我的。", direction: possessive))
        try check(mine.plainText == "my  限定词\nmine  代词", "Possessive phrase has offline equivalents")
        let repeated = DictionaryResult(entries: [
            DictionaryEntry(headword: "宠", detail: "寵 · chong3", meaning: "宠"),
            DictionaryEntry(headword: "宠", detail: "chong3", meaning: "宠"),
            DictionaryEntry(headword: "起きる", detail: "", meaning: "动词  起床；起立\n动词  起床；醒来")
        ])
        try check(repeated.plainText == "宠\n起床；起立；醒来  动词", "Deduplicated glosses and grouped row labels")
        let hope = dictionary.search("希望", direction: zhEn)
        try check(hope.rows.map(\.meaning) == ["hope", "wish"]
                  && hope.rows.allSatisfy { $0.partsOfSpeech == ["动词", "名词"] }, "Reviewed equivalents for 希望")
        let rawGloss = DictionaryResult(entries: [
            DictionaryEntry(headword: "希望", detail: "", meaning: "to hope, a hope, a wish / to look for")
        ], target: .english)
        try check(rawGloss.plainText == "hope  动词、名词\nwish  名词\nto look for", "Strip single-word gloss articles and preserve phrases")

        for form in ["swam", "swum", "swimed", "swimmed"] {
            let direction = session.direction(for: form, dictionary: dictionary)
            let result = dictionary.search(form, direction: direction)
            try check(direction == en && result.rows.first?.meaning == "游泳", "Offline swim lookup for \(form)")
            try check(result.formNote?.contains("过去式 swam · 过去分词 swum") == true, "Forms for \(form)")
            try check(result.formNote?.hasPrefix("拼写更正") == form.hasSuffix("ed"), "Correction is labeled for \(form)")
        }
        try check(dictionary.search("was written", direction: en).formNote?.contains("被动形式 was written") == true,
                  "Passive participle lookup")
        try check(dictionary.search("was wrote", direction: en).formNote?.contains("拼写更正 · was written") == true,
                  "Past form in a passive phrase corrects to the participle")
        try check(dictionary.search("walked", direction: en).formNote?.contains("原形 walk") == true,
                  "System lemmatizer handles regular past tense")
        try check(dictionary.search("The article was written yesterday.", direction: en).rows.isEmpty,
                  "Do not collapse a whole sentence into a dictionary word")
        let enriched = dictionary.search("swam", direction: en)
        try check(enriched.senses.contains { $0.word == "swim" && $0.definition != nil },
                  "WordNet uses the inflected word's lemma and retains sense definitions")
        try check(enriched.senses.contains { !$0.examples.isEmpty }, "WordNet displays usage examples")
        var wordNetOnly = DictionarySettings(useCEDICT: false, useTomoshi: false, showDefinitions: false)
        let examplesOnly = dictionary.search("swim", direction: en, settings: wordNetOnly)
        try check(examplesOnly.rows.isEmpty && !examplesOnly.senses.isEmpty
                  && examplesOnly.senses.allSatisfy { $0.definition == nil && !$0.examples.isEmpty },
                  "Examples can display independently with the bilingual source disabled")
        wordNetOnly.showDefinitions = true
        wordNetOnly.showExamples = false
        let definitionsOnly = dictionary.search("swim", direction: en, settings: wordNetOnly)
        try check(definitionsOnly.senses.allSatisfy { $0.definition != nil && $0.examples.isEmpty }
                  && !definitionsOnly.senses.isEmpty, "Definitions can display independently")
        try check(dictionary.search("領収書", direction: ja, settings: wordNetOnly).rows.isEmpty,
                  "Tomoshi can be disabled independently")
        wordNetOnly.useWordNet = false
        try check(!dictionary.search("swim", direction: en, settings: wordNetOnly).hasContent,
                  "Disabled sources do not populate the result")

        session.select(.japanese, at: now)
        try check(session.direction(for: "收据", dictionary: dictionary) == zhJa, "Chinese → selected Japanese")
        try check(dictionary.lookup("收据", direction: zhJa).first?.headword == "領収書", "Japanese headword")
        try check(session.direction(for: "てがみ", dictionary: dictionary).isAlreadyInTarget,
                  "Selecting Japanese keeps Japanese as target even for Japanese input")
        try check(session.direction(for: "Where is the closest train station?", dictionary: dictionary)
                  == Direction(source: .english, target: .japanese), "English → selected Japanese without source constraint")
        try check(!session.touch(at: now.addingTimeInterval(299)) && session.selectedTarget == .japanese, "Recent target")
        try check(session.touch(at: now.addingTimeInterval(599)) && session.selectedTarget == nil, "Idle reset to automatic")
        try check(dictionary.lookup(String(repeating: "long ", count: 80), direction: zhEn).isEmpty, "Long input")

        let suite = "com.thunstorm.quickcheck.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        wordNetOnly.save(to: defaults)
        try check(DictionarySettings.load(from: defaults) == wordNetOnly, "Dictionary preferences persist")
        try check(LanguageSettings.load(from: defaults) == .init(), "Factory language defaults")
        defaults.set("fr", forKey: "language.primary")
        defaults.set("ko", forKey: "language.defaultSecondary")
        try check(LanguageSettings.load(from: defaults) == .init(primary: .french, defaultSecond: .korean),
                  "Existing language preferences keep live translation off")
        let liveSettings = LanguageSettings(primary: .french, defaultSecond: .korean, liveTranslation: true)
        liveSettings.save(to: defaults)
        try check(LanguageSettings.load(from: defaults) == liveSettings, "Live translation can be enabled")
        let settings = LanguageSettings(primary: .french, defaultSecond: .korean)
        settings.save(to: defaults)
        try check(LanguageSettings.load(from: defaults) == settings, "Live translation can be turned off again")
        try check(LanguageSettings(primary: .english).defaultSecond == .chinese, "Languages must be distinct")
        var multilingual = LookupSession(settings: settings)
        let frenchKorean = Direction(source: .french, target: .korean)
        let frenchText = "Je voudrais réserver une table pour ce soir."
        let spanishText = "¿Dónde está la estación de tren más cercana?"
        try check(multilingual.direction(for: frenchText, dictionary: dictionary) == frenchKorean,
                  "Primary-language input uses the preferred second language")
        try check(multilingual.direction(for: spanishText, dictionary: dictionary) == Direction(source: .spanish, target: .french),
                  "An unselected foreign source is still detected")
        multilingual.select(.french, at: now)
        try check(multilingual.direction(for: frenchText, dictionary: dictionary).isAlreadyInTarget,
                  "The configured primary is also a valid explicit target")
        multilingual.select(.spanish, at: now)
        try check(multilingual.direction(for: frenchText, dictionary: dictionary) == Direction(source: .french, target: .spanish),
                  "French → selected Spanish")
        try check(multilingual.direction(for: spanishText, dictionary: dictionary).isAlreadyInTarget,
                  "The target stays Spanish even when the input is Spanish")
        try check(multilingual.touch(at: now.addingTimeInterval(300)) && multilingual.selectedTarget == nil,
                  "Idle reset restores automatic mode")
        try check(multilingual.direction(for: "기차는 내일 아침에 출발합니다.", dictionary: dictionary)
                  == Direction(source: .korean, target: .french), "Hangul detection with a non-Chinese primary")
        try check(!frenchKorean.hasLocalDictionary && dictionary.lookup("train", direction: frenchKorean).isEmpty,
                  "Unsupported local language pairs fall through to online translation")

        let copied = """
            {"baseURL":"http://127.0.0.1:8317/v1","apiKey":"lmx_test_example","model":"codex/sample-model"}
            """
        let mux = try LocalAiMuxConfiguration.parse(copied)
        let muxProvider = try ProviderSettings(baseURL: mux.baseURL, model: mux.model, apiKey: mux.apiKey)
        try check(muxProvider.endpoint.absoluteString == "http://127.0.0.1:8317/v1/chat/completions",
                  "LocalAiMux JSON base URL")
        try check(muxProvider.model == "codex/sample-model" && muxProvider.apiKey == "lmx_test_example",
                  "LocalAiMux exact model ID and key")
        let modelRequest = try ProviderSettings.modelsRequest(baseURL: mux.baseURL, apiKey: mux.apiKey)
        try check(modelRequest.url?.absoluteString == "http://127.0.0.1:8317/v1/models"
                  && modelRequest.httpMethod == "GET" && modelRequest.httpBody == nil
                  && modelRequest.value(forHTTPHeaderField: "Authorization") == "Bearer lmx_test_example",
                  "LocalAiMux directory request is read-only and authenticated")
        let fullEndpoint = try ProviderSettings.modelsRequest(
            baseURL: "http://127.0.0.1:8317/v1/chat/completions", apiKey: mux.apiKey
        )
        try check(fullEndpoint.url == modelRequest.url, "Directory URL from a full Chat Completions endpoint")
        let genericDirectory = try ProviderSettings.modelsRequest(baseURL: "https://example.org/team/v1/", apiKey: "example-key")
        try check(genericDirectory.url?.absoluteString == "https://example.org/team/v1/models"
                  && genericDirectory.value(forHTTPHeaderField: "Authorization") == "Bearer example-key",
                  "A compatible provider can list models with its own Base URL and Key")
        let keylessDirectory = try ProviderSettings.modelsRequest(baseURL: "http://localhost:11434/v1", apiKey: "")
        try check(keylessDirectory.url?.path == "/v1/models"
                  && keylessDirectory.value(forHTTPHeaderField: "Authorization") == nil,
                  "Keyless endpoints omit the authorization header")
        let modelList = Data("""
            {"object":"list","data":[{"id":"qwen/model"},{"id":"codex/model"},{"id":"codex/model"},{"id":""}]}
            """.utf8)
        let modelIDs = try ProviderSettings.modelIDs(from: modelList)
        try check(modelIDs == ["codex/model", "qwen/model"], "Keep exact model IDs, sorted and unique")
        do {
            _ = try ProviderSettings.modelIDs(from: Data(#"{"data":[]}"#.utf8))
            throw CheckFailure(reason: "Accepted an empty model directory")
        } catch TranslationError.emptyModelDirectory {}
        let customPort = try LocalAiMuxConfiguration.parse(
            copied.replacingOccurrences(of: "127.0.0.1:8317", with: "localhost:18317")
        )
        try check(customPort.baseURL == "http://localhost:18317/v1", "LocalAiMux custom loopback port")
        do {
            _ = try LocalAiMuxConfiguration.parse(copied.replacingOccurrences(
                of: "lmx_test_example", with: "YOUR_LOCALAIMUX_KEY"
            ))
            throw CheckFailure(reason: "Imported a masked LocalAiMux preview")
        } catch TranslationError.incompleteLocalAiMuxKey {}
        for invalid in ["", copied.replacingOccurrences(of: "http://127.0.0.1:8317", with: "https://example.org")] {
            do {
                _ = try LocalAiMuxConfiguration.parse(invalid)
                throw CheckFailure(reason: "Accepted invalid LocalAiMux config")
            } catch TranslationError.invalidLocalAiMuxConfig {}
        }

        let offlineProvider = try ProviderSettings(baseURL: "http://127.0.0.1:1234/v1/", model: "mock", apiKey: "")
        try check(offlineProvider.endpoint.path == "/v1/chat/completions", "Endpoint normalization")
        for invalid in ["http://example.org/v1", "https://user@example.org/v1", "https://example.org/v1#fragment"] {
            do {
                _ = try ProviderSettings(baseURL: invalid, model: "mock", apiKey: "test-only")
                throw CheckFailure(reason: "Accepted invalid provider address")
            } catch TranslationError.invalidAddress {}
        }
        guard arguments.count > 2 else {
            print("PASS · offline dictionary, language settings, LocalAiMux configuration and model directory")
            return
        }
        let provider = try ProviderSettings(baseURL: arguments[2] + "/v1/", model: "mock", apiKey: "test-only")
        let text = "我这边都行，你定吧。"
        let original = try await TranslationClient.translate(
            TranslationInput(source: text, direction: zhEn, tone: .original), using: provider
        )
        let formal = try await TranslationClient.translate(
            TranslationInput(source: text, direction: zhEn, tone: .formal), using: provider
        )
        try check(original == "Whatever works for you." && formal == "Please choose whichever works best for you.",
                  "Translation and tone regeneration")
        let korean = try await TranslationClient.translate(
            TranslationInput(source: "Le train part demain matin.", direction: frenchKorean, tone: .original),
            using: provider
        )
        try check(korean == "기차는 내일 아침에 출발합니다.", "Translation with two configured non-Chinese languages")

        let longProvider = try ProviderSettings(baseURL: arguments[2] + "/v1", model: "long", apiKey: "test-only")
        let longResult = try await TranslationClient.translate(
            TranslationInput(source: String(repeating: "长文本", count: 3000), direction: zhEn, tone: .original),
            using: longProvider
        )
        try check(longResult == "Whatever works for you.", "Translation sends text longer than 8000 characters")

        for (model, expected) in [("limit", "请求太频繁"), ("unauthorized", "服务拒绝"), ("empty", "可用的译文"),
                                  ("redirect", "HTTP 302")] {
            let failure = try ProviderSettings(baseURL: arguments[2] + "/v1", model: model, apiKey: "test-only")
            do {
                _ = try await TranslationClient.translate(
                    TranslationInput(source: text, direction: zhEn, tone: .original), using: failure
                )
                throw CheckFailure(reason: "Expected provider failure for \(model)")
            } catch let error as TranslationError {
                try check(error.localizedDescription.contains(expected), "Provider failure for \(model)")
            }
        }
        let refund = "帮我写英文邮件催促退款。\n订单 QC-408，金额 89.50 欧元。"
        let automatic = ReplyInput(request: refund, selectedLanguage: nil, defaultLanguage: .english)
        let japanese = ReplyInput(request: refund, selectedLanguage: .japanese, defaultLanguage: .english)
        let replyBase = arguments[2] + "/v1"
        let automaticProvider = try ProviderSettings(baseURL: replyBase, model: "reply-automatic", apiKey: "test-only")
        let selectedProvider = try ProviderSettings(baseURL: replyBase, model: "reply-selected", apiKey: "test-only")
        let automaticDraft = try await TranslationClient.draftReply(automatic, using: automaticProvider)
        let selectedDraft = try await TranslationClient.draftReply(japanese, using: selectedProvider)
        try check(automaticDraft == "Subject: Refund follow-up for order QC-408\nCould you confirm the status of my EUR 89.50 refund?",
                  "Draft reply returns the complete message")
        try check(selectedDraft == "件名：注文 QC-408 の返金について\n89.50ユーロの返金状況をお知らせいただけますか。",
                  "Draft reply sends the explicitly selected language")
        let emptyProvider = try ProviderSettings(baseURL: replyBase, model: "reply-empty", apiKey: "test-only")
        do {
            _ = try await TranslationClient.draftReply(automatic, using: emptyProvider)
            throw CheckFailure(reason: "Expected an empty reply failure")
        } catch TranslationError.emptyReply {}

        print("PASS · offline dictionary, language detection and expiry, translation, tone, reply drafting, provider failures")
    }
}
