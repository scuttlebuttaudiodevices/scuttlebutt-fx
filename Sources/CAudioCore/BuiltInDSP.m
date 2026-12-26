#import "BuiltInDSP.h"
#import <Accelerate/Accelerate.h>
#import <stdatomic.h>
#import <math.h>
#import <stdlib.h>
#import <string.h>

enum {
    kEQFFTLog2 = 11,
    kEQFFTSize = 2048,
    kEQFFTHalf = 1024
};

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

static inline uint32_t DSPFloatToBits(float v) {
    uint32_t b = 0;
    memcpy(&b, &v, sizeof(b));
    return b;
}

static inline float DSPBitsToFloat(uint32_t b) {
    float v = 0.0f;
    memcpy(&v, &b, sizeof(v));
    return v;
}

static inline float DSPClamp(float v, float lo, float hi) {
    return (v < lo) ? lo : ((v > hi) ? hi : v);
}

static inline float DSPDBToLin(float db) {
    return powf(10.0f, db * 0.05f);
}

static inline float DSPLinToDB(float lin) {
    if (lin < 1e-6f) return -120.0f;
    return 20.0f * log10f(lin);
}

static inline float DSPLoadFloat(_Atomic uint32_t *a) {
    return DSPBitsToFloat(atomic_load_explicit(a, memory_order_relaxed));
}

static inline void DSPStoreFloat(_Atomic uint32_t *a, float v) {
    atomic_store_explicit(a, DSPFloatToBits(v), memory_order_relaxed);
}

static inline float DSPTimeCoeff(float ms, double sr) {
    float clamped = (ms < 0.1f) ? 0.1f : ms;
    return expf(-1.0f / (float)(clamped * 0.001 * sr));
}

#pragma mark - Biquad (TDF-II)

typedef struct {
    double b0, b1, b2, a1, a2;
    double z1L, z2L;
    double z1R, z2R;
} DSPBiquad;

static inline void BiquadReset(DSPBiquad *bq) {
    bq->z1L = bq->z2L = 0.0;
    bq->z1R = bq->z2R = 0.0;
}

static inline void BiquadIdentity(DSPBiquad *bq) {
    bq->b0 = 1.0; bq->b1 = 0.0; bq->b2 = 0.0;
    bq->a1 = 0.0; bq->a2 = 0.0;
}

static inline void BiquadCopyCoeffs(DSPBiquad *dst, const DSPBiquad *src) {
    dst->b0 = src->b0; dst->b1 = src->b1; dst->b2 = src->b2;
    dst->a1 = src->a1; dst->a2 = src->a2;
}

static inline void BiquadProcess(DSPBiquad *bq, float *l, float *r) {
    double xL = (double)(*l);
    double yL = bq->b0 * xL + bq->z1L;
    bq->z1L = bq->b1 * xL - bq->a1 * yL + bq->z2L;
    bq->z2L = bq->b2 * xL - bq->a2 * yL;
    *l = (float)yL;

    double xR = (double)(*r);
    double yR = bq->b0 * xR + bq->z1R;
    bq->z1R = bq->b1 * xR - bq->a1 * yR + bq->z2R;
    bq->z2R = bq->b2 * xR - bq->a2 * yR;
    *r = (float)yR;
}

static inline float BiquadProcessMono(DSPBiquad *bq, float x) {
    double xd = (double)x;
    double yd = bq->b0 * xd + bq->z1L;
    bq->z1L = bq->b1 * xd - bq->a1 * yd + bq->z2L;
    bq->z2L = bq->b2 * xd - bq->a2 * yd;
    return (float)yd;
}

static void BiquadSetLP(DSPBiquad *bq, double freq, double q, double sr) {
    freq = (freq < 10.0) ? 10.0 : ((freq > sr * 0.48) ? sr * 0.48 : freq);
    double w0 = 2.0 * M_PI * freq / sr;
    double cosw = cos(w0);
    double sinw = sin(w0);
    double alpha = sinw / (2.0 * q);
    double invA0 = 1.0 / (1.0 + alpha);
    bq->b0 = (1.0 - cosw) * 0.5 * invA0;
    bq->b1 = (1.0 - cosw) * invA0;
    bq->b2 = (1.0 - cosw) * 0.5 * invA0;
    bq->a1 = (-2.0 * cosw) * invA0;
    bq->a2 = (1.0 - alpha) * invA0;
}

static void BiquadSetHP(DSPBiquad *bq, double freq, double q, double sr) {
    freq = (freq < 10.0) ? 10.0 : ((freq > sr * 0.48) ? sr * 0.48 : freq);
    double w0 = 2.0 * M_PI * freq / sr;
    double cosw = cos(w0);
    double sinw = sin(w0);
    double alpha = sinw / (2.0 * q);
    double invA0 = 1.0 / (1.0 + alpha);
    bq->b0 = (1.0 + cosw) * 0.5 * invA0;
    bq->b1 = -(1.0 + cosw) * invA0;
    bq->b2 = (1.0 + cosw) * 0.5 * invA0;
    bq->a1 = (-2.0 * cosw) * invA0;
    bq->a2 = (1.0 - alpha) * invA0;
}

static void BiquadSetAP2(DSPBiquad *bq, double freq, double q, double sr) {
    freq = (freq < 10.0) ? 10.0 : ((freq > sr * 0.48) ? sr * 0.48 : freq);
    double w0 = 2.0 * M_PI * freq / sr;
    double cosw = cos(w0);
    double sinw = sin(w0);
    double alpha = sinw / (2.0 * q);
    double invA0 = 1.0 / (1.0 + alpha);
    bq->b0 = (1.0 - alpha) * invA0;
    bq->b1 = (-2.0 * cosw) * invA0;
    bq->b2 = (1.0 + alpha) * invA0;
    bq->a1 = (-2.0 * cosw) * invA0;
    bq->a2 = (1.0 - alpha) * invA0;
}

static void BiquadSetBP(DSPBiquad *bq, double freq, double q, double sr) {
    freq = (freq < 10.0) ? 10.0 : ((freq > sr * 0.48) ? sr * 0.48 : freq);
    double w0 = 2.0 * M_PI * freq / sr;
    double cosw = cos(w0);
    double sinw = sin(w0);
    double alpha = sinw / (2.0 * q);
    double invA0 = 1.0 / (1.0 + alpha);
    bq->b0 = alpha * invA0;
    bq->b1 = 0.0;
    bq->b2 = -alpha * invA0;
    bq->a1 = (-2.0 * cosw) * invA0;
    bq->a2 = (1.0 - alpha) * invA0;
}

static void BiquadSetBell(DSPBiquad *bq, double freq, double q, double gainDB, double sr) {
    if (fabs(gainDB) < 0.001) {
        BiquadIdentity(bq);
        return;
    }
    freq = (freq < 15.0) ? 15.0 : ((freq > sr * 0.48) ? sr * 0.48 : freq);
    q = (q < 0.1) ? 0.1 : ((q > 18.0) ? 18.0 : q);
    double A = pow(10.0, gainDB / 40.0);
    double w0 = 2.0 * M_PI * freq / sr;
    double cosw = cos(w0);
    double sinw = sin(w0);
    double alpha = sinw / (2.0 * q);
    double invA0 = 1.0 / (1.0 + alpha / A);
    bq->b0 = (1.0 + alpha * A) * invA0;
    bq->b1 = (-2.0 * cosw) * invA0;
    bq->b2 = (1.0 - alpha * A) * invA0;
    bq->a1 = (-2.0 * cosw) * invA0;
    bq->a2 = (1.0 - alpha / A) * invA0;
}

static void BiquadSetLowShelf(DSPBiquad *bq, double freq, double q, double gainDB, double sr) {
    if (fabs(gainDB) < 0.001) {
        BiquadIdentity(bq);
        return;
    }
    freq = (freq < 15.0) ? 15.0 : ((freq > sr * 0.48) ? sr * 0.48 : freq);
    q = (q < 0.2) ? 0.2 : ((q > 4.0) ? 4.0 : q);
    double A = pow(10.0, gainDB / 40.0);
    double w0 = 2.0 * M_PI * freq / sr;
    double cosw = cos(w0);
    double sinw = sin(w0);
    double alpha = sinw / (2.0 * q);
    double twoSqrtAAlpha = 2.0 * sqrt(A) * alpha;
    double invA0 = 1.0 / ((A + 1.0) + (A - 1.0) * cosw + twoSqrtAAlpha);
    bq->b0 = (A * ((A + 1.0) - (A - 1.0) * cosw + twoSqrtAAlpha)) * invA0;
    bq->b1 = (2.0 * A * ((A - 1.0) - (A + 1.0) * cosw)) * invA0;
    bq->b2 = (A * ((A + 1.0) - (A - 1.0) * cosw - twoSqrtAAlpha)) * invA0;
    bq->a1 = (-2.0 * ((A - 1.0) + (A + 1.0) * cosw)) * invA0;
    bq->a2 = ((A + 1.0) + (A - 1.0) * cosw - twoSqrtAAlpha) * invA0;
}

static void BiquadSetHighShelf(DSPBiquad *bq, double freq, double q, double gainDB, double sr) {
    if (fabs(gainDB) < 0.001) {
        BiquadIdentity(bq);
        return;
    }
    freq = (freq < 15.0) ? 15.0 : ((freq > sr * 0.48) ? sr * 0.48 : freq);
    q = (q < 0.2) ? 0.2 : ((q > 4.0) ? 4.0 : q);
    double A = pow(10.0, gainDB / 40.0);
    double w0 = 2.0 * M_PI * freq / sr;
    double cosw = cos(w0);
    double sinw = sin(w0);
    double alpha = sinw / (2.0 * q);
    double twoSqrtAAlpha = 2.0 * sqrt(A) * alpha;
    double invA0 = 1.0 / ((A + 1.0) - (A - 1.0) * cosw + twoSqrtAAlpha);
    bq->b0 = (A * ((A + 1.0) + (A - 1.0) * cosw + twoSqrtAAlpha)) * invA0;
    bq->b1 = (-2.0 * A * ((A - 1.0) + (A + 1.0) * cosw)) * invA0;
    bq->b2 = (A * ((A + 1.0) + (A - 1.0) * cosw - twoSqrtAAlpha)) * invA0;
    bq->a1 = (2.0 * ((A - 1.0) - (A + 1.0) * cosw)) * invA0;
    bq->a2 = ((A + 1.0) - (A - 1.0) * cosw - twoSqrtAAlpha) * invA0;
}

static double BiquadMagnitudeSq(const DSPBiquad *bq, double freqHz, double sr) {
    double w = 2.0 * M_PI * freqHz / sr;
    double c1 = cos(w), s1 = sin(w);
    double c2 = cos(2.0 * w), s2 = sin(2.0 * w);
    double numRe = bq->b0 + bq->b1 * c1 + bq->b2 * c2;
    double numIm = -(bq->b1 * s1 + bq->b2 * s2);
    double denRe = 1.0 + bq->a1 * c1 + bq->a2 * c2;
    double denIm = -(bq->a1 * s1 + bq->a2 * s2);
    double numSq = numRe * numRe + numIm * numIm;
    double denSq = denRe * denRe + denIm * denIm;
    return (denSq > 1e-18) ? (numSq / denSq) : 1.0;
}

static void BiquadSetEQ(DSPBiquad *bq, NSInteger type, double freq, double q, double gainDB, double sr) {
    if (type == 1) {
        BiquadSetLowShelf(bq, freq, q, gainDB, sr);
    } else if (type == 2) {
        BiquadSetHighShelf(bq, freq, q, gainDB, sr);
    } else {
        BiquadSetBell(bq, freq, q, gainDB, sr);
    }
}

