import Testing
import AudioToolbox
import AVFoundation
@testable import SimpleAUHost
import CAudioCore

@Suite("Scuttlebutt FX Verification Suite")
struct SimpleAUHostTests {

    @Test("CoreAudio device enumeration returns valid devices")
    func testCoreAudioDeviceEnumeration() {
        let devices = CoreAudioDeviceManager.enumerateDevices()
        #expect(!devices.isEmpty)
        for dev in devices {
            #expect(!dev.uid.isEmpty)
            #expect(!dev.name.isEmpty)
        }
    }

    @Test("AUPluginManager discovers built-in Apple AU effects")
    func testAUPluginDiscoveryFindsBuiltInAppleEffects() {
        let manager = AUPluginManager()
        #expect(!manager.availablePlugins.isEmpty)

        let appleEffects = manager.availablePlugins.filter {
            $0.componentManufacturer == kAudioUnitManufacturer_Apple
        }
        #expect(!appleEffects.isEmpty)
    }

    @Test("Offline AUHostAudioEngine processes real Apple AU, bypasses, meters, and mutes")
    func testOfflineAudioEngineWithRealAppleAU() async throws {
        let manager = AUPluginManager()
        let desc = manager.availablePlugins.first {
            $0.componentManufacturer == kAudioUnitManufacturer_Apple &&
            $0.componentSubType == kAudioUnitSubType_Delay
        } ?? manager.availablePlugins.first {
            $0.componentManufacturer == kAudioUnitManufacturer_Apple &&
            $0.componentSubType == kAudioUnitSubType_NBandEQ
        } ?? manager.availablePlugins.first {
            $0.componentManufacturer == kAudioUnitManufacturer_Apple
        }

        let descriptor = try #require(desc)
        let au = try await manager.instantiate(descriptor: descriptor, sampleRate: 48000.0, maxFrames: 4096)
        defer { au.deallocateRenderResources() }
        #expect(au.inputBusses[0].isEnabled)
        #expect(au.outputBusses[0].isEnabled)

        let engine = AUHostAudioEngine()
        engine.masterBypass = false
        engine.masterGainLinear = 1.0
        engine.isMuted = false
        engine.updateChain(with: [au], bypassFlags: [false])

        let frames: Int = 512
        var inL = [Float](repeating: 0, count: frames)
        var inR = [Float](repeating: 0, count: frames)
        var outL = [Float](repeating: 0, count: frames)
        var outR = [Float](repeating: 0, count: frames)

        for i in 0..<frames {
            let phase = 2.0 * Double.pi * 440.0 * Double(i) / 48000.0
            inL[i] = Float(0.5 * sin(phase))
            inR[i] = Float(0.5 * cos(phase))
        }

        // 1. Active AU processing
        let status = engine.processStereoBuffer(inL: inL, inR: inR, outL: &outL, outR: &outR, frameCount: UInt32(frames))
        #expect(status == noErr)
        let peakOut = outL.map { abs($0) }.max() ?? 0
        #expect(peakOut > 0.01)

        // Verify atomic peak meters captured signal
        var pInL: Float = 0, pInR: Float = 0, pOutL: Float = 0, pOutR: Float = 0
        engine.readAndResetPeaks(inL: &pInL, inR: &pInR, outL: &pOutL, outR: &pOutR)
        #expect(pInL > 0.4)
        #expect(pOutL > 0.01)

        // Peaks reset to zero after read
        engine.readAndResetPeaks(inL: &pInL, inR: &pInR, outL: &pOutL, outR: &pOutR)
        #expect(pInL == 0)
        #expect(pOutL == 0)

        // 2. Slot bypass yields bit-exact pass-through
        engine.setSlotBypassed(true, at: 0)
        let bypassStatus = engine.processStereoBuffer(inL: inL, inR: inR, outL: &outL, outR: &outR, frameCount: UInt32(frames))
        #expect(bypassStatus == noErr)
        for i in 0..<frames {
            #expect(outL[i] == inL[i])
            #expect(outR[i] == inR[i])
        }

        // 3. Mute yields silence
        engine.isMuted = true
        let muteStatus = engine.processStereoBuffer(inL: inL, inR: inR, outL: &outL, outR: &outR, frameCount: UInt32(frames))
        #expect(muteStatus == noErr)
        for i in 0..<frames {
            #expect(outL[i] == 0)
            #expect(outR[i] == 0)
        }
    }

    @Test("HostSessionDocument JSON and AU fullState binary plist round-trip")
    func testSessionDocumentJSONRoundTripWithFullState() throws {
        let sampleState: [String: Any] = [
            "presetName": "TestPreset",
            "gain": 3.5,
            "enabled": true
        ]
        let encodedState = HostSessionDocument.encodeFullState(sampleState)
        #expect(encodedState != nil)

        let doc = HostSessionDocument(
            inputDeviceUID: "ScuttlebuttAudioFX4ch_UID",
            outputDeviceUID: "BuiltInSpeakerDevice",
            inputChannelOffset: 2,
            outputChannelOffset: 0,
            sampleRate: 48000,
            bufferSize: 256,
            masterGainDB: -3.0,
            masterBypass: false,
            slots: [
                .init(
                    componentType: kAudioUnitType_Effect,
                    componentSubType: kAudioUnitSubType_NBandEQ,
                    componentManufacturer: kAudioUnitManufacturer_Apple,
                    isBypassed: true,
                    fullStateBase64: encodedState
                )
            ]
        )

        let data = try JSONEncoder().encode(doc)
        let decoded = try JSONDecoder().decode(HostSessionDocument.self, from: data)
        #expect(decoded == doc)

        let restoredState = HostSessionDocument.decodeFullState(decoded.slots[0].fullStateBase64)
        #expect(restoredState?["presetName"] as? String == "TestPreset")
        #expect(restoredState?["gain"] as? Double == 3.5)
        #expect(restoredState?["enabled"] as? Bool == true)
    }

