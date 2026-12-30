import Foundation

public enum AppLanguage: String, CaseIterable, Codable, Identifiable, Sendable {
    case system
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case en
    case ja
    case ko
    case de
    case fr
    case es

    public var id: String { rawValue }

    public static let concreteLanguages: [AppLanguage] = [
        .zhHans, .zhHant, .en, .ja, .ko, .de, .fr, .es
    ]

    /// Native autonym so users can always recognize and switch back regardless of current UI language.
    public var autonym: String {
        switch self {
        case .system: return "Auto"
        case .zhHans: return "简体中文"
        case .zhHant: return "繁體中文"
        case .en: return "English"
        case .ja: return "日本語"
        case .ko: return "한국어"
        case .de: return "Deutsch"
        case .fr: return "Français"
        case .es: return "Español"
        }
    }

    public func pickerDisplayName(in resolvedCurrent: AppLanguage) -> String {
        if self == .system {
            return "\(L10n.t("settings.language.system", lang: resolvedCurrent)) (Auto)"
        }
        return autonym
    }

    public var locale: Locale {
        switch self {
        case .system:
            return Self.resolveSystem().locale
        case .zhHans: return Locale(identifier: "zh_CN")
        case .zhHant: return Locale(identifier: "zh_TW")
        case .en: return Locale(identifier: "en_US")
        case .ja: return Locale(identifier: "ja_JP")
        case .ko: return Locale(identifier: "ko_KR")
        case .de: return Locale(identifier: "de_DE")
        case .fr: return Locale(identifier: "fr_FR")
        case .es: return Locale(identifier: "es_ES")
        }
    }

    public static func resolveSystem(preferredLanguages: [String] = Locale.preferredLanguages) -> AppLanguage {
        for raw in preferredLanguages {
            let tag = raw.lowercased()
            if tag.hasPrefix("zh-hant") || tag.hasPrefix("zh-tw") || tag.hasPrefix("zh-hk") || tag.hasPrefix("zh-mo") {
                return .zhHant
            }
            if tag.hasPrefix("zh") {
                return .zhHans
            }
            if tag.hasPrefix("ja") { return .ja }
            if tag.hasPrefix("ko") { return .ko }
            if tag.hasPrefix("de") { return .de }
            if tag.hasPrefix("fr") { return .fr }
            if tag.hasPrefix("es") { return .es }
            if tag.hasPrefix("en") { return .en }
        }
        return .en
    }
}

public enum L10n {
    public static func table(for lang: AppLanguage) -> [String: String] {
        let resolved = (lang == .system) ? AppLanguage.resolveSystem() : lang
        switch resolved {
        case .zhHans, .system: return zhHans
        case .zhHant: return zhHant
        case .en: return en
        case .ja: return ja
        case .ko: return ko
        case .de: return de
        case .fr: return fr
        case .es: return es
        }
    }

    public static var allKeys: Set<String> {
        Set(zhHans.keys)
    }

    public static func t(_ key: String, lang: AppLanguage? = nil) -> String {
        let target = lang ?? AppSettings.shared.resolvedLanguage
        let dict = table(for: target)
        if let value = dict[key], !value.isEmpty {
            return value
        }
        if let fallback = en[key] {
            return fallback
        }
        return zhHans[key] ?? key
    }

    public static func tf(_ key: String, _ args: CVarArg..., lang: AppLanguage? = nil) -> String {
        let format = t(key, lang: lang)
        let locale = (lang ?? AppSettings.shared.resolvedLanguage).locale
        return String(format: format, locale: locale, arguments: args)
    }
}
