import Testing
import Foundation
@testable import HermesStationKit

@Suite("HermesCLIAdapter — tools list 文本解析（golden，待上游 --json 后删除）")
struct ToolsListParsingTests {
    @Test("分段、启用状态、label 保留空格")
    func basic() {
        let output = """
        Built-in toolsets:
          ✓ enabled  web        Web search and extraction
          ✗ disabled computer   Computer use (screen control)
        Plugin toolsets:
          ✓ enabled  xitter     X/Twitter tools
        """
        let entries = HermesCLIAdapter.parseToolsList(output)
        #expect(entries.count == 3)
        #expect(entries[0].name == "web")
        #expect(entries[0].isEnabled)
        #expect(entries[0].sectionTitle == "Built-in toolsets")
        // label 保留 maxSplits 剩余段的原始空白；detail 才是 trim 后的展示值
        #expect(entries[0].detail == "Web search and extraction")
        #expect(entries[1].name == "computer")
        #expect(!entries[1].isEnabled)
        #expect(entries[2].sectionTitle == "Plugin toolsets")
    }

    @Test("非条目行与 CRLF 被忽略")
    func noise() {
        let output = "Toolsets:\r\nsome header text\r\n  ✓ enabled files File operations\r\n\r\n"
        let entries = HermesCLIAdapter.parseToolsList(output)
        #expect(entries.count == 1)
        #expect(entries[0].name == "files")
    }

    @Test("状态词不合法的行被跳过")
    func invalidState() {
        let output = "  ✓ activated files File operations"
        #expect(HermesCLIAdapter.parseToolsList(output).isEmpty)
    }
}
