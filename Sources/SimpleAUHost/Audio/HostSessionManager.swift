import Foundation
import AVFoundation
import AudioToolbox
import AppKit
import Combine
import UniformTypeIdentifiers
import CAudioCore

public enum SlotKind {
    case audioUnit(descriptor: AUPluginDescriptor, audioUnit: AUAudioUnit)
    case builtIn(type: BuiltInDSPType, processor: BuiltInDSPProcessor)
}

public struct AUSlot: Identifiable {
    public let id: UUID
    public let kind: SlotKind
    public var isBypassed: Bool

    public init(id: UUID = UUID(), descriptor: AUPluginDescriptor, audioUnit: AUAudioUnit, isBypassed: Bool = false) {
        self.id = id
        self.kind = .audioUnit(descriptor: descriptor, audioUnit: audioUnit)
        self.isBypassed = isBypassed
    }

    public init(id: UUID = UUID(), builtInType: BuiltInDSPType, processor: BuiltInDSPProcessor, isBypassed: Bool = false) {
        self.id = id
        self.kind = .builtIn(type: builtInType, processor: processor)
        self.isBypassed = isBypassed
    }

    public var isBuiltIn: Bool {
        if case .builtIn = kind { return true }
        return false
    }

    public var builtInType: BuiltInDSPType? {
        if case .builtIn(let type, _) = kind { return type }
        return nil
    }

    public var name: String {
        switch kind {
        case .audioUnit(let descriptor, _): return descriptor.name
        case .builtIn(_, let processor): return processor.displayName
        }
    }

    public var subtitle: String {
        switch kind {
        case .audioUnit(let descriptor, _): return descriptor.manufacturerName
        case .builtIn: return "Built-In DSP"
        }
    }

    public var latencySeconds: Double {
        switch kind {
        case .audioUnit(_, let au): return au.latency
        case .builtIn: return 0.0
        }
    }

    public var engineEntry: Any {
        switch kind {
        case .audioUnit(_, let au): return au
        case .builtIn(_, let processor): return processor
        }
    }

    public func releaseAudioResources() {
        if case .audioUnit(_, let au) = kind {
            au.deallocateRenderResources()
        }
    }
}

public struct HostSessionDocument: Codable, Equatable {
    public struct SavedSlot: Codable, Equatable {
        public var componentType: UInt32
        public var componentSubType: UInt32
        public var componentManufacturer: UInt32
        public var isBypassed: Bool
        public var fullStateBase64: String?
        public var builtInType: String?
        public var builtInParams: [String: Double]?

        public init(
            componentType: UInt32 = 0,
            componentSubType: UInt32 = 0,
            componentManufacturer: UInt32 = 0,
            isBypassed: Bool,
            fullStateBase64: String? = nil,
            builtInType: String? = nil,
            builtInParams: [String: Double]? = nil
        ) {
            self.componentType = componentType
            self.componentSubType = componentSubType
            self.componentManufacturer = componentManufacturer
            self.isBypassed = isBypassed
            self.fullStateBase64 = fullStateBase64
            self.builtInType = builtInType
            self.builtInParams = builtInParams
        }
    }

    public var inputDeviceUID: String
    public var outputDeviceUID: String
    public var inputChannelOffset: Int
    public var outputChannelOffset: Int
    public var sampleRate: Double
    public var bufferSize: Int
    public var masterGainDB: Double
    public var masterBypass: Bool
    public var cueEnabled: Bool?
    public var cueInputChannelOffset: Int?
    public var cueOutputChannelOffset: Int?
    public var cueGainDB: Double?
    public var syncCueLatency: Bool?
    public var slots: [SavedSlot]

    public init(
        inputDeviceUID: String = "",
        outputDeviceUID: String = "",
        inputChannelOffset: Int = 0,
        outputChannelOffset: Int = 0,
        sampleRate: Double = 48000,
        bufferSize: Int = 256,
        masterGainDB: Double = 0,
        masterBypass: Bool = false,
        cueEnabled: Bool? = true,
        cueInputChannelOffset: Int? = 2,
        cueOutputChannelOffset: Int? = 2,
        cueGainDB: Double? = 0,
        syncCueLatency: Bool? = false,
        slots: [SavedSlot] = []
    ) {
        self.inputDeviceUID = inputDeviceUID
        self.outputDeviceUID = outputDeviceUID
        self.inputChannelOffset = inputChannelOffset
        self.outputChannelOffset = outputChannelOffset
        self.sampleRate = sampleRate
        self.bufferSize = bufferSize
        self.masterGainDB = masterGainDB
        self.masterBypass = masterBypass
        self.cueEnabled = cueEnabled
        self.cueInputChannelOffset = cueInputChannelOffset
        self.cueOutputChannelOffset = cueOutputChannelOffset
        self.cueGainDB = cueGainDB
        self.syncCueLatency = syncCueLatency
        self.slots = slots
    }

    public static func encodeFullState(_ fullState: [String: Any]?) -> String? {
        guard let fullState = fullState,
              let data = try? PropertyListSerialization.data(fromPropertyList: fullState, format: .binary, options: 0) else {
            return nil
        }
        return data.base64EncodedString()
    }

    public static func decodeFullState(_ base64: String?) -> [String: Any]? {
        guard let base64 = base64,
              let data = Data(base64Encoded: base64),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = plist as? [String: Any] else {
            return nil
        }
        return dict
    }
}

public enum ScuttlebuttEraPreset: String, CaseIterable, Identifiable, Sendable {
    case bigBandDefault
    case shellac1930s
    case hifiBrass1960s
    case transparentClean

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .bigBandDefault: return "Big Band Default"
        case .shellac1930s: return "1930s Shellac (78 RPM)"
        case .hifiBrass1960s: return "1960s Hi-Fi Brass"
        case .transparentClean: return "Transparent / Clean"
        }
    }

    public var shortLabel: String {
        switch self {
        case .bigBandDefault: return "Big Band"
        case .shellac1930s: return "1930s 78"
        case .hifiBrass1960s: return "1960s Hi-Fi"
        case .transparentClean: return "Clean"
        }
    }

    public var subtitle: String {
        switch self {
        case .bigBandDefault: return "Balanced 1930s–60s swing baseline"
        case .shellac1930s: return "Deeper crackle/hiss cleanup + warm low-mid"
        case .hifiBrass1960s: return "Light denoise + stronger 3 kHz trumpet tamer"
        case .transparentClean: return "Minimal touch for modern remasters"
        }
    }
}

