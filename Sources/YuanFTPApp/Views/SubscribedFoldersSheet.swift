import SwiftUI
import YuanFTPCore

struct SubscribedFoldersSheet: View {
    @ObservedObject var vm: WorkspaceViewModel
    @ObservedObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let targetPane = vm.subscriptionSheetRemotePane
        let _ = vm.subscriptionRevision
        let allResults = targetPane.subscriptionResults
        let changedResults = allResults.filter(\.hasNotableAlert)
        let cleanResults = allResults.filter { !$0.hasNotableAlert }
        let serverSubs = targetPane.subscribedFoldersForCurrentServer
        let offlineAllSubs = vm.subscriptionStore.allSubscriptions()
        let allChangedFiles = targetPane.allSubscriptionChangedFiles

        VStack(spacing: 0) {
            // Header
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "bell.badge.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 3) {
                    Text(settings.t("sub.sheetTitle"))
                        .font(.title3.weight(.semibold))
                    Text(settings.t("sub.sheetSubtitle"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if targetPane.isCheckingSubscriptions {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text(settings.t("sub.checkingProgress"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider()

            // Action strip when connected with subscriptions
            if targetPane.isConnected && !serverSubs.isEmpty {
                HStack(spacing: 8) {
                    Button {
                        targetPane.checkSubscribedFolders(manual: true, autoOpenSheetOnChanges: false)
                    } label: {
                        Label(settings.t("sub.recheckBtn"), systemImage: "arrow.clockwise")
                    }
                    .controlSize(.small)
                    .disabled(targetPane.isCheckingSubscriptions)

                    if !changedResults.isEmpty {
                        Button(settings.t("sub.ackAllBtn")) {
                            targetPane.acknowledgeAllSubscriptionResults()
                        }
                        .controlSize(.small)
                    }

                    Spacer()

                    if !allChangedFiles.isEmpty {
                        Button {
                            targetPane.requestDownloads(items: allChangedFiles)
                        } label: {
                            Label(settings.tf("sub.downloadAllBtn", allChangedFiles.count), systemImage: "arrow.down.circle.fill")
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .background(.bar)
                Divider()
            }

            // Content
            if targetPane.isConnected && !serverSubs.isEmpty {
                if allResults.isEmpty {
                    List {
                        Section(settings.tf("sub.allServersSection", serverSubs.count)) {
                            ForEach(serverSubs) { sub in
                                HStack(spacing: 10) {
                                    Image(systemName: "bell.fill")
                                        .foregroundStyle(.orange)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(sub.folderName)
                                            .font(.callout.weight(.medium))
                                        Text(sub.path)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button(settings.t("subfolder.enter")) {
                                        dismiss()
                                        Task { await targetPane.loadRemoteDirectory(path: sub.path) }
                                    }
                                    .controlSize(.mini)
                                    Button(settings.t("sub.unsubscribeFolder"), role: .destructive) {
                                        targetPane.unsubscribePath(sub.path)
                                    }
                                    .controlSize(.mini)
                                }
                                .padding(.vertical, 3)
                            }
                        }
                    }
                } else {
                    List {
                        if !changedResults.isEmpty {
                            Section(settings.tf("sub.changedSection", changedResults.count)) {
                                ForEach(changedResults) { result in
                                    changedResultRow(result, targetPane: targetPane)
                                }
                            }
                        }

                        if !cleanResults.isEmpty {
                            Section(settings.tf("sub.cleanSection", cleanResults.count)) {
                                ForEach(cleanResults) { result in
                                    cleanResultRow(result, targetPane: targetPane)
                                }
                            }
                        }
                    }
                }
            } else {
                VStack(spacing: 0) {
                    if offlineAllSubs.isEmpty {
                        Spacer()
                        VStack(spacing: 10) {
                            Image(systemName: "bell.badge")
                                .font(.system(size: 36))
                                .foregroundStyle(.secondary)
                            Text(settings.t("sub.emptyTitle"))
                                .font(.headline)
                            Text(settings.t("sub.emptyHint"))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 420)
                        }
                        .padding(24)
                        Spacer()
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(settings.t("sub.emptyHint"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 18)
                                .padding(.top, 12)
                        }
                        List {
                            Section(settings.tf("sub.allServersSection", offlineAllSubs.count)) {
                                ForEach(offlineAllSubs) { sub in
                                    HStack(spacing: 10) {
                                        Image(systemName: "bell.fill")
                                            .foregroundStyle(.orange)
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(sub.folderName)
                                                    .font(.callout.weight(.medium))
                                                Text(sub.serverDisplayName)
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(Color.secondary.opacity(0.12), in: Capsule())
                                            }
                                            Text(sub.path)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Button(settings.t("sub.unsubscribeFolder"), role: .destructive) {
                                            vm.subscriptionStore.unsubscribe(serverKey: sub.serverKey, path: sub.path)
                                            vm.subscriptionRevision &+= 1
                                        }
                                        .controlSize(.mini)
                                    }
                                    .padding(.vertical, 3)
                                }
                            }
                        }
                    }
                }
            }

            Divider()

            HStack {
                if let count = targetPane.isConnected ? serverSubs.count : nil, count > 0 {
                    Text("\(count) · \(targetPane.activeProfile?.displayTitle ?? "")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(settings.t("common.close")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(minWidth: 560, idealWidth: 660, maxWidth: 800, minHeight: 400, idealHeight: 520, maxHeight: 680)
    }

    @ViewBuilder
    private func changedResultRow(_ result: SubscribedFolderCheckResult, targetPane: RemotePaneSession) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: result.errorMessage != nil ? "exclamationmark.triangle.fill" : "bell.badge.fill")
                    .foregroundStyle(result.errorMessage != nil ? Color.red : Color.orange)
                Text(result.subscription.folderName)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                if result.hasChanges {
                    diffCountsBadge(added: result.totalAddedCount, modified: result.totalModifiedCount, removed: result.totalRemovedCount)
                }
                Spacer()
                Button(settings.t("subfolder.enter")) {
                    dismiss()
                    Task { await targetPane.loadRemoteDirectory(path: result.subscription.path) }
                }
                .controlSize(.mini)
                .disabled(result.errorMessage != nil)

                let files = result.changedFiles
                if !files.isEmpty {
                    Button(settings.tf("subfolder.downloadAll", files.count)) {
                        targetPane.requestDownloads(items: files)
                    }
                    .controlSize(.mini)
                    .buttonStyle(.borderedProminent)
                }

                Button(settings.t("remote.acknowledge")) {
                    targetPane.acknowledgeSubscriptionResult(result.id)
                }
                .controlSize(.mini)

                Button {
                    targetPane.unsubscribePath(result.subscription.path)
                } label: {
                    Image(systemName: "bell.slash")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .persistentTooltip(settings.t("sub.unsubscribeFolder"))
            }

            Text(result.subscription.path)
                .font(.caption2)
                .foregroundStyle(.secondary)

            if let err = result.errorMessage {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            ForEach(result.subpathDiffs) { diff in
                VStack(alignment: .leading, spacing: 2) {
                    if diff.folderPath != result.subscription.path {
                        Text(diff.folderPath)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 2)
                    }
                    ForEach(diff.addedItems.prefix(10)) { item in
                        Text("  + \(item.name)\(item.isDirectory ? "/" : " (\(item.formattedSize))")")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                    ForEach(diff.modifiedItems.prefix(10)) { item in
                        let oldSize = item.previousSize.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "?"
                        Text("  ~ \(item.name) (\(oldSize) → \(item.formattedSize))")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    ForEach(diff.removedEntries.prefix(10), id: \.path) { entry in
                        Text("  − \(entry.name)\(entry.isDirectory ? "/" : "")")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            }
        }
        .padding(.vertical, 5)
    }

    private func cleanResultRow(_ result: SubscribedFolderCheckResult, targetPane: RemotePaneSession) -> some View {
        HStack(spacing: 8) {
            Image(systemName: result.isFirstBaseline ? "camera.metering.spot" : "checkmark.circle.fill")
                .foregroundStyle(result.isFirstBaseline ? Color.accentColor : Color.green)
            VStack(alignment: .leading, spacing: 2) {
                Text(result.subscription.folderName)
                    .font(.callout.weight(.medium))
                Text(result.subscription.path)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(result.isFirstBaseline ? settings.t("sub.statusBaseline") : settings.t("sub.statusClean"))
                .font(.caption)
                .foregroundStyle(.secondary)
            Button(settings.t("subfolder.enter")) {
                dismiss()
                Task { await targetPane.loadRemoteDirectory(path: result.subscription.path) }
            }
            .controlSize(.mini)
            Button(settings.t("sub.unsubscribeFolder"), role: .destructive) {
                targetPane.unsubscribePath(result.subscription.path)
            }
            .controlSize(.mini)
        }
        .padding(.vertical, 3)
    }

    private func diffCountsBadge(added: Int, modified: Int, removed: Int) -> some View {
        HStack(spacing: 4) {
            if added > 0 {
                Text("+\(added)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.green)
            }
            if modified > 0 {
                Text("~\(modified)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.orange)
            }
            if removed > 0 {
                Text("−\(removed)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.red)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 1)
        .background(Color.orange.opacity(0.12), in: Capsule())
    }
}
