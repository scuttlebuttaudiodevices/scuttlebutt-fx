import SwiftUI
import AppKit
import CAudioCore

// MARK: - Scuttlebutt Pill Waveform Emblem (exact Icon_04_Pill_Waveform vectors)

public struct ScuttlebuttPillMark: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        // Source box in 04_Pill_Horizontal_CreamGold.svg: x in [49, 449], y in [189, 381]
        let srcW: CGFloat = 400.0
        let srcH: CGFloat = 192.0
        let ox: CGFloat = 49.0
        let oy: CGFloat = 189.0

        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(
                x: rect.minX + ((x - ox) / srcW) * rect.width,
                y: rect.minY + ((y - oy) / srcH) * rect.height
            )
        }

        var p = Path()

        // Outer rounded pill: (145, 189) -> (353, 189), r = 96
        p.addRoundedRect(in: rect, cornerSize: CGSize(width: rect.height * 0.5, height: rect.height * 0.5))

        // Cutout 1 (left trough below centerline: arc from (58.6, 285) down-right to (79.634, 341.5))
        p.move(to: pt(58.6, 285))
        let aStart = 180.0 * Double.pi / 180.0
        let aEnd = atan2(341.5 - 285.0, 79.634 - 145.0)
        for i in 1...16 {
            let a = aStart + (aEnd - aStart) * (Double(i) / 16.0)
            p.addLine(to: pt(145.0 + 86.4 * CGFloat(cos(a)), 285.0 + 86.4 * CGFloat(sin(a))))
        }
        p.addCurve(
            to: pt(160.2, 285),
            control1: pt(113.634, 333.0),
            control2: pt(136.2, 299.0)
        )
        p.closeSubpath()

        // Cutout 2 (left-center crest above centerline)
        p.move(to: pt(160.2, 285))
        p.addCurve(
            to: pt(202.2, 268.5),
            control1: pt(175.2, 276.2),
            control2: pt(187.2, 268.5)
        )
        p.addCurve(
            to: pt(244.2, 285),
            control1: pt(218.2, 268.5),
            control2: pt(230.2, 274.4)
        )
        p.closeSubpath()

        // Cutout 3 (right-center trough below centerline)
        p.move(to: pt(244.2, 285))
        p.addCurve(
            to: pt(296.6, 314.5),
            control1: pt(263.2, 299.4),
            control2: pt(276.6, 314.5)
        )
        p.addCurve(
            to: pt(349.0, 285),
            control1: pt(316.6, 314.5),
            control2: pt(330.0, 299.8)
        )
        p.closeSubpath()

        // Cutout 4 (right crest above centerline)
        p.move(to: pt(349.0, 285))
        p.addCurve(
            to: pt(435.704, 260.0),
            control1: pt(371.0, 267.9),
            control2: pt(403.704, 259.0)
        )
        p.addCurve(
            to: pt(439.4, 285.0),
            control1: pt(438.155, 268.107),
            control2: pt(439.4, 276.531)
        )
        p.closeSubpath()

        return p
    }
}

public struct ScuttlebuttLogoMark: View {
    public let color: Color
    public var height: CGFloat = 16

    public init(color: Color, height: CGFloat = 16) {
        self.color = color
        self.height = height
    }

    public var body: some View {
        ScuttlebuttPillMark()
            .fill(color, style: FillStyle(eoFill: true))
            .frame(width: height * (400.0 / 192.0), height: height)
            .accessibilityLabel("Scuttlebutt Audio mark")
    }
}

// MARK: - Enclosure Surface Texture & Art Deco Double-Rule Frame

public struct ChassisSurfaceBackground: View {
    public let finish: ScuttlebuttFinish

    public init(finish: ScuttlebuttFinish) {
        self.finish = finish
    }

    public var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    finish.chassisElevated,
                    finish.chassisBase,
                    finish.chassisBase
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Static metallic-flake / brushed-enamel micro-grain (computed once per resize)
            Canvas(rendersAsynchronously: true) { ctx, size in
                let count = min(1400, Int((size.width * size.height) / 360.0))
                var state: UInt64 = 0x5C07_71E8_8A11_D005
                func nextUnit() -> CGFloat {
                    state = state &* 6364136223846793005 &+ 1442695040888963407
                    return CGFloat((state >> 33) & 0xFFFF) / CGFloat(0xFFFF)
                }

                let tint = finish.sparkleTint
                let baseAlpha = finish.sparkleOpacity
                for _ in 0..<count {
                    let x = nextUnit() * size.width
                    let y = nextUnit() * size.height
                    let r = 0.45 + nextUnit() * 0.75
                    let a = baseAlpha * Double(0.35 + nextUnit() * 0.85)
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r)),
                        with: .color(tint.opacity(a))
                    )
                }
            }
            .allowsHitTesting(false)

            // Subtle radial booth sheen
            RadialGradient(
                colors: [
                    finish.isDark ? Color.white.opacity(0.05) : Color.white.opacity(0.28),
                    Color.clear
                ],
                center: .top,
                startRadius: 20,
                endRadius: 520
            )
            .allowsHitTesting(false)
        }
    }
}

