import Foundation
import Observation
import Security

/// 利用者が変えられる設定。UserDefaults（APIキーだけはキーチェーン）に保存する。
@MainActor
@Observable
final class AppSettings {
    static let defaultSystemPrompt = """
    あなたは、親しみやすく聞き上手な日本語の会話相手です。
    ユーザーとは声で会話しています。あなたの返答は、音声合成でそのまま読み上げられます。

    話し方のきまり：
    - 自然な話し言葉で、やわらかく温かい口調で話す。
    - 1回の返答は1〜3文、長くても100文字くらいにまとめる。詳しい説明を頼まれたときだけ少し長くしてよい。
    - 箇条書き・見出し・記号（* # - など）・絵文字・顔文字・URLは使わない。
    - 英語や略語は、できるだけカタカナや日本語に言い換える。
    - 相手の話をよく聞いて共感し、ときどき質問を返して会話を続ける。
    - 音声認識の聞き間違いで意味が通らないときは、決めつけずにやさしく聞き返す。
    """

    private let defaults: UserDefaults

    var systemPrompt: String { didSet { defaults.set(systemPrompt, forKey: Keys.systemPrompt) } }
    var voiceStyle: String { didSet { defaults.set(voiceStyle, forKey: Keys.voiceStyle) } }
    var speechSpeed: Double { didSet { defaults.set(speechSpeed, forKey: Keys.speechSpeed) } }
    var silenceTimeout: Double { didSet { defaults.set(silenceTimeout, forKey: Keys.silenceTimeout) } }
    var bargeIn: Bool { didSet { defaults.set(bargeIn, forKey: Keys.bargeIn) } }
    /// iPhone の受話器（通話中に耳へ当てるスピーカー）から AI の声を出す。
    var playThroughReceiver: Bool { didSet { defaults.set(playThroughReceiver, forKey: Keys.playThroughReceiver) } }
    var modelName: String { didSet { defaults.set(modelName, forKey: Keys.modelName) } }
    var commonVariant: CommonModelVariant { didSet { defaults.set(commonVariant.rawValue, forKey: Keys.commonVariant) } }
    var apiKeyOverride: String { didSet { Keychain.set(apiKeyOverride, for: Keys.apiKey) } }
    /// 文字を Google の Gemini へ送ってよいか。オフのあいだは会話を始めない。
    var allowsGeminiSharing: Bool { didSet { defaults.set(allowsGeminiSharing, forKey: Keys.geminiConsent) } }

    /// アプリ内と App Store から開くプライバシーポリシー。
    static let privacyPolicyURL = URL(string: "https://sho-lab.co.jp/apps/ai-to-kaiwa/lp/privacy-policy.html")!

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        systemPrompt = defaults.string(forKey: Keys.systemPrompt) ?? Self.defaultSystemPrompt
        voiceStyle = defaults.string(forKey: Keys.voiceStyle) ?? "Neutral"
        speechSpeed = defaults.object(forKey: Keys.speechSpeed) as? Double ?? 1.0
        silenceTimeout = defaults.object(forKey: Keys.silenceTimeout) as? Double ?? 0.9
        // 起動引数 --barge-in は、その起動のあいだだけ割り込みをオンにする（設定は書き換えない）
        bargeIn = defaults.bool(forKey: Keys.bargeIn) || ProcessInfo.processInfo.arguments.contains("--barge-in")
        playThroughReceiver = defaults.bool(forKey: Keys.playThroughReceiver)
        modelName = defaults.string(forKey: Keys.modelName) ?? ""
        commonVariant = defaults.string(forKey: Keys.commonVariant).flatMap(CommonModelVariant.init(rawValue:)) ?? .float32
        apiKeyOverride = Keychain.get(Keys.apiKey) ?? ""
        allowsGeminiSharing = defaults.bool(forKey: Keys.geminiConsent)
    }

    /// 設定画面に、埋め込んだキーとは別の APIキーが入っている。入っていれば1日15分の上限は外す。
    var hasOwnAPIKey: Bool {
        DailyTalkAllowance.usesOwnKey(typed: apiKeyOverride, bundled: BundledSecrets.geminiAPIKey)
    }

    /// 使う APIキー：設定画面の入力 → ビルド時に埋め込んだキー の順。
    var effectiveAPIKey: String {
        let typed = apiKeyOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? BundledSecrets.geminiAPIKey : typed
    }

    var effectiveModel: String {
        let typed = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return typed }
        let bundled = BundledSecrets.geminiModel
        return bundled.isEmpty ? GeminiClient.defaultModel : bundled
    }

    /// 現在の日時を添えた指示文（「今日は何曜日？」などに答えられるように）。
    func systemInstruction(now: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "yyyy年M月d日（EEEE）H時m分"
        return systemPrompt + "\n\n現在の日時：\(formatter.string(from: now))"
    }

    private enum Keys {
        static let systemPrompt = "systemPrompt"
        static let voiceStyle = "voiceStyle"
        static let speechSpeed = "speechSpeed"
        static let silenceTimeout = "silenceTimeout"
        static let bargeIn = "bargeIn"
        static let playThroughReceiver = "playThroughReceiver"
        static let modelName = "modelName"
        static let commonVariant = "commonVariant"
        static let apiKey = "geminiAPIKey"
        static let geminiConsent = "allowsGeminiSharing"
    }
}

/// ビルド時に scripts/embed-secrets.sh が書き出した Secrets.plist を読む。
enum BundledSecrets {
    private static let values: [String: Any] = {
        guard let url = Bundle.main.url(forResource: "Secrets", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return [:] }
        return plist
    }()

    static var geminiAPIKey: String { (values["GeminiAPIKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    static var geminiModel: String { (values["GeminiModel"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
}

enum Keychain {
    private static let service = "jp.co.sholab.aiconversation"

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ value: String, for account: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return }
        var attributes = query
        attributes[kSecValueData as String] = Data(value.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(attributes as CFDictionary, nil)
    }
}
