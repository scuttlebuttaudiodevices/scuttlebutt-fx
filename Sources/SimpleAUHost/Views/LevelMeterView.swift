import SwiftUI
import CAudioCore

/// Plain non-ObservableObject state store updated directly inside the display-synced
/// TimelineView + Canvas pass so ContentView never re-renders for live meters.
private final class MeterBallisticsState {
    struct StereoMeter {
        var barL: Float = -60
        var barR: Float = -60
        var holdL: Float = -60
        var holdR: Float = -60
        var holdUntilL: TimeInterval = 0
        var holdUntilR: TimeInterval = 0
        var clipped: Bool = false

        mutating func update(
            rawL: Float,
            rawR: Float,
            now: TimeInterval,
            barFall: Float,
            holdFall: Float
        ) {
            let dbL = HostSessionManager.linearToDB(rawL)
            let dbR = HostSessionManager.linearToDB(rawR)

            barL = (dbL >= barL) ? dbL : max(-60, barL - barFall)
            barR = (dbR >= barR) ? dbR : max(-60, barR - barFall)

            if dbL >= holdL {
                holdL = dbL
                holdUntilL = now + 0.45
            } else if now >= holdUntilL {
                holdL = max(-60, holdL - holdFall)
            }

            if dbR >= holdR {
                holdR = dbR
                holdUntilR = now + 0.45
            } else if now >= holdUntilR {
                holdR = max(-60, holdR - holdFall)
            }

            if rawL >= 0.999 || rawR >= 0.999 {
                clipped = true
            }
        }

        mutating func resetLevels() {
            barL = -60
            barR = -60
            holdL = -60
            holdR = -60
            holdUntilL = 0
            holdUntilR = 0
        }
    }

    var input = StereoMeter()
    var main = StereoMeter()
    var cue = StereoMeter()
    var lastSampleTime: TimeInterval = 0

    func sample(engine: AUHostAudioEngine, now: Date) {
        let t = now.timeIntervalSinceReferenceDate
        let dt: Double
        if lastSampleTime == 0 {
            dt = 1.0 / 60.0
        } else {
            dt = min(0.1, max(0.001, t - lastSampleTime))
        }
        lastSampleTime = t

        var inL: Float = 0, inR: Float = 0, outL: Float = 0, outR: Float = 0
        var cueL: Float = 0, cueR: Float = 0
        engine.readAndResetPeaks(inL: &inL, inR: &inR, outL: &outL, outR: &outR)
        engine.readAndResetCuePeaksL(&cueL, r: &cueR)

        let barFall = Float(96.0 * dt)   // ~0.62 s for 60 dB drop
        let holdFall = Float(45.0 * dt)  // smooth peak-hold drop after 0.45 s hold

        input.update(rawL: inL, rawR: inR, now: t, barFall: barFall, holdFall: holdFall)
        main.update(rawL: outL, rawR: outR, now: t, barFall: barFall, holdFall: holdFall)
        cue.update(rawL: cueL, rawR: cueR, now: t, barFall: barFall, holdFall: holdFall)
    }

    func resetLevels() {
        input.resetLevels()
        main.resetLevels()
        cue.resetLevels()
        lastSampleTime = 0
    }

    func resetClips() {
        input.clipped = false
        main.clipped = false
        cue.clipped = false
    }
}

public struct MeterStripView: View {
    public let audioEngine: AUHostAudioEngine
    public let isRunning: Bool
    public let showCue: Bool
    public let finish: ScuttlebuttFinish

    @State private var state = MeterBallisticsState()

    public init(
        audioEngine: AUHostAudioEngine,
        isRunning: Bool,
        showCue: Bool,
        finish: ScuttlebuttFinish = .victorBlackGold
    ) {
        self.audioEngine = audioEngine
        self.isRunning = isRunning
        self.showCue = showCue
        self.finish = finish
    }

