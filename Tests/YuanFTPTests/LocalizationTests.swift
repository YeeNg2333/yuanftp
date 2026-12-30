import Foundation
import Testing
@testable import YuanFTPCore

struct LocalizationTests {
    @Test func allEightLanguagesHaveCompleteKeyParity() {
        let baseKeys = L10n.allKeys
        #expect(baseKeys.count > 120)

        for lang in AppLanguage.concreteLanguages {
            let table = L10n.table(for: lang)
            for key in baseKeys {
                let value = table[key]
                #expect(value != nil, "Missing key '\(key)' in language \(lang.rawValue)")
                if let value {
                    #expect(!value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                            "Empty value for key '\(key)' in language \(lang.rawValue)")
                }
            }
        }
    }

    @Test func systemLanguageResolution() {
        #expect(AppLanguage.resolveSystem(preferredLanguages: ["zh-Hans-CN"]) == .zhHans)
        #expect(AppLanguage.resolveSystem(preferredLanguages: ["zh-Hant-TW"]) == .zhHant)
        #expect(AppLanguage.resolveSystem(preferredLanguages: ["zh-HK"]) == .zhHant)
        #expect(AppLanguage.resolveSystem(preferredLanguages: ["ja-JP"]) == .ja)
        #expect(AppLanguage.resolveSystem(preferredLanguages: ["ko-KR"]) == .ko)
        #expect(AppLanguage.resolveSystem(preferredLanguages: ["de-DE"]) == .de)
        #expect(AppLanguage.resolveSystem(preferredLanguages: ["fr-FR"]) == .fr)
        #expect(AppLanguage.resolveSystem(preferredLanguages: ["es-ES"]) == .es)
        #expect(AppLanguage.resolveSystem(preferredLanguages: ["en-US"]) == .en)
        #expect(AppLanguage.resolveSystem(preferredLanguages: ["ru-RU"]) == .en)
    }

    @Test func languageSettingPersistenceAndFormattedStrings() {
        let suiteName = "com.yuanftp.l10n.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let s1 = AppSettings(defaults: defaults)
        s1.appLanguage = .ja
        #expect(s1.t("common.settings") == "設定")

        let s2 = AppSettings(defaults: defaults)
        #expect(s2.appLanguage == .ja)
        #expect(s2.resolvedLanguage == .ja)

        for lang in AppLanguage.concreteLanguages {
            let formattedCount = L10n.tf("common.itemsCount", 42, lang: lang)
            #expect(formattedCount.contains("42"))
            let formattedDepth = L10n.tf("settings.scanDepth", 2, lang: lang)
            #expect(formattedDepth.contains("2"))
            let formattedPicker = L10n.tf("picker.subtitle", 3, "a.txt", lang: lang)
            #expect(formattedPicker.contains("3"))
            #expect(formattedPicker.contains("a.txt"))
            let formattedConn = L10n.tf("conn.testSuccess", "Serv-U", "/data", lang: lang)
            #expect(formattedConn.contains("Serv-U"))
            #expect(formattedConn.contains("/data"))
        }
    }
}
