import SwiftUI
import CAudioCore

public struct MonoUtilityView: View {
    public let processor: BuiltInDSPProcessor
    public let isDocked: Bool
    public let onChange: () -> Void

    @EnvironmentObject private var theme: ScuttlebuttThemeStore

    private let modes: [(mode: BuiltInMonoMode, label: String)] = [
        (.stereo, "STEREO"),
        (.monoSum, "MONO (L+R)"),
        (.leftToMono, "L → MONO"),
        (.rightToMono, "R → MONO"),
        (.monoToLeft, "MONO → L"),
        (.monoToRight, "MONO → R"),
        (.midOnly, "MID ONLY"),
        (.sideOnly, "SIDE ONLY")
    ]

    @State private var mode: BuiltInMonoMode
    @State private var width: Double
    @State private var bassMonoEnabled: Bool
    @State private var bassMonoFreqHz: Double
    @State private var gainTrimDB: Double
    @State private var invertL: Bool
    @State private var invertR: Bool
    @State private var swapLR: Bool
    @State private var outputGainDB: Double

    public init(processor: BuiltInDSPProcessor, isDocked: Bool = false, onChange: @escaping () -> Void) {
        self.processor = processor
        self.isDocked = isDocked
        self.onChange = onChange
        _mode = State(initialValue: processor.monoMode)
        _width = State(initialValue: Double(processor.monoWidth))
        _bassMonoEnabled = State(initialValue: processor.monoBassMonoEnabled)
        _bassMonoFreqHz = State(initialValue: Double(processor.monoBassMonoFreqHz))
        _gainTrimDB = State(initialValue: Double(processor.monoGainTrimDB))
        _invertL = State(initialValue: processor.monoInvertL)
        _invertR = State(initialValue: processor.monoInvertR)
        _swapLR = State(initialValue: processor.monoSwapLR)
        _outputGainDB = State(initialValue: Double(processor.monoOutputGainDB))
    }

    public var body: some View {
        let finish = theme.finish
        VStack(spacing: 14) {
            if !isDocked {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("MONO UTILITY")
                            .font(ScuttlebuttFont.display(15))
                            .tracking(1.6)
                            .foregroundColor(finish.ink)
                        Text("Single-Speaker Mono, Mid/Side, Width & Bass Mono")
                            .font(ScuttlebuttFont.label(9.5))
                            .foregroundColor(finish.textSecondary)
                    }
                    Spacer()
                }
            } else {
                HStack {
                    Text("Single-Speaker Mono, Mid/Side, Width & Bass Mono")
                        .font(ScuttlebuttFont.label(10))
                        .foregroundColor(finish.textSecondary)
                    Spacer()
                }
            }

            // Semi-Circular Vintage Phase Correlation Arc Gauge
            VintagePhaseArcMeter(processor: processor)