    public var body: some View {
        Group {
            if isRunning {
                TimelineView(.periodic(from: .now, by: 1.0 / 60.0)) { timeline in
                    meterCanvas(date: timeline.date)
                }
            } else {
                meterCanvas(date: nil)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(finish.panelWell)
        .cornerRadius(6)
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(finish.ink.opacity(0.38), lineWidth: 0.9)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            state.resetClips()
        }
        .onChange(of: isRunning) { _, running in
            if !running {
                state.resetLevels()
            }
        }
        .help("Live IN / MAIN / CUE peak meters (click to reset clip indicators)")
    }

    private func meterCanvas(date: Date?) -> some View {
        let meterGradient = Gradient(stops: [
            .init(color: finish.meterLow, location: 0.0),
            .init(color: finish.meterLow, location: 0.58),
            .init(color: finish.meterMid, location: 0.76),
            .init(color: finish.meterHigh, location: 0.90),
            .init(color: finish.meterClip, location: 1.0)
        ])

        return Canvas { ctx, size in
            if isRunning, let date {
                state.sample(engine: audioEngine, now: date)
            }

            let groups: [(label: String, meter: MeterBallisticsState.StereoMeter)] = showCue
                ? [("IN", state.input), ("MAIN", state.main), ("CUE", state.cue)]
                : [("IN", state.input), ("OUT", state.main)]

            let groupGap: CGFloat = 10
            let totalGap = groupGap * CGFloat(groups.count - 1)
            let groupWidth = max(40, (size.width - totalGap) / CGFloat(groups.count))

            for (idx, group) in groups.enumerated() {
                let x0 = CGFloat(idx) * (groupWidth + groupGap)
                drawGroup(
                    ctx: &ctx,
                    x0: x0,
                    width: groupWidth,
                    height: size.height,
                    label: group.label,
                    meter: group.meter,
                    gradient: meterGradient
                )
            }
        }
    }

    private func drawGroup(
        ctx: inout GraphicsContext,
        x0: CGFloat,
        width: CGFloat,
        height: CGFloat,
        label: String,
        meter: MeterBallisticsState.StereoMeter,
        gradient: Gradient
    ) {
        let labelWidth: CGFloat = 30
        let dotDiameter: CGFloat = 6.5
        let innerGap: CGFloat = 4
        let barX = x0 + labelWidth + innerGap
        let barWidth = max(12, width - labelWidth - dotDiameter - innerGap * 2)
        let dotX = barX + barWidth + innerGap

        // Engraved label inside dark glass well
        let text = Text(label)
            .font(ScuttlebuttFont.label(8.5))
            .tracking(0.6)
            .foregroundColor(finish.scopeCurveStatic.opacity(0.68))
        ctx.draw(text, at: CGPoint(x: x0, y: height * 0.5), anchor: .leading)

        // Stereo L/R segmented bars
        let barHeight: CGFloat = 5.5
        let barSpacing: CGFloat = 2
        let topY = (height - (barHeight * 2 + barSpacing)) * 0.5

        drawBar(
            ctx: &ctx,
            rect: CGRect(x: barX, y: topY, width: barWidth, height: barHeight),
            db: meter.barL,
            holdDB: meter.holdL,
            gradient: gradient
        )
        drawBar(
            ctx: &ctx,
            rect: CGRect(x: barX, y: topY + barHeight + barSpacing, width: barWidth, height: barHeight),
            db: meter.barR,
            holdDB: meter.holdR,
            gradient: gradient
        )

        // Jewel Clip LED
        let dotRect = CGRect(
            x: dotX,
            y: (height - dotDiameter) * 0.5,
            width: dotDiameter,
            height: dotDiameter
        )
        ctx.fill(
            Path(ellipseIn: dotRect),
            with: .color(meter.clipped ? finish.meterClip : Color.white.opacity(0.11))
        )
        if meter.clipped {
            ctx.stroke(
                Path(ellipseIn: dotRect.insetBy(dx: -1, dy: -1)),
                with: .color(finish.meterClip.opacity(0.45)),
                lineWidth: 1.5
            )
        }
    }

    private func drawBar(
        ctx: inout GraphicsContext,
        rect: CGRect,
        db: Float,
        holdDB: Float,
        gradient: Gradient
    ) {
        let corner = CGSize(width: 1.5, height: 1.5)
        let trackPath = Path(roundedRect: rect, cornerSize: corner)
        ctx.fill(trackPath, with: .color(Color.white.opacity(0.06)))

        let norm = CGFloat(max(0, min(1, (db + 60.0) / 60.0)))
        if norm > 0.002 {
            let fillWidth = rect.width * norm
            let clipRect = CGRect(x: rect.minX, y: rect.minY, width: fillWidth, height: rect.height)
            var barCtx = ctx
            barCtx.clip(to: Path(roundedRect: clipRect, cornerSize: corner))
            barCtx.fill(
                trackPath,
                with: .linearGradient(
                    gradient,
                    startPoint: CGPoint(x: rect.minX, y: rect.midY),
                    endPoint: CGPoint(x: rect.maxX, y: rect.midY)
                )
            )
        }

        // Subtle LED segment dividers
        var x = rect.minX + 4.0
        while x < rect.maxX - 1.0 {
            ctx.fill(
                Path(CGRect(x: x, y: rect.minY, width: 1.0, height: rect.height)),
                with: .color(finish.panelWell.opacity(0.65))
            )
            x += 4.5
        }

        if holdDB > -58.0 {
            let holdNorm = CGFloat(max(0, min(1, (holdDB + 60.0) / 60.0)))
            let tickX = min(rect.maxX - 2, rect.minX + rect.width * holdNorm)
            let tickRect = CGRect(x: tickX, y: rect.minY, width: 2, height: rect.height)
            ctx.fill(
                Path(tickRect),
                with: .color(holdDB >= -0.1 ? finish.meterClip : finish.scopeCurveStatic.opacity(0.92))
            )
        }
    }
}