#pragma mark - LR4 Filter Pair

typedef struct {
    DSPBiquad s1;
    DSPBiquad s2;
} DSPLR4;

static inline void LR4Reset(DSPLR4 *f) {
    BiquadReset(&f->s1);
    BiquadReset(&f->s2);
}

static inline void LR4SetLP(DSPLR4 *f, double freq, double sr) {
    const double q = 0.7071067811865476;
    BiquadSetLP(&f->s1, freq, q, sr);
    BiquadCopyCoeffs(&f->s2, &f->s1);
}

static inline void LR4SetHP(DSPLR4 *f, double freq, double sr) {
    const double q = 0.7071067811865476;
    BiquadSetHP(&f->s1, freq, q, sr);
    BiquadCopyCoeffs(&f->s2, &f->s1);
}

static inline void LR4Process(DSPLR4 *f, float *l, float *r) {
    BiquadProcess(&f->s1, l, r);
    BiquadProcess(&f->s2, l, r);
}

#pragma mark - BuiltInDSPProcessor State

static const double kDenoiserXoverFreqs[4] = { 200.0, 1000.0, 3500.0, 8000.0 };

@interface BuiltInDSPProcessor () {
@public
    BuiltInDSPType _dspType;
    double _sampleRate;
    _Atomic uint32_t _paramGeneration;
    uint32_t _lastAudioGeneration;

    /* ---- Denoiser Parameters & State ---- */
    _Atomic uint32_t _dnThreshDB;
    _Atomic uint32_t _dnRangeDB;
    _Atomic uint32_t _dnAttackMs;
    _Atomic uint32_t _dnReleaseMs;
    _Atomic uint32_t _dnHPFHz;
    _Atomic uint32_t _dnLPFHz;
    _Atomic bool _dnLearnActive;
    _Atomic uint32_t _dnBandTrimDB[5];
    _Atomic uint32_t _dnMeterLevelDB[5];
    _Atomic uint32_t _dnMeterGRDB[5];

    DSPBiquad _dnInHPF;
    DSPBiquad _dnInLPF;
    float _dnLastHPFHz;
    float _dnLastLPFHz;
    /* Phase-matched recursive 5-band LR4 tree */
    DSPLR4 _dnLP1000, _dnHP1000;
    DSPLR4 _dnLP200, _dnHP200;
    DSPLR4 _dnLP3500, _dnHP3500;
    DSPLR4 _dnLP8000, _dnHP8000;
    /* AP2 phase compensators so sum of all 5 bands = AP2(200)*AP2(1k)*AP2(3.5k)*AP2(8k) */
    DSPBiquad _dnAP3500_0, _dnAP8000_0;
    DSPBiquad _dnAP3500_1, _dnAP8000_1;
    DSPBiquad _dnAP200_2, _dnAP8000_2;
    DSPBiquad _dnAP200_3;
    DSPBiquad _dnAP200_4;
    float _dnEnv[5];
    float _dnGain[5];
    float _dnLearnPeak[5];
    bool _dnWasLearning;

    /* ---- Dynamic EQ Parameters & State ---- */
    _Atomic bool _eqHPFEnabled;
    _Atomic uint32_t _eqHPFHz;
    _Atomic bool _eqLPFEnabled;
    _Atomic uint32_t _eqLPFHz;

    _Atomic bool _eqBandEnabled[4];
    _Atomic int32_t _eqBandType[4];
    _Atomic uint32_t _eqBandFreq[4];
    _Atomic uint32_t _eqBandQ[4];
    _Atomic uint32_t _eqBandGain[4];
    _Atomic bool _eqBandDynEnabled[4];
    _Atomic uint32_t _eqBandDynThresh[4];
    _Atomic uint32_t _eqBandDynRatio[4];
    _Atomic uint32_t _eqBandDynAttack[4];
    _Atomic uint32_t _eqBandDynRelease[4];
    _Atomic bool _eqBandDynAuto[4];
    _Atomic uint32_t _eqBandDynAutoOffset[4];
    _Atomic uint32_t _eqBandDynGainMeter[4];
    _Atomic uint32_t _eqBandSCLevelMeter[4];
    _Atomic uint32_t _eqSongRefMeterDB;
    _Atomic bool _eqSongRefActive;

    DSPBiquad _eqHPF;
    DSPBiquad _eqLPF;
    DSPBiquad _eqAudioBQ[4];
    DSPBiquad _eqSCBQ[4];
    float _eqSCEnv[4];
    float _eqDynGainDB[4];
    float _eqSongGateSq;
    float _eqSongRefSq;
    uint32_t _eqSongActiveSamples;
    uint32_t _eqSongSilentSamples;
    uint32_t _eqUpdateCounter;

    /* Lock-free post-EQ capture ring buffer + pre-allocated vDSP FFT state */
    float _eqScopeBuf[kEQFFTSize];
    _Atomic uint32_t _eqScopeWritePos;
    FFTSetup _eqFFTSetup;
    float *_eqHannWindow;
    float *_eqFFTTemp;
    float *_eqFFTReal;
    float *_eqFFTImag;

    /* ---- Bus Compressor Parameters & State ---- */
    _Atomic uint32_t _cpThreshDB;
    _Atomic uint32_t _cpRatio;
    _Atomic uint32_t _cpKneeDB;
    _Atomic uint32_t _cpAttackMs;
    _Atomic uint32_t _cpPeakReleaseMs;
    _Atomic uint32_t _cpRMSReleaseMs;
    _Atomic uint32_t _cpCrestDB;
    _Atomic uint32_t _cpSCHPFHz;
    _Atomic uint32_t _cpStereoLink;
    _Atomic uint32_t _cpMakeupDB;
    _Atomic uint32_t _cpDryWet;

    _Atomic uint32_t _cpMeterInDB;
    _Atomic uint32_t _cpMeterOutDB;
    _Atomic uint32_t _cpMeterGRDB;

    DSPBiquad _cpSCHPF;
    float _cpLastSCHPFHz;
    float _cpPeakEnvL, _cpPeakEnvR;
    float _cpRMSEnvSqL, _cpRMSEnvSqR;
    float _cpSmoothGRDB;

    /* ---- Mono Utility Parameters & State ---- */
    _Atomic int32_t _mnMode;
    _Atomic uint32_t _mnWidth;
    _Atomic bool _mnBassMonoEnabled;
    _Atomic uint32_t _mnBassMonoFreqHz;
    _Atomic uint32_t _mnGainTrimDB;
    _Atomic bool _mnInvertL;
    _Atomic bool _mnInvertR;
    _Atomic bool _mnSwapLR;
    _Atomic uint32_t _mnOutputGainDB;

    _Atomic uint32_t _mnMeterCorr;
    _Atomic uint32_t _mnMeterOutLDB;
    _Atomic uint32_t _mnMeterOutRDB;

    DSPLR4 _mnBassLP;
    DSPLR4 _mnBassHP;
    float _mnLastBassFreq;
    float _mnCorrDot, _mnCorrEL, _mnCorrER;
}
@end

static void ConfigureDenoiserFilters(BuiltInDSPProcessor *p) {
    double sr = p->_sampleRate;
    const double q = 0.7071067811865476;
    LR4SetLP(&p->_dnLP200,  kDenoiserXoverFreqs[0], sr);
    LR4SetHP(&p->_dnHP200,  kDenoiserXoverFreqs[0], sr);
    LR4SetLP(&p->_dnLP1000, kDenoiserXoverFreqs[1], sr);
    LR4SetHP(&p->_dnHP1000, kDenoiserXoverFreqs[1], sr);
    LR4SetLP(&p->_dnLP3500, kDenoiserXoverFreqs[2], sr);
    LR4SetHP(&p->_dnHP3500, kDenoiserXoverFreqs[2], sr);
    LR4SetLP(&p->_dnLP8000, kDenoiserXoverFreqs[3], sr);
    LR4SetHP(&p->_dnHP8000, kDenoiserXoverFreqs[3], sr);

    BiquadSetAP2(&p->_dnAP3500_0, kDenoiserXoverFreqs[2], q, sr);
    BiquadSetAP2(&p->_dnAP8000_0, kDenoiserXoverFreqs[3], q, sr);
    BiquadCopyCoeffs(&p->_dnAP3500_1, &p->_dnAP3500_0);
    BiquadCopyCoeffs(&p->_dnAP8000_1, &p->_dnAP8000_0);

    BiquadSetAP2(&p->_dnAP200_2,  kDenoiserXoverFreqs[0], q, sr);
    BiquadCopyCoeffs(&p->_dnAP8000_2, &p->_dnAP8000_0);
    BiquadCopyCoeffs(&p->_dnAP200_3,  &p->_dnAP200_2);
    BiquadCopyCoeffs(&p->_dnAP200_4,  &p->_dnAP200_2);

    float hpf = DSPLoadFloat(&p->_dnHPFHz);
    float lpf = DSPLoadFloat(&p->_dnLPFHz);
    BiquadSetHP(&p->_dnInHPF, hpf, q, sr);
    BiquadSetLP(&p->_dnInLPF, lpf, q, sr);
    p->_dnLastHPFHz = hpf;
    p->_dnLastLPFHz = lpf;
}

static void ConfigureDynamicEQFilters(BuiltInDSPProcessor *p) {
    double sr = p->_sampleRate;
    const double q = 0.7071067811865476;
    BiquadSetHP(&p->_eqHPF, DSPLoadFloat(&p->_eqHPFHz), q, sr);
    BiquadSetLP(&p->_eqLPF, DSPLoadFloat(&p->_eqLPFHz), q, sr);

    for (int b = 0; b < 4; ++b) {
        BOOL enabled = atomic_load_explicit(&p->_eqBandEnabled[b], memory_order_relaxed);
        NSInteger type = atomic_load_explicit(&p->_eqBandType[b], memory_order_relaxed);
        float freq = DSPLoadFloat(&p->_eqBandFreq[b]);
        float bqQ = DSPLoadFloat(&p->_eqBandQ[b]);
        float gain = DSPLoadFloat(&p->_eqBandGain[b]) + p->_eqDynGainDB[b];
        if (enabled) {
            BiquadSetEQ(&p->_eqAudioBQ[b], type, freq, bqQ, gain, sr);
        } else {
            BiquadIdentity(&p->_eqAudioBQ[b]);
        }
        if (type == 1) {
            BiquadSetLP(&p->_eqSCBQ[b], freq * 1.25, q, sr);
        } else if (type == 2) {
            BiquadSetHP(&p->_eqSCBQ[b], freq * 0.8, q, sr);
        } else {
            BiquadSetBP(&p->_eqSCBQ[b], freq, DSPClamp(bqQ, 0.5f, 4.0f), sr);
        }
    }
}

static void ConfigureCompFilters(BuiltInDSPProcessor *p) {
    float hz = DSPLoadFloat(&p->_cpSCHPFHz);
    BiquadSetHP(&p->_cpSCHPF, hz, 0.7071067811865476, p->_sampleRate);
    p->_cpLastSCHPFHz = hz;
}

static void ConfigureMonoFilters(BuiltInDSPProcessor *p) {
    float hz = DSPLoadFloat(&p->_mnBassMonoFreqHz);
    LR4SetLP(&p->_mnBassLP, hz, p->_sampleRate);
    LR4SetHP(&p->_mnBassHP, hz, p->_sampleRate);
    p->_mnLastBassFreq = hz;
}

#pragma mark - Real-Time DSP Processing

