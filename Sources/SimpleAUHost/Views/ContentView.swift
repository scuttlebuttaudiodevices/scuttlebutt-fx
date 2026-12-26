import SwiftUI
import CAudioCore

public struct ContentView: View {
    @ObservedObject var session: HostSessionManager
    @ObservedObject var transport: DJTransportController
    @EnvironmentObject private var theme: ScuttlebuttThemeStore

    @State private var showPluginPicker = false
    @State private var showIODrawer = false
    @State private var selectedBuiltInSlotID: UUID? = nil
    @State private var selectedBuiltInType: BuiltInDSPType? = nil

    private let bufferSizes = [64, 128, 256, 512, 1024]
    private let stripWidth: CGFloat = 440
    private let wingWidth: CGFloat = 580

    public init(session: HostSessionManager) {
        self.session = session
        self._transport = ObservedObject(wrappedValue: session.transport)
    }

    private var selectedBuiltInSlot: (index: Int, slot: AUSlot, processor: BuiltInDSPProcessor)? {
        guard let id = selectedBuiltInSlotID,
              let idx = session.slots.firstIndex(where: { $0.id == id }),
              case .builtIn(_, let processor) = session.slots[idx].kind else {
            return nil
        }
        return (idx, session.slots[idx], processor)
    }

    private var isWingOpen: Bool {
        selectedBuiltInSlot != nil
    }

    private var ioDrawerVisible: Bool {
        showIODrawer || !session.isDriverLoaded || session.hasFeedbackLoopWarning
    }

