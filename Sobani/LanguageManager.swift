import Foundation
import os

/// 言語切り替え時には共有バンドルを優先する。
func L(_ key: String) -> String {
    if let bundle = sharedLocalizationBundle {
        return NSLocalizedString(key, bundle: bundle, comment: "")
    }
    return NSLocalizedString(key, comment: "")
}

extension Notification.Name {
    static let languageDidChange = Notification.Name("\(AppConstants.loggerSubsystem).languageDidChange")
}

/// `L()` が使うローカライズ用バンドルの保管場所。
///
/// `L()` は任意のスレッドから呼ばれる。Swift ではクラス参照の読み書きに retain/release が伴い
/// アトミックではないため、ロックで保護する。
private let localizationBundleLock = OSAllocatedUnfairLock<Bundle?>(initialState: nil)

/// スレッドセーフなバンドル参照。任意のスレッドから読み取り可能。
/// 書き込みは @MainActor (LanguageManager.updateBundle()) からのみ行われる。
var sharedLocalizationBundle: Bundle? {
    get { localizationBundleLock.withLock { $0 } }
    set { localizationBundleLock.withLock { $0 = newValue } }
}

enum Language: String, CaseIterable, Sendable {
    case system = "system"
    case japanese = "ja"
    case english = "en"

    var displayName: String {
        switch self {
        case .system: return L("language.system")
        case .japanese: return "日本語"
        case .english: return "English"
        }
    }
}

@MainActor
final class LanguageManager {
    static let shared = LanguageManager()

    let defaults: UserDefaults
    private let updatesSharedBundle: Bool
    private(set) var currentBundle: Bundle?
    private(set) var resolvedLanguageCode = defaultLangCode

    private static func savedLanguage(in defaults: UserDefaults) -> Language {
        guard let raw = defaults.string(forKey: AppConstants.appLanguageKey),
              let lang = Language(rawValue: raw) else { return .system }
        return lang
    }

    /// システムの UI が初めて生成される前に、通常起動時だけ言語設定を反映する。
    static func restoreLanguageAtLaunch(in defaults: UserDefaults = .standard) {
        let language = savedLanguage(in: defaults)
        guard language != .system else { return }
        let preferred = [language.rawValue]
        if defaults.stringArray(forKey: AppConstants.appleLanguagesKey) != preferred {
            defaults.set(preferred, forKey: AppConstants.appleLanguagesKey)
        }
    }

    var currentLanguage: Language {
        get { Self.savedLanguage(in: defaults) }
        set {
            if newValue == .system {
                defaults.removeObject(forKey: AppConstants.appLanguageKey)
                defaults.removeObject(forKey: AppConstants.appleLanguagesKey)
            } else {
                defaults.set(newValue.rawValue, forKey: AppConstants.appLanguageKey)
                defaults.set([newValue.rawValue], forKey: AppConstants.appleLanguagesKey)
            }
            updateBundle()
            NotificationCenter.default.post(name: .languageDidChange, object: self)
        }
    }

    /// テストDI用。プロダクションコードでは `shared` を使用すること。
    /// `updatesSharedBundle` を `false` にするとプロセス全体の `sharedLocalizationBundle` を書き換えない。
    init(defaults: UserDefaults = .standard, updatesSharedBundle: Bool = true) {
        self.defaults = defaults
        self.updatesSharedBundle = updatesSharedBundle
        updateBundle()
    }

    private static let supportedLangCodes: [String] = Language.allCases.compactMap {
        $0 == .system ? nil : $0.rawValue
    }
    private static let defaultLangCode = Language.japanese.rawValue

    // 起動時にアプリ用に上書きされた言語のキャッシュより、OS の優先言語を優先する。
    static func systemLanguageCode(
        preferences: [String]?, fallback: () -> [String] = { Bundle.main.preferredLocalizations }
    ) -> String {
        let resolved: [String]
        if let preferences, !preferences.isEmpty {
            resolved = Bundle.preferredLocalizations(from: supportedLangCodes, forPreferences: preferences)
        } else {
            resolved = fallback()
        }
        return resolved.first { supportedLangCodes.contains($0) } ?? defaultLangCode
    }

    private func updateBundle() {
        let language = currentLanguage
        if language == .system {
            let systemPreferences = UserDefaults.standard.persistentDomain(
                forName: UserDefaults.globalDomain
            )?[AppConstants.appleLanguagesKey] as? [String]
            resolvedLanguageCode = Self.systemLanguageCode(preferences: systemPreferences)
        } else {
            resolvedLanguageCode = language.rawValue
        }

        currentBundle = Bundle.main.path(forResource: resolvedLanguageCode, ofType: "lproj").flatMap(Bundle.init(path:))
        if updatesSharedBundle { sharedLocalizationBundle = currentBundle }
    }
}
