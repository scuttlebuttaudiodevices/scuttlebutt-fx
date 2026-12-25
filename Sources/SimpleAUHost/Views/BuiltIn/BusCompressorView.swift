import SwiftUI
import CAudioCore

public struct BusCompressorView: View {
    public let processor: BuiltInDSPProcessor
    public let isDocked: Bool
    public let onChange: () -> Void

    @EnvironmentObject private var theme: ScuttlebuttThemeStore

    @State private var thresholdDB: Double
    @State private var ratio: Double
    @State private var kneeDB: Double
    @State private var attackMs: Double
    @State private var peakReleaseMs: Double
    @State private var rmsReleaseMs: Double
    @State private var crestDB: Double
    @State private var scHPFHz: Double
    @State private var stereoLink: Double
    @State private var makeupDB: Double
    @State private var dryWet: Double

    public init(processor: BuiltInDSPProcessor, isDocked: Bool = false, onChange: @escaping () -> Void) {
        self.processor = processor
        self.isDocked = isDocked
        self.onChange = onChange
        _thresholdDB = State(initialValue: Double(processor.compThresholdDB))
        _ratio = State(initialValue: Double(processor.compRatio))
        _kneeDB = State(initialValue: Double(processor.compKneeDB))
        _attackMs = State(initialValue: Double(processor.compAttackMs))
        _peakReleaseMs = State(initialValue: Double(processor.compPeakReleaseMs))
        _rmsReleaseMs = State(initialValue: Double(processor.compRMSReleaseMs))
        _crestDB = State(initialValue: Double(processor.compCrestDB))
        _scHPFHz = State(initialValue: Double(processor.compSidechainHPFHz))
        _stereoLink = State(initialValue: Double(processor.compStereoLink))
        _makeupDB = State(initialValue: Double(processor.compMakeupDB))
        _dryWet = State(initialValue: Double(processor.compDryWet))
    }

    public var body: some View {
        let finish = theme.finish
        VStack(spacing: 14) {
            if !isDocked {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("BUS COMPRESSOR")
                            .font(ScuttlebuttFont.display(15))
                            .tracking(1.6)
                            .foregroundColor(finish.ink)
                        Text("Dual-Stage Peak + RMS Mastering Dynamics")
                            .font(ScuttlebuttFont.label(9.5))
                            .foregroundColor(finish.textSecondary)
                    }
                    Spacer()
                }
            } else {
                HStack {
                    Text("Dual-Stage Peak + RMS Mastering Dynamics")
                        .font(ScuttlebuttFont.label(10))
                        .foregroundColor(finish.textSecondary)
                    Spacer()
                }
            }

            // Backlit Vintage Analog VU Gain Reduction Meter
            AnalogVUGainReductionMeter(processor: processor)

