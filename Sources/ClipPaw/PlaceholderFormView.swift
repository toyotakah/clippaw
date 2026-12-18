import SwiftUI
import AppKit

/// Fill-in form shown before pasting a snippet that contains `{{custom}}` placeholders.
@MainActor struct PlaceholderFormView: View {
    let snippet: Snippet
    let clipboard: String
    let copyOnly: Bool
    let target: NSRunningApplication?
    let close: () -> Void

    @PawState private var values: [String: String] = [:]
    @FocusState private var focused: String?

    private var names: [String] { Placeholders.customNames(in: snippet.text) }

    private var preview: String {
        Placeholders.fill(snippet.text, values: values, now: Date(), clipboard: clipboard)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(snippet.name).font(.headline)
            Form {
                ForEach(names, id: \.self) { name in
                    TextField(name, text: Binding(
                        get: { values[name] ?? "" },
                        set: { values[name] = $0 }
                    ))
                    .focused($focused, equals: name)
                    .onSubmit { advance(from: name) }
                }
            }
            .formStyle(.grouped)
            .frame(minHeight: 80)

            Text(L10n.t("ph.preview")).font(.caption).foregroundStyle(.secondary)
            ScrollView {
                Text(preview)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(8)
            }
            .frame(maxHeight: 140)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))

            HStack {
                Button(L10n.t("common.cancel")) { close() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(L10n.t("action.copy")) { finish(paste: false) }
                Button(copyOnly ? L10n.t("action.copy") : L10n.t("action.paste")) { finish(paste: !copyOnly) }
                    .keyboardShortcut(.return, modifiers: [.command])
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(minWidth: 420, minHeight: 360)
        .onAppear { mainAfter(0.1) { focused = names.first } }
    }

    private func advance(from name: String) {
        guard let i = names.firstIndex(of: name) else { return }
        if i + 1 < names.count {
            focused = names[i + 1]
        } else {
            finish(paste: !copyOnly)
        }
    }

    private func finish(paste: Bool) {
        let text = preview
        let t = target
        close()
        PasteService.write(.text(text), marker: "snippet")
        if paste {
            PasteService.paste(into: t)
        } else {
            HUD.show(L10n.t("hud.copied"), symbol: "doc.on.clipboard")
        }
    }
}
