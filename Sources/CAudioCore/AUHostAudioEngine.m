#import "AUHostAudioEngine.h"
#import "BuiltInDSP.h"
#import <os/lock.h>
#import <stdatomic.h>
#import <math.h>
#import <stdlib.h>
#import <string.h>

#define kRingFrames 32768U
#define kCueDelayRingFrames 65536U
enum { kMaxFrameSlice = 4096 };

@interface AUHostAudioEngine () {
@public
    os_unfair_lock _chainLock;
    NSUInteger _slotCount;
    AURenderBlock _slotBlocks[16];
    BuiltInDSPProcessor *_slotBuiltIns[16];
    _Atomic bool _slotBypassed[16];
    NSArray<id> *_retainedEntries;

    _Atomic bool _masterBypass;
    _Atomic uint32_t _masterGainBits;
    _Atomic bool _muted;

    _Atomic bool _cueEnabled;
    _Atomic uint32_t _cueGainBits;
    _Atomic bool _cueMuted;
    _Atomic bool _syncCueLatency;
    _Atomic uint32_t _cueDelaySamples;

    _Atomic uint32_t _peakInLBits;
    _Atomic uint32_t _peakInRBits;
    _Atomic uint32_t _peakOutLBits;
    _Atomic uint32_t _peakOutRBits;
    _Atomic uint32_t _peakCueLBits;
    _Atomic uint32_t _peakCueRBits;

    AudioComponentInstance _duplexUnit;
    AudioComponentInstance _inputUnit;
    AudioComponentInstance _outputUnit;
    BOOL _isDuplex;

    UInt32 _duplexInChannels;
    UInt32 _duplexOutChannels;
    UInt32 _dualInChannels;
    UInt32 _dualOutChannels;
    UInt32 _inputOffset;
    UInt32 _outputOffset;
    UInt32 _cueInOffset;
    UInt32 _cueOutOffset;

    Float64 _inSampleRate;
    Float64 _outSampleRate;
    UInt32 _bufferFrames;

    /* Scratch buffers for non-interleaved stereo ping-pong processing */
    float *_bufA_L;
    float *_bufA_R;
    float *_bufB_L;
    float *_bufB_R;

    /* IO capture/render buffers */
    AudioBufferList *_inABL;
    void *_inABLStorage;
    UInt32 _inABLChannels;

    /* Lock-free sample-locked 4-channel SPSC ring buffer for dual-device mode */
    float *_ringMainL;
    float *_ringMainR;
    float *_ringCueL;
    float *_ringCueR;
    _Atomic uint64_t _ringWritePos;
    _Atomic uint64_t _ringReadPos;
    double _ringReadFrac;
    float _lastOutL;
    float _lastOutR;
    float _lastCueL;
    float _lastCueR;

    /* Pre-allocated clean Cue latency-sync delay buffer */
    float *_cueDelayL;
    float *_cueDelayR;
    uint32_t _cueDelayWritePos;

    /* Monotonic sample time counter for AU render calls */
    uint64_t _sampleTime;

    /* AudioUnitEvent / flags */
    _Atomic bool _running;
}
@end

static inline uint32_t FloatToBits(float v) {
    uint32_t b = 0;
    memcpy(&b, &v, sizeof(b));
    return b;
}

static inline float BitsToFloat(uint32_t b) {
    float v = 0.0f;
    memcpy(&v, &b, sizeof(v));
    return v;
}

static inline void UpdateAtomicPeak(_Atomic uint32_t *target, float candidate) {
    if (!isfinite(candidate)) return;
    float absVal = fabsf(candidate);
    uint32_t curBits = atomic_load_explicit(target, memory_order_relaxed);
    float cur = BitsToFloat(curBits);
    while (absVal > cur) {
        uint32_t nextBits = FloatToBits(absVal);
        if (atomic_compare_exchange_weak_explicit(target, &curBits, nextBits,
                                                  memory_order_relaxed,
                                                  memory_order_relaxed)) {
            break;
        }
        cur = BitsToFloat(curBits);
    }
}

static inline float ComputeBufferPeak(const float *buf, UInt32 frames) {
    float peak = 0.0f;
    for (UInt32 i = 0; i < frames; ++i) {
        float v = fabsf(buf[i]);
        if (v > peak) peak = v;
    }
    return peak;
}

static UInt32 QueryDeviceChannelCount(AudioDeviceID deviceID, AudioObjectPropertyScope scope) {
    AudioObjectPropertyAddress addr = {
        kAudioDevicePropertyStreamConfiguration,
        scope,
        kAudioObjectPropertyElementMain
    };
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(deviceID, &addr, 0, NULL, &size) != noErr || size == 0) {
        return 0;
    }
    AudioBufferList *list = (AudioBufferList *)malloc(size);
    if (!list) return 0;
    UInt32 total = 0;
    if (AudioObjectGetPropertyData(deviceID, &addr, 0, NULL, &size, list) == noErr) {
        for (UInt32 i = 0; i < list->mNumberBuffers; ++i) {
            total += list->mBuffers[i].mNumberChannels;
        }
    }
    free(list);
    return total;
}

