import Foundation
import XCTest
@testable import PaperRssCore

private struct ReasoningCatalogPort: AIModelPort {
    let json: String
    func data(for request: URLRequest) async throws -> AIModelHTTPResponse {
        AIModelHTTPResponse(statusCode: 200, data: Data(json.utf8))
    }
    func events(for request: URLRequest) async throws -> AIModelEventResponse { throw LLMServiceError.invalidResponse }
}

final class AIReasoningCapabilitiesTests: XCTestCase {
    private func config(_ endpoint: String = "https://api.deepseek.com/v1", _ model: String = "deepseek-v4-flash") -> LLMConfiguration {
        LLMConfiguration(baseURL: endpoint, model: model, temperature: 0.2, targetLanguage: "简体中文", allowInsecureLocalEndpoint: false, providerKind: .customOpenAICompatible)
    }
    private func body(_ config: LLMConfiguration) throws -> [String: Any] {
        let request = try LLMService().makeRequest(prompt: "Test", system: "Test", configuration: config, apiKey: "", stream: false)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }
    func testCustomOfficialDeepSeekCanActuallyDisableAndUseMax() throws {
        var value = config()
        XCTAssertEqual(value.reasoningCapabilities.modes, ["自动", "关闭", "low", "high", "max"])
        value.reasoningMode = "关闭"
        XCTAssertEqual((try body(value)["thinking"] as? [String: String])?["type"], "disabled")
        value.reasoningMode = "max"
        XCTAssertEqual(try body(value)["reasoning_effort"] as? String, "max")
        value.reasoningMode = "自动"
        XCTAssertNil(try body(value)["thinking"])
    }
    func testSameNameOnUnknownGatewayDoesNotInventCapabilities() throws {
        var value = config("https://example.test/v1")
        XCTAssertEqual(value.reasoningCapabilities.modes, ["自动"])
        value.reasoningMode = "关闭"
        XCTAssertThrowsError(try body(value))
        value.reasoningProtocol = .deepSeek
        XCTAssertEqual((try body(value)["thinking"] as? [String: String])?["type"], "disabled")
    }
    func testDashscopeUsesOwnSwitchWithoutFictitiousQwenEfforts() throws {
        var value = config("https://workspace.cn-beijing.maas.aliyuncs.com/compatible-mode/v1", "qwen3.7-flash")
        XCTAssertEqual(value.reasoningCapabilities.modes, ["自动", "关闭", "开启"])
        value.reasoningMode = "关闭"
        XCTAssertEqual(try body(value)["enable_thinking"] as? Bool, false)
        XCTAssertNil(try body(value)["thinking"])
        value.reasoningMode = "low"
        XCTAssertThrowsError(try body(value))
    }
    func testCatalogDistinguishesMissingNullAndMandatoryAndBindsEndpointModel() async throws {
        let port = ReasoningCatalogPort(json: #"{"data":[{"id":"alias","reasoning":{"supported_efforts":["xhigh","high"],"mandatory":false}},{"id":"null","reasoning":{"supported_efforts":null,"mandatory":true}},{"id":"missing","reasoning":{"mandatory":false}}]}"#)
        var value = config("https://openrouter.ai/api/v1", "alias")
        let models = try await LLMService(port: port).fetchModelOptions(configuration: value, apiKey: "")
        value.reasoningMetadata = models[0].reasoningMetadata
        XCTAssertEqual(value.reasoningCapabilities.modes, ["自动", "关闭", "xhigh", "high"])
        value.reasoningMode = "xhigh"
        XCTAssertEqual((try body(value)["reasoning"] as? [String: Any])?["effort"] as? String, "xhigh")
        XCTAssertEqual((try body(value)["provider"] as? [String: Bool])?["require_parameters"], true)
        value.model = "different"
        XCTAssertEqual(value.reasoningCapabilities.modes, ["自动"])
        value.model = "alias"
        value.reasoningMetadata = models[0].reasoningMetadata
        value.baseURL = "https://example.test/v1"
        value.reasoningProtocol = .openRouter
        XCTAssertEqual(value.reasoningCapabilities.modes, ["自动"])
        XCTAssertEqual(models[1].reasoningMetadata?.canDisable, false)
        XCTAssertTrue(models[1].reasoningMetadata?.efforts.contains("low") == true)
        XCTAssertEqual(models[2].reasoningMetadata?.efforts, [])
    }
    func testExpiredCatalogKeepsSavedReasoningUsableUntilRefresh() throws {
        var value = config("https://openrouter.ai/api/v1", "alias")
        let fetchedAt = Date(timeIntervalSinceNow: -90000)
        value.reasoningMetadata = AIReasoningMetadata(
            modelID: "alias", endpoint: value.reasoningEndpoint, fetchedAt: fetchedAt,
            efforts: ["high"], canDisable: true, supportsThinking: true
        )
        value.reasoningMode = "high"
        XCTAssertEqual((try body(value)["reasoning"] as? [String: Any])?["effort"] as? String, "high")
        value.reasoningMode = "关闭"
        XCTAssertEqual((try body(value)["reasoning"] as? [String: Any])?["enabled"] as? Bool, false)
        // 保留原始抓取时间，AppStore 的 24 小时目录刷新仍会触发。
        XCTAssertEqual(value.reasoningMetadata?.fetchedAt, fetchedAt)
        value.model = "different"
        XCTAssertThrowsError(try body(value))
        value.model = "alias"
        value.baseURL = "https://example.test/v1"
        value.reasoningProtocol = .openRouter
        XCTAssertThrowsError(try body(value))
    }
    func testMetadataAndProtocolRoundTripAndRuntimeProjection() throws {
        var model = AIModelOption(id: "alias")
        model.reasoningProtocol = .openRouter
        model.reasoningMetadata = AIReasoningMetadata(modelID: "alias", endpoint: "https://example.test/v1", fetchedAt: Date(), efforts: ["high"], canDisable: false, supportsThinking: true)
        XCTAssertEqual(try JSONDecoder().decode(AIModelOption.self, from: JSONEncoder().encode(model)), model)
        let provider = AIProviderProfile(id: "test", kind: .customOpenAICompatible, name: "Custom", description: "", baseURL: "https://example.test/v1", selectedModelID: "alias", models: [model])
        let runtime = provider.runtimeConfiguration(features: .default)
        XCTAssertEqual(runtime.reasoningCapabilities.modes, ["自动", "high"])
        XCTAssertEqual(try JSONDecoder().decode(LLMConfiguration.self, from: JSONEncoder().encode(runtime)).reasoningMetadata, model.reasoningMetadata)
    }
    func testReasoningProtocolAndRawEffortsChangeCacheIdentity() {
        var first = config("https://generativelanguage.googleapis.com/v1beta/openai", "gemini-3-flash")
        first.reasoningMode = "low"
        var second = first
        second.reasoningMode = "high"
        func fingerprint(_ value: LLMConfiguration) -> String {
            AIExecutionContext(providerID: "custom", providerKind: .customOpenAICompatible, configuration: value).fingerprint(for: .bilingual, promptVersion: 1)
        }
        XCTAssertNotEqual(fingerprint(first), fingerprint(second))
        second = first
        second.reasoningProtocol = .openAI
        XCTAssertNotEqual(fingerprint(first), fingerprint(second))
    }
    func testFixedTemperatureModelsOmitTheFieldRegardlessOfAdapterOrProtocol() throws {
        let fixed = [
            "kimi-k3", "kimi-k2.6", "kimi-k2.7-code", "kimi-k2.7-code-highspeed",
            "kimi-k2.5", "Kimi-K2-thinking-turbo", "moonshotai/kimi-k2.6"
        ]
        for model in fixed {
            var value = config("https://api.moonshot.cn/v1", model)
            value.adaptation = .userMessage
            value.reasoningProtocol = .openAI
            value.reasoningMode = "low"
            let payload = try body(value)
            XCTAssertNil(payload["temperature"], model)
            XCTAssertEqual(payload["reasoning_effort"] as? String, "low", model)
            let overridden = try LLMService().makeRequest(
                prompt: "Test", system: "Test", configuration: value, apiKey: "", stream: false, overrideTemperature: 1
            )
            let overriddenPayload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(overridden.httpBody)) as? [String: Any])
            XCTAssertNil(overriddenPayload["temperature"], model)
        }