@MainActor
public final class HostSessionManager: ObservableObject {
    public let deviceManager = CoreAudioDeviceManager()
    public let pluginManager = AUPluginManager()
    public lazy var windowManager = PluginWindowManager(pluginManager: pluginManager)
    public let audioEngine = AUHostAudioEngine()
    public let transport = DJTransportController()

    @Published public var isEngineRunning: Bool = false
    @Published public var statusMessage: String?

    @Published public var inputDeviceUID: String = ""
    @Published public var outputDeviceUID: String = ""
    @Published public var inputChannelOffset: Int = 0
    @Published public var outputChannelOffset: Int = 0
    @Published public var sampleRate: Double = 48000
    @Published public var bufferSize: Int = 256

    @Published public var slots: [AUSlot] = []
    @Published public var activePreset: ScuttlebuttEraPreset? = nil
    @Published public var presetRevision: Int = 0
    @Published public var masterBypass: Bool = false {
        didSet {
            audioEngine.masterBypass = masterBypass
            autoSaveLastSession()
        }
    }
    @Published public var masterGainDB: Double = 0.0 {
        didSet { audioEngine.masterGainLinear = Self.dbToLinear(masterGainDB) }
    }
    @Published public var isMuted: Bool = false {
        didSet { audioEngine.isMuted = isMuted }
    }

    @Published public var cueEnabled: Bool = true {
        didSet {
            audioEngine.cueEnabled = cueEnabled && canRouteCue
            autoSaveLastSession()
        }
    }
    @Published public var cueInputChannelOffset: Int = 2 {
        didSet {
            audioEngine.cueInputChannelOffset = UInt32(max(0, cueInputChannelOffset))
            restartEngineIfRunning()
            autoSaveLastSession()
        }
    }
    @Published public var cueOutputChannelOffset: Int = 2 {
        didSet {
            audioEngine.cueOutputChannelOffset = UInt32(max(0, cueOutputChannelOffset))
            restartEngineIfRunning()
            autoSaveLastSession()
        }
    }
    @Published public var cueGainDB: Double = 0.0 {
        didSet { audioEngine.cueGainLinear = Self.dbToLinear(cueGainDB) }
    }
    @Published public var isCueMuted: Bool = false {
        didSet { audioEngine.isCueMuted = isCueMuted }
    }
    @Published public var syncCueLatency: Bool = false {
        didSet {
            audioEngine.syncCueLatency = syncCueLatency
            autoSaveLastSession()
        }
    }

    @Published public var totalLatencyMs: Double = 0.0
    @Published public var isDriverInstalledOnDisk: Bool = VirtualDriverInstaller.isInstalledOnDisk
    @Published public var isDriverLoaded: Bool = false

    private var cancellables = Set<AnyCancellable>()
    private var isRestoringSession = false
    private let sessionURLOverride: URL?

    public var selectedInputDevice: AudioDeviceInfo? {
        deviceManager.device(withUID: inputDeviceUID)
    }

    public var selectedOutputDevice: AudioDeviceInfo? {
        deviceManager.device(withUID: outputDeviceUID)
    }

    public var hasFeedbackLoopWarning: Bool {
        !inputDeviceUID.isEmpty &&
        inputDeviceUID == outputDeviceUID &&
        inputChannelOffset == outputChannelOffset
    }

    public var canRouteCue: Bool {
        (selectedInputDevice?.inputChannels ?? 0) >= 4 &&
        (selectedOutputDevice?.outputChannels ?? 0) >= 4
    }

    public var availableSampleRates: [Double] {
        let standard: [Double] = [44100, 48000, 88200, 96000, 176400, 192000]
        if let inDev = selectedInputDevice, let outDev = selectedOutputDevice {
            let intersection = Set(inDev.availableSampleRates).intersection(outDev.availableSampleRates)
            if !intersection.isEmpty { return intersection.sorted() }
        }
        return standard
    }

    public init(autoStart: Bool = true, sessionURL: URL? = nil) {
        self.sessionURLOverride = sessionURL
        deviceManager.$devices
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.syncDriverStatus()
            }
            .store(in: &cancellables)