    @Test("4ch routing processes Main through AU FX while keeping Cue bit-exact clean and supporting Sync Delay")
    func testFourChannelMainFXAndCleanCuePassThrough() async throws {
        let manager = AUPluginManager()
        let desc = manager.availablePlugins.first {
            $0.componentManufacturer == kAudioUnitManufacturer_Apple &&
            $0.componentSubType == kAudioUnitSubType_Delay
        } ?? manager.availablePlugins.first {
            $0.componentManufacturer == kAudioUnitManufacturer_Apple &&
            $0.componentSubType == kAudioUnitSubType_NBandEQ
        } ?? manager.availablePlugins.first {
            $0.componentManufacturer == kAudioUnitManufacturer_Apple
        }

        let descriptor = try #require(desc)
        let au = try await manager.instantiate(descriptor: descriptor, sampleRate: 48000.0, maxFrames: 4096)
        defer { au.deallocateRenderResources() }
        #expect(au.inputBusses[0].isEnabled)
        #expect(au.outputBusses[0].isEnabled)

        let engine = AUHostAudioEngine()
        engine.masterBypass = false
        engine.masterGainLinear = 1.0
        engine.isMuted = true // Mute Main to prove Cue is completely independent
        engine.cueEnabled = true
        engine.cueGainLinear = 1.0
        engine.isCueMuted = false
        engine.syncCueLatency = false
        engine.cueDelaySamples = 0
        engine.updateChain(with: [au], bypassFlags: [false])

        let frames = 256
        var inMainL = [Float](repeating: 0, count: frames)
        var inMainR = [Float](repeating: 0, count: frames)
        var inCueL = [Float](repeating: 0, count: frames)
        var inCueR = [Float](repeating: 0, count: frames)
        var outMainL = [Float](repeating: 0, count: frames)
        var outMainR = [Float](repeating: 0, count: frames)
        var outCueL = [Float](repeating: 0, count: frames)
        var outCueR = [Float](repeating: 0, count: frames)

        for i in 0..<frames {
            inMainL[i] = Float(0.5 * sin(2.0 * Double.pi * 440.0 * Double(i) / 48000.0))
            inMainR[i] = Float(0.5 * cos(2.0 * Double.pi * 440.0 * Double(i) / 48000.0))
            inCueL[i]  = Float(0.4 * sin(2.0 * Double.pi * 880.0 * Double(i) / 48000.0))
            inCueR[i]  = Float(0.4 * cos(2.0 * Double.pi * 880.0 * Double(i) / 48000.0))
        }

        // 1. Clean Cue passes bit-exact even while Main is muted and running AU FX
        let st1 = engine.processFourChannel(
            inMainL: inMainL, inMainR: inMainR,
            inCueL: inCueL, inCueR: inCueR,
            outMainL: &outMainL, outMainR: &outMainR,
            outCueL: &outCueL, outCueR: &outCueR,
            frameCount: UInt32(frames)
        )
        #expect(st1 == noErr)
        for i in 0..<frames {
            #expect(outMainL[i] == 0)
            #expect(outMainR[i] == 0)
            #expect(outCueL[i] == inCueL[i])
            #expect(outCueR[i] == inCueR[i])
        }

        // Cue peak meters independently track and reset
        var cuePeakL: Float = 0, cuePeakR: Float = 0
        engine.readAndResetCuePeaksL(&cuePeakL, r: &cuePeakR)
        #expect(cuePeakL > 0.35)
        #expect(cuePeakR > 0.35)
        engine.readAndResetCuePeaksL(&cuePeakL, r: &cuePeakR)
        #expect(cuePeakL == 0)
        #expect(cuePeakR == 0)

        // 2. Unmute Main -> Main produces non-zero AU-processed output
        engine.isMuted = false
        let st2 = engine.processFourChannel(
            inMainL: inMainL, inMainR: inMainR,
            inCueL: inCueL, inCueR: inCueR,
            outMainL: &outMainL, outMainR: &outMainR,
            outCueL: &outCueL, outCueR: &outCueR,
            frameCount: UInt32(frames)
        )
        #expect(st2 == noErr)
        #expect((outMainL.map { abs($0) }.max() ?? 0) > 0.01)

        // 3. Sync Delay shifts Cue by exact sample count (64 samples)
        let delayEngine = AUHostAudioEngine()
        delayEngine.cueEnabled = true
        delayEngine.cueGainLinear = 1.0
        delayEngine.isCueMuted = false
        delayEngine.syncCueLatency = true
        delayEngine.cueDelaySamples = 64

        let st3 = delayEngine.processFourChannel(
            inMainL: inMainL, inMainR: inMainR,
            inCueL: inCueL, inCueR: inCueR,
            outMainL: &outMainL, outMainR: &outMainR,
            outCueL: &outCueL, outCueR: &outCueR,
            frameCount: UInt32(frames)
        )
        #expect(st3 == noErr)
        for i in 0..<64 {
            #expect(outCueL[i] == 0)
            #expect(outCueR[i] == 0)
        }
        for i in 64..<frames {
            #expect(outCueL[i] == inCueL[i - 64])
            #expect(outCueR[i] == inCueR[i - 64])
        }
    }

