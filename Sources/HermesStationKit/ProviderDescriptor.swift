import Foundation

public enum ProviderAuthType: Equatable, Sendable {
    case apiKey
    case oauth
    case mixed
}

/// Provider → env-var contract mapping.
///
/// 铁律边界说明：这里只保留「稳定契约」（哪个 provider 的 API key/base URL 写到哪个
/// .env 变量），不承载会腐烂的目录数据（模型 ID 推荐等已在 Phase 3 移除，交给
/// Hermes 本体和驻站 agent）。
public struct HermesProviderDescriptor: Identifiable, Equatable, Sendable {
    public let id: String
    public let displayName: String
    public let apiKeyEnvVars: [String]
    public let baseURLEnvVar: String?
    public let authType: ProviderAuthType

    public init(id: String, displayName: String, apiKeyEnvVars: [String], baseURLEnvVar: String?, authType: ProviderAuthType) {
        self.id = id
        self.displayName = displayName
        self.apiKeyEnvVars = apiKeyEnvVars
        self.baseURLEnvVar = baseURLEnvVar
        self.authType = authType
    }

    public var primaryAPIKeyEnvVar: String? {
        apiKeyEnvVars.first
    }

    public var apiKeyStorageDescription: String {
        if let envVar = primaryAPIKeyEnvVar {
            return ".env → \(envVar)"
        }
        return "Managed outside .env via auth/login"
    }

    public var baseURLStorageDescription: String {
        if id == "custom" {
            return "config.yaml → model.base_url"
        }
        if let envVar = baseURLEnvVar {
            return ".env → \(envVar)"
        }
        return "config.yaml → model.base_url"
    }

    public static let knownProviders: [HermesProviderDescriptor] = [
        .init(id: "custom", displayName: "Custom / OpenAI-compatible", apiKeyEnvVars: ["OPENAI_API_KEY"], baseURLEnvVar: nil, authType: .apiKey),
        .init(id: "openrouter", displayName: "OpenRouter", apiKeyEnvVars: ["OPENROUTER_API_KEY"], baseURLEnvVar: "OPENROUTER_BASE_URL", authType: .apiKey),
        .init(id: "anthropic", displayName: "Anthropic", apiKeyEnvVars: ["ANTHROPIC_API_KEY", "ANTHROPIC_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN"], baseURLEnvVar: nil, authType: .apiKey),
        .init(id: "gemini", displayName: "Google AI Studio", apiKeyEnvVars: ["GOOGLE_API_KEY", "GEMINI_API_KEY"], baseURLEnvVar: "GEMINI_BASE_URL", authType: .apiKey),
        .init(id: "zai", displayName: "Z.AI / GLM", apiKeyEnvVars: ["GLM_API_KEY", "ZAI_API_KEY", "Z_AI_API_KEY"], baseURLEnvVar: "GLM_BASE_URL", authType: .apiKey),
        .init(id: "kimi-coding", displayName: "Kimi / Moonshot", apiKeyEnvVars: ["KIMI_API_KEY"], baseURLEnvVar: "KIMI_BASE_URL", authType: .apiKey),
        .init(id: "minimax", displayName: "MiniMax", apiKeyEnvVars: ["MINIMAX_API_KEY"], baseURLEnvVar: "MINIMAX_BASE_URL", authType: .apiKey),
        .init(id: "minimax-cn", displayName: "MiniMax (China)", apiKeyEnvVars: ["MINIMAX_CN_API_KEY"], baseURLEnvVar: "MINIMAX_CN_BASE_URL", authType: .apiKey),
        .init(id: "alibaba", displayName: "Alibaba / DashScope", apiKeyEnvVars: ["DASHSCOPE_API_KEY"], baseURLEnvVar: "DASHSCOPE_BASE_URL", authType: .apiKey),
        .init(id: "xai", displayName: "xAI", apiKeyEnvVars: ["XAI_API_KEY"], baseURLEnvVar: "XAI_BASE_URL", authType: .apiKey),
        .init(id: "ai-gateway", displayName: "AI Gateway", apiKeyEnvVars: ["AI_GATEWAY_API_KEY"], baseURLEnvVar: "AI_GATEWAY_BASE_URL", authType: .apiKey),
        .init(id: "opencode-zen", displayName: "OpenCode Zen", apiKeyEnvVars: ["OPENCODE_ZEN_API_KEY"], baseURLEnvVar: "OPENCODE_ZEN_BASE_URL", authType: .apiKey),
        .init(id: "opencode-go", displayName: "OpenCode Go", apiKeyEnvVars: ["OPENCODE_GO_API_KEY"], baseURLEnvVar: "OPENCODE_GO_BASE_URL", authType: .apiKey),
        .init(id: "kilocode", displayName: "Kilo Code", apiKeyEnvVars: ["KILOCODE_API_KEY"], baseURLEnvVar: "KILOCODE_BASE_URL", authType: .apiKey),
        .init(id: "huggingface", displayName: "Hugging Face", apiKeyEnvVars: ["HF_TOKEN"], baseURLEnvVar: "HF_BASE_URL", authType: .apiKey),
        .init(id: "xiaomi", displayName: "Xiaomi MiMo", apiKeyEnvVars: ["XIAOMI_API_KEY"], baseURLEnvVar: "XIAOMI_BASE_URL", authType: .apiKey),
        .init(id: "nous", displayName: "Nous Portal", apiKeyEnvVars: [], baseURLEnvVar: nil, authType: .oauth),
        .init(id: "openai-codex", displayName: "OpenAI Codex", apiKeyEnvVars: [], baseURLEnvVar: nil, authType: .oauth),
        .init(id: "qwen-oauth", displayName: "Qwen OAuth", apiKeyEnvVars: [], baseURLEnvVar: nil, authType: .oauth),
        .init(id: "copilot", displayName: "GitHub Copilot", apiKeyEnvVars: ["COPILOT_GITHUB_TOKEN", "GH_TOKEN", "GITHUB_TOKEN"], baseURLEnvVar: nil, authType: .mixed),
        .init(id: "copilot-acp", displayName: "GitHub Copilot ACP", apiKeyEnvVars: [], baseURLEnvVar: "COPILOT_ACP_BASE_URL", authType: .apiKey),
        .init(id: "arcee", displayName: "Arcee AI", apiKeyEnvVars: ["ARCEEAI_API_KEY"], baseURLEnvVar: "ARCEEAI_BASE_URL", authType: .apiKey),
    ]

    private static let aliases: [String: String] = [
        "openai": "custom",
        "openai-compatible": "custom",
        "openai compatible": "custom",
        "openai_compatible": "custom",
        "google": "gemini",
        "google-ai-studio": "gemini",
        "google ai studio": "gemini",
        "glm": "zai",
        "z.ai": "zai",
        "moonshot": "kimi-coding",
        "kimi": "kimi-coding",
        "dashscope": "alibaba",
        "minimax_china": "minimax-cn",
        "minimax-china": "minimax-cn"
    ]

    public static func resolve(_ providerID: String) -> HermesProviderDescriptor? {
        let normalized = providerID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let canonical = aliases[normalized] ?? normalized
        return knownProviders.first { $0.id == canonical }
    }

    public static func suggestedCanonicalID(for providerID: String) -> String? {
        let normalized = providerID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return aliases[normalized]
    }
}