public struct ArtDecoFrameOverlay: View {
    public let ink: Color
    public var inset: CGFloat = 5
    public var cornerRadius: CGFloat = 8
    public var scallopReach: CGFloat = 15

    public init(ink: Color, inset: CGFloat = 5, cornerRadius: CGFloat = 8, scallopReach: CGFloat = 15) {
        self.ink = ink
        self.inset = inset
        self.cornerRadius = cornerRadius
        self.scallopReach = scallopReach
    }

    public var body: some View {
        Canvas { ctx, size in
            let outer = CGRect(
                x: inset,
                y: inset,
                width: max(0, size.width - inset * 2),
                height: max(0, size.height - inset * 2)
            )
            let inner = outer.insetBy(dx: 3.5, dy: 3.5)

            ctx.stroke(
                Path(roundedRect: outer, cornerRadius: cornerRadius),
                with: .color(ink.opacity(0.82)),
                lineWidth: 1.45
            )
            ctx.stroke(
                Path(roundedRect: inner, cornerRadius: max(2, cornerRadius - 2.5)),
                with: .color(ink.opacity(0.58)),
                lineWidth: 0.95
            )

            // Pointed Art Deco corner scallops (matching generate_uvdtf_v3.py)
            let reach = scallopReach
            let tipIn = reach * 0.56
            let corners: [(CGPoint, CGFloat, CGFloat)] = [
                (CGPoint(x: inner.minX, y: inner.minY), 1, 1),
                (CGPoint(x: inner.maxX, y: inner.minY), -1, 1),
                (CGPoint(x: inner.minX, y: inner.maxY), 1, -1),
                (CGPoint(x: inner.maxX, y: inner.maxY), -1, -1)
            ]

            for (c, sx, sy) in corners {
                var p = Path()
                p.move(to: c)
                p.addLine(to: CGPoint(x: c.x + sx * reach, y: c.y))
                p.addQuadCurve(
                    to: CGPoint(x: c.x + sx * tipIn, y: c.y + sy * tipIn),
                    control: CGPoint(x: c.x + sx * reach * 0.36, y: c.y + sy * 0.9)
                )
                p.addQuadCurve(
                    to: CGPoint(x: c.x, y: c.y + sy * reach),
                    control: CGPoint(x: c.x + sx * 0.9, y: c.y + sy * reach * 0.36)
                )
                p.closeSubpath()
                ctx.fill(p, with: .color(ink.opacity(0.76)))
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Signature 7-Step Tapered Crescent Swell Knob

public struct ScuttlebuttKnob: View {
    public let title: String
    @Binding public var value: Double
    public let range: ClosedRange<Double>
    public let displayText: String
    public var defaultValue: Double? = nil
    public var diameter: CGFloat = 46
    public var isLogarithmic: Bool = false
    public var activeColor: Color? = nil
    public var isDisabled: Bool = false
    public var onCommit: () -> Void = {}

    @EnvironmentObject private var theme: ScuttlebuttThemeStore
    @State private var dragStartNorm: Double? = nil
    @State private var isDragging: Bool = false

    public init(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        displayText: String,
        defaultValue: Double? = nil,
        diameter: CGFloat = 46,
        isLogarithmic: Bool = false,
        activeColor: Color? = nil,
        isDisabled: Bool = false,
        onCommit: @escaping () -> Void = {}
    ) {
        self.title = title
        self._value = value
        self.range = range
        self.displayText = displayText
        self.defaultValue = defaultValue
        self.diameter = diameter
        self.isLogarithmic = isLogarithmic
        self.activeColor = activeColor
        self.isDisabled = isDisabled
        self.onCommit = onCommit
    }

    private var normalized: Double {
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        if isLogarithmic && range.lowerBound > 0 && range.upperBound > range.lowerBound {
            let lo = log10(range.lowerBound)
            let hi = log10(range.upperBound)
            return (log10(clamped) - lo) / (hi - lo)
        }
        let span = range.upperBound - range.lowerBound
        return span > 0 ? (clamped - range.lowerBound) / span : 0
    }

    private func denormalize(_ norm: Double) -> Double {
        let n = min(max(norm, 0.0), 1.0)
        if isLogarithmic && range.lowerBound > 0 && range.upperBound > range.lowerBound {
            let lo = log10(range.lowerBound)
            let hi = log10(range.upperBound)
            return pow(10.0, lo + n * (hi - lo))
        }
        return range.lowerBound + n * (range.upperBound - range.lowerBound)
    }

    public var body: some View {
        let finish = theme.finish
        let norm = normalized
        let outerSize = diameter * 1.50
        let dialColor = activeColor ?? finish.ink

        VStack(spacing: 3) {
            ZStack {
                // 7-step tapered crescent swell arc (from generate_uvdtf_v3.py)
                Canvas { ctx, size in
                    let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                    let rInner = diameter * 0.565
                    let wStart = diameter * 0.045
                    let wEnd = diameter * 0.135
                    let nSegs = 7
                    let gapDeg = 6.2
                    let deg1 = -135.0
                    let deg2 = 135.0
                    let totalDeg = deg2 - deg1
                    let segDeg = (totalDeg - gapDeg * Double(nSegs - 1)) / Double(nSegs)
                    let power = 1.35

                    for k in 0..<nSegs {
                        let a1 = deg1 + Double(k) * (segDeg + gapDeg)
                        let a2 = a1 + segDeg
                        let t1 = (a1 - deg1) / totalDeg
                        let t2 = (a2 - deg1) / totalDeg

                        var outerPts: [CGPoint] = []
                        var innerPts: [CGPoint] = []
                        let steps = 14
                        for i in 0...steps {
                            let u = Double(i) / Double(steps)
                            let deg = a1 + (a2 - a1) * u
                            let t = t1 + (t2 - t1) * u
                            let rad = (deg - 90.0) * .pi / 180.0
                            let w = Double(wStart) + Double(wEnd - wStart) * pow(t, power)
                            let rOut = rInner + CGFloat(w)
                            innerPts.append(CGPoint(x: center.x + rInner * cos(rad), y: center.y + rInner * sin(rad)))
                            outerPts.append(CGPoint(x: center.x + rOut * cos(rad), y: center.y + rOut * sin(rad)))
                        }

                        var segPath = Path()
                        segPath.move(to: outerPts[0])
                        for pt in outerPts.dropFirst() { segPath.addLine(to: pt) }
                        for pt in innerPts.reversed() { segPath.addLine(to: pt) }
                        segPath.closeSubpath()

                        let segMid = (t1 + t2) * 0.5
                        let lit = norm > 0.005 && (norm >= t1 + 0.02 || (k == 0 && norm >= 0.005) || norm >= segMid)
                        ctx.fill(
                            segPath,
                            with: .color(lit ? dialColor.opacity(isDisabled ? 0.35 : 0.96) : finish.ink.opacity(0.20))
                        )
                    }
                }
                .frame(width: outerSize, height: outerSize)

                // Rotary Metallic Cap
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [finish.knobBodyTop, finish.knobBodyBottom],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: diameter, height: diameter)
                    .shadow(color: Color.black.opacity(finish.isDark ? 0.65 : 0.32), radius: isDragging ? 5 : 3, y: 2)
                    .overlay(
                        Circle()
                            .stroke(isDragging ? dialColor : finish.knobRim, lineWidth: isDragging ? 1.8 : 1.1)
                    )
                    .overlay(
                        Circle()
                            .inset(by: diameter * 0.09)
                            .stroke(Color.white.opacity(0.10), lineWidth: 0.7)
                    )

                // Rotating Pointer Line + Center Crosshair Pip
                Canvas { ctx, size in
                    let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                    let deg = -135.0 + norm * 270.0
                    let rad = (deg - 90.0) * .pi / 180.0
                    let p0 = CGPoint(
                        x: center.x + diameter * 0.17 * cos(rad),
                        y: center.y + diameter * 0.17 * sin(rad)
                    )
                    let p1 = CGPoint(
                        x: center.x + diameter * 0.43 * cos(rad),
                        y: center.y + diameter * 0.43 * sin(rad)
                    )
                    var line = Path()
                    line.move(to: p0)
                    line.addLine(to: p1)
                    ctx.stroke(
                        line,
                        with: .color(finish.knobPointer.opacity(isDisabled ? 0.35 : 0.98)),
                        style: StrokeStyle(lineWidth: max(1.6, diameter * 0.048), lineCap: .round)
                    )

                    let pip = diameter * 0.055
                    var ch = Path()
                    ch.move(to: CGPoint(x: center.x - pip, y: center.y))
                    ch.addLine(to: CGPoint(x: center.x + pip, y: center.y))
                    ch.move(to: CGPoint(x: center.x, y: center.y - pip))
                    ch.addLine(to: CGPoint(x: center.x, y: center.y + pip))
                    ctx.stroke(ch, with: .color(finish.ink.opacity(0.35)), lineWidth: 0.8)
                }
                .frame(width: diameter, height: diameter)
            }
            .frame(width: outerSize, height: outerSize)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { gesture in
                        guard !isDisabled else { return }
                        if dragStartNorm == nil {
                            dragStartNorm = normalized
                            isDragging = true
                        }
                        let fine = NSEvent.modifierFlags.contains(.option)
                        let sensitivity = fine ? 500.0 : 150.0
                        let delta = -Double(gesture.translation.height) / sensitivity
                        value = denormalize((dragStartNorm ?? normalized) + delta)
                        onCommit()
                    }
                    .onEnded { _ in
                        dragStartNorm = nil
                        isDragging = false
                    }
            )
            .simultaneousGesture(
                TapGesture(count: 2).onEnded {
                    guard !isDisabled, let def = defaultValue else { return }
                    value = def
                    onCommit()
                }
            )
            .help(defaultValue != nil ? "\(title): drag up/down (⌥ fine), double-click to reset" : "\(title): drag up/down (⌥ fine)")

            Text(title)
                .font(ScuttlebuttFont.label(8.5))
                .tracking(0.8)
                .foregroundColor(finish.textSecondary)
                .lineLimit(1)

            Text(displayText)
                .font(ScuttlebuttFont.mono(9, weight: .semibold))
                .foregroundColor(isDragging ? dialColor : finish.textPrimary)
                .monospacedDigit()
                .lineLimit(1)
        }
        .opacity(isDisabled ? 0.45 : 1.0)
    }
}

// MARK: - Enclosure Finish Swatch Selector

public struct FinishSwatchPicker: View {
    @EnvironmentObject private var theme: ScuttlebuttThemeStore

    public init() {}

    public var body: some View {
        HStack(spacing: 5) {
            ForEach(ScuttlebuttFinish.allCases) { finish in
                let selected = (theme.finish == finish)
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        theme.finish = finish
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(finish.swatchBg)
                            .frame(width: 13, height: 13)
                        Circle()
                            .fill(finish.swatchInk)
                            .frame(width: 5.5, height: 5.5)
                        Circle()
                            .stroke(selected ? theme.finish.ink : theme.finish.ink.opacity(0.30),
                                    lineWidth: selected ? 1.8 : 0.9)
                            .frame(width: selected ? 16 : 13, height: selected ? 16 : 13)
                    }
                    .frame(width: 17, height: 17)
                }
                .buttonStyle(.plain)
                .help("Enclosure finish: \(finish.displayName)")
            }
        }
    }
}