static void ProcessDenoiser(BuiltInDSPProcessor *p, float *bufL, float *bufR, UInt32 frames) {
    double sr = p->_sampleRate;
    float globalThresh = DSPLoadFloat(&p->_dnThreshDB);
    float rangeDB = DSPLoadFloat(&p->_dnRangeDB);
    float attackCoeff = DSPTimeCoeff(DSPLoadFloat(&p->_dnAttackMs), sr);
    float releaseCoeff = DSPTimeCoeff(DSPLoadFloat(&p->_dnReleaseMs), sr);
    float hpfHz = DSPLoadFloat(&p->_dnHPFHz);
    float lpfHz = DSPLoadFloat(&p->_dnLPFHz);
    BOOL learning = atomic_load_explicit(&p->_dnLearnActive, memory_order_relaxed);

    if (fabsf(hpfHz - p->_dnLastHPFHz) > 0.5f) {
        BiquadSetHP(&p->_dnInHPF, hpfHz, 0.7071067811865476, sr);
        p->_dnLastHPFHz = hpfHz;
    }
    if (fabsf(lpfHz - p->_dnLastLPFHz) > 0.5f) {
        BiquadSetLP(&p->_dnInLPF, lpfHz, 0.7071067811865476, sr);
        p->_dnLastLPFHz = lpfHz;
    }

    if (learning && !p->_dnWasLearning) {
        for (int b = 0; b < 5; ++b) p->_dnLearnPeak[b] = 0.0f;
    }
    p->_dnWasLearning = learning ? true : false;

    float bandThresh[5];
    float bandPeak[5] = {0};
    float bandMaxGR[5] = {0};
    for (int b = 0; b < 5; ++b) {
        bandThresh[b] = globalThresh + DSPLoadFloat(&p->_dnBandTrimDB[b]);
    }

    const BOOL useHPF = (hpfHz > 21.0f);
    const BOOL useLPF = (lpfHz < 19900.0f);
    const float kneeWidth = 6.0f;
    const float slope = 0.6f; /* 2.5:1 downward expansion */

    for (UInt32 i = 0; i < frames; ++i) {
        float xL = bufL[i];
        float xR = bufR[i];
        if (useHPF) BiquadProcess(&p->_dnInHPF, &xL, &xR);
        if (useLPF) BiquadProcess(&p->_dnInLPF, &xL, &xR);

        /* Tree split: 1 kHz first */
        float loL = xL, loR = xR;
        float hiL = xL, hiR = xR;
        LR4Process(&p->_dnLP1000, &loL, &loR);
        LR4Process(&p->_dnHP1000, &hiL, &hiR);

        /* Low branch split at 200 Hz -> bands 0, 1 */
        float b0L = loL, b0R = loR;
        float b1L = loL, b1R = loR;
        LR4Process(&p->_dnLP200, &b0L, &b0R);
        LR4Process(&p->_dnHP200, &b1L, &b1R);
        BiquadProcess(&p->_dnAP3500_0, &b0L, &b0R);
        BiquadProcess(&p->_dnAP8000_0, &b0L, &b0R);
        BiquadProcess(&p->_dnAP3500_1, &b1L, &b1R);
        BiquadProcess(&p->_dnAP8000_1, &b1L, &b1R);

        /* High branch split at 3.5 kHz -> band 2, upper */
        float b2L = hiL, b2R = hiR;
        float upL = hiL, upR = hiR;
        LR4Process(&p->_dnLP3500, &b2L, &b2R);
        LR4Process(&p->_dnHP3500, &upL, &upR);
        BiquadProcess(&p->_dnAP200_2, &b2L, &b2R);
        BiquadProcess(&p->_dnAP8000_2, &b2L, &b2R);

        /* Upper branch split at 8 kHz -> bands 3, 4 */
        float b3L = upL, b3R = upR;
        float b4L = upL, b4R = upR;
        LR4Process(&p->_dnLP8000, &b3L, &b3R);
        LR4Process(&p->_dnHP8000, &b4L, &b4R);
        BiquadProcess(&p->_dnAP200_3, &b3L, &b3R);
        BiquadProcess(&p->_dnAP200_4, &b4L, &b4R);

        float bandsL[5] = { b0L, b1L, b2L, b3L, b4L };
        float bandsR[5] = { b0R, b1R, b2R, b3R, b4R };

        float sumL = 0.0f;
        float sumR = 0.0f;

        for (int b = 0; b < 5; ++b) {
            float det = fmaxf(fabsf(bandsL[b]), fabsf(bandsR[b]));
            if (det > bandPeak[b]) bandPeak[b] = det;

            if (det > p->_dnEnv[b]) {
                p->_dnEnv[b] = attackCoeff * p->_dnEnv[b] + (1.0f - attackCoeff) * det;
            } else {
                p->_dnEnv[b] = releaseCoeff * p->_dnEnv[b] + (1.0f - releaseCoeff) * det;
            }

            if (learning) {
                p->_dnLearnPeak[b] = 0.9995f * p->_dnLearnPeak[b] + 0.0005f * fmaxf(det, p->_dnLearnPeak[b]);
                sumL += bandsL[b];
                sumR += bandsR[b];
                continue;
            }

            float levelDB = DSPLinToDB(p->_dnEnv[b]);
            float th = bandThresh[b];
            float targetGRDB = 0.0f;
            if (levelDB < th + kneeWidth * 0.5f) {
                float delta = th - levelDB;
                if (levelDB > th - kneeWidth * 0.5f) {
                    float t = (th + kneeWidth * 0.5f - levelDB) / kneeWidth;
                    targetGRDB = -slope * t * t * (kneeWidth * 0.5f);
                } else {
                    targetGRDB = -slope * (delta + kneeWidth * 0.5f);
                }
                if (targetGRDB < rangeDB) targetGRDB = rangeDB;
            }
            if (targetGRDB < bandMaxGR[b]) bandMaxGR[b] = targetGRDB;

            float targetGain = DSPDBToLin(targetGRDB);
            float coeff = (targetGain > p->_dnGain[b]) ? attackCoeff : releaseCoeff;
            p->_dnGain[b] = coeff * p->_dnGain[b] + (1.0f - coeff) * targetGain;

            sumL += bandsL[b] * p->_dnGain[b];
            sumR += bandsR[b] * p->_dnGain[b];
        }

        bufL[i] = sumL;
        bufR[i] = sumR;
    }

    if (learning) {
        for (int b = 0; b < 5; ++b) {
            float floorDB = DSPLinToDB(p->_dnLearnPeak[b]);
            float trim = DSPClamp(floorDB - globalThresh + 3.0f, -24.0f, 24.0f);
            DSPStoreFloat(&p->_dnBandTrimDB[b], trim);
        }
    }

    for (int b = 0; b < 5; ++b) {
        DSPStoreFloat(&p->_dnMeterLevelDB[b], DSPClamp(DSPLinToDB(bandPeak[b]), -60.0f, 6.0f));
        DSPStoreFloat(&p->_dnMeterGRDB[b], learning ? 0.0f : bandMaxGR[b]);
    }
}

static void ProcessDynamicEQ(BuiltInDSPProcessor *p, float *bufL, float *bufR, UInt32 frames) {
    double sr = p->_sampleRate;
    uint32_t gen = atomic_load_explicit(&p->_paramGeneration, memory_order_relaxed);
    if (gen != p->_lastAudioGeneration) {
        ConfigureDynamicEQFilters(p);
        p->_lastAudioGeneration = gen;
    }

    BOOL hpfOn = atomic_load_explicit(&p->_eqHPFEnabled, memory_order_relaxed);
    BOOL lpfOn = atomic_load_explicit(&p->_eqLPFEnabled, memory_order_relaxed);

    BOOL bandOn[4], bandDyn[4], dynAuto[4];
    NSInteger bandType[4];
    float bandFreq[4], bandQ[4], bandGain[4];
    float dynThresh[4], dynAutoOff[4], dynRatio[4], dynAtkC[4], dynRelC[4];
    for (int b = 0; b < 4; ++b) {
        bandOn[b] = atomic_load_explicit(&p->_eqBandEnabled[b], memory_order_relaxed);
        bandDyn[b] = atomic_load_explicit(&p->_eqBandDynEnabled[b], memory_order_relaxed);
        dynAuto[b] = atomic_load_explicit(&p->_eqBandDynAuto[b], memory_order_relaxed);
        bandType[b] = atomic_load_explicit(&p->_eqBandType[b], memory_order_relaxed);
        bandFreq[b] = DSPLoadFloat(&p->_eqBandFreq[b]);
        bandQ[b] = DSPLoadFloat(&p->_eqBandQ[b]);
        bandGain[b] = DSPLoadFloat(&p->_eqBandGain[b]);
        dynThresh[b] = DSPLoadFloat(&p->_eqBandDynThresh[b]);
        dynAutoOff[b] = DSPLoadFloat(&p->_eqBandDynAutoOffset[b]);
        dynRatio[b] = fmaxf(1.0f, DSPLoadFloat(&p->_eqBandDynRatio[b]));
        dynAtkC[b] = DSPTimeCoeff(DSPLoadFloat(&p->_eqBandDynAttack[b]), sr);
        dynRelC[b] = DSPTimeCoeff(DSPLoadFloat(&p->_eqBandDynRelease[b]), sr);
    }

    float gateC = DSPTimeCoeff(80.0f, sr);
    float songRefC = DSPTimeCoeff(1500.0f, sr);
    const uint32_t warmupSamples = (uint32_t)(0.25 * sr);
    const uint32_t silenceResetSamples = (uint32_t)(0.5 * sr);

    for (UInt32 i = 0; i < frames; ++i) {
        float xL = bufL[i];
        float xR = bufR[i];
        if (hpfOn) BiquadProcess(&p->_eqHPF, &xL, &xR);
        if (lpfOn) BiquadProcess(&p->_eqLPF, &xL, &xR);

        /* Sidechain detectors before audio biquads */
        float scMono = 0.5f * (xL + xR);
        float monoSq = scMono * scMono;
        p->_eqSongGateSq = gateC * p->_eqSongGateSq + (1.0f - gateC) * monoSq;
        /* Active music gate: > -48 dBFS (10^(-48/10) ≈ 1.5849e-5) */
        if (p->_eqSongGateSq > 1.5849e-5f) {
            p->_eqSongSilentSamples = 0;
            if (p->_eqSongActiveSamples < warmupSamples) {
                p->_eqSongRefSq = gateC * p->_eqSongRefSq + (1.0f - gateC) * monoSq;
                p->_eqSongActiveSamples++;
            } else {
                p->_eqSongRefSq = songRefC * p->_eqSongRefSq + (1.0f - songRefC) * monoSq;
            }
        } else {
            if (p->_eqSongSilentSamples < silenceResetSamples) {
                p->_eqSongSilentSamples++;
            } else {
                /* Re-arm fast lock-on for the next song after >0.5 s pause */
                p->_eqSongActiveSamples = 0;
            }
        }
        /* Peak-aligned broadband song reference (+3.0103 dB aligns sine RMS to _eqSCEnv peak scale) */
        float songRefDB = (p->_eqSongRefSq >= 1e-6f) ? (10.0f * log10f(p->_eqSongRefSq) + 3.0103f) : -18.0f;

        BOOL refreshCoeffs = ((p->_eqUpdateCounter++ & 15) == 0);
        for (int b = 0; b < 4; ++b) {
            if (!bandOn[b] || !bandDyn[b]) {
                p->_eqSCEnv[b] = 0.0f;
                p->_eqDynGainDB[b] = 0.0f;
                if (refreshCoeffs && bandOn[b]) {
                    BiquadSetEQ(&p->_eqAudioBQ[b], bandType[b], bandFreq[b], bandQ[b], bandGain[b], sr);
                }
                continue;
            }
            float filtered = BiquadProcessMono(&p->_eqSCBQ[b], scMono);
            float det = fabsf(filtered);
            if (det > p->_eqSCEnv[b]) {
                p->_eqSCEnv[b] = dynAtkC[b] * p->_eqSCEnv[b] + (1.0f - dynAtkC[b]) * det;
            } else {
                p->_eqSCEnv[b] = dynRelC[b] * p->_eqSCEnv[b] + (1.0f - dynRelC[b]) * det;
            }
            if (refreshCoeffs) {
                float envDB = DSPLinToDB(p->_eqSCEnv[b]);
                float effThresh = dynAuto[b]
                    ? DSPClamp(songRefDB + dynAutoOff[b], -42.0f, -2.0f)
                    : dynThresh[b];
                float over = envDB - effThresh;
                float targetDynDB = 0.0f;
                if (over > 0.0f) {
                    targetDynDB = -over * (1.0f - 1.0f / dynRatio[b]);
                    if (targetDynDB < -24.0f) targetDynDB = -24.0f;
                }
                p->_eqDynGainDB[b] = targetDynDB;
                BiquadSetEQ(&p->_eqAudioBQ[b], bandType[b], bandFreq[b], bandQ[b], bandGain[b] + targetDynDB, sr);
            }
        }

        for (int b = 0; b < 4; ++b) {
            if (bandOn[b]) {
                BiquadProcess(&p->_eqAudioBQ[b], &xL, &xR);
            }
        }

        bufL[i] = xL;
        bufR[i] = xR;

        uint32_t wPos = atomic_load_explicit(&p->_eqScopeWritePos, memory_order_relaxed);
        p->_eqScopeBuf[(wPos + i) & (kEQFFTSize - 1)] = 0.5f * (xL + xR);
    }

    uint32_t wPos = atomic_load_explicit(&p->_eqScopeWritePos, memory_order_relaxed);
    atomic_store_explicit(&p->_eqScopeWritePos, wPos + frames, memory_order_release);

    float finalSongRefDB = (p->_eqSongRefSq >= 1e-6f) ? (10.0f * log10f(p->_eqSongRefSq) + 3.0103f) : -18.0f;
    atomic_store_explicit(&p->_eqSongRefActive, p->_eqSongRefSq >= 1e-6f, memory_order_relaxed);
    DSPStoreFloat(&p->_eqSongRefMeterDB, DSPClamp(finalSongRefDB, -72.0f, 0.0f));
    for (int b = 0; b < 4; ++b) {
        DSPStoreFloat(&p->_eqBandDynGainMeter[b], p->_eqDynGainDB[b]);
        DSPStoreFloat(&p->_eqBandSCLevelMeter[b], DSPClamp(DSPLinToDB(p->_eqSCEnv[b]), -72.0f, 0.0f));
    }
}

