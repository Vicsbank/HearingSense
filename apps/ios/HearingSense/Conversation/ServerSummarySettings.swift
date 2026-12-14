#if DEBUG
import ConversationUnderstanding
import Foundation
import Security

/// The user's choice to have summaries written by a model behind an HTTP API: a cloud model, or
/// one they run on their own Mac on the local network. Off by default. Server address, format and
/// model are plain preferences; the API key lives in the Keychain (this device only, never synced
/// or backed up) and is never logged.
///
/// Debug builds only: see `ServerSummarySettingsView`.
nonisolated enum ServerSummarySettings {
    static let enabledKey = "hs.serverSummaries.enabled"
    static let formatKey = "hs.serverSummaries.format"
    static let baseURLKey = "hs.serverSummaries.baseURL"
    static let modelKey = "hs.serverSummaries.model"
    private static let keychainService = "HearingSense.SummaryServerAPIKey"
    private static let keychainAccount = "default"

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    @Sendable static func isEnabledNow() -> Bool { isEnabled }

    static var format: RemoteSummarizationEngine.APIFormat {
        UserDefaults.standard.string(forKey: formatKey).flatMap(RemoteSummarizationEngine.APIFormat.init(rawValue:))
            ?? .openAICompatible
    }

    /// The configuration from the stored preferences, or nil when the address or model is not usable.
    static var configuration: RemoteSummarizationEngine.Configuration? {
        let defaults = UserDefaults.standard
        guard let address = defaults.string(forKey: baseURLKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: address), let scheme = url.scheme, ["http", "https"].contains(scheme), url.host() != nil,
              let model = defaults.string(forKey: modelKey)?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty
        else { return nil }
        return RemoteSummarizationEngine.Configuration(format: format, baseURL: url, model: model)
    }

    /// The engine for the stored settings; nil when server summaries are off or not set up.
    static func makeEngine() -> RemoteSummarizationEngine? {
        guard isEnabled, let configuration else { return nil }
        return RemoteSummarizationEngine(configuration: configuration, isEnabled: isEnabledNow, apiKey: storedAPIKey)
    }

    // MARK: API key (Keychain)

    @Sendable static func storedAPIKey() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty
        else { return nil }
        return key
    }

    /// Stores the key (replacing an earlier one); an empty string removes it.
    @discardableResult
    static func setAPIKey(_ key: String) -> Bool {
        SecItemDelete(baseQuery as CFDictionary)
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        var attributes = baseQuery
        attributes[kSecValueData as String] = Data(trimmed.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    private static var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: keychainService,
         kSecAttrAccount as String: keychainAccount]
    }
}
#endif
