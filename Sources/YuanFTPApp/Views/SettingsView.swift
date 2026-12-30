import SwiftUI
import YuanFTPCore

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    var isSheet: Bool = false
    @Environment(\.dismiss) private var dismiss
    @State private var activePolicyTab: LegalPolicyTab?
    @State private var activeGuideTab: UserGuideTab?

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(settings.t("settings.section.language")) {
                    Picker(settings.t("settings.language"), selection: $settings.appLanguage) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.pickerDisplayName(in: settings.resolvedLanguage)).tag(lang)
                        }
                    }
                    Text(settings.t("settings.language.hint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section(settings.t("settings.section.uploadFilter")) {
                    Toggle(settings.t("settings.filterMacJunk"), isOn: $settings.filterMacJunkOnUpload)
                    Text(settings.t("settings.filterMacJunk.hint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker(settings.t("settings.uploadEncoding"), selection: $settings.uploadFilenameEncoding) {
                        ForEach(UploadFilenameEncoding.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    Text(settings.t("settings.uploadEncoding.hint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section(settings.t("settings.section.snapshot")) {
                    Toggle(settings.t("settings.enableSnapshot"), isOn: $settings.enableDirectorySnapshots)
                    Toggle(settings.t("settings.autoScanOnConnect"), isOn: $settings.autoScanSubfoldersOnConnect)
                        .disabled(!settings.enableDirectorySnapshots)
                    Text(settings.t("settings.autoScanOnConnect.hint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Toggle(settings.t("settings.autoCheckSubscriptions"), isOn: $settings.autoCheckSubscriptionsOnConnect)
                        .disabled(!settings.enableDirectorySnapshots)
                    Text(settings.t("settings.autoCheckSubscriptions.hint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Stepper(settings.tf("settings.scanDepth", settings.subfolderScanDepth), value: $settings.subfolderScanDepth, in: 1...10)
                    Toggle(settings.t("settings.autoIndexOnConnect"), isOn: $settings.autoBuildSearchIndexOnConnect)
                    Text(settings.t("settings.autoIndexOnConnect.hint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker(settings.t("settings.remoteIndexSpeedMode"), selection: $settings.remoteIndexConcurrencyMode) {
                        Text(settings.t("settings.remoteIndexMode.auto")).tag(RemoteIndexConcurrencyMode.autoMaximize)
                        Text(settings.t("settings.remoteIndexMode.manual")).tag(RemoteIndexConcurrencyMode.manual)
                    }
                    .pickerStyle(.radioGroup)
                    if settings.remoteIndexConcurrencyMode == .manual {
                        Stepper(
                            settings.tf("settings.remoteIndexManualCount", settings.remoteIndexManualConcurrency),
                            value: $settings.remoteIndexManualConcurrency,
                            in: 1...AppSettings.maxManualIndexConcurrency
                        )
                        Text(settings.t("settings.remoteIndexMode.manualHint"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(settings.t("settings.remoteIndexMode.autoHint"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section(settings.t("settings.section.transfer")) {
                    Toggle(settings.t("settings.preserveTimestamp"), isOn: $settings.preserveRemoteTimestamp)
                    Toggle(settings.t("settings.multiEndpointDefault"), isOn: $settings.multiEndpointEnabled)
                    Stepper(settings.tf("settings.multiEndpointCount", settings.multiEndpointCount), value: $settings.multiEndpointCount, in: 2...8)
                    Text(settings.t("settings.multiEndpoint.hint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker(settings.t("settings.conflictPolicy"), selection: $settings.defaultConflictPolicy) {
                        ForEach(TransferConflictPolicy.allCases) { p in
                            Text(p.displayName).tag(p)
                        }
                    }
                    Stepper(settings.tf("settings.timeout", settings.connectionTimeoutSeconds), value: $settings.connectionTimeoutSeconds, in: 5...60, step: 5)
                }

                Section(settings.t("settings.section.about")) {
                    LabeledContent(
                        settings.t("settings.version"),
                        value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.2.4"
                    )
                    LabeledContent(settings.t("settings.homepage")) {
                        Link("https://www.qianyujinyuan.top/", destination: URL(string: "https://www.qianyujinyuan.top/")!)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(settings.t("settings.coffee"))
                            .font(.callout)
                        Link("https://ifdian.net/a/qianyujinyuan", destination: URL(string: "https://ifdian.net/a/qianyujinyuan")!)
                            .font(.callout)
                    }
                    .padding(.vertical, 2)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(settings.t("settings.guideLabel"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            Button {
                                activeGuideTab = .quickStart
                            } label: {
                                Label(settings.t("guide.openQuickStart"), systemImage: "book.pages")
                            }
                            .controlSize(.small)
                            Button(settings.t("guide.openInterface")) {
                                activeGuideTab = .interfaceMap
                            }
                            .controlSize(.small)
                            Button(settings.t("guide.openFeatures")) {
                                activeGuideTab = .features
                            }
                            .controlSize(.small)
                            Button(settings.t("guide.openShortcuts")) {
                                activeGuideTab = .shortcuts
                            }
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 2)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(settings.t("settings.copyright"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            Button(settings.t("legal.tab.license")) {
                                activePolicyTab = .license
                            }
                            .controlSize(.small)
                            Button(settings.t("legal.tab.privacy")) {
                                activePolicyTab = .privacy
                            }
                            .controlSize(.small)
                            Button(settings.t("legal.tab.thirdParty")) {
                                activePolicyTab = .thirdParty
                            }
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .formStyle(.grouped)

            if isSheet {
                Divider()
                HStack {
                    Spacer()
                    Button(settings.t("common.done")) { dismiss() }
                        .keyboardShortcut(.defaultAction)
                }
                .padding(12)
            }
        }
        .sheet(item: $activePolicyTab) { tab in
            LegalPolicySheet(settings: settings, initialTab: tab)
        }
        .sheet(item: $activeGuideTab) { tab in
            UserGuideSheet(settings: settings, initialTab: tab)
        }
    }
}
