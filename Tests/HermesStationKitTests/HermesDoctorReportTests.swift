import Testing
import Foundation
@testable import HermesStationKit

@Suite("HermesDoctorReport — doctor 文本解析（golden，待上游 --json 后删除）")
struct DoctorReportTests {
    @Test("全部通过")
    func allClean() {
        let output = """
        ◆ Configuration
        ✓ config.yaml valid
        ✓ .env present (3 keys)
        ◆ Dependencies
        ✓ node v22.1.0
        All checks passed.
        """
        let report = HermesDoctorReport.parse(output: output, exitStatus: 0, profileName: "yong")
        #expect(report.status == .clean)
        #expect(report.issueCount == 0)
        #expect(report.checks.count == 3)
        #expect(report.checks[0].section == "Configuration")
        #expect(report.checks[1].detail == "(3 keys)")
        #expect(report.summary == "All checks passed.")
    }

    @Test("发现问题 + 警告与失败标记")
    func issuesFound() {
        let output = """
        ◆ Gateway
        ✗ gateway service not loaded
        ⚠ stale pidfile (pid 999)
        → run hermes gateway install
        Found 2 issue(s).
        """
        let report = HermesDoctorReport.parse(output: output, exitStatus: 0, profileName: "yong")
        #expect(report.status == .needsAttention)
        #expect(report.issueCount == 2)
        let states = report.checks.map(\.state)
        #expect(states.contains(.failure))
        #expect(states.contains(.warning))
        #expect(states.contains(.info))
    }

    @Test("--fix 修复计数与手动遗留计数")
    func fixedCounts() {
        let output = """
        ◆ Repairs
        ✓ created missing sessions dir
        Fixed 3 issue(s). 1 issue(s) require manual attention.
        """
        let report = HermesDoctorReport.parse(output: output, exitStatus: 0, profileName: "p")
        #expect(report.fixedCount == 3)
        #expect(report.issueCount == 1)
        #expect(report.checks.first?.state == .fixed)
        #expect(report.status == .needsAttention)
    }

    @Test("ANSI 转义被剥离")
    func ansiStripped() {
        let output = "\u{001B}[32m✓\u{001B}[0m colored check"
        let report = HermesDoctorReport.parse(output: output, exitStatus: 0, profileName: "p")
        #expect(report.checks.count == 1)
        #expect(report.checks[0].title == "colored check")
    }

    @Test("非零退出码优先判 failed")
    func nonzeroExit() {
        let report = HermesDoctorReport.parse(output: "boom", exitStatus: 2, profileName: "p")
        #expect(report.status == .failed)
    }

    @Test("重复 check 去重")
    func dedup() {
        let output = """
        ✓ same check
        ✓ same check
        """
        let report = HermesDoctorReport.parse(output: output, exitStatus: 0, profileName: "p")
        #expect(report.checks.count == 1)
    }
}