    // MARK: - Built-In DSP Tests

    private func rms(_ buf: [Float], start: Int = 0) -> Double {
        let slice = buf[start...]
        let sumSq = slice.reduce(0.0) { $0 + Double($1 * $1) }
        return sqrt(sumSq / Double(slice.count))
    }

    private func linearToDB(_ v: Double) -> Double {
        guard v > 1e-9 else { return -180.0 }
        return 20.0 * log10(v)
    }

    @Test("Built-In Denoiser 5-band LR4+AP2 crossover sums flat and attenuates quiet noise")
    func testBuiltInDenoiserCrossoverFlatAndAttenuation() {
        let sr = 48000.0
        let frames = 4096

        for freq in [100.0, 1000.0, 10000.0] {
            let dn = BuiltInDSPProcessor(type: .denoiser, sampleRate: sr)
            dn.denoiserThresholdDB = -60.0 // Wide open so no attenuation occurs
            dn.denoiserRangeDB = 0.0
            var bufL = (0..<frames).map { Float(0.5 * sin(2.0 * Double.pi * freq * Double($0) / sr)) }
            var bufR = bufL
            let inRMS = rms(bufL, start: 2048)
            BuiltInDSPProcessStereo(dn, &bufL, &bufR, UInt32(frames))
            let outRMS = rms(bufL, start: 2048)
            let diffDB = linearToDB(outRMS / inRMS)
            #expect(abs(diffDB) < 0.25, "Expected flat sum at \(freq) Hz, got \(diffDB) dB")
        }

        // Downward expansion: quiet -50 dBFS attenuated, loud -6 dBFS passed
        let dn = BuiltInDSPProcessor(type: .denoiser, sampleRate: sr)
        dn.denoiserThresholdDB = -30.0
        dn.denoiserRangeDB = -18.0
        dn.denoiserAttackMs = 1.0
        dn.denoiserReleaseMs = 20.0

        let quietAmp = Float(pow(10.0, -50.0 / 20.0))
        var qL = (0..<8192).map { quietAmp * Float(sin(2.0 * Double.pi * 1000.0 * Double($0) / sr)) }
        var qR = qL
        let qIn = rms(qL, start: 4096)
        BuiltInDSPProcessStereo(dn, &qL, &qR, 8192)
        let qOut = rms(qL, start: 4096)
        #expect(linearToDB(qOut / qIn) < -6.0)

        dn.reset()
        let loudAmp = Float(pow(10.0, -6.0 / 20.0))
        var lL = (0..<8192).map { loudAmp * Float(sin(2.0 * Double.pi * 1000.0 * Double($0) / sr)) }
        var lR = lL
        let lIn = rms(lL, start: 4096)
        BuiltInDSPProcessStereo(dn, &lL, &lR, 8192)
        let lOut = rms(lL, start: 4096)
        #expect(abs(linearToDB(lOut / lIn)) < 0.5)
    }

    @Test("Built-In Dynamic EQ boosts statically and compresses dynamically above threshold")
    func testBuiltInDynamicEQStaticAndDynamic() {
        let sr = 48000.0
        let frames = 4096
        let eq = BuiltInDSPProcessor(type: .dynamicEQ, sampleRate: sr)
        for b in 0..<4 { eq.setEQBand(UInt(b), enabled: false) }

        eq.setEQBand(2, enabled: true)
        eq.setEQBand(2, filterType: 0) // Bell
        eq.setEQBand(2, freqHz: 1000.0)
        eq.setEQBand(2, q: 1.0)
        eq.setEQBand(2, gainDB: 6.0)

        let predictedDB = Double(eq.eqMagnitudeDB(atFrequency: 1000.0, includeDynamic: false))
        #expect(abs(predictedDB - 6.0) < 0.1)

        var bufL = (0..<frames).map { Float(0.2 * sin(2.0 * Double.pi * 1000.0 * Double($0) / sr)) }
        var bufR = bufL
        let inRMS = rms(bufL, start: 2048)
        BuiltInDSPProcessStereo(eq, &bufL, &bufR, UInt32(frames))
        let outRMS = rms(bufL, start: 2048)
        let actualDB = linearToDB(outRMS / inRMS)
        #expect(abs(actualDB - 6.0) < 0.5)

        // Dynamic compression check: static 0 dB, dyn enabled at -24 dB, ratio 4:1
        eq.reset()
        eq.setEQBand(2, gainDB: 0.0)
        eq.setEQBand(2, dynEnabled: true)
        eq.setEQBand(2, dynThresholdDB: -24.0)
        eq.setEQBand(2, dynRatio: 4.0)
        eq.setEQBand(2, dynAttackMs: 1.0)
        eq.setEQBand(2, dynReleaseMs: 50.0)

        let quietAmp = Float(pow(10.0, -36.0 / 20.0))
        var qL = (0..<4096).map { quietAmp * Float(sin(2.0 * Double.pi * 1000.0 * Double($0) / sr)) }
        var qR = qL
        let qIn = rms(qL, start: 2048)
        BuiltInDSPProcessStereo(eq, &qL, &qR, 4096)
        #expect(abs(linearToDB(rms(qL, start: 2048) / qIn)) < 0.5)

        eq.reset()
        let loudAmp = Float(pow(10.0, -3.0 / 20.0))
        var lL = (0..<8192).map { loudAmp * Float(sin(2.0 * Double.pi * 1000.0 * Double($0) / sr)) }
        var lR = lL
        let lIn = rms(lL, start: 4096)
        BuiltInDSPProcessStereo(eq, &lL, &lR, 8192)
        #expect(linearToDB(rms(lL, start: 4096) / lIn) < -3.0)
    }

