import Foundation
import AppKit
import CoreMIDI
import ApplicationServices

public enum DJDeck: Int, CaseIterable, Identifiable, Sendable {
    case deck1 = 1
    case deck2 = 2

    public var id: Int { rawValue }

    public var midiNoteNumber: UInt8 {
        switch self {
        case .deck1: return 60 // C3
        case .deck2: return 61 // C#3
        }
    }

    public var midiNoteLabel: String {
        switch self {
        case .deck1: return "C3"
        case .deck2: return "C#3"
        }
    }
}

public enum DJTransportMode: String, CaseIterable, Identifiable, Sendable {
    case midi
    case keystroke

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .midi: return "MIDI"
        case .keystroke: return "KEY"
        }
    }

    public var fullName: String {
        switch self {
        case .midi: return "Virtual MIDI"
        case .keystroke: return "Keystroke"
        }
    }
}

public enum DJTransportKey: String, CaseIterable, Identifiable, Sendable {
    case z
    case space
    case n
    case enter

    public var id: String { rawValue }

    public var keyCode: CGKeyCode {
        switch self {
        case .z: return 6      // Rekordbox Performance Mode Deck 1
        case .space: return 49 // Rekordbox Export Mode
        case .n: return 45     // Rekordbox Performance Mode Deck 2
        case .enter: return 36
        }
    }

    public var label: String {
        switch self {
        case .z: return "Z (Deck 1)"
        case .space: return "Space (Export)"
        case .n: return "N (Deck 2)"
        case .enter: return "Return"
        }
    }

    public var shortLabel: String {
        switch self {
        case .z: return "Z"
        case .space: return "Space"
        case .n: return "N"
        case .enter: return "↩"
        }
    }
}

/// Non-MainActor holder so CoreMIDI endpoints are disposed safely from `deinit`.
private final class MIDIEndpointHolder {
    var client: MIDIClientRef = 0
    var source: MIDIEndpointRef = 0

    deinit {
        if source != 0 {
            MIDIEndpointDispose(source)
        }
        if client != 0 {
            MIDIClientDispose(client)
        }
    }
}

@MainActor
public final class DJTransportController: ObservableObject {
    private static let modeKey = "ScuttlebuttFX.transportMode"
    private static let deck1KeyStorage = "ScuttlebuttFX.transportDeck1Key"
    private static let deck2KeyStorage = "ScuttlebuttFX.transportDeck2Key"

    public let midiPortName = "Scuttlebutt FX MIDI"

