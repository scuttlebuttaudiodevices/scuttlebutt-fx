import SwiftUI
import CAudioCore

/// Plain non-ObservableObject FFT spectrum & dynamic detector ballistics updated inside
/// TimelineView + Canvas so live analyzers run smoothly at 60 Hz without re-rendering SwiftUI controls.
private final class DynamicEQVisualState {
    static let binCount = 128
    var rawBins = [Float](repeating: -90, count: binCount)
    var smoothBins = [Float](repeating: -90, count: binCount)
    var peakBins = [Float](repeating: -90, count: binCount)
    var smoothSCLevel = [Float](repeating: -72, count: 4)
    var peakSCLevel = [Float](repeating: -72, count: 4)
    var smoothEffThresh = [Float](repeating: -20, count: 4)
    var smoothDynGain = [Float](repeating: 0, count: 4)
    var lastSpecTime: TimeInterval = 0
    var lastBandTime: TimeInterval = 0

    func sample(processor: BuiltInDSPProcessor, now: Date, sampleSpectrum: Bool) {
        let t = now.timeIntervalSinceReferenceDate

        if sampleSpectrum && (lastSpecTime == 0 || t - lastSpecTime >= 0.005) {
            let dt = (lastSpecTime == 0) ? (1.0 / 60.0) : min(0.1, max(0.001, t - lastSpecTime))
            lastSpecTime = t

            rawBins.withUnsafeMutableBufferPointer { ptr in
                if let base = ptr.baseAddress {
                    processor.computeEQSpectrumDB(into: base, binCount: UInt(Self.binCount))
                }
            }

            let atk = Float(min(1.0, dt * 28.0))
            let rel = Float(dt * 30.0)
            let peakFall = Float(dt * 12.0)

            for i in 0..<Self.binCount {
                let v = rawBins[i]
                if v >= smoothBins[i] {
                    smoothBins[i] += (v - smoothBins[i]) * atk
                } else {
                    smoothBins[i] = max(-90, max(v, smoothBins[i] - rel))
                }

                if v >= peakBins[i] {
                    peakBins[i] = v
                } else {
                    peakBins[i] = max(-90, peakBins[i] - peakFall)
                }
            }
        }

        if lastBandTime == 0 || t - lastBandTime >= 0.005 {
            let dt = (lastBandTime == 0) ? (1.0 / 60.0) : min(0.1, max(0.001, t - lastBandTime))
            lastBandTime = t

            let atk = Float(min(1.0, dt * 32.0))
            let rel = Float(dt * 26.0)
            let peakFall = Float(dt * 14.0)
            let thSmooth = Float(min(1.0, dt * 14.0))

            for b in 0..<4 {
                let rawSC = processor.eqBandSidechainLevelDB(UInt(b))
                let rawTh = processor.eqBandEffectiveThresholdDB(UInt(b))
                let rawGR = processor.eqBandDynamicGainDB(UInt(b))

                if rawSC >= smoothSCLevel[b] {
                    smoothSCLevel[b] += (rawSC - smoothSCLevel[b]) * atk
                } else {
                    smoothSCLevel[b] = max(-72, max(rawSC, smoothSCLevel[b] - rel))
                }

                if rawSC >= peakSCLevel[b] {
                    peakSCLevel[b] = rawSC
                } else {
                    peakSCLevel[b] = max(-72, peakSCLevel[b] - peakFall)
                }

                smoothEffThresh[b] += (rawTh - smoothEffThresh[b]) * thSmooth
                smoothDynGain[b] = rawGR
            }
        }
    }
}

public struct DynamicEQView: View {
    public let processor: BuiltInDSPProcessor
    public let isDocked: Bool
    public let onChange: () -> Void

    @EnvironmentObject private var theme: ScuttlebuttThemeStore

    private let bandTitles = ["LOW", "LO-MID", "HI-MID", "HIGH"]
    private let bandColors: [Color] = [
        Color(red: 0.90, green: 0.76, blue: 0.48),  // Vintage Gold
        Color(red: 0.62, green: 0.86, blue: 0.66),  // Phosphor Sage
        Color(red: 0.96, green: 0.59, blue: 0.25),  // Warm Amber
        Color(red: 0.94, green: 0.85, blue: 0.72)   // Warm Cream
    ]

    @State private var selectedBand: Int = 2 // HI-MID brass tamer highlighted by default
    @State private var showAnalyzer: Bool = true
    @State private var visualState = DynamicEQVisualState()
    @State private var hpfEnabled: Bool
    @State private var hpfHz: Double
    @State private var lpfEnabled: Bool
    @State private var lpfHz: Double