        for model in ["moonshot-v1-8k", "kimi-k2-0905-preview", "kimi-latest", "gpt-4o-mini"] {
            let payload = try body(config("https://api.moonshot.cn/v1", model))
            XCTAssertEqual((payload["temperature"] as? NSNumber)?.doubleValue ?? -1, 0.2, accuracy: 0.000_001, model)
            XCTAssertNil(payload["reasoning_effort"], model)
        }

        var gemini = config("https://generativelanguage.googleapis.com/v1beta/openai", "gemini-3-flash")
        XCTAssertNil(try body(gemini)["temperature"])
        gemini.model = "gemini-2.5-flash"
        XCTAssertEqual((try body(gemini)["temperature"] as? NSNumber)?.doubleValue ?? -1, 0.2, accuracy: 0.000_001)
    }

    func testUnusedKimiTemperatureDoesNotSplitCacheIdentity() {
        func fingerprint(_ model: String, _ temperature: Double, endpoint: String = "https://api.moonshot.cn/v1") -> String {
            var value = config(endpoint, model)
            value.temperature = temperature
            return AIExecutionContext(providerID: "custom", providerKind: .customOpenAICompatible, configuration: value)
                .fingerprint(for: .summary, promptVersion: 1)
        }
        for endpoint in [
            "https://api.moonshot.cn/v1", "https://api.moonshot.ai/v1/",
            " HTTPS://API.MOONSHOT.CN:443/v1/ \n", "https://api.moonshot.ai/%76%31"
        ] {
            XCTAssertEqual(fingerprint(" MoonshotAI/Kimi-K2.6 ", 0.2, endpoint: endpoint),
                           fingerprint(" MoonshotAI/Kimi-K2.6 ", 0.9, endpoint: endpoint), endpoint)
        }
        XCTAssertNotEqual(fingerprint("moonshot-v1-8k", 0.2), fingerprint("moonshot-v1-8k", 0.9))
    }

    func testUnknownKimiEndpointsKeepTemperatureAndCacheIdentity() throws {
        let endpoints = [
            "https://models.example.test/v1", "https://openrouter.ai/api/v1",
            "https://api.moonshot.com/v1", "https://api.kimi.ai/v1", "https://api.kimi.com/v1",
            "https://api.moonshot.cn.example.test/v1", "https://api.moonshot.ai.example.test/v1",
            "https://proxy.api.moonshot.cn/v1", "https://api-moonshot.cn/v1",
            "https://api.moonshot.cn@models.example.test/v1",
            "https://models.example.test/v1?upstream=https://api.moonshot.cn/v1",
            "https://api.moonshot.cn:8443/v1", "https://api.moonshot.cn/proxy/v1",
            "https://api.moonshot.cn/V1", "https://api.moonshot.cn",
            "https://api.moonshot.cn//v1", "https://api.moonshot.cn/v1//"
        ]
        for endpoint in endpoints {
            for model in ["kimi-k3", "moonshotai/Kimi-K2.5", "kimi-k2-thinking-turbo"] {
                var value = config(endpoint, model)
                XCTAssertEqual((try body(value)["temperature"] as? NSNumber)?.doubleValue, 0.2, "\(endpoint) \(model)")
                let request = try LLMService().makeRequest(
                    prompt: "Test", system: "Test", configuration: value, apiKey: "", stream: true, overrideTemperature: 0.9
                )
                let overridden = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
                XCTAssertEqual((overridden["temperature"] as? NSNumber)?.doubleValue, 0.9, "\(endpoint) \(model)")
                for kind in AIArtifactKind.allCases {
                    let first = AIExecutionContext(providerID: "custom", providerKind: .customOpenAICompatible, configuration: value)
                        .fingerprint(for: kind, promptVersion: 1)
                    value.temperature = 0.9
                    let second = AIExecutionContext(providerID: "custom", providerKind: .customOpenAICompatible, configuration: value)
                        .fingerprint(for: kind, promptVersion: 1)
                    XCTAssertNotEqual(first, second, "\(endpoint) \(model) \(kind)")
                    value.temperature = 0.2
                }
            }
        }
    }

    func testOfficialLunaAutoOmitsTemperatureAndExplicitOffSendsNone() throws {
        func decode(_ request: URLRequest) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        }
        var value = config("https://api.openai.com/v1", "gpt-6-luna")
        XCTAssertEqual(value.reasoningCapabilities.wireProtocol, .openAI)
        XCTAssertTrue(value.reasoningCapabilities.modes.contains("关闭"))
        XCTAssertTrue(value.supportsDisablingReasoning)

        var payload = try body(value)
        XCTAssertEqual(payload["model"] as? String, "gpt-6-luna")
        XCTAssertNil(payload["temperature"])
        XCTAssertNil(payload["reasoning_effort"])
        XCTAssertNil(payload["thinking"])
        XCTAssertNil(payload["max_tokens"])
        let overriddenAuto = try LLMService().makeRequest(
            prompt: "Test", system: "Test", configuration: value, apiKey: "", stream: false, overrideTemperature: 0.9
        )
        XCTAssertNil(try decode(overriddenAuto)["temperature"])

        value.reasoningMode = "高"
        payload = try body(value)
        XCTAssertEqual(payload["reasoning_effort"] as? String, "high")
        XCTAssertNil(payload["temperature"])

        value.reasoningMode = "关闭"
        payload = try body(value)
        XCTAssertEqual(payload["reasoning_effort"] as? String, "none")
        XCTAssertEqual(try XCTUnwrap(payload["temperature"] as? NSNumber).doubleValue, 0.2, accuracy: 0.000_001)
        XCTAssertNil(payload["thinking"])
        let overriddenOff = try LLMService().makeRequest(
            prompt: "Test", system: "Test", configuration: value, apiKey: "", stream: false, overrideTemperature: 0.9
        )
        XCTAssertEqual(try XCTUnwrap(decode(overriddenOff)["temperature"] as? NSNumber).doubleValue, 0.9, accuracy: 0.000_001)

        value.reasoningMode = "自动"
        let forced = try LLMService().makeRequest(
            prompt: "Test", system: "Test", configuration: value, apiKey: "", stream: false, forceDisableReasoning: true
        )
        let forcedPayload = try decode(forced)
        XCTAssertEqual(forcedPayload["reasoning_effort"] as? String, "none")
        XCTAssertEqual(try XCTUnwrap(forcedPayload["temperature"] as? NSNumber).doubleValue, 0.2, accuracy: 0.000_001)
    }

    func testOfficialLunaPolicyDoesNotLeakToGatewayOrOtherOpenAIModels() throws {
        for endpoint in ["https://api.openai.com:443/v1/", "HTTPS://API.OPENAI.COM/v1"] {
            let payload = try body(config(endpoint, "gpt-6-luna"))
            XCTAssertNil(payload["temperature"], endpoint)
            XCTAssertNil(payload["reasoning_effort"], endpoint)
        }

        var gateway = config("https://gateway.example.test/v1", "gpt-6-luna")
        var payload = try body(gateway)
        XCTAssertEqual(try XCTUnwrap(payload["temperature"] as? NSNumber).doubleValue, 0.2, accuracy: 0.000_001)
        XCTAssertNil(payload["reasoning_effort"])
        gateway.reasoningMode = "关闭"
        XCTAssertThrowsError(try body(gateway))

        for model in ["gpt-6-luna-variant", "gpt-4o-mini"] {
            let other = try body(config("https://api.openai.com/v1", model))
            XCTAssertEqual(try XCTUnwrap(other["temperature"] as? NSNumber).doubleValue, 0.2, accuracy: 0.000_001, model)
            XCTAssertNil(other["reasoning_effort"], model)
        }
    }

    func testLunaFingerprintSharesTemperaturePolicyWithoutChangingOtherModels() {
        func fingerprint(_ value: LLMConfiguration) -> String {
            AIExecutionContext(providerID: "custom", providerKind: .customOpenAICompatible, configuration: value)
                .fingerprint(for: .summary, promptVersion: 1)
        }
        var luna = config("https://api.openai.com/v1", "gpt-6-luna")
        let autoLow = fingerprint(luna)
        luna.temperature = 0.9
        XCTAssertEqual(autoLow, fingerprint(luna), "Luna 自动档不发送温度，指纹不应随温度变化")
        luna.reasoningMode = "关闭"
        luna.temperature = 0.2
        let offLow = fingerprint(luna)
        luna.temperature = 0.9
        XCTAssertNotEqual(offLow, fingerprint(luna), "Luna 关闭时发送温度，指纹应随温度变化")
        XCTAssertNotEqual(autoLow, offLow)

        var mini = config("https://api.openai.com/v1", "gpt-4o-mini")
        let miniLow = fingerprint(mini)
        mini.temperature = 0.9
        XCTAssertNotEqual(miniLow, fingerprint(mini), "非 Luna 官方模型温度指纹保持不变")

        var gemini = config("https://generativelanguage.googleapis.com/v1beta/openai", "gemini-3-flash")
        let geminiLow = fingerprint(gemini)
        gemini.temperature = 0.9
        XCTAssertEqual(geminiLow, fingerprint(gemini), "Gemini 3.x 温度省略策略保持不变")
    }

    func testOfficialLanguageAliasesAndLiteSubset() throws {
        XCTAssertEqual(try LLMService.translationLanguage("zh_tw"), "Traditional Chinese")
        XCTAssertEqual(try LLMService.translationLanguage("繁体中文"), "Traditional Chinese")
        XCTAssertEqual(try LLMService.translationLanguage("nb"), "Norwegian Bokmål")
        XCTAssertEqual(try LLMService.translationLanguage("fa", model: "qwen-mt-lite"), "Persian")
        XCTAssertThrowsError(try LLMService.translationLanguage("nb", model: "qwen-mt-lite"))
        XCTAssertThrowsError(try LLMService.translationLanguage("unknown-code"))
    }
    func testMTIgnoresStaleReasoningAndRejectsTruncation() async throws {
        var value = config("https://example.test/v1", "qwen-mt-flash")
        value.reasoningMode = "低"
        XCTAssertEqual(value.reasoningCapabilities.source, "不适用")
        let port = ReasoningCatalogPort(json: #"{"choices":[{"message":{"content":"部分译文"},"finish_reason":"length"}]}"#)
        do {
            _ = try await LLMService(port: port).translate(paragraph: "Example", configuration: value, apiKey: "")
            XCTFail("截断不能被保存为完整译文")
        } catch LLMServiceError.truncatedResponse {} catch { XCTFail("Unexpected: \(error)") }
    }
}