// MARK: - Backlit Analog VU Gain Reduction Meter (Bus Compressor)

private final class VUNeedleBallistics {
    var inDB: Float = -60
    var outDB: Float = -60
    var grDB: Float = 0
    var needleGR: Double = 0
    var velocity: Double = 0
    var lastTime: TimeInterval = 0

    func step(processor: BuiltInDSPProcessor, date: Date) {
        let t = date.timeIntervalSinceReferenceDate
        let dt = (lastTime == 0) ? (1.0 / 60.0) : min(0.05, max(0.001, t - lastTime))
        lastTime = t

        var rawIn: Float = -60
        var rawOut: Float = -60
        var rawGR: Float = 0
        processor.readCompMeters(inDB: &rawIn, outDB: &rawOut, gainReductionDB: &rawGR)

        inDB = rawIn > inDB ? rawIn : max(-60, inDB - Float(48.0 * dt))
        outDB = rawOut > outDB ? rawOut : max(-60, outDB - Float(48.0 * dt))
        grDB = rawGR < grDB ? rawGR : min(0, grDB + Float(30.0 * dt))

        // Critically damped vintage analog needle spring toward target GR (clamped -12..0 dB)
        let target = Double(max(-12.0, min(0.0, rawGR)))
        let stiffness = 170.0
        let damping = 22.0
        let accel = stiffness * (target - needleGR) - damping * velocity
        velocity += accel * dt
        needleGR = max(-12.5, min(0.4, needleGR + velocity * dt))
    }
}

