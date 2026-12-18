import SwiftUI
import AppKit

@MainActor struct ColorEditorView: View {
    let target: NSRunningApplication?
    let close: () -> Void

    @PawState private var color: RGBColor
    @PawState private var input: String
    @PawState private var parseError = false

    init(initial: String, target: NSRunningApplication?, close: @escaping () -> Void) {
        self.target = target
        self.close = close
        let parsed = ColorParser.parse(initial) ?? RGBColor(r: 0.2, g: 0.5, b: 0.9)
        _color = PawState(initialValue: parsed)
        _input = PawState(initialValue: initial.isEmpty ? ColorConvert.hexString(parsed) : initial.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var hsl: HSL { ColorConvert.toHSL(color) }

    private struct Output: Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    private var outputs: [Output] {
        [Output(label: "HEX", value: ColorConvert.hexString(color)),
         Output(label: "RGB", value: ColorConvert.rgbString(color)),
         Output(label: "HSL", value: ColorConvert.hslString(color)),
         Output(label: "OKLCH", value: ColorConvert.oklchString(color))]
    }

    var body: some View {
        EditorChrome(target: target, onDone: close, onPaste: { pasteValue(ColorConvert.hexString(color)) }, accessory: {
            EmptyView()
        }, menuItems: {
            ForEach(outputs) { output in
                let value = output.value
                Button(L10n.t("action.copy") + " " + output.label) {
                    AppController.shared.outputText(value, paste: false, target: nil)
                }
            }
        }) {
            ScrollView {
                form
            }
        }
        .frame(minWidth: 420, minHeight: 520)
        .onAppear { EditorDrafts.shared.updateColor(ColorConvert.hexString(color)) }
        .onChange(of: color) { _, newValue in EditorDrafts.shared.updateColor(ColorConvert.hexString(newValue)) }
    }

    private func pasteValue(_ value: String) {
        let t = target
        EditorDrafts.shared.clear()
        close()
        AppController.shared.outputText(value, paste: true, target: t)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(.sRGB, red: color.r, green: color.g, blue: color.b, opacity: color.a))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.15)))
                    .frame(width: 84, height: 84)
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.t("color.input")).font(.caption).foregroundStyle(.secondary)
                    TextField("#RRGGBB / rgb() / hsl()", text: $input)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { parseInput() }
                        .onChange(of: input) { _, newValue in
                            // Ignore our own hex write-back (avoids 8-bit rounding feedback).
                            if newValue != ColorConvert.hexString(color) { parseInput(quiet: true) }
                        }
                    if parseError {
                        Text(L10n.t("color.parseError")).font(.caption).foregroundStyle(.red)
                    }
                }
            }

            GroupBox("RGB") {
                VStack(spacing: 4) {
                    channelSlider("R", value: Binding(get: { color.r * 255 }, set: { color.r = $0 / 255; syncInput() }), range: 0...255)
                    channelSlider("G", value: Binding(get: { color.g * 255 }, set: { color.g = $0 / 255; syncInput() }), range: 0...255)
                    channelSlider("B", value: Binding(get: { color.b * 255 }, set: { color.b = $0 / 255; syncInput() }), range: 0...255)
                    channelSlider("A", value: Binding(get: { color.a * 100 }, set: { color.a = $0 / 100; syncInput() }), range: 0...100)
                }
            }

            GroupBox("HSL") {
                VStack(spacing: 4) {
                    channelSlider("H", value: Binding(get: { hsl.h }, set: { setHSL(h: $0, s: hsl.s, l: hsl.l) }), range: 0...359)
                    channelSlider("S", value: Binding(get: { hsl.s * 100 }, set: { setHSL(h: hsl.h, s: $0 / 100, l: hsl.l) }), range: 0...100)
                    channelSlider("L", value: Binding(get: { hsl.l * 100 }, set: { setHSL(h: hsl.h, s: hsl.s, l: $0 / 100) }), range: 0...100)
                }
            }

            GroupBox(L10n.t("color.outputs")) {
                VStack(spacing: 6) {
                    ForEach(outputs) { output in
                        let label = output.label
                        let value = output.value
                        HStack {
                            Text(label).font(.caption.bold()).frame(width: 50, alignment: .leading)
                            Text(value).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                            Spacer()
                            Button(L10n.t("action.copy")) {
                                AppController.shared.outputText(value, paste: false, target: nil)
                            }
                            .controlSize(.small)
                            Button(L10n.t("action.paste")) { pasteValue(value) }
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    private func channelSlider(_ name: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 8) {
            Text(name).font(.caption.monospaced()).frame(width: 14)
            Slider(value: value, in: range)
            Text("\(Int(value.wrappedValue.rounded()))")
                .font(.caption.monospaced())
                .frame(width: 34, alignment: .trailing)
        }
    }

    private func setHSL(h: Double, s: Double, l: Double) {
        var c = ColorConvert.fromHSL(HSL(h: h, s: s, l: l))
        c.a = color.a
        color = c
        syncInput()
    }

    private func syncInput() {
        input = ColorConvert.hexString(color)
        parseError = false
    }

    private func parseInput(quiet: Bool = false) {
        if let c = ColorParser.parse(input) {
            if c != color { color = c }
            parseError = false
        } else if !quiet {
            parseError = true
        }
    }
}
