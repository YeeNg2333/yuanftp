import SwiftUI
import AppKit
import YuanFTPCore

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    var isSheet: Bool = false
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var updateChecker = AppUpdateChecker.shared
    @State private var activePolicyTab: LegalPolicyTab?
    @State private var activeGuideTab: UserGuideTab?

    private var currentAppVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.2.5"
    }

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
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text(settings.t("settings.version"))
                            Spacer()
                            Text("v\(currentAppVersion)")
                                .foregroundStyle(.secondary)
                                .monospacedDigit()

                            switch updateChecker.status {
                            case .upToDate:
                                Label(settings.t("settings.update.upToDate"), systemImage: "checkmark.circle.fill")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.green)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.green.opacity(0.12), in: Capsule())
                            case .updateAvailable(_, let release, _):
                                Text(settings.tf("settings.update.availableBadge", release.version))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.orange)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.orange.opacity(0.14), in: Capsule())
                            default:
                                EmptyView()
                            }

                            Button {
                                Task {
                                    await updateChecker.checkIfNeeded(currentVersion: currentAppVersion, force: true)
                                }
                            } label: {
                                if case .checking = updateChecker.status {
                                    HStack(spacing: 4) {
                                        ProgressView()
                                            .controlSize(.mini)
                                        Text(settings.t("settings.update.checking"))
                                    }
                                } else {
                                    Label(settings.t("settings.update.checkBtn"), systemImage: "arrow.triangle.2.circlepath")
                                }
                            }
                            .controlSize(.small)
                            .disabled({
                                if case .checking = updateChecker.status { return true }
                                return false
                            }())
                        }

                        switch updateChecker.status {
                        case .updateAvailable(let current, let release, _):
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Image(systemName: "arrow.down.app.fill")
                                        .foregroundStyle(.orange)
                                    Text(settings.tf("settings.update.availableTitle", release.version))
                                        .font(.callout.weight(.semibold))
                                }
                                Text(settings.tf("settings.update.availableSubtitle", current))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                HStack(spacing: 8) {
                                    Button {
                                        NSWorkspace.shared.open(release.dmgDownloadURL ?? release.htmlURL)
                                    } label: {
                                        Label(settings.t("settings.update.downloadBtn"), systemImage: "arrow.down.circle.fill")
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)

                                    Button(settings.t("settings.update.releaseNotesBtn")) {
                                        NSWorkspace.shared.open(release.htmlURL)
                                    }
                                    .controlSize(.small)
                                }
                                .padding(.top, 2)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
                            )
                        case .upToDate(_, _, let checkedAt):
                            Text(settings.tf("settings.update.upToDateDetail", TimeCalibrator.formatLocal(checkedAt)))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        case .failed(let message, _):
                            HStack(spacing: 6) {
                                Text(settings.tf("settings.update.failed", message))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Link(settings.t("settings.update.releaseNotesBtn"), destination: AppUpdateChecker.releasesPageURL)
                                    .font(.caption)
                            }
                        default:
                            EmptyView()
                        }
                    }
                    .padding(.vertical, 2)

                    LabeledContent(settings.t("settings.homepage")) {
                        Link("https://www.qianyujinyuan.top/", destination: URL(string: "https://www.qianyujinyuan.top/")!)
                    }
                    LabeledContent(settings.t("settings.github")) {
                        Link("https://github.com/qianyu0620/yuanftp", destination: AppUpdateChecker.githubRepoURL)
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
        .task {
            await updateChecker.checkIfNeeded(currentVersion: currentAppVersion, force: false)
        }
    }
}