    @Test("Built-In Bus Compressor reduces loud signal and Sidechain HPF spares sub bass")
    func testBuiltInBusCompressorPeakRMSAndSidechainHPF() {
        let sr = 48000.0
        let frames = 8192
        let comp = BuiltInDSPProcessor(type: .busCompressor, sampleRate: sr)
        comp.compThresholdDB = -20.0
        comp.compRatio = 4.0
        comp.compKneeDB = 0.0
        comp.compAttackMs = 1.0
        comp.compPeakReleaseMs = 50.0
        comp.compRMSReleaseMs = 150.0
        comp.compCrestDB = 6.0
        comp.compSidechainHPFHz = 200.0
        comp.compMakeupDB = 0.0
        comp.compDryWet = 1.0

        // 1 kHz loud tone -> heavy GR
        var hiL = (0..<frames).map { Float(0.7 * sin(2.0 * Double.pi * 1000.0 * Double($0) / sr)) }
        var hiR = hiL
        let hiIn = rms(hiL, start: 4096)
        BuiltInDSPProcessStereo(comp, &hiL, &hiR, UInt32(frames))
        let hiChangeDB = linearToDB(rms(hiL, start: 4096) / hiIn)
        #expect(hiChangeDB < -4.0)

        var inDB: Float = 0, outDB: Float = 0, grDB: Float = 0
        comp.readCompMeters(inDB: &inDB, outDB: &outDB, gainReductionDB: &grDB)
        #expect(grDB < -4.0)

        // 50 Hz sub tone with 200 Hz SC HPF -> far less GR
        comp.reset()
        var subL = (0..<frames).map { Float(0.7 * sin(2.0 * Double.pi * 50.0 * Double($0) / sr)) }
        var subR = subL
        let subIn = rms(subL, start: 4096)
        BuiltInDSPProcessStereo(comp, &subL, &subR, UInt32(frames))
        let subChangeDB = linearToDB(rms(subL, start: 4096) / subIn)
        #expect(subChangeDB > hiChangeDB + 3.0)
    }

    @Test("Built-In Mono Utility isolates L/R, Mid/Side, and centers low-end Bass Mono")
    func testBuiltInMonoUtilityModesAndBassMono() {
        let sr = 48000.0
        let frames = 2048
        let mono = BuiltInDSPProcessor(type: .monoUtility, sampleRate: sr)
        #expect(mono.monoMode == .monoSum)
        mono.monoGainTrimDB = -6.0

        // MonoToLeft / MonoToRight single-speaker isolation
        var l = (0..<frames).map { _ in Float(0.5) }
        var r = (0..<frames).map { _ in Float(0.5) }
        mono.monoMode = .monoToLeft
        BuiltInDSPProcessStereo(mono, &l, &r, UInt32(frames))
        #expect(rms(l) > 0.2)
        #expect(rms(r) == 0.0)

        l = (0..<frames).map { _ in Float(0.5) }
        r = (0..<frames).map { _ in Float(0.5) }
        mono.monoMode = .monoToRight
        BuiltInDSPProcessStereo(mono, &l, &r, UInt32(frames))
        #expect(rms(l) == 0.0)
        #expect(rms(r) > 0.2)

        // Mid cancels out-of-phase; Side keeps it
        l = (0..<frames).map { _ in Float(0.5) }
        r = (0..<frames).map { _ in Float(-0.5) }
        mono.monoMode = .midOnly
        BuiltInDSPProcessStereo(mono, &l, &r, UInt32(frames))
        #expect(rms(l) < 1e-5 && rms(r) < 1e-5)

        l = (0..<frames).map { _ in Float(0.5) }
        r = (0..<frames).map { _ in Float(-0.5) }
        mono.monoMode = .sideOnly
        BuiltInDSPProcessStereo(mono, &l, &r, UInt32(frames))
        #expect(rms(l) > 0.2 && rms(r) > 0.2)

        // Bass Mono collapses 60 Hz L-only to centered L+R, keeps 4 kHz L-only on Left
        mono.reset()
        mono.monoMode = .stereo
        mono.monoBassMonoEnabled = true
        mono.monoBassMonoFreqHz = 150.0
        var lowL = (0..<4096).map { Float(0.5 * sin(2.0 * Double.pi * 60.0 * Double($0) / sr)) }
        var lowR = [Float](repeating: 0, count: 4096)
        BuiltInDSPProcessStereo(mono, &lowL, &lowR, 4096)
        #expect(abs(rms(lowL, start: 2048) - rms(lowR, start: 2048)) < 0.03)

        mono.reset()
        var hiL = (0..<4096).map { Float(0.5 * sin(2.0 * Double.pi * 4000.0 * Double($0) / sr)) }
        var hiR = [Float](repeating: 0, count: 4096)
        BuiltInDSPProcessStereo(mono, &hiL, &hiR, 4096)
        #expect(rms(hiL, start: 2048) > rms(hiR, start: 2048) * 10.0)
    }