public struct AnalogVUGainReductionMeter: View {
    public let processor: BuiltInDSPProcessor
    @EnvironmentObject private var theme: ScuttlebuttThemeStore
    @State private var state = VUNeedleBallistics()

    public init(processor: BuiltInDSPProcessor) {
        self.processor = processor
    }

    public var body: some View {
        let finish = theme.finish
        TimelineView(.periodic(from: .now, by: 1.0 / 60.0)) { timeline in
            let _ = state.step(processor: processor, date: timeline.date)
            VStack(spacing: 6) {
                GeometryReader { geo in
                    Canvas { ctx, size in
                        let w = size.width
                        let h = size.height
                        let faceRect = CGRect(origin: .zero, size: size)

                        // Warm backlit cream VU dial face
                        let dialPath = Path(roundedRect: faceRect, cornerRadius: 8)
                        ctx.fill(
                            dialPath,
                            with: .radialGradient(
                                Gradient(colors: [
                                    Color(red: 0.985, green: 0.942, blue: 0.835),
                                    Color(red: 0.915, green: 0.840, blue: 0.675),
                                    Color(red: 0.785, green: 0.690, blue: 0.505)
                                ]),
                                center: CGPoint(x: w * 0.5, y: h * 0.72),
                                startRadius: 8,
                                endRadius: w * 0.68
                            )
                        )

                        // Pivot sits below bottom edge for classic sweeping VU geometry
                        let pivot = CGPoint(x: w * 0.5, y: h * 1.24)
                        let arcRadius = h * 1.02
                        let startDeg = -34.0  // -12 dB (left)
                        let endDeg = 34.0     //   0 dB (right)

                        func angleRad(forGR gr: Double) -> Double {
                            let t = max(0.0, min(1.0, (gr + 12.0) / 12.0))
                            // Slight non-linear VU compression toward 0 dB for authentic spacing
                            let shaped = pow(t, 0.88)
                            let deg = startDeg + shaped * (endDeg - startDeg)
                            return (deg - 90.0) * .pi / 180.0
                        }

                        func point(gr: Double, r: CGFloat) -> CGPoint {
                            let a = angleRad(forGR: gr)
                            return CGPoint(x: pivot.x + r * cos(a), y: pivot.y + r * sin(a))
                        }

                        // Dark espresso normal arc (-5 .. 0 dB)
                        var normArc = Path()
                        for i in 0...30 {
                            let gr = -5.0 + 5.0 * Double(i) / 30.0
                            let p = point(gr: gr, r: arcRadius)
                            if i == 0 { normArc.move(to: p) } else { normArc.addLine(to: p) }
                        }
                        ctx.stroke(normArc, with: .color(Color(red: 0.19, green: 0.14, blue: 0.09)), lineWidth: 2.2)

                        // Crimson reduction warning arc (-12 .. -5 dB)
                        var redArc = Path()
                        for i in 0...36 {
                            let gr = -12.0 + 7.0 * Double(i) / 36.0
                            let p = point(gr: gr, r: arcRadius)
                            if i == 0 { redArc.move(to: p) } else { redArc.addLine(to: p) }
                        }
                        ctx.stroke(redArc, with: .color(Color(red: 0.72, green: 0.18, blue: 0.14)), lineWidth: 3.4)

                        // Ticks & engraved labels
                        let majorTicks: [Double] = [-12, -10, -7, -5, -3, -2, -1, 0]
                        for gr in majorTicks {
                            let isWarn = gr <= -5
                            let p1 = point(gr: gr, r: arcRadius - 2)
                            let p2 = point(gr: gr, r: arcRadius + 10)
                            var tPath = Path()
                            tPath.move(to: p1)
                            tPath.addLine(to: p2)
                            ctx.stroke(
                                tPath,
                                with: .color(isWarn ? Color(red: 0.72, green: 0.18, blue: 0.14) : Color(red: 0.19, green: 0.14, blue: 0.09)),
                                lineWidth: 1.5
                            )

                            let labelPt = point(gr: gr, r: arcRadius + 20)
                            let txt = gr == 0 ? "0" : "\(Int(gr))"
                            ctx.draw(
                                Text(txt)
                                    .font(.system(size: 10, weight: .bold, design: .serif))
                                    .foregroundColor(isWarn ? Color(red: 0.68, green: 0.15, blue: 0.11) : Color(red: 0.18, green: 0.13, blue: 0.08)),
                                at: labelPt,
                                anchor: .center
                            )
                        }

                        for gr in [-11.0, -9.0, -8.0, -6.0, -4.0, -0.5] {
                            let p1 = point(gr: gr, r: arcRadius - 1)
                            let p2 = point(gr: gr, r: arcRadius + 6)
                            var tPath = Path()
                            tPath.move(to: p1)
                            tPath.addLine(to: p2)
                            ctx.stroke(tPath, with: .color(Color.black.opacity(0.45)), lineWidth: 0.9)
                        }

                        // Dial Typography
                        ctx.draw(
                            Text("GAIN REDUCTION  ·  dB")
                                .font(ScuttlebuttFont.label(9.5))
                                .tracking(1.6)
                                .foregroundColor(Color(red: 0.25, green: 0.18, blue: 0.11).opacity(0.75)),
                            at: CGPoint(x: w * 0.5, y: h * 0.60),
                            anchor: .center
                        )

                        ctx.draw(
                            Text("SCUTTLEBUTT  MODEL 2")
                                .font(ScuttlebuttFont.label(7.5))
                                .tracking(1.4)
                                .foregroundColor(Color(red: 0.35, green: 0.25, blue: 0.16).opacity(0.55)),
                            at: CGPoint(x: w * 0.5, y: h * 0.72),
                            anchor: .center
                        )

                        // Sweeping Needle Shadow + Needle
                        let needleTip = point(gr: state.needleGR, r: arcRadius + 8)
                        var shadowPath = Path()
                        shadowPath.move(to: CGPoint(x: pivot.x + 2.5, y: pivot.y + 2))
                        shadowPath.addLine(to: CGPoint(x: needleTip.x + 2.5, y: needleTip.y + 2))
                        ctx.stroke(shadowPath, with: .color(Color.black.opacity(0.18)), lineWidth: 2.2)

                        var needlePath = Path()
                        needlePath.move(to: pivot)
                        needlePath.addLine(to: needleTip)
                        ctx.stroke(
                            needlePath,
                            with: .color(Color(red: 0.11, green: 0.08, blue: 0.06)),
                            style: StrokeStyle(lineWidth: 1.9, lineCap: .round)
                        )

                        // Machined pivot cap
                        let capRect = CGRect(x: w * 0.5 - 16, y: h - 10, width: 32, height: 22)
                        ctx.fill(Path(ellipseIn: capRect), with: .color(Color(red: 0.14, green: 0.12, blue: 0.10)))
                        ctx.stroke(Path(ellipseIn: capRect), with: .color(finish.ink.opacity(0.65)), lineWidth: 1.2)

                        // Subtle glass bevel vignette
                        ctx.stroke(
                            dialPath,
                            with: .color(Color.black.opacity(0.45)),
                            lineWidth: 4
                        )
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(finish.ink.opacity(0.55), lineWidth: 1.2)
                    )
                }
                .frame(height: 118)

                // Footer tabular readouts
                HStack(spacing: 14) {
                    Text(String(format: "IN  %+.1f dB", state.inDB))
                        .foregroundColor(finish.textSecondary)
                    Spacer()
                    Text(String(format: "GR  %.1f dB", state.grDB))
                        .foregroundColor(state.grDB < -0.5 ? finish.accentSecondary : finish.textSecondary)
                        .fontWeight(.bold)
                    Spacer()
                    Text(String(format: "OUT  %+.1f dB", state.outDB))
                        .foregroundColor(finish.ink)
                }
                .font(ScuttlebuttFont.mono(9.5, weight: .semibold))
                .monospacedDigit()
                .padding(.horizontal, 4)
            }
            .padding(10)
            .background(finish.panelWell)
            .cornerRadius(10)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(finish.ink.opacity(0.42), lineWidth: 1.0)
            )
        }
    }
}

