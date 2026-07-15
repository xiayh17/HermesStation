import Testing
import Foundation
@testable import HermesStationKit

private func runtime(pid: Int?, state: String?) -> RuntimeStatus {
    var fields: [String] = []
    if let pid { fields.append("\"pid\": \(pid)") }
    if let state { fields.append("\"gateway_state\": \"\(state)\"") }
    fields.append("\"platforms\": {}")
    let json = "{\(fields.joined(separator: ","))}"
    return try! JSONDecoder().decode(RuntimeStatus.self, from: Data(json.utf8))
}

@Suite("GatewayReconciler — 权威 PID 判定")
struct AuthoritativePIDTests {
    @Test("launchd PID 活着 → 直接采用")
    func launchdAlive() {
        #expect(GatewayReconciler.resolveAuthoritativeGatewayPID(launchdPID: 10, liveGatewayPIDs: [10, 20], pidFilePID: 20) == 10)
    }

    @Test("launchd 死、pidfile 活 → 用 pidfile")
    func pidFileAlive() {
        #expect(GatewayReconciler.resolveAuthoritativeGatewayPID(launchdPID: 99, liveGatewayPIDs: [20], pidFilePID: 20) == 20)
    }

    @Test("都不在活列表 → launchd 优先于 pidfile")
    func neitherAlive() {
        #expect(GatewayReconciler.resolveAuthoritativeGatewayPID(launchdPID: 99, liveGatewayPIDs: [], pidFilePID: 88) == 99)
        #expect(GatewayReconciler.resolveAuthoritativeGatewayPID(launchdPID: nil, liveGatewayPIDs: [], pidFilePID: 88) == 88)
    }

    @Test("无 launchd/pidfile：唯一活进程即权威，多个则放弃判定")
    func liveFallback() {
        #expect(GatewayReconciler.resolveAuthoritativeGatewayPID(launchdPID: nil, liveGatewayPIDs: [42], pidFilePID: nil) == 42)
        #expect(GatewayReconciler.resolveAuthoritativeGatewayPID(launchdPID: nil, liveGatewayPIDs: [42, 43], pidFilePID: nil) == nil)
        #expect(GatewayReconciler.resolveAuthoritativeGatewayPID(launchdPID: nil, liveGatewayPIDs: [], pidFilePID: nil) == nil)
    }
}

@Suite("GatewayReconciler — runtime 失效判定")
struct StaleReasonTests {
    @Test("状态文件缺失但进程活着 → missing")
    func missingFile() {
        let reason = GatewayReconciler.computeRuntimeStaleReason(runtime: nil, authoritativeGatewayPID: 42)
        #expect(reason == "gateway_state.json missing")
    }

    @Test("状态文件缺失且无进程 → 不算失效")
    func missingFileNoProcess() {
        #expect(GatewayReconciler.computeRuntimeStaleReason(runtime: nil, authoritativeGatewayPID: nil) == nil)
    }

    @Test("PID 不一致 → 报告新旧 PID")
    func pidMismatch() {
        let reason = GatewayReconciler.computeRuntimeStaleReason(runtime: runtime(pid: 10, state: "running"), authoritativeGatewayPID: 42)
        #expect(reason == "gateway_state.json pid=10, live pid=42")
    }

    @Test("PID 一致但状态非 running → 报告矛盾")
    func stateMismatch() {
        let reason = GatewayReconciler.computeRuntimeStaleReason(runtime: runtime(pid: 42, state: "stopped"), authoritativeGatewayPID: 42)
        #expect(reason == "gateway_state.json says stopped while process is alive")
    }

    @Test("PID 一致且 running（大小写不敏感）→ 可信")
    func healthy() {
        #expect(GatewayReconciler.computeRuntimeStaleReason(runtime: runtime(pid: 42, state: "Running"), authoritativeGatewayPID: 42) == nil)
    }

    @Test("有状态文件但无权威进程 → 不判失效（交给 serviceStatus 判 stopped）")
    func fileWithoutProcess() {
        #expect(GatewayReconciler.computeRuntimeStaleReason(runtime: runtime(pid: 10, state: "running"), authoritativeGatewayPID: nil) == nil)
    }
}
