import Foundation

/// 从 config.yaml 的 `custom_providers:` 列表解析出的条目。
public struct ParsedCustomProvider: Equatable, Sendable {
    public let name: String
    public let baseURL: String
    public let apiKey: String

    public init(name: String, baseURL: String, apiKey: String) {
        self.name = name
        self.baseURL = baseURL
        self.apiKey = apiKey
    }
}

/// Hermes 配置文件（config.yaml / .env）的**只读**解析器。
///
/// 契约说明（docs/REFACTOR_PLAN.md §3.3）：
/// - 写路径永远委托 `hermes config set`，本类型不做任何写入；
/// - 这里是全仓唯一允许解析这两种文本格式的地方，行为由 golden tests 锁定；
/// - 解析器只覆盖 Hermes 实际产出的 YAML 子集（缩进映射 + `custom_providers` 块列表），
///   遇到子集之外的结构宁可丢键也不猜测——语义级的容错交给驻站 agent。
public enum HermesConfigParser {
    /// 将 YAML 的嵌套映射压平成 `a.b.c` 点分键。
    public static func configValues(from url: URL) -> [String: String] {
        guard let content = readText(at: url) else { return [:] }
        return configValues(fromText: content)
    }

    public static func configValues(fromText content: String) -> [String: String] {
        var values: [String: String] = [:]
        var sections: [(indent: Int, key: String)] = []

        for rawLine in content.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            let indent = line.prefix { $0 == " " }.count
            guard let colon = trimmed.firstIndex(of: ":") else { continue }

            let key = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces)
            let valueStart = trimmed.index(after: colon)
            let rawValue = String(trimmed[valueStart...]).trimmingCharacters(in: .whitespaces)

            while let last = sections.last, indent <= last.indent {
                sections.removeLast()
            }

            if rawValue.isEmpty {
                sections.append((indent, key))
                continue
            }

            let path = (sections.map(\.key) + [key]).joined(separator: ".")
            values[path] = cleanValue(rawValue)
        }

        return values
    }

    public static func envValues(from url: URL) -> [String: String] {
        guard let content = readText(at: url) else { return [:] }
        return envValues(fromText: content)
    }

    public static func envValues(fromText content: String) -> [String: String] {
        var values: [String: String] = [:]
        for rawLine in content.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = String(rawLine).trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("export ") {
                line = String(line.dropFirst("export ".count)).trimmingCharacters(in: .whitespaces)
            }
            let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let key = parts.first, !key.isEmpty else { continue }
            let value = parts.count > 1 ? String(parts[1]) : ""
            values[String(key).trimmingCharacters(in: .whitespaces)] = cleanValue(value)
        }
        return values
    }

    public static func customProviders(fromConfigText rawConfig: String) -> [ParsedCustomProvider] {
        let lines = rawConfig.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var insideSection = false
        var sectionIndent = 0
        var providers: [ParsedCustomProvider] = []
        var currentName = ""
        var currentBaseURL = ""
        var currentAPIKey = ""

        func flushCurrent() {
            let name = currentName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }
            providers.append(
                ParsedCustomProvider(
                    name: name,
                    baseURL: currentBaseURL.trimmingCharacters(in: .whitespacesAndNewlines),
                    apiKey: currentAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            )
            currentName = ""
            currentBaseURL = ""
            currentAPIKey = ""
        }

        func assign(key: String, value: String) {
            switch key.trimmingCharacters(in: .whitespacesAndNewlines) {
            case "name":
                currentName = cleanValue(value)
            case "base_url":
                currentBaseURL = cleanValue(value)
            case "api_key":
                currentAPIKey = cleanValue(value)
            default:
                break
            }
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                continue
            }

            let indent = line.prefix { $0 == " " }.count

            if !insideSection {
                if trimmed == "custom_providers:" {
                    insideSection = true
                    sectionIndent = indent
                }
                continue
            }

            if indent <= sectionIndent {
                flushCurrent()
                break
            }

            let itemBody: String
            if trimmed.hasPrefix("- ") {
                flushCurrent()
                itemBody = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            } else {
                itemBody = trimmed
            }

            guard let colon = itemBody.firstIndex(of: ":") else {
                continue
            }
            let key = String(itemBody[..<colon])
            let rawValue = String(itemBody[itemBody.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            assign(key: key, value: rawValue)
        }

        if insideSection {
            flushCurrent()
        }

        var seen: Set<String> = []
        return providers.filter { provider in
            guard !seen.contains(provider.name) else { return false }
            seen.insert(provider.name)
            return true
        }
        .sorted { $0.name < $1.name }
    }

    public static func cleanValue(_ raw: String) -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count >= 2 else { return value }
        if (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
            return String(value.dropFirst().dropLast())
        }
        return value
    }

    public static func parseBoolean(_ raw: String?) -> Bool {
        guard let raw else { return false }
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "true", "yes", "on":
            return true
        default:
            return false
        }
    }

    public static func parseInteger(_ raw: String?) -> Int? {
        guard let raw else { return nil }
        return Int(raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public static func readText(at url: URL) -> String? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        if let text = try? String(contentsOf: url, encoding: .utf8) {
            return text
        }
        return try? String(contentsOf: url, encoding: .isoLatin1)
    }
}