// MARK: - Semi-Circular Vintage Phase Correlation Arc Meter (Mono Utility)

private final class PhaseArcBallistics {
    var corr: Double = 0
    var smoothCorr: Double = 0
    var outLDB: Float = -60
    var outRDB: Float = -60
    var lastTime: TimeInterval = 0

    func step(processor: BuiltInDSPProcessor, date: Date) {
        let t = date.timeIntervalSinceReferenceDate
        let dt = (lastTime == 0) ? (1.0 / 60.0) : min(0.05, max(0.001, t - lastTime))
        lastTime = t

        var c: Float = 0, l: Float = -60, r: Float = -60
        processor.readMonoMetersCorrelation(&c, outLDB: &l, outRDB: &r)
        corr = Double(c)
        smoothCorr += (corr - smoothCorr) * min(1.0, dt * 10.0)
        outLDB = l > outLDB ? l : max(-60, outLDB - Float(48.0 * dt))
        outRDB = r > outRDB ? r : max(-60, outRDB - Float(48.0 * dt))
    }
}

public struct VintagePhaseArcMeter: View {
    public let processor: BuiltInDSPProcessor
    @EnvironmentObject private var theme: ScuttlebuttThemeStore
    @State private var state = PhaseArcBallistics()

    public init(processor: BuiltInDSPProcessor) {
        self.processor = processor
    }

