#ifndef BuiltInDSP_h
#define BuiltInDSP_h

#import <Foundation/Foundation.h>
#import <stdint.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, BuiltInDSPType) {
    BuiltInDSPTypeDenoiser = 0,
    BuiltInDSPTypeDynamicEQ = 1,
    BuiltInDSPTypeBusCompressor = 2,
    BuiltInDSPTypeMonoUtility = 3
};

typedef NS_ENUM(NSInteger, BuiltInMonoMode) {
    BuiltInMonoModeStereo = 0,
    BuiltInMonoModeMonoSum = 1,
    BuiltInMonoModeLeftToMono = 2,
    BuiltInMonoModeRightToMono = 3,
    BuiltInMonoModeMonoToLeft = 4,
    BuiltInMonoModeMonoToRight = 5,
    BuiltInMonoModeMidOnly = 6,
    BuiltInMonoModeSideOnly = 7
};

static const NSUInteger kDenoiserBandCount = 5;
static const NSUInteger kDynamicEQBandCount = 4;

@interface BuiltInDSPProcessor : NSObject

@property (nonatomic, readonly) BuiltInDSPType dspType;
@property (nonatomic, readonly) NSString *displayName;
@property (nonatomic, readonly) NSString *typeKey;
@property (nonatomic, readonly) double sampleRate;

- (instancetype)initWithType:(BuiltInDSPType)type sampleRate:(double)sampleRate;
+ (nullable BuiltInDSPProcessor *)processorWithTypeKey:(NSString *)typeKey sampleRate:(double)sampleRate;

- (void)setSampleRate:(double)sampleRate;
- (void)reset;

- (NSDictionary<NSString *, NSNumber *> *)exportParameters;
- (void)importParameters:(NSDictionary<NSString *, NSNumber *> *)params;

#pragma mark - Denoiser (5-band LR4 Downward Expander)

@property (nonatomic, assign) float denoiserThresholdDB;
@property (nonatomic, assign) float denoiserRangeDB;
@property (nonatomic, assign) float denoiserAttackMs;
@property (nonatomic, assign) float denoiserReleaseMs;
@property (nonatomic, assign) float denoiserHPFHz;
@property (nonatomic, assign) float denoiserLPFHz;
@property (nonatomic, assign) BOOL denoiserLearnActive;

- (void)setDenoiserBandTrimDB:(float)db atBand:(NSUInteger)band;
- (float)denoiserBandTrimDBAtBand:(NSUInteger)band;
- (void)resetDenoiserBandTrims;
- (void)readDenoiserMeterBand:(NSUInteger)band
                      levelDB:(float *)levelDB
                  reductionDB:(float *)reductionDB;

#pragma mark - Dynamic EQ (4-band Parametric + Dynamic + HPF/LPF)

@property (nonatomic, assign) BOOL eqHPFEnabled;
@property (nonatomic, assign) float eqHPFHz;
@property (nonatomic, assign) BOOL eqLPFEnabled;
@property (nonatomic, assign) float eqLPFHz;

- (void)setEQBand:(NSUInteger)band enabled:(BOOL)enabled;
- (BOOL)eqBandEnabled:(NSUInteger)band;
- (void)setEQBand:(NSUInteger)band filterType:(NSInteger)type;
- (NSInteger)eqBandFilterType:(NSUInteger)band;
- (void)setEQBand:(NSUInteger)band freqHz:(float)hz;
- (float)eqBandFreqHz:(NSUInteger)band;
- (void)setEQBand:(NSUInteger)band q:(float)q;
- (float)eqBandQ:(NSUInteger)band;
- (void)setEQBand:(NSUInteger)band gainDB:(float)db;
- (float)eqBandGainDB:(NSUInteger)band;
- (void)setEQBand:(NSUInteger)band dynEnabled:(BOOL)enabled;
- (BOOL)eqBandDynEnabled:(NSUInteger)band;
- (void)setEQBand:(NSUInteger)band dynThresholdDB:(float)db;
- (float)eqBandDynThresholdDB:(NSUInteger)band;
- (void)setEQBand:(NSUInteger)band dynRatio:(float)ratio;
- (float)eqBandDynRatio:(NSUInteger)band;
- (void)setEQBand:(NSUInteger)band dynAttackMs:(float)ms;
- (float)eqBandDynAttackMs:(NSUInteger)band;
- (void)setEQBand:(NSUInteger)band dynReleaseMs:(float)ms;
- (float)eqBandDynReleaseMs:(NSUInteger)band;
- (void)setEQBand:(NSUInteger)band dynAuto:(BOOL)enabled;
- (BOOL)eqBandDynAuto:(NSUInteger)band;
- (void)setEQBand:(NSUInteger)band dynAutoOffsetDB:(float)db;
- (float)eqBandDynAutoOffsetDB:(NSUInteger)band;

- (float)eqBandDynamicGainDB:(NSUInteger)band;
- (float)eqBandSidechainLevelDB:(NSUInteger)band;
- (float)eqBandEffectiveThresholdDB:(NSUInteger)band;
- (float)eqSongReferenceDB;
- (float)eqMagnitudeDBAtFrequency:(double)freqHz includeDynamic:(BOOL)includeDynamic;

/// Computes a 2048-point Hann-windowed FFT of the recent Dynamic EQ post-EQ
/// audio and writes `binCount` log-spaced magnitudes (20 Hz..20 kHz) in dBFS
/// (-90..0 dB, with +3 dB/oct tilt anchored at 1 kHz) into `outBins`.
- (void)computeEQSpectrumDBInto:(float *)outBins binCount:(NSUInteger)binCount;

#pragma mark - Bus Compressor (Dual-Stage Peak + RMS)

@property (nonatomic, assign) float compThresholdDB;
@property (nonatomic, assign) float compRatio;
@property (nonatomic, assign) float compKneeDB;
@property (nonatomic, assign) float compAttackMs;
@property (nonatomic, assign) float compPeakReleaseMs;
@property (nonatomic, assign) float compRMSReleaseMs;
@property (nonatomic, assign) float compCrestDB;
@property (nonatomic, assign) float compSidechainHPFHz;
@property (nonatomic, assign) float compStereoLink;
@property (nonatomic, assign) float compMakeupDB;
@property (nonatomic, assign) float compDryWet;

- (void)readCompMetersInDB:(float *)inDB
                     outDB:(float *)outDB
           gainReductionDB:(float *)grDB;

#pragma mark - Mono Utility (Routing + Width + Bass Mono)

@property (nonatomic, assign) BuiltInMonoMode monoMode;
@property (nonatomic, assign) float monoWidth;
@property (nonatomic, assign) BOOL monoBassMonoEnabled;
@property (nonatomic, assign) float monoBassMonoFreqHz;
@property (nonatomic, assign) float monoGainTrimDB;
@property (nonatomic, assign) BOOL monoInvertL;
@property (nonatomic, assign) BOOL monoInvertR;
@property (nonatomic, assign) BOOL monoSwapLR;
@property (nonatomic, assign) float monoOutputGainDB;

- (void)readMonoMetersCorrelation:(float *)corr
                           outLDB:(float *)outLDB
                           outRDB:(float *)outRDB;

@end

/// Real-time safe, lock-free, allocation-free stereo in-place DSP entry point.
void BuiltInDSPProcessStereo(BuiltInDSPProcessor *processor,
                             float *bufL,
                             float *bufR,
                             UInt32 frames);

NS_ASSUME_NONNULL_END

#endif /* BuiltInDSP_h */