static inline float SoftKneeGR(float levelDB, float threshDB, float ratio, float kneeDB) {
    if (ratio <= 1.001f) return 0.0f;
    float slope = 1.0f - 1.0f / ratio;
    if (kneeDB > 0.1f && levelDB > (threshDB - kneeDB * 0.5f) && levelDB < (threshDB + kneeDB * 0.5f)) {
        float x = levelDB - threshDB + kneeDB * 0.5f;
        return -slope * (x * x) / (2.0f * kneeDB);
    }
    if (levelDB >= threshDB) {
        return -slope * (levelDB - threshDB);
    }
    return 0.0f;
}

static void ProcessBusCompressor(BuiltInDSPProcessor *p, float *bufL, float *bufR, UInt32 frames) {
    double sr = p->_sampleRate;
    float threshDB = DSPLoadFloat(&p->_cpThreshDB);
    float ratio = fmaxf(1.0f, DSPLoadFloat(&p->_cpRatio));
    float kneeDB = fmaxf(0.0f, DSPLoadFloat(&p->_cpKneeDB));
    float atkC = DSPTimeCoeff(DSPLoadFloat(&p->_cpAttackMs), sr);
    float peakRelC = DSPTimeCoeff(DSPLoadFloat(&p->_cpPeakReleaseMs), sr);
    float rmsRelC = DSPTimeCoeff(DSPLoadFloat(&p->_cpRMSReleaseMs), sr);
    float crestDB = DSPClamp(DSPLoadFloat(&p->_cpCrestDB), 0.0f, 12.0f);
    float scHPFHz = DSPLoadFloat(&p->_cpSCHPFHz);
    float link = DSPClamp(DSPLoadFloat(&p->_cpStereoLink), 0.0f, 1.0f);
    float makeupLin = DSPDBToLin(DSPLoadFloat(&p->_cpMakeupDB));
    float mix = DSPClamp(DSPLoadFloat(&p->_cpDryWet), 0.0f, 1.0f);
    float rmsWinC = DSPTimeCoeff(30.0f, sr);

    if (fabsf(scHPFHz - p->_cpLastSCHPFHz) > 0.5f) {
        BiquadSetHP(&p->_cpSCHPF, scHPFHz, 0.7071067811865476, sr);
        p->_cpLastSCHPFHz = scHPFHz;
    }
    const BOOL useSCHPF = (scHPFHz > 21.0f);

    float inPeak = 0.0f;
    float outPeak = 0.0f;
    float minGRDB = 0.0f;

    for (UInt32 i = 0; i < frames; ++i) {
        float dryL = bufL[i];
        float dryR = bufR[i];
        float dMax = fmaxf(fabsf(dryL), fabsf(dryR));
        if (dMax > inPeak) inPeak = dMax;

        float scL = dryL;
        float scR = dryR;
        if (useSCHPF) {
            BiquadProcess(&p->_cpSCHPF, &scL, &scR);
        }

        float absL = fabsf(scL);
        float absR = fabsf(scR);
        float sqL = scL * scL;
        float sqR = scR * scR;

        /* Dual-stage Peak + RMS detector */
        p->_cpPeakEnvL = (absL > p->_cpPeakEnvL)
            ? (atkC * p->_cpPeakEnvL + (1.0f - atkC) * absL)
            : (peakRelC * p->_cpPeakEnvL + (1.0f - peakRelC) * absL);
        p->_cpPeakEnvR = (absR > p->_cpPeakEnvR)
            ? (atkC * p->_cpPeakEnvR + (1.0f - atkC) * absR)
            : (peakRelC * p->_cpPeakEnvR + (1.0f - peakRelC) * absR);

        p->_cpRMSEnvSqL = rmsWinC * p->_cpRMSEnvSqL + (1.0f - rmsWinC) * sqL;
        p->_cpRMSEnvSqR = rmsWinC * p->_cpRMSEnvSqR + (1.0f - rmsWinC) * sqR;

        float rmsL = sqrtf(fmaxf(0.0f, p->_cpRMSEnvSqL));
        float rmsR = sqrtf(fmaxf(0.0f, p->_cpRMSEnvSqR));

        /* Crest weighting smoothly shifts between RMS and Peak */
        float crestBlend = DSPClamp(crestDB / 12.0f, 0.0f, 1.0f);
        float detL = (1.0f - crestBlend) * p->_cpPeakEnvL + crestBlend * fmaxf(rmsL, p->_cpPeakEnvL * 0.5f);
        float detR = (1.0f - crestBlend) * p->_cpPeakEnvR + crestBlend * fmaxf(rmsR, p->_cpPeakEnvR * 0.5f);

        float linked = fmaxf(detL, detR);
        float envL = link * linked + (1.0f - link) * detL;
        float envR = link * linked + (1.0f - link) * detR;

        float grL = SoftKneeGR(DSPLinToDB(envL), threshDB, ratio, kneeDB);
        float grR = SoftKneeGR(DSPLinToDB(envR), threshDB, ratio, kneeDB);
        float avgGR = 0.5f * (grL + grR);
        if (avgGR < minGRDB) minGRDB = avgGR;

        /* Program-dependent release smoothing */
        float relBlend = (1.0f - crestBlend) * peakRelC + crestBlend * rmsRelC;
        float smC = (avgGR < p->_cpSmoothGRDB) ? atkC : relBlend;
        p->_cpSmoothGRDB = smC * p->_cpSmoothGRDB + (1.0f - smC) * avgGR;

        float gainL = DSPDBToLin(grL) * makeupLin;
        float gainR = DSPDBToLin(grR) * makeupLin;

        float wetL = dryL * gainL;
        float wetR = dryR * gainR;
        float oL = (1.0f - mix) * dryL + mix * wetL;
        float oR = (1.0f - mix) * dryR + mix * wetR;
        float oMax = fmaxf(fabsf(oL), fabsf(oR));
        if (oMax > outPeak) outPeak = oMax;

        bufL[i] = oL;
        bufR[i] = oR;
    }

    DSPStoreFloat(&p->_cpMeterInDB, DSPClamp(DSPLinToDB(inPeak), -60.0f, 6.0f));
    DSPStoreFloat(&p->_cpMeterOutDB, DSPClamp(DSPLinToDB(outPeak), -60.0f, 6.0f));
    DSPStoreFloat(&p->_cpMeterGRDB, minGRDB);
}

static void ProcessMonoUtility(BuiltInDSPProcessor *p, float *bufL, float *bufR, UInt32 frames) {
    BuiltInMonoMode mode = (BuiltInMonoMode)atomic_load_explicit(&p->_mnMode, memory_order_relaxed);
    float width = DSPClamp(DSPLoadFloat(&p->_mnWidth), 0.0f, 1.5f);
    BOOL bassMono = atomic_load_explicit(&p->_mnBassMonoEnabled, memory_order_relaxed);
    float bassFreq = DSPLoadFloat(&p->_mnBassMonoFreqHz);
    float trimLin = DSPDBToLin(DSPLoadFloat(&p->_mnGainTrimDB));
    BOOL invL = atomic_load_explicit(&p->_mnInvertL, memory_order_relaxed);
    BOOL invR = atomic_load_explicit(&p->_mnInvertR, memory_order_relaxed);
    BOOL swap = atomic_load_explicit(&p->_mnSwapLR, memory_order_relaxed);
    float outGain = DSPDBToLin(DSPLoadFloat(&p->_mnOutputGainDB));

    if (fabsf(bassFreq - p->_mnLastBassFreq) > 0.5f) {
        ConfigureMonoFilters(p);
    }

    float peakL = 0.0f;
    float peakR = 0.0f;
    const float corrC = 0.999f;

    for (UInt32 i = 0; i < frames; ++i) {
        float l = bufL[i];
        float r = bufR[i];
        if (invL) l = -l;
        if (invR) r = -r;
        if (swap) { float t = l; l = r; r = t; }

        float oL = l;
        float oR = r;

        switch (mode) {
            case BuiltInMonoModeStereo: {
                if (bassMono) {
                    float loL = l, loR = r;
                    float hiL = l, hiR = r;
                    LR4Process(&p->_mnBassLP, &loL, &loR);
                    LR4Process(&p->_mnBassHP, &hiL, &hiR);
                    float loMono = 0.5f * (loL + loR);
                    float mid = 0.5f * (hiL + hiR);
                    float side = 0.5f * (hiL - hiR) * width;
                    oL = loMono + (mid + side);
                    oR = loMono + (mid - side);
                } else if (fabsf(width - 1.0f) > 0.001f) {
                    float mid = 0.5f * (l + r);
                    float side = 0.5f * (l - r) * width;
                    oL = mid + side;
                    oR = mid - side;
                }
                break;
            }
            case BuiltInMonoModeMonoSum: {
                float m = (l + r) * trimLin;
                oL = m;
                oR = m;
                break;
            }
            case BuiltInMonoModeLeftToMono: {
                oL = l;
                oR = l;
                break;
            }
            case BuiltInMonoModeRightToMono: {
                oL = r;
                oR = r;
                break;
            }
            case BuiltInMonoModeMonoToLeft: {
                oL = (l + r) * trimLin;
                oR = 0.0f;
                break;
            }
            case BuiltInMonoModeMonoToRight: {
                oL = 0.0f;
                oR = (l + r) * trimLin;
                break;
            }
            case BuiltInMonoModeMidOnly: {
                float m = (l + r) * trimLin;
                oL = m;
                oR = m;
                break;
            }
            case BuiltInMonoModeSideOnly: {
                float s = (l - r) * trimLin;
                oL = s;
                oR = -s;
                break;
            }
        }

        oL *= outGain;
        oR *= outGain;
        bufL[i] = oL;
        bufR[i] = oR;

        if (fabsf(oL) > peakL) peakL = fabsf(oL);
        if (fabsf(oR) > peakR) peakR = fabsf(oR);

        // In Stereo mode, show processed output correlation (reflects Width & Bass Mono).
        // In Mono/routing modes, show pre-collapse (post-invert/swap) input correlation
        // so the gauge reveals incoming stereo width & phase cancellation issues live.
        float cL = (mode == BuiltInMonoModeStereo) ? oL : l;
        float cR = (mode == BuiltInMonoModeStereo) ? oR : r;
        p->_mnCorrDot = corrC * p->_mnCorrDot + (1.0f - corrC) * (cL * cR);
        p->_mnCorrEL  = corrC * p->_mnCorrEL  + (1.0f - corrC) * (cL * cL);
        p->_mnCorrER  = corrC * p->_mnCorrER  + (1.0f - corrC) * (cR * cR);
    }

    float denom = sqrtf(fmaxf(1e-12f, p->_mnCorrEL * p->_mnCorrER));
    float corr = (p->_mnCorrEL + p->_mnCorrER > 1e-9f) ? DSPClamp(p->_mnCorrDot / denom, -1.0f, 1.0f) : 0.0f;
    DSPStoreFloat(&p->_mnMeterCorr, corr);
    DSPStoreFloat(&p->_mnMeterOutLDB, DSPClamp(DSPLinToDB(peakL), -60.0f, 6.0f));
    DSPStoreFloat(&p->_mnMeterOutRDB, DSPClamp(DSPLinToDB(peakR), -60.0f, 6.0f));
}

