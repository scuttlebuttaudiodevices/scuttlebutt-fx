#ifndef AUHostAudioEngine_h
#define AUHostAudioEngine_h

#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#import <AudioToolbox/AudioToolbox.h>

NS_ASSUME_NONNULL_BEGIN

static const NSUInteger kAUHostMaxSlots = 16;
static const UInt32 kAUHostMaxFrames = 4096;
static const UInt32 kAUHostMaxCueDelaySamples = 65535;

@interface AUHostAudioEngine : NSObject

@property (nonatomic, readonly, getter=isRunning) BOOL running;
@property (nonatomic, assign) AudioDeviceID inputDeviceID;
@property (nonatomic, assign) AudioDeviceID outputDeviceID;
@property (nonatomic, assign) UInt32 inputChannelOffset;
@property (nonatomic, assign) UInt32 outputChannelOffset;
@property (nonatomic, assign) Float64 sampleRate;
@property (nonatomic, assign) UInt32 bufferFrameSize;

@property (nonatomic, assign) BOOL masterBypass;
@property (nonatomic, assign) float masterGainLinear;
@property (nonatomic, assign, getter=isMuted) BOOL muted;

/// Clean (no-FX) Cue routing (typically Ch 3-4 from SimpleAUHost 4ch to Scuttlebutt Audio Ch 3-4).
@property (nonatomic, assign) BOOL cueEnabled;
@property (nonatomic, assign) UInt32 cueInputChannelOffset;
@property (nonatomic, assign) UInt32 cueOutputChannelOffset;
@property (nonatomic, assign) float cueGainLinear;
@property (nonatomic, assign, getter=isCueMuted) BOOL cueMuted;
@property (nonatomic, assign) BOOL syncCueLatency;
@property (nonatomic, assign) UInt32 cueDelaySamples;

- (BOOL)startWithError:(NSError * _Nullable * _Nullable)error;
- (void)stop;

/// Replaces the active effects chain atomically with respect to the
/// real-time audio thread. Each entry may be an `AUAudioUnit` or a
/// `BuiltInDSPProcessor`. Guarantees no audio callback is executing any prior
/// block/processor once this method returns.
- (void)updateChainWithEntries:(NSArray<id> *)entries
                   bypassFlags:(NSArray<NSNumber *> *)bypassFlags;

/// Convenience wrapper for AU-only chains.
- (void)updateChainWithAudioUnits:(NSArray<AUAudioUnit *> *)audioUnits
                      bypassFlags:(NSArray<NSNumber *> *)bypassFlags;

- (void)setSlotBypassed:(BOOL)bypassed atIndex:(NSUInteger)index;

- (void)readAndResetPeaksInL:(float *)inL
                         inR:(float *)inR
                        outL:(float *)outL
                        outR:(float *)outR;

- (void)readAndResetCuePeaksL:(float *)cueL
                            R:(float *)cueR;

/// Deterministic offline stereo processor running the exact same AU chain,
/// bypass, master gain, mute, and peak metering path as the live callbacks.
- (OSStatus)processStereoBufferInL:(const float *)inL
                               inR:(const float *)inR
                              outL:(float *)outL
                              outR:(float *)outR
                        frameCount:(UInt32)frames;

/// Deterministic offline 4-channel processor: Main passes through the AU FX chain,
/// Cue passes through clean (with optional latency-sync delay, gain, and mute).
- (OSStatus)processFourChannelInMainL:(const float *)inMainL
                              inMainR:(const float *)inMainR
                               inCueL:(const float *)inCueL
                               inCueR:(const float *)inCueR
                             outMainL:(float *)outMainL
                             outMainR:(float *)outMainR
                              outCueL:(float *)outCueL
                              outCueR:(float *)outCueR
                           frameCount:(UInt32)frames;

@end

NS_ASSUME_NONNULL_END

#endif /* AUHostAudioEngine_h */
