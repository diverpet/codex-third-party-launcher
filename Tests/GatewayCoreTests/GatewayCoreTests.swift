import Foundation
import DesktopInstallation
import GatewayCore

@main
struct GatewayCoreTests {
    static func main() throws {
        let tests = Self()
        try tests.testGatewayNormalizationAndKeyHandling()
        try tests.testCatalogIDsAndImageClassification()
        try tests.testCatalogUsesLaunchContextWindow()
        try tests.testReasoningLevelsUsePerGatewayDeclarations()
        try tests.testReasoningLevelsDiscoveredFromModelList()
        tests.testDesktopReasoningLevelsPreserveSettings()
        try tests.testCatalogFiltersOnlyExplicitNonResponsesModels()
        try tests.testGPTExclusionUsesSameModelIDsAsProxy()
        try tests.testChatGPTModelsAreDistinctFromGatewayModels()
        try tests.testNativeCatalogDoesNotLoadBundledDefaults()
        try tests.testHomeFolderDoesNotReuseOfficialConfiguration()
        try tests.testProxyConfigurationChangesOnlyLauncherProvider()
        try tests.testProxyRecoveryPreservesDesktopEdits()
        try tests.testTurnCompletionNotifyConfiguration()
        try tests.testTurnCompletionEvent()
        try tests.testDesktopInstallerRejectsUnverifiedAppsAndManagedSymlinks()
        try tests.testDesktopInstallerComparesBuildNumbersNumerically()
        let environment = ProcessInfo.processInfo.environment
        if let officialApp = environment["CODEX_TEST_OFFICIAL_APP"] {
            try tests.testOfficialAppCopyInTemporaryDirectory(
                URL(fileURLWithPath: officialApp),
                older: environment["CODEX_TEST_OLDER_OFFICIAL_APP"].map { URL(fileURLWithPath: $0) }
            )
        }
        print("All launcher checks passed.")
    }

    func testTurnCompletionNotifyConfiguration() throws {
        let gateway = try Gateway("http://127.0.0.1:9000/v1")
        let original = try gateway.configuration(catalog: URL(fileURLWithPath: "/tmp/catalog.json"),
                                                 userHome: URL(fileURLWithPath: "/Users/example"))
        let configured = try unwrap(TurnCompletion.addingNotifyCommand(to: original))
        assertTrue(configured.hasPrefix("notify = ["))
        assertTrue(configured.hasSuffix(original))
        assertEqual(try TurnCompletion.addingNotifyCommand(to: configured), configured)
        for option in ["notify", "\"notify\"", "'notify'"] {
            assertEqual(try TurnCompletion.addingNotifyCommand(to: "  \(option) = []\n" + original), nil)
        }
        let proxied = try gateway.configuration(configured, forLocalProxy: URL(string: "http://127.0.0.1:9001/v1")!)
        assertEqual(proxied.split(separator: "\n").first, configured.split(separator: "\n").first)
    }