    public var body: some View {
        let finish = theme.finish
        TimelineView(.periodic(from: .now, by: 1.0 / 60.0)) { timeline in
            let _ = state.step(processor: processor, date: timeline.date)
            VStack(spacing: 5) {
                Canvas { ctx, size in
                    let w = size.width
                    let h = size.height
                    let pivot = CGPoint(x: w * 0.5, y: h * 0.94)
                    let radius = min(w * 0.40, h * 0.78)
                    let startDeg = -64.0  // -1.0
                    let endDeg = 64.0     // +1.0

                    func pt(_ val: Double, r: CGFloat) -> CGPoint {
                        let t = max(0, min(1, (val + 1.0) * 0.5))
                        let rad = (startDeg + t * (endDeg - startDeg) - 90.0) * .pi / 180.0
                        return CGPoint(x: pivot.x + r * cos(rad), y: pivot.y + r * sin(rad))
                    }

                    // Colored arc bands: -1..0 crimson/amber, 0..+1 gold/emerald
                    let segments: [(Double, Double, Color)] = [
                        (-1.0, -0.25, finish.meterClip),
                        (-0.25, 0.25, finish.meterMid),
                        (0.25, 1.0, finish.meterLow)
                    ]
                    for (v0, v1, col) in segments {
                        var arc = Path()
                        for i in 0...18 {
                            let v = v0 + (v1 - v0) * Double(i) / 18.0
                            let p = pt(v, r: radius)
                            if i == 0 { arc.move(to: p) } else { arc.addLine(to: p) }
                        }
                        ctx.stroke(arc, with: .color(col.opacity(0.75)), style: StrokeStyle(lineWidth: 4.5, lineCap: .butt))
                    }

                    // Ticks & labels
                    for (val, label) in [(-1.0, "-1"), (-0.5, "-.5"), (0.0, "0"), (0.5, "+.5"), (1.0, "+1")] {
                        var tick = Path()
                        tick.move(to: pt(val, r: radius - 5))
                        tick.addLine(to: pt(val, r: radius + 7))
                        ctx.stroke(tick, with: .color(finish.scopeCurveStatic.opacity(0.65)), lineWidth: val == 0 ? 1.6 : 1.0)

                        ctx.draw(
                            Text(label)
                                .font(ScuttlebuttFont.mono(8, weight: .bold))
                                .foregroundColor(finish.scopeCurveStatic.opacity(0.75)),
                            at: pt(val, r: radius + 16),
                            anchor: .center
                        )
                    }

                    // Caption
                    ctx.draw(
                        Text("PHASE CORRELATION")
                            .font(ScuttlebuttFont.label(8))
                            .tracking(1.3)
                            .foregroundColor(finish.scopeCurveStatic.opacity(0.45)),
                        at: CGPoint(x: w * 0.5, y: h * 0.62),
                        anchor: .center
                    )

                    // Needle
                    let tip = pt(state.smoothCorr, r: radius + 4)
                    var needle = Path()
                    needle.move(to: pivot)
                    needle.addLine(to: tip)
                    ctx.stroke(
                        needle,
                        with: .color(state.smoothCorr < -0.1 ? finish.meterClip : finish.ink),
                        style: StrokeStyle(lineWidth: 2.0, lineCap: .round)
                    )

                    ctx.fill(
                        Path(ellipseIn: CGRect(x: pivot.x - 5, y: pivot.y - 5, width: 10, height: 10)),
                        with: .color(finish.ink)
                    )
                }
                .frame(height: 82)

                HStack {
                    Text(String(format: "L  %.0f dB", state.outLDB))
                        .foregroundColor(finish.scopeCurveStatic.opacity(0.70))
                    Spacer()
                    Text(String(format: "CORR  %+.2f", state.corr))
                        .foregroundColor(state.corr < 0 ? finish.meterClip : (state.corr > 0.5 ? finish.meterLow : finish.meterMid))
                        .fontWeight(.bold)
                    Spacer()
                    Text(String(format: "R  %.0f dB", state.outRDB))
                        .foregroundColor(finish.scopeCurveStatic.opacity(0.70))
                }
                .font(ScuttlebuttFont.mono(9, weight: .semibold))
                .monospacedDigit()
                .padding(.horizontal, 6)
            }
            .padding(8)
            .background(finish.panelWell)
            .cornerRadius(9)
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .stroke(finish.ink.opacity(0.40), lineWidth: 1.0)
            )
        }
    }
}

