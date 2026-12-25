import Foundation
import CoreAudio

public struct AudioDeviceInfo: Identifiable, Hashable {
    public let id: AudioDeviceID
    public let uid: String
    public let name: String
    public let manufacturer: String
    public let inputChannels: Int
    public let outputChannels: Int
    public let nominalSampleRate: Double
    public let availableSampleRates: [Double]
    public let transportType: UInt32
    public let isAggregate: Bool
    public let isVirtualLoopback: Bool

    public var isInput: Bool { inputChannels > 0 }
    public var isOutput: Bool { outputChannels > 0 }
    public var isScuttlebuttAudio: Bool { !isVirtualLoopback && name.localizedCaseInsensitiveContains("Scuttlebutt") }
}

public final class CoreAudioDeviceManager: ObservableObject {
    public static let virtualLoopbackUID = "ScuttlebuttAudioFX4ch_UID"

    @Published public private(set) var devices: [AudioDeviceInfo] = []

    public var inputDevices: [AudioDeviceInfo] {
        devices.filter { $0.isInput }
    }

    public var outputDevices: [AudioDeviceInfo] {
        devices.filter { $0.isOutput }
    }

    public var isVirtualLoopbackLoaded: Bool {
        devices.contains { $0.isVirtualLoopback }
    }

    private var listenerBlock: AudioObjectPropertyListenerBlock?
    private let listenerQueue = DispatchQueue(label: "com.simpleauhost.coreaudio.devices")

    public init() {
        refresh()
        installDeviceListListener()
    }

    deinit {
        removeDeviceListListener()
    }

    public func refresh() {
        let fetched = Self.enumerateDevices()
        if Thread.isMainThread {
            self.devices = fetched
        } else {
            DispatchQueue.main.async {
                self.devices = fetched
            }
        }
    }

    public func device(withUID uid: String) -> AudioDeviceInfo? {
        devices.first { $0.uid == uid }
    }

    public static func defaultOutputDeviceUID() -> String? {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else { return nil }
        return readStringProperty(deviceID, selector: kAudioDevicePropertyDeviceUID)
    }

    public static func setNominalSampleRate(_ rate: Double, on deviceID: AudioDeviceID) -> Bool {
        var value = rate
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var settable: DarwinBoolean = false
        let queryStatus = AudioObjectIsPropertySettable(deviceID, &address, &settable)
        guard queryStatus == noErr, settable.boolValue else { return false }
        let status = AudioObjectSetPropertyData(
            deviceID,
            &address,
            0,
            nil,
            UInt32(MemoryLayout<Double>.size),
            &value
        )
        return status == noErr
    }

    public static func setBufferFrameSize(_ frames: UInt32, on deviceID: AudioDeviceID) -> Bool {
        var value = frames
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyBufferFrameSize,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var settable: DarwinBoolean = false
        let queryStatus = AudioObjectIsPropertySettable(deviceID, &address, &settable)
        guard queryStatus == noErr, settable.boolValue else { return false }
        let status = AudioObjectSetPropertyData(
            deviceID,
            &address,
            0,
            nil,
            UInt32(MemoryLayout<UInt32>.size),
            &value
        )
        return status == noErr
    }

    public static func enumerateDevices() -> [AudioDeviceInfo] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr,
              size > 0 else {
            return []
        }

        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceIDs) == noErr else {
            return []
        }

        var result: [AudioDeviceInfo] = []
        result.reserveCapacity(count)

        for id in deviceIDs {
            guard let uid = readStringProperty(id, selector: kAudioDevicePropertyDeviceUID) else { continue }
            let name = readStringProperty(id, selector: kAudioObjectPropertyName) ?? "Unknown Device"
            let manufacturer = readStringProperty(id, selector: kAudioObjectPropertyManufacturer) ?? ""
            let inChannels = readChannelCount(id, scope: kAudioObjectPropertyScopeInput)
            let outChannels = readChannelCount(id, scope: kAudioObjectPropertyScopeOutput)
            let sr = readNominalSampleRate(id) ?? 48000.0
            let rates = readAvailableSampleRates(id)
            let transport = readUInt32Property(id, selector: kAudioDevicePropertyTransportType) ?? 0
            let isAggregate = (transport == kAudioDeviceTransportTypeAggregate)
            let isLoopback = (uid == virtualLoopbackUID)

            result.append(AudioDeviceInfo(
                id: id,
                uid: uid,
                name: name,
                manufacturer: manufacturer,
                inputChannels: inChannels,
                outputChannels: outChannels,
                nominalSampleRate: sr,
                availableSampleRates: rates.isEmpty ? [sr] : rates,
                transportType: transport,
                isAggregate: isAggregate,
                isVirtualLoopback: isLoopback
            ))
        }

        return result.sorted { lhs, rhs in
            if lhs.isVirtualLoopback != rhs.isVirtualLoopback { return lhs.isVirtualLoopback }
            if lhs.isScuttlebuttAudio != rhs.isScuttlebuttAudio { return lhs.isScuttlebuttAudio }
            if lhs.isAggregate != rhs.isAggregate { return lhs.isAggregate }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private func installDeviceListListener() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.refresh()
        }
        listenerBlock = block
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            listenerQueue,
            block
        )
    }

    private func removeDeviceListListener() {
        guard let block = listenerBlock else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            listenerQueue,
            block
        )
        listenerBlock = nil
    }

    private static func readStringProperty(_ objectID: AudioObjectID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfStr: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &cfStr)
        guard status == noErr, let value = cfStr?.takeRetainedValue() else { return nil }
        return value as String
    }

    private static func readUInt32Property(_ objectID: AudioObjectID, selector: AudioObjectPropertySelector) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private static func readNominalSampleRate(_ objectID: AudioObjectID) -> Double? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Double = 0
        var size = UInt32(MemoryLayout<Double>.size)
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private static func readAvailableSampleRates(_ objectID: AudioObjectID) -> [Double] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyAvailableNominalSampleRates,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(objectID, &address, 0, nil, &size) == noErr, size > 0 else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioValueRange>.size
        var ranges = [AudioValueRange](repeating: AudioValueRange(), count: count)
        guard AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &ranges) == noErr else {
            return []
        }
        let standardRates: [Double] = [44100, 48000, 88200, 96000, 176400, 192000]
        var supported = Set<Double>()
        for range in ranges {
            if range.mMinimum == range.mMaximum {
                supported.insert(range.mMinimum)
            } else {
                for r in standardRates where r >= range.mMinimum && r <= range.mMaximum {
                    supported.insert(r)
                }
            }
        }
        return supported.sorted()
    }

    private static func readChannelCount(_ objectID: AudioObjectID, scope: AudioObjectPropertyScope) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(objectID, &address, 0, nil, &size) == noErr, size > 0 else {
            return 0
        }
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { raw.deallocate() }

        guard AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, raw) == noErr else {
            return 0
        }
        let bufferList = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return bufferList.reduce(0) { $0 + Int($1.mNumberChannels) }
    }
}