void BuiltInDSPProcessStereo(BuiltInDSPProcessor *processor,
                             float *bufL,
                             float *bufR,
                             UInt32 frames) {
    if (!processor || !bufL || !bufR || frames == 0) return;
    switch (processor->_dspType) {
        case BuiltInDSPTypeDenoiser:
            ProcessDenoiser(processor, bufL, bufR, frames);
            break;
        case BuiltInDSPTypeDynamicEQ:
            ProcessDynamicEQ(processor, bufL, bufR, frames);
            break;
        case BuiltInDSPTypeBusCompressor:
            ProcessBusCompressor(processor, bufL, bufR, frames);
            break;
        case BuiltInDSPTypeMonoUtility:
            ProcessMonoUtility(processor, bufL, bufR, frames);
            break;
    }
}

#pragma mark - BuiltInDSPProcessor Implementation

@implementation BuiltInDSPProcessor

- (instancetype)initWithType:(BuiltInDSPType)type sampleRate:(double)sampleRate {
    self = [super init];
    if (self) {
        _dspType = type;
        _sampleRate = (sampleRate > 8000.0) ? sampleRate : 48000.0;
        atomic_init(&_paramGeneration, 1);
        _lastAudioGeneration = 0;

        /* Denoiser defaults */
        atomic_init(&_dnThreshDB, DSPFloatToBits(-36.0f));
        atomic_init(&_dnRangeDB, DSPFloatToBits(-18.0f));
        atomic_init(&_dnAttackMs, DSPFloatToBits(5.0f));
        atomic_init(&_dnReleaseMs, DSPFloatToBits(120.0f));
        atomic_init(&_dnHPFHz, DSPFloatToBits(20.0f));
        atomic_init(&_dnLPFHz, DSPFloatToBits(20000.0f));
        atomic_init(&_dnLearnActive, false);
        for (int b = 0; b < 5; ++b) {
            atomic_init(&_dnBandTrimDB[b], DSPFloatToBits(0.0f));
            atomic_init(&_dnMeterLevelDB[b], DSPFloatToBits(-60.0f));
            atomic_init(&_dnMeterGRDB[b], DSPFloatToBits(0.0f));
            _dnGain[b] = 1.0f;
            _dnEnv[b] = 0.0f;
            _dnLearnPeak[b] = 0.0f;
        }
        ConfigureDenoiserFilters(self);

        /* Dynamic EQ defaults */
        atomic_init(&_eqHPFEnabled, false);
        atomic_init(&_eqHPFHz, DSPFloatToBits(30.0f));
        atomic_init(&_eqLPFEnabled, false);
        atomic_init(&_eqLPFHz, DSPFloatToBits(18000.0f));

        static const float defFreq[4] = { 80.0f, 350.0f, 2500.0f, 8000.0f };
        static const int32_t defType[4] = { 1, 0, 0, 2 }; /* LowShelf, Bell, Bell, HighShelf */
        static const float defQ[4] = { 0.7f, 1.0f, 1.0f, 0.7f };
        for (int b = 0; b < 4; ++b) {
            atomic_init(&_eqBandEnabled[b], true);
            atomic_init(&_eqBandType[b], defType[b]);
            atomic_init(&_eqBandFreq[b], DSPFloatToBits(defFreq[b]));
            atomic_init(&_eqBandQ[b], DSPFloatToBits(defQ[b]));
            atomic_init(&_eqBandGain[b], DSPFloatToBits(0.0f));
            atomic_init(&_eqBandDynEnabled[b], false);
            atomic_init(&_eqBandDynThresh[b], DSPFloatToBits(-18.0f));
            atomic_init(&_eqBandDynRatio[b], DSPFloatToBits(2.5f));
            atomic_init(&_eqBandDynAttack[b], DSPFloatToBits(10.0f));
            atomic_init(&_eqBandDynRelease[b], DSPFloatToBits(120.0f));
            atomic_init(&_eqBandDynAuto[b], false);
            atomic_init(&_eqBandDynAutoOffset[b], DSPFloatToBits(-6.0f));
            atomic_init(&_eqBandDynGainMeter[b], DSPFloatToBits(0.0f));
            atomic_init(&_eqBandSCLevelMeter[b], DSPFloatToBits(-72.0f));
        }
        atomic_init(&_eqSongRefMeterDB, DSPFloatToBits(-18.0f));
        atomic_init(&_eqSongRefActive, false);
        _eqSongGateSq = 0.0f;
        _eqSongRefSq = 0.0f;
        _eqSongActiveSamples = 0;
        _eqSongSilentSamples = 0;
        ConfigureDynamicEQFilters(self);
        atomic_init(&_eqScopeWritePos, 0);
        memset(_eqScopeBuf, 0, sizeof(_eqScopeBuf));
        if (_dspType == BuiltInDSPTypeDynamicEQ) {
            _eqFFTSetup = vDSP_create_fftsetup(kEQFFTLog2, kFFTRadix2);
            _eqHannWindow = (float *)calloc(kEQFFTSize, sizeof(float));
            _eqFFTTemp = (float *)calloc(kEQFFTSize, sizeof(float));
            _eqFFTReal = (float *)calloc(kEQFFTHalf, sizeof(float));
            _eqFFTImag = (float *)calloc(kEQFFTHalf, sizeof(float));
            if (_eqHannWindow) {
                vDSP_hann_window(_eqHannWindow, kEQFFTSize, vDSP_HANN_NORM);
            }
        }

        /* Bus Compressor defaults */
        atomic_init(&_cpThreshDB, DSPFloatToBits(-14.0f));
        atomic_init(&_cpRatio, DSPFloatToBits(2.0f));
        atomic_init(&_cpKneeDB, DSPFloatToBits(4.0f));
        atomic_init(&_cpAttackMs, DSPFloatToBits(10.0f));
        atomic_init(&_cpPeakReleaseMs, DSPFloatToBits(80.0f));
        atomic_init(&_cpRMSReleaseMs, DSPFloatToBits(250.0f));
        atomic_init(&_cpCrestDB, DSPFloatToBits(6.0f));
        atomic_init(&_cpSCHPFHz, DSPFloatToBits(80.0f));
        atomic_init(&_cpStereoLink, DSPFloatToBits(0.8f));
        atomic_init(&_cpMakeupDB, DSPFloatToBits(0.0f));
        atomic_init(&_cpDryWet, DSPFloatToBits(1.0f));
        atomic_init(&_cpMeterInDB, DSPFloatToBits(-60.0f));
        atomic_init(&_cpMeterOutDB, DSPFloatToBits(-60.0f));
        atomic_init(&_cpMeterGRDB, DSPFloatToBits(0.0f));
        ConfigureCompFilters(self);

        /* Mono Utility defaults */
        atomic_init(&_mnMode, BuiltInMonoModeMonoSum);
        atomic_init(&_mnWidth, DSPFloatToBits(1.0f));
        atomic_init(&_mnBassMonoEnabled, false);
        atomic_init(&_mnBassMonoFreqHz, DSPFloatToBits(120.0f));
        atomic_init(&_mnGainTrimDB, DSPFloatToBits(-3.0f));
        atomic_init(&_mnInvertL, false);
        atomic_init(&_mnInvertR, false);
        atomic_init(&_mnSwapLR, false);
        atomic_init(&_mnOutputGainDB, DSPFloatToBits(0.0f));
        atomic_init(&_mnMeterCorr, DSPFloatToBits(0.0f));
        atomic_init(&_mnMeterOutLDB, DSPFloatToBits(-60.0f));
        atomic_init(&_mnMeterOutRDB, DSPFloatToBits(-60.0f));
        ConfigureMonoFilters(self);
    }
    return self;
}

- (void)dealloc {
    if (_eqFFTSetup) {
        vDSP_destroy_fftsetup(_eqFFTSetup);
        _eqFFTSetup = NULL;
    }
    free(_eqHannWindow);
    free(_eqFFTTemp);
    free(_eqFFTReal);
    free(_eqFFTImag);
}

+ (nullable BuiltInDSPProcessor *)processorWithTypeKey:(NSString *)typeKey sampleRate:(double)sampleRate {
    if ([typeKey isEqualToString:@"denoiser"]) {
        return [[BuiltInDSPProcessor alloc] initWithType:BuiltInDSPTypeDenoiser sampleRate:sampleRate];
    } else if ([typeKey isEqualToString:@"dynamicEQ"]) {
        return [[BuiltInDSPProcessor alloc] initWithType:BuiltInDSPTypeDynamicEQ sampleRate:sampleRate];
    } else if ([typeKey isEqualToString:@"busCompressor"]) {
        return [[BuiltInDSPProcessor alloc] initWithType:BuiltInDSPTypeBusCompressor sampleRate:sampleRate];
    } else if ([typeKey isEqualToString:@"monoUtility"]) {
        return [[BuiltInDSPProcessor alloc] initWithType:BuiltInDSPTypeMonoUtility sampleRate:sampleRate];
    }
    return nil;
}

- (NSString *)displayName {
    switch (_dspType) {
        case BuiltInDSPTypeDenoiser: return @"Scratch Catcher";
        case BuiltInDSPTypeDynamicEQ: return @"EQ Squish";
        case BuiltInDSPTypeBusCompressor: return @"Compressor";
        case BuiltInDSPTypeMonoUtility: return @"Mono";
    }
}