    public var body: some View {
        let finish = theme.finish
        HStack(spacing: 0) {
            // Left Column: 125B Stompbox Strip (440 pt)
            stompboxStrip(finish: finish)
                .frame(width: stripWidth)

            // Right Column: Expandable Docked DSP Faceplate Wing (580 pt)
            if let active = selectedBuiltInSlot {
                Rectangle()
                    .fill(finish.ink.opacity(0.32))
                    .frame(width: 1)
                    .padding(.vertical, 14)

                dockedWing(index: active.index, slot: active.slot, processor: active.processor, finish: finish)
                    .frame(width: wingWidth)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(ChassisSurfaceBackground(finish: finish))
        .overlay(ArtDecoFrameOverlay(ink: finish.ink, inset: 5, cornerRadius: 8, scallopReach: 16))
        .background(WindowWidthAnimator(targetWidth: isWingOpen ? (stripWidth + wingWidth + 21) : (stripWidth + 20)))
        .onChange(of: session.slots.map(\.id)) { _, newIDs in
            guard let id = selectedBuiltInSlotID else { return }
            if !newIDs.contains(id) {
                if let type = selectedBuiltInType,
                   let match = session.slots.first(where: { $0.builtInType == type }) {
                    selectedBuiltInSlotID = match.id
                } else {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selectedBuiltInSlotID = nil
                        selectedBuiltInType = nil
                    }
                }
            }
        }
        .onChange(of: isWingOpen) { _, open in
            if !open && selectedBuiltInSlotID != nil && selectedBuiltInSlot == nil {
                selectedBuiltInSlotID = nil
                selectedBuiltInType = nil
            }
        }
    }

    // MARK: - Left Column: Compact 125B Stompbox Strip

    private func stompboxStrip(finish: ScuttlebuttFinish) -> some View {
        VStack(spacing: 0) {
            headerBar(finish: finish)
            chassisRule(finish: finish)

            compactIOPresetBar(finish: finish)

            if ioDrawerVisible {
                ioDrawer(finish: finish)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if let status = session.statusMessage, !status.isEmpty {
                statusBanner(status, finish: finish) {
                    session.statusMessage = nil
                }
            } else if let transportMsg = transport.lastFeedbackMessage, !transportMsg.isEmpty {
                statusBanner(transportMsg, finish: finish) {
                    transport.lastFeedbackMessage = nil
                }
            }

            chassisRule(finish: finish)

            effectsChainSection(finish: finish)

            chassisRule(finish: finish)

            masterFaceplate(finish: finish)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
    }

    // MARK: - Header Bar

    private func headerBar(finish: ScuttlebuttFinish) -> some View {
        HStack(spacing: 8) {
            ScuttlebuttLogoMark(color: finish.ink, height: 15)

            VStack(alignment: .leading, spacing: -1) {
                Text("SCUTTLEBUTT FX")
                    .font(ScuttlebuttFont.display(14))
                    .tracking(1.6)
                    .foregroundColor(finish.ink)
                    .lineLimit(1)
                Text("AUDIO DEVICES · 4CH")
                    .font(ScuttlebuttFont.label(7.5))
                    .tracking(1.4)
                    .foregroundColor(finish.textSecondary)
            }

            Spacer(minLength: 4)

            // Red Ruby Jewelled Hardware Pilot Lamp (centered between logo and theme swatches)
            Button {
                session.toggleEngine()
            } label: {
                ZStack {
                    if session.isEngineRunning {
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [
                                        Color(red: 1.0, green: 0.16, blue: 0.12).opacity(0.62),
                                        Color(red: 0.96, green: 0.08, blue: 0.08).opacity(0.20),
                                        Color.clear
                                    ],
                                    center: .center,
                                    startRadius: 4,
                                    endRadius: 16
                                )
                            )
                            .frame(width: 32, height: 32)
                            .allowsHitTesting(false)
                    }

                    Circle()
                        .fill(finish.panelWell)
                        .frame(width: 19, height: 19)
                        .overlay(
                            Circle()
                                .stroke(finish.ink.opacity(0.75), lineWidth: 1.2)
                        )

                    Circle()
                        .fill(
                            RadialGradient(
                                colors: session.isEngineRunning
                                    ? [
                                        Color(red: 1.0, green: 0.52, blue: 0.44),
                                        Color(red: 0.94, green: 0.11, blue: 0.10),
                                        Color(red: 0.48, green: 0.03, blue: 0.04)
                                    ]
                                    : [
                                        Color(red: 0.30, green: 0.08, blue: 0.08),
                                        Color(red: 0.14, green: 0.03, blue: 0.03)
                                    ],
                                center: UnitPoint(x: 0.38, y: 0.34),
                                startRadius: 1,
                                endRadius: 7
                            )
                        )
                        .frame(width: 12, height: 12)
                        .overlay(
                            Circle()
                                .stroke(
                                    session.isEngineRunning
                                        ? Color(red: 1.0, green: 0.62, blue: 0.55).opacity(0.55)
                                        : Color.white.opacity(0.08),
                                    lineWidth: 0.7
                                )
                        )
                        .shadow(color: session.isEngineRunning ? Color(red: 1.0, green: 0.12, blue: 0.10).opacity(0.95) : .clear, radius: 6)
                        .shadow(color: session.isEngineRunning ? Color(red: 1.0, green: 0.08, blue: 0.08).opacity(0.55) : .clear, radius: 12)

                    Circle()
                        .fill(Color.white.opacity(session.isEngineRunning ? 0.85 : 0.22))
                        .frame(width: 3.5, height: 3.5)
                        .offset(x: -2.2, y: -2.2)
                }
                .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help(session.isEngineRunning ? "Audio Engine Active (⌘E to stop)" : "Audio Engine Stopped — click to start (⌘E)")

            Spacer(minLength: 4)

            FinishSwatchPicker()
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 9)
    }

    // MARK: - Collapsible I/O Summary Pill & Era Preset Switcher

    private func compactIOPresetBar(finish: ScuttlebuttFinish) -> some View {
        let inTag = session.selectedInputDevice?.isVirtualLoopback == true
            ? "4ch"
            : (session.selectedInputDevice?.name.prefix(8).description ?? "IN")
        let outTag: String = {
            guard let dev = session.selectedOutputDevice else { return "OUT" }
            if dev.isScuttlebuttAudio { return "Scuttlebutt" }
            return dev.name.components(separatedBy: " ").first ?? dev.name
        }()
        let srTag = String(format: "%.0fk", session.sampleRate / 1000.0)
        let latTag = String(format: "%.1fms", session.totalLatencyMs)

        return HStack(spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    showIODrawer.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(session.isDriverLoaded ? finish.pilotActive : finish.accentSecondary)
                        .frame(width: 5.5, height: 5.5)
                    Text("\(inTag) → \(outTag) · \(srTag) · \(latTag)")
                        .font(ScuttlebuttFont.mono(9, weight: .medium))
                        .foregroundColor(finish.textPrimary)
                        .lineLimit(1)
                    Image(systemName: ioDrawerVisible ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(finish.textSecondary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(finish.cardFill)
                .cornerRadius(5)
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(finish.ink.opacity(ioDrawerVisible ? 0.55 : 0.24), lineWidth: 0.9)
                )
            }
            .buttonStyle(.plain)
            .help("Show or hide audio device routing & Cue settings")

            Spacer(minLength: 4)

            // 1-Click Era Preset Switcher
            Menu {
                ForEach(ScuttlebuttEraPreset.allCases) { preset in
                    Button {
                        session.loadPreset(preset)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(preset.displayName)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "tuningfork")
                        .font(.system(size: 9, weight: .bold))
                    Text(session.activePreset?.shortLabel ?? "Presets")
                        .font(ScuttlebuttFont.label(9))
                        .tracking(0.5)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7.5, weight: .bold))
                }
                .foregroundColor(finish.ink)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(finish.cardSelectedFill)
                .cornerRadius(5)
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(finish.ink.opacity(0.45), lineWidth: 0.9)
                )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Switch between tuned 1930s–1960s jazz era DSP presets")

            // Session & device actions menu
            Menu {
                Menu("Era Presets") {
                    ForEach(ScuttlebuttEraPreset.allCases) { preset in
                        Button(preset.displayName) {
                            session.loadPreset(preset)
                        }
                    }
                }
                Divider()
                Button("Save Session...") { session.saveSessionWithPanel() }
                Button("Open Session...") { session.openSessionWithPanel() }
                Divider()
                Button("Refresh Audio Devices") { session.refreshDevices() }
                Divider()
                Button("Clear Effects Chain") {
                    selectedBuiltInSlotID = nil
                    selectedBuiltInType = nil
                    session.clearSession()
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(finish.ink.opacity(0.88))
                    .frame(width: 24, height: 24)
                    .background(finish.cardFill)
                    .cornerRadius(5)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(finish.ink.opacity(0.28), lineWidth: 0.9)
                    )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Session & device actions")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    // MARK: - Expanded I/O Drawer

    private func ioDrawer(finish: ScuttlebuttFinish) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("IN")
                    .font(ScuttlebuttFont.label(9))
                    .foregroundColor(finish.textSecondary)
                    .frame(width: 26, alignment: .leading)

                Picker("", selection: $session.inputDeviceUID) {
                    ForEach(session.deviceManager.inputDevices) { dev in
                        Text(deviceLabel(dev)).tag(dev.uid)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .onChange(of: session.inputDeviceUID) { _, _ in
                    session.inputChannelOffset = 0
                    session.restartEngineIfRunning()
                    session.autoSaveLastSession()
                }

                if let inDev = session.selectedInputDevice, inDev.inputChannels > 2 {
                    channelPairPicker(channelCount: inDev.inputChannels, offset: $session.inputChannelOffset)
                }
            }

            HStack(spacing: 6) {
                Text("OUT")
                    .font(ScuttlebuttFont.label(9))
                    .foregroundColor(finish.textSecondary)
                    .frame(width: 26, alignment: .leading)

                Picker("", selection: $session.outputDeviceUID) {
                    ForEach(session.deviceManager.outputDevices) { dev in
                        Text(deviceLabel(dev)).tag(dev.uid)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .onChange(of: session.outputDeviceUID) { _, _ in
                    session.outputChannelOffset = 0
                    session.restartEngineIfRunning()
                    session.autoSaveLastSession()
                }

                if let outDev = session.selectedOutputDevice, outDev.outputChannels > 2 {
                    channelPairPicker(channelCount: outDev.outputChannels, offset: $session.outputChannelOffset)
                }
            }

            // Cue Clean Pass-Through Row
            if session.canRouteCue {
                HStack(spacing: 7) {
                    Button {
                        session.cueEnabled.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(session.cueEnabled ? finish.pilotActive : finish.textSecondary.opacity(0.4))
                                .frame(width: 5.5, height: 5.5)
                            Text("CUE")
                                .font(ScuttlebuttFont.label(8.5))
                                .tracking(0.6)
                        }
                        .foregroundColor(finish.textPrimary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(session.cueEnabled ? finish.pilotActive.opacity(0.16) : finish.cardFill)
                        .cornerRadius(4)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(finish.ink.opacity(session.cueEnabled ? 0.5 : 0.2), lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)

                    Text("In \(session.cueInputChannelOffset + 1)–\(session.cueInputChannelOffset + 2) → Out \(session.cueOutputChannelOffset + 1)–\(session.cueOutputChannelOffset + 2)")
                        .font(ScuttlebuttFont.mono(8.5))
                        .foregroundColor(finish.textSecondary)

                    Spacer()

                    Button {
                        session.syncCueLatency.toggle()
                    } label: {
                        Text("SYNC DELAY")
                            .font(ScuttlebuttFont.label(8))
                            .tracking(0.5)
                            .foregroundColor(session.syncCueLatency ? (finish.isDark ? Color.black : Color.white) : finish.textSecondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(session.syncCueLatency ? finish.ink : finish.cardFill)
                            .cornerRadius(4)
                    }
                    .buttonStyle(.plain)
                    .disabled(!session.cueEnabled)
                    .help("Delay Cue by the Main FX chain latency to stay time-aligned")
                }
            } else if (session.selectedInputDevice?.inputChannels ?? 0) >= 4 {
                HStack(spacing: 5) {
                    Image(systemName: "headphones")
                        .font(.system(size: 9))
                    Text("Connect a 4ch interface (Scuttlebutt Audio) to enable Cue Out 3–4.")
                        .font(ScuttlebuttFont.label(9))
                }
                .foregroundColor(finish.textSecondary)
            }

            // SR / Buffer / Driver Status / Refresh
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Text("SR")
                        .font(ScuttlebuttFont.label(8.5))
                        .foregroundColor(finish.textSecondary)
                    Picker("", selection: Binding(
                        get: { session.sampleRate },
                        set: { session.updateSampleRate($0) }
                    )) {
                        ForEach(session.availableSampleRates, id: \.self) { rate in
                            Text(String(format: "%.1fk", rate / 1000.0)).tag(rate)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 78)
                }

                HStack(spacing: 4) {
                    Text("BUF")
                        .font(ScuttlebuttFont.label(8.5))
                        .foregroundColor(finish.textSecondary)
                    Picker("", selection: $session.bufferSize) {
                        ForEach(bufferSizes, id: \.self) { sz in
                            Text("\(sz)").tag(sz)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 64)
                    .onChange(of: session.bufferSize) { _, _ in
                        session.restartEngineIfRunning()
                        session.autoSaveLastSession()
                    }
                }

                Spacer()

                driverBadge(finish: finish)

                Button {
                    session.refreshDevices()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(finish.ink)
                }
                .buttonStyle(.plain)
                .help("Refresh audio devices (⌘R)")
            }

            if session.hasFeedbackLoopWarning {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                    Text("Feedback warning: input and output share device & channels.")
                        .font(ScuttlebuttFont.label(9.5))
                }
                .foregroundColor(finish.accentSecondary)
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(finish.accentSecondary.opacity(0.14))
                .cornerRadius(5)
            }

            Rectangle()
                .fill(finish.ink.opacity(0.18))
                .frame(height: 0.8)

            // DJ Transport Mode Toggle (Virtual MIDI vs Direct Keystroke)
            HStack(spacing: 6) {
                Text("DJ PLAY")
                    .font(ScuttlebuttFont.label(8.5))
                    .foregroundColor(finish.textSecondary)
                    .frame(width: 44, alignment: .leading)

                HStack(spacing: 2) {
                    ForEach(DJTransportMode.allCases) { m in
                        let active = (transport.mode == m)
                        Button {
                            transport.mode = m
                            if m == .keystroke {
                                transport.refreshAccessibilityStatus()
                            }
                        } label: {
                            Text(m.displayName)
                                .font(ScuttlebuttFont.label(8))
                                .tracking(0.5)
                                .foregroundColor(active ? (finish.isDark ? Color.black : Color.white) : finish.textSecondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(active ? finish.ink : Color.clear)
                                .cornerRadius(3.5)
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

                if transport.mode == .midi {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(transport.isMIDIPortReady ? finish.pilotActive : finish.danger)
                            .frame(width: 5.5, height: 5.5)
                        Text("D1:C3 · D2:C#3")
                            .font(ScuttlebuttFont.mono(8.5))
                            .foregroundColor(finish.textSecondary)
                            .lineLimit(1)
                    }
                    .help("Virtual MIDI port '\(transport.midiPortName)' — in Rekordbox MIDI, map Deck 1 Play/Pause to D1 (C3) and Deck 2 Play/Pause to D2 (C#3).")
                    Spacer(minLength: 0)
                } else {
                    if let djName = transport.detectedDJAppName {
                        HStack(spacing: 3) {
                            Circle()
                                .fill(finish.pilotActive)
                                .frame(width: 5, height: 5)
                            Text(djName)
                                .font(ScuttlebuttFont.mono(8))
                                .foregroundColor(finish.textSecondary)
                                .lineLimit(1)
                        }
                    } else {
                        Text("No DJ app")
                            .font(ScuttlebuttFont.mono(8))
                            .foregroundColor(finish.accentSecondary)
                    }

                    Spacer(minLength: 2)

                    Text("D1")
                        .font(ScuttlebuttFont.label(7.5))
                        .foregroundColor(finish.textSecondary)
                    Picker("", selection: $transport.deck1Key) {
                        ForEach(DJTransportKey.allCases) { k in
                            Text(k.shortLabel).tag(k)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.mini)
                    .frame(width: 54)

                    Text("D2")
                        .font(ScuttlebuttFont.label(7.5))
                        .foregroundColor(finish.textSecondary)
                    Picker("", selection: $transport.deck2Key) {
                        ForEach(DJTransportKey.allCases) { k in
                            Text(k.shortLabel).tag(k)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.mini)
                    .frame(width: 54)

                    if !transport.accessibilityGranted {
                        Button("Allow") {
                            transport.requestAccessibilityPermission()
                        }
                        .font(ScuttlebuttFont.label(8))
                        .controlSize(.mini)
                        .help("Grant Accessibility permission so Scuttlebutt FX can send Play/Pause keystrokes")
                    }
                }
            }
        }
        .padding(9)
        .background(finish.cardFill)
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(finish.ink.opacity(0.22), lineWidth: 0.8)
        )
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private func driverBadge(finish: ScuttlebuttFinish) -> some View {
        if session.isDriverLoaded {
            HStack(spacing: 3) {
                Circle().fill(finish.pilotActive).frame(width: 5, height: 5)
                Text("4CH OK")
                    .font(ScuttlebuttFont.label(8))
                    .foregroundColor(finish.textSecondary)
            }
        } else if session.isDriverInstalledOnDisk {
            Button("Restart Audio") {
                session.refreshDevices()
            }
            .font(ScuttlebuttFont.label(8.5))
            .controlSize(.mini)
        } else {
            Button("Install 4ch Driver") {
                session.installVirtualDriver()
            }
            .font(ScuttlebuttFont.label(8.5))
            .controlSize(.mini)
        }
    }

    private func statusBanner(_ status: String, finish: ScuttlebuttFinish, onDismiss: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundColor(finish.accentSecondary)
                .font(.system(size: 10))
            Text(status)
                .font(ScuttlebuttFont.label(9.5))
                .foregroundColor(finish.accentSecondary)
                .lineLimit(2)
            Spacer()
            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5))
                    .foregroundColor(finish.textSecondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    // MARK: - Effects Chain Section

    private func effectsChainSection(finish: ScuttlebuttFinish) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(session.canRouteCue && session.cueEnabled ? "MAIN FX CHAIN (CH 1–2)" : "EFFECTS CHAIN")
                    .font(ScuttlebuttFont.label(9))
                    .tracking(0.9)
                    .foregroundColor(finish.textSecondary)

                Text("\(session.slots.count)/16")
                    .font(ScuttlebuttFont.mono(9))
                    .foregroundColor(finish.textSecondary.opacity(0.75))

                Spacer()

                Button {
                    session.masterBypass.toggle()
                } label: {
                    HStack(spacing: 4) {
                        if session.masterBypass {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 8.5, weight: .bold))
                        }
                        Text(session.masterBypass ? "FX BYPASSED" : "BYPASS ALL")
                            .font(ScuttlebuttFont.label(8.5))
                            .tracking(0.6)
                    }
                    .foregroundColor(session.masterBypass ? .black : finish.textSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(session.masterBypass ? Color.orange : finish.cardFill)
                    .cornerRadius(4)
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(session.masterBypass ? Color.orange : finish.ink.opacity(0.24), lineWidth: 0.8)
                    )
                }
                .buttonStyle(.plain)
                .help(session.masterBypass ? "All effects are bypassed — click to resume processing" : "Temporarily bypass all effects in the chain")

                Button {
                    showPluginPicker.toggle()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                            .font(.system(size: 9, weight: .bold))
                        Text("ADD FX")
                            .font(ScuttlebuttFont.label(8.5))
                            .tracking(0.6)
                    }
                    .foregroundColor(finish.isDark ? Color.black : Color.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(finish.ink)
                    .cornerRadius(4)
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showPluginPicker, arrowEdge: .bottom) {
                    AUPluginPickerView(
                        plugins: session.pluginManager.availablePlugins,
                        onSelectBuiltIn: { type in
                            showPluginPicker = false
                            session.addBuiltIn(type, openUI: false)
                            if let last = session.slots.last, last.isBuiltIn {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    selectedBuiltInSlotID = last.id
                                    selectedBuiltInType = last.builtInType
                                }
                            }
                        },
                        onSelect: { descriptor in
                            showPluginPicker = false
                            session.addPlugin(descriptor, openUI: true)
                        }
                    )
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            if session.masterBypass {
                HStack(spacing: 7) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.orange)
                    Text("All FX bypassed — processing & visuals paused")
                        .font(ScuttlebuttFont.label(9.5))
                        .foregroundColor(.orange)
                    Spacer()
                    Button("RESUME") {
                        session.masterBypass = false
                    }
                    .font(ScuttlebuttFont.label(8.5))
                    .foregroundColor(.black)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.orange)
                    .cornerRadius(4)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.orange.opacity(0.16))
                .overlay(
                    Rectangle()
                        .frame(height: 1)
                        .foregroundColor(Color.orange.opacity(0.35)),
                    alignment: .bottom
                )
            }

            if session.slots.isEmpty {
                VStack(spacing: 12) {
                    ScuttlebuttLogoMark(color: finish.ink.opacity(0.28), height: 22)
                    Text("No effects in the rack")
                        .font(ScuttlebuttFont.label(11))
                        .foregroundColor(finish.textSecondary)
                    HStack(spacing: 8) {
                        Button {
                            session.loadPreset(.bigBandDefault)
                        } label: {
                            Text("LOAD BIG BAND CHAIN")
                                .font(ScuttlebuttFont.label(9.5))
                                .tracking(0.6)
                                .foregroundColor(finish.isDark ? Color.black : Color.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(finish.ink)
                                .cornerRadius(5)
                        }
                        .buttonStyle(.plain)

                        Button {
                            showPluginPicker = true
                        } label: {
                            Text("ADD EFFECT")
                                .font(ScuttlebuttFont.label(9.5))
                                .tracking(0.6)
                                .foregroundColor(finish.textPrimary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(finish.cardFill)
                                .cornerRadius(5)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5)
                                        .stroke(finish.ink.opacity(0.35), lineWidth: 0.9)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 7) {
                        ForEach(Array(session.slots.enumerated()), id: \.element.id) { index, slot in
                            slotCard(index: index, slot: slot, finish: finish)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func slotCard(index: Int, slot: AUSlot, finish: ScuttlebuttFinish) -> some View {
        let effectivelyBypassed = slot.isBypassed || session.masterBypass
        let isDockedSelected = (selectedBuiltInSlotID == slot.id)

        return HStack(spacing: 8) {
            Text("\(index + 1)")
                .font(ScuttlebuttFont.mono(9.5, weight: .bold))
                .foregroundColor(finish.textSecondary.opacity(0.7))
                .frame(width: 14, alignment: .trailing)

            // Power LED Toggle
            Button {
                session.toggleSlotBypass(at: index)
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(effectivelyBypassed ? finish.cardFill : finish.pilotActive.opacity(0.18))
                        .frame(width: 22, height: 22)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(effectivelyBypassed ? finish.ink.opacity(0.18) : finish.pilotActive.opacity(0.65), lineWidth: 0.9)
                        )
                    Circle()
                        .fill(effectivelyBypassed ? finish.textSecondary.opacity(0.30) : finish.pilotActive)
                        .frame(width: 7, height: 7)
                        .shadow(color: effectivelyBypassed ? .clear : finish.pilotActive.opacity(0.85), radius: 4)
                }
            }
            .buttonStyle(.plain)
            .help(slot.isBypassed ? "Enable effect" : "Bypass effect")

            // Clickable Title Area (docks Built-In DSPs into Wing; opens floating window for 3rd-party AUs)
            Button {
                if slot.isBuiltIn {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        if selectedBuiltInSlotID == slot.id {
                            selectedBuiltInSlotID = nil
                            selectedBuiltInType = nil
                        } else {
                            selectedBuiltInSlotID = slot.id
                            selectedBuiltInType = slot.builtInType
                        }
                    }
                } else {
                    session.openPluginUI(for: slot)
                }
            } label: {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(slot.name.uppercased())
                                .font(ScuttlebuttFont.label(11))
                                .tracking(0.8)
                                .foregroundColor(effectivelyBypassed ? finish.textSecondary : finish.textPrimary)
                                .lineLimit(1)
                            Text(slot.isBuiltIn ? "DSP" : "AU")
                                .font(ScuttlebuttFont.mono(7.5, weight: .bold))
                                .foregroundColor(slot.isBuiltIn ? finish.ink : finish.textSecondary)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(slot.isBuiltIn ? finish.ink.opacity(0.14) : finish.cardFill)
                                .cornerRadius(3)
                        }
                        Text(slot.subtitle)
                            .font(ScuttlebuttFont.label(8.5))
                            .foregroundColor(finish.textSecondary.opacity(0.85))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if case .builtIn(_, let processor) = slot.kind {
                        SlotActivityBadge(
                            processor: processor,
                            isActive: session.isEngineRunning && !effectivelyBypassed,
                            finish: finish
                        )
                    }

                    if slot.isBuiltIn {
                        Image(systemName: isDockedSelected ? "chevron.right.circle.fill" : "chevron.right")
                            .font(.system(size: isDockedSelected ? 12 : 9.5, weight: .semibold))
                            .foregroundColor(isDockedSelected ? finish.ink : finish.textSecondary.opacity(0.6))
                    } else {
                        Image(systemName: "macwindow")
                            .font(.system(size: 10))
                            .foregroundColor(finish.textSecondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Reorder up/down
            VStack(spacing: 1) {
                Button {
                    session.moveSlotUp(at: index)
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 8, weight: .bold))
                }
                .buttonStyle(.plain)
                .disabled(index == 0)

                Button {
                    session.moveSlotDown(at: index)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
                .buttonStyle(.plain)
                .disabled(index == session.slots.count - 1)
            }
            .foregroundColor(finish.textSecondary.opacity(0.7))

            Button {
                if selectedBuiltInSlotID == slot.id {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selectedBuiltInSlotID = nil
                        selectedBuiltInType = nil
                    }
                }
                session.removeSlot(at: index)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundColor(finish.textSecondary.opacity(0.7))
                    .frame(width: 18, height: 22)
            }
            .buttonStyle(.plain)
            .help("Remove effect")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(isDockedSelected ? finish.cardSelectedFill : finish.cardFill)
        .cornerRadius(7)
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(isDockedSelected ? finish.ink.opacity(0.78) : finish.ink.opacity(0.18), lineWidth: isDockedSelected ? 1.3 : 0.8)
        )
    }

    // MARK: - Master Hardware Faceplate (Bottom of 125B Strip)

    private func masterFaceplate(finish: ScuttlebuttFinish) -> some View {
        let showCue = session.canRouteCue && session.cueEnabled
        return VStack(spacing: 10) {
            MeterStripView(
                audioEngine: session.audioEngine,
                isRunning: session.isEngineRunning,
                showCue: showCue,
                finish: finish
            )
            .frame(height: 28)

            HStack(alignment: .center, spacing: 14) {
                if showCue {
                    ScuttlebuttKnob(
                        title: "CUE VOLUME",
                        value: $session.cueGainDB,
                        range: -60...12,
                        displayText: session.cueGainDB <= -59.9 ? "-∞ dB" : String(format: "%+.1f dB", session.cueGainDB),
                        defaultValue: 0.0,
                        diameter: 56
                    )
                    .frame(maxWidth: .infinity)

                    Rectangle()
                        .fill(finish.ink.opacity(0.20))
                        .frame(width: 1, height: 84)
                }

                // Pharaoh-Style Hero Main Volume Dial + Play/Pause & Mute Switches
                HStack(spacing: 14) {
                    ScuttlebuttKnob(
                        title: "MAIN VOLUME",
                        value: $session.masterGainDB,
                        range: -60...12,
                        displayText: session.masterGainDB <= -59.9 ? "-∞ dB" : String(format: "%+.1f dB", session.masterGainDB),
                        defaultValue: 0.0,
                        diameter: showCue ? 56 : 62
                    )

                    VStack(spacing: 6) {
                        HStack(spacing: 4) {
                            deckTransportButton(deck: .deck1, flashing: transport.flashingDeck1, finish: finish)
                            deckTransportButton(deck: .deck2, flashing: transport.flashingDeck2, finish: finish)
                        }

                        Button {
                            session.isMuted.toggle()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: session.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text(session.isMuted ? "MUTED" : "MUTE")
                                    .font(ScuttlebuttFont.label(7.5))
                                    .tracking(0.6)
                            }
                            .foregroundColor(session.isMuted ? .white : finish.textSecondary)
                            .frame(width: 64, height: 26)
                            .background(session.isMuted ? finish.danger : finish.cardFill)
                            .cornerRadius(5)
                            .overlay(
                                RoundedRectangle(cornerRadius: 5)
                                    .stroke(session.isMuted ? finish.danger : finish.ink.opacity(0.24), lineWidth: 0.9)
                            )
                        }
                        .buttonStyle(.plain)
                        .help("Mute Main output")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    // MARK: - Right Column: Docked Built-In DSP Faceplate Wing

    private func dockedWing(
        index: Int,
        slot: AUSlot,
        processor: BuiltInDSPProcessor,
        finish: ScuttlebuttFinish
    ) -> some View {
        let effectivelyBypassed = slot.isBypassed || session.masterBypass
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("SLOT \(index + 1) · BUILT-IN DSP")
                        .font(ScuttlebuttFont.label(8))
                        .tracking(1.1)
                        .foregroundColor(finish.textSecondary)
                    Text(slot.name.uppercased())
                        .font(ScuttlebuttFont.display(16))
                        .tracking(1.8)
                        .foregroundColor(finish.ink)
                }

                Spacer()

                // Inline bypass lamp
                Button {
                    session.toggleSlotBypass(at: index)
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(effectivelyBypassed ? finish.textSecondary.opacity(0.35) : finish.pilotActive)
                            .frame(width: 7, height: 7)
                            .shadow(color: effectivelyBypassed ? .clear : finish.pilotActive.opacity(0.85), radius: 4)
                        Text(effectivelyBypassed ? "BYPASSED" : "ACTIVE")
                            .font(ScuttlebuttFont.label(8.5))
                            .tracking(0.7)
                    }
                    .foregroundColor(finish.textPrimary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(finish.cardFill)
                    .cornerRadius(5)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(effectivelyBypassed ? finish.ink.opacity(0.22) : finish.pilotActive.opacity(0.6), lineWidth: 0.9)
                    )
                }
                .buttonStyle(.plain)

                // Pop Out to floating window
                Button {
                    session.openPluginUI(for: slot)
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selectedBuiltInSlotID = nil
                        selectedBuiltInType = nil
                    }
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(finish.ink)
                        .frame(width: 26, height: 24)
                        .background(finish.cardFill)
                        .cornerRadius(5)
                        .overlay(
                            RoundedRectangle(cornerRadius: 5)
                                .stroke(finish.ink.opacity(0.24), lineWidth: 0.8)
                        )
                }
                .buttonStyle(.plain)
                .help("Pop out into a separate floating window")

                // Close / Fold wing
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selectedBuiltInSlotID = nil
                        selectedBuiltInType = nil
                    }
                } label: {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(finish.ink)
                        .frame(width: 26, height: 24)
                        .background(finish.cardFill)
                        .cornerRadius(5)
                        .overlay(
                            RoundedRectangle(cornerRadius: 5)
                                .stroke(finish.ink.opacity(0.24), lineWidth: 0.8)
                        )
                }
                .buttonStyle(.plain)
                .help("Fold DSP wing back into compact strip")
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 9)

            chassisRule(finish: finish)

            Group {
                switch processor.dspType {
                case .denoiser:
                    DenoiserView(processor: processor, isDocked: true) { session.autoSaveLastSession() }
                case .dynamicEQ:
                    DynamicEQView(processor: processor, isDocked: true) { session.autoSaveLastSession() }
                case .busCompressor:
                    BusCompressorView(processor: processor, isDocked: true) { session.autoSaveLastSession() }
                case .monoUtility:
                    MonoUtilityView(processor: processor, isDocked: true) { session.autoSaveLastSession() }
                @unknown default:
                    EmptyView()
                }
            }
            .id("\(slot.id.uuidString)-\(session.presetRevision)")
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: - Helpers

    private func deckTransportButton(deck: DJDeck, flashing: Bool, finish: ScuttlebuttFinish) -> some View {
        let keyLabel = (deck == .deck1 ? transport.deck1Key : transport.deck2Key).shortLabel
        let tip = transport.mode == .midi
            ? "Deck \(deck.rawValue) Play/Pause via Virtual MIDI (\(deck.midiNoteLabel)) [⇧⌘\(deck.rawValue)]"
            : "Deck \(deck.rawValue) Play/Pause via Keystroke (\(keyLabel)) [⇧⌘\(deck.rawValue)]"

        return Button {
            transport.triggerPlayPause(deck: deck)
        } label: {
            VStack(spacing: 2) {
                Text("\(deck.rawValue)")
                    .font(ScuttlebuttFont.mono(8.5, weight: .bold))
                Image(systemName: "playpause.fill")
                    .font(.system(size: 9, weight: .bold))
            }
            .foregroundColor(flashing ? (finish.isDark ? Color.black : Color.white) : finish.ink)
            .frame(width: 30, height: 34)
            .background(flashing ? finish.pilotActive : finish.cardSelectedFill)
            .cornerRadius(5)
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(flashing ? finish.pilotActive : finish.ink.opacity(0.58), lineWidth: 1.0)
            )
            .shadow(color: flashing ? finish.pilotActive.opacity(0.65) : .clear, radius: 5)
        }
        .buttonStyle(.plain)
        .help(tip)
    }

    private func chassisRule(finish: ScuttlebuttFinish) -> some View {
        Rectangle()
            .fill(finish.ink.opacity(0.26))
            .frame(height: 1)
            .padding(.horizontal, 10)
    }

    private func channelPairPicker(channelCount: Int, offset: Binding<Int>) -> some View {
        let pairStarts = stride(from: 0, to: max(1, channelCount - 1), by: 2).map { $0 }
        return Picker("", selection: offset) {
            ForEach(pairStarts, id: \.self) { start in
                Text("Ch \(start + 1)–\(min(start + 2, channelCount))").tag(start)
            }
        }
        .labelsHidden()
        .controlSize(.small)
        .frame(width: 78)
        .onChange(of: offset.wrappedValue) { _, _ in
            session.restartEngineIfRunning()
            session.autoSaveLastSession()
        }
    }

    private func deviceLabel(_ dev: AudioDeviceInfo) -> String {
        if dev.isVirtualLoopback {
            return "\(dev.name) (Loopback)"
        }
        if dev.isScuttlebuttAudio {
            return "\(dev.name) (4ch Main/Cue)"
        }
        if dev.isAggregate {
            return "\(dev.name) (Aggregate)"
        }
        return dev.name
    }
}
