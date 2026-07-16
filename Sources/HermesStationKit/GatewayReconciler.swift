import Foundation

/// 网关进程真相对账：launchd PID、pidfile、活进程列表、gateway_state.json 四个来源
/// 可能互相矛盾，这里给出唯一的权威判定。全仓最"铁"的逻辑，必须保持纯函数且有单测。
public enum GatewayReconciler {
    /// 权威 PID 判定优先级：
    /// 1. launchd 报告的 PID 且确实活着
    /// 2. pidfile 记录的 PID 且确实活着
    /// 3. launchd 报告的 PID（即使不在活进程列表——ps 可能过滤失误）
    /// 4. pidfile 记录的 PID
    /// 5. 唯一存活的网关进程
    public static func resolveAuthoritativeGatewayPID(
        launchdPID: Int?,
        liveGatewayPIDs: [Int],
        pidFilePID: Int?
    ) -> Int? {
        if let launchdPID, liveGatewayPIDs.contains(launchdPID) {
            return launchdPID
        }
        if let pidFilePID, liveGatewayPIDs.contains(pidFilePID) {
            return pidFilePID
        }
        if let launchdPID {
            return launchdPID
        }
        if let pidFilePID {
            return pidFilePID
        }
        if liveGatewayPIDs.count == 1 {
            return liveGatewayPIDs.first
        }
        return nil
    }

    /// gateway_state.json 是否已经不可信（进程换代但状态文件没跟上）。
    /// 返回 nil 表示可信；否则返回人类可读的失效原因。
    public static func computeRuntimeStaleReason(
        runtime: RuntimeStatus?,
        authoritativeGatewayPID: Int?
    ) -> String? {
        guard let runtime else { return authoritativeGatewayPID == nil ? nil : "gateway_state.json missing" }
        guard let authoritativeGatewayPID else { return nil }
        if runtime.pid != authoritativeGatewayPID {
            let runtimePID = runtime.pid.map(String.init) ?? "nil"
            return "gateway_state.json pid=\(runtimePID), live pid=\(authoritativeGatewayPID)"
        }
        if runtime.gatewayState?.lowercased() != "running" {
            return "gateway_state.json says \(runtime.gatewayState ?? "unknown") while process is alive"
        }
        return nil
    }
}