    @Test("Mixed Built-In DSP + Apple AU chain processes Main while keeping Cue clean and serializes JSON")
    func testMixedBuiltInAndAUChainWithSessionRoundTrip() async throws {
        let sr = 48000.0
        let dn = BuiltInDSPProcessor(type: .denoiser, sampleRate: sr)
        let eq = BuiltInDSPProcessor(type: .dynamicEQ, sampleRate: sr)
        let comp = BuiltInDSPProcessor(type: .busCompressor, sampleRate: sr)
        let mono = BuiltInDSPProcessor(type: .monoUtility, sampleRate: sr)
        eq.setEQBand(1, gainDB: 3.0)
        comp.compThresholdDB = -12.0
        mono.monoBassMonoEnabled = true
        mono.monoBassMonoFreqHz = 110.0

        let manager = AUPluginManager()
        let desc = try #require(manager.availablePlugins.first { $0.componentManufacturer == kAudioUnitManufacturer_Apple })
        let au = try await manager.instantiate(descriptor: desc, sampleRate: sr, maxFrames: 4096)
        defer { au.deallocateRenderResources() }

        let engine = AUHostAudioEngine()
        engine.cueEnabled = true
        engine.cueGainLinear = 1.0
        engine.isCueMuted = false
        engine.syncCueLatency = false
        engine.updateChain(withEntries: [dn, eq, comp, mono, au], bypassFlags: [false, false, false, false, false])

        let frames = 512
        let inMainL = (0..<frames).map { Float(0.4 * sin(2.0 * Double.pi * 440.0 * Double($0) / sr)) }
        let inMainR = inMainL
        let inCueL = (0..<frames).map { Float(0.3 * sin(2.0 * Double.pi * 880.0 * Double($0) / sr)) }
        let inCueR = inCueL
        var outMainL = [Float](repeating: 0, count: frames)
        var outMainR = [Float](repeating: 0, count: frames)
        var outCueL = [Float](repeating: 0, count: frames)
        var outCueR = [Float](repeating: 0, count: frames)

        let st = engine.processFourChannel(
            inMainL: inMainL, inMainR: inMainR,
            inCueL: inCueL, inCueR: inCueR,
            outMainL: &outMainL, outMainR: &outMainR,
            outCueL: &outCueL, outCueR: &outCueR,
            frameCount: UInt32(frames)
        )
        #expect(st == noErr)
        #expect((outMainL.map { abs($0) }.max() ?? 0) > 0.01)
        for i in 0..<frames {
            #expect(outCueL[i] == inCueL[i])
            #expect(outCueR[i] == inCueR[i])
        }

        // Session JSON round-trip for Built-In params
        let eqParams = eq.exportParameters().mapValues { $0.doubleValue }
        let doc = HostSessionDocument(slots: [
            .init(isBypassed: false, builtInType: eq.typeKey, builtInParams: eqParams)
        ])
        let data = try JSONEncoder().encode(doc)
        let decoded = try JSONDecoder().decode(HostSessionDocument.self, from: data)
        let restored = try #require(BuiltInDSPProcessor(typeKey: decoded.slots[0].builtInType ?? "", sampleRate: sr))
        if let p = decoded.slots[0].builtInParams {
            restored.importParameters(p.mapValues { NSNumber(value: $0) })
        }
        #expect(abs(restored.eqBandGainDB(1) - 3.0) < 0.001)
    }

    @Test("Built-In Dynamic EQ vDSP FFT spectrum analyzer detects 1 kHz tone peak")
    func testBuiltInDynamicEQSpectrumAnalyzerDetectsTonePeak() {
        let sr = 48000.0
        let frames = 4096
        let eq = BuiltInDSPProcessor(type: .dynamicEQ, sampleRate: sr)
        let amp = Float(pow(10.0, -6.0 / 20.0))
        var bufL = (0..<frames).map { amp * Float(sin(2.0 * Double.pi * 1000.0 * Double($0) / sr)) }
        var bufR = bufL
        BuiltInDSPProcessStereo(eq, &bufL, &bufR, UInt32(frames))

        var bins = [Float](repeating: -90, count: 120)
        eq.computeEQSpectrumDB(into: &bins, binCount: 120)

        // 1 kHz sits at ~bin 68 on log10(20..20000) across 120 bins
        let peak1k = bins[65...70].max() ?? -90
        let bin100 = bins[28]
        let bin10k = bins[107]
        #expect(peak1k > -12.0, "Expected 1 kHz peak > -12 dBFS, got \(peak1k)")
        #expect(peak1k - bin100 > 25.0, "Expected 1 kHz peak well above 100 Hz (\(bin100))")
        #expect(peak1k - bin10k > 25.0, "Expected 1 kHz peak well above 10 kHz (\(bin10k))")
    }

