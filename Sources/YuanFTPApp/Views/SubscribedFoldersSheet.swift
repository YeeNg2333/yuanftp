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
        let currentServerKey = targetPane.isConnected ? targetPane.activeProfile?.snapshotServerKey : nil
        let allSubs = vm.subscriptionStore.allSubscriptions()
        let otherServerSubs = allSubs.filter { $0.serverKey != currentServerKey }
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
                if targetPane.isCheckingSubscriptions || vm.isCheckingAllSubscriptions {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text(settings.t(vm.isCheckingAllSubscriptions ? "sub.launchCheckingProgress" : "sub.checkingProgress"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider()

            // Action strip whenever there are any subscribed folders (online or offline)
            if !allSubs.isEmpty {
                HStack(spacing: 8) {
                    if targetPane.isConnected && !serverSubs.isEmpty {
                        Button {
                            targetPane.checkSubscribedFolders(manual: true, autoOpenSheetOnChanges: false)
                        } label: {
                            Label(settings.t("sub.recheckBtn"), systemImage: "arrow.clockwise")
                        }
                        .controlSize(.small)
                        .disabled(targetPane.isCheckingSubscriptions || vm.isCheckingAllSubscriptions)
                    }

                    if !otherServerSubs.isEmpty || !(targetPane.isConnected && !serverSubs.isEmpty) {
                        Button {
                            Task { await vm.checkAllSubscriptionsAcrossServers(isLaunchAuto: false) }
                        } label: {
                            Label(settings.t("sub.recheckAllServersBtn"), systemImage: "arrow.triangle.2.circlepath")
                        }
                        .controlSize(.small)
                        .disabled(vm.isCheckingAllSubscriptions)
                    }

                    if !changedResults.isEmpty || vm.hasAnyGlobalSubscriptionChanges {
                        Button(settings.t("sub.ackAllBtn")) {
                            vm.acknowledgeAllGlobalSubscriptionResults()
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

                        if !otherServerSubs.isEmpty {
                            Section(settings.tf("sub.otherServersSection", otherServerSubs.count)) {
                                ForEach(otherServerSubs) { sub in
                                    crossServerSubscriptionRow(sub)
                                }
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

                        if !otherServerSubs.isEmpty {
                            Section(settings.tf("sub.otherServersSection", otherServerSubs.count)) {
                                ForEach(otherServerSubs) { sub in
                                    crossServerSubscriptionRow(sub)
                                }
                            }
                        }
                    }
                }
            } else {
                VStack(spacing: 0) {
                    if allSubs.isEmpty {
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
                        List {
                            Section(settings.tf("sub.allServersSection", allSubs.count)) {
                                ForEach(allSubs) { sub in
                                    crossServerSubscriptionRow(sub)
                                }
                            }
                        }
                    }
                }
            }

            Divider()

            HStack {
                if !allSubs.isEmpty {
                    let serverLabel = (targetPane.isConnected && !serverSubs.isEmpty) ? " · \(targetPane.activeProfile?.displayTitle ?? "")" : ""
                    Text("\(allSubs.count)\(serverLabel)")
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
    private func crossServerSubscriptionRow(_ sub: SubscribedFolder) -> some View {
        let isAlreadyConnected = vm.connectedPane(forServerKey: sub.serverKey) != nil
        let cachedResult = vm.globalSubscriptionResult(serverKey: sub.serverKey, resultID: sub.id)
        let hasChanges = cachedResult?.hasChanges == true
        let hasError = cachedResult?.errorMessage != nil
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                Image(systemName: hasError ? "exclamationmark.triangle.fill" : (hasChanges ? "bell.badge.fill" : "bell.fill"))
                    .foregroundStyle(hasError ? Color.red : Color.orange)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(sub.folderName)
                            .font(.callout.weight(hasChanges ? .semibold : .medium))
                            .lineLimit(1)
                        Text(sub.serverDisplayName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.12), in: Capsule())
                        if let cachedResult, cachedResult.hasChanges {
                            diffCountsBadge(
                                added: cachedResult.totalAddedCount,
                                modified: cachedResult.totalModifiedCount,
                                removed: cachedResult.totalRemovedCount
                            )
                        }
                    }
                    HStack(spacing: 6) {
                        Text(sub.path)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let checked = cachedResult?.checkedAt ?? sub.lastCheckedAt {
                            Text("· \(TimeCalibrator.formatLocal(checked))")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                Spacer()
                if isAlreadyConnected {
                    Button(settings.t("subfolder.enter")) {
                        dismiss()
                        vm.jumpToSubscribedFolder(sub)
                    }
                    .controlSize(.mini)
                    .buttonStyle(.borderedProminent)
                } else {
                    Button {
                        dismiss()
                        vm.jumpToSubscribedFolder(sub)
                    } label: {
                        Label(settings.t("sub.connectAndJump"), systemImage: "arrow.right.circle.fill")
                    }
                    .controlSize(.mini)
                    .buttonStyle(.borderedProminent)
                }
                if hasChanges || hasError {
                    Button(settings.t("remote.acknowledge")) {
                        vm.acknowledgeGlobalSubscriptionResult(serverKey: sub.serverKey, resultID: sub.id)
                    }
                    .controlSize(.mini)
                }
                Button(settings.t("sub.unsubscribeFolder"), role: .destructive) {
                    vm.subscriptionStore.unsubscribe(serverKey: sub.serverKey, path: sub.path)
                    if var list = vm.globalSubscriptionResultsByServer[sub.serverKey] {
                        list.removeAll { $0.id == sub.id }
                        vm.globalSubscriptionResultsByServer[sub.serverKey] = list
                    }
                    vm.subscriptionRevision &+= 1
                }
                .controlSize(.mini)
            }

            if let err = cachedResult?.errorMessage {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if let cachedResult, cachedResult.hasChanges {
                ForEach(cachedResult.subpathDiffs) { diff in
                    VStack(alignment: .leading, spacing: 2) {
                        if diff.folderPath != sub.path {
                            Text(diff.folderPath)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.top, 1)
                        }
                        ForEach(diff.addedItems.prefix(6)) { item in
                            Text("  + \(item.name)\(item.isDirectory ? "/" : " (\(item.formattedSize))")")
                                .font(.caption)
                                .foregroundStyle(.green)
                        }
                        ForEach(diff.modifiedItems.prefix(6)) { item in
                            let oldSize = item.previousSize.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "?"
                            Text("  ~ \(item.name) (\(oldSize) → \(item.formattedSize))")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        ForEach(diff.removedEntries.prefix(6), id: \.path) { entry in
                            Text("  − \(entry.name)\(entry.isDirectory ? "/" : "")")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 3)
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
