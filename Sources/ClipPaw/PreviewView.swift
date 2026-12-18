import SwiftUI
import AppKit

/// Content of the preview panel shown to the right of the history panel.
/// Single selection: content card + metadata line + footer (pin, Edit ⌘E).
/// Multi-selection: stacked cards with number badges (paste order).
@MainActor struct PreviewView: View {
    @ObservedObject var model: PanelModel
    @EnvironmentObject var state: AppState
    @EnvironmentObject var prefs: Prefs

    var body: some View {
        content
            .environment(\.panelFontScale, prefs.fontSize.scale)
    }

    @ViewBuilder private var content: some View {
        let selected = model.selectedRows
        VStack(spacing: 10) {
            if selected.count > 1 {
                multiPreview(selected)
            } else if let row = model.cursorRow ?? selected.first {
                singlePreview(row)
            } else {
                Spacer()
                Image(systemName: "pawprint")
                    .font(.system(size: 28))
                    .foregroundStyle(.tertiary)
                Spacer()
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VisualEffectBackground(cornerRadius: PanelMetrics.cornerRadius))
        .clipShape(RoundedRectangle(cornerRadius: PanelMetrics.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: PanelMetrics.cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
        )
    }

    // MARK: Single

    @ViewBuilder private func singlePreview(_ row: PanelRow) -> some View {
        card { PreviewContent(row: row, compact: false) }
        Text(metadata(for: row))
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        HStack {
            if let item = clipItem(row) {
                Button {
                    state.togglePin([item.id])
                } label: {
                    Image(systemName: item.pinned ? "pin.fill" : "pin")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(item.pinned ? L10n.t("action.unpin") : L10n.t("action.pin"))
            }
            Spacer()
            Button {
                AppController.shared.panel.editCursor()
            } label: {
                PillLabel(title: L10n.t("action.editShort"), hint: "⌘E")
            }
            .buttonStyle(.plain)
        }
    }

    private func clipItem(_ row: PanelRow) -> ClipItem? {
        if case .clip(let item) = row { return item }
        return nil
    }

    // MARK: Multi

    @ViewBuilder private func multiPreview(_ rows: [PanelRow]) -> some View {
        ScrollView {
            VStack(spacing: 8) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    card {
                        PreviewContent(row: row, compact: true)
                            .frame(maxHeight: 96)
                    }
                    .overlay(alignment: .topLeading) {
                        NumberBadge(number: index + 1, size: 20)
                            .offset(x: -6, y: -6)
                    }
                    .padding(.top, 6)
                    .padding(.leading, 6)
                }
            }
        }
        HStack {
            Text(L10n.f("preview.selectedCount", rows.count))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                AppController.shared.panel.commit(copyOnly: false)
            } label: {
                PillLabel(title: L10n.t("action.paste"), hint: "↩", prominent: true)
            }
            .buttonStyle(.plain)
        }
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content()
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08))
            )
    }

    // MARK: Metadata line

    private func metadata(for row: PanelRow) -> String {
        var parts: [String] = []
        switch row {
        case .clip(let item):
            switch item.kind {
            case .image:
                parts.append("PNG")
                if let f = item.imageFile, let size = Fmt.fileSize(ImageStore.url(for: f)) { parts.append(Fmt.bytes(size)) }
                if let w = item.imageWidth, let h = item.imageHeight { parts.append("\(w)×\(h)") }
            case .text, .link:
                parts.append(L10n.f("row.chars", (item.text ?? "").count))
            case .color:
                if let s = item.text, let c = ColorParser.parse(s) { parts.append(ColorConvert.rgbString(c)) }
            case .file:
                parts.append(L10n.f("preview.fileCount", (item.filePaths ?? []).count))
            }
            if let app = item.sourceAppName, !app.isEmpty { parts.append(app) }
            parts.append(Fmt.relative(item.updatedAt))
        case .snippet(let s):
            parts.append(s.folder.isEmpty ? L10n.t("section.noFolder") : s.folder)
            if s.imageFile == nil { parts.append(L10n.f("row.chars", s.text.count)) }
            let names = Placeholders.customNames(in: s.text)
            if !names.isEmpty { parts.append(names.map { "{{\($0)}}" }.joined(separator: " ")) }
        case .file(let url, let date):
            if let size = Fmt.fileSize(url) { parts.append(Fmt.bytes(size)) }
            if let date { parts.append(Fmt.relative(date)) }
        }
        return parts.joined(separator: " · ")
    }
}

/// The content inside a preview card.
@MainActor struct PreviewContent: View {
    let row: PanelRow
    let compact: Bool
    @Environment(\.panelFontScale) private var scale

    var body: some View {
        switch row {
        case .clip(let item):
            clipContent(item)
        case .snippet(let s):
            if let f = s.imageFile {
                imageView(f)
            } else {
                textView(s.name.isEmpty ? s.text : s.name + "\n\n" + s.text)
            }
        case .file(let url, _):
            fileView(url)
        }
    }

    @ViewBuilder private func clipContent(_ item: ClipItem) -> some View {
        switch item.kind {
        case .text:
            textView(item.text ?? "")
        case .link:
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 8) {
                    if let fav = FaviconStore.image(item.faviconFile) {
                        Image(nsImage: fav)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: compact ? 16 : 24, height: compact ? 16 : 24)
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    if let t = item.linkTitle, !t.isEmpty {
                        Text(t).font(.system(size: 13 * scale, weight: .semibold)).lineLimit(compact ? 1 : 3)
                    }
                }
                Text(item.text ?? "")
                    .font(.system(size: 12 * scale))
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(compact ? 2 : 6)
                    .textSelection(.enabled)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .image:
            if let f = item.imageFile {
                imageView(f)
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
        case .color:
            colorView(item.text ?? "")
        case .file:
            filesView(item.filePaths ?? [])
        }
    }

    private func textView(_ text: String) -> some View {
        Group {
            if compact {
                Text(ClipItem.condense(text, limit: 300))
                    .font(.system(size: 12 * scale))
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView {
                    Text(ClipItem.condense(text, limit: 20_000))
                        .font(.system(size: 13 * scale))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func imageView(_ file: String) -> some View {
        Group {
            if let img = (compact ? ImageStore.thumbnail(file, maxPixel: 300) : ImageStore.thumbnail(file, maxPixel: 900)) {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder private func colorView(_ text: String) -> some View {
        if let c = ColorParser.parse(text) {
            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
                    .frame(maxHeight: compact ? 40 : 140)
                if !compact {
                    ForEach([ColorConvert.hexString(c), ColorConvert.rgbString(c),
                             ColorConvert.hslString(c), ColorConvert.oklchString(c)], id: \.self) { s in
                        Text(s).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                    }
                } else {
                    Text(ColorConvert.hexString(c)).font(.system(size: 12, design: .monospaced))
                }
                Spacer(minLength: 0)
            }
        } else {
            textView(text)
        }
    }

    private func filesView(_ paths: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(paths.prefix(compact ? 2 : 12).enumerated()), id: \.offset) { _, p in
                HStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: p))
                        .resizable()
                        .frame(width: compact ? 18 : 28, height: compact ? 18 : 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text((p as NSString).lastPathComponent).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        if !compact {
                            Text(((p as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fileView(_ url: URL) -> some View {
        VStack(spacing: 8) {
            Spacer(minLength: 0)
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: compact ? 32 : 96, height: compact ? 32 : 96)
            Text(url.lastPathComponent).font(.system(size: 12, weight: .medium)).lineLimit(2)
            if !compact {
                Text((url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }
}