    func testTurnCompletionEvent() throws {
        let thread = "140C25EA-BE3D-40BE-92A4-BBC3289B2079"
        let payload = """
            {"type":"agent-turn-complete","thread-id":"\(thread)","turn-id":"4",
             "input-messages":["private prompt"],"last-assistant-message":"private reply"}
            """
        let event = try unwrap(TurnCompletion.parse(Data(payload.utf8)))
        let stored = try unwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(event)) as? [String: String])
        assertEqual(stored, ["type": "agent-turn-complete", "thread-id": thread, "turn-id": "4"])
        assertEqual(TurnCompletion.threadURL(event.threadID)?.absoluteString, "codex://threads/\(thread.lowercased())")
        assertEqual(TurnCompletion.parse(try JSONEncoder().encode(event))?.identifier, event.identifier)
        let nextTurn = payload.replacingOccurrences(of: "\"turn-id\":\"4\"", with: "\"turn-id\":\"5\"")
        assertTrue(TurnCompletion.parse(Data(nextTurn.utf8))?.identifier != event.identifier)
        for invalid in [payload.replacingOccurrences(of: thread, with: "../wrong"),
                        payload.replacingOccurrences(of: "agent-turn-complete", with: "turn-started"),
                        payload.replacingOccurrences(of: "\"turn-id\":\"4\"", with: "\"turn-id\":\"\"")] {
            assertTrue(TurnCompletion.parse(Data(invalid.utf8)) == nil)
        }
    }

    func testGatewayNormalizationAndKeyHandling() throws {
        let gateway = try Gateway(" HTTPS://Example.COM:443/v1/ ")
        assertEqual(gateway.baseURL.absoluteString, "https://example.com/v1")
        let normalized = try Gateway("https://example.com/v1")
        assertEqual(gateway.profileID, normalized.profileID)
        let other = try Gateway("https://other.example/v1")
        assertTrue(gateway.profileID != other.profileID)
        let request = try gateway.modelRequest(key: " fixture ")
        assertEqual(request.url?.absoluteString, "https://example.com/v1/models")
        assertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture")
        assertEqual(request.value(forHTTPHeaderField: "Prefer"), "codex-model-reasoning")
        for invalid in ["http://example.com/v1", "https://user@example.com", "https://example.com?key=x"] {
            assertThrows(try Gateway(invalid))
        }
        assertThrows(try gateway.modelRequest(key: "foo\nbar"))
        _ = try Gateway("http://127.0.0.1:8080/v1")
        assertEqual(try Gateway.contextWindow(""), 500_000)
        assertEqual(try Gateway.contextWindow(" 128K "), 128_000)
        assertEqual(try Gateway.contextWindow("64k"), 64_000)
        assertEqual(try Gateway.contextWindow("128000"), 128_000)
        for invalid in ["0", "-12", "12.5K", "+128K", "K", "4000000K", "2147483648"] {
            assertThrows(try Gateway.contextWindow(invalid))
        }
    }

    func testCatalogIDsAndImageClassification() throws {
        let gateway = Data("""
            {"data":[{"id":"known"},{"id":"vision","input_modalities":["text","image"]},
                     {"id":"unknown"},{"id":"known"},{"id":"vendor/known"}]}
            """.utf8)
        let stock = Data("""
            {"models":[{"slug":"known","display_name":"Alias","visibility":"list",
                        "supported_in_api":true,"input_modalities":["text","image"]}]}
            """.utf8)
        let overrides = try JSONDecoder().decode(ModelOverrides.self, from: Data("""
            {"excludePrefixes":["vendor/"],"inputModalities":{"unknown":["text","image"]}}
            """.utf8))
        let result = try ModelCatalog.make(gatewayResponse: gateway, bundledCatalog: { stock }, overrides: overrides)
        let catalog = try unwrap(JSONSerialization.jsonObject(with: result) as? [String: [[String: Any]]])
        let models = try unwrap(catalog["models"])
        assertEqual(models.compactMap { $0["slug"] as? String }, ["known", "unknown", "vision"])
        assertEqual(models.compactMap { $0["display_name"] as? String }, ["known", "unknown", "vision"])
        for model in models {
            assertEqual(model["input_modalities"] as? [String], ["text", "image"])
        }
    }

    func testNativeCatalogDoesNotLoadBundledDefaults() throws {
        let raw = Data("""
            {"models":[{"slug":"test","visibility":"list","display_name":"Alternate","input_modalities":["text"],"priority":17},
                       {"slug":"chat","visibility":"list","supported_apis":["chat.completions"]}]}
            """.utf8)
        let result = try ModelCatalog.make(gatewayResponse: raw, bundledCatalog: {
            fatalError("Native catalog should not invoke the bundled CLI")
        })
        let catalog = try unwrap(JSONSerialization.jsonObject(with: result) as? [String: [[String: Any]]])
        assertEqual(catalog["models"]?.count, 1)
        let model = try unwrap(catalog["models"]?.first)
        assertEqual(model["display_name"] as? String, "test")
        assertEqual(model["priority"] as? Int, 17)
        assertEqual(model["context_window"] as? Int, 500_000)
    }

    func testCatalogUsesLaunchContextWindow() throws {
        let response = Data("""
            {"data":[
                {"id":"known"},
                {"id":"advertised","context_window":64000,"max_input_tokens":48000},
                {"id":"unknown"}
            ]}
            """.utf8)
        let stock = Data("""
            {"models":[{"slug":"known","visibility":"list","supported_in_api":true,"context_window":32000}]}
            """.utf8)
        for input in ["", "128K"] {
            let window = try Gateway.contextWindow(input)
            let result = try ModelCatalog.make(gatewayResponse: response, bundledCatalog: { stock }, contextWindow: window)
            let catalog = try unwrap(JSONSerialization.jsonObject(with: result) as? [String: [[String: Any]]])
            let models = try unwrap(catalog["models"])
            assertEqual(models.count, 3)
            for model in models {
                assertEqual(model["context_window"] as? Int, window)
                assertEqual(model["max_context_window"] as? Int, window)
            }
        }
    }

    func testCatalogFiltersOnlyExplicitNonResponsesModels() throws {
        let raw = Data("""
            {"object":"list","data":[
                {"id":"chat","supported_apis":["chat.completions"]},
                {"id":"empty","supported_apis":[]},
                {"id":"legacy"},
                {"id":"null","supported_apis":null},
                {"id":"vision","supported_apis":["chat.completions","responses"],"input_modalities":["text","image"]}
            ]}
            """.utf8)
        let result = try ModelCatalog.make(gatewayResponse: raw, bundledCatalog: { nil })
        let catalog = try unwrap(JSONSerialization.jsonObject(with: result) as? [String: [[String: Any]]])
        let models = try unwrap(catalog["models"])
        assertEqual(models.compactMap { $0["slug"] as? String }, ["legacy", "null", "vision"])
        assertEqual(models.last?["input_modalities"] as? [String], ["text", "image"])
        let chatOnly = Data("""
            {"data":[{"id":"chat","supported_apis":["chat.completions"]}]}
            """.utf8)
        assertThrows(try ModelCatalog.make(gatewayResponse: chatOnly, bundledCatalog: { nil }))
    }

    func testHomeFolderDoesNotReuseOfficialConfiguration() throws {
        let gateway = try Gateway("https://example.com/v1")
        let catalog = URL(fileURLWithPath: "/tmp/codex-test/gateway-models.json")
        let home = URL(fileURLWithPath: "/Users/test")
        let config = try gateway.configuration(catalog: catalog, userHome: home)
        assertTrue(config.contains("[projects.\"/Users/test\"]\ntrust_level = \"untrusted\""))
        assertTrue(config.contains("env_key = \"CODEX_GATEWAY_API_KEY\""))
    }

    func testGPTExclusionUsesSameModelIDsAsProxy() throws {
        let response = Data("""
            {"data":[{"id":"gpt-6-luna"},{"id":"OpenAI/GPT-6.1-terra"},{"id":"chatgpt-4o-latest"},{"id":"deepseek-v4"}]}
            """.utf8)
        let result = try ModelCatalog.make(gatewayResponse: response, bundledCatalog: { nil }, excludeGPT: true)
        let catalog = try unwrap(JSONSerialization.jsonObject(with: result) as? [String: [[String: Any]]])
        assertEqual(catalog["models"]?.compactMap { $0["slug"] as? String }, ["deepseek-v4"])
    }

    func testReasoningLevelsUsePerGatewayDeclarations() throws {
        let gateway = Data(#"{"data":[{"id":"known"},{"id":"tunable"},{"id":"chatgpt/native"},{"id":"filtered","supported_apis":["chat.completions"]}]}"#.utf8)
        let bundled = Data(#"{"models":[{"slug":"known","visibility":"list","supported_in_api":true,"default_reasoning_level":"high","supported_reasoning_levels":[{"effort":"high","description":"Bundled"}],"supports_reasoning_effort_updates":true}]}"#.utf8)
        let account = Data(#"{"models":[{"slug":"chatgpt/native","visibility":"list","default_reasoning_level":"high","supported_reasoning_levels":[{"effort":"high","description":"Official"}]}]}"#.utf8)
        let overrides = try JSONDecoder().decode(ModelOverrides.self, from: Data("""
            {"reasoningEfforts":{
                "tunable":{"levels":["low","high","max"],"defaultEffort":"high"},
                "chatgpt/native":{"levels":["low"],"defaultEffort":"low"},
                "filtered":{"levels":["low","high"],"defaultEffort":"low"}
            }}
            """.utf8))
        let result = try ModelCatalog.make(gatewayResponse: gateway, bundledCatalog: { bundled }, overrides: overrides,
                                           excludeGPT: true, chatGPTCatalog: account)
        let catalog = try unwrap(JSONSerialization.jsonObject(with: result) as? [String: [[String: Any]]])
        let byID = Dictionary(uniqueKeysWithValues: try unwrap(catalog["models"]).map { model in
            (model["slug"] as? String ?? "", model)
        })
        assertEqual(Set(byID.keys), ["known", "tunable", "chatgpt/native"])
        assertEqual(byID["known"]?["supported_reasoning_levels"] as? [[String: String]], [])
        assertTrue(byID["known"]?["default_reasoning_level"] == nil)
        assertTrue(byID["known"]?["supports_reasoning_effort_updates"] == nil)
        assertEqual(byID["tunable"]?["default_reasoning_level"] as? String, "high")
        let levels = byID["tunable"]?["supported_reasoning_levels"] as? [[String: String]]
        assertEqual(levels?.compactMap { $0["effort"] }, ["low", "high", "max"])
        assertEqual(byID["chatgpt/native"]?["default_reasoning_level"] as? String, "high")
        assertEqual(byID["chatgpt/native"]?["supported_reasoning_levels"] as? [[String: String]],
                    [["effort": "high", "description": "Official"]])
        for invalid in [
            #"{"levels":[],"defaultEffort":"high"}"#,
            #"{"levels":["low","low"],"defaultEffort":"low"}"#,
            #"{"levels":["low","high"],"defaultEffort":"medium"}"#,
            #"{"levels":["unsupported"],"defaultEffort":"unsupported"}"#,
        ] {
            let fixture = Data("{\"reasoningEfforts\":{\"tunable\":\(invalid)}}".utf8)
            assertThrows(try JSONDecoder().decode(ModelOverrides.self, from: fixture))
        }
    }

    func testReasoningLevelsDiscoveredFromModelList() throws {
        let gateway = Data("""
            {"data":[
                {"id":"fresh","default_reasoning_level":"high","supported_reasoning_levels":[{"effort":"low"},{"effort":"high"},{"effort":"max"}]},
                {"id":"plain"},
                {"id":"invalid-default","default_reasoning_level":"medium","supported_reasoning_levels":[{"effort":"high"}]},
                {"id":"invalid-entry","default_reasoning_level":"high","supported_reasoning_levels":[{"effort":"high"},{}]},
                {"id":"invalid-effort","default_reasoning_level":"high","supported_reasoning_levels":[{"effort":"high"},{"effort":"unknown"}]},
                {"id":"hidden","supported_apis":["chat.completions"],"default_reasoning_level":"minimal","supported_reasoning_levels":[{"effort":"minimal"}]}
            ]}
            """.utf8)
        let catalog = try ModelCatalog.make(gatewayResponse: gateway, bundledCatalog: { nil })
        let root = try unwrap(JSONSerialization.jsonObject(with: catalog) as? [String: [[String: Any]]])
        let models = try unwrap(root["models"])
        assertEqual(models.first?["default_reasoning_level"] as? String, "high")
        let levels = models.first?["supported_reasoning_levels"] as? [[String: String]]
        assertEqual(levels?.compactMap { $0["effort"] }, ["low", "high", "max"])
        for model in models.dropFirst() {
            assertTrue(model["default_reasoning_level"] == nil)
            assertEqual(model["supported_reasoning_levels"] as? [[String: String]], [])
        }
        let enabled = try ModelCatalog.gatewayReasoningLevels(in: catalog, includesChatGPT: false)
        assertEqual(enabled, ["low", "high", "max"])
        assertTrue(Gateway.enableReasoningLevels(enabled, in: "[desktop]\n").contains("\"max\""))

        let overrides = try JSONDecoder().decode(ModelOverrides.self, from: Data(
            #"{"reasoningEfforts":{"fresh":{"levels":["low"],"defaultEffort":"low"}}}"#.utf8
        ))
        let overridden = try ModelCatalog.make(gatewayResponse: gateway, bundledCatalog: { nil }, overrides: overrides)
        assertEqual(try ModelCatalog.gatewayReasoningLevels(in: overridden, includesChatGPT: false), ["low"])
    }

    func testDesktopReasoningLevelsPreserveSettings() {
        let profile = """
            model_provider = "thirdparty"

            [desktop]
            conversationDetailMode = "expanded"

            [features]
            web_search = false
            """
        let configured = Gateway.enableReasoningLevels(["low", "max"], in: profile)
        assertTrue(configured.contains(#"[desktop]"# + "\n" +
            #"enabled-reasoning-efforts = ["low", "medium", "high", "xhigh", "ultra", "persistent", "max"]"#))
        assertTrue(configured.contains(#"conversationDetailMode = "expanded""#))
        assertTrue(configured.hasSuffix("[features]\nweb_search = false"))
        assertEqual(Gateway.enableReasoningLevels(["max"], in: configured), configured)
        assertEqual(Gateway.enableReasoningLevels(["low", "high"], in: profile), profile)
        let dotted = #"desktop.enabled-reasoning-efforts = ["low"]"#
        assertEqual(Gateway.enableReasoningLevels(["max"], in: dotted), dotted)
        let new = Gateway.enableReasoningLevels(["max"], in: #"model_provider = "thirdparty""#)
        assertTrue(new.contains("\n[desktop]\nenabled-reasoning-efforts = ["))
    }

    func testChatGPTModelsAreDistinctFromGatewayModels() throws {
        let response = Data(#"{"data":[{"id":"gpt-6-luna"},{"id":"deepseek-v4"},{"id":"chatgpt/duplicate"}]}"#.utf8)
        let account = Data(#"""
        {"models":[{"slug":"chatgpt/gpt-6.1-sol","display_name":"GPT-6.1 · ChatGPT · 标准","visibility":"list"},
                   {"slug":"chatgpt/gpt-6.1-sol/fast","display_name":"GPT-6.1 · ChatGPT · 快速","visibility":"list",
                    "context_window":272000,"max_context_window":1050000,"auto_compact_token_limit":240000,
                    "effective_context_window_percent":95,"use_responses_lite":true}]}
        """#.utf8)
        let bundled = Data(#"{"models":[{"slug":"deepseek-v4","visibility":"list","supported_in_api":true,"use_responses_lite":true}]}"#.utf8)
        let result = try ModelCatalog.make(gatewayResponse: response, bundledCatalog: { bundled }, excludeGPT: true,
                                           chatGPTCatalog: account, contextWindow: 128_000)
        let catalog = try unwrap(JSONSerialization.jsonObject(with: result) as? [String: [[String: Any]]])
        let models = try unwrap(catalog["models"])
        assertEqual(models.compactMap { $0["slug"] as? String }, ["deepseek-v4", "chatgpt/gpt-6.1-sol", "chatgpt/gpt-6.1-sol/fast"])
        assertEqual(models.last?["display_name"] as? String, "GPT-6.1 · ChatGPT · 快速")
        assertEqual(models.first?["context_window"] as? Int, 128_000)
        assertEqual(models.first?["use_responses_lite"] as? Bool, true)
        assertEqual(models.last?["use_responses_lite"] as? Bool, false)
        assertEqual(models.last?["context_window"] as? Int, 272_000)
        assertEqual(models.last?["max_context_window"] as? Int, 1_050_000)
        assertEqual(models.last?["auto_compact_token_limit"] as? Int, 240_000)
        assertEqual(models.last?["effective_context_window_percent"] as? Int, 95)
        assertThrows(try ModelCatalog.make(gatewayResponse: response, bundledCatalog: { nil }, chatGPTCatalog: account))
    }

    func testProxyConfigurationChangesOnlyLauncherProvider() throws {
        let gateway = try Gateway("https://example.com/v1")
        let original = try gateway.configuration(catalog: URL(fileURLWithPath: "/tmp/models.json"),
                                                 userHome: URL(fileURLWithPath: "/Users/test"))
        let proxyURL = try unwrap(URL(string: "http://127.0.0.1:23456"))
        let configured = try gateway.configuration(original, forLocalProxy: proxyURL)
        assertTrue(configured.contains(#"base_url = "http://127.0.0.1:23456""#))
        assertTrue(configured.contains("supports_websockets = false"))
        assertTrue(configured.contains(#"trust_level = "untrusted""#))
        assertThrows(try gateway.configuration(original.replacingOccurrences(of: "base_url", with: "other_url"),
                                               forLocalProxy: proxyURL))
    }

    func testProxyRecoveryPreservesDesktopEdits() throws {
        let gateway = try Gateway("https://example.com/v1")
        let original = try gateway.configuration(catalog: URL(fileURLWithPath: "/tmp/models.json"),
                                                 userHome: URL(fileURLWithPath: "/Users/test"))
        let active = try gateway.configuration(original, forLocalProxy: URL(string: "http://127.0.0.1:23456")!)
        let additions = "model = \"deepseek-v4\"\n"
        let preferences = "\n[desktop]\nconversationDetailMode = \"expanded\"\n"
        let current = additions + active.replacingOccurrences(of: "supports_websockets = false", with: "supports_websockets=false # session") + preferences
        assertEqual(try Gateway.restoreProxyConfiguration(current: current, original: original, active: active),
                    additions + original + preferences)
        assertThrows(try Gateway.restoreProxyConfiguration(
            current: current.replacingOccurrences(of: "127.0.0.1:23456", with: "127.0.0.1:12345"),
            original: original, active: active))
    }

    func testDesktopInstallerRejectsUnverifiedAppsAndManagedSymlinks() throws {
        let files = FileManager.default
        let temporary = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: temporary, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: temporary) }

        let source = temporary.appendingPathComponent("Unofficial.app", isDirectory: true)
        let macOS = source.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try files.createDirectory(at: macOS, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: [
            "CFBundleIdentifier": DesktopInstallation.officialBundleID,
            "CFBundleExecutable": "ChatGPT",
            "CFBundlePackageType": "APPL",
        ], format: .xml, options: 0).write(to: source.appendingPathComponent("Contents/Info.plist"))
        try files.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: macOS.appendingPathComponent("ChatGPT"))
        let destination = temporary.appendingPathComponent("Managed/ChatGPT.app", isDirectory: true)
        let installer = DesktopInstallation(bundle: destination)
        assertEqual(try installer.installedApplication(), nil)
        assertThrows(try installer.install(from: source))
        assertTrue(!files.fileExists(atPath: destination.path))

        try files.createSymbolicLink(at: destination, withDestinationURL: source)
        assertThrows(try installer.installedApplication())
        assertThrows(try installer.install(from: source))
        assertTrue(files.fileExists(atPath: source.path))
    }

    func testDesktopInstallerComparesBuildNumbersNumerically() throws {
        let files = FileManager.default
        let temporary = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: temporary) }

        let current = temporary.appendingPathComponent("Current.app")
        let official = temporary.appendingPathComponent("Official.app")
        for (app, version) in [(current, "99"), (official, "100")] {
            let contents = app.appendingPathComponent("Contents")
            try files.createDirectory(at: contents, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleVersion": version], format: .xml, options: 0)
                .write(to: contents.appendingPathComponent("Info.plist"))
        }

        let installer = DesktopInstallation(bundle: current)
        assertTrue(installer.hasNewerBuild(at: official))
        assertTrue(!installer.hasNewerBuild(at: current))
        assertTrue(!installer.hasNewerBuild(at: temporary.appendingPathComponent("Missing.app")))
        assertTrue(!DesktopInstallation(bundle: official).hasNewerBuild(at: current))
    }

    func testOfficialAppCopyInTemporaryDirectory(_ source: URL, older: URL?) throws {
        let files = FileManager.default
        let temporary = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let staging = temporary.appendingPathComponent(".installing", isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: temporary) }
        let installer = DesktopInstallation(bundle: temporary.appendingPathComponent("ChatGPT.app"))
        let installed = try installer.install(from: older ?? source)
        assertTrue(DesktopInstallation.isOfficialApplication(source))
        assertTrue(DesktopInstallation.isOfficialApplication(installed))
        assertEqual(try installer.installedApplication(), installed)
        if let older {
            assertTrue(installer.hasNewerBuild(at: source))
            assertEqual(try installer.install(from: source), installed)
            assertTrue(DesktopInstallation.isOfficialApplication(installed))
            assertEqual(try installer.install(from: older), installed)
        }
        assertEqual(try installer.install(from: source), installed)
        assertEqual(try Data(contentsOf: installed.appendingPathComponent("Contents/Info.plist")),
                    try Data(contentsOf: source.appendingPathComponent("Contents/Info.plist")))
        assertTrue(!files.fileExists(atPath: staging.path))
    }
}

private func assertEqual<T: Equatable>(_ actual: T, _ expected: T, line: UInt = #line) {
    precondition(actual == expected, "Line \(line): expected \(expected), got \(actual)")
}

private func assertTrue(_ condition: Bool, line: UInt = #line) {
    precondition(condition, "Assertion failed on line \(line)")
}

private func assertThrows<T>(_ expression: @autoclosure () throws -> T, line: UInt = #line) {
    do {
        _ = try expression()
        fatalError("Expected an error on line \(line)")
    } catch {}
}

private func unwrap<T>(_ optional: T?, line: UInt = #line) throws -> T {
    guard let optional else { throw NSError(domain: "GatewayChecks", code: Int(line)) }
    return optional
}