    @State private var bandEnabled: [Bool]
    @State private var bandType: [Int]
    @State private var bandFreq: [Double]
    @State private var bandGain: [Double]
    @State private var bandQ: [Double]
    @State private var bandDynEnabled: [Bool]
    @State private var bandDynAuto: [Bool]
    @State private var bandDynAutoOffset: [Double]
    @State private var bandDynThresh: [Double]
    @State private var bandDynRatio: [Double]
    @State private var bandDynAttack: [Double]
    @State private var bandDynRelease: [Double]

    @State private var dynGainMeter: [Float] = Array(repeating: 0, count: 4)
    private let timer = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()

    public init(processor: BuiltInDSPProcessor, isDocked: Bool = false, onChange: @escaping () -> Void) {
        self.processor = processor
        self.isDocked = isDocked
        self.onChange = onChange
        _hpfEnabled = State(initialValue: processor.eqHPFEnabled)
        _hpfHz = State(initialValue: Double(processor.eqHPFHz))
        _lpfEnabled = State(initialValue: processor.eqLPFEnabled)
        _lpfHz = State(initialValue: Double(processor.eqLPFHz))
        _bandEnabled = State(initialValue: (0..<4).map { processor.eqBandEnabled(UInt($0)) })
        _bandType = State(initialValue: (0..<4).map { processor.eqBandFilterType(UInt($0)) })
        _bandFreq = State(initialValue: (0..<4).map { Double(processor.eqBandFreqHz(UInt($0))) })
        _bandGain = State(initialValue: (0..<4).map { Double(processor.eqBandGainDB(UInt($0))) })
        _bandQ = State(initialValue: (0..<4).map { Double(processor.eqBandQ(UInt($0))) })
        _bandDynEnabled = State(initialValue: (0..<4).map { processor.eqBandDynEnabled(UInt($0)) })
        _bandDynAuto = State(initialValue: (0..<4).map { processor.eqBandDynAuto(UInt($0)) })
        _bandDynAutoOffset = State(initialValue: (0..<4).map { Double(processor.eqBandDynAutoOffsetDB(UInt($0))) })
        _bandDynThresh = State(initialValue: (0..<4).map { Double(processor.eqBandDynThresholdDB(UInt($0))) })
        _bandDynRatio = State(initialValue: (0..<4).map { Double(processor.eqBandDynRatio(UInt($0))) })
        _bandDynAttack = State(initialValue: (0..<4).map { Double(processor.eqBandDynAttackMs(UInt($0))) })
        _bandDynRelease = State(initialValue: (0..<4).map { Double(processor.eqBandDynReleaseMs(UInt($0))) })
    }

