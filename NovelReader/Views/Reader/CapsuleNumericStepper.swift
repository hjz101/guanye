import SwiftUI

/// Triple-capsule numeric stepper (`[ - ] [ <value> <unit> ] [ + ]`):
/// side capsules step by `step`; tapping the center capsule opens inline numeric keyboard entry.
struct CapsuleNumericStepper: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var unit: String = "pt"
    var decimals: Int = 0
    let palette: AppSkinPalette
    var compact: Bool = false
    var onChanged: (() -> Void)? = nil

    @State private var isEditingText = false
    @State private var draftText = ""
    @FocusState private var isFieldFocused: Bool

    private var canDecrease: Bool { value - step * 0.25 > range.lowerBound }
    private var canIncrease: Bool { value + step * 0.25 < range.upperBound }

    private var formattedNumber: String {
        if decimals > 0 {
            let text = String(format: "%.\(decimals)f", value)
            if text.contains(".") {
                return text.replacingOccurrences(of: #"(\.\d*?)0+$"#, with: "$1", options: .regularExpression)
                    .replacingOccurrences(of: #"\.$"#, with: "", options: .regularExpression)
            }
            return text
        }
        return "\(Int(value.rounded()))"
    }

    var body: some View {
        let sideWidth: CGFloat = compact ? 38 : 44
        let height: CGFloat = compact ? 34 : 38

        HStack(spacing: 6) {
            Button {
                adjust(by: -step)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: compact ? 12 : 13, weight: .bold))
                    .foregroundStyle(canDecrease ? palette.inkPrimary : palette.inkMuted.opacity(0.45))
                    .frame(width: sideWidth, height: height)
                    .liquidGlassSurface(palette, in: Capsule(), interactive: canDecrease)
            }
            .buttonStyle(.plain)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .disabled(!canDecrease)
            .accessibilityLabel("减少\(unit)")

            Group {
                if isEditingText {
                    HStack(spacing: 3) {
                        TextField("", text: $draftText)
                            .keyboardType(decimals > 0 || step < 1 ? .decimalPad : .numberPad)
                            .multilineTextAlignment(.center)
                            .font(.system(size: compact ? 13 : 14, weight: .semibold, design: .monospaced))
                            .foregroundStyle(palette.inkPrimary)
                            .focused($isFieldFocused)
                            .submitLabel(.done)
                            .onSubmit { commitDraft() }
                            .frame(minWidth: 32)
                        if !unit.isEmpty {
                            Text(unit)
                                .font(.caption2)
                                .foregroundStyle(palette.inkMuted)
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(minWidth: compact ? 64 : 76)
                    .frame(height: height)
                    .liquidGlassSurface(palette, in: Capsule(), interactive: true, tintOverride: palette.accent.opacity(0.14))
                    .overlay(Capsule().strokeBorder(palette.accent, lineWidth: 1.2))
                } else {
                    Button {
                        draftText = formattedNumber
                        isEditingText = true
                        Task { @MainActor in
                            isFieldFocused = true
                        }
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(formattedNumber)
                                .font(.system(size: compact ? 13.5 : 15, weight: .semibold, design: .monospaced))
                                .foregroundStyle(palette.inkPrimary)
                            if !unit.isEmpty {
                                Text(unit)
                                    .font(.caption2)
                                    .foregroundStyle(palette.inkMuted)
                            }
                        }
                        .padding(.horizontal, compact ? 12 : 16)
                        .frame(minWidth: compact ? 64 : 76)
                        .frame(height: height)
                        .liquidGlassSurface(palette, in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel("直接输入数值，当前 \(formattedNumber)\(unit)")
                }
            }

            Button {
                adjust(by: step)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: compact ? 12 : 13, weight: .bold))
                    .foregroundStyle(canIncrease ? palette.inkPrimary : palette.inkMuted.opacity(0.45))
                    .frame(width: sideWidth, height: height)
                    .liquidGlassSurface(palette, in: Capsule(), interactive: canIncrease)
            }
            .buttonStyle(.plain)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .disabled(!canIncrease)
            .accessibilityLabel("增加\(unit)")
        }
        .onDisappear {
            if isEditingText { commitDraft() }
        }
        .onChange(of: isFieldFocused) { _, focused in
            if !focused && isEditingText {
                commitDraft()
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if isFieldFocused {
                    if range.lowerBound < 0 {
                        Button("±") {
                            draftText = draftText.hasPrefix("-") ? String(draftText.dropFirst()) : "-" + draftText
                        }
                    }
                    Spacer()
                    Button("确定") {
                        commitDraft()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private func adjust(by delta: Double) {
        if isEditingText {
            isFieldFocused = false
            isEditingText = false
        }
        let next = Self.clamped(value + delta, range: range, step: step)
        if abs(next - value) > 0.0001 {
            value = next
            onChanged?()
        }
    }

    private func commitDraft() {
        isEditingText = false
        isFieldFocused = false
        let normalized = draftText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "，", with: ".")
            .replacingOccurrences(of: ",", with: ".")
        guard let parsed = Double(normalized), parsed.isFinite else { return }
        let clampedValue = min(max(parsed, range.lowerBound), range.upperBound)
        if abs(clampedValue - value) > 0.0001 {
            value = clampedValue
            onChanged?()
        }
    }

    static func clamped(_ candidate: Double, range: ClosedRange<Double>, step: Double) -> Double {
        let clamped = min(max(candidate, range.lowerBound), range.upperBound)
        guard step > 0 else { return clamped }
        let steps = (clamped / step).rounded()
        return min(max(steps * step, range.lowerBound), range.upperBound)
    }
}
