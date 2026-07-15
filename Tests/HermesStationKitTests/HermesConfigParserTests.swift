import Testing
import Foundation
@testable import HermesStationKit

@Suite("HermesConfigParser — config.yaml 子集")
struct ConfigParserTests {
    @Test("嵌套映射压平为点分键，注释与空行被忽略")
    func nestedMapping() {
        let yaml = """
        # Hermes config
        model:
          provider: anthropic
          default: claude-sonnet-4-20250514
          base_url: "https://api.kimi.com/coding/"

        terminal:
          cwd: /Users/me/work

        smart_model_routing:
          enabled: true
          cheap_model:
            provider: gemini
            model: gemini-2.0-flash
        """
        let values = HermesConfigParser.configValues(fromText: yaml)
        #expect(values["model.provider"] == "anthropic")
        #expect(values["model.default"] == "claude-sonnet-4-20250514")
        #expect(values["model.base_url"] == "https://api.kimi.com/coding/")
        #expect(values["terminal.cwd"] == "/Users/me/work")
        #expect(values["smart_model_routing.enabled"] == "true")
        #expect(values["smart_model_routing.cheap_model.provider"] == "gemini")
        #expect(values["smart_model_routing.cheap_model.model"] == "gemini-2.0-flash")
    }

    @Test("单引号/双引号剥离，未闭合引号保留原样")
    func quoteHandling() {
        #expect(HermesConfigParser.cleanValue("\"hello\"") == "hello")
        #expect(HermesConfigParser.cleanValue("'world'") == "world")
        #expect(HermesConfigParser.cleanValue("\"unbalanced") == "\"unbalanced")
        #expect(HermesConfigParser.cleanValue("plain") == "plain")
        #expect(HermesConfigParser.cleanValue("x") == "x")
    }

    @Test("回缩进时正确弹出 section 栈")
    func sectionPop() {
        let yaml = """
        a:
          b: 1
        c:
          d: 2
          e:
            f: 3
          g: 4
        h: 5
        """
        let values = HermesConfigParser.configValues(fromText: yaml)
        #expect(values["a.b"] == "1")
        #expect(values["c.d"] == "2")
        #expect(values["c.e.f"] == "3")
        #expect(values["c.g"] == "4")
        #expect(values["h"] == "5")
    }

    @Test("custom_providers 块列表解析 + 去重 + 排序")
    func customProviders() {
        let yaml = """
        model:
          provider: custom
        custom_providers:
          - name: zeta
            base_url: https://zeta.example/v1
            api_key: "sk-zeta"
          - name: alpha
            base_url: https://alpha.example/v1
            api_key: sk-alpha
          - name: zeta
            base_url: https://dup.example
            api_key: dup
        other: x
        """
        let providers = HermesConfigParser.customProviders(fromConfigText: yaml)
        #expect(providers.count == 2)
        #expect(providers[0].name == "alpha")
        #expect(providers[0].apiKey == "sk-alpha")
        #expect(providers[1].name == "zeta")
        #expect(providers[1].baseURL == "https://zeta.example/v1")
    }

    @Test("布尔与整数解析")
    func scalars() {
        #expect(HermesConfigParser.parseBoolean("true"))
        #expect(HermesConfigParser.parseBoolean("Yes"))
        #expect(HermesConfigParser.parseBoolean("1"))
        #expect(!HermesConfigParser.parseBoolean("false"))
        #expect(!HermesConfigParser.parseBoolean(nil))
        #expect(HermesConfigParser.parseInteger(" 42 ") == 42)
        #expect(HermesConfigParser.parseInteger("x") == nil)
        #expect(HermesConfigParser.parseInteger(nil) == nil)
    }
}

@Suite("HermesConfigParser — .env")
struct EnvParserTests {
    @Test("基本 KEY=VALUE、引号、注释、export 前缀")
    func basics() {
        let env = """
        # secrets
        ANTHROPIC_API_KEY=sk-ant-123
        KIMI_BASE_URL="https://api.kimi.com/coding/v1"
        EMPTY=
        export GLM_API_KEY='glm-456'
        SPACED = should-keep
        """
        let values = HermesConfigParser.envValues(fromText: env)
        #expect(values["ANTHROPIC_API_KEY"] == "sk-ant-123")
        #expect(values["KIMI_BASE_URL"] == "https://api.kimi.com/coding/v1")
        #expect(values["EMPTY"] == "")
        #expect(values["GLM_API_KEY"] == "glm-456")
        #expect(values["SPACED"] == "should-keep")
    }

    @Test("值中包含等号时只按第一个等号切分")
    func equalsInValue() {
        let values = HermesConfigParser.envValues(fromText: "URL=https://x.example/?a=1&b=2")
        #expect(values["URL"] == "https://x.example/?a=1&b=2")
    }
}
