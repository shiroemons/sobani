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

    private let defaults: UserDefaults
    private let updatesSharedBundle: Bool
    private(set) var currentBundle: Bundle?

    var currentLanguage: Language {
        get {
            guard let raw = defaults.string(forKey: AppConstants.appLanguageKey),
                  let lang = Language(rawValue: raw) else {
                return .system
            }
            return lang
        }
        set {
            if newValue == .system {
                defaults.removeObject(forKey: AppConstants.appLanguageKey)
                defaults.removeObject(forKey: AppConstants.appleLanguagesKey)
            } else {
                defaults.set(newValue.rawValue, forKey: AppConstants.appLanguageKey)
                defaults.set([newValue.rawValue], forKey: AppConstants.appleLanguagesKey)
            }
            updateBundle()
            NotificationCenter.default.post(name: .languageDidChange, object: nil)
        }
    }

    /// テストDI用。プロダクションコードでは `shared` を使用すること。
    /// `updatesSharedBundle` を `false` にするとプロセス全体の `sharedLocalizationBundle` を書き換えない。
    init(defaults: UserDefaults = .standard, updatesSharedBundle: Bool = true) {
        self.defaults = defaults
        self.updatesSharedBundle = updatesSharedBundle
        // Restore AppleLanguages from saved preference on launch
        // This must happen before any UI is loaded so system strings respect the language
        if let raw = defaults.string(forKey: AppConstants.appLanguageKey),
           let lang = Language(rawValue: raw), lang != .system {
            defaults.set([lang.rawValue], forKey: AppConstants.appleLanguagesKey)
        }
        updateBundle()
    }

    private static let supportedLangCodes: [String] = Language.allCases.compactMap {
        $0 == .system ? nil : $0.rawValue
    }
    private static let defaultLangCode = Language.japanese.rawValue

    func updateBundle() {
        let language = currentLanguage
        let langCode: String
        if language == .system {
            // 起動時に上書きされた Bundle.main.preferredLocalizations のキャッシュを避け、
            // OS のグローバル言語設定から優先言語を解決する
            let systemPreferences = UserDefaults.standard.persistentDomain(
                forName: UserDefaults.globalDomain
            )?[AppConstants.appleLanguagesKey] as? [String]
            let resolved: [String]
            if let systemPreferences, !systemPreferences.isEmpty {
                resolved = Bundle.preferredLocalizations(
                    from: Self.supportedLangCodes,
                    forPreferences: systemPreferences
                )
            } else {
                resolved = Bundle.main.preferredLocalizations
            }
            langCode = resolved.first { Self.supportedLangCodes.contains($0) }
                ?? Self.defaultLangCode
        } else {
            langCode = language.rawValue
        }

        if let path = Bundle.main.path(forResource: langCode, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            currentBundle = bundle
            if updatesSharedBundle {
                sharedLocalizationBundle = bundle
            }
        } else {
            currentBundle = nil
            if updatesSharedBundle {
                sharedLocalizationBundle = nil
            }
        }
    }
}