- (NSString *)typeKey {
    switch (_dspType) {
        case BuiltInDSPTypeDenoiser: return @"denoiser";
        case BuiltInDSPTypeDynamicEQ: return @"dynamicEQ";
        case BuiltInDSPTypeBusCompressor: return @"busCompressor";
        case BuiltInDSPTypeMonoUtility: return @"monoUtility";
    }
}

- (void)setSampleRate:(double)sampleRate {
    if (sampleRate < 8000.0) return;
    _sampleRate = sampleRate;
    ConfigureDenoiserFilters(self);
    ConfigureDynamicEQFilters(self);
    ConfigureCompFilters(self);
    ConfigureMonoFilters(self);
    [self reset];
    atomic_fetch_add_explicit(&_paramGeneration, 1, memory_order_relaxed);
}

- (void)reset {
    BiquadReset(&_dnInHPF); BiquadReset(&_dnInLPF);
    LR4Reset(&_dnLP1000); LR4Reset(&_dnHP1000);
    LR4Reset(&_dnLP200);  LR4Reset(&_dnHP200);
    LR4Reset(&_dnLP3500); LR4Reset(&_dnHP3500);
    LR4Reset(&_dnLP8000); LR4Reset(&_dnHP8000);
    BiquadReset(&_dnAP3500_0); BiquadReset(&_dnAP8000_0);
    BiquadReset(&_dnAP3500_1); BiquadReset(&_dnAP8000_1);
    BiquadReset(&_dnAP200_2);  BiquadReset(&_dnAP8000_2);
    BiquadReset(&_dnAP200_3);  BiquadReset(&_dnAP200_4);
    for (int b = 0; b < 5; ++b) { _dnEnv[b] = 0.0f; _dnGain[b] = 1.0f; }

    BiquadReset(&_eqHPF); BiquadReset(&_eqLPF);
    for (int b = 0; b < 4; ++b) {
        BiquadReset(&_eqAudioBQ[b]);
        BiquadReset(&_eqSCBQ[b]);
        _eqSCEnv[b] = 0.0f;
        _eqDynGainDB[b] = 0.0f;
        DSPStoreFloat(&_eqBandDynGainMeter[b], 0.0f);
        DSPStoreFloat(&_eqBandSCLevelMeter[b], -72.0f);
    }
    _eqSongGateSq = 0.0f;
    _eqSongRefSq = 0.0f;
    _eqSongActiveSamples = 0;
    _eqSongSilentSamples = 0;
    atomic_store_explicit(&_eqSongRefActive, false, memory_order_relaxed);
    DSPStoreFloat(&_eqSongRefMeterDB, -18.0f);
    memset(_eqScopeBuf, 0, sizeof(_eqScopeBuf));
    atomic_store_explicit(&_eqScopeWritePos, 0, memory_order_release);

    BiquadReset(&_cpSCHPF);
    _cpPeakEnvL = _cpPeakEnvR = 0.0f;
    _cpRMSEnvSqL = _cpRMSEnvSqR = 0.0f;
    _cpSmoothGRDB = 0.0f;

    LR4Reset(&_mnBassLP); LR4Reset(&_mnBassHP);
    _mnCorrDot = _mnCorrEL = _mnCorrER = 0.0f;
}

#pragma mark - Parameter Accessors: Denoiser

- (float)denoiserThresholdDB { return DSPLoadFloat(&_dnThreshDB); }
- (void)setDenoiserThresholdDB:(float)v { DSPStoreFloat(&_dnThreshDB, DSPClamp(v, -60.0f, 0.0f)); }
- (float)denoiserRangeDB { return DSPLoadFloat(&_dnRangeDB); }
- (void)setDenoiserRangeDB:(float)v { DSPStoreFloat(&_dnRangeDB, DSPClamp(v, -48.0f, 0.0f)); }
- (float)denoiserAttackMs { return DSPLoadFloat(&_dnAttackMs); }
- (void)setDenoiserAttackMs:(float)v { DSPStoreFloat(&_dnAttackMs, DSPClamp(v, 1.0f, 50.0f)); }
- (float)denoiserReleaseMs { return DSPLoadFloat(&_dnReleaseMs); }
- (void)setDenoiserReleaseMs:(float)v { DSPStoreFloat(&_dnReleaseMs, DSPClamp(v, 20.0f, 500.0f)); }
- (float)denoiserHPFHz { return DSPLoadFloat(&_dnHPFHz); }
- (void)setDenoiserHPFHz:(float)v { DSPStoreFloat(&_dnHPFHz, DSPClamp(v, 20.0f, 250.0f)); }
- (float)denoiserLPFHz { return DSPLoadFloat(&_dnLPFHz); }
- (void)setDenoiserLPFHz:(float)v { DSPStoreFloat(&_dnLPFHz, DSPClamp(v, 4000.0f, 20000.0f)); }
- (BOOL)denoiserLearnActive { return atomic_load_explicit(&_dnLearnActive, memory_order_relaxed); }
- (void)setDenoiserLearnActive:(BOOL)v { atomic_store_explicit(&_dnLearnActive, v ? true : false, memory_order_relaxed); }

- (void)setDenoiserBandTrimDB:(float)db atBand:(NSUInteger)band {
    if (band >= 5) return;
    DSPStoreFloat(&_dnBandTrimDB[band], DSPClamp(db, -24.0f, 24.0f));
}
- (float)denoiserBandTrimDBAtBand:(NSUInteger)band {
    if (band >= 5) return 0.0f;
    return DSPLoadFloat(&_dnBandTrimDB[band]);
}
- (void)resetDenoiserBandTrims {
    for (int b = 0; b < 5; ++b) DSPStoreFloat(&_dnBandTrimDB[b], 0.0f);
}
- (void)readDenoiserMeterBand:(NSUInteger)band levelDB:(float *)levelDB reductionDB:(float *)reductionDB {
    if (band >= 5) return;
    if (levelDB) *levelDB = DSPLoadFloat(&_dnMeterLevelDB[band]);
    if (reductionDB) *reductionDB = DSPLoadFloat(&_dnMeterGRDB[band]);
}

#pragma mark - Parameter Accessors: Dynamic EQ

- (BOOL)eqHPFEnabled { return atomic_load_explicit(&_eqHPFEnabled, memory_order_relaxed); }
- (void)setEqHPFEnabled:(BOOL)v { atomic_store_explicit(&_eqHPFEnabled, v ? true : false, memory_order_relaxed); atomic_fetch_add_explicit(&_paramGeneration, 1, memory_order_relaxed); }
- (float)eqHPFHz { return DSPLoadFloat(&_eqHPFHz); }
- (void)setEqHPFHz:(float)v { DSPStoreFloat(&_eqHPFHz, DSPClamp(v, 20.0f, 500.0f)); atomic_fetch_add_explicit(&_paramGeneration, 1, memory_order_relaxed); }
- (BOOL)eqLPFEnabled { return atomic_load_explicit(&_eqLPFEnabled, memory_order_relaxed); }
- (void)setEqLPFEnabled:(BOOL)v { atomic_store_explicit(&_eqLPFEnabled, v ? true : false, memory_order_relaxed); atomic_fetch_add_explicit(&_paramGeneration, 1, memory_order_relaxed); }
- (float)eqLPFHz { return DSPLoadFloat(&_eqLPFHz); }
- (void)setEqLPFHz:(float)v { DSPStoreFloat(&_eqLPFHz, DSPClamp(v, 2000.0f, 20000.0f)); atomic_fetch_add_explicit(&_paramGeneration, 1, memory_order_relaxed); }

- (void)setEQBand:(NSUInteger)b enabled:(BOOL)v { if (b < 4) { atomic_store_explicit(&_eqBandEnabled[b], v ? true : false, memory_order_relaxed); atomic_fetch_add_explicit(&_paramGeneration, 1, memory_order_relaxed); } }
- (BOOL)eqBandEnabled:(NSUInteger)b { return (b < 4) ? atomic_load_explicit(&_eqBandEnabled[b], memory_order_relaxed) : NO; }
- (void)setEQBand:(NSUInteger)b filterType:(NSInteger)t { if (b < 4) { atomic_store_explicit(&_eqBandType[b], (int32_t)t, memory_order_relaxed); atomic_fetch_add_explicit(&_paramGeneration, 1, memory_order_relaxed); } }
- (NSInteger)eqBandFilterType:(NSUInteger)b { return (b < 4) ? atomic_load_explicit(&_eqBandType[b], memory_order_relaxed) : 0; }
- (void)setEQBand:(NSUInteger)b freqHz:(float)hz { if (b < 4) { DSPStoreFloat(&_eqBandFreq[b], DSPClamp(hz, 20.0f, 20000.0f)); atomic_fetch_add_explicit(&_paramGeneration, 1, memory_order_relaxed); } }
- (float)eqBandFreqHz:(NSUInteger)b { return (b < 4) ? DSPLoadFloat(&_eqBandFreq[b]) : 1000.0f; }
- (void)setEQBand:(NSUInteger)b q:(float)q { if (b < 4) { DSPStoreFloat(&_eqBandQ[b], DSPClamp(q, 0.2f, 12.0f)); atomic_fetch_add_explicit(&_paramGeneration, 1, memory_order_relaxed); } }
- (float)eqBandQ:(NSUInteger)b { return (b < 4) ? DSPLoadFloat(&_eqBandQ[b]) : 1.0f; }
- (void)setEQBand:(NSUInteger)b gainDB:(float)db { if (b < 4) { DSPStoreFloat(&_eqBandGain[b], DSPClamp(db, -18.0f, 18.0f)); atomic_fetch_add_explicit(&_paramGeneration, 1, memory_order_relaxed); } }
- (float)eqBandGainDB:(NSUInteger)b { return (b < 4) ? DSPLoadFloat(&_eqBandGain[b]) : 0.0f; }
- (void)setEQBand:(NSUInteger)b dynEnabled:(BOOL)v { if (b < 4) { atomic_store_explicit(&_eqBandDynEnabled[b], v ? true : false, memory_order_relaxed); atomic_fetch_add_explicit(&_paramGeneration, 1, memory_order_relaxed); } }
- (BOOL)eqBandDynEnabled:(NSUInteger)b { return (b < 4) ? atomic_load_explicit(&_eqBandDynEnabled[b], memory_order_relaxed) : NO; }
- (void)setEQBand:(NSUInteger)b dynThresholdDB:(float)db { if (b < 4) DSPStoreFloat(&_eqBandDynThresh[b], DSPClamp(db, -48.0f, 0.0f)); }
- (float)eqBandDynThresholdDB:(NSUInteger)b { return (b < 4) ? DSPLoadFloat(&_eqBandDynThresh[b]) : -18.0f; }
- (void)setEQBand:(NSUInteger)b dynRatio:(float)r { if (b < 4) DSPStoreFloat(&_eqBandDynRatio[b], DSPClamp(r, 1.0f, 10.0f)); }
- (float)eqBandDynRatio:(NSUInteger)b { return (b < 4) ? DSPLoadFloat(&_eqBandDynRatio[b]) : 2.5f; }
- (void)setEQBand:(NSUInteger)b dynAttackMs:(float)ms { if (b < 4) DSPStoreFloat(&_eqBandDynAttack[b], DSPClamp(ms, 1.0f, 100.0f)); }
- (float)eqBandDynAttackMs:(NSUInteger)b { return (b < 4) ? DSPLoadFloat(&_eqBandDynAttack[b]) : 10.0f; }
- (void)setEQBand:(NSUInteger)b dynReleaseMs:(float)ms { if (b < 4) DSPStoreFloat(&_eqBandDynRelease[b], DSPClamp(ms, 20.0f, 500.0f)); }
- (float)eqBandDynReleaseMs:(NSUInteger)b { return (b < 4) ? DSPLoadFloat(&_eqBandDynRelease[b]) : 120.0f; }
- (void)setEQBand:(NSUInteger)b dynAuto:(BOOL)v { if (b < 4) atomic_store_explicit(&_eqBandDynAuto[b], v ? true : false, memory_order_relaxed); }
- (BOOL)eqBandDynAuto:(NSUInteger)b { return (b < 4) ? atomic_load_explicit(&_eqBandDynAuto[b], memory_order_relaxed) : NO; }
- (void)setEQBand:(NSUInteger)b dynAutoOffsetDB:(float)db { if (b < 4) DSPStoreFloat(&_eqBandDynAutoOffset[b], DSPClamp(db, -18.0f, 12.0f)); }
- (float)eqBandDynAutoOffsetDB:(NSUInteger)b { return (b < 4) ? DSPLoadFloat(&_eqBandDynAutoOffset[b]) : -6.0f; }