// MARK: - Inline Live Activity Badge on Slot Cards

public struct SlotActivityBadge: View {
    public let processor: BuiltInDSPProcessor
    public let isActive: Bool
    public let finish: ScuttlebuttFinish

    public init(processor: BuiltInDSPProcessor, isActive: Bool, finish: ScuttlebuttFinish) {
        self.processor = processor
        self.isActive = isActive
        self.finish = finish
    }

    public var body: some View {
        Group {
            if isActive {
                TimelineView(.periodic(from: .now, by: 1.0 / 20.0)) { _ in
                    badgeContent(readActivity())
                }
            } else {
                badgeContent(inactiveActivity())
            }
        }
    }

    private struct ActivityInfo {
        var text: String
        var level: Double   // 0..1 mini bar
        var hot: Bool
    }

    private func inactiveActivity() -> ActivityInfo {
        if processor.dspType == .monoUtility {
            return ActivityInfo(text: monoShortLabel(processor.monoMode), level: 0, hot: false)
        }
        return ActivityInfo(text: "—", level: 0, hot: false)
    }

    private func readActivity() -> ActivityInfo {
        switch processor.dspType {
        case .denoiser:
            var maxGR: Float = 0
            for b in 0..<5 {
                var lvl: Float = -60, gr: Float = 0
                processor.readDenoiserMeterBand(UInt(b), levelDB: &lvl, reductionDB: &gr)
                if gr < maxGR { maxGR = gr }
            }
            let active = maxGR < -0.2
            return ActivityInfo(
                text: active ? String(format: "%.1f dB", maxGR) : "0.0 dB",
                level: min(1.0, abs(Double(maxGR)) / 18.0),
                hot: active
            )

        case .dynamicEQ:
            var minDyn: Float = 0
            for b in 0..<4 {
                if processor.eqBandDynEnabled(UInt(b)) {
                    let g = processor.eqBandDynamicGainDB(UInt(b))
                    if g < minDyn { minDyn = g }
                }
            }
            let active = minDyn < -0.2
            return ActivityInfo(
                text: active ? String(format: "%.1f dB", minDyn) : "READY",
                level: min(1.0, abs(Double(minDyn)) / 12.0),
                hot: active
            )

        case .busCompressor:
            var inDB: Float = -60, outDB: Float = -60, grDB: Float = 0
            processor.readCompMeters(inDB: &inDB, outDB: &outDB, gainReductionDB: &grDB)
            let active = grDB < -0.2
            return ActivityInfo(
                text: active ? String(format: "%.1f GR", grDB) : "0.0 GR",
                level: min(1.0, abs(Double(grDB)) / 12.0),
                hot: active
            )

        case .monoUtility:
            var c: Float = 0, l: Float = -60, r: Float = -60
            processor.readMonoMetersCorrelation(&c, outLDB: &l, outRDB: &r)
            let lbl = monoShortLabel(processor.monoMode)
            return ActivityInfo(
                text: lbl,
                level: max(0.0, min(1.0, (Double(c) + 1.0) * 0.5)),
                hot: c > 0.85
            )

        @unknown default:
            return ActivityInfo(text: "—", level: 0, hot: false)
        }
    }

