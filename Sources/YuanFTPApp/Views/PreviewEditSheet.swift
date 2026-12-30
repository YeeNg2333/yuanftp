import SwiftUI
import YuanFTPCore

struct PreviewEditSheet: View {
    @ObservedObject var vm: WorkspaceViewModel
    @ObservedObject var settings: AppSettings
    let context: PreviewEditContext
    @Environment(\.dismiss) private var dismiss

    @State private var textContent: String
    @State private var isSaving = false

    init(vm: WorkspaceViewModel, settings: AppSettings, context: PreviewEditContext) {
        self.vm = vm
        self.settings = settings
        self.context = context
        _textContent = State(initialValue: context.initialText)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "doc.text.fill")
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.remoteItem.name)
                        .font(.headline)
                    Text(context.remoteItem.path)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if isSaving {
                    ProgressView().controlSize(.small)
                }
                Button(settings.t("preview.openSystem")) {
                    NSWorkspace.shared.open(context.localTempURL)
                }
                .controlSize(.small)
                Button(settings.t("preview.saveUpload")) {
                    Task {
                        isSaving = true
                        await vm.savePreviewAndUpload(context: context, newText: textContent)
                        isSaving = false
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .keyboardShortcut("s", modifiers: [.command])

                Button(settings.t("common.close")) { dismiss() }
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
            }
            .padding()

            Divider()

            TextEditor(text: $textContent)
                .font(.system(size: 13, design: .monospaced))
                .padding(8)
        }
        .frame(minWidth: 540, idealWidth: 740, maxWidth: 960, minHeight: 400, idealHeight: 540, maxHeight: 760)
    }
}