    @Test("Big Band Jazz preset applies tuned defaults across all 4 built-in DSP processors")
    func testBigBandJazzPresetAppliesExpectedValues() {
        let sr = 48000.0

        let dn = BuiltInDSPProcessor(type: .denoiser, sampleRate: sr)
        HostSessionManager.applyBigBandJazzDefaults(to: dn)
        #expect(dn.denoiserThresholdDB == -40.0)
        #expect(dn.denoiserRangeDB == -11.0)
        #expect(dn.denoiserAttackMs == 3.5)
        #expect(dn.denoiserReleaseMs == 160.0)
        #expect(dn.denoiserHPFHz == 30.0)
        #expect(dn.denoiserLPFHz == 17000.0)
        #expect(dn.denoiserBandTrimDB(atBand: 0) == -6.0)
        #expect(dn.denoiserBandTrimDB(atBand: 1) == -4.0)
        #expect(dn.denoiserBandTrimDB(atBand: 2) == 0.0)
        #expect(dn.denoiserBandTrimDB(atBand: 3) == 4.0)
        #expect(dn.denoiserBandTrimDB(atBand: 4) == 6.0)

        let eq = BuiltInDSPProcessor(type: .dynamicEQ, sampleRate: sr)
        HostSessionManager.applyBigBandJazzDefaults(to: eq)
        #expect(eq.eqHPFEnabled)
        #expect(eq.eqHPFHz == 35.0)
        #expect(!eq.eqLPFEnabled)
        #expect(eq.eqBandFreqHz(0) == 90.0)
        #expect(eq.eqBandGainDB(0) == 1.5)
        #expect(eq.eqBandDynEnabled(0))
        #expect(!eq.eqBandDynAuto(0))
        #expect(eq.eqBandFreqHz(1) == 300.0)
        #expect(eq.eqBandGainDB(1) == -0.5)
        #expect(!eq.eqBandDynAuto(1))
        #expect(eq.eqBandFreqHz(2) == 3400.0)
        #expect(eq.eqBandGainDB(2) == 0.0)
        #expect(abs(eq.eqBandQ(2) - 1.25) < 0.001)
        #expect(eq.eqBandDynAuto(2))
        #expect(eq.eqBandDynAutoOffsetDB(2) == -6.0)
        #expect(eq.eqBandDynRatio(2) == 4.0)
        #expect(eq.eqBandFreqHz(3) == 8100.0)
        #expect(abs(eq.eqBandGainDB(3) - (-3.8)) < 0.001)
        #expect(abs(eq.eqBandQ(3) - 0.77) < 0.001)
        #expect(eq.eqBandDynEnabled(3))
        #expect(!eq.eqBandDynAuto(3))
        #expect(eq.eqBandDynThresholdDB(3) == -24.5)
        #expect(eq.eqBandDynRatio(3) == 3.0)

        let comp = BuiltInDSPProcessor(type: .busCompressor, sampleRate: sr)
        HostSessionManager.applyBigBandJazzDefaults(to: comp)
        #expect(comp.compThresholdDB == -16.0)
        #expect(abs(comp.compRatio - 2.2) < 0.001)
        #expect(comp.compKneeDB == 6.0)
        #expect(comp.compCrestDB == 7.5)
        #expect(comp.compSidechainHPFHz == 110.0)
        #expect(comp.compAttackMs == 18.0)
        #expect(comp.compPeakReleaseMs == 70.0)
        #expect(comp.compRMSReleaseMs == 320.0)
        #expect(abs(comp.compStereoLink - 0.85) < 0.001)
        #expect(comp.compMakeupDB == 1.5)
        #expect(abs(comp.compDryWet - 0.90) < 0.001)

        let mono = BuiltInDSPProcessor(type: .monoUtility, sampleRate: sr)
        HostSessionManager.applyBigBandJazzDefaults(to: mono)
        #expect(mono.monoMode == .monoSum)
        #expect(abs(mono.monoWidth - 0.55) < 0.001)
        #expect(mono.monoBassMonoEnabled)
        #expect(mono.monoBassMonoFreqHz == 130.0)
        #expect(mono.monoGainTrimDB == -3.0)
        #expect(mono.monoOutputGainDB == 0.0)
    }