        isRestoringSession = true
        applySmartDefaultDevices()
        syncDriverStatus()
        restoreLastSessionIfPresent(autoStart: autoStart)
    }

    public func syncDriverStatus() {
        isDriverInstalledOnDisk = VirtualDriverInstaller.isInstalledOnDisk
        isDriverLoaded = deviceManager.isVirtualLoopbackLoaded
    }

    public func applySmartDefaultDevices() {
        let wasRestoring = isRestoringSession
        isRestoringSession = true
        defer { isRestoringSession = wasRestoring }

        let inputs = deviceManager.inputDevices
        let outputs = deviceManager.outputDevices

        if let loopback = inputs.first(where: { $0.isVirtualLoopback }) {
            inputDeviceUID = loopback.uid
            sampleRate = loopback.nominalSampleRate
        } else if let firstIn = inputs.first {
            inputDeviceUID = firstIn.uid
            sampleRate = firstIn.nominalSampleRate
        }

        if let scuttlebutt = outputs.first(where: { $0.isScuttlebuttAudio && !$0.isVirtualLoopback }) {
            outputDeviceUID = scuttlebutt.uid
            if scuttlebutt.outputChannels >= 4 {
                outputChannelOffset = 0
                cueOutputChannelOffset = 2
            }
        } else if let defaultOutUID = CoreAudioDeviceManager.defaultOutputDeviceUID(),
                  let defaultOut = outputs.first(where: { $0.uid == defaultOutUID && !$0.isVirtualLoopback }) {
            outputDeviceUID = defaultOut.uid
        } else if let physicalOut = outputs.first(where: { !$0.isVirtualLoopback }) {
            outputDeviceUID = physicalOut.uid
        } else if let firstOut = outputs.first {
            outputDeviceUID = firstOut.uid
        }
    }

    public func refreshDevices() {
        deviceManager.refresh()
        syncDriverStatus()
    }

    public func toggleEngine() {
        if isEngineRunning {
            stopEngine()
        } else {
            Task { await startEngine() }
        }
    }

    public func startEngine() async {
        statusMessage = nil

        let granted = await requestAudioPermissionIfNeeded()
        if !granted {
            statusMessage = "Microphone permission is required to read audio input."
            return
        }

        guard let inDev = selectedInputDevice else {
            statusMessage = "Please select a valid input device."
            return
        }
        guard let outDev = selectedOutputDevice else {
            statusMessage = "Please select a valid output device."
            return
        }

        // Clamp channel offsets
        if inputChannelOffset + 1 >= inDev.inputChannels {
            inputChannelOffset = max(0, inDev.inputChannels - 2)
        }
        if outputChannelOffset + 1 >= outDev.outputChannels {
            outputChannelOffset = max(0, outDev.outputChannels - 2)
        }

        _ = CoreAudioDeviceManager.setNominalSampleRate(sampleRate, on: inDev.id)
        if outDev.id != inDev.id {
            _ = CoreAudioDeviceManager.setNominalSampleRate(sampleRate, on: outDev.id)
        }

        audioEngine.inputDeviceID = inDev.id
        audioEngine.outputDeviceID = outDev.id
        audioEngine.inputChannelOffset = UInt32(max(0, inputChannelOffset))
        audioEngine.outputChannelOffset = UInt32(max(0, outputChannelOffset))
        audioEngine.sampleRate = sampleRate
        audioEngine.bufferFrameSize = UInt32(bufferSize)
        audioEngine.masterBypass = masterBypass
        audioEngine.masterGainLinear = Self.dbToLinear(masterGainDB)
        audioEngine.isMuted = isMuted

        audioEngine.cueEnabled = cueEnabled && canRouteCue
        audioEngine.cueInputChannelOffset = UInt32(max(0, cueInputChannelOffset))
        audioEngine.cueOutputChannelOffset = UInt32(max(0, cueOutputChannelOffset))
        audioEngine.cueGainLinear = Self.dbToLinear(cueGainDB)
        audioEngine.isCueMuted = isCueMuted
        audioEngine.syncCueLatency = syncCueLatency

        syncRenderBlocksToEngine()
        updateTotalLatency()

        do {
            try audioEngine.start()
            isEngineRunning = true
            updateTotalLatency()
        } catch {
            isEngineRunning = false
            statusMessage = error.localizedDescription
        }
    }

    public func stopEngine() {
        audioEngine.stop()
        isEngineRunning = false
    }

    public func restartEngineIfRunning() {
        guard isEngineRunning else { return }
        stopEngine()
        Task { await startEngine() }
    }

    public func updateSampleRate(_ newRate: Double) {
        guard newRate != sampleRate else { return }
        let wasRunning = isEngineRunning
        stopEngine()
        sampleRate = newRate

        // Re-allocate all slots for the new sample rate
        audioEngine.updateChain(withEntries: [], bypassFlags: [])
        for slot in slots {
            switch slot.kind {
            case .audioUnit(let descriptor, let au):
                do {
                    try AUPluginManager.configure(audioUnit: au, sampleRate: newRate)
                } catch {
                    statusMessage = "Failed to reconfigure \(descriptor.name): \(error.localizedDescription)"
                }
            case .builtIn(_, let processor):
                processor.setSampleRate(newRate)
            }
        }
        syncRenderBlocksToEngine()
        updateTotalLatency()
        autoSaveLastSession()

        if wasRunning {
            Task { await startEngine() }
        }
    }

    public func addBuiltIn(_ type: BuiltInDSPType, openUI: Bool = true) {
        guard slots.count < Int(kAUHostMaxSlots) else {
            statusMessage = "Maximum of \(kAUHostMaxSlots) effects slots reached."
            return
        }
        let processor = BuiltInDSPProcessor(type: type, sampleRate: sampleRate)
        let slot = AUSlot(builtInType: type, processor: processor, isBypassed: false)
        slots.append(slot)
        syncRenderBlocksToEngine()
        updateTotalLatency()
        autoSaveLastSession()
        if openUI {
            openPluginUI(for: slot)
        }
    }

    /// Applies the tuned 1930s–1960s Big Band / Swing Jazz baseline preset
    /// (gentle shellac/tape denoise, dynamic brass bite control, transparent
    /// Peak+RMS glue, and Mono (L+R) output summing with 130 Hz bass mono).
    nonisolated public static func applyBigBandJazzDefaults(to processor: BuiltInDSPProcessor) {
        applyPreset(.bigBandDefault, to: processor)
    }

    nonisolated public static func applyPreset(_ preset: ScuttlebuttEraPreset, to processor: BuiltInDSPProcessor) {
        switch (preset, processor.dspType) {
        // MARK: Big Band Default
        case (.bigBandDefault, .denoiser):
            processor.denoiserThresholdDB = -40.0
            processor.denoiserRangeDB = -11.0
            processor.denoiserAttackMs = 3.5
            processor.denoiserReleaseMs = 160.0
            processor.denoiserHPFHz = 30.0
            processor.denoiserLPFHz = 17000.0
            processor.setDenoiserBandTrimDB(-6.0, atBand: 0)
            processor.setDenoiserBandTrimDB(-4.0, atBand: 1)
            processor.setDenoiserBandTrimDB(0.0, atBand: 2)
            processor.setDenoiserBandTrimDB(4.0, atBand: 3)
            processor.setDenoiserBandTrimDB(6.0, atBand: 4)

        case (.bigBandDefault, .dynamicEQ):
            processor.eqHPFEnabled = true
            processor.eqHPFHz = 35.0
            processor.eqLPFEnabled = false
            processor.eqLPFHz = 16500.0

            processor.setEQBand(0, enabled: true)
            processor.setEQBand(0, filterType: 1)
            processor.setEQBand(0, freqHz: 90.0)
            processor.setEQBand(0, gainDB: 1.5)
            processor.setEQBand(0, q: 0.70)
            processor.setEQBand(0, dynEnabled: true)
            processor.setEQBand(0, dynAuto: false)
            processor.setEQBand(0, dynAutoOffsetDB: -6.0)
            processor.setEQBand(0, dynThresholdDB: -16.0)
            processor.setEQBand(0, dynRatio: 2.5)
            processor.setEQBand(0, dynAttackMs: 20.0)
            processor.setEQBand(0, dynReleaseMs: 160.0)

            processor.setEQBand(1, enabled: true)
            processor.setEQBand(1, filterType: 0)
            processor.setEQBand(1, freqHz: 300.0)
            processor.setEQBand(1, gainDB: -0.5)
            processor.setEQBand(1, q: 1.20)
            processor.setEQBand(1, dynEnabled: true)
            processor.setEQBand(1, dynAuto: false)
            processor.setEQBand(1, dynAutoOffsetDB: -6.0)
            processor.setEQBand(1, dynThresholdDB: -18.0)
            processor.setEQBand(1, dynRatio: 2.2)
            processor.setEQBand(1, dynAttackMs: 15.0)
            processor.setEQBand(1, dynReleaseMs: 140.0)

            processor.setEQBand(2, enabled: true)
            processor.setEQBand(2, filterType: 0)
            processor.setEQBand(2, freqHz: 3400.0)
            processor.setEQBand(2, gainDB: 0.0)
            processor.setEQBand(2, q: 1.25)
            processor.setEQBand(2, dynEnabled: true)
            processor.setEQBand(2, dynAuto: true)
            processor.setEQBand(2, dynAutoOffsetDB: -6.0)
            processor.setEQBand(2, dynThresholdDB: -20.0)
            processor.setEQBand(2, dynRatio: 4.0)
            processor.setEQBand(2, dynAttackMs: 4.0)
            processor.setEQBand(2, dynReleaseMs: 90.0)

            processor.setEQBand(3, enabled: true)
            processor.setEQBand(3, filterType: 2)
            processor.setEQBand(3, freqHz: 8100.0)
            processor.setEQBand(3, gainDB: -3.8)
            processor.setEQBand(3, q: 0.77)
            processor.setEQBand(3, dynEnabled: true)
            processor.setEQBand(3, dynAuto: false)
            processor.setEQBand(3, dynAutoOffsetDB: -8.0)
            processor.setEQBand(3, dynThresholdDB: -24.5)
            processor.setEQBand(3, dynRatio: 3.0)
            processor.setEQBand(3, dynAttackMs: 3.0)
            processor.setEQBand(3, dynReleaseMs: 80.0)

        case (.bigBandDefault, .busCompressor):
            processor.compThresholdDB = -16.0
            processor.compRatio = 2.2
            processor.compKneeDB = 6.0
            processor.compCrestDB = 7.5
            processor.compSidechainHPFHz = 110.0
            processor.compAttackMs = 18.0
            processor.compPeakReleaseMs = 70.0
            processor.compRMSReleaseMs = 320.0
            processor.compStereoLink = 0.85
            processor.compMakeupDB = 1.5
            processor.compDryWet = 0.90

        case (.bigBandDefault, .monoUtility):
            processor.monoMode = .monoSum
            processor.monoWidth = 0.55
            processor.monoBassMonoEnabled = true
            processor.monoBassMonoFreqHz = 130.0
            processor.monoGainTrimDB = -3.0
            processor.monoOutputGainDB = 0.0

        // MARK: 1930s Shellac (78 RPM)
        case (.shellac1930s, .denoiser):
            processor.denoiserThresholdDB = -34.0
            processor.denoiserRangeDB = -16.0
            processor.denoiserAttackMs = 2.5
            processor.denoiserReleaseMs = 150.0
            processor.denoiserHPFHz = 45.0
            processor.denoiserLPFHz = 12500.0
            processor.setDenoiserBandTrimDB(-6.0, atBand: 0)
            processor.setDenoiserBandTrimDB(-4.0, atBand: 1)
            processor.setDenoiserBandTrimDB(1.0, atBand: 2)
            processor.setDenoiserBandTrimDB(6.0, atBand: 3)
            processor.setDenoiserBandTrimDB(9.0, atBand: 4)

        case (.shellac1930s, .dynamicEQ):
            processor.eqHPFEnabled = true
            processor.eqHPFHz = 45.0
            processor.eqLPFEnabled = true
            processor.eqLPFHz = 13000.0

            processor.setEQBand(0, enabled: true)
            processor.setEQBand(0, filterType: 1)
            processor.setEQBand(0, freqHz: 110.0)
            processor.setEQBand(0, gainDB: 2.0)
            processor.setEQBand(0, q: 0.70)
            processor.setEQBand(0, dynEnabled: true)
            processor.setEQBand(0, dynAuto: false)
            processor.setEQBand(0, dynAutoOffsetDB: -6.0)
            processor.setEQBand(0, dynThresholdDB: -17.0)
            processor.setEQBand(0, dynRatio: 2.2)
            processor.setEQBand(0, dynAttackMs: 20.0)
            processor.setEQBand(0, dynReleaseMs: 160.0)

            processor.setEQBand(1, enabled: true)
            processor.setEQBand(1, filterType: 0)
            processor.setEQBand(1, freqHz: 360.0)
            processor.setEQBand(1, gainDB: -1.0)
            processor.setEQBand(1, q: 1.30)
            processor.setEQBand(1, dynEnabled: true)
            processor.setEQBand(1, dynAuto: false)
            processor.setEQBand(1, dynAutoOffsetDB: -6.0)
            processor.setEQBand(1, dynThresholdDB: -19.0)
            processor.setEQBand(1, dynRatio: 2.4)
            processor.setEQBand(1, dynAttackMs: 15.0)
            processor.setEQBand(1, dynReleaseMs: 140.0)

            processor.setEQBand(2, enabled: true)
            processor.setEQBand(2, filterType: 0)
            processor.setEQBand(2, freqHz: 3300.0)
            processor.setEQBand(2, gainDB: 0.0)
            processor.setEQBand(2, q: 1.30)
            processor.setEQBand(2, dynEnabled: true)
            processor.setEQBand(2, dynAuto: true)
            processor.setEQBand(2, dynAutoOffsetDB: -6.5)
            processor.setEQBand(2, dynThresholdDB: -19.0)
            processor.setEQBand(2, dynRatio: 3.5)
            processor.setEQBand(2, dynAttackMs: 5.0)
            processor.setEQBand(2, dynReleaseMs: 95.0)

            processor.setEQBand(3, enabled: true)
            processor.setEQBand(3, filterType: 2)
            processor.setEQBand(3, freqHz: 6500.0)
            processor.setEQBand(3, gainDB: -4.0)
            processor.setEQBand(3, q: 0.75)
            processor.setEQBand(3, dynEnabled: true)
            processor.setEQBand(3, dynAuto: false)
            processor.setEQBand(3, dynAutoOffsetDB: -8.0)
            processor.setEQBand(3, dynThresholdDB: -25.0)
            processor.setEQBand(3, dynRatio: 3.5)
            processor.setEQBand(3, dynAttackMs: 3.0)
            processor.setEQBand(3, dynReleaseMs: 75.0)

        case (.shellac1930s, .busCompressor):
            processor.compThresholdDB = -17.0
            processor.compRatio = 1.8
            processor.compKneeDB = 7.0
            processor.compCrestDB = 8.0
            processor.compSidechainHPFHz = 120.0
            processor.compAttackMs = 22.0
            processor.compPeakReleaseMs = 80.0
            processor.compRMSReleaseMs = 340.0
            processor.compStereoLink = 0.90
            processor.compMakeupDB = 1.0
            processor.compDryWet = 0.85

        case (.shellac1930s, .monoUtility):
            processor.monoMode = .monoSum
            processor.monoWidth = 0.45
            processor.monoBassMonoEnabled = true
            processor.monoBassMonoFreqHz = 140.0
            processor.monoGainTrimDB = -3.0
            processor.monoOutputGainDB = 0.0

        // MARK: 1960s Hi-Fi Brass
        case (.hifiBrass1960s, .denoiser):
            processor.denoiserThresholdDB = -48.0
            processor.denoiserRangeDB = -6.0
            processor.denoiserAttackMs = 4.0
            processor.denoiserReleaseMs = 170.0
            processor.denoiserHPFHz = 30.0
            processor.denoiserLPFHz = 18500.0
            processor.setDenoiserBandTrimDB(-6.0, atBand: 0)
            processor.setDenoiserBandTrimDB(-4.0, atBand: 1)
            processor.setDenoiserBandTrimDB(0.0, atBand: 2)
            processor.setDenoiserBandTrimDB(2.0, atBand: 3)
            processor.setDenoiserBandTrimDB(4.0, atBand: 4)

        case (.hifiBrass1960s, .dynamicEQ):
            processor.eqHPFEnabled = true
            processor.eqHPFHz = 30.0
            processor.eqLPFEnabled = false
            processor.eqLPFHz = 18500.0

            processor.setEQBand(0, enabled: true)
            processor.setEQBand(0, filterType: 1)
            processor.setEQBand(0, freqHz: 85.0)
            processor.setEQBand(0, gainDB: 1.0)
            processor.setEQBand(0, q: 0.70)
            processor.setEQBand(0, dynEnabled: true)
            processor.setEQBand(0, dynAuto: false)
            processor.setEQBand(0, dynAutoOffsetDB: -6.0)
            processor.setEQBand(0, dynThresholdDB: -15.0)
            processor.setEQBand(0, dynRatio: 2.2)
            processor.setEQBand(0, dynAttackMs: 22.0)
            processor.setEQBand(0, dynReleaseMs: 160.0)

            processor.setEQBand(1, enabled: true)
            processor.setEQBand(1, filterType: 0)
            processor.setEQBand(1, freqHz: 320.0)
            processor.setEQBand(1, gainDB: -0.5)
            processor.setEQBand(1, q: 1.20)
            processor.setEQBand(1, dynEnabled: true)
            processor.setEQBand(1, dynAuto: false)
            processor.setEQBand(1, dynAutoOffsetDB: -6.0)
            processor.setEQBand(1, dynThresholdDB: -17.0)
            processor.setEQBand(1, dynRatio: 2.0)
            processor.setEQBand(1, dynAttackMs: 15.0)
            processor.setEQBand(1, dynReleaseMs: 140.0)

            processor.setEQBand(2, enabled: true)
            processor.setEQBand(2, filterType: 0)
            processor.setEQBand(2, freqHz: 3500.0)
            processor.setEQBand(2, gainDB: 0.0)
            processor.setEQBand(2, q: 1.25)
            processor.setEQBand(2, dynEnabled: true)
            processor.setEQBand(2, dynAuto: true)
            processor.setEQBand(2, dynAutoOffsetDB: -7.5)
            processor.setEQBand(2, dynThresholdDB: -21.0)
            processor.setEQBand(2, dynRatio: 4.5)
            processor.setEQBand(2, dynAttackMs: 3.0)
            processor.setEQBand(2, dynReleaseMs: 85.0)

            processor.setEQBand(3, enabled: true)
            processor.setEQBand(3, filterType: 2)
            processor.setEQBand(3, freqHz: 8200.0)
            processor.setEQBand(3, gainDB: -2.5)
            processor.setEQBand(3, q: 0.75)
            processor.setEQBand(3, dynEnabled: true)
            processor.setEQBand(3, dynAuto: false)
            processor.setEQBand(3, dynAutoOffsetDB: -8.0)
            processor.setEQBand(3, dynThresholdDB: -23.0)
            processor.setEQBand(3, dynRatio: 2.8)
            processor.setEQBand(3, dynAttackMs: 4.0)
            processor.setEQBand(3, dynReleaseMs: 80.0)

        case (.hifiBrass1960s, .busCompressor):
            processor.compThresholdDB = -15.0
            processor.compRatio = 2.4
            processor.compKneeDB = 5.0
            processor.compCrestDB = 7.0
            processor.compSidechainHPFHz = 105.0
            processor.compAttackMs = 16.0
            processor.compPeakReleaseMs = 65.0
            processor.compRMSReleaseMs = 300.0
            processor.compStereoLink = 0.85
            processor.compMakeupDB = 1.5
            processor.compDryWet = 0.92

        case (.hifiBrass1960s, .monoUtility):
            processor.monoMode = .monoSum
            processor.monoWidth = 0.60
            processor.monoBassMonoEnabled = true
            processor.monoBassMonoFreqHz = 125.0
            processor.monoGainTrimDB = -3.0
            processor.monoOutputGainDB = 0.0

        // MARK: Transparent / Clean
        case (.transparentClean, .denoiser):
            processor.denoiserThresholdDB = -54.0
            processor.denoiserRangeDB = -4.0
            processor.denoiserAttackMs = 5.0
            processor.denoiserReleaseMs = 180.0
            processor.denoiserHPFHz = 25.0
            processor.denoiserLPFHz = 19500.0
            processor.setDenoiserBandTrimDB(0.0, atBand: 0)
            processor.setDenoiserBandTrimDB(0.0, atBand: 1)
            processor.setDenoiserBandTrimDB(0.0, atBand: 2)
            processor.setDenoiserBandTrimDB(0.0, atBand: 3)
            processor.setDenoiserBandTrimDB(0.0, atBand: 4)

        case (.transparentClean, .dynamicEQ):
            processor.eqHPFEnabled = true
            processor.eqHPFHz = 25.0
            processor.eqLPFEnabled = false
            processor.eqLPFHz = 20000.0

            processor.setEQBand(0, enabled: true)
            processor.setEQBand(0, filterType: 1)
            processor.setEQBand(0, freqHz: 80.0)
            processor.setEQBand(0, gainDB: 0.0)
            processor.setEQBand(0, q: 0.70)
            processor.setEQBand(0, dynEnabled: false)
            processor.setEQBand(0, dynAuto: false)
            processor.setEQBand(0, dynAutoOffsetDB: -6.0)

            processor.setEQBand(1, enabled: true)
            processor.setEQBand(1, filterType: 0)
            processor.setEQBand(1, freqHz: 320.0)
            processor.setEQBand(1, gainDB: 0.0)
            processor.setEQBand(1, q: 1.00)
            processor.setEQBand(1, dynEnabled: false)
            processor.setEQBand(1, dynAuto: false)
            processor.setEQBand(1, dynAutoOffsetDB: -6.0)

            processor.setEQBand(2, enabled: true)
            processor.setEQBand(2, filterType: 0)
            processor.setEQBand(2, freqHz: 3400.0)
            processor.setEQBand(2, gainDB: 0.0)
            processor.setEQBand(2, q: 1.25)
            processor.setEQBand(2, dynEnabled: true)
            processor.setEQBand(2, dynAuto: true)
            processor.setEQBand(2, dynAutoOffsetDB: -3.0)
            processor.setEQBand(2, dynThresholdDB: -16.0)
            processor.setEQBand(2, dynRatio: 2.5)
            processor.setEQBand(2, dynAttackMs: 6.0)
            processor.setEQBand(2, dynReleaseMs: 95.0)

            processor.setEQBand(3, enabled: true)
            processor.setEQBand(3, filterType: 2)
            processor.setEQBand(3, freqHz: 8500.0)
            processor.setEQBand(3, gainDB: 0.0)
            processor.setEQBand(3, q: 0.70)
            processor.setEQBand(3, dynEnabled: true)
            processor.setEQBand(3, dynAuto: false)
            processor.setEQBand(3, dynAutoOffsetDB: -6.0)
            processor.setEQBand(3, dynThresholdDB: -16.0)
            processor.setEQBand(3, dynRatio: 2.0)
            processor.setEQBand(3, dynAttackMs: 5.0)
            processor.setEQBand(3, dynReleaseMs: 90.0)

        case (.transparentClean, .busCompressor):
            processor.compThresholdDB = -14.0
            processor.compRatio = 1.5
            processor.compKneeDB = 6.0
            processor.compCrestDB = 8.0
            processor.compSidechainHPFHz = 100.0
            processor.compAttackMs = 25.0
            processor.compPeakReleaseMs = 90.0
            processor.compRMSReleaseMs = 350.0
            processor.compStereoLink = 0.85
            processor.compMakeupDB = 0.5
            processor.compDryWet = 0.75

        case (.transparentClean, .monoUtility):
            processor.monoMode = .monoSum
            processor.monoWidth = 1.0
            processor.monoBassMonoEnabled = true
            processor.monoBassMonoFreqHz = 110.0
            processor.monoGainTrimDB = -3.0
            processor.monoOutputGainDB = 0.0

        @unknown default:
            break
        }
    }

    public func loadPreset(_ preset: ScuttlebuttEraPreset) {
        let required: [BuiltInDSPType] = [.denoiser, .dynamicEQ, .busCompressor, .monoUtility]
        let hasAllFour = required.allSatisfy { type in
            slots.contains { $0.builtInType == type }
        }

        if hasAllFour {
            for idx in slots.indices {
                if case .builtIn(_, let processor) = slots[idx].kind {
                    Self.applyPreset(preset, to: processor)
                    slots[idx].isBypassed = false
                    audioEngine.setSlotBypassed(false, at: UInt(idx))
                }
            }
            masterBypass = false
            activePreset = preset
            presetRevision += 1
            updateTotalLatency()
            autoSaveLastSession()
            return
        }

        let oldSlots = slots
        windowManager.closeAll()

        var newSlots: [AUSlot] = []
        for type in required {
            let processor = BuiltInDSPProcessor(type: type, sampleRate: sampleRate)
            Self.applyPreset(preset, to: processor)
            newSlots.append(AUSlot(builtInType: type, processor: processor, isBypassed: false))
        }

        slots = newSlots
        syncRenderBlocksToEngine()
        for old in oldSlots {
            old.releaseAudioResources()
        }
        masterBypass = false
        activePreset = preset
        presetRevision += 1
        updateTotalLatency()
        autoSaveLastSession()
    }

    public func loadDefaultBuiltInChain() {
        loadPreset(.bigBandDefault)
    }

    public func addPlugin(_ descriptor: AUPluginDescriptor, openUI: Bool = true) {
        guard slots.count < Int(kAUHostMaxSlots) else {
            statusMessage = "Maximum of \(kAUHostMaxSlots) effects slots reached."
            return
        }
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            do {
                let au = try await self.pluginManager.instantiate(descriptor: descriptor, sampleRate: self.sampleRate)
                let slot = AUSlot(descriptor: descriptor, audioUnit: au, isBypassed: false)
                self.slots.append(slot)
                self.syncRenderBlocksToEngine()
                self.updateTotalLatency()
                self.autoSaveLastSession()
                if openUI {
                    self.windowManager.openWindow(for: slot.id, title: descriptor.name, audioUnit: au)
                }
            } catch {
                self.statusMessage = "Could not load \(descriptor.name): \(error.localizedDescription)"
            }
        }
    }

    public func removeSlot(at index: Int) {
        guard slots.indices.contains(index) else { return }
        let removed = slots.remove(at: index)
        windowManager.closeWindow(for: removed.id)
        syncRenderBlocksToEngine()
        removed.releaseAudioResources()
        updateTotalLatency()
        autoSaveLastSession()
    }

    public func toggleSlotBypass(at index: Int) {
        guard slots.indices.contains(index) else { return }
        slots[index].isBypassed.toggle()
        audioEngine.setSlotBypassed(slots[index].isBypassed, at: UInt(index))
        autoSaveLastSession()
    }

    public func moveSlots(from source: IndexSet, to destination: Int) {
        slots.move(fromOffsets: source, toOffset: destination)
        syncRenderBlocksToEngine()
        autoSaveLastSession()
    }

    public func moveSlotUp(at index: Int) {
        guard index > 0, index < slots.count else { return }
        slots.swapAt(index, index - 1)
        syncRenderBlocksToEngine()
        autoSaveLastSession()
    }

    public func moveSlotDown(at index: Int) {
        guard index >= 0, index + 1 < slots.count else { return }
        slots.swapAt(index, index + 1)
        syncRenderBlocksToEngine()
        autoSaveLastSession()
    }

    public func openPluginUI(for slot: AUSlot) {
        switch slot.kind {
        case .audioUnit(let descriptor, let au):
            windowManager.openWindow(for: slot.id, title: descriptor.name, audioUnit: au)
        case .builtIn(_, let processor):
            windowManager.openBuiltInWindow(for: slot.id, processor: processor) { [weak self] in
                self?.autoSaveLastSession()
            }
        }
    }

    public func resetToDefaultSession() {
        masterGainDB = 0.0
        isMuted = false
        masterBypass = false
        cueGainDB = 0.0
        isCueMuted = false
        loadDefaultBuiltInChain()
    }

    public func clearSession() {
        stopEngine()
        windowManager.closeAll()
        audioEngine.updateChain(withEntries: [], bypassFlags: [])
        for slot in slots {
            slot.releaseAudioResources()
        }
        slots.removeAll()
        masterBypass = false
        masterGainDB = 0.0
        isMuted = false
        updateTotalLatency()
        autoSaveLastSession()
    }

    public func installVirtualDriver() {
        statusMessage = nil
        do {
            try VirtualDriverInstaller.installDriver()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.refreshDevices()
            }
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    public func uninstallVirtualDriver() {
        statusMessage = nil
        do {
            try VirtualDriverInstaller.uninstallDriver()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.refreshDevices()
            }
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    // MARK: - Session Persistence

    public func buildSessionDocument() -> HostSessionDocument {
        let savedSlots = slots.map { slot -> HostSessionDocument.SavedSlot in
            switch slot.kind {
            case .audioUnit(let descriptor, let au):
                return HostSessionDocument.SavedSlot(
                    componentType: descriptor.componentType,
                    componentSubType: descriptor.componentSubType,
                    componentManufacturer: descriptor.componentManufacturer,
                    isBypassed: slot.isBypassed,
                    fullStateBase64: HostSessionDocument.encodeFullState(au.fullState)
                )
            case .builtIn(_, let processor):
                let exported = processor.exportParameters().mapValues { $0.doubleValue }
                return HostSessionDocument.SavedSlot(
                    isBypassed: slot.isBypassed,
                    builtInType: processor.typeKey,
                    builtInParams: exported
                )
            }
        }
        return HostSessionDocument(
            inputDeviceUID: inputDeviceUID,
            outputDeviceUID: outputDeviceUID,
            inputChannelOffset: inputChannelOffset,
            outputChannelOffset: outputChannelOffset,
            sampleRate: sampleRate,
            bufferSize: bufferSize,
            masterGainDB: masterGainDB,
            masterBypass: masterBypass,
            cueEnabled: cueEnabled,
            cueInputChannelOffset: cueInputChannelOffset,
            cueOutputChannelOffset: cueOutputChannelOffset,
            cueGainDB: cueGainDB,
            syncCueLatency: syncCueLatency,
            slots: savedSlots
        )
    }

    private func applySessionSettings(_ doc: HostSessionDocument, preserveMasterBypass: Bool) {
        stopEngine()
        windowManager.closeAll()
        audioEngine.updateChain(withEntries: [], bypassFlags: [])
        for slot in slots {
            slot.releaseAudioResources()
        }
        slots.removeAll()

        if !doc.inputDeviceUID.isEmpty && deviceManager.device(withUID: doc.inputDeviceUID) != nil {
            inputDeviceUID = doc.inputDeviceUID
        }
        if !doc.outputDeviceUID.isEmpty && deviceManager.device(withUID: doc.outputDeviceUID) != nil {
            outputDeviceUID = doc.outputDeviceUID
        }
        inputChannelOffset = max(0, doc.inputChannelOffset)
        outputChannelOffset = max(0, doc.outputChannelOffset)
        sampleRate = doc.sampleRate > 0 ? doc.sampleRate : 48000
        bufferSize = doc.bufferSize > 0 ? doc.bufferSize : 256
        masterGainDB = doc.masterGainDB
        masterBypass = preserveMasterBypass ? doc.masterBypass : false
        cueEnabled = doc.cueEnabled ?? true
        cueInputChannelOffset = max(0, doc.cueInputChannelOffset ?? 2)
        cueOutputChannelOffset = max(0, doc.cueOutputChannelOffset ?? 2)
        cueGainDB = doc.cueGainDB ?? 0.0
        syncCueLatency = doc.syncCueLatency ?? false
        activePreset = nil
    }

    private func restoreBuiltInSlot(_ saved: HostSessionDocument.SavedSlot) -> Bool {
        guard let builtInKey = saved.builtInType,
              let processor = BuiltInDSPProcessor(typeKey: builtInKey, sampleRate: sampleRate) else {
            return false
        }
        if let params = saved.builtInParams {
            let nsParams = params.mapValues { NSNumber(value: $0) }
            processor.importParameters(nsParams)
        }
        slots.append(AUSlot(builtInType: processor.dspType, processor: processor, isBypassed: saved.isBypassed))
        return true
    }

    public func applySessionDocument(_ doc: HostSessionDocument, preserveMasterBypass: Bool = true) async {
        isRestoringSession = true
        defer { isRestoringSession = false }

        applySessionSettings(doc, preserveMasterBypass: preserveMasterBypass)

        for saved in doc.slots {
            if restoreBuiltInSlot(saved) {
                continue
            }

            guard let desc = pluginManager.findDescriptor(
                type: saved.componentType,
                subType: saved.componentSubType,
                manufacturer: saved.componentManufacturer
            ) else {
                statusMessage = "Missing Audio Unit during session restore."
                continue
            }
            do {
                let au = try await pluginManager.instantiate(descriptor: desc, sampleRate: sampleRate)
                if let state = HostSessionDocument.decodeFullState(saved.fullStateBase64) {
                    au.fullState = state
                }
                slots.append(AUSlot(descriptor: desc, audioUnit: au, isBypassed: saved.isBypassed))
            } catch {
                statusMessage = "Failed to restore \(desc.name): \(error.localizedDescription)"
            }
        }
        syncRenderBlocksToEngine()
        updateTotalLatency()
    }

    public func saveSessionWithPanel() {
        let panel = NSSavePanel()
        panel.title = "Save Scuttlebutt FX Session"
        panel.nameFieldStringValue = "session.sbfx.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(buildSessionDocument())
            try data.write(to: url, options: .atomic)
        } catch {
            statusMessage = "Failed to save session: \(error.localizedDescription)"
        }
    }

    public func openSessionWithPanel() {
        let panel = NSOpenPanel()
        panel.title = "Open Scuttlebutt FX Session"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let doc = try JSONDecoder().decode(HostSessionDocument.self, from: data)
            let wasRunning = isEngineRunning
            Task {
                await applySessionDocument(doc)
                if wasRunning {
                    await autoStartIfSafe()
                }
            }
        } catch {
            statusMessage = "Failed to load session: \(error.localizedDescription)"
        }
    }

    public func autoSaveLastSession() {
        guard !isRestoringSession else { return }
        let url = sessionURLOverride ?? Self.lastSessionURL()
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            let data = try encoder.encode(buildSessionDocument())
            try data.write(to: url, options: .atomic)
        } catch {
            // Non-fatal auto-save failure
        }
    }

    private func autoStartIfSafe() async {
        guard !isEngineRunning else { return }
        guard selectedInputDevice != nil, selectedOutputDevice != nil else { return }
        guard !hasFeedbackLoopWarning else {
            statusMessage = "Auto-start paused: input and output share the same device and channels."
            return
        }
        await startEngine()
    }

    private func restoreLastSessionIfPresent(autoStart: Bool) {
        let targetURL: URL
        if let override = sessionURLOverride {
            targetURL = override
        } else {
            let newURL = Self.lastSessionURL()
            let prevURL = Self.previousLastSessionURL()
            let legacyURL = Self.legacyLastSessionURL()
            if FileManager.default.fileExists(atPath: newURL.path) {
                targetURL = newURL
            } else if FileManager.default.fileExists(atPath: prevURL.path) {
                targetURL = prevURL
            } else {
                targetURL = legacyURL
            }
        }
        if FileManager.default.fileExists(atPath: targetURL.path),
           let data = try? Data(contentsOf: targetURL),
           let doc = try? JSONDecoder().decode(HostSessionDocument.self, from: data) {
            isRestoringSession = true
            applySessionSettings(doc, preserveMasterBypass: false)
            isRestoringSession = false
        } else {
            isRestoringSession = false
        }

        // Always start every launch with the Big Band Default preset active
        // while keeping saved audio device & Cue routing settings.
        loadDefaultBuiltInChain()
        if autoStart {
            Task { await autoStartIfSafe() }
        }
    }

    private static func lastSessionURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("Scuttlebutt FX", isDirectory: true)
            .appendingPathComponent("last-session.sbfx.json")
    }

    private static func previousLastSessionURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("Scuttlebutt Audio FX", isDirectory: true)
            .appendingPathComponent("last-session.sbfx.json")
    }

    private static func legacyLastSessionURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("SimpleAUHost", isDirectory: true)
            .appendingPathComponent("last-session.auhost.json")
    }

    // MARK: - Private Helpers

    private func syncRenderBlocksToEngine() {
        let entries: [Any] = slots.map { $0.engineEntry }
        let flags: [NSNumber] = slots.map { NSNumber(value: $0.isBypassed) }
        audioEngine.updateChain(withEntries: entries, bypassFlags: flags)
    }

    private func updateTotalLatency() {
        let totalSec = slots.reduce(0.0) { $0 + ($1.isBypassed ? 0.0 : $1.latencySeconds) }
        totalLatencyMs = totalSec * 1000.0
        let delaySamples = UInt32(max(0, min(Double(kAUHostMaxCueDelaySamples), round(totalSec * sampleRate))))
        audioEngine.cueDelaySamples = delaySamples
    }

    private func requestAudioPermissionIfNeeded() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    public static func dbToLinear(_ db: Double) -> Float {
        if db <= -60.0 { return 0.0 }
        return Float(pow(10.0, db / 20.0))
    }

    nonisolated public static func linearToDB(_ linear: Float) -> Float {
        guard linear > 0.00001 else { return -60.0 }
        return max(-60.0, min(6.0, 20.0 * log10f(linear)))
    }
}
