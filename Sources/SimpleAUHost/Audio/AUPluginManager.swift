import Foundation
import AVFoundation
import AudioToolbox
import CoreAudioKit
import AppKit

public struct AUPluginDescriptor: Identifiable, Hashable, Sendable {
    public let componentType: OSType
    public let componentSubType: OSType
    public let componentManufacturer: OSType
    public let name: String
    public let manufacturerName: String
    public let versionString: String

    public var id: String {
        "\(componentType)-\(componentSubType)-\(componentManufacturer)"
    }

    public var audioComponentDescription: AudioComponentDescription {
        AudioComponentDescription(
            componentType: componentType,
            componentSubType: componentSubType,
            componentManufacturer: componentManufacturer,
            componentFlags: 0,
            componentFlagsMask: 0
        )
    }

    public static func == (lhs: AUPluginDescriptor, rhs: AUPluginDescriptor) -> Bool {
        lhs.componentType == rhs.componentType &&
        lhs.componentSubType == rhs.componentSubType &&
        lhs.componentManufacturer == rhs.componentManufacturer
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(componentType)
        hasher.combine(componentSubType)
        hasher.combine(componentManufacturer)
    }
}

public enum AUPluginError: LocalizedError {
    case instantiationFailed(String)
    case formatUnsupported(String)

    public var errorDescription: String? {
        switch self {
        case .instantiationFailed(let msg): return msg
        case .formatUnsupported(let msg): return msg
        }
    }
}

public final class AUPluginManager: ObservableObject {
    @Published public private(set) var availablePlugins: [AUPluginDescriptor] = []

    public init() {
        self.availablePlugins = Self.discoverPlugins()
    }

    public func scan() {
        let sorted = Self.discoverPlugins()
        if Thread.isMainThread {
            self.availablePlugins = sorted
        } else {
            DispatchQueue.main.async {
                self.availablePlugins = sorted
            }
        }
    }

    private static func discoverPlugins() -> [AUPluginDescriptor] {
        let manager = AVAudioUnitComponentManager.shared()
        let types: [OSType] = [kAudioUnitType_Effect, kAudioUnitType_MusicEffect]
        var seen = Set<String>()
        var found: [AUPluginDescriptor] = []

        for type in types {
            let desc = AudioComponentDescription(
                componentType: type,
                componentSubType: 0,
                componentManufacturer: 0,
                componentFlags: 0,
                componentFlagsMask: 0
            )
            let components = manager.components(matching: desc)
            for comp in components {
                let d = comp.audioComponentDescription
                let descriptor = AUPluginDescriptor(
                    componentType: d.componentType,
                    componentSubType: d.componentSubType,
                    componentManufacturer: d.componentManufacturer,
                    name: comp.name,
                    manufacturerName: comp.manufacturerName,
                    versionString: comp.versionString
                )
                if seen.insert(descriptor.id).inserted {
                    found.append(descriptor)
                }
            }
        }

        return found.sorted { lhs, rhs in
            let mfrCmp = lhs.manufacturerName.localizedCaseInsensitiveCompare(rhs.manufacturerName)
            if mfrCmp != .orderedSame { return mfrCmp == .orderedAscending }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    public func findDescriptor(type: OSType, subType: OSType, manufacturer: OSType) -> AUPluginDescriptor? {
        availablePlugins.first {
            $0.componentType == type &&
            $0.componentSubType == subType &&
            $0.componentManufacturer == manufacturer
        }
    }

    public func instantiate(
        descriptor: AUPluginDescriptor,
        sampleRate: Double,
        maxFrames: UInt32 = 4096
    ) async throws -> AUAudioUnit {
        let au = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<AUAudioUnit, Error>) in
            AUAudioUnit.instantiate(with: descriptor.audioComponentDescription, options: []) { unit, error in
                if let error = error {
                    continuation.resume(throwing: error)
                } else if let unit = unit {
                    continuation.resume(returning: unit)
                } else {
                    continuation.resume(throwing: AUPluginError.instantiationFailed("Failed to instantiate \(descriptor.name)"))
                }
            }
        }

        try Self.configure(audioUnit: au, sampleRate: sampleRate, maxFrames: maxFrames)
        return au
    }

    public static func configure(audioUnit au: AUAudioUnit, sampleRate: Double, maxFrames: UInt32 = 4096) throws {
        au.deallocateRenderResources()
        guard let stereoFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: sampleRate,
            channels: 2,
            interleaved: false
        ) else {
            throw AUPluginError.formatUnsupported("Unable to create stereo Float32 format at \(sampleRate) Hz")
        }

        for i in 0..<au.inputBusses.count {
            au.inputBusses[i].isEnabled = (i == 0)
        }
        for i in 0..<au.outputBusses.count {
            au.outputBusses[i].isEnabled = (i == 0)
        }

        if au.inputBusses.count > 0 {
            try? au.inputBusses[0].setFormat(stereoFormat)
        }
        if au.outputBusses.count > 0 {
            try au.outputBusses[0].setFormat(stereoFormat)
        }
        au.maximumFramesToRender = maxFrames
        try au.allocateRenderResources()
    }

    @MainActor
    public func loadViewController(for audioUnit: AUAudioUnit) async -> NSViewController {
        let requested: NSViewController? = await withCheckedContinuation { continuation in
            audioUnit.requestViewController { vc in
                continuation.resume(returning: vc)
            }
        }
        if let vc = requested {
            return vc
        }
        let generic = AUGenericViewController()
        generic.auAudioUnit = audioUnit
        return generic
    }
}
