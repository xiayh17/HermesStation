import Testing
import Foundation
@testable import HermesStationKit

private func makeTempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appending(path: "credstore-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private let anthropic = HermesProviderDescriptor.resolve("anthropic")

@Suite("CredentialStore — auth.json 受控写入")
struct CredentialStoreTests {
    @Test("空文件场景：补建条目 + 不产生备份")
    func createsEntry() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = CredentialStore(
            authStoreURL: dir.appending(path: "auth.json"),
            backupDirectory: dir.appending(path: "backups")
        )

        let outcome = try store.syncCredentialPoolBaseURL(
            providerID: "anthropic",
            desiredBaseURL: "https://api.kimi.com/coding",
            apiKey: "sk-test",
            descriptor: anthropic
        )
        #expect(outcome.changed)
        #expect(outcome.backupPath == nil)

        let root = try JSONSerialization.jsonObject(
            with: Data(contentsOf: dir.appending(path: "auth.json"))
        ) as! [String: Any]
        let pool = root["credential_pool"] as! [String: Any]
        let entries = pool["anthropic"] as! [[String: Any]]
        #expect(entries.count == 1)
        #expect(entries[0]["base_url"] as? String == "https://api.kimi.com/coding")
        #expect(entries[0]["access_token"] as? String == "sk-test")
        #expect(entries[0]["source"] as? String == "env:ANTHROPIC_API_KEY")
        #expect(root["version"] as? Int == 1)
    }

    @Test("更新 base_url 时保留未知字段并生成备份")
    func preservesUnknownFieldsAndBacksUp() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let authURL = dir.appending(path: "auth.json")
        let existing: [String: Any] = [
            "version": 3,
            "hermes_future_field": ["keep": "me"],
            "credential_pool": [
                "anthropic": [
                    [
                        "id": "abc123",
                        "label": "ANTHROPIC_API_KEY",
                        "source": "env:ANTHROPIC_API_KEY",
                        "base_url": "https://old.example",
                        "access_token": "sk-old",
                        "request_count": 42,
                        "unknown_entry_field": true,
                    ]
                ]
            ],
        ]
        try JSONSerialization.data(withJSONObject: existing).write(to: authURL)

        let store = CredentialStore(authStoreURL: authURL, backupDirectory: dir.appending(path: "backups"))
        let outcome = try store.syncCredentialPoolBaseURL(
            providerID: "anthropic",
            desiredBaseURL: "https://new.example",
            apiKey: "",
            descriptor: anthropic
        )
        #expect(outcome.changed)
        #expect(outcome.backupPath != nil)
        #expect(FileManager.default.fileExists(atPath: outcome.backupPath!))

        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: authURL)) as! [String: Any]
        #expect((root["hermes_future_field"] as? [String: Any])?["keep"] as? String == "me")
        #expect(root["version"] as? Int == 3)
        let entries = (root["credential_pool"] as! [String: Any])["anthropic"] as! [[String: Any]]
        #expect(entries[0]["base_url"] as? String == "https://new.example")
        #expect(entries[0]["access_token"] as? String == "sk-old")
        #expect(entries[0]["unknown_entry_field"] as? Bool == true)
        #expect(entries[0]["request_count"] as? Int == 42)
    }

    @Test("已一致时不写文件、不备份")
    func alreadyInSync() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let authURL = dir.appending(path: "auth.json")
        let existing: [String: Any] = [
            "credential_pool": [
                "anthropic": [
                    ["id": "a", "label": "ANTHROPIC_API_KEY", "source": "env:ANTHROPIC_API_KEY", "base_url": "https://same.example", "access_token": "sk"]
                ]
            ]
        ]
        try JSONSerialization.data(withJSONObject: existing).write(to: authURL)
        let before = try Data(contentsOf: authURL)

        let store = CredentialStore(authStoreURL: authURL, backupDirectory: dir.appending(path: "backups"))
        let outcome = try store.syncCredentialPoolBaseURL(
            providerID: "anthropic",
            desiredBaseURL: "https://same.example",
            apiKey: "",
            descriptor: anthropic
        )
        #expect(!outcome.changed)
        #expect(try Data(contentsOf: authURL) == before)
        #expect(!FileManager.default.fileExists(atPath: dir.appending(path: "backups").path))
    }

    @Test("现存文件损坏时拒绝写入（不再静默清空）")
    func refusesCorruptFile() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let authURL = dir.appending(path: "auth.json")
        try Data("NOT JSON {{{".utf8).write(to: authURL)

        let store = CredentialStore(authStoreURL: authURL, backupDirectory: dir.appending(path: "backups"))
        #expect(throws: CredentialStoreError.self) {
            try store.syncCredentialPoolBaseURL(
                providerID: "anthropic",
                desiredBaseURL: "https://x.example",
                apiKey: "sk",
                descriptor: anthropic
            )
        }
        // 原文件未被破坏
        #expect(try String(contentsOf: authURL, encoding: .utf8) == "NOT JSON {{{")
    }
}