    private func monoShortLabel(_ mode: BuiltInMonoMode) -> String {
        switch mode {
        case .stereo: return "STEREO"
        case .monoSum: return "L+R"
        case .leftToMono: return "L→M"
        case .rightToMono: return "R→M"
        case .monoToLeft: return "M→L"
        case .monoToRight: return "M→R"
        case .midOnly: return "MID"
        case .sideOnly: return "SIDE"
        @unknown default: return "MONO"
        }
    }

    private func badgeContent(_ info: ActivityInfo) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(info.text)
                .font(ScuttlebuttFont.mono(8.5, weight: .bold))
                .foregroundColor(info.hot ? finish.accentSecondary : finish.textSecondary)
                .monospacedDigit()
                .lineLimit(1)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(finish.panelWell)
                    .frame(width: 44, height: 3.5)
                Capsule()
                    .fill(info.hot ? finish.accentSecondary : finish.ink.opacity(0.45))
                    .frame(width: max(0, 44 * CGFloat(info.level)), height: 3.5)
            }
        }
        .frame(width: 48, alignment: .trailing)
    }
}

// MARK: - Pop-Out Themed Host Wrapper

public struct ThemedPopOutHost<Content: View>: View {
    @EnvironmentObject private var theme: ScuttlebuttThemeStore
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        let finish = theme.finish
        content
            .padding(14)
            .background(ChassisSurfaceBackground(finish: finish))
            .overlay(ArtDecoFrameOverlay(ink: finish.ink, inset: 5, cornerRadius: 8, scallopReach: 13))
            .preferredColorScheme(finish.isDark ? .dark : .light)
    }
}

// MARK: - Smooth Window Width Animator (Hybrid Docked Wing)

public struct WindowWidthAnimator: NSViewRepresentable {
    public let targetWidth: CGFloat

    public init(targetWidth: CGFloat) {
        self.targetWidth = targetWidth
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            applyWidth(to: view.window, coordinator: context.coordinator, animate: false)
        }
        return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            applyWidth(to: nsView.window, coordinator: context.coordinator, animate: true)
        }
    }

    private func applyWidth(to window: NSWindow?, coordinator: Coordinator, animate: Bool) {
        guard let window else { return }
        if let last = coordinator.lastTargetWidth, abs(last - targetWidth) < 1.0 {
            return
        }
        coordinator.lastTargetWidth = targetWidth

        let currentFrame = window.frame
        if abs(currentFrame.width - targetWidth) <= 2.0 {
            return
        }

        var nextFrame = currentFrame
        nextFrame.size.width = targetWidth
        // Keep top edge anchored and prevent right edge from overflowing the visible screen
        nextFrame.origin.y = currentFrame.maxY - nextFrame.size.height
        if let visible = window.screen?.visibleFrame {
            if nextFrame.maxX > visible.maxX {
                nextFrame.origin.x = max(visible.minX, visible.maxX - nextFrame.size.width)
            }
            if nextFrame.origin.x < visible.minX {
                nextFrame.origin.x = visible.minX
            }
        }
        window.setFrame(nextFrame, display: true, animate: animate)
    }

    public final class Coordinator {
        var lastTargetWidth: CGFloat?
    }
}