    @Published public var mode: DJTransportMode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: Self.modeKey)
            lastFeedbackMessage = nil
        }
    }

    @Published public var deck1Key: DJTransportKey {
        didSet {
            UserDefaults.standard.set(deck1Key.rawValue, forKey: Self.deck1KeyStorage)
            lastFeedbackMessage = nil
        }
    }

    @Published public var deck2Key: DJTransportKey {
        didSet {
            UserDefaults.standard.set(deck2Key.rawValue, forKey: Self.deck2KeyStorage)
            lastFeedbackMessage = nil
        }
    }

    @Published public private(set) var isMIDIPortReady: Bool = false
    @Published public private(set) var flashingDeck1: Bool = false
    @Published public private(set) var flashingDeck2: Bool = false
    @Published public private(set) var accessibilityGranted: Bool
    @Published public var lastFeedbackMessage: String? = nil

    private let holder = MIDIEndpointHolder()

    public init() {
        if let raw = UserDefaults.standard.string(forKey: Self.modeKey),
           let savedMode = DJTransportMode(rawValue: raw) {
            self.mode = savedMode
        } else {
            self.mode = .midi
        }

        if let raw1 = UserDefaults.standard.string(forKey: Self.deck1KeyStorage),
           let saved1 = DJTransportKey(rawValue: raw1) {
            self.deck1Key = saved1
        } else {
            self.deck1Key = .z
        }

        if let raw2 = UserDefaults.standard.string(forKey: Self.deck2KeyStorage),
           let saved2 = DJTransportKey(rawValue: raw2) {
            self.deck2Key = saved2
        } else {
            self.deck2Key = .n
        }

        self.accessibilityGranted = AXIsProcessTrusted()
        setupVirtualMIDISource()
    }

    private func setupVirtualMIDISource() {
        let cStatus = MIDIClientCreateWithBlock("Scuttlebutt FX" as CFString, &holder.client, nil)
        guard cStatus == noErr else {
            isMIDIPortReady = false
            return
        }
        let sStatus = MIDISourceCreate(holder.client, midiPortName as CFString, &holder.source)
        isMIDIPortReady = (sStatus == noErr && holder.source != 0)
    }

    public func refreshAccessibilityStatus() {
        accessibilityGranted = AXIsProcessTrusted()
    }

    public func requestAccessibilityPermission() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        refreshAccessibilityStatus()
    }

    public func detectRunningDJApp() -> NSRunningApplication? {
        let priority = ["rekordbox", "serato", "traktor", "djay", "virtualdj"]
        let running = NSWorkspace.shared.runningApplications
        for token in priority {
            if let match = running.first(where: { app in
                let name = (app.localizedName ?? "").lowercased()
                let bid = (app.bundleIdentifier ?? "").lowercased()
                return name.contains(token) || bid.contains(token)
            }) {
                return match
            }
        }
        return nil
    }

    public var detectedDJAppName: String? {
        detectRunningDJApp()?.localizedName
    }

    public func triggerPlayPause(deck: DJDeck = .deck1) {
        lastFeedbackMessage = nil
        switch deck {
        case .deck1:
            flashingDeck1 = true
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 180_000_000)
                self?.flashingDeck1 = false
            }
        case .deck2:
            flashingDeck2 = true
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 180_000_000)
                self?.flashingDeck2 = false
            }
        }

        switch mode {
        case .midi:
            sendMIDIPlayPause(deck: deck)
        case .keystroke:
            sendKeystrokePlayPause(deck: deck)
        }
    }

    public func sendMIDIPlayPause(deck: DJDeck = .deck1) {
        guard isMIDIPortReady, holder.source != 0 else {
            lastFeedbackMessage = "Virtual MIDI port '\(midiPortName)' is unavailable."
            return
        }

        let note = deck.midiNoteNumber
        sendMIDIBytes([0x90, note, 127])

        let source = holder.source
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 60_000_000)
            var packetList = MIDIPacketList()
            let noteOff: [UInt8] = [0x80, note, 0]
            let cur = MIDIPacketListInit(&packetList)
            noteOff.withUnsafeBufferPointer { ptr in
                if let base = ptr.baseAddress {
                    _ = MIDIPacketListAdd(&packetList, MemoryLayout<MIDIPacketList>.size, cur, 0, ptr.count, base)
                }
            }
            MIDIReceived(source, &packetList)
        }
    }

    private func sendMIDIBytes(_ bytes: [UInt8]) {
        var packetList = MIDIPacketList()
        let cur = MIDIPacketListInit(&packetList)
        bytes.withUnsafeBufferPointer { ptr in
            if let base = ptr.baseAddress {
                _ = MIDIPacketListAdd(&packetList, MemoryLayout<MIDIPacketList>.size, cur, 0, ptr.count, base)
            }
        }
        MIDIReceived(holder.source, &packetList)
    }

    private func sendKeystrokePlayPause(deck: DJDeck) {
        refreshAccessibilityStatus()
        guard accessibilityGranted else {
            requestAccessibilityPermission()
            lastFeedbackMessage = "Enable Accessibility for Scuttlebutt FX in System Settings to send keystrokes."
            return
        }

        guard let djApp = detectRunningDJApp() else {
            lastFeedbackMessage = "No running DJ app found (Rekordbox, Serato, Traktor, djay, VirtualDJ)."
            return
        }

        let previousApp = NSWorkspace.shared.frontmostApplication
        let wasSelfFrontmost = (previousApp?.processIdentifier == ProcessInfo.processInfo.processIdentifier)
        let keyCode = (deck == .deck1 ? deck1Key : deck2Key).keyCode

        Task { @MainActor in
            if djApp.processIdentifier != previousApp?.processIdentifier {
                djApp.activate()
                try? await Task.sleep(nanoseconds: 55_000_000)
            }

            if let down = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true) {
                down.flags = []
                down.post(tap: .cghidEventTap)
            }
            try? await Task.sleep(nanoseconds: 25_000_000)
            if let up = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: false) {
                up.flags = []
                up.post(tap: .cghidEventTap)
            }

            if wasSelfFrontmost {
                try? await Task.sleep(nanoseconds: 45_000_000)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }
}