            // Primary 5-Knob Mastering Row (larger Pharaoh-style 7-step swell dials)
            VStack(spacing: 14) {
                HStack(spacing: 0) {
                    ScuttlebuttKnob(
                        title: "THRESHOLD",
                        value: $thresholdDB,
                        range: -40...0,
                        displayText: String(format: "%.1f dB", thresholdDB),
                        defaultValue: -16.0,
                        diameter: 46,
                        onCommit: { processor.compThresholdDB = Float(thresholdDB); onChange() }
                    )
                    .frame(maxWidth: .infinity)

                    ScuttlebuttKnob(
                        title: "RATIO",
                        value: $ratio,
                        range: 1...10,
                        displayText: String(format: "%.1f:1", ratio),
                        defaultValue: 2.2,
                        diameter: 46,
                        onCommit: { processor.compRatio = Float(ratio); onChange() }
                    )
                    .frame(maxWidth: .infinity)

                    ScuttlebuttKnob(
                        title: "CREST",
                        value: $crestDB,
                        range: 0...12,
                        displayText: String(format: "%.1f dB", crestDB),
                        defaultValue: 7.5,
                        diameter: 46,
                        activeColor: finish.accentSecondary,
                        onCommit: { processor.compCrestDB = Float(crestDB); onChange() }
                    )
                    .frame(maxWidth: .infinity)

                    ScuttlebuttKnob(
                        title: "MAKEUP",
                        value: $makeupDB,
                        range: -6...18,
                        displayText: String(format: "%+.1f dB", makeupDB),
                        defaultValue: 0.0,
                        diameter: 46,
                        onCommit: { processor.compMakeupDB = Float(makeupDB); onChange() }
                    )
                    .frame(maxWidth: .infinity)

                    ScuttlebuttKnob(
                        title: "MIX",
                        value: $dryWet,
                        range: 0...1,
                        displayText: String(format: "%.0f%%", dryWet * 100.0),
                        defaultValue: 1.0,
                        diameter: 46,
                        onCommit: { processor.compDryWet = Float(dryWet); onChange() }
                    )
                    .frame(maxWidth: .infinity)
                }

                Divider().background(finish.ink.opacity(0.16)).padding(.horizontal, 10)

                // Secondary 6-Knob Timing & Sidechain Row
                HStack(spacing: 0) {
                    ScuttlebuttKnob(
                        title: "KNEE",
                        value: $kneeDB,
                        range: 0...12,
                        displayText: String(format: "%.1f dB", kneeDB),
                        defaultValue: 6.0,
                        diameter: 34,
                        onCommit: { processor.compKneeDB = Float(kneeDB); onChange() }
                    )
                    .frame(maxWidth: .infinity)

                    ScuttlebuttKnob(
                        title: "SC HPF",
                        value: $scHPFHz,
                        range: 20...250,
                        displayText: String(format: "%.0f Hz", scHPFHz),
                        defaultValue: 110.0,
                        diameter: 34,
                        isLogarithmic: true,
                        onCommit: { processor.compSidechainHPFHz = Float(scHPFHz); onChange() }
                    )
                    .frame(maxWidth: .infinity)

                    ScuttlebuttKnob(
                        title: "ATTACK",
                        value: $attackMs,
                        range: 0.5...100,
                        displayText: String(format: "%.1f ms", attackMs),
                        defaultValue: 18.0,
                        diameter: 34,
                        isLogarithmic: true,
                        onCommit: { processor.compAttackMs = Float(attackMs); onChange() }
                    )
                    .frame(maxWidth: .infinity)

                    ScuttlebuttKnob(
                        title: "PK REL",
                        value: $peakReleaseMs,
                        range: 10...500,
                        displayText: String(format: "%.0f ms", peakReleaseMs),
                        defaultValue: 70.0,
                        diameter: 34,
                        isLogarithmic: true,
                        onCommit: { processor.compPeakReleaseMs = Float(peakReleaseMs); onChange() }
                    )
                    .frame(maxWidth: .infinity)

                    ScuttlebuttKnob(
                        title: "RMS REL",
                        value: $rmsReleaseMs,
                        range: 50...1000,
                        displayText: String(format: "%.0f ms", rmsReleaseMs),
                        defaultValue: 320.0,
                        diameter: 34,
                        isLogarithmic: true,
                        onCommit: { processor.compRMSReleaseMs = Float(rmsReleaseMs); onChange() }
                    )
                    .frame(maxWidth: .infinity)

                    ScuttlebuttKnob(
                        title: "LINK",
                        value: $stereoLink,
                        range: 0...1,
                        displayText: String(format: "%.0f%%", stereoLink * 100.0),
                        defaultValue: 0.85,
                        diameter: 34,
                        onCommit: { processor.compStereoLink = Float(stereoLink); onChange() }
                    )
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 6)
            .background(finish.cardFill)
            .cornerRadius(10)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(finish.ink.opacity(0.24), lineWidth: 0.9)
            )

            Spacer(minLength: 0)
        }
    }
}
