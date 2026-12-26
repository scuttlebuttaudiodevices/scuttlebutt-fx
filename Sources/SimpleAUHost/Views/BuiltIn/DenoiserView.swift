import SwiftUI
import CAudioCore

private final class DenoiserMeterBallistics {
    var levelsDB: [Float] = Array(repeating: -60, count: 5)
    var grDB: [Float] = Array(repeating: 0, count: 5)
    var lastTime: TimeInterval = 0

    func step(processor: BuiltInDSPProcessor, date: Date) {
        let t = date.timeIntervalSinceReferenceDate
        let dt = (lastTime == 0) ? (1.0 / 60.0) : min(0.05, max(0.001, t - lastTime))
        lastTime = t

        for b in 0..<5 {
            var lvl: Float = -60
            var gr: Float = 0
            processor.readDenoiserMeterBand(UInt(b), levelDB: &lvl, reductionDB: &gr)
            levelsDB[b] = lvl > levelsDB[b] ? lvl : max(-60, levelsDB[b] - Float(72.0 * dt))
            grDB[b] = gr < grDB[b] ? gr : min(0, grDB[b] + Float(42.0 * dt))
        }
    }
}

public struct DenoiserView: View {
    public let processor: BuiltInDSPProcessor
    public let isDocked: Bool
    public let onChange: () -> Void

    @EnvironmentObject private var theme: ScuttlebuttThemeStore

    private let bandLabels = ["<200", "200–1k", "1k–3.5k", "3.5k–8k", ">8k"]

    @State private var thresholdDB: Double
    @State private var rangeDB: Double
    @State private var attackMs: Double
    @State private var releaseMs: Double
    @State private var hpfHz: Double
    @State private var lpfHz: Double
    @State private var isLearning: Bool
    @State private var trims: [Double]
    @State private var meters = DenoiserMeterBallistics()

    private let learnTimer = Timer.publish(every: 1.0 / 15.0, on: .main, in: .common).autoconnect()

    public init(processor: BuiltInDSPProcessor, isDocked: Bool = false, onChange: @escaping () -> Void) {
        self.processor = processor
        self.isDocked = isDocked
        self.onChange = onChange
        _thresholdDB = State(initialValue: Double(processor.denoiserThresholdDB))
        _rangeDB = State(initialValue: Double(processor.denoiserRangeDB))
        _attackMs = State(initialValue: Double(processor.denoiserAttackMs))
        _releaseMs = State(initialValue: Double(processor.denoiserReleaseMs))
        _hpfHz = State(initialValue: Double(processor.denoiserHPFHz))
        _lpfHz = State(initialValue: Double(processor.denoiserLPFHz))
        _isLearning = State(initialValue: processor.denoiserLearnActive)
        _trims = State(initialValue: (0..<5).map { Double(processor.denoiserBandTrimDB(atBand: UInt($0))) })
    }