static Float64 QueryDeviceSampleRate(AudioDeviceID deviceID) {
    AudioObjectPropertyAddress addr = {
        kAudioDevicePropertyNominalSampleRate,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    Float64 rate = 48000.0;
    UInt32 size = sizeof(rate);
    if (AudioObjectGetPropertyData(deviceID, &addr, 0, NULL, &size, &rate) == noErr && rate > 0) {
        return rate;
    }
    return 48000.0;
}

static void TrySetDeviceBufferSize(AudioDeviceID deviceID, UInt32 frames) {
    AudioObjectPropertyAddress addr = {
        kAudioDevicePropertyBufferFrameSize,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    AudioObjectSetPropertyData(deviceID, &addr, 0, NULL, sizeof(frames), &frames);
}

static OSStatus RenderChainInternal(AUHostAudioEngine *engine,
                                    const float *inL,
                                    const float *inR,
                                    float *outL,
                                    float *outR,
                                    UInt32 frames) {
    if (frames == 0) return noErr;
    if (frames > kAUHostMaxFrames) frames = kAUHostMaxFrames;

    UpdateAtomicPeak(&engine->_peakInLBits, ComputeBufferPeak(inL, frames));
    UpdateAtomicPeak(&engine->_peakInRBits, ComputeBufferPeak(inR, frames));

    BOOL masterBypass = atomic_load_explicit(&engine->_masterBypass, memory_order_relaxed);
    BOOL muted = atomic_load_explicit(&engine->_muted, memory_order_relaxed);
    float gain = BitsToFloat(atomic_load_explicit(&engine->_masterGainBits, memory_order_relaxed));

    float *srcL = engine->_bufA_L;
    float *srcR = engine->_bufA_R;
    float *dstL = engine->_bufB_L;
    float *dstR = engine->_bufB_R;

    memcpy(srcL, inL, frames * sizeof(float));
    memcpy(srcR, inR, frames * sizeof(float));

    if (!masterBypass) {
        if (os_unfair_lock_trylock(&engine->_chainLock)) {
            NSUInteger count = engine->_slotCount;
            for (NSUInteger i = 0; i < count; ++i) {
                bool bypassed = atomic_load_explicit(&engine->_slotBypassed[i], memory_order_relaxed);
                BuiltInDSPProcessor *builtIn = engine->_slotBuiltIns[i];
                if (builtIn != nil) {
                    if (!bypassed) {
                        BuiltInDSPProcessStereo(builtIn, srcL, srcR, frames);
                    }
                    continue;
                }
                AURenderBlock block = engine->_slotBlocks[i];
                if (bypassed || block == nil) {
                    continue;
                }

                /* Prepare output ABL referencing dstL / dstR */
                struct {
                    UInt32 mNumberBuffers;
                    AudioBuffer mBuffers[2];
                } outABL;
                outABL.mNumberBuffers = 2;
                outABL.mBuffers[0].mNumberChannels = 1;
                outABL.mBuffers[0].mDataByteSize = frames * sizeof(float);
                outABL.mBuffers[0].mData = dstL;
                outABL.mBuffers[1].mNumberChannels = 1;
                outABL.mBuffers[1].mDataByteSize = frames * sizeof(float);
                outABL.mBuffers[1].mData = dstR;

                /* Capture current src pointers for pullInputBlock */
                float *pullSrcL = srcL;
                float *pullSrcR = srcR;
                UInt32 pullFrames = frames;

                AURenderPullInputBlock pullBlock = ^AUAudioUnitStatus(
                    AudioUnitRenderActionFlags *actionFlags,
                    const AudioTimeStamp *timestamp,
                    AUAudioFrameCount frameCount,
                    NSInteger inputBusNumber,
                    AudioBufferList *inputData) {
                    (void)timestamp;
                    if (!inputData) return noErr;

                    UInt32 copyFrames = (frameCount < pullFrames) ? frameCount : pullFrames;
                    UInt32 copyBytes = copyFrames * sizeof(float);

                    if (inputBusNumber != 0) {
                        static float zeroBuf[kMaxFrameSlice];
                        for (UInt32 b = 0; b < inputData->mNumberBuffers; ++b) {
                            if (inputData->mBuffers[b].mData == NULL) {
                                inputData->mBuffers[b].mData = zeroBuf;
                            } else {
                                memset(inputData->mBuffers[b].mData, 0, copyBytes);
                            }
                            inputData->mBuffers[b].mDataByteSize = copyBytes;
                        }
                        if (actionFlags) {
                            *actionFlags |= kAudioUnitRenderAction_OutputIsSilence;
                        }
                        return noErr;
                    }

                    for (UInt32 b = 0; b < inputData->mNumberBuffers; ++b) {
                        float *src = (b == 0) ? pullSrcL : pullSrcR;
                        if (inputData->mBuffers[b].mData == NULL) {
                            inputData->mBuffers[b].mData = src;
                            inputData->mBuffers[b].mDataByteSize = copyBytes;
                        } else {
                            memcpy(inputData->mBuffers[b].mData, src, copyBytes);
                            inputData->mBuffers[b].mDataByteSize = copyBytes;
                        }
                    }
                    return noErr;
                };

                AudioUnitRenderActionFlags flags = 0;
                AudioTimeStamp ts;
                memset(&ts, 0, sizeof(ts));
                ts.mSampleTime = (Float64)engine->_sampleTime;
                ts.mFlags = kAudioTimeStampSampleTimeValid;

                AUAudioUnitStatus st = block(&flags, &ts, frames, 0, (AudioBufferList *)&outABL, pullBlock);
                if (st == noErr) {
                    /* Handle AU replacing mData pointers instead of writing into dst */
                    if (outABL.mBuffers[0].mData != NULL && outABL.mBuffers[0].mData != dstL) {
                        memcpy(dstL, outABL.mBuffers[0].mData, frames * sizeof(float));
                    }
                    if (outABL.mNumberBuffers > 1 && outABL.mBuffers[1].mData != NULL && outABL.mBuffers[1].mData != dstR) {
                        memcpy(dstR, outABL.mBuffers[1].mData, frames * sizeof(float));
                    } else if (outABL.mNumberBuffers == 1) {
                        memcpy(dstR, dstL, frames * sizeof(float));
                    }
                    /* Swap ping-pong buffers */
                    float *tmpL = srcL; srcL = dstL; dstL = tmpL;
                    float *tmpR = srcR; srcR = dstR; dstR = tmpR;
                }
                /* On non-zero status, leave srcL/srcR untouched (dry pass-through fallback). */
            }
            os_unfair_lock_unlock(&engine->_chainLock);
        }
    }

    engine->_sampleTime += frames;

    if (muted) {
        memset(outL, 0, frames * sizeof(float));
        memset(outR, 0, frames * sizeof(float));
    } else if (gain == 1.0f) {
        memcpy(outL, srcL, frames * sizeof(float));
        memcpy(outR, srcR, frames * sizeof(float));
    } else {
        for (UInt32 i = 0; i < frames; ++i) {
            outL[i] = srcL[i] * gain;
            outR[i] = srcR[i] * gain;
        }
    }

    UpdateAtomicPeak(&engine->_peakOutLBits, ComputeBufferPeak(outL, frames));
    UpdateAtomicPeak(&engine->_peakOutRBits, ComputeBufferPeak(outR, frames));

    return noErr;
}

#pragma mark - Clean Cue Processing & Sample-Locked 4ch Ring Buffer Helpers

static void ProcessCueCleanInternal(AUHostAudioEngine *engine,
                                    const float *inCueL,
                                    const float *inCueR,
                                    float *outCueL,
                                    float *outCueR,
                                    UInt32 frames) {
    if (frames == 0) return;
    if (frames > kAUHostMaxFrames) frames = kAUHostMaxFrames;

    BOOL cueMuted = atomic_load_explicit(&engine->_cueMuted, memory_order_relaxed);
    float cueGain = BitsToFloat(atomic_load_explicit(&engine->_cueGainBits, memory_order_relaxed));
    BOOL syncDelay = atomic_load_explicit(&engine->_syncCueLatency, memory_order_relaxed);
    uint32_t delaySamples = atomic_load_explicit(&engine->_cueDelaySamples, memory_order_relaxed);
    if (delaySamples > kAUHostMaxCueDelaySamples) delaySamples = kAUHostMaxCueDelaySamples;

    uint32_t wPos = engine->_cueDelayWritePos;
    for (UInt32 i = 0; i < frames; ++i) {
        engine->_cueDelayL[wPos] = inCueL[i];
        engine->_cueDelayR[wPos] = inCueR[i];

        float sampleL;
        float sampleR;
        if (syncDelay && delaySamples > 0) {
            uint32_t rPos = (wPos - delaySamples) & (kCueDelayRingFrames - 1);
            sampleL = engine->_cueDelayL[rPos];
            sampleR = engine->_cueDelayR[rPos];
        } else {
            sampleL = inCueL[i];
            sampleR = inCueR[i];
        }

        if (cueMuted) {
            outCueL[i] = 0.0f;
            outCueR[i] = 0.0f;
        } else if (cueGain == 1.0f) {
            outCueL[i] = sampleL;
            outCueR[i] = sampleR;
        } else {
            outCueL[i] = sampleL * cueGain;
            outCueR[i] = sampleR * cueGain;
        }

        wPos = (wPos + 1) & (kCueDelayRingFrames - 1);
    }
    engine->_cueDelayWritePos = wPos;

    UpdateAtomicPeak(&engine->_peakCueLBits, ComputeBufferPeak(outCueL, frames));
    UpdateAtomicPeak(&engine->_peakCueRBits, ComputeBufferPeak(outCueR, frames));
}

static void RingWriteQuad(AUHostAudioEngine *engine,
                          const float *inMainL,
                          const float *inMainR,
                          const float *inCueL,
                          const float *inCueR,
                          UInt32 frames) {
    uint64_t writePos = atomic_load_explicit(&engine->_ringWritePos, memory_order_relaxed);
    uint64_t readPos = atomic_load_explicit(&engine->_ringReadPos, memory_order_acquire);

    /* Guard against severe overrun */
    if (writePos - readPos + frames >= kRingFrames - 64) {
        uint64_t target = (engine->_bufferFrames * 2 > 512) ? engine->_bufferFrames * 2 : 512;
        uint64_t newRead = (writePos > target) ? (writePos - target) : 0;
        atomic_store_explicit(&engine->_ringReadPos, newRead, memory_order_release);
    }

    for (UInt32 i = 0; i < frames; ++i) {
        uint32_t idx = (uint32_t)((writePos + i) & (kRingFrames - 1));
        engine->_ringMainL[idx] = inMainL[i];
        engine->_ringMainR[idx] = inMainR[i];
        engine->_ringCueL[idx] = inCueL ? inCueL[i] : 0.0f;
        engine->_ringCueR[idx] = inCueR ? inCueR[i] : 0.0f;
    }
    atomic_store_explicit(&engine->_ringWritePos, writePos + frames, memory_order_release);
}

static void RingReadQuadResampled(AUHostAudioEngine *engine,
                                  float *outMainL,
                                  float *outMainR,
                                  float *outCueL,
                                  float *outCueR,
                                  UInt32 frames) {
    uint64_t writePos = atomic_load_explicit(&engine->_ringWritePos, memory_order_acquire);
    uint64_t readPos = atomic_load_explicit(&engine->_ringReadPos, memory_order_relaxed);

    int64_t available = (int64_t)(writePos - readPos);
    double targetFill = (double)((engine->_bufferFrames * 2 > 512) ? (engine->_bufferFrames * 2) : 512);

    if (available < 4 || available > (int64_t)(kRingFrames - 128)) {
        /* Smooth fade-out on underrun/overrun */
        float l = engine->_lastOutL;
        float r = engine->_lastOutR;
        float cl = engine->_lastCueL;
        float cr = engine->_lastCueR;
        for (UInt32 i = 0; i < frames; ++i) {
            l *= 0.96f;
            r *= 0.96f;
            cl *= 0.96f;
            cr *= 0.96f;
            outMainL[i] = l;
            outMainR[i] = r;
            outCueL[i] = cl;
            outCueR[i] = cr;
        }
        engine->_lastOutL = l;
        engine->_lastOutR = r;
        engine->_lastCueL = cl;
        engine->_lastCueR = cr;
        if (available > (int64_t)(kRingFrames - 128) && writePos > (uint64_t)targetFill) {
            atomic_store_explicit(&engine->_ringReadPos, writePos - (uint64_t)targetFill, memory_order_release);
            engine->_ringReadFrac = 0.0;
        }
        return;
    }

    double baseRatio = (engine->_outSampleRate > 0.0)
        ? (engine->_inSampleRate / engine->_outSampleRate)
        : 1.0;
    double fillError = (double)available - targetFill;
    double adjust = fillError * 0.0000005;
    if (adjust > 0.0005) adjust = 0.0005;
    if (adjust < -0.0005) adjust = -0.0005;
    double ratio = baseRatio + adjust;
    if (ratio < 0.25) ratio = 0.25;
    if (ratio > 4.0) ratio = 4.0;

    double frac = engine->_ringReadFrac;
    uint64_t rPos = readPos;
    float lastL = engine->_lastOutL;
    float lastR = engine->_lastOutR;
    float lastCL = engine->_lastCueL;
    float lastCR = engine->_lastCueR;

    for (UInt32 i = 0; i < frames; ++i) {
        if (rPos + 1 >= writePos) {
            lastL *= 0.96f;
            lastR *= 0.96f;
            lastCL *= 0.96f;
            lastCR *= 0.96f;
            outMainL[i] = lastL;
            outMainR[i] = lastR;
            outCueL[i] = lastCL;
            outCueR[i] = lastCR;
            continue;
        }
        uint32_t i0 = (uint32_t)(rPos & (kRingFrames - 1));
        uint32_t i1 = (uint32_t)((rPos + 1) & (kRingFrames - 1));
        float t = (float)frac;
        lastL  = engine->_ringMainL[i0] + (engine->_ringMainL[i1] - engine->_ringMainL[i0]) * t;
        lastR  = engine->_ringMainR[i0] + (engine->_ringMainR[i1] - engine->_ringMainR[i0]) * t;
        lastCL = engine->_ringCueL[i0]  + (engine->_ringCueL[i1]  - engine->_ringCueL[i0])  * t;
        lastCR = engine->_ringCueR[i0]  + (engine->_ringCueR[i1]  - engine->_ringCueR[i0])  * t;
        outMainL[i] = lastL;
        outMainR[i] = lastR;
        outCueL[i]  = lastCL;
        outCueR[i]  = lastCR;

        frac += ratio;
        uint64_t advance = (uint64_t)frac;
        rPos += advance;
        frac -= (double)advance;
    }

    engine->_lastOutL = lastL;
    engine->_lastOutR = lastR;
    engine->_lastCueL = lastCL;
    engine->_lastCueR = lastCR;
    engine->_ringReadFrac = frac;
    atomic_store_explicit(&engine->_ringReadPos, rPos, memory_order_release);
}

static inline BOOL CanWriteCueOutput(AUHostAudioEngine *engine, UInt32 numOutBuffers) {
    if (!atomic_load_explicit(&engine->_cueEnabled, memory_order_relaxed)) {
        return NO;
    }
    UInt32 cL = engine->_cueOutOffset;
    UInt32 cR = cL + 1;
    UInt32 mL = engine->_outputOffset;
    UInt32 mR = mL + 1;
    if (cR >= numOutBuffers) return NO;
    if (cL == mL || cL == mR || cR == mL || cR == mR) return NO;
    return YES;
}

#pragma mark - AUHAL Callbacks

static OSStatus DuplexRenderCallback(void *inRefCon,
                                     AudioUnitRenderActionFlags *ioActionFlags,
                                     const AudioTimeStamp *inTimeStamp,
                                     UInt32 inBusNumber,
                                     UInt32 inNumberFrames,
                                     AudioBufferList *ioData) {
    (void)inBusNumber;
    AUHostAudioEngine *engine = (__bridge AUHostAudioEngine *)inRefCon;
    if (!ioData || inNumberFrames == 0) return noErr;

    UInt32 frames = (inNumberFrames <= kAUHostMaxFrames) ? inNumberFrames : kAUHostMaxFrames;

    /* Prepare input ABL pointing to pre-allocated storage */
    engine->_inABL->mNumberBuffers = engine->_inABLChannels;
    float *inBase = (float *)engine->_inABLStorage;
    for (UInt32 c = 0; c < engine->_inABLChannels; ++c) {
        engine->_inABL->mBuffers[c].mNumberChannels = 1;
        engine->_inABL->mBuffers[c].mDataByteSize = frames * sizeof(float);
        engine->_inABL->mBuffers[c].mData = inBase + (c * kAUHostMaxFrames);
    }

    OSStatus st = AudioUnitRender(engine->_duplexUnit, ioActionFlags, inTimeStamp, 1, frames, engine->_inABL);
    if (st != noErr) {
        for (UInt32 c = 0; c < ioData->mNumberBuffers; ++c) {
            if (ioData->mBuffers[c].mData) {
                memset(ioData->mBuffers[c].mData, 0, ioData->mBuffers[c].mDataByteSize);
            }
        }
        return st;
    }

    UInt32 inIdxL = engine->_inputOffset;
    UInt32 inIdxR = (engine->_inputOffset + 1 < engine->_inABLChannels) ? (engine->_inputOffset + 1) : inIdxL;
    const float *inL = (inIdxL < engine->_inABLChannels) ? (float *)engine->_inABL->mBuffers[inIdxL].mData : engine->_bufA_L;
    const float *inR = (inIdxR < engine->_inABLChannels) ? (float *)engine->_inABL->mBuffers[inIdxR].mData : inL;

    /* Zero all output channels first */
    for (UInt32 c = 0; c < ioData->mNumberBuffers; ++c) {
        if (ioData->mBuffers[c].mData) {
            memset(ioData->mBuffers[c].mData, 0, ioData->mBuffers[c].mDataByteSize);
        }
    }

    UInt32 outIdxL = engine->_outputOffset;
    UInt32 outIdxR = engine->_outputOffset + 1;
    float *outL = (outIdxL < ioData->mNumberBuffers && ioData->mBuffers[outIdxL].mData)
        ? (float *)ioData->mBuffers[outIdxL].mData : NULL;
    float *outR = (outIdxR < ioData->mNumberBuffers && ioData->mBuffers[outIdxR].mData)
        ? (float *)ioData->mBuffers[outIdxR].mData : NULL;

    float tempL[kMaxFrameSlice];
    float tempR[kMaxFrameSlice];
    RenderChainInternal(engine,
                        inL,
                        inR,
                        outL ? outL : tempL,
                        outR ? outR : tempR,
                        frames);

    if (CanWriteCueOutput(engine, ioData->mNumberBuffers) &&
        engine->_cueInOffset + 1 < engine->_inABLChannels) {
        const float *inCueL = (float *)engine->_inABL->mBuffers[engine->_cueInOffset].mData;
        const float *inCueR = (float *)engine->_inABL->mBuffers[engine->_cueInOffset + 1].mData;
        float *outCueL = (float *)ioData->mBuffers[engine->_cueOutOffset].mData;
        float *outCueR = (float *)ioData->mBuffers[engine->_cueOutOffset + 1].mData;
        if (inCueL && inCueR && outCueL && outCueR) {
            ProcessCueCleanInternal(engine, inCueL, inCueR, outCueL, outCueR, frames);
        }
    }
    return noErr;
}

static OSStatus DualInputCallback(void *inRefCon,
                                  AudioUnitRenderActionFlags *ioActionFlags,
                                  const AudioTimeStamp *inTimeStamp,
                                  UInt32 inBusNumber,
                                  UInt32 inNumberFrames,
                                  AudioBufferList *ioData) {
    (void)inBusNumber;
    (void)ioData;
    AUHostAudioEngine *engine = (__bridge AUHostAudioEngine *)inRefCon;
    if (inNumberFrames == 0) return noErr;
    UInt32 frames = (inNumberFrames <= kAUHostMaxFrames) ? inNumberFrames : kAUHostMaxFrames;

    engine->_inABL->mNumberBuffers = engine->_inABLChannels;
    float *inBase = (float *)engine->_inABLStorage;
    for (UInt32 c = 0; c < engine->_inABLChannels; ++c) {
        engine->_inABL->mBuffers[c].mNumberChannels = 1;
        engine->_inABL->mBuffers[c].mDataByteSize = frames * sizeof(float);
        engine->_inABL->mBuffers[c].mData = inBase + (c * kAUHostMaxFrames);
    }

    OSStatus st = AudioUnitRender(engine->_inputUnit, ioActionFlags, inTimeStamp, 1, frames, engine->_inABL);
    if (st != noErr) return st;

    UInt32 inIdxL = engine->_inputOffset;
    UInt32 inIdxR = (engine->_inputOffset + 1 < engine->_inABLChannels) ? (engine->_inputOffset + 1) : inIdxL;
    const float *inMainL = (inIdxL < engine->_inABLChannels) ? (float *)engine->_inABL->mBuffers[inIdxL].mData : inBase;
    const float *inMainR = (inIdxR < engine->_inABLChannels) ? (float *)engine->_inABL->mBuffers[inIdxR].mData : inMainL;

    const float *inCueL = NULL;
    const float *inCueR = NULL;
    if (engine->_cueInOffset + 1 < engine->_inABLChannels) {
        inCueL = (float *)engine->_inABL->mBuffers[engine->_cueInOffset].mData;
        inCueR = (float *)engine->_inABL->mBuffers[engine->_cueInOffset + 1].mData;
    }

    RingWriteQuad(engine, inMainL, inMainR, inCueL, inCueR, frames);
    return noErr;
}

static OSStatus DualOutputCallback(void *inRefCon,
                                   AudioUnitRenderActionFlags *ioActionFlags,
                                   const AudioTimeStamp *inTimeStamp,
                                   UInt32 inBusNumber,
                                   UInt32 inNumberFrames,
                                   AudioBufferList *ioData) {
    (void)ioActionFlags;
    (void)inTimeStamp;
    (void)inBusNumber;
    AUHostAudioEngine *engine = (__bridge AUHostAudioEngine *)inRefCon;
    if (!ioData || inNumberFrames == 0) return noErr;
    UInt32 frames = (inNumberFrames <= kAUHostMaxFrames) ? inNumberFrames : kAUHostMaxFrames;

    for (UInt32 c = 0; c < ioData->mNumberBuffers; ++c) {
        if (ioData->mBuffers[c].mData) {
            memset(ioData->mBuffers[c].mData, 0, ioData->mBuffers[c].mDataByteSize);
        }
    }

    float inMainL[kMaxFrameSlice];
    float inMainR[kMaxFrameSlice];
    float inCueL[kMaxFrameSlice];
    float inCueR[kMaxFrameSlice];
    RingReadQuadResampled(engine, inMainL, inMainR, inCueL, inCueR, frames);

    UInt32 outIdxL = engine->_outputOffset;
    UInt32 outIdxR = engine->_outputOffset + 1;
    float *outL = (outIdxL < ioData->mNumberBuffers && ioData->mBuffers[outIdxL].mData)
        ? (float *)ioData->mBuffers[outIdxL].mData : NULL;
    float *outR = (outIdxR < ioData->mNumberBuffers && ioData->mBuffers[outIdxR].mData)
        ? (float *)ioData->mBuffers[outIdxR].mData : NULL;

    float tempL[kMaxFrameSlice];
    float tempR[kMaxFrameSlice];
    RenderChainInternal(engine,
                        inMainL,
                        inMainR,
                        outL ? outL : tempL,
                        outR ? outR : tempR,
                        frames);

    if (CanWriteCueOutput(engine, ioData->mNumberBuffers)) {
        float *outCueL = (float *)ioData->mBuffers[engine->_cueOutOffset].mData;
        float *outCueR = (float *)ioData->mBuffers[engine->_cueOutOffset + 1].mData;
        if (outCueL && outCueR) {
            ProcessCueCleanInternal(engine, inCueL, inCueR, outCueL, outCueR, frames);
        }
    }
    return noErr;
}

#pragma mark - AUHostAudioEngine Implementation

@implementation AUHostAudioEngine

- (instancetype)init {
    self = [super init];
    if (self) {
        _chainLock = OS_UNFAIR_LOCK_INIT;
        _slotCount = 0;
        for (NSUInteger i = 0; i < kAUHostMaxSlots; ++i) {
            _slotBlocks[i] = nil;
            _slotBuiltIns[i] = nil;
            atomic_init(&_slotBypassed[i], false);
        }
        _retainedEntries = @[];
        atomic_init(&_masterBypass, false);
        atomic_init(&_masterGainBits, FloatToBits(1.0f));
        atomic_init(&_muted, false);

        atomic_init(&_cueEnabled, false);
        atomic_init(&_cueGainBits, FloatToBits(1.0f));
        atomic_init(&_cueMuted, false);
        atomic_init(&_syncCueLatency, false);
        atomic_init(&_cueDelaySamples, 0);
        _cueInputChannelOffset = 2;
        _cueOutputChannelOffset = 2;
        _cueInOffset = 2;
        _cueOutOffset = 2;

        atomic_init(&_peakInLBits, 0);
        atomic_init(&_peakInRBits, 0);
        atomic_init(&_peakOutLBits, 0);
        atomic_init(&_peakOutRBits, 0);
        atomic_init(&_peakCueLBits, 0);
        atomic_init(&_peakCueRBits, 0);
        atomic_init(&_running, false);

        _sampleRate = 48000.0;
        _bufferFrameSize = 256;
        _inSampleRate = 48000.0;
        _outSampleRate = 48000.0;
        _bufferFrames = 256;

        _bufA_L = (float *)calloc(kAUHostMaxFrames, sizeof(float));
        _bufA_R = (float *)calloc(kAUHostMaxFrames, sizeof(float));
        _bufB_L = (float *)calloc(kAUHostMaxFrames, sizeof(float));
        _bufB_R = (float *)calloc(kAUHostMaxFrames, sizeof(float));

        _ringMainL = (float *)calloc(kRingFrames, sizeof(float));
        _ringMainR = (float *)calloc(kRingFrames, sizeof(float));
        _ringCueL = (float *)calloc(kRingFrames, sizeof(float));
        _ringCueR = (float *)calloc(kRingFrames, sizeof(float));
        atomic_init(&_ringWritePos, 0);
        atomic_init(&_ringReadPos, 0);
        _ringReadFrac = 0.0;

        _cueDelayL = (float *)calloc(kCueDelayRingFrames, sizeof(float));
        _cueDelayR = (float *)calloc(kCueDelayRingFrames, sizeof(float));
        _cueDelayWritePos = 0;
    }
    return self;
}

- (void)dealloc {
    [self stop];
    free(_bufA_L);
    free(_bufA_R);
    free(_bufB_L);
    free(_bufB_R);
    free(_ringMainL);
    free(_ringMainR);
    free(_ringCueL);
    free(_ringCueR);
    free(_cueDelayL);
    free(_cueDelayR);
    free(_inABL);
    free(_inABLStorage);
}

- (BOOL)isRunning {
    return atomic_load_explicit(&_running, memory_order_acquire);
}

- (BOOL)masterBypass {
    return atomic_load_explicit(&_masterBypass, memory_order_relaxed);
}

- (void)setMasterBypass:(BOOL)masterBypass {
    atomic_store_explicit(&_masterBypass, masterBypass ? true : false, memory_order_relaxed);
}

- (float)masterGainLinear {
    return BitsToFloat(atomic_load_explicit(&_masterGainBits, memory_order_relaxed));
}

- (void)setMasterGainLinear:(float)masterGainLinear {
    atomic_store_explicit(&_masterGainBits, FloatToBits(masterGainLinear), memory_order_relaxed);
}

- (BOOL)isMuted {
    return atomic_load_explicit(&_muted, memory_order_relaxed);
}

- (void)setMuted:(BOOL)muted {
    atomic_store_explicit(&_muted, muted ? true : false, memory_order_relaxed);
}

- (BOOL)cueEnabled {
    return atomic_load_explicit(&_cueEnabled, memory_order_relaxed);
}

- (void)setCueEnabled:(BOOL)cueEnabled {
    atomic_store_explicit(&_cueEnabled, cueEnabled ? true : false, memory_order_relaxed);
}

- (float)cueGainLinear {
    return BitsToFloat(atomic_load_explicit(&_cueGainBits, memory_order_relaxed));
}

- (void)setCueGainLinear:(float)cueGainLinear {
    atomic_store_explicit(&_cueGainBits, FloatToBits(cueGainLinear), memory_order_relaxed);
}

- (BOOL)isCueMuted {
    return atomic_load_explicit(&_cueMuted, memory_order_relaxed);
}

- (void)setCueMuted:(BOOL)cueMuted {
    atomic_store_explicit(&_cueMuted, cueMuted ? true : false, memory_order_relaxed);
}

- (BOOL)syncCueLatency {
    return atomic_load_explicit(&_syncCueLatency, memory_order_relaxed);
}

- (void)setSyncCueLatency:(BOOL)syncCueLatency {
    atomic_store_explicit(&_syncCueLatency, syncCueLatency ? true : false, memory_order_relaxed);
}

- (UInt32)cueDelaySamples {
    return atomic_load_explicit(&_cueDelaySamples, memory_order_relaxed);
}

- (void)setCueDelaySamples:(UInt32)cueDelaySamples {
    if (cueDelaySamples > kAUHostMaxCueDelaySamples) {
        cueDelaySamples = kAUHostMaxCueDelaySamples;
    }
    atomic_store_explicit(&_cueDelaySamples, cueDelaySamples, memory_order_relaxed);
}

- (void)updateChainWithEntries:(NSArray<id> *)entries
                   bypassFlags:(NSArray<NSNumber *> *)bypassFlags {
    NSUInteger count = MIN(entries.count, kAUHostMaxSlots);
    AURenderBlock newBlocks[16];
    BuiltInDSPProcessor *newBuiltIns[16];
    for (NSUInteger i = 0; i < 16; ++i) {
        newBlocks[i] = nil;
        newBuiltIns[i] = nil;
    }
    for (NSUInteger i = 0; i < count; ++i) {
        id entry = entries[i];
        if ([entry isKindOfClass:[BuiltInDSPProcessor class]]) {
            newBuiltIns[i] = (BuiltInDSPProcessor *)entry;
        } else if ([entry isKindOfClass:[AUAudioUnit class]]) {
            newBlocks[i] = [((AUAudioUnit *)entry).renderBlock copy];
        }
    }
    NSArray<id> *newEntries = [entries copy];

    /* Keep old blocks/processors alive until after unlocking _chainLock so release
       never happens while holding the lock shared with the audio thread. */
    AURenderBlock oldBlocks[16];
    BuiltInDSPProcessor *oldBuiltIns[16];
    for (NSUInteger i = 0; i < 16; ++i) {
        oldBlocks[i] = nil;
        oldBuiltIns[i] = nil;
    }
    NSArray<id> *oldEntries = nil;

    os_unfair_lock_lock(&_chainLock);
    oldEntries = _retainedEntries;
    for (NSUInteger i = 0; i < kAUHostMaxSlots; ++i) {
        oldBlocks[i] = _slotBlocks[i];
        oldBuiltIns[i] = _slotBuiltIns[i];
        _slotBlocks[i] = (i < count) ? newBlocks[i] : nil;
        _slotBuiltIns[i] = (i < count) ? newBuiltIns[i] : nil;
        BOOL bypassed = (i < count && i < bypassFlags.count) ? bypassFlags[i].boolValue : NO;
        atomic_store_explicit(&_slotBypassed[i], bypassed ? true : false, memory_order_relaxed);
    }
    _retainedEntries = newEntries;
    _slotCount = count;
    os_unfair_lock_unlock(&_chainLock);

    (void)oldEntries;
    (void)oldBlocks;
    (void)oldBuiltIns;
}

- (void)updateChainWithAudioUnits:(NSArray<AUAudioUnit *> *)audioUnits
                      bypassFlags:(NSArray<NSNumber *> *)bypassFlags {
    [self updateChainWithEntries:audioUnits bypassFlags:bypassFlags];
}

- (void)setSlotBypassed:(BOOL)bypassed atIndex:(NSUInteger)index {
    if (index >= kAUHostMaxSlots) return;
    atomic_store_explicit(&_slotBypassed[index], bypassed ? true : false, memory_order_relaxed);
}

- (void)readAndResetPeaksInL:(float *)inL
                         inR:(float *)inR
                        outL:(float *)outL
                        outR:(float *)outR {
    if (inL) *inL = BitsToFloat(atomic_exchange_explicit(&_peakInLBits, 0, memory_order_relaxed));
    if (inR) *inR = BitsToFloat(atomic_exchange_explicit(&_peakInRBits, 0, memory_order_relaxed));
    if (outL) *outL = BitsToFloat(atomic_exchange_explicit(&_peakOutLBits, 0, memory_order_relaxed));
    if (outR) *outR = BitsToFloat(atomic_exchange_explicit(&_peakOutRBits, 0, memory_order_relaxed));
}

- (void)readAndResetCuePeaksL:(float *)cueL
                            R:(float *)cueR {
    if (cueL) *cueL = BitsToFloat(atomic_exchange_explicit(&_peakCueLBits, 0, memory_order_relaxed));
    if (cueR) *cueR = BitsToFloat(atomic_exchange_explicit(&_peakCueRBits, 0, memory_order_relaxed));
}

- (OSStatus)processStereoBufferInL:(const float *)inL
                               inR:(const float *)inR
                              outL:(float *)outL
                              outR:(float *)outR
                        frameCount:(UInt32)frames {
    if (!inL || !inR || !outL || !outR) return paramErr;
    return RenderChainInternal(self, inL, inR, outL, outR, frames);
}

- (OSStatus)processFourChannelInMainL:(const float *)inMainL
                              inMainR:(const float *)inMainR
                               inCueL:(const float *)inCueL
                               inCueR:(const float *)inCueR
                             outMainL:(float *)outMainL
                             outMainR:(float *)outMainR
                              outCueL:(float *)outCueL
                              outCueR:(float *)outCueR
                           frameCount:(UInt32)frames {
    if (!inMainL || !inMainR || !inCueL || !inCueR ||
        !outMainL || !outMainR || !outCueL || !outCueR) {
        return paramErr;
    }
    OSStatus st = RenderChainInternal(self, inMainL, inMainR, outMainL, outMainR, frames);
    if (st == noErr) {
        ProcessCueCleanInternal(self, inCueL, inCueR, outCueL, outCueR, frames);
    }
    return st;
}

- (BOOL)allocateInputABLForChannels:(UInt32)channels {
    free(_inABL);
    free(_inABLStorage);
    _inABL = NULL;
    _inABLStorage = NULL;
    _inABLChannels = 0;

    if (channels == 0) return NO;
    size_t ablSize = offsetof(AudioBufferList, mBuffers) + channels * sizeof(AudioBuffer);
    _inABL = (AudioBufferList *)calloc(1, ablSize);
    _inABLStorage = calloc((size_t)channels * kAUHostMaxFrames, sizeof(float));
    if (!_inABL || !_inABLStorage) {
        free(_inABL);
        free(_inABLStorage);
        _inABL = NULL;
        _inABLStorage = NULL;
        return NO;
    }
    _inABLChannels = channels;
    return YES;
}

static NSError *MakeCoreAudioError(NSString *message, OSStatus status) {
    return [NSError errorWithDomain:@"SimpleAUHost.AudioEngine"
                               code:status
                           userInfo:@{ NSLocalizedDescriptionKey: [NSString stringWithFormat:@"%@ (OSStatus %d)", message, (int)status] }];
}

static AudioStreamBasicDescription MakeNonInterleavedFloatFormat(Float64 sampleRate, UInt32 channels) {
    AudioStreamBasicDescription fmt;
    memset(&fmt, 0, sizeof(fmt));
    fmt.mSampleRate = sampleRate;
    fmt.mFormatID = kAudioFormatLinearPCM;
    fmt.mFormatFlags = kAudioFormatFlagIsFloat
                     | kAudioFormatFlagsNativeEndian
                     | kAudioFormatFlagIsPacked
                     | kAudioFormatFlagIsNonInterleaved;
    fmt.mBytesPerPacket = sizeof(float);
    fmt.mFramesPerPacket = 1;
    fmt.mBytesPerFrame = sizeof(float);
    fmt.mChannelsPerFrame = channels;
    fmt.mBitsPerChannel = 32;
    return fmt;
}

static AudioComponentInstance CreateAUHALUnit(OSStatus *outStatus) {
    AudioComponentDescription desc;
    desc.componentType = kAudioUnitType_Output;
    desc.componentSubType = kAudioUnitSubType_HALOutput;
    desc.componentManufacturer = kAudioUnitManufacturer_Apple;
    desc.componentFlags = 0;
    desc.componentFlagsMask = 0;

    AudioComponent comp = AudioComponentFindNext(NULL, &desc);
    if (!comp) {
        if (outStatus) *outStatus = -1;
        return NULL;
    }
    AudioComponentInstance unit = NULL;
    OSStatus st = AudioComponentInstanceNew(comp, &unit);
    if (outStatus) *outStatus = st;
    return (st == noErr) ? unit : NULL;
}

- (BOOL)startWithError:(NSError **)error {
    [self stop];

    if (_inputDeviceID == kAudioObjectUnknown || _outputDeviceID == kAudioObjectUnknown) {
        if (error) *error = MakeCoreAudioError(@"Invalid input or output audio device", kAudioHardwareBadDeviceError);
        return NO;
    }

    _inputOffset = _inputChannelOffset;
    _outputOffset = _outputChannelOffset;
    _cueInOffset = _cueInputChannelOffset;
    _cueOutOffset = _cueOutputChannelOffset;
    _bufferFrames = (_bufferFrameSize >= 16 && _bufferFrameSize <= kAUHostMaxFrames) ? _bufferFrameSize : 256;
    _sampleTime = 0;

    memset(_ringMainL, 0, kRingFrames * sizeof(float));
    memset(_ringMainR, 0, kRingFrames * sizeof(float));
    memset(_ringCueL, 0, kRingFrames * sizeof(float));
    memset(_ringCueR, 0, kRingFrames * sizeof(float));
    atomic_store_explicit(&_ringWritePos, 0, memory_order_release);
    atomic_store_explicit(&_ringReadPos, 0, memory_order_release);
    _ringReadFrac = 0.0;
    _lastOutL = 0.0f;
    _lastOutR = 0.0f;
    _lastCueL = 0.0f;
    _lastCueR = 0.0f;

    memset(_cueDelayL, 0, kCueDelayRingFrames * sizeof(float));
    memset(_cueDelayR, 0, kCueDelayRingFrames * sizeof(float));
    _cueDelayWritePos = 0;

    UInt32 maxFrames = kAUHostMaxFrames;

    if (_inputDeviceID == _outputDeviceID) {
        /* Single-Device Duplex Mode */
        _isDuplex = YES;
        AudioDeviceID devID = _inputDeviceID;
        UInt32 inCh = QueryDeviceChannelCount(devID, kAudioObjectPropertyScopeInput);
        UInt32 outCh = QueryDeviceChannelCount(devID, kAudioObjectPropertyScopeOutput);
        if (inCh == 0 || outCh == 0) {
            if (error) *error = MakeCoreAudioError(@"Selected duplex device must have both input and output channels", kAudioDeviceUnsupportedFormatError);
            return NO;
        }
        TrySetDeviceBufferSize(devID, _bufferFrames);
        Float64 sr = QueryDeviceSampleRate(devID);
        _inSampleRate = sr;
        _outSampleRate = sr;
        _duplexInChannels = inCh;
        _duplexOutChannels = outCh;

        if (![self allocateInputABLForChannels:inCh]) {
            if (error) *error = MakeCoreAudioError(@"Failed to allocate input audio buffers", memFullErr);
            return NO;
        }

        OSStatus st = noErr;
        _duplexUnit = CreateAUHALUnit(&st);
        if (!_duplexUnit) {
            if (error) *error = MakeCoreAudioError(@"Failed to create duplex AUHAL unit", st);
            return NO;
        }

        UInt32 enable = 1;
        st = AudioUnitSetProperty(_duplexUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &enable, sizeof(enable));
        if (st == noErr) st = AudioUnitSetProperty(_duplexUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &enable, sizeof(enable));
        if (st == noErr) st = AudioUnitSetProperty(_duplexUnit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &devID, sizeof(devID));
        if (st == noErr) st = AudioUnitSetProperty(_duplexUnit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxFrames, sizeof(maxFrames));

        AudioStreamBasicDescription inFmt = MakeNonInterleavedFloatFormat(sr, inCh);
        AudioStreamBasicDescription outFmt = MakeNonInterleavedFloatFormat(sr, outCh);
        if (st == noErr) st = AudioUnitSetProperty(_duplexUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &inFmt, sizeof(inFmt));
        if (st == noErr) st = AudioUnitSetProperty(_duplexUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &outFmt, sizeof(outFmt));

        AURenderCallbackStruct cb = { DuplexRenderCallback, (__bridge void *)self };
        if (st == noErr) st = AudioUnitSetProperty(_duplexUnit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb, sizeof(cb));
        if (st == noErr) st = AudioUnitInitialize(_duplexUnit);
        if (st == noErr) st = AudioOutputUnitStart(_duplexUnit);

        if (st != noErr) {
            [self stop];
            if (error) *error = MakeCoreAudioError(@"Failed to start duplex audio unit", st);
            return NO;
        }
    } else {
        /* Dual-Device Mode */
        _isDuplex = NO;
        UInt32 inCh = QueryDeviceChannelCount(_inputDeviceID, kAudioObjectPropertyScopeInput);
        UInt32 outCh = QueryDeviceChannelCount(_outputDeviceID, kAudioObjectPropertyScopeOutput);
        if (inCh == 0) {
            if (error) *error = MakeCoreAudioError(@"Selected input device has no input channels", kAudioDeviceUnsupportedFormatError);
            return NO;
        }
        if (outCh == 0) {
            if (error) *error = MakeCoreAudioError(@"Selected output device has no output channels", kAudioDeviceUnsupportedFormatError);
            return NO;
        }

        TrySetDeviceBufferSize(_inputDeviceID, _bufferFrames);
        TrySetDeviceBufferSize(_outputDeviceID, _bufferFrames);

        _inSampleRate = QueryDeviceSampleRate(_inputDeviceID);
        _outSampleRate = QueryDeviceSampleRate(_outputDeviceID);
        _dualInChannels = inCh;
        _dualOutChannels = outCh;

        if (![self allocateInputABLForChannels:inCh]) {
            if (error) *error = MakeCoreAudioError(@"Failed to allocate input audio buffers", memFullErr);
            return NO;
        }

        OSStatus st = noErr;
        _inputUnit = CreateAUHALUnit(&st);
        if (!_inputUnit) {
            if (error) *error = MakeCoreAudioError(@"Failed to create input AUHAL unit", st);
            return NO;
        }

        UInt32 enable = 1;
        UInt32 disable = 0;
        AudioDeviceID inDev = _inputDeviceID;
        st = AudioUnitSetProperty(_inputUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &enable, sizeof(enable));
        if (st == noErr) st = AudioUnitSetProperty(_inputUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &disable, sizeof(disable));
        if (st == noErr) st = AudioUnitSetProperty(_inputUnit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &inDev, sizeof(inDev));
        if (st == noErr) st = AudioUnitSetProperty(_inputUnit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxFrames, sizeof(maxFrames));

        AudioStreamBasicDescription inFmt = MakeNonInterleavedFloatFormat(_inSampleRate, inCh);
        if (st == noErr) st = AudioUnitSetProperty(_inputUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &inFmt, sizeof(inFmt));

        AURenderCallbackStruct inCB = { DualInputCallback, (__bridge void *)self };
        if (st == noErr) st = AudioUnitSetProperty(_inputUnit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &inCB, sizeof(inCB));
        if (st == noErr) st = AudioUnitInitialize(_inputUnit);
        if (st != noErr) {
            [self stop];
            if (error) *error = MakeCoreAudioError(@"Failed to initialize input audio unit", st);
            return NO;
        }

        _outputUnit = CreateAUHALUnit(&st);
        if (!_outputUnit) {
            [self stop];
            if (error) *error = MakeCoreAudioError(@"Failed to create output AUHAL unit", st);
            return NO;
        }

        AudioDeviceID outDev = _outputDeviceID;
        st = AudioUnitSetProperty(_outputUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &disable, sizeof(disable));
        if (st == noErr) st = AudioUnitSetProperty(_outputUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &enable, sizeof(enable));
        if (st == noErr) st = AudioUnitSetProperty(_outputUnit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &outDev, sizeof(outDev));
        if (st == noErr) st = AudioUnitSetProperty(_outputUnit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxFrames, sizeof(maxFrames));

        AudioStreamBasicDescription outFmt = MakeNonInterleavedFloatFormat(_outSampleRate, outCh);
        if (st == noErr) st = AudioUnitSetProperty(_outputUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &outFmt, sizeof(outFmt));

        AURenderCallbackStruct outCB = { DualOutputCallback, (__bridge void *)self };
        if (st == noErr) st = AudioUnitSetProperty(_outputUnit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &outCB, sizeof(outCB));
        if (st == noErr) st = AudioUnitInitialize(_outputUnit);
        if (st == noErr) st = AudioOutputUnitStart(_inputUnit);
        if (st == noErr) st = AudioOutputUnitStart(_outputUnit);

        if (st != noErr) {
            [self stop];
            if (error) *error = MakeCoreAudioError(@"Failed to start dual-device audio units", st);
            return NO;
        }
    }

    atomic_store_explicit(&_running, true, memory_order_release);
    return YES;
}

- (void)stop {
    atomic_store_explicit(&_running, false, memory_order_release);

    if (_duplexUnit) {
        AudioOutputUnitStop(_duplexUnit);
        AudioUnitUninitialize(_duplexUnit);
        AudioComponentInstanceDispose(_duplexUnit);
        _duplexUnit = NULL;
    }
    if (_inputUnit) {
        AudioOutputUnitStop(_inputUnit);
        AudioUnitUninitialize(_inputUnit);
        AudioComponentInstanceDispose(_inputUnit);
        _inputUnit = NULL;
    }
    if (_outputUnit) {
        AudioOutputUnitStop(_outputUnit);
        AudioUnitUninitialize(_outputUnit);
        AudioComponentInstanceDispose(_outputUnit);
        _outputUnit = NULL;
    }
    atomic_store_explicit(&_peakInLBits, 0, memory_order_relaxed);
    atomic_store_explicit(&_peakInRBits, 0, memory_order_relaxed);
    atomic_store_explicit(&_peakOutLBits, 0, memory_order_relaxed);
    atomic_store_explicit(&_peakOutRBits, 0, memory_order_relaxed);
    atomic_store_explicit(&_peakCueLBits, 0, memory_order_relaxed);
    atomic_store_explicit(&_peakCueRBits, 0, memory_order_relaxed);
}

@end