            // 4x2 Illuminated Mode Pad Matrix
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 4), spacing: 7) {
                ForEach(modes, id: \.mode) { item in
                    let active = (mode == item.mode)
                    Button {
                        mode = item.mode
                        processor.monoMode = item.mode
                        onChange()
                    } label: {
                        Text(item.label)
                            .font(ScuttlebuttFont.label(9.5))
                            .tracking(0.6)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(active ? finish.ink : finish.cardFill)
                            .foregroundColor(active ? (finish.isDark ? Color.black : Color.white) : finish.textPrimary)
                            .cornerRadius(6)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(active ? finish.ink : finish.ink.opacity(0.24), lineWidth: 1.0)
                            )
                            .shadow(color: active ? finish.ink.opacity(0.28) : .clear, radius: 4)
                    }
                    .buttonStyle(.plain)
                }
            }

            // Sum Trim & Utility Toggle Lamps
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    Text("SUM TRIM")
                        .font(ScuttlebuttFont.label(9))
                        .tracking(0.9)
                        .foregroundColor(finish.textSecondary)

                    HStack(spacing: 4) {
                        ForEach([(0.0, "0 dB"), (-3.0, "-3 dB"), (-6.0, "-6 dB")], id: \.0) { val, lbl in
                            let active = abs(gainTrimDB - val) < 0.01
                            Button {
                                gainTrimDB = val
                                processor.monoGainTrimDB = Float(val)
                                onChange()
                            } label: {
                                Text(lbl)
                                    .font(ScuttlebuttFont.mono(9, weight: .bold))
                                    .foregroundColor(active ? (finish.isDark ? Color.black : Color.white) : finish.textSecondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(active ? finish.ink : Color.clear)
                                    .cornerRadius(4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(2)
                    .background(finish.cardFill)
                    .cornerRadius(5)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(finish.ink.opacity(0.24), lineWidth: 0.8)
                    )

                    Spacer()

                    lampToggle(title: "BASS MONO", isOn: $bassMonoEnabled, finish: finish) {
                        processor.monoBassMonoEnabled = bassMonoEnabled; onChange()
                    }
                }

                Divider().background(finish.ink.opacity(0.16))

                // 3 Rotary 7-Step Swell Knobs + Phase/Swap Lamps
                HStack(alignment: .center, spacing: 12) {
                    ScuttlebuttKnob(
                        title: "WIDTH",
                        value: $width,
                        range: 0...1.5,
                        displayText: String(format: "%.0f%%", width * 100.0),
                        defaultValue: 1.0,
                        diameter: 46,
                        onCommit: { processor.monoWidth = Float(width); onChange() }
                    )
                    .frame(maxWidth: .infinity)

                    ScuttlebuttKnob(
                        title: "BASS FREQ",
                        value: $bassMonoFreqHz,
                        range: 40...300,
                        displayText: String(format: "%.0f Hz", bassMonoFreqHz),
                        defaultValue: 130.0,
                        diameter: 46,
                        isLogarithmic: true,
                        isDisabled: !bassMonoEnabled,
                        onCommit: { processor.monoBassMonoFreqHz = Float(bassMonoFreqHz); onChange() }
                    )
                    .frame(maxWidth: .infinity)

                    ScuttlebuttKnob(
                        title: "OUTPUT",
                        value: $outputGainDB,
                        range: -12...12,
                        displayText: String(format: "%+.1f dB", outputGainDB),
                        defaultValue: 0.0,
                        diameter: 46,
                        onCommit: { processor.monoOutputGainDB = Float(outputGainDB); onChange() }
                    )
                    .frame(maxWidth: .infinity)
                }

                HStack(spacing: 8) {
                    lampToggle(title: "Ø L", isOn: $invertL, finish: finish) {
                        processor.monoInvertL = invertL; onChange()
                    }
                    lampToggle(title: "Ø R", isOn: $invertR, finish: finish) {
                        processor.monoInvertR = invertR; onChange()
                    }
                    lampToggle(title: "SWAP L↔R", isOn: $swapLR, finish: finish) {
                        processor.monoSwapLR = swapLR; onChange()
                    }
                    Spacer()
                }
            }
            .padding(12)
            .background(finish.cardFill)
            .cornerRadius(10)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(finish.ink.opacity(0.24), lineWidth: 0.9)
            )

            Spacer(minLength: 0)
        }
    }

    private func lampToggle(title: String, isOn: Binding<Bool>, finish: ScuttlebuttFinish, action: @escaping () -> Void) -> some View {
        Button {
            isOn.wrappedValue.toggle()
            action()
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(isOn.wrappedValue ? finish.pilotActive : finish.textSecondary.opacity(0.35))
                    .frame(width: 6, height: 6)
                    .shadow(color: isOn.wrappedValue ? finish.pilotActive.opacity(0.8) : .clear, radius: 3)
                Text(title)
                    .font(ScuttlebuttFont.label(8.5))
                    .tracking(0.7)
            }
            .foregroundColor(isOn.wrappedValue ? finish.textPrimary : finish.textSecondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(isOn.wrappedValue ? finish.cardSelectedFill : finish.cardFill)
            .cornerRadius(5)
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(isOn.wrappedValue ? finish.pilotActive.opacity(0.75) : finish.ink.opacity(0.24), lineWidth: 0.9)
            )
        }
        .buttonStyle(.plain)
    }
}