- (float)eqBandDynamicGainDB:(NSUInteger)b {
    return (b < 4) ? DSPLoadFloat(&_eqBandDynGainMeter[b]) : 0.0f;
}

- (float)eqBandSidechainLevelDB:(NSUInteger)b {
    return (b < 4) ? DSPLoadFloat(&_eqBandSCLevelMeter[b]) : -72.0f;
}

- (float)eqBandEffectiveThresholdDB:(NSUInteger)b {
    if (b >= 4) return -18.0f;
    if (![self eqBandDynAuto:b]) {
        return [self eqBandDynThresholdDB:b];
    }
    BOOL active = atomic_load_explicit(&_eqSongRefActive, memory_order_relaxed);
    float base = active ? DSPLoadFloat(&_eqSongRefMeterDB) : -18.0f;
    return DSPClamp(base + [self eqBandDynAutoOffsetDB:b], -42.0f, -2.0f);
}

- (float)eqSongReferenceDB {
    return DSPLoadFloat(&_eqSongRefMeterDB);
}

- (float)eqMagnitudeDBAtFrequency:(double)freqHz includeDynamic:(BOOL)includeDynamic {
    double magSq = 1.0;
    DSPBiquad tmp;
    if (self.eqHPFEnabled) {
        BiquadSetHP(&tmp, self.eqHPFHz, 0.7071067811865476, _sampleRate);
        magSq *= BiquadMagnitudeSq(&tmp, freqHz, _sampleRate);
    }
    if (self.eqLPFEnabled) {
        BiquadSetLP(&tmp, self.eqLPFHz, 0.7071067811865476, _sampleRate);
        magSq *= BiquadMagnitudeSq(&tmp, freqHz, _sampleRate);
    }
    for (NSUInteger b = 0; b < 4; ++b) {
        if (![self eqBandEnabled:b]) continue;
        double gain = [self eqBandGainDB:b];
        if (includeDynamic && [self eqBandDynEnabled:b]) {
            gain += [self eqBandDynamicGainDB:b];
        }
        BiquadSetEQ(&tmp, [self eqBandFilterType:b], [self eqBandFreqHz:b], [self eqBandQ:b], gain, _sampleRate);
        magSq *= BiquadMagnitudeSq(&tmp, freqHz, _sampleRate);
    }
    return (float)(10.0 * log10(fmax(1e-12, magSq)));
}

- (void)computeEQSpectrumDBInto:(float *)outBins binCount:(NSUInteger)binCount {
    if (!outBins || binCount == 0) return;
    if (!_eqFFTSetup || !_eqHannWindow || !_eqFFTTemp || !_eqFFTReal || !_eqFFTImag) {
        for (NSUInteger i = 0; i < binCount; ++i) outBins[i] = -90.0f;
        return;
    }

    uint32_t wPos = atomic_load_explicit(&_eqScopeWritePos, memory_order_acquire);
    uint32_t start = wPos - kEQFFTSize;
    for (uint32_t i = 0; i < kEQFFTSize; ++i) {
        _eqFFTTemp[i] = _eqScopeBuf[(start + i) & (kEQFFTSize - 1)];
    }

    /* Apply Hann window */
    vDSP_vmul(_eqFFTTemp, 1, _eqHannWindow, 1, _eqFFTTemp, 1, kEQFFTSize);

    /* Pack real data into split complex & run forward real FFT */
    DSPSplitComplex split = { _eqFFTReal, _eqFFTImag };
    vDSP_ctoz((const DSPComplex *)_eqFFTTemp, 2, &split, 1, kEQFFTHalf);
    vDSP_fft_zrip(_eqFFTSetup, &split, 1, kEQFFTLog2, FFT_FORWARD);

    /* Magnitudes normalized so a full-scale sine wave reads ~0 dBFS.
       vDSP_fft_zrip scales by 2x, Hann window coherent gain is 0.5x;
       real-FFT positive-frequency amplitude is |X[k]| * 2 / N. */
    float mags[kEQFFTHalf];
    const float normScale = 2.0f / (float)kEQFFTSize;
    mags[0] = 0.0f;
    for (uint32_t k = 1; k < kEQFFTHalf; ++k) {
        float re = _eqFFTReal[k];
        float im = _eqFFTImag[k];
        mags[k] = sqrtf(re * re + im * im) * normScale;
    }

    const double sr = _sampleRate;
    const double minF = 20.0;
    const double maxF = 20000.0;
    const double logMin = log10(minF);
    const double logMax = log10(maxF);
    const double hzPerBin = sr / (double)kEQFFTSize;

    for (NSUInteger c = 0; c < binCount; ++c) {
        double t0 = (double)c / (double)binCount;
        double t1 = (double)(c + 1) / (double)binCount;
        double fLo = pow(10.0, logMin + t0 * (logMax - logMin));
        double fHi = pow(10.0, logMin + t1 * (logMax - logMin));
        double fCenter = sqrt(fLo * fHi);

        double kLo = fLo / hzPerBin;
        double kHi = fHi / hzPerBin;
        float mag = 0.0f;

        if (kHi - kLo < 1.0) {
            double kc = fCenter / hzPerBin;
            int idx0 = (int)floor(kc);
            int idx1 = idx0 + 1;
            if (idx0 < 1) idx0 = 1;
            if (idx1 >= (int)kEQFFTHalf) idx1 = (int)kEQFFTHalf - 1;
            float frac = (float)(kc - floor(kc));
            mag = mags[idx0] + (mags[idx1] - mags[idx0]) * frac;
        } else {
            int iLo = (int)floor(kLo);
            int iHi = (int)ceil(kHi);
            if (iLo < 1) iLo = 1;
            if (iHi >= (int)kEQFFTHalf) iHi = (int)kEQFFTHalf - 1;
            for (int k = iLo; k <= iHi; ++k) {
                if (mags[k] > mag) mag = mags[k];
            }
        }

        float db = DSPLinToDB(mag);
        /* +3 dB/oct visual tilt anchored at 1 kHz */
        float tilt = (float)(3.0 * log2(fCenter / 1000.0));
        outBins[c] = DSPClamp(db + tilt, -90.0f, 0.0f);
    }
}

#pragma mark - Parameter Accessors: Bus Compressor

- (float)compThresholdDB { return DSPLoadFloat(&_cpThreshDB); }
- (void)setCompThresholdDB:(float)v { DSPStoreFloat(&_cpThreshDB, DSPClamp(v, -40.0f, 0.0f)); }
- (float)compRatio { return DSPLoadFloat(&_cpRatio); }
- (void)setCompRatio:(float)v { DSPStoreFloat(&_cpRatio, DSPClamp(v, 1.0f, 10.0f)); }
- (float)compKneeDB { return DSPLoadFloat(&_cpKneeDB); }
- (void)setCompKneeDB:(float)v { DSPStoreFloat(&_cpKneeDB, DSPClamp(v, 0.0f, 12.0f)); }
- (float)compAttackMs { return DSPLoadFloat(&_cpAttackMs); }
- (void)setCompAttackMs:(float)v { DSPStoreFloat(&_cpAttackMs, DSPClamp(v, 0.5f, 100.0f)); }
- (float)compPeakReleaseMs { return DSPLoadFloat(&_cpPeakReleaseMs); }
- (void)setCompPeakReleaseMs:(float)v { DSPStoreFloat(&_cpPeakReleaseMs, DSPClamp(v, 10.0f, 500.0f)); }
- (float)compRMSReleaseMs { return DSPLoadFloat(&_cpRMSReleaseMs); }
- (void)setCompRMSReleaseMs:(float)v { DSPStoreFloat(&_cpRMSReleaseMs, DSPClamp(v, 50.0f, 1000.0f)); }
- (float)compCrestDB { return DSPLoadFloat(&_cpCrestDB); }
- (void)setCompCrestDB:(float)v { DSPStoreFloat(&_cpCrestDB, DSPClamp(v, 0.0f, 12.0f)); }
- (float)compSidechainHPFHz { return DSPLoadFloat(&_cpSCHPFHz); }
- (void)setCompSidechainHPFHz:(float)v { DSPStoreFloat(&_cpSCHPFHz, DSPClamp(v, 20.0f, 250.0f)); }
- (float)compStereoLink { return DSPLoadFloat(&_cpStereoLink); }
- (void)setCompStereoLink:(float)v { DSPStoreFloat(&_cpStereoLink, DSPClamp(v, 0.0f, 1.0f)); }
- (float)compMakeupDB { return DSPLoadFloat(&_cpMakeupDB); }
- (void)setCompMakeupDB:(float)v { DSPStoreFloat(&_cpMakeupDB, DSPClamp(v, -6.0f, 18.0f)); }
- (float)compDryWet { return DSPLoadFloat(&_cpDryWet); }
- (void)setCompDryWet:(float)v { DSPStoreFloat(&_cpDryWet, DSPClamp(v, 0.0f, 1.0f)); }

- (void)readCompMetersInDB:(float *)inDB outDB:(float *)outDB gainReductionDB:(float *)grDB {
    if (inDB) *inDB = DSPLoadFloat(&_cpMeterInDB);
    if (outDB) *outDB = DSPLoadFloat(&_cpMeterOutDB);
    if (grDB) *grDB = DSPLoadFloat(&_cpMeterGRDB);
}

#pragma mark - Parameter Accessors: Mono Utility

- (BuiltInMonoMode)monoMode { return (BuiltInMonoMode)atomic_load_explicit(&_mnMode, memory_order_relaxed); }
- (void)setMonoMode:(BuiltInMonoMode)v { atomic_store_explicit(&_mnMode, (int32_t)v, memory_order_relaxed); }
- (float)monoWidth { return DSPLoadFloat(&_mnWidth); }
- (void)setMonoWidth:(float)v { DSPStoreFloat(&_mnWidth, DSPClamp(v, 0.0f, 1.5f)); }
- (BOOL)monoBassMonoEnabled { return atomic_load_explicit(&_mnBassMonoEnabled, memory_order_relaxed); }
- (void)setMonoBassMonoEnabled:(BOOL)v { atomic_store_explicit(&_mnBassMonoEnabled, v ? true : false, memory_order_relaxed); }
- (float)monoBassMonoFreqHz { return DSPLoadFloat(&_mnBassMonoFreqHz); }
- (void)setMonoBassMonoFreqHz:(float)v { DSPStoreFloat(&_mnBassMonoFreqHz, DSPClamp(v, 40.0f, 300.0f)); }
- (float)monoGainTrimDB { return DSPLoadFloat(&_mnGainTrimDB); }
- (void)setMonoGainTrimDB:(float)v { DSPStoreFloat(&_mnGainTrimDB, DSPClamp(v, -6.0f, 0.0f)); }
- (BOOL)monoInvertL { return atomic_load_explicit(&_mnInvertL, memory_order_relaxed); }
- (void)setMonoInvertL:(BOOL)v { atomic_store_explicit(&_mnInvertL, v ? true : false, memory_order_relaxed); }
- (BOOL)monoInvertR { return atomic_load_explicit(&_mnInvertR, memory_order_relaxed); }
- (void)setMonoInvertR:(BOOL)v { atomic_store_explicit(&_mnInvertR, v ? true : false, memory_order_relaxed); }
- (BOOL)monoSwapLR { return atomic_load_explicit(&_mnSwapLR, memory_order_relaxed); }
- (void)setMonoSwapLR:(BOOL)v { atomic_store_explicit(&_mnSwapLR, v ? true : false, memory_order_relaxed); }
- (float)monoOutputGainDB { return DSPLoadFloat(&_mnOutputGainDB); }
- (void)setMonoOutputGainDB:(float)v { DSPStoreFloat(&_mnOutputGainDB, DSPClamp(v, -12.0f, 12.0f)); }

