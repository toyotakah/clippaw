import SwiftUI
import AppKit

/// One list row. Text-like rows are ~38pt and single-line; image rows ~72pt.
/// Right side: compact relative time ("2m"), or the numbered badge when the
/// row is part of a multi-selection.
@MainActor struct RowView: View {
    let row: PanelRow
    let selected: Bool
    /// 1-based position in a multi-selection (nil = not multi-selected).
    let badge: Int?
    @Environment(\.panelFontScale) private var scale

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            leading
            content
            Spacer(minLength: 6)
            if isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
            trailing
        }
        .padding(.horizontal, 10)
        .frame(height: isImageRow ? PanelMetrics.imageRowHeight : (PanelMetrics.textRowHeight * scale).rounded())
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.16) : Color.clear)
        )
        .contentShape(Rectangle())
    }

    // MARK: Kind helpers

    private var isPinned: Bool {
        if case .clip(let c) = row { return c.pinned }
        return false
    }

    private var imageFile: String? {
        switch row {
        case .clip(let item): return item.kind == .image ? item.imageFile : nil
        case .snippet(let s): return s.imageFile
        case .file: return nil
        }
    }

    private var isImageRow: Bool { imageFile != nil }

    // MARK: Leading icon

    @ViewBuilder private var leading: some View {
        switch row {
        case .clip(let item):
            if item.kind == .link, let fav = FaviconStore.image(item.faviconFile) {
                Image(nsImage: fav)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 18, height: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .frame(width: 20, height: 20)
            } else if let icon = AppIconCache.icon(bundleID: item.sourceBundleID) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 20, height: 20)
            } else {
                symbolIcon(fallbackSymbol(for: item.kind))
            }
        case .snippet(let s):
            symbolIcon(Placeholders.hasPlaceholders(s.text) ? "curlybraces" : "text.badge.star",
                       color: FolderColor.color(for: s.folder))
        case .file(let url, _):
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 20, height: 20)
        }
    }

    private func fallbackSymbol(for kind: ClipKind) -> String {
        switch kind {
        case .text: return "doc.plaintext"
        case .link: return "link"
        case .image: return "photo"
        case .file: return "doc"
        case .color: return "paintpalette"
        }
    }

    private func symbolIcon(_ name: String, color: Color = Color.secondary) -> some View {
        Image(systemName: name)
            .font(.system(size: 13))
            .foregroundStyle(color)
            .frame(width: 20, height: 20)
    }

    // MARK: Content

    /// Parsed color for color items.
    private var colorValue: RGBColor? {
        guard case .clip(let item) = row, item.kind == .color, let s = item.text else { return nil }
        return ColorParser.parse(s)
    }

    @ViewBuilder private var content: some View {
        if let f = imageFile {
            thumbnail(f)
        } else if let c = colorValue {
            HStack(spacing: 8) {
                Circle()
                    .fill(Color(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: c.a))
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.15)))
                    .frame(width: 18, height: 18)
                Text(ColorConvert.hexString(c))
                    .font(.system(size: 13 * scale, design: .monospaced))
                    .lineLimit(1)
            }
        } else {
            Text(primaryText)
                .font(.system(size: 13 * scale))
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(.primary)
        }
    }

    private func thumbnail(_ file: String) -> some View {
        Group {
            if let thumb = ImageStore.thumbnail(file, maxPixel: 200) {
                Image(nsImage: thumb)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Color.primary.opacity(0.06)
                    .overlay(Image(systemName: "photo").foregroundStyle(.secondary))
            }
        }
        .frame(width: 96, height: 58)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }

    /// Single-line text (newlines collapsed).
    private var primaryText: String {
        let raw: String
        switch row {
        case .clip(let item):
            switch item.kind {
            case .link:
                if let t = item.linkTitle, !t.isEmpty { raw = t } else { raw = item.text ?? "" }
            default:
                raw = item.previewText
            }
        case .snippet(let s):
            let body = ClipItem.condense(s.text, limit: 200)
            raw = s.name.isEmpty ? body : "\(s.name) — \(body)"
        case .file(let url, _):
            raw = url.lastPathComponent
        }
        let single = raw.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
        return single.isEmpty ? L10n.t("row.empty") : single
    }

    // MARK: Trailing

    @ViewBuilder private var trailing: some View {
        if let badge {
            NumberBadge(number: badge)
        } else if let date = rowDate {
            Text(Fmt.short(date))
                .font(.system(size: 11 * scale))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private var rowDate: Date? {
        switch row {
        case .clip(let item): return item.updatedAt
        case .snippet: return nil
        case .file(_, let date): return date
        }
    }
}