    @Test("All 4 Era Presets apply distinct valid DSP settings with Mono (L+R) default")
    func testAllFourEraPresetsApplyDistinctSettings() {
        let sr = 48000.0
        for preset in ScuttlebuttEraPreset.allCases {
            let dn = BuiltInDSPProcessor(type: .denoiser, sampleRate: sr)
            let eq = BuiltInDSPProcessor(type: .dynamicEQ, sampleRate: sr)
            let comp = BuiltInDSPProcessor(type: .busCompressor, sampleRate: sr)
            let mono = BuiltInDSPProcessor(type: .monoUtility, sampleRate: sr)

            HostSessionManager.applyPreset(preset, to: dn)
            HostSessionManager.applyPreset(preset, to: eq)
            HostSessionManager.applyPreset(preset, to: comp)
            HostSessionManager.applyPreset(preset, to: mono)

            #expect(mono.monoMode == .monoSum)
            #expect(mono.monoBassMonoEnabled)
            #expect(mono.monoGainTrimDB == -3.0)

            switch preset {
            case .bigBandDefault:
                #expect(dn.denoiserThresholdDB == -40.0)
                #expect(eq.eqBandFreqHz(2) == 3400.0)
                #expect(eq.eqBandDynAuto(2))
                #expect(eq.eqBandDynRatio(2) == 4.0)
                #expect(abs(eq.eqBandGainDB(3) - (-3.8)) < 0.001)
                #expect(abs(comp.compRatio - 2.2) < 0.001)
            case .shellac1930s:
                #expect(dn.denoiserRangeDB == -16.0)
                #expect(eq.eqLPFEnabled)
                #expect(eq.eqLPFHz == 13000.0)
                #expect(eq.eqBandFreqHz(2) == 3300.0)
                #expect(eq.eqBandDynAuto(2))
                #expect(eq.eqBandGainDB(3) == -4.0)
            case .hifiBrass1960s:
                #expect(dn.denoiserRangeDB == -6.0)
                #expect(eq.eqBandFreqHz(2) == 3500.0)
                #expect(eq.eqBandDynAuto(2))
                #expect(eq.eqBandDynRatio(2) == 4.5)
                #expect(abs(eq.eqBandGainDB(3) - (-2.5)) < 0.001)
            case .transparentClean:
                #expect(dn.denoiserRangeDB == -4.0)
                #expect(eq.eqBandGainDB(0) == 0.0)
                #expect(!eq.eqBandDynEnabled(0))
                #expect(eq.eqBandFreqHz(2) == 3400.0)
                #expect(eq.eqBandDynAuto(2))
                #expect(abs(mono.monoWidth - 1.0) < 0.001)
            }
        }
    }

    @Test("Built-In Dynamic EQ Song-Relative AUTO mode ignores normal level and tames 3.4 kHz horn blasts across quiet and loud songs")
    func testDynamicEQSongRelativeAutoThreshold() throws {
        let sr = 48000.0
        let eq = BuiltInDSPProcessor(type: .dynamicEQ, sampleRate: sr)
        for b in 0..<4 { eq.setEQBand(UInt(b), enabled: b == 2) }
        eq.setEQBand(2, filterType: 0)
        eq.setEQBand(2, freqHz: 3400.0)
        eq.setEQBand(2, q: 1.25)
        eq.setEQBand(2, gainDB: 0.0)
        eq.setEQBand(2, dynEnabled: true)
        eq.setEQBand(2, dynAuto: true)
        eq.setEQBand(2, dynAutoOffsetDB: -6.0)
        eq.setEQBand(2, dynRatio: 4.0)
        eq.setEQBand(2, dynAttackMs: 4.0)
        eq.setEQBand(2, dynReleaseMs: 90.0)

        func runTone(bedDB: Double, hornDB: Double, frames: Int, phaseOffset: inout Int) {
            let bedAmp = Float(pow(10.0, bedDB / 20.0))
            let hornAmp = Float(pow(10.0, hornDB / 20.0))
            let block = 512
            var remaining = frames
            while remaining > 0 {
                let n = min(block, remaining)
                var l = [Float](repeating: 0, count: n)
                var r = [Float](repeating: 0, count: n)
                for i in 0..<n {
                    let idx = phaseOffset + i
                    let bed = bedAmp * Float(sin(2.0 * Double.pi * 400.0 * Double(idx) / sr))
                    let horn = hornAmp * Float(sin(2.0 * Double.pi * 3400.0 * Double(idx) / sr))
                    let s = bed + horn
                    l[i] = s
                    r[i] = s
                }
                BuiltInDSPProcessStereo(eq, &l, &r, UInt32(n))
                phaseOffset += n
                remaining -= n
            }
        }

        // 1. Quiet song (-24 dBFS bed + -34 dBFS normal horn) -> untouched
        var phase = 0
        runTone(bedDB: -24.0, hornDB: -34.0, frames: 24000, phaseOffset: &phase)
        #expect(eq.eqBandDynamicGainDB(2) == 0.0)
        // Sudden horn blast (-18 dBFS at 3.4 kHz) -> tamed
        runTone(bedDB: -24.0, hornDB: -18.0, frames: 4096, phaseOffset: &phase)
        #expect(eq.eqBandDynamicGainDB(2) < -2.5)

        // 2. Loud song (-10 dBFS bed + -20 dBFS normal horn) -> untouched even at -20 dBFS
        eq.reset()
        phase = 0
        runTone(bedDB: -10.0, hornDB: -20.0, frames: 24000, phaseOffset: &phase)
        #expect(eq.eqBandDynamicGainDB(2) == 0.0)
        // Sudden horn blast (-8 dBFS at 3.4 kHz) -> tamed
        runTone(bedDB: -10.0, hornDB: -8.0, frames: 4096, phaseOffset: &phase)
        #expect(eq.eqBandDynamicGainDB(2) < -2.5)

        // 3. Export / import round-trips b2_dynAuto and b2_dynAutoOff
        let exported = eq.exportParameters()
        let restored = BuiltInDSPProcessor(type: .dynamicEQ, sampleRate: sr)
        restored.importParameters(exported)
        #expect(restored.eqBandDynAuto(2))
        #expect(restored.eqBandDynAutoOffsetDB(2) == -6.0)
    }

