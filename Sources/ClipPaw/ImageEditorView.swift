import SwiftUI
import AppKit
import UniformTypeIdentifiers

@MainActor final class ImageDocument: ObservableObject {
    @Published private(set) var image: CGImage
    @Published private(set) var undoStack: [CGImage] = []
    /// Bumped on every change (drives draft saving).
    @Published private(set) var revision = 0

    init(image: CGImage) { self.image = image }

    func apply(_ op: (CGImage) -> CGImage?) {
        guard let out = op(image) else { NSSound.beep(); return }
        undoStack.append(image)
        if undoStack.count > 30 { undoStack.removeFirst() }
        image = out
        revision += 1
    }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        image = last
        revision += 1
    }

    var pixelSize: CGSize { CGSize(width: image.width, height: image.height) }
}

enum ImageTool: String, CaseIterable, Identifiable {
    case pen, highlight, crop, pixelate, text, number
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .pen: return "pencil.tip"
        case .highlight: return "highlighter"
        case .crop: return "crop"
        case .pixelate: return "square.grid.3x3.fill"
        case .text: return "textformat"
        case .number: return "1.circle"
        }
    }

    var titleKey: String { "img.tool." + rawValue }
}

enum ImageExportFormat: String, CaseIterable, Identifiable {
    case png, jpeg, webp
    var id: String { rawValue }

    var utType: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .webp: return .webP
        }
    }

    var label: String { rawValue.uppercased() }

    static var available: [ImageExportFormat] {
        allCases.filter { $0 != .webp || ImageOps.canWriteWebP }
    }
}

@MainActor struct ImageEditorView: View {
    @StateObject private var doc: ImageDocument
    let itemID: UUID?
    let target: NSRunningApplication?
    let close: () -> Void

    @PawState private var tool: ImageTool = .pen
    @PawState private var dragStart: CGPoint?
    @PawState private var dragCurrent: CGPoint?
    /// Pen stroke in view coordinates while drawing.
    @PawState private var penPoints: [CGPoint] = []
    @PawState private var annotationText = ""
    @PawState private var inkColor: Color = .red
    @PawState private var fontSize: Double = 32
    /// Number the next marker gets; advances after each placed marker.
    @PawState private var markerNumber: Int = 1
    /// Marker diameter in image pixels.
    @PawState private var markerSize: Double = 40
    @PawState private var resizeWidth: Int = 0
    @PawState private var format: ImageExportFormat = .png
    @PawState private var quality: Double = 0.85

    init(document: ImageDocument, itemID: UUID?, target: NSRunningApplication?, close: @escaping () -> Void) {
        _doc = StateObject(wrappedValue: document)
        self.itemID = itemID
        self.target = target
        self.close = close
    }

    var body: some View {
        EditorChrome(target: target, onDone: close, onPaste: { copyImage(paste: true) }, accessory: {
            EmptyView()
        }, menuItems: {
            Button(L10n.t("action.copy")) { copyImage(paste: false) }
            Button(L10n.t("img.saveAs")) { saveAs() }
            if let itemID {
                Button(L10n.t("editor.saveToHistory")) { saveToHistory(itemID) }
            }
            Divider()
            Button(L10n.t("img.rotate")) { doc.apply { ImageOps.rotate90($0, clockwise: true) } }
        }) {
            VStack(spacing: 0) {
                toolbar
                Divider()
                canvas
                    .background(Color(nsColor: .underPageBackgroundColor))
                Divider()
                bottomBar
            }
        }
        .frame(minWidth: 640, minHeight: 460)
        .onAppear {
            resizeWidth = doc.image.width
            EditorDrafts.shared.updateImage(doc.image, itemID: itemID)
        }
        .onChange(of: doc.image.width) { _, w in resizeWidth = w }
        .onChange(of: doc.revision) { _, _ in EditorDrafts.shared.updateImage(doc.image, itemID: itemID) }
    }

    // MARK: Toolbar: undo, color, pen, highlighter, crop, pixelate, text, number, save