- (void)readMonoMetersCorrelation:(float *)corr outLDB:(float *)outLDB outRDB:(float *)outRDB {
    if (corr) *corr = DSPLoadFloat(&_mnMeterCorr);
    if (outLDB) *outLDB = DSPLoadFloat(&_mnMeterOutLDB);
    if (outRDB) *outRDB = DSPLoadFloat(&_mnMeterOutRDB);
}

#pragma mark - Parameter Serialization

- (NSDictionary<NSString *, NSNumber *> *)exportParameters {
    NSMutableDictionary<NSString *, NSNumber *> *d = [NSMutableDictionary dictionary];
    switch (_dspType) {
        case BuiltInDSPTypeDenoiser:
            d[@"thresholdDB"] = @(self.denoiserThresholdDB);
            d[@"rangeDB"] = @(self.denoiserRangeDB);
            d[@"attackMs"] = @(self.denoiserAttackMs);
            d[@"releaseMs"] = @(self.denoiserReleaseMs);
            d[@"hpfHz"] = @(self.denoiserHPFHz);
            d[@"lpfHz"] = @(self.denoiserLPFHz);
            for (NSUInteger b = 0; b < 5; ++b) {
                d[[NSString stringWithFormat:@"trim_%lu", (unsigned long)b]] = @([self denoiserBandTrimDBAtBand:b]);
            }
            break;
        case BuiltInDSPTypeDynamicEQ:
            d[@"hpfEnabled"] = @(self.eqHPFEnabled ? 1 : 0);
            d[@"hpfHz"] = @(self.eqHPFHz);
            d[@"lpfEnabled"] = @(self.eqLPFEnabled ? 1 : 0);
            d[@"lpfHz"] = @(self.eqLPFHz);
            for (NSUInteger b = 0; b < 4; ++b) {
                NSString *p = [NSString stringWithFormat:@"b%lu_", (unsigned long)b];
                d[[p stringByAppendingString:@"en"]] = @([self eqBandEnabled:b] ? 1 : 0);
                d[[p stringByAppendingString:@"type"]] = @([self eqBandFilterType:b]);
                d[[p stringByAppendingString:@"freq"]] = @([self eqBandFreqHz:b]);
                d[[p stringByAppendingString:@"q"]] = @([self eqBandQ:b]);
                d[[p stringByAppendingString:@"gain"]] = @([self eqBandGainDB:b]);
                d[[p stringByAppendingString:@"dynEn"]] = @([self eqBandDynEnabled:b] ? 1 : 0);
                d[[p stringByAppendingString:@"dynTh"]] = @([self eqBandDynThresholdDB:b]);
                d[[p stringByAppendingString:@"dynRat"]] = @([self eqBandDynRatio:b]);
                d[[p stringByAppendingString:@"dynAtk"]] = @([self eqBandDynAttackMs:b]);
                d[[p stringByAppendingString:@"dynRel"]] = @([self eqBandDynReleaseMs:b]);
                d[[p stringByAppendingString:@"dynAuto"]] = @([self eqBandDynAuto:b] ? 1 : 0);
                d[[p stringByAppendingString:@"dynAutoOff"]] = @([self eqBandDynAutoOffsetDB:b]);
            }
            break;
        case BuiltInDSPTypeBusCompressor:
            d[@"thresholdDB"] = @(self.compThresholdDB);
            d[@"ratio"] = @(self.compRatio);
            d[@"kneeDB"] = @(self.compKneeDB);
            d[@"attackMs"] = @(self.compAttackMs);
            d[@"peakReleaseMs"] = @(self.compPeakReleaseMs);
            d[@"rmsReleaseMs"] = @(self.compRMSReleaseMs);
            d[@"crestDB"] = @(self.compCrestDB);
            d[@"scHPFHz"] = @(self.compSidechainHPFHz);
            d[@"stereoLink"] = @(self.compStereoLink);
            d[@"makeupDB"] = @(self.compMakeupDB);
            d[@"dryWet"] = @(self.compDryWet);
            break;
        case BuiltInDSPTypeMonoUtility:
            d[@"mode"] = @((NSInteger)self.monoMode);
            d[@"width"] = @(self.monoWidth);
            d[@"bassMonoEnabled"] = @(self.monoBassMonoEnabled ? 1 : 0);
            d[@"bassMonoFreqHz"] = @(self.monoBassMonoFreqHz);
            d[@"gainTrimDB"] = @(self.monoGainTrimDB);
            d[@"invertL"] = @(self.monoInvertL ? 1 : 0);
            d[@"invertR"] = @(self.monoInvertR ? 1 : 0);
            d[@"swapLR"] = @(self.monoSwapLR ? 1 : 0);
            d[@"outputGainDB"] = @(self.monoOutputGainDB);
            break;
    }
    return d;
}

- (void)importParameters:(NSDictionary<NSString *, NSNumber *> *)params {
    if (!params) return;
    switch (_dspType) {
        case BuiltInDSPTypeDenoiser:
            if (params[@"thresholdDB"]) self.denoiserThresholdDB = params[@"thresholdDB"].floatValue;
            if (params[@"rangeDB"]) self.denoiserRangeDB = params[@"rangeDB"].floatValue;
            if (params[@"attackMs"]) self.denoiserAttackMs = params[@"attackMs"].floatValue;
            if (params[@"releaseMs"]) self.denoiserReleaseMs = params[@"releaseMs"].floatValue;
            if (params[@"hpfHz"]) self.denoiserHPFHz = params[@"hpfHz"].floatValue;
            if (params[@"lpfHz"]) self.denoiserLPFHz = params[@"lpfHz"].floatValue;
            for (NSUInteger b = 0; b < 5; ++b) {
                NSNumber *t = params[[NSString stringWithFormat:@"trim_%lu", (unsigned long)b]];
                if (t) [self setDenoiserBandTrimDB:t.floatValue atBand:b];
            }
            break;
        case BuiltInDSPTypeDynamicEQ:
            if (params[@"hpfEnabled"]) self.eqHPFEnabled = params[@"hpfEnabled"].boolValue;
            if (params[@"hpfHz"]) self.eqHPFHz = params[@"hpfHz"].floatValue;
            if (params[@"lpfEnabled"]) self.eqLPFEnabled = params[@"lpfEnabled"].boolValue;
            if (params[@"lpfHz"]) self.eqLPFHz = params[@"lpfHz"].floatValue;
            for (NSUInteger b = 0; b < 4; ++b) {
                NSString *p = [NSString stringWithFormat:@"b%lu_", (unsigned long)b];
                if (params[[p stringByAppendingString:@"en"]]) [self setEQBand:b enabled:params[[p stringByAppendingString:@"en"]].boolValue];
                if (params[[p stringByAppendingString:@"type"]]) [self setEQBand:b filterType:params[[p stringByAppendingString:@"type"]].integerValue];
                if (params[[p stringByAppendingString:@"freq"]]) [self setEQBand:b freqHz:params[[p stringByAppendingString:@"freq"]].floatValue];
                if (params[[p stringByAppendingString:@"q"]]) [self setEQBand:b q:params[[p stringByAppendingString:@"q"]].floatValue];
                if (params[[p stringByAppendingString:@"gain"]]) [self setEQBand:b gainDB:params[[p stringByAppendingString:@"gain"]].floatValue];
                if (params[[p stringByAppendingString:@"dynEn"]]) [self setEQBand:b dynEnabled:params[[p stringByAppendingString:@"dynEn"]].boolValue];
                if (params[[p stringByAppendingString:@"dynTh"]]) [self setEQBand:b dynThresholdDB:params[[p stringByAppendingString:@"dynTh"]].floatValue];
                if (params[[p stringByAppendingString:@"dynRat"]]) [self setEQBand:b dynRatio:params[[p stringByAppendingString:@"dynRat"]].floatValue];
                if (params[[p stringByAppendingString:@"dynAtk"]]) [self setEQBand:b dynAttackMs:params[[p stringByAppendingString:@"dynAtk"]].floatValue];
                if (params[[p stringByAppendingString:@"dynRel"]]) [self setEQBand:b dynReleaseMs:params[[p stringByAppendingString:@"dynRel"]].floatValue];
                if (params[[p stringByAppendingString:@"dynAuto"]]) [self setEQBand:b dynAuto:params[[p stringByAppendingString:@"dynAuto"]].boolValue];
                if (params[[p stringByAppendingString:@"dynAutoOff"]]) [self setEQBand:b dynAutoOffsetDB:params[[p stringByAppendingString:@"dynAutoOff"]].floatValue];
            }
            break;
        case BuiltInDSPTypeBusCompressor:
            if (params[@"thresholdDB"]) self.compThresholdDB = params[@"thresholdDB"].floatValue;
            if (params[@"ratio"]) self.compRatio = params[@"ratio"].floatValue;
            if (params[@"kneeDB"]) self.compKneeDB = params[@"kneeDB"].floatValue;
            if (params[@"attackMs"]) self.compAttackMs = params[@"attackMs"].floatValue;
            if (params[@"peakReleaseMs"]) self.compPeakReleaseMs = params[@"peakReleaseMs"].floatValue;
            if (params[@"rmsReleaseMs"]) self.compRMSReleaseMs = params[@"rmsReleaseMs"].floatValue;
            if (params[@"crestDB"]) self.compCrestDB = params[@"crestDB"].floatValue;
            if (params[@"scHPFHz"]) self.compSidechainHPFHz = params[@"scHPFHz"].floatValue;
            if (params[@"stereoLink"]) self.compStereoLink = params[@"stereoLink"].floatValue;
            if (params[@"makeupDB"]) self.compMakeupDB = params[@"makeupDB"].floatValue;
            if (params[@"dryWet"]) self.compDryWet = params[@"dryWet"].floatValue;
            break;
        case BuiltInDSPTypeMonoUtility:
            if (params[@"mode"]) self.monoMode = (BuiltInMonoMode)params[@"mode"].integerValue;
            if (params[@"width"]) self.monoWidth = params[@"width"].floatValue;
            if (params[@"bassMonoEnabled"]) self.monoBassMonoEnabled = params[@"bassMonoEnabled"].boolValue;
            if (params[@"bassMonoFreqHz"]) self.monoBassMonoFreqHz = params[@"bassMonoFreqHz"].floatValue;
            if (params[@"gainTrimDB"]) self.monoGainTrimDB = params[@"gainTrimDB"].floatValue;
            if (params[@"invertL"]) self.monoInvertL = params[@"invertL"].boolValue;
            if (params[@"invertR"]) self.monoInvertR = params[@"invertR"].boolValue;
            if (params[@"swapLR"]) self.monoSwapLR = params[@"swapLR"].boolValue;
            if (params[@"outputGainDB"]) self.monoOutputGainDB = params[@"outputGainDB"].floatValue;
            break;
    }
}

@end