    @Test("DJTransportController creates CoreMIDI virtual source and sends Play/Pause trigger")
    @MainActor
    func testDJTransportVirtualMIDI() {
        let controller = DJTransportController()
        let prevMode = controller.mode
        defer { controller.mode = prevMode }

        #expect(controller.isMIDIPortReady)
        #expect(controller.midiPortName == "Scuttlebutt FX MIDI")
        #expect(DJDeck.deck1.midiNoteNumber == 60)
        #expect(DJDeck.deck2.midiNoteNumber == 61)
        #expect(DJTransportKey.z.keyCode == 6)
        #expect(DJTransportKey.n.keyCode == 45)

        controller.mode = .midi
        controller.sendMIDIPlayPause(deck: .deck1)
        #expect(controller.lastFeedbackMessage == nil)
        controller.sendMIDIPlayPause(deck: .deck2)
        #expect(controller.lastFeedbackMessage == nil)
    }

    @Test("Fresh launch loads all 4 default built-in DSPs and saves them without empty clobber")
    @MainActor
    func testFreshLaunchLoadsDefaultBuiltInDSPs() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("sbfx-fresh-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let session = HostSessionManager(autoStart: false, sessionURL: tempURL)
        #expect(session.slots.map(\.builtInType) == [.denoiser, .dynamicEQ, .busCompressor, .monoUtility])
        #expect(session.activePreset == .bigBandDefault)

        let data = try Data(contentsOf: tempURL)
        let saved = try JSONDecoder().decode(HostSessionDocument.self, from: data)
        #expect(saved.slots.count == 4)
    }

    @Test("Launch preserves saved audio settings and auto-loads Big Band Default preset")
    @MainActor
    func testLaunchPreservesSettingsAndAutoLoadsBigBandDefault() async throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("sbfx-saved-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let sr = 48000.0
        let dn = BuiltInDSPProcessor(type: .denoiser, sampleRate: sr)
        HostSessionManager.applyPreset(.bigBandDefault, to: dn)
        dn.denoiserThresholdDB = -33.0
        let eq = BuiltInDSPProcessor(type: .dynamicEQ, sampleRate: sr)
        HostSessionManager.applyPreset(.bigBandDefault, to: eq)
        let comp = BuiltInDSPProcessor(type: .busCompressor, sampleRate: sr)
        HostSessionManager.applyPreset(.bigBandDefault, to: comp)
        let mono = BuiltInDSPProcessor(type: .monoUtility, sampleRate: sr)
        HostSessionManager.applyPreset(.bigBandDefault, to: mono)

        let doc = HostSessionDocument(
            bufferSize: 512,
            cueOutputChannelOffset: 2,
            syncCueLatency: true,
            slots: [
                .init(isBypassed: false, builtInType: dn.typeKey, builtInParams: dn.exportParameters().mapValues { $0.doubleValue }),
                .init(isBypassed: false, builtInType: eq.typeKey, builtInParams: eq.exportParameters().mapValues { $0.doubleValue }),
                .init(isBypassed: false, builtInType: comp.typeKey, builtInParams: comp.exportParameters().mapValues { $0.doubleValue }),
                .init(isBypassed: false, builtInType: mono.typeKey, builtInParams: mono.exportParameters().mapValues { $0.doubleValue })
            ]
        )
        let data = try JSONEncoder().encode(doc)
        try data.write(to: tempURL, options: .atomic)

        let session = HostSessionManager(autoStart: false, sessionURL: tempURL)
        #expect(session.bufferSize == 512)
        #expect(session.syncCueLatency == true)
        #expect(session.activePreset == .bigBandDefault)
        #expect(session.slots.map(\.builtInType) == [.denoiser, .dynamicEQ, .busCompressor, .monoUtility])
        if case .builtIn(_, let loadedDN) = session.slots[0].kind {
            #expect(loadedDN.denoiserThresholdDB == -40.0)
        } else {
            Issue.record("Expected slot 0 to be built-in denoiser")
        }
        if case .builtIn(_, let loadedEQ) = session.slots[1].kind {
            #expect(loadedEQ.eqBandFreqHz(2) == 3400.0)
            #expect(loadedEQ.eqBandDynAuto(2) == true)
            #expect(abs(loadedEQ.eqBandGainDB(3) - (-3.8)) < 0.001)
        } else {
            Issue.record("Expected slot 1 to be built-in dynamicEQ")
        }

        // Explicit Open Session still restores custom slot parameters and clears preset badge
        await session.applySessionDocument(doc)
        #expect(session.activePreset == nil)
        if case .builtIn(_, let restoredDN) = session.slots[0].kind {
            #expect(restoredDN.denoiserThresholdDB == -33.0)
        } else {
            Issue.record("Expected slot 0 to be built-in denoiser after open")
        }
    }

    @Test("Saved session with empty slots falls back to loading all 4 default built-in DSPs")
    @MainActor
    func testEmptySavedSessionLoadsDefaultBuiltInDSPs() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("sbfx-empty-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let emptyDoc = HostSessionDocument(slots: [])
        let data = try JSONEncoder().encode(emptyDoc)
        try data.write(to: tempURL, options: .atomic)

        let session = HostSessionManager(autoStart: false, sessionURL: tempURL)
        #expect(session.slots.map(\.builtInType) == [.denoiser, .dynamicEQ, .busCompressor, .monoUtility])
        #expect(session.activePreset == .bigBandDefault)

        let savedData = try Data(contentsOf: tempURL)
        let saved = try JSONDecoder().decode(HostSessionDocument.self, from: savedData)
        #expect(saved.slots.count == 4)
    }
}