    public var body: some View {
        let finish = theme.finish
        VStack(spacing: 14) {
            // Header
            HStack(spacing: 10) {
                if !isDocked {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("SCRATCH CATCHER")
                            .font(ScuttlebuttFont.display(15))
                            .tracking(1.6)
                            .foregroundColor(finish.ink)
                        Text("5-Band LR4 Phase-Matched Downward Expander")
                            .font(ScuttlebuttFont.label(9.5))
                            .foregroundColor(finish.textSecondary)
                    }
                } else {
                    Text("5-Band LR4 Downward Expander · Zero Latency")
                        .font(ScuttlebuttFont.label(10))
                        .foregroundColor(finish.textSecondary)
                }

                Spacer()

                Button {
                    isLearning.toggle()
                    processor.denoiserLearnActive = isLearning
                    if !isLearning {
                        trims = (0..<5).map { Double(processor.denoiserBandTrimDB(atBand: UInt($0))) }
                        onChange()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(isLearning ? finish.accentSecondary : finish.textSecondary.opacity(0.45))
                            .frame(width: 7, height: 7)
                            .shadow(color: isLearning ? finish.accentSecondary.opacity(0.8) : .clear, radius: 4)
                        Text(isLearning ? "LEARNING..." : "LEARN NOISE")
                            .font(ScuttlebuttFont.label(9.5))
                            .tracking(0.8)
                    }
                    .foregroundColor(isLearning ? finish.accentSecondary : finish.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(isLearning ? finish.accentSecondary.opacity(0.18) : finish.cardFill)
                    .cornerRadius(6)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(isLearning ? finish.accentSecondary.opacity(0.75) : finish.ink.opacity(0.32), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)

                Button {
                    processor.resetDenoiserBandTrims()
                    trims = Array(repeating: 0, count: 5)
                    onChange()
                } label: {
                    Text("RESET TRIMS")
                        .font(ScuttlebuttFont.label(9))
                        .tracking(0.7)
                        .foregroundColor(finish.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(finish.cardFill)
                        .cornerRadius(6)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(finish.ink.opacity(0.24), lineWidth: 0.9)
                        )
                }
                .buttonStyle(.plain)
            }

            // 5-Band Recessed Glass Meter Well + Trim Sliders
            VStack(spacing: 10) {
                TimelineView(.periodic(from: .now, by: 1.0 / 60.0)) { timeline in
                    let tickDate = timeline.date
                    let _ = meters.step(processor: processor, date: tickDate)
                    let levelsSnapshot = meters.levelsDB
                    let grSnapshot = meters.grDB
                    HStack(spacing: 10) {
                        ForEach(0..<5, id: \.self) { b in
                            let lvlDB = levelsSnapshot[b]
                            let grDB = grSnapshot[b]
                            VStack(spacing: 5) {
                                Text(String(format: "%.1f", grDB))
                                    .font(ScuttlebuttFont.mono(9, weight: .bold))
                                    .foregroundColor(grDB < -0.5 ? finish.meterHigh : finish.scopeCurveStatic.opacity(0.5))
                                    .monospacedDigit()

                                Canvas { ctx, size in
                                    let _ = tickDate
                                    let lvlFrac = CGFloat(max(0, min(1, (lvlDB + 60.0) / 60.0)))
                                    let grFrac = CGFloat(max(0, min(1, abs(grDB) / 36.0)))
                                    let trackRect = CGRect(origin: .zero, size: size)
                                    let trackPath = Path(roundedRect: trackRect, cornerRadius: 4)
                                    ctx.fill(trackPath, with: .color(Color.white.opacity(0.05)))
                                    ctx.stroke(trackPath, with: .color(finish.ink.opacity(0.16)), lineWidth: 0.7)

                                    let innerH = max(0, size.height - 6)

                                    // Signal Level rising bar (warm gold / cream)
                                    let lvlH = innerH * lvlFrac
                                    if lvlH > 0.5 {
                                        let lvlRect = CGRect(
                                            x: 5,
                                            y: size.height - 3 - lvlH,
                                            width: size.width * 0.40,
                                            height: lvlH
                                        )
                                        ctx.fill(
                                            Path(roundedRect: lvlRect, cornerRadius: 2.5),
                                            with: .linearGradient(
                                                Gradient(colors: [finish.meterLow, finish.meterMid]),
                                                startPoint: CGPoint(x: lvlRect.midX, y: lvlRect.maxY),
                                                endPoint: CGPoint(x: lvlRect.midX, y: lvlRect.minY)
                                            )
                                        )
                                    }

                                    // Gain Reduction descending curtain (amber / crimson)
                                    let grH = innerH * grFrac
                                    if grH > 0.5 {
                                        let grW = size.width * 0.36
                                        let grRect = CGRect(
                                            x: size.width - 5 - grW,
                                            y: 3,
                                            width: grW,
                                            height: grH
                                        )
                                        ctx.fill(
                                            Path(roundedRect: grRect, cornerRadius: 2.5),
                                            with: .linearGradient(
                                                Gradient(colors: [finish.meterClip, finish.meterHigh]),
                                                startPoint: CGPoint(x: grRect.midX, y: grRect.minY),
                                                endPoint: CGPoint(x: grRect.midX, y: grRect.maxY)
                                            )
                                        )
                                    }
                                }
                                .frame(height: 155)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }

                // Per-band trim sliders (compact row right beneath the dark meter well)
                HStack(spacing: 10) {
                    ForEach(0..<5, id: \.self) { b in
                        VStack(spacing: 3) {
                            Slider(value: Binding(
                                get: { trims[b] },
                                set: { newVal in
                                    trims[b] = newVal
                                    processor.setDenoiserBandTrimDB(Float(newVal), atBand: UInt(b))
                                    onChange()
                                }
                            ), in: -24...24)
                            .controlSize(.mini)
                            .tint(finish.ink)
                            .onTapGesture(count: 2) {
                                trims[b] = 0
                                processor.setDenoiserBandTrimDB(0, atBand: UInt(b))
                                onChange()
                            }

                            Text(String(format: "%+.0f dB", trims[b]))
                                .font(ScuttlebuttFont.mono(8.5, weight: .semibold))
                                .foregroundColor(finish.scopeCurveStatic)
                                .monospacedDigit()

                            Text(bandLabels[b])
                                .font(ScuttlebuttFont.label(8.5))
                                .tracking(0.6)
                                .foregroundColor(finish.scopeCurveStatic.opacity(0.62))
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(12)
            .background(finish.panelWell)
            .cornerRadius(10)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(finish.ink.opacity(0.42), lineWidth: 1.0)
            )

            // 6-Knob 7-Step Swell Control Deck
            VStack(spacing: 12) {
                HStack(spacing: 0) {
                    ScuttlebuttKnob(
                        title: "THRESHOLD",
                        value: $thresholdDB,
                        range: -60...0,
                        displayText: String(format: "%.1f dB", thresholdDB),
                        defaultValue: -40.0,
                        diameter: 46,
                        onCommit: { processor.denoiserThresholdDB = Float(thresholdDB); onChange() }
                    )
                    .frame(maxWidth: .infinity)

                    ScuttlebuttKnob(
                        title: "RANGE",
                        value: $rangeDB,
                        range: -48...0,
                        displayText: String(format: "%.1f dB", rangeDB),
                        defaultValue: -11.0,
                        diameter: 46,
                        onCommit: { processor.denoiserRangeDB = Float(rangeDB); onChange() }
                    )
                    .frame(maxWidth: .infinity)

                    ScuttlebuttKnob(
                        title: "ATTACK",
                        value: $attackMs,
                        range: 1...50,
                        displayText: String(format: "%.1f ms", attackMs),
                        defaultValue: 3.5,
                        diameter: 46,
                        onCommit: { processor.denoiserAttackMs = Float(attackMs); onChange() }
                    )
                    .frame(maxWidth: .infinity)
                }

                HStack(spacing: 0) {
                    ScuttlebuttKnob(
                        title: "RELEASE",
                        value: $releaseMs,
                        range: 20...500,
                        displayText: String(format: "%.0f ms", releaseMs),
                        defaultValue: 160.0,
                        diameter: 42,
                        onCommit: { processor.denoiserReleaseMs = Float(releaseMs); onChange() }
                    )
                    .frame(maxWidth: .infinity)

                    ScuttlebuttKnob(
                        title: "HPF",
                        value: $hpfHz,
                        range: 20...250,
                        displayText: String(format: "%.0f Hz", hpfHz),
                        defaultValue: 30.0,
                        diameter: 42,
                        isLogarithmic: true,
                        onCommit: { processor.denoiserHPFHz = Float(hpfHz); onChange() }
                    )
                    .frame(maxWidth: .infinity)

                    ScuttlebuttKnob(
                        title: "LPF",
                        value: $lpfHz,
                        range: 4000...20000,
                        displayText: String(format: "%.1fk", lpfHz / 1000.0),
                        defaultValue: 17000.0,
                        diameter: 42,
                        isLogarithmic: true,
                        onCommit: { processor.denoiserLPFHz = Float(lpfHz); onChange() }
                    )
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 8)
            .background(finish.cardFill)
            .cornerRadius(10)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(finish.ink.opacity(0.24), lineWidth: 0.9)
            )

            Spacer(minLength: 0)
        }
        .onReceive(learnTimer) { _ in
            if isLearning {
                trims = (0..<5).map { Double(processor.denoiserBandTrimDB(atBand: UInt($0))) }
            }
        }
    }
}