    private var toolbar: some View {
        HStack(spacing: 6) {
            toolbarButton("arrow.uturn.backward", help: L10n.t("editor.undo")) { doc.undo() }
                .disabled(doc.undoStack.isEmpty)
                .keyboardShortcut("z", modifiers: .command)

            ColorPicker("", selection: $inkColor, supportsOpacity: false)
                .labelsHidden()
                .frame(width: 34)
                .help(L10n.t("img.color"))

            ForEach(ImageTool.allCases) { t in
                toolButton(t)
            }

            if tool == .text {
                TextField(L10n.t("img.textPlaceholder"), text: $annotationText)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 120, maxWidth: 220)
                    .help(L10n.t("img.textHelp"))
                Stepper(value: $fontSize, in: 8...200, step: 4) {
                    Text("\(Int(fontSize))pt").font(.system(size: 11)).monospacedDigit()
                }
                .fixedSize()
            }

            if tool == .number {
                Stepper(value: $markerNumber, in: 1...999) {
                    Text("#\(markerNumber)").font(.system(size: 11)).monospacedDigit()
                }
                .fixedSize()
                .help(L10n.t("img.numberStartHelp"))
                Stepper(value: $markerSize, in: 16...200, step: 4) {
                    Text("⌀\(Int(markerSize))").font(.system(size: 11)).monospacedDigit()
                }
                .fixedSize()
                .help(L10n.t("img.numberSizeHelp"))
            }

            Spacer(minLength: 4)

            toolbarButton("square.and.arrow.down", help: L10n.t("img.saveAs")) { saveAs() }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func toolbarButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 30, height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func toolButton(_ t: ImageTool) -> some View {
        let on = tool == t
        return Button { tool = t } label: {
            Image(systemName: t.symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(on ? Color.white : Color.primary)
                .frame(width: 30, height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(on ? Color.accentColor : Color.primary.opacity(0.06)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L10n.t(t.titleKey))
    }

    // MARK: Canvas

    private func fitRect(in size: CGSize) -> CGRect {
        let iw = CGFloat(doc.image.width), ih = CGFloat(doc.image.height)
        guard iw > 0, ih > 0, size.width > 0, size.height > 0 else { return .zero }
        let pad: CGFloat = 16
        let avail = CGSize(width: max(1, size.width - pad * 2), height: max(1, size.height - pad * 2))
        let scale = min(avail.width / iw, avail.height / ih, 4)
        let w = iw * scale, h = ih * scale
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    private func toImagePoint(_ p: CGPoint, fit: CGRect) -> CGPoint {
        guard fit.width > 0, fit.height > 0 else { return .zero }
        let x = (p.x - fit.minX) / fit.width * CGFloat(doc.image.width)
        let y = (p.y - fit.minY) / fit.height * CGFloat(doc.image.height)
        return CGPoint(x: min(max(0, x), CGFloat(doc.image.width)), y: min(max(0, y), CGFloat(doc.image.height)))
    }

    private var inkNSColor: NSColor {
        NSColor(inkColor).usingColorSpace(.sRGB) ?? NSColor.systemRed
    }

    private var canvas: some View {
        GeometryReader { geo in
            let fit = fitRect(in: geo.size)
            ZStack(alignment: .topLeading) {
                Image(decorative: doc.image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: fit.width, height: fit.height)
                    .offset(x: fit.minX, y: fit.minY)
                    .shadow(radius: 3)
                if tool == .pen, penPoints.count > 1 {
                    Path { path in
                        path.addLines(penPoints)
                    }
                    .stroke(inkColor, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                }
                if let s = dragStart, let c = dragCurrent, tool != .text, tool != .pen, tool != .number {
                    let r = CGRect(x: min(s.x, c.x), y: min(s.y, c.y), width: abs(c.x - s.x), height: abs(c.y - s.y))
                    Rectangle()
                        .fill(tool == .highlight ? inkColor.opacity(0.35) : Color.accentColor.opacity(0.12))
                        .overlay(Rectangle().stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])))
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if dragStart == nil { dragStart = v.startLocation }
                        dragCurrent = v.location
                        if tool == .pen { penPoints.append(v.location) }
                    }
                    .onEnded { v in
                        finishDrag(start: v.startLocation, end: v.location, fit: fit)
                        dragStart = nil
                        dragCurrent = nil
                        penPoints = []
                    }
            )
            .onHover { inside in
                if inside { (tool == .text ? NSCursor.iBeam : NSCursor.crosshair).push() } else { NSCursor.pop() }
            }
        }
    }

    private func finishDrag(start: CGPoint, end: CGPoint, fit: CGRect) {
        let a = toImagePoint(start, fit: fit)
        let b = toImagePoint(end, fit: fit)
        switch tool {
        case .pen:
            let pts = (penPoints.isEmpty ? [start] : penPoints).map { toImagePoint($0, fit: fit) }
            // 4pt on screen, whatever the image resolution.
            let scale = fit.width > 0 ? CGFloat(doc.image.width) / fit.width : 1
            let color = inkNSColor.cgColor
            doc.apply { ImageOps.drawStroke($0, points: pts, color: color, lineWidth: 4 * scale) }
        case .text:
            let text = annotationText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { NSSound.beep(); return }
            let color = inkNSColor
            let size = CGFloat(fontSize)
            doc.apply { ImageOps.drawText($0, text: text, at: b, fontSize: size, color: color) }
        case .number:
            let n = markerNumber
            let diameter = CGFloat(markerSize)
            let color = inkNSColor.cgColor
            let before = doc.revision
            doc.apply { ImageOps.drawNumberMarker($0, center: b, number: n, diameter: diameter, color: color) }
            if doc.revision != before { markerNumber = min(n + 1, 999) }
        case .crop, .highlight, .pixelate:
            let rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
            guard rect.width >= 3, rect.height >= 3 else { return }
            if tool == .crop {
                doc.apply { ImageOps.crop($0, rect: rect) }
            } else if tool == .highlight {
                let color = inkNSColor.withAlphaComponent(0.45).cgColor
                doc.apply { ImageOps.highlight($0, rect: rect, color: color) }
            } else {
                doc.apply { ImageOps.pixelate($0, rect: rect) }
            }
        }
    }

    // MARK: Bottom bar: rotate, resize, format, metadata

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button { doc.apply { ImageOps.rotate90($0, clockwise: true) } } label: {
                Image(systemName: "rotate.right")
            }
            .buttonStyle(.borderless)
            .help(L10n.t("img.rotate"))

            HStack(spacing: 4) {
                Text(L10n.t("img.width")).font(.system(size: 11))
                TextField("", value: $resizeWidth, format: .number)
                    .frame(width: 60)
                    .textFieldStyle(.roundedBorder)
                Button(L10n.t("img.resize")) {
                    let w = resizeWidth
                    guard w > 0, w <= 20000, w != doc.image.width else { return }
                    doc.apply { ImageOps.resize($0, width: w) }
                }
                .controlSize(.small)
            }
            .fixedSize()

            Picker(L10n.t("img.format"), selection: $format) {
                ForEach(ImageExportFormat.available) { f in Text(f.label).tag(f) }
            }
            .controlSize(.small)
            .fixedSize()
            if format != .png {
                Slider(value: $quality, in: 0.1...1)
                    .controlSize(.small)
                    .frame(width: 80)
                    .help(L10n.t("img.quality"))
                Text("\(Int(quality * 100))%").font(.system(size: 11)).monospacedDigit()
            }
            Spacer()
            Text("\(format.label) · \(doc.image.width)×\(doc.image.height)")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: Output

    private func exportData() -> Data? {
        ImageOps.encode(doc.image, type: format.utType, quality: quality)
    }

    private func saveToHistory(_ id: UUID) {
        guard let png = ImageOps.encode(doc.image, type: .png),
              AppState.shared.updateImage(id, png: png, width: doc.image.width, height: doc.image.height) else {
            NSSound.beep()
            HUD.show(L10n.t("editor.saveFailed"), symbol: "exclamationmark.triangle")
            return
        }
        EditorDrafts.shared.clear()
        HUD.show(L10n.t("hud.saved"))
        close()
    }

    private func copyImage(paste: Bool) {
        guard let png = ImageOps.encode(doc.image, type: .png) else { NSSound.beep(); return }
        let chosenFormat = format
        let typedData: Data? = chosenFormat == .png ? nil : exportData()
        let target = self.target
        let closeAction = close
        if paste { EditorDrafts.shared.clear() }
        // Record the edited image in history (as a new item), then write it.
        AppState.shared.ingestImageData(png, source: .clipPaw) { item in
            let marker = item?.id.uuidString ?? ""
            if let typedData {
                let type = NSPasteboard.PasteboardType(chosenFormat.utType.identifier)
                PasteService.write(.typedImage(type: type, data: typedData), marker: marker)
            } else {
                PasteService.write(.image(png), marker: marker)
            }
            if paste {
                closeAction()
                PasteService.paste(into: target)
            } else {
                HUD.show(L10n.t("hud.copied"), symbol: "doc.on.clipboard")
            }
        }
    }

    private func saveAs() {
        guard let data = exportData() else { NSSound.beep(); return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format.utType]
        panel.nameFieldStringValue = "ClipPaw-\(Int(Date().timeIntervalSince1970)).\(format.utType.preferredFilenameExtension ?? format.rawValue)"
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try data.write(to: url, options: .atomic)
                HUD.show(L10n.t("hud.saved"))
            } catch {
                HUD.show(error.localizedDescription, symbol: "exclamationmark.triangle")
            }
        }
    }
}
