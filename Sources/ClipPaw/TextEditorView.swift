import SwiftUI
import AppKit

@MainActor struct TextEditorView: View {
    let itemID: UUID?
    let target: NSRunningApplication?
    let close: () -> Void

    @PawState private var text: String
    @PawState private var history: [String] = []
    @PawState private var error: String?

    init(initialText: String, itemID: UUID?, target: NSRunningApplication?, close: @escaping () -> Void) {
        self.itemID = itemID
        self.target = target
        self.close = close
        _text = PawState(initialValue: initialText)
    }

    private var stats: TextStats { TextStats(text) }

    var body: some View {
        EditorChrome(target: target, onDone: close, onPaste: { paste() }, accessory: {
            transformMenu
            Button {
                undo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(history.isEmpty)
            .help(L10n.t("editor.undo"))
        }, menuItems: {
            Button(L10n.t("action.copy")) { copy() }
            if let itemID {
                Button(L10n.t("editor.saveToHistory")) { saveToHistory(itemID) }
            }
            Divider()
            Button(L10n.t("editor.undo")) { undo() }
                .disabled(history.isEmpty)
        }) {
            VStack(spacing: 0) {
                Divider()
                TextEditor(text: $text)
                    .font(.system(size: 13, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(10)
                Divider()
                HStack(spacing: 10) {
                    Text(L10n.f("editor.stats", stats.characters, stats.words, stats.lines))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let error {
                        Text(error).foregroundStyle(.red).font(.system(size: 11))
                    }
                    Button(L10n.t("action.copy")) { copy() }
                        .keyboardShortcut("c", modifiers: [.command, .shift])
                        .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
        }
        .frame(minWidth: 480, minHeight: 320)
        // Persist the session so ⇧⌘E ("Resume editing") can bring it back.
        .onAppear { EditorDrafts.shared.updateText(text, itemID: itemID) }
        .onChange(of: text) { _, newValue in EditorDrafts.shared.updateText(newValue, itemID: itemID) }
    }

    private var transformMenu: some View {
        Menu {
            Section(L10n.t("tf.group.whitespace")) {
                transformButton(.trim)
                transformButton(.removeLineBreaks)
                transformButton(.collapseSpaces)
            }
            Section(L10n.t("tf.group.case")) {
                transformButton(.uppercase)
                transformButton(.lowercase)
                transformButton(.titleCase)
            }
            Section(L10n.t("tf.group.lines")) {
                transformButton(.sortLines)
                transformButton(.dedupeLines)
            }
            Section(L10n.t("tf.group.encode")) {
                transformButton(.jsonPretty)
                transformButton(.jsonMinify)
                transformButton(.urlEncode)
                transformButton(.urlDecode)
                transformButton(.base64Encode)
                transformButton(.base64Decode)
            }
            Section(L10n.t("tf.group.markdown")) {
                transformButton(.markdownQuote)
                transformButton(.markdownList)
            }
        } label: {
            PillLabel(title: L10n.t("editor.transform"), symbol: "wand.and.stars")
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func transformButton(_ t: TextTransform) -> some View {
        Button(L10n.t(t.titleKey)) {
            if let out = t.apply(text) {
                history.append(text)
                text = out
                error = nil
            } else {
                error = L10n.t("editor.transformFailed")
                NSSound.beep()
            }
        }
    }

    private func undo() {
        if let last = history.popLast() { text = last }
    }

    private var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func copy() {
        guard !isEmpty else {
            error = L10n.t("editor.emptyText")
            NSSound.beep()
            return
        }
        error = nil
        AppController.shared.outputText(text, paste: false, target: nil)
    }

    private func saveToHistory(_ id: UUID) {
        guard AppState.shared.updateText(id, text: text) else {
            error = L10n.t(isEmpty ? "editor.emptyText" : "editor.saveFailed")
            NSSound.beep()
            return
        }
        EditorDrafts.shared.clear()
        HUD.show(L10n.t("hud.saved"))
        close()
    }

    private func paste() {
        guard !isEmpty else {
            error = L10n.t("editor.emptyText")
            NSSound.beep()
            return
        }
        let value = text
        let target = self.target
        EditorDrafts.shared.clear()
        close()
        AppController.shared.outputText(value, paste: true, target: target)
    }
}