    public var body: some View {
        let finish = theme.finish
        VStack(spacing: 12) {
            // Header bar with HPF / LPF / Analyzer toggles
            HStack(spacing: 8) {
                if !isDocked {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("EQ SQUISH")
                            .font(ScuttlebuttFont.display(15))
                            .tracking(1.6)
                            .foregroundColor(finish.ink)
                        Text("4-Band Parametric + Dynamic EQ")
                            .font(ScuttlebuttFont.label(9))
                            .foregroundColor(finish.textSecondary)
                    }
                }

                Spacer(minLength: 4)

                filterToggle(title: "HPF", isOn: $hpfEnabled, finish: finish) {
                    processor.eqHPFEnabled = hpfEnabled; onChange()
                }
                Slider(value: Binding(
                    get: { hpfHz },
                    set: { hpfHz = $0; processor.eqHPFHz = Float($0); onChange() }
                ), in: 20...500)
                .frame(width: 58)
                .controlSize(.mini)
                .tint(finish.ink)
                Text(String(format: "%.0fHz", hpfHz))
                    .font(ScuttlebuttFont.mono(8.5))
                    .foregroundColor(finish.textSecondary)
                    .frame(width: 36, alignment: .trailing)

                Rectangle().fill(finish.ink.opacity(0.25)).frame(width: 1, height: 14)

                filterToggle(title: "LPF", isOn: $lpfEnabled, finish: finish) {
                    processor.eqLPFEnabled = lpfEnabled; onChange()
                }
                Slider(value: Binding(
                    get: { lpfHz },
                    set: { lpfHz = $0; processor.eqLPFHz = Float($0); onChange() }
                ), in: 2000...20000)
                .frame(width: 58)
                .controlSize(.mini)
                .tint(finish.ink)
                Text(String(format: "%.1fk", lpfHz / 1000.0))
                    .font(ScuttlebuttFont.mono(8.5))
                    .foregroundColor(finish.textSecondary)
                    .frame(width: 32, alignment: .trailing)

                Rectangle().fill(finish.ink.opacity(0.25)).frame(width: 1, height: 14)

                filterToggle(title: "SCOPE", isOn: $showAnalyzer, finish: finish) {}
            }

            // Vintage Oscilloscope / Phosphor CRT Curve + FFT Spectrum
            eqCurveCanvas(finish: finish)
                .frame(height: 196)
                .background(finish.scopeBg)
                .cornerRadius(9)
                .overlay(
                    RoundedRectangle(cornerRadius: 9)
                        .stroke(finish.ink.opacity(0.65), lineWidth: 1.4)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .inset(by: 2.5)
                        .stroke(finish.scopeSpectrum.opacity(0.22), lineWidth: 0.8)
                )

            // 4 Band Selector Tabs
            HStack(spacing: 6) {
                ForEach(0..<4, id: \.self) { b in
                    let isSelected = (selectedBand == b)
                    Button {
                        selectedBand = b
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(bandEnabled[b] ? bandColors[b] : Color.gray.opacity(0.4))
                                .frame(width: 6.5, height: 6.5)
                            Text(bandTitles[b])
                                .font(ScuttlebuttFont.label(9.5))
                                .tracking(0.8)
                                .foregroundColor(isSelected ? finish.textPrimary : finish.textSecondary)
                            Spacer()
                            if bandDynEnabled[b] && dynGainMeter[b] < -0.2 {
                                Text(String(format: "%.1f", dynGainMeter[b]))
                                    .font(ScuttlebuttFont.mono(8.5, weight: .bold))
                                    .foregroundColor(finish.accentSecondary)
                                    .monospacedDigit()
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6.5)
                        .background(isSelected ? finish.cardSelectedFill : finish.cardFill)
                        .cornerRadius(6)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(isSelected ? bandColors[b].opacity(0.85) : finish.ink.opacity(0.20), lineWidth: isSelected ? 1.2 : 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            // Selected Band Control Deck with 7-Step Swell Knobs
            selectedBandPanel(selectedBand, finish: finish)
                .padding(12)
                .background(finish.cardFill)
                .cornerRadius(10)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(finish.ink.opacity(0.24), lineWidth: 0.9)
                )

            Spacer(minLength: 0)
        }
        .onReceive(timer) { _ in
            for b in 0..<4 {
                let next = processor.eqBandDynamicGainDB(UInt(b))
                if abs(next - dynGainMeter[b]) > 0.05 {
                    dynGainMeter[b] = next
                }
            }
        }
    }

    private func filterToggle(title: String, isOn: Binding<Bool>, finish: ScuttlebuttFinish, action: @escaping () -> Void) -> some View {
        Button {
            isOn.wrappedValue.toggle()
            action()
        } label: {
            Text(title)
                .font(ScuttlebuttFont.label(8.5))
                .tracking(0.6)
                .foregroundColor(isOn.wrappedValue ? (finish.isDark ? Color.black : Color.white) : finish.textSecondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(isOn.wrappedValue ? finish.ink : finish.cardFill)
                .cornerRadius(4)
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(finish.ink.opacity(isOn.wrappedValue ? 0.9 : 0.25), lineWidth: 0.8)
                )
        }
        .buttonStyle(.plain)
    }

    private func eqCurveCanvas(finish: ScuttlebuttFinish) -> some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 60.0)) { timeline in
            let tick = timeline.date
            let _ = visualState.sample(processor: processor, now: tick, sampleSpectrum: showAnalyzer)
            let selBand = selectedBand
            let selDynActive = bandEnabled[selBand] && bandDynEnabled[selBand]
            let selIsAuto = bandDynAuto[selBand]
            let selSCLevel = visualState.smoothSCLevel[selBand]
            let selSCPeak = visualState.peakSCLevel[selBand]
            let selEffThresh = visualState.smoothEffThresh[selBand]
            let selDynGain = visualState.smoothDynGain[selBand]
            Canvas { ctx, size in
                let _ = tick
                let minF = 20.0
                let maxF = 20000.0
                let logMin = log10(minF)
                let logMax = log10(maxF)
                let dbRange = 18.0

                func xForFreq(_ f: Double) -> CGFloat {
                    CGFloat((log10(f) - logMin) / (logMax - logMin)) * size.width
                }
                func yForDB(_ db: Double) -> CGFloat {
                    let clamped = max(-dbRange, min(dbRange, db))
                    return CGFloat(0.5 - clamped / (2.0 * dbRange)) * size.height
                }
                func yForSpecDB(_ db: Float) -> CGFloat {
                    let clamped = max(-72.0, min(0.0, Double(db)))
                    return CGFloat(-clamped / 72.0) * size.height
                }

                // Vintage CRT engraved frequency graticule
                let gridFreqs: [Double] = [50, 100, 200, 500, 1000, 2000, 5000, 10000]
                for f in gridFreqs {
                    let x = xForFreq(f)
                    var path = Path()
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: size.height))
                    ctx.stroke(path, with: .color(finish.scopeSpectrum.opacity(0.11)), lineWidth: 0.8)
                    let label = f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))"
                    ctx.draw(
                        Text(label)
                            .font(ScuttlebuttFont.mono(8))
                            .foregroundColor(finish.scopeSpectrum.opacity(0.52)),
                        at: CGPoint(x: x + 3, y: size.height - 8),
                        anchor: .leading
                    )
                }

                // dB graticule lines
                for db in [-12.0, -6.0, 0.0, 6.0, 12.0] {
                    let y = yForDB(db)
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addLine(to: CGPoint(x: size.width, y: y))
                    ctx.stroke(
                        path,
                        with: .color(db == 0 ? finish.scopeSpectrum.opacity(0.32) : finish.scopeSpectrum.opacity(0.10)),
                        lineWidth: db == 0 ? 1.0 : 0.7
                    )
                }

                // Live Phosphor FFT Audio Spectrum Analyzer (post-EQ)
                if showAnalyzer {
                    let count = DynamicEQVisualState.binCount
                    var specLine = Path()
                    var specFill = Path()
                    var peakLine = Path()

                    specFill.move(to: CGPoint(x: 0, y: size.height))
                    for i in 0..<count {
                        let x = (CGFloat(i) / CGFloat(count - 1)) * size.width
                        let y = yForSpecDB(visualState.smoothBins[i])
                        let yp = yForSpecDB(visualState.peakBins[i])
                        let pt = CGPoint(x: x, y: y)
                        let ptp = CGPoint(x: x, y: yp)
                        specFill.addLine(to: pt)
                        if i == 0 {
                            specLine.move(to: pt)
                            peakLine.move(to: ptp)
                        } else {
                            specLine.addLine(to: pt)
                            peakLine.addLine(to: ptp)
                        }
                    }
                    specFill.addLine(to: CGPoint(x: size.width, y: size.height))
                    specFill.closeSubpath()

                    ctx.fill(
                        specFill,
                        with: .linearGradient(
                            Gradient(colors: [
                                finish.scopeSpectrum.opacity(0.30),
                                finish.scopeSpectrum.opacity(0.10),
                                Color.clear
                            ]),
                            startPoint: CGPoint(x: size.width * 0.5, y: 0),
                            endPoint: CGPoint(x: size.width * 0.5, y: size.height)
                        )
                    )
                    ctx.stroke(peakLine, with: .color(finish.scopeCurveStatic.opacity(0.22)), lineWidth: 1.0)
                    ctx.stroke(specLine, with: .color(finish.scopeSpectrum.opacity(0.86)), lineWidth: 1.4)
                }

                // Selected Band Dynamic Threshold & Live Sidechain Detector Overlay
                if selDynActive {
                    let bColor = bandColors[selBand]
                    let f = max(minF, min(maxF, bandFreq[selBand]))
                    let rawLo: CGFloat
                    let rawHi: CGFloat
                    switch bandType[selBand] {
                    case 1: // Low Shelf
                        rawLo = 0
                        rawHi = max(34, xForFreq(min(maxF, f * 1.25)))
                    case 2: // High Shelf
                        rawLo = min(size.width - 34, xForFreq(max(minF, f * 0.8)))
                        rawHi = size.width
                    default: // Bell half-power bandwidth from Q
                        let q = max(0.2, bandQ[selBand])
                        let half = 1.0 / (2.0 * q)
                        let s = sqrt(1.0 + half * half)
                        let fLo = max(minF, f * (s - half))
                        let fHi = min(maxF, f * (s + half))
                        var lo = xForFreq(fLo)
                        var hi = xForFreq(fHi)
                        if hi - lo < 34 {
                            let mid = xForFreq(f)
                            lo = max(0, mid - 17)
                            hi = min(size.width, mid + 17)
                        }
                        rawLo = lo
                        rawHi = hi
                    }
                    let xLo = max(0, min(size.width - 10, rawLo))
                    let xHi = max(xLo + 10, min(size.width, rawHi))
                    let spanW = xHi - xLo

                    let yThresh = yForSpecDB(selEffThresh)
                    let yLevel = yForSpecDB(selSCLevel)
                    let yPeak = yForSpecDB(selSCPeak)
                    let isTriggered = (selSCLevel > selEffThresh) || (selDynGain < -0.15)

                    // 1. Subtle band column + edge hairlines
                    ctx.fill(
                        Path(CGRect(x: xLo, y: 0, width: spanW, height: size.height)),
                        with: .color(bColor.opacity(0.055))
                    )
                    var edges = Path()
                    edges.move(to: CGPoint(x: xLo, y: 0))
                    edges.addLine(to: CGPoint(x: xLo, y: size.height))
                    edges.move(to: CGPoint(x: xHi, y: 0))
                    edges.addLine(to: CGPoint(x: xHi, y: size.height))
                    ctx.stroke(edges, with: .color(bColor.opacity(0.18)), lineWidth: 0.7)

                    // 2. Live band sidechain detector fill + overshoot highlight above threshold
                    if selSCLevel > -71.0 {
                        let fillTop = min(size.height, max(0, yLevel))
                        let levelRect = CGRect(x: xLo + 1, y: fillTop, width: max(1, spanW - 2), height: max(0, size.height - fillTop))
                        ctx.fill(
                            Path(levelRect),
                            with: .linearGradient(
                                Gradient(colors: [
                                    bColor.opacity(isTriggered ? 0.24 : 0.20),
                                    bColor.opacity(0.04)
                                ]),
                                startPoint: CGPoint(x: xLo, y: fillTop),
                                endPoint: CGPoint(x: xLo, y: size.height)
                            )
                        )
                        if yLevel < yThresh {
                            let overRect = CGRect(
                                x: xLo + 1,
                                y: max(0, yLevel),
                                width: max(1, spanW - 2),
                                height: max(1, yThresh - max(0, yLevel))
                            )
                            ctx.fill(Path(overRect), with: .color(finish.accentSecondary.opacity(0.42)))
                        }
                    }

                    // Thin peak-hold tick
                    if selSCPeak > -70.0 {
                        var peakTick = Path()
                        peakTick.move(to: CGPoint(x: xLo + 2, y: yPeak))
                        peakTick.addLine(to: CGPoint(x: xHi - 2, y: yPeak))
                        ctx.stroke(peakTick, with: .color(bColor.opacity(0.55)), lineWidth: 1.0)
                    }

                    // 3. Full-width faint guide + crisp dashed threshold bar w/ end-caps
                    var fullGuide = Path()
                    fullGuide.move(to: CGPoint(x: 0, y: yThresh))
                    fullGuide.addLine(to: CGPoint(x: size.width, y: yThresh))
                    ctx.stroke(
                        fullGuide,
                        with: .color(finish.accentSecondary.opacity(0.18)),
                        style: StrokeStyle(lineWidth: 0.8, dash: [3, 4])
                    )

                    var thBar = Path()
                    thBar.move(to: CGPoint(x: xLo, y: yThresh))
                    thBar.addLine(to: CGPoint(x: xHi, y: yThresh))
                    ctx.stroke(
                        thBar,
                        with: .color(finish.accentSecondary.opacity(isTriggered ? 1.0 : 0.90)),
                        style: StrokeStyle(lineWidth: isTriggered ? 2.0 : 1.5, dash: [5, 3])
                    )

                    for ex in [xLo, xHi] {
                        let cap = CGRect(x: ex - 2.5, y: yThresh - 2.5, width: 5, height: 5)
                        ctx.fill(Path(ellipseIn: cap), with: .color(finish.accentSecondary))
                    }

                    // 4. Compact threshold pill label clamped inside canvas
                    let lblText = selIsAuto
                        ? String(format: "AUTO TH %.1f dB", selEffThresh)
                        : String(format: "TH %.1f dB", selEffThresh)
                    let pillW: CGFloat = selIsAuto ? 92 : 68
                    let pillH: CGFloat = 15
                    let centerX = (xLo + xHi) * 0.5
                    let pillX = max(4, min(size.width - pillW - 4, centerX - pillW * 0.5))
                    let pillY = (yThresh > pillH + 6) ? (yThresh - pillH - 4) : (yThresh + 4)
                    let pillRect = CGRect(x: pillX, y: pillY, width: pillW, height: pillH)
                    let pillPath = Path(roundedRect: pillRect, cornerRadius: 3.5)
                    ctx.fill(pillPath, with: .color(finish.scopeBg.opacity(0.88)))
                    ctx.stroke(pillPath, with: .color(finish.accentSecondary.opacity(isTriggered ? 0.95 : 0.65)), lineWidth: 0.8)
                    ctx.draw(
                        Text(lblText)
                            .font(ScuttlebuttFont.mono(7.5, weight: .bold))
                            .foregroundColor(finish.accentSecondary),
                        at: CGPoint(x: pillRect.midX, y: pillRect.midY),
                        anchor: .center
                    )
                }

                // EQ static + dynamic curves
                let samples = 140
                var staticPath = Path()
                var dynPath = Path()
                var fillPath = Path()
                var staticPts: [CGPoint] = []
                var dynPts: [CGPoint] = []
                staticPts.reserveCapacity(samples)
                dynPts.reserveCapacity(samples)

                var anyDynamicActive = false
                for b in 0..<4 {
                    if bandDynEnabled[b] && processor.eqBandDynamicGainDB(UInt(b)) < -0.1 {
                        anyDynamicActive = true
                    }
                }

                for i in 0..<samples {
                    let t = Double(i) / Double(samples - 1)
                    let freq = pow(10.0, logMin + t * (logMax - logMin))
                    let sDB = Double(processor.eqMagnitudeDB(atFrequency: freq, includeDynamic: false))
                    let dDB = Double(processor.eqMagnitudeDB(atFrequency: freq, includeDynamic: true))
                    let ptS = CGPoint(x: CGFloat(t) * size.width, y: yForDB(sDB))
                    let ptD = CGPoint(x: CGFloat(t) * size.width, y: yForDB(dDB))
                    staticPts.append(ptS)
                    dynPts.append(ptD)
                    if i == 0 {
                        staticPath.move(to: ptS)
                        dynPath.move(to: ptD)
                    } else {
                        staticPath.addLine(to: ptS)
                        dynPath.addLine(to: ptD)
                    }
                }

                if let first = staticPts.first {
                    fillPath.move(to: first)
                    for pt in staticPts.dropFirst() { fillPath.addLine(to: pt) }
                    for pt in dynPts.reversed() { fillPath.addLine(to: pt) }
                    fillPath.closeSubpath()
                    ctx.fill(fillPath, with: .color(finish.scopeCurveDynamic.opacity(0.32)))
                }

                ctx.stroke(staticPath, with: .color(finish.scopeCurveStatic.opacity(0.70)), lineWidth: 1.4)
                ctx.stroke(
                    dynPath,
                    with: .color(anyDynamicActive ? finish.scopeCurveDynamic : finish.scopeSpectrum),
                    lineWidth: 2.2
                )

                // Band nodes
                for b in 0..<4 where bandEnabled[b] {
                    let x = xForFreq(bandFreq[b])
                    let dynLive = bandDynEnabled[b] ? Double(processor.eqBandDynamicGainDB(UInt(b))) : 0.0
                    let y = yForDB(bandGain[b] + dynLive)
                    let r: CGFloat = (selectedBand == b) ? 6.5 : 4.5
                    let rect = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
                    ctx.fill(Path(ellipseIn: rect), with: .color(bandColors[b]))
                    if selectedBand == b {
                        ctx.stroke(
                            Path(ellipseIn: rect.insetBy(dx: -2.5, dy: -2.5)),
                            with: .color(finish.scopeCurveStatic.opacity(0.95)),
                            lineWidth: 1.4
                        )
                    }
                }
            }
        }
    }

    private func selectedBandPanel(_ b: Int, finish: ScuttlebuttFinish) -> some View {
        let bandColor = bandColors[b]
        return VStack(spacing: 12) {
            HStack(spacing: 10) {
                Button {
                    bandEnabled[b].toggle()
                    processor.setEQBand(UInt(b), enabled: bandEnabled[b])
                    onChange()
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(bandEnabled[b] ? bandColor : Color.gray.opacity(0.4))
                            .frame(width: 6.5, height: 6.5)
                        Text(bandEnabled[b] ? "ACTIVE" : "OFF")
                            .font(ScuttlebuttFont.label(8.5))
                            .tracking(0.8)
                    }
                    .foregroundColor(bandEnabled[b] ? finish.textPrimary : finish.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(bandEnabled[b] ? bandColor.opacity(0.22) : finish.cardFill)
                    .cornerRadius(5)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(bandEnabled[b] ? bandColor.opacity(0.75) : finish.ink.opacity(0.22), lineWidth: 0.9)
                    )
                }
                .buttonStyle(.plain)

                // Filter type buttons
                HStack(spacing: 4) {
                    ForEach([(0, "BELL"), (1, "LOW SHF"), (2, "HIGH SHF")], id: \.0) { tVal, tLbl in
                        let active = (bandType[b] == tVal)
                        Button {
                            bandType[b] = tVal
                            processor.setEQBand(UInt(b), filterType: tVal)
                            onChange()
                        } label: {
                            Text(tLbl)
                                .font(ScuttlebuttFont.label(8))
                                .tracking(0.6)
                                .foregroundColor(active ? (finish.isDark ? Color.black : Color.white) : finish.textSecondary)
                                .padding(.horizontal, 7)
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
                        .stroke(finish.ink.opacity(0.22), lineWidth: 0.8)
                )

                Spacer()

                if bandDynEnabled[b] {
                    Button {
                        bandDynAuto[b].toggle()
                        processor.setEQBand(UInt(b), dynAuto: bandDynAuto[b])
                        onChange()
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(bandDynAuto[b] ? bandColor : Color.gray.opacity(0.4))
                                .frame(width: 5.5, height: 5.5)
                            Text("AUTO")
                                .font(ScuttlebuttFont.label(8.5))
                                .tracking(0.8)
                        }
                        .foregroundColor(bandDynAuto[b] ? finish.textPrimary : finish.textSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(bandDynAuto[b] ? bandColor.opacity(0.20) : finish.cardFill)
                        .cornerRadius(5)
                        .overlay(
                            RoundedRectangle(cornerRadius: 5)
                                .stroke(bandDynAuto[b] ? bandColor.opacity(0.80) : finish.ink.opacity(0.22), lineWidth: 0.9)
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Song-relative threshold: tracks the song's loudness so normal passages stay untouched and only blasts duck")
                }

                Button {
                    bandDynEnabled[b].toggle()
                    processor.setEQBand(UInt(b), dynEnabled: bandDynEnabled[b])
                    onChange()
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(bandDynEnabled[b] ? finish.accentSecondary : Color.gray.opacity(0.4))
                            .frame(width: 6.5, height: 6.5)
                        Text("DYNAMIC")
                            .font(ScuttlebuttFont.label(8.5))
                            .tracking(0.8)
                    }
                    .foregroundColor(bandDynEnabled[b] ? finish.accentSecondary : finish.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(bandDynEnabled[b] ? finish.accentSecondary.opacity(0.16) : finish.cardFill)
                    .cornerRadius(5)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(bandDynEnabled[b] ? finish.accentSecondary.opacity(0.75) : finish.ink.opacity(0.22), lineWidth: 0.9)
                    )
                }
                .buttonStyle(.plain)
            }

            // Static EQ Knob Row
            HStack(spacing: 0) {
                ScuttlebuttKnob(
                    title: "FREQUENCY",
                    value: Binding(get: { bandFreq[b] }, set: { bandFreq[b] = $0 }),
                    range: 20...20000,
                    displayText: bandFreq[b] >= 1000 ? String(format: "%.2fk", bandFreq[b] / 1000.0) : String(format: "%.0f Hz", bandFreq[b]),
                    diameter: 44,
                    isLogarithmic: true,
                    activeColor: bandColor,
                    onCommit: { processor.setEQBand(UInt(b), freqHz: Float(bandFreq[b])); onChange() }
                )
                .frame(maxWidth: .infinity)

                ScuttlebuttKnob(
                    title: "GAIN",
                    value: Binding(get: { bandGain[b] }, set: { bandGain[b] = $0 }),
                    range: -18...18,
                    displayText: String(format: "%+.1f dB", bandGain[b]),
                    defaultValue: 0.0,
                    diameter: 44,
                    activeColor: bandColor,
                    onCommit: { processor.setEQBand(UInt(b), gainDB: Float(bandGain[b])); onChange() }
                )
                .frame(maxWidth: .infinity)

                ScuttlebuttKnob(
                    title: "Q",
                    value: Binding(get: { bandQ[b] }, set: { bandQ[b] = $0 }),
                    range: 0.2...10.0,
                    displayText: String(format: "%.2f", bandQ[b]),
                    defaultValue: 1.0,
                    diameter: 44,
                    isLogarithmic: true,
                    activeColor: bandColor,
                    onCommit: { processor.setEQBand(UInt(b), q: Float(bandQ[b])); onChange() }
                )
                .frame(maxWidth: .infinity)
            }

            if bandDynEnabled[b] {
                Divider().background(finish.ink.opacity(0.18))

                bandDetectorMeter(band: b, finish: finish)

                HStack(spacing: 0) {
                    if bandDynAuto[b] {
                        ScuttlebuttKnob(
                            title: "REL THRESH",
                            value: Binding(get: { bandDynAutoOffset[b] }, set: { bandDynAutoOffset[b] = $0 }),
                            range: -18...12,
                            displayText: String(format: "%+.1f dB", bandDynAutoOffset[b]),
                            defaultValue: -6.0,
                            diameter: 36,
                            activeColor: finish.accentSecondary,
                            onCommit: { processor.setEQBand(UInt(b), dynAutoOffsetDB: Float(bandDynAutoOffset[b])); onChange() }
                        )
                        .frame(maxWidth: .infinity)
                    } else {
                        ScuttlebuttKnob(
                            title: "DYN THRESH",
                            value: Binding(get: { bandDynThresh[b] }, set: { bandDynThresh[b] = $0 }),
                            range: -48...0,
                            displayText: String(format: "%.1f dB", bandDynThresh[b]),
                            defaultValue: -20.0,
                            diameter: 36,
                            activeColor: finish.accentSecondary,
                            onCommit: { processor.setEQBand(UInt(b), dynThresholdDB: Float(bandDynThresh[b])); onChange() }
                        )
                        .frame(maxWidth: .infinity)
                    }

                    ScuttlebuttKnob(
                        title: "RATIO",
                        value: Binding(get: { bandDynRatio[b] }, set: { bandDynRatio[b] = $0 }),
                        range: 1...10,
                        displayText: String(format: "%.1f:1", bandDynRatio[b]),
                        diameter: 36,
                        activeColor: finish.accentSecondary,
                        onCommit: { processor.setEQBand(UInt(b), dynRatio: Float(bandDynRatio[b])); onChange() }
                    )
                    .frame(maxWidth: .infinity)

                    ScuttlebuttKnob(
                        title: "ATTACK",
                        value: Binding(get: { bandDynAttack[b] }, set: { bandDynAttack[b] = $0 }),
                        range: 1...100,
                        displayText: String(format: "%.0f ms", bandDynAttack[b]),
                        diameter: 36,
                        activeColor: finish.accentSecondary,
                        onCommit: { processor.setEQBand(UInt(b), dynAttackMs: Float(bandDynAttack[b])); onChange() }
                    )
                    .frame(maxWidth: .infinity)

                    ScuttlebuttKnob(
                        title: "RELEASE",
                        value: Binding(get: { bandDynRelease[b] }, set: { bandDynRelease[b] = $0 }),
                        range: 20...500,
                        displayText: String(format: "%.0f ms", bandDynRelease[b]),
                        diameter: 36,
                        activeColor: finish.accentSecondary,
                        onCommit: { processor.setEQBand(UInt(b), dynReleaseMs: Float(bandDynRelease[b])); onChange() }
                    )
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func bandDetectorMeter(band b: Int, finish: ScuttlebuttFinish) -> some View {
        let bColor = bandColors[b]
        let isAuto = bandDynAuto[b]
        return TimelineView(.periodic(from: .now, by: 1.0 / 60.0)) { timeline in
            let tick = timeline.date
            let _ = visualState.sample(processor: processor, now: tick, sampleSpectrum: false)
            let scDB = visualState.smoothSCLevel[b]
            let thDB = visualState.smoothEffThresh[b]
            let grDB = visualState.smoothDynGain[b]
            let isTriggered = (scDB > thDB) || (grDB < -0.15)
            HStack(spacing: 8) {
                Canvas { ctx, size in
                    let _ = tick
                    func xForDB(_ db: Float) -> CGFloat {
                        let norm = max(0.0, min(1.0, (Double(db) + 60.0) / 60.0))
                        return CGFloat(norm) * size.width
                    }

                    let track = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 3)
                    ctx.fill(track, with: .color(finish.scopeBg.opacity(0.85)))
                    ctx.stroke(track, with: .color(finish.ink.opacity(0.24)), lineWidth: 0.7)

                    let xSC = xForDB(scDB)
                    let xTh = xForDB(thDB)

                    // Below-threshold band fill
                    let belowW = max(0, min(xSC, xTh))
                    if belowW > 0.5 {
                        ctx.fill(
                            Path(roundedRect: CGRect(x: 0, y: 0, width: belowW, height: size.height), cornerRadius: 2),
                            with: .color(bColor.opacity(0.65))
                        )
                    }
                    // Above-threshold overshoot fill
                    if xSC > xTh {
                        ctx.fill(
                            Path(roundedRect: CGRect(x: xTh, y: 0, width: max(1, xSC - xTh), height: size.height), cornerRadius: 1.5),
                            with: .color(finish.accentSecondary.opacity(0.95))
                        )
                    }
                    // Sharp vertical threshold tick
                    var tickPath = Path()
                    tickPath.move(to: CGPoint(x: xTh, y: 0))
                    tickPath.addLine(to: CGPoint(x: xTh, y: size.height))
                    ctx.stroke(tickPath, with: .color(finish.accentSecondary), lineWidth: 1.8)
                }
                .frame(height: 8)

                HStack(spacing: 5) {
                    Text(String(format: "SC %.1f", scDB))
                        .foregroundColor(finish.textSecondary)
                    Text(isAuto ? String(format: "AUTO %.1f", thDB) : String(format: "TH %.1f", thDB))
                        .foregroundColor(isTriggered ? finish.accentSecondary : finish.textPrimary)
                    if grDB < -0.15 {
                        Text(String(format: "GR %.1f", grDB))
                            .foregroundColor(finish.accentSecondary)
                    }
                }
                .font(ScuttlebuttFont.mono(8, weight: .bold))
                .monospacedDigit()
                .fixedSize()
            }
        }
    }
}
