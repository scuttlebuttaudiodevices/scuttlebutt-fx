#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CoreFoundation.h>
#include <dispatch/dispatch.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

#pragma mark - Constants

#define kNumber_Of_Channels     4
#define kRingBufferFrameSize    16384U
#define kStaleReadThreshold     4096U

#define kObjectID_PlugIn        kAudioObjectPlugInObject /* 1 */
#define kObjectID_Device        2
#define kObjectID_Stream_Input  3
#define kObjectID_Stream_Output 4

#define kDeviceName             CFSTR("Scuttlebutt Audio FX 4ch")
#define kDeviceInputStreamName  CFSTR("Scuttlebutt Audio FX 4ch Input")
#define kDeviceOutputStreamName CFSTR("Scuttlebutt Audio FX 4ch Output")
#define kDeviceManufacturer     CFSTR("Scuttlebutt Audio")
#define kDeviceUID              CFSTR("ScuttlebuttAudioFX4ch_UID")
#define kDeviceModelUID         CFSTR("ScuttlebuttAudioFX4ch_ModelUID")
#define kPlugInBundleID         CFSTR("com.scuttlebuttaudio.driver.ScuttlebuttAudioFX4ch")

enum {
    kConfigChange_SampleRate = 1
};

static const Float64 kSupportedSampleRates[] = {
    44100.0,
    48000.0,
    88200.0,
    96000.0,
    176400.0,
    192000.0
};
static const size_t kNumSupportedSampleRates =
    sizeof(kSupportedSampleRates) / sizeof(kSupportedSampleRates[0]);

#pragma mark - Global State

static pthread_mutex_t gStateMutex = PTHREAD_MUTEX_INITIALIZER;
static _Atomic UInt32 gRefCount = 0;
static AudioServerPlugInHostRef gHost = NULL;

static Float64 gCurrentSampleRate = 48000.0;
static _Atomic uint64_t gPendingSampleRateBits = 0;
static Float64 gHostTicksPerFrame = 1.0;
static uint64_t gAnchorHostTime = 0;
static uint64_t gClockSeed = 1;
static mach_timebase_info_data_t gTimebaseInfo = { 1, 1 };

static _Atomic UInt32 gIOClientCount = 0;
static _Atomic uint64_t gLastWriteEndSampleTime = 0;
static Float32 gRingBuffer[kRingBufferFrameSize * kNumber_Of_Channels];

#pragma mark - Helpers

static bool IsSupportedSampleRate(Float64 rate) {
    for (size_t i = 0; i < kNumSupportedSampleRates; ++i) {
        if (rate == kSupportedSampleRates[i]) {
            return true;
        }
    }
    return false;
}

static void UpdateHostTicksPerFrameLocked(Float64 sampleRate) {
    if (gTimebaseInfo.numer == 0 || gTimebaseInfo.denom == 0) {
        mach_timebase_info(&gTimebaseInfo);
    }
    double nanosPerFrame = 1000000000.0 / sampleRate;
    gHostTicksPerFrame = nanosPerFrame * ((double)gTimebaseInfo.denom / (double)gTimebaseInfo.numer);
}

static void FillStreamFormat(AudioStreamBasicDescription* desc, Float64 sampleRate) {
    memset(desc, 0, sizeof(*desc));
    desc->mSampleRate       = sampleRate;
    desc->mFormatID         = kAudioFormatLinearPCM;
    desc->mFormatFlags      = kAudioFormatFlagIsFloat
                            | kAudioFormatFlagsNativeEndian
                            | kAudioFormatFlagIsPacked;
    desc->mBytesPerPacket   = kNumber_Of_Channels * (UInt32)sizeof(Float32);
    desc->mFramesPerPacket  = 1;
    desc->mBytesPerFrame    = kNumber_Of_Channels * (UInt32)sizeof(Float32);
    desc->mChannelsPerFrame = kNumber_Of_Channels;
    desc->mBitsPerChannel   = 32;
}

static Float64 BitsToDouble(uint64_t bits) {
    Float64 value = 0.0;
    memcpy(&value, &bits, sizeof(value));
    return value;
}

static uint64_t DoubleToBits(Float64 value) {
    uint64_t bits = 0;
    memcpy(&bits, &value, sizeof(bits));
    return bits;
}

static void ScheduleSampleRateChange(Float64 newSampleRate) {
    atomic_store_explicit(&gPendingSampleRateBits, DoubleToBits(newSampleRate), memory_order_release);
    AudioServerPlugInHostRef host = gHost;
    if (host != NULL && host->RequestDeviceConfigurationChange != NULL) {
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            host->RequestDeviceConfigurationChange(host, kObjectID_Device, kConfigChange_SampleRate, NULL);
        });
    }
}

static void ZeroRingBufferFrames(uint64_t startSampleTime, uint64_t frameCount) {
    if (frameCount == 0) {
        return;
    }
    if (frameCount >= kRingBufferFrameSize) {
        memset(gRingBuffer, 0, sizeof(gRingBuffer));
        return;
    }
    uint64_t startFrame = startSampleTime % kRingBufferFrameSize;
    uint64_t firstPart = kRingBufferFrameSize - startFrame;
    if (firstPart > frameCount) {
        firstPart = frameCount;
    }
    memset(&gRingBuffer[startFrame * kNumber_Of_Channels], 0,
           (size_t)(firstPart * kNumber_Of_Channels * sizeof(Float32)));
    uint64_t secondPart = frameCount - firstPart;
    if (secondPart > 0) {
        memset(&gRingBuffer[0], 0,
               (size_t)(secondPart * kNumber_Of_Channels * sizeof(Float32)));
    }
}

static bool IsKnownObject(AudioObjectID inObjectID) {
    return inObjectID == kObjectID_PlugIn
        || inObjectID == kObjectID_Device
        || inObjectID == kObjectID_Stream_Input
        || inObjectID == kObjectID_Stream_Output;
}

#pragma mark - Driver Forward Declarations

static HRESULT SimpleAUHost_QueryInterface(void* inDriver, REFIID inUUID, LPVOID* outInterface);
static ULONG   SimpleAUHost_AddRef(void* inDriver);
static ULONG   SimpleAUHost_Release(void* inDriver);
static OSStatus SimpleAUHost_Initialize(AudioServerPlugInDriverRef inDriver, AudioServerPlugInHostRef inHost);
static OSStatus SimpleAUHost_CreateDevice(AudioServerPlugInDriverRef inDriver, CFDictionaryRef inDescription, const AudioServerPlugInClientInfo* inClientInfo, AudioObjectID* outDeviceObjectID);
static OSStatus SimpleAUHost_DestroyDevice(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID);
static OSStatus SimpleAUHost_AddDeviceClient(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, const AudioServerPlugInClientInfo* inClientInfo);
static OSStatus SimpleAUHost_RemoveDeviceClient(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, const AudioServerPlugInClientInfo* inClientInfo);
static OSStatus SimpleAUHost_PerformDeviceConfigurationChange(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt64 inChangeAction, void* inChangeInfo);
static OSStatus SimpleAUHost_AbortDeviceConfigurationChange(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt64 inChangeAction, void* inChangeInfo);
static Boolean  SimpleAUHost_HasProperty(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress* inAddress);
static OSStatus SimpleAUHost_IsPropertySettable(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress* inAddress, Boolean* outIsSettable);
static OSStatus SimpleAUHost_GetPropertyDataSize(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress* inAddress, UInt32 inQualifierDataSize, const void* inQualifierData, UInt32* outDataSize);
static OSStatus SimpleAUHost_GetPropertyData(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress* inAddress, UInt32 inQualifierDataSize, const void* inQualifierData, UInt32 inDataSize, UInt32* outDataSize, void* outData);
static OSStatus SimpleAUHost_SetPropertyData(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress* inAddress, UInt32 inQualifierDataSize, const void* inQualifierData, UInt32 inDataSize, const void* inData);
static OSStatus SimpleAUHost_StartIO(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID);
static OSStatus SimpleAUHost_StopIO(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID);
static OSStatus SimpleAUHost_GetZeroTimeStamp(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, Float64* outSampleTime, UInt64* outHostTime, UInt64* outSeed);
static OSStatus SimpleAUHost_WillDoIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, UInt32 inOperationID, Boolean* outWillDo, Boolean* outWillDoInPlace);
static OSStatus SimpleAUHost_BeginIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, UInt32 inOperationID, UInt32 inIOBufferFrameSize, const AudioServerPlugInIOCycleInfo* inIOCycleInfo);
static OSStatus SimpleAUHost_DoIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, AudioObjectID inStreamObjectID, UInt32 inClientID, UInt32 inOperationID, UInt32 inIOBufferFrameSize, const AudioServerPlugInIOCycleInfo* inIOCycleInfo, void* ioMainBuffer, void* ioSecondaryBuffer);
static OSStatus SimpleAUHost_EndIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, UInt32 inOperationID, UInt32 inIOBufferFrameSize, const AudioServerPlugInIOCycleInfo* inIOCycleInfo);

#pragma mark - Interface Table

static AudioServerPlugInDriverInterface gDriverInterface = {
    NULL,
    SimpleAUHost_QueryInterface,
    SimpleAUHost_AddRef,
    SimpleAUHost_Release,
    SimpleAUHost_Initialize,
    SimpleAUHost_CreateDevice,
    SimpleAUHost_DestroyDevice,
    SimpleAUHost_AddDeviceClient,
    SimpleAUHost_RemoveDeviceClient,
    SimpleAUHost_PerformDeviceConfigurationChange,
    SimpleAUHost_AbortDeviceConfigurationChange,
    SimpleAUHost_HasProperty,
    SimpleAUHost_IsPropertySettable,
    SimpleAUHost_GetPropertyDataSize,
    SimpleAUHost_GetPropertyData,
    SimpleAUHost_SetPropertyData,
    SimpleAUHost_StartIO,
    SimpleAUHost_StopIO,
    SimpleAUHost_GetZeroTimeStamp,
    SimpleAUHost_WillDoIOOperation,
    SimpleAUHost_BeginIOOperation,
    SimpleAUHost_DoIOOperation,
    SimpleAUHost_EndIOOperation
};

static AudioServerPlugInDriverInterface* gDriverInterfacePtr = &gDriverInterface;
static AudioServerPlugInDriverRef gDriverRef = &gDriverInterfacePtr;

#pragma mark - Factory Entry Point

__attribute__((visibility("default")))
void* SimpleAUHostDriver_Create(CFAllocatorRef inAllocator, CFUUIDRef inRequestedTypeUUID) {
    (void)inAllocator;
    if (inRequestedTypeUUID == NULL) {
        return NULL;
    }
    if (!CFEqual(inRequestedTypeUUID, kAudioServerPlugInTypeUUID)) {
        return NULL;
    }
    atomic_fetch_add_explicit(&gRefCount, 1, memory_order_relaxed);
    return gDriverRef;
}

#pragma mark - IUnknown

static HRESULT SimpleAUHost_QueryInterface(void* inDriver, REFIID inUUID, LPVOID* outInterface) {
    if (outInterface == NULL) {
        return E_POINTER;
    }
    if (inDriver != gDriverRef) {
        *outInterface = NULL;
        return E_NOINTERFACE;
    }

    CFUUIDRef requestedUUID = CFUUIDCreateFromUUIDBytes(NULL, inUUID);
    if (requestedUUID == NULL) {
        *outInterface = NULL;
        return E_NOINTERFACE;
    }

    Boolean matched = CFEqual(requestedUUID, IUnknownUUID)
                   || CFEqual(requestedUUID, kAudioServerPlugInDriverInterfaceUUID);
    CFRelease(requestedUUID);

    if (matched) {
        atomic_fetch_add_explicit(&gRefCount, 1, memory_order_relaxed);
        *outInterface = gDriverRef;
        return S_OK;
    }

    *outInterface = NULL;
    return E_NOINTERFACE;
}

static ULONG SimpleAUHost_AddRef(void* inDriver) {
    if (inDriver != gDriverRef) {
        return 0;
    }
    return (ULONG)(atomic_fetch_add_explicit(&gRefCount, 1, memory_order_relaxed) + 1);
}

static ULONG SimpleAUHost_Release(void* inDriver) {
    if (inDriver != gDriverRef) {
        return 0;
    }
    UInt32 prev = atomic_load_explicit(&gRefCount, memory_order_relaxed);
    while (prev > 0) {
        if (atomic_compare_exchange_weak_explicit(&gRefCount, &prev, prev - 1,
                                                  memory_order_acq_rel,
                                                  memory_order_relaxed)) {
            return (ULONG)(prev - 1);
        }
    }
    return 0;
}

#pragma mark - Lifecycle

static OSStatus SimpleAUHost_Initialize(AudioServerPlugInDriverRef inDriver, AudioServerPlugInHostRef inHost) {
    if (inDriver != gDriverRef) {
        return kAudioHardwareBadObjectError;
    }
    pthread_mutex_lock(&gStateMutex);
    gHost = inHost;
    mach_timebase_info(&gTimebaseInfo);
    UpdateHostTicksPerFrameLocked(gCurrentSampleRate);
    gAnchorHostTime = mach_absolute_time();
    memset(gRingBuffer, 0, sizeof(gRingBuffer));
    atomic_store_explicit(&gLastWriteEndSampleTime, 0, memory_order_release);
    pthread_mutex_unlock(&gStateMutex);
    return kAudioHardwareNoError;
}

static OSStatus SimpleAUHost_CreateDevice(AudioServerPlugInDriverRef inDriver, CFDictionaryRef inDescription, const AudioServerPlugInClientInfo* inClientInfo, AudioObjectID* outDeviceObjectID) {
    (void)inDriver; (void)inDescription; (void)inClientInfo; (void)outDeviceObjectID;
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus SimpleAUHost_DestroyDevice(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID) {
    (void)inDriver; (void)inDeviceObjectID;
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus SimpleAUHost_AddDeviceClient(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, const AudioServerPlugInClientInfo* inClientInfo) {
    (void)inClientInfo;
    if (inDriver != gDriverRef) return kAudioHardwareBadObjectError;
    if (inDeviceObjectID != kObjectID_Device) return kAudioHardwareBadObjectError;
    return kAudioHardwareNoError;
}

static OSStatus SimpleAUHost_RemoveDeviceClient(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, const AudioServerPlugInClientInfo* inClientInfo) {
    (void)inClientInfo;
    if (inDriver != gDriverRef) return kAudioHardwareBadObjectError;
    if (inDeviceObjectID != kObjectID_Device) return kAudioHardwareBadObjectError;
    return kAudioHardwareNoError;
}

static OSStatus SimpleAUHost_PerformDeviceConfigurationChange(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt64 inChangeAction, void* inChangeInfo) {
    (void)inChangeInfo;
    if (inDriver != gDriverRef || inDeviceObjectID != kObjectID_Device) {
        return kAudioHardwareBadObjectError;
    }

    if (inChangeAction == kConfigChange_SampleRate) {
        uint64_t pendingBits = atomic_load_explicit(&gPendingSampleRateBits, memory_order_acquire);
        Float64 newRate = BitsToDouble(pendingBits);
        if (IsSupportedSampleRate(newRate)) {
            pthread_mutex_lock(&gStateMutex);
            gCurrentSampleRate = newRate;
            UpdateHostTicksPerFrameLocked(gCurrentSampleRate);
            gClockSeed += 1;
            gAnchorHostTime = mach_absolute_time();
            memset(gRingBuffer, 0, sizeof(gRingBuffer));
            atomic_store_explicit(&gLastWriteEndSampleTime, 0, memory_order_release);
            pthread_mutex_unlock(&gStateMutex);
        }
    }
    return kAudioHardwareNoError;
}

static OSStatus SimpleAUHost_AbortDeviceConfigurationChange(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt64 inChangeAction, void* inChangeInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inChangeAction; (void)inChangeInfo;
    return kAudioHardwareNoError;
}

#pragma mark - Properties: PlugIn

static bool QualifierAllowsStreams(UInt32 inQualifierDataSize, const void* inQualifierData) {
    if (inQualifierDataSize == 0 || inQualifierData == NULL) {
        return true;
    }
    if (inQualifierDataSize < sizeof(AudioClassID)) {
        return false;
    }
    UInt32 count = inQualifierDataSize / (UInt32)sizeof(AudioClassID);
    const AudioClassID* classes = (const AudioClassID*)inQualifierData;
    for (UInt32 i = 0; i < count; ++i) {
        if (classes[i] == kAudioStreamClassID || classes[i] == kAudioObjectClassID) {
            return true;
        }
    }
    return false;
}

static Boolean PlugIn_HasProperty(const AudioObjectPropertyAddress* addr) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
        case kAudioObjectPropertyName:
        case kAudioObjectPropertyManufacturer:
        case kAudioObjectPropertyOwnedObjects:
        case kAudioObjectPropertyCustomPropertyInfoList:
        case kAudioPlugInPropertyBoxList:
        case kAudioPlugInPropertyClockDeviceList:
        case kAudioPlugInPropertyDeviceList:
        case kAudioPlugInPropertyTranslateUIDToBox:
        case kAudioPlugInPropertyTranslateUIDToClockDevice:
        case kAudioPlugInPropertyTranslateUIDToDevice:
        case kAudioPlugInPropertyResourceBundle:
            return true;
        default:
            return false;
    }
}

static OSStatus PlugIn_GetPropertyDataSize(const AudioObjectPropertyAddress* addr, UInt32* outDataSize) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
        case kAudioObjectPropertyOwnedObjects:
        case kAudioPlugInPropertyDeviceList:
        case kAudioPlugInPropertyTranslateUIDToBox:
        case kAudioPlugInPropertyTranslateUIDToClockDevice:
        case kAudioPlugInPropertyTranslateUIDToDevice:
            *outDataSize = sizeof(AudioObjectID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyCustomPropertyInfoList:
        case kAudioPlugInPropertyBoxList:
        case kAudioPlugInPropertyClockDeviceList:
            *outDataSize = 0;
            return kAudioHardwareNoError;
        case kAudioObjectPropertyName:
        case kAudioObjectPropertyManufacturer:
        case kAudioPlugInPropertyResourceBundle:
            *outDataSize = sizeof(CFStringRef);
            return kAudioHardwareNoError;
        default:
            return kAudioHardwareUnknownPropertyError;
    }
}

static OSStatus PlugIn_GetPropertyData(const AudioObjectPropertyAddress* addr, UInt32 inQualifierDataSize, const void* inQualifierData, UInt32 inDataSize, UInt32* outDataSize, void* outData) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
            if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
            *(AudioClassID*)outData = kAudioObjectClassID;
            *outDataSize = sizeof(AudioClassID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyClass:
            if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
            *(AudioClassID*)outData = kAudioPlugInClassID;
            *outDataSize = sizeof(AudioClassID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyOwner:
            if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
            *(AudioObjectID*)outData = kAudioObjectUnknown;
            *outDataSize = sizeof(AudioObjectID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyName:
            if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
            *(CFStringRef*)outData = kDeviceName;
            CFRetain(kDeviceName);
            *outDataSize = sizeof(CFStringRef);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyManufacturer:
            if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
            *(CFStringRef*)outData = kDeviceManufacturer;
            CFRetain(kDeviceManufacturer);
            *outDataSize = sizeof(CFStringRef);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyOwnedObjects:
        case kAudioPlugInPropertyDeviceList:
            if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
            *(AudioObjectID*)outData = kObjectID_Device;
            *outDataSize = sizeof(AudioObjectID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyCustomPropertyInfoList:
        case kAudioPlugInPropertyBoxList:
        case kAudioPlugInPropertyClockDeviceList:
            *outDataSize = 0;
            return kAudioHardwareNoError;
        case kAudioPlugInPropertyTranslateUIDToBox:
        case kAudioPlugInPropertyTranslateUIDToClockDevice:
            if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
            *(AudioObjectID*)outData = kAudioObjectUnknown;
            *outDataSize = sizeof(AudioObjectID);
            return kAudioHardwareNoError;
        case kAudioPlugInPropertyTranslateUIDToDevice:
            if (inQualifierDataSize < sizeof(CFStringRef) || inQualifierData == NULL) {
                return kAudioHardwareBadPropertySizeError;
            }
            if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
            {
                CFStringRef uid = *(const CFStringRef*)inQualifierData;
                if (uid != NULL && CFEqual(uid, kDeviceUID)) {
                    *(AudioObjectID*)outData = kObjectID_Device;
                } else {
                    *(AudioObjectID*)outData = kAudioObjectUnknown;
                }
                *outDataSize = sizeof(AudioObjectID);
            }
            return kAudioHardwareNoError;
        case kAudioPlugInPropertyResourceBundle:
            if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
            *(CFStringRef*)outData = kPlugInBundleID;
            CFRetain(kPlugInBundleID);
            *outDataSize = sizeof(CFStringRef);
            return kAudioHardwareNoError;
        default:
            return kAudioHardwareUnknownPropertyError;
    }
}

#pragma mark - Properties: Device

static Boolean Device_HasProperty(const AudioObjectPropertyAddress* addr) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
        case kAudioObjectPropertyName:
        case kAudioObjectPropertyManufacturer:
        case kAudioObjectPropertyOwnedObjects:
        case kAudioObjectPropertyControlList:
        case kAudioObjectPropertyCustomPropertyInfoList:
        case kAudioDevicePropertyDeviceUID:
        case kAudioDevicePropertyModelUID:
        case kAudioDevicePropertyTransportType:
        case kAudioDevicePropertyRelatedDevices:
        case kAudioDevicePropertyClockDomain:
        case kAudioDevicePropertyClockAlgorithm:
        case kAudioDevicePropertyClockIsStable:
        case kAudioDevicePropertyDeviceIsAlive:
        case kAudioDevicePropertyDeviceIsRunning:
        case kAudioDevicePropertyDeviceCanBeDefaultDevice:
        case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
        case kAudioDevicePropertyLatency:
        case kAudioDevicePropertySafetyOffset:
        case kAudioDevicePropertyZeroTimeStampPeriod:
        case kAudioDevicePropertyIsHidden:
        case kAudioDevicePropertyStreams:
        case kAudioDevicePropertyNominalSampleRate:
        case kAudioDevicePropertyAvailableNominalSampleRates:
        case kAudioDevicePropertyPreferredChannelsForStereo:
        case kAudioDevicePropertyPreferredChannelLayout:
            return true;
        case kAudioObjectPropertyElementName:
            return (addr->mElement >= 1 && addr->mElement <= kNumber_Of_Channels);
        default:
            return false;
    }
}

static OSStatus Device_IsPropertySettable(const AudioObjectPropertyAddress* addr, Boolean* outIsSettable) {
    switch (addr->mSelector) {
        case kAudioDevicePropertyNominalSampleRate:
            *outIsSettable = true;
            return kAudioHardwareNoError;
        default:
            *outIsSettable = false;
            return kAudioHardwareNoError;
    }
}

static OSStatus Device_GetPropertyDataSize(const AudioObjectPropertyAddress* addr, UInt32 inQualifierDataSize, const void* inQualifierData, UInt32* outDataSize) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
        case kAudioDevicePropertyTransportType:
        case kAudioDevicePropertyRelatedDevices:
        case kAudioDevicePropertyClockDomain:
        case kAudioDevicePropertyClockAlgorithm:
        case kAudioDevicePropertyClockIsStable:
        case kAudioDevicePropertyDeviceIsAlive:
        case kAudioDevicePropertyDeviceIsRunning:
        case kAudioDevicePropertyDeviceCanBeDefaultDevice:
        case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
        case kAudioDevicePropertyLatency:
        case kAudioDevicePropertySafetyOffset:
        case kAudioDevicePropertyZeroTimeStampPeriod:
        case kAudioDevicePropertyIsHidden:
            *outDataSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyName:
        case kAudioObjectPropertyManufacturer:
        case kAudioDevicePropertyDeviceUID:
        case kAudioDevicePropertyModelUID:
            *outDataSize = sizeof(CFStringRef);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyElementName:
            if (addr->mElement >= 1 && addr->mElement <= kNumber_Of_Channels) {
                *outDataSize = sizeof(CFStringRef);
                return kAudioHardwareNoError;
            }
            return kAudioHardwareUnknownPropertyError;
        case kAudioObjectPropertyControlList:
        case kAudioObjectPropertyCustomPropertyInfoList:
            *outDataSize = 0;
            return kAudioHardwareNoError;
        case kAudioObjectPropertyOwnedObjects:
            if (!QualifierAllowsStreams(inQualifierDataSize, inQualifierData)) {
                *outDataSize = 0;
                return kAudioHardwareNoError;
            }
            if (addr->mScope == kAudioObjectPropertyScopeInput ||
                addr->mScope == kAudioObjectPropertyScopeOutput) {
                *outDataSize = sizeof(AudioObjectID);
            } else {
                *outDataSize = 2 * sizeof(AudioObjectID);
            }
            return kAudioHardwareNoError;
        case kAudioDevicePropertyStreams:
            if (addr->mScope == kAudioObjectPropertyScopeInput ||
                addr->mScope == kAudioObjectPropertyScopeOutput) {
                *outDataSize = sizeof(AudioObjectID);
            } else {
                *outDataSize = 2 * sizeof(AudioObjectID);
            }
            return kAudioHardwareNoError;
        case kAudioDevicePropertyNominalSampleRate:
            *outDataSize = sizeof(Float64);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyAvailableNominalSampleRates:
            *outDataSize = (UInt32)(kNumSupportedSampleRates * sizeof(AudioValueRange));
            return kAudioHardwareNoError;
        case kAudioDevicePropertyPreferredChannelsForStereo:
            *outDataSize = 2 * sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyPreferredChannelLayout:
            *outDataSize = (UInt32)(offsetof(AudioChannelLayout, mChannelDescriptions)
                                    + kNumber_Of_Channels * sizeof(AudioChannelDescription));
            return kAudioHardwareNoError;
        default:
            return kAudioHardwareUnknownPropertyError;
    }
}

static OSStatus Device_GetPropertyData(const AudioObjectPropertyAddress* addr, UInt32 inQualifierDataSize, const void* inQualifierData, UInt32 inDataSize, UInt32* outDataSize, void* outData) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
            if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
            *(AudioClassID*)outData = kAudioObjectClassID;
            *outDataSize = sizeof(AudioClassID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyClass:
            if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
            *(AudioClassID*)outData = kAudioDeviceClassID;
            *outDataSize = sizeof(AudioClassID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyOwner:
            if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
            *(AudioObjectID*)outData = kObjectID_PlugIn;
            *outDataSize = sizeof(AudioObjectID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyName:
            if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
            *(CFStringRef*)outData = kDeviceName;
            CFRetain(kDeviceName);
            *outDataSize = sizeof(CFStringRef);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyElementName:
            if (addr->mElement >= 1 && addr->mElement <= kNumber_Of_Channels) {
                if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
                static const CFStringRef kChannelNames[kNumber_Of_Channels] = {
                    CFSTR("Main Left"),
                    CFSTR("Main Right"),
                    CFSTR("Cue Left"),
                    CFSTR("Cue Right")
                };
                CFStringRef label = kChannelNames[addr->mElement - 1];
                *(CFStringRef*)outData = label;
                CFRetain(label);
                *outDataSize = sizeof(CFStringRef);
                return kAudioHardwareNoError;
            }
            return kAudioHardwareUnknownPropertyError;
        case kAudioObjectPropertyManufacturer:
            if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
            *(CFStringRef*)outData = kDeviceManufacturer;
            CFRetain(kDeviceManufacturer);
            *outDataSize = sizeof(CFStringRef);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyControlList:
        case kAudioObjectPropertyCustomPropertyInfoList:
            *outDataSize = 0;
            return kAudioHardwareNoError;
        case kAudioDevicePropertyDeviceUID:
            if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
            *(CFStringRef*)outData = kDeviceUID;
            CFRetain(kDeviceUID);
            *outDataSize = sizeof(CFStringRef);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyModelUID:
            if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
            *(CFStringRef*)outData = kDeviceModelUID;
            CFRetain(kDeviceModelUID);
            *outDataSize = sizeof(CFStringRef);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyTransportType:
            if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            *(UInt32*)outData = kAudioDeviceTransportTypeVirtual;
            *outDataSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyRelatedDevices:
            if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
            *(AudioObjectID*)outData = kObjectID_Device;
            *outDataSize = sizeof(AudioObjectID);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyClockDomain:
            if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            *(UInt32*)outData = 0;
            *outDataSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyClockAlgorithm:
            if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            *(UInt32*)outData = kAudioDeviceClockAlgorithmSimpleIIR;
            *outDataSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyClockIsStable:
        case kAudioDevicePropertyDeviceIsAlive:
        case kAudioDevicePropertyDeviceCanBeDefaultDevice:
        case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
            if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            *(UInt32*)outData = 1;
            *outDataSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyDeviceIsRunning:
            if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            *(UInt32*)outData = (atomic_load_explicit(&gIOClientCount, memory_order_acquire) > 0) ? 1 : 0;
            *outDataSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyLatency:
        case kAudioDevicePropertySafetyOffset:
        case kAudioDevicePropertyIsHidden:
            if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            *(UInt32*)outData = 0;
            *outDataSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyZeroTimeStampPeriod:
            if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            *(UInt32*)outData = kRingBufferFrameSize;
            *outDataSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyOwnedObjects:
            if (!QualifierAllowsStreams(inQualifierDataSize, inQualifierData)) {
                *outDataSize = 0;
                return kAudioHardwareNoError;
            }
            /* fall through */
        case kAudioDevicePropertyStreams:
            if (addr->mScope == kAudioObjectPropertyScopeInput) {
                if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                *(AudioObjectID*)outData = kObjectID_Stream_Input;
                *outDataSize = sizeof(AudioObjectID);
            } else if (addr->mScope == kAudioObjectPropertyScopeOutput) {
                if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                *(AudioObjectID*)outData = kObjectID_Stream_Output;
                *outDataSize = sizeof(AudioObjectID);
            } else {
                UInt32 count = inDataSize / (UInt32)sizeof(AudioObjectID);
                if (count > 2) count = 2;
                AudioObjectID* list = (AudioObjectID*)outData;
                if (count >= 1) list[0] = kObjectID_Stream_Input;
                if (count >= 2) list[1] = kObjectID_Stream_Output;
                *outDataSize = count * (UInt32)sizeof(AudioObjectID);
            }
            return kAudioHardwareNoError;
        case kAudioDevicePropertyNominalSampleRate:
            if (inDataSize < sizeof(Float64)) return kAudioHardwareBadPropertySizeError;
            pthread_mutex_lock(&gStateMutex);
            *(Float64*)outData = gCurrentSampleRate;
            pthread_mutex_unlock(&gStateMutex);
            *outDataSize = sizeof(Float64);
            return kAudioHardwareNoError;
        case kAudioDevicePropertyAvailableNominalSampleRates: {
            UInt32 count = inDataSize / (UInt32)sizeof(AudioValueRange);
            if (count > (UInt32)kNumSupportedSampleRates) {
                count = (UInt32)kNumSupportedSampleRates;
            }
            AudioValueRange* ranges = (AudioValueRange*)outData;
            for (UInt32 i = 0; i < count; ++i) {
                ranges[i].mMinimum = kSupportedSampleRates[i];
                ranges[i].mMaximum = kSupportedSampleRates[i];
            }
            *outDataSize = count * (UInt32)sizeof(AudioValueRange);
            return kAudioHardwareNoError;
        }
        case kAudioDevicePropertyPreferredChannelsForStereo: {
            if (inDataSize < 2 * sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            UInt32* channels = (UInt32*)outData;
            channels[0] = 1;
            channels[1] = 2;
            *outDataSize = 2 * sizeof(UInt32);
            return kAudioHardwareNoError;
        }
        case kAudioDevicePropertyPreferredChannelLayout: {
            UInt32 needed = (UInt32)(offsetof(AudioChannelLayout, mChannelDescriptions)
                                     + kNumber_Of_Channels * sizeof(AudioChannelDescription));
            if (inDataSize < needed) return kAudioHardwareBadPropertySizeError;
            AudioChannelLayout* layout = (AudioChannelLayout*)outData;
            memset(layout, 0, needed);
            layout->mChannelLayoutTag = kAudioChannelLayoutTag_UseChannelDescriptions;
            layout->mNumberChannelDescriptions = kNumber_Of_Channels;
            layout->mChannelDescriptions[0].mChannelLabel = kAudioChannelLabel_Left;
            layout->mChannelDescriptions[1].mChannelLabel = kAudioChannelLabel_Right;
            layout->mChannelDescriptions[2].mChannelLabel = kAudioChannelLabel_Discrete_2;
            layout->mChannelDescriptions[3].mChannelLabel = kAudioChannelLabel_Discrete_3;
            *outDataSize = needed;
            return kAudioHardwareNoError;
        }
        default:
            return kAudioHardwareUnknownPropertyError;
    }
}

static OSStatus Device_SetPropertyData(const AudioObjectPropertyAddress* addr, UInt32 inDataSize, const void* inData) {
    switch (addr->mSelector) {
        case kAudioDevicePropertyNominalSampleRate: {
            if (inDataSize < sizeof(Float64) || inData == NULL) {
                return kAudioHardwareBadPropertySizeError;
            }
            Float64 requestedRate = *(const Float64*)inData;
            if (!IsSupportedSampleRate(requestedRate)) {
                return kAudioDeviceUnsupportedFormatError;
            }
            pthread_mutex_lock(&gStateMutex);
            Float64 currentRate = gCurrentSampleRate;
            pthread_mutex_unlock(&gStateMutex);
            if (requestedRate != currentRate) {
                ScheduleSampleRateChange(requestedRate);
            }
            return kAudioHardwareNoError;
        }
        default:
            return kAudioHardwareUnknownPropertyError;
    }
}

#pragma mark - Properties: Stream

static Boolean Stream_HasProperty(const AudioObjectPropertyAddress* addr) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
        case kAudioObjectPropertyName:
        case kAudioObjectPropertyOwnedObjects:
        case kAudioObjectPropertyControlList:
        case kAudioObjectPropertyCustomPropertyInfoList:
        case kAudioStreamPropertyIsActive:
        case kAudioStreamPropertyDirection:
        case kAudioStreamPropertyTerminalType:
        case kAudioStreamPropertyStartingChannel:
        case kAudioStreamPropertyLatency:
        case kAudioStreamPropertyVirtualFormat:
        case kAudioStreamPropertyPhysicalFormat:
        case kAudioStreamPropertyAvailableVirtualFormats:
        case kAudioStreamPropertyAvailablePhysicalFormats:
            return true;
        default:
            return false;
    }
}

static OSStatus Stream_IsPropertySettable(const AudioObjectPropertyAddress* addr, Boolean* outIsSettable) {
    switch (addr->mSelector) {
        case kAudioStreamPropertyVirtualFormat:
        case kAudioStreamPropertyPhysicalFormat:
            *outIsSettable = true;
            return kAudioHardwareNoError;
        default:
            *outIsSettable = false;
            return kAudioHardwareNoError;
    }
}

static OSStatus Stream_GetPropertyDataSize(const AudioObjectPropertyAddress* addr, UInt32* outDataSize) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
        case kAudioStreamPropertyIsActive:
        case kAudioStreamPropertyDirection:
        case kAudioStreamPropertyTerminalType:
        case kAudioStreamPropertyStartingChannel:
        case kAudioStreamPropertyLatency:
            *outDataSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyName:
            *outDataSize = sizeof(CFStringRef);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyOwnedObjects:
        case kAudioObjectPropertyControlList:
        case kAudioObjectPropertyCustomPropertyInfoList:
            *outDataSize = 0;
            return kAudioHardwareNoError;
        case kAudioStreamPropertyVirtualFormat:
        case kAudioStreamPropertyPhysicalFormat:
            *outDataSize = sizeof(AudioStreamBasicDescription);
            return kAudioHardwareNoError;
        case kAudioStreamPropertyAvailableVirtualFormats:
        case kAudioStreamPropertyAvailablePhysicalFormats:
            *outDataSize = (UInt32)(kNumSupportedSampleRates * sizeof(AudioStreamRangedDescription));
            return kAudioHardwareNoError;
        default:
            return kAudioHardwareUnknownPropertyError;
    }
}

static OSStatus Stream_GetPropertyData(AudioObjectID inObjectID, const AudioObjectPropertyAddress* addr, UInt32 inDataSize, UInt32* outDataSize, void* outData) {
    bool isInput = (inObjectID == kObjectID_Stream_Input);
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
            if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
            *(AudioClassID*)outData = kAudioObjectClassID;
            *outDataSize = sizeof(AudioClassID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyClass:
            if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
            *(AudioClassID*)outData = kAudioStreamClassID;
            *outDataSize = sizeof(AudioClassID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyOwner:
            if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
            *(AudioObjectID*)outData = kObjectID_Device;
            *outDataSize = sizeof(AudioObjectID);
            return kAudioHardwareNoError;
        case kAudioObjectPropertyName: {
            if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
            CFStringRef streamName = isInput ? kDeviceInputStreamName : kDeviceOutputStreamName;
            *(CFStringRef*)outData = streamName;
            CFRetain(streamName);
            *outDataSize = sizeof(CFStringRef);
            return kAudioHardwareNoError;
        }
        case kAudioObjectPropertyOwnedObjects:
        case kAudioObjectPropertyControlList:
        case kAudioObjectPropertyCustomPropertyInfoList:
            *outDataSize = 0;
            return kAudioHardwareNoError;
        case kAudioStreamPropertyIsActive:
            if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            *(UInt32*)outData = 1;
            *outDataSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioStreamPropertyDirection:
            if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            *(UInt32*)outData = isInput ? 1 : 0; /* 1 = input, 0 = output */
            *outDataSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioStreamPropertyTerminalType:
            if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            *(UInt32*)outData = kAudioStreamTerminalTypeLine;
            *outDataSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioStreamPropertyStartingChannel:
            if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            *(UInt32*)outData = 1;
            *outDataSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioStreamPropertyLatency:
            if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            *(UInt32*)outData = 0;
            *outDataSize = sizeof(UInt32);
            return kAudioHardwareNoError;
        case kAudioStreamPropertyVirtualFormat:
        case kAudioStreamPropertyPhysicalFormat:
            if (inDataSize < sizeof(AudioStreamBasicDescription)) return kAudioHardwareBadPropertySizeError;
            pthread_mutex_lock(&gStateMutex);
            Float64 rate = gCurrentSampleRate;
            pthread_mutex_unlock(&gStateMutex);
            FillStreamFormat((AudioStreamBasicDescription*)outData, rate);
            *outDataSize = sizeof(AudioStreamBasicDescription);
            return kAudioHardwareNoError;
        case kAudioStreamPropertyAvailableVirtualFormats:
        case kAudioStreamPropertyAvailablePhysicalFormats: {
            UInt32 count = inDataSize / (UInt32)sizeof(AudioStreamRangedDescription);
            if (count > (UInt32)kNumSupportedSampleRates) {
                count = (UInt32)kNumSupportedSampleRates;
            }
            AudioStreamRangedDescription* list = (AudioStreamRangedDescription*)outData;
            for (UInt32 i = 0; i < count; ++i) {
                FillStreamFormat(&list[i].mFormat, kSupportedSampleRates[i]);
                list[i].mSampleRateRange.mMinimum = kSupportedSampleRates[i];
                list[i].mSampleRateRange.mMaximum = kSupportedSampleRates[i];
            }
            *outDataSize = count * (UInt32)sizeof(AudioStreamRangedDescription);
            return kAudioHardwareNoError;
        }
        default:
            return kAudioHardwareUnknownPropertyError;
    }
}

static OSStatus Stream_SetPropertyData(const AudioObjectPropertyAddress* addr, UInt32 inDataSize, const void* inData) {
    if (addr->mSelector == kAudioStreamPropertyVirtualFormat ||
        addr->mSelector == kAudioStreamPropertyPhysicalFormat) {
        if (inDataSize < sizeof(AudioStreamBasicDescription) || inData == NULL) {
            return kAudioHardwareBadPropertySizeError;
        }
        const AudioStreamBasicDescription* req = (const AudioStreamBasicDescription*)inData;
        if (req->mFormatID != kAudioFormatLinearPCM ||
            req->mChannelsPerFrame != kNumber_Of_Channels ||
            req->mBitsPerChannel != 32 ||
            !IsSupportedSampleRate(req->mSampleRate)) {
            return kAudioDeviceUnsupportedFormatError;
        }
        pthread_mutex_lock(&gStateMutex);
        Float64 currentRate = gCurrentSampleRate;
        pthread_mutex_unlock(&gStateMutex);
        if (req->mSampleRate != currentRate) {
            ScheduleSampleRateChange(req->mSampleRate);
        }
        return kAudioHardwareNoError;
    }
    return kAudioHardwareUnknownPropertyError;
}

#pragma mark - Property Dispatchers

static Boolean SimpleAUHost_HasProperty(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress* inAddress) {
    (void)inClientProcessID;
    if (inDriver != gDriverRef || inAddress == NULL || !IsKnownObject(inObjectID)) {
        return false;
    }
    switch (inObjectID) {
        case kObjectID_PlugIn:
            return PlugIn_HasProperty(inAddress);
        case kObjectID_Device:
            return Device_HasProperty(inAddress);
        case kObjectID_Stream_Input:
        case kObjectID_Stream_Output:
            return Stream_HasProperty(inAddress);
        default:
            return false;
    }
}

static OSStatus SimpleAUHost_IsPropertySettable(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress* inAddress, Boolean* outIsSettable) {
    (void)inClientProcessID;
    if (inDriver != gDriverRef || inAddress == NULL || outIsSettable == NULL || !IsKnownObject(inObjectID)) {
        return kAudioHardwareBadObjectError;
    }
    switch (inObjectID) {
        case kObjectID_PlugIn:
            *outIsSettable = false;
            return kAudioHardwareNoError;
        case kObjectID_Device:
            return Device_IsPropertySettable(inAddress, outIsSettable);
        case kObjectID_Stream_Input:
        case kObjectID_Stream_Output:
            return Stream_IsPropertySettable(inAddress, outIsSettable);
        default:
            return kAudioHardwareBadObjectError;
    }
}

static OSStatus SimpleAUHost_GetPropertyDataSize(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress* inAddress, UInt32 inQualifierDataSize, const void* inQualifierData, UInt32* outDataSize) {
    (void)inClientProcessID;
    if (inDriver != gDriverRef || inAddress == NULL || outDataSize == NULL || !IsKnownObject(inObjectID)) {
        return kAudioHardwareBadObjectError;
    }
    switch (inObjectID) {
        case kObjectID_PlugIn:
            return PlugIn_GetPropertyDataSize(inAddress, outDataSize);
        case kObjectID_Device:
            return Device_GetPropertyDataSize(inAddress, inQualifierDataSize, inQualifierData, outDataSize);
        case kObjectID_Stream_Input:
        case kObjectID_Stream_Output:
            return Stream_GetPropertyDataSize(inAddress, outDataSize);
        default:
            return kAudioHardwareBadObjectError;
    }
}

static OSStatus SimpleAUHost_GetPropertyData(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress* inAddress, UInt32 inQualifierDataSize, const void* inQualifierData, UInt32 inDataSize, UInt32* outDataSize, void* outData) {
    (void)inClientProcessID;
    if (inDriver != gDriverRef || inAddress == NULL || outDataSize == NULL || !IsKnownObject(inObjectID)) {
        return kAudioHardwareBadObjectError;
    }
    switch (inObjectID) {
        case kObjectID_PlugIn:
            return PlugIn_GetPropertyData(inAddress, inQualifierDataSize, inQualifierData, inDataSize, outDataSize, outData);
        case kObjectID_Device:
            return Device_GetPropertyData(inAddress, inQualifierDataSize, inQualifierData, inDataSize, outDataSize, outData);
        case kObjectID_Stream_Input:
        case kObjectID_Stream_Output:
            return Stream_GetPropertyData(inObjectID, inAddress, inDataSize, outDataSize, outData);
        default:
            return kAudioHardwareBadObjectError;
    }
}

static OSStatus SimpleAUHost_SetPropertyData(AudioServerPlugInDriverRef inDriver, AudioObjectID inObjectID, pid_t inClientProcessID, const AudioObjectPropertyAddress* inAddress, UInt32 inQualifierDataSize, const void* inQualifierData, UInt32 inDataSize, const void* inData) {
    (void)inClientProcessID; (void)inQualifierDataSize; (void)inQualifierData;
    if (inDriver != gDriverRef || inAddress == NULL || !IsKnownObject(inObjectID)) {
        return kAudioHardwareBadObjectError;
    }
    switch (inObjectID) {
        case kObjectID_PlugIn:
            return kAudioHardwareUnknownPropertyError;
        case kObjectID_Device:
            return Device_SetPropertyData(inAddress, inDataSize, inData);
        case kObjectID_Stream_Input:
        case kObjectID_Stream_Output:
            return Stream_SetPropertyData(inAddress, inDataSize, inData);
        default:
            return kAudioHardwareBadObjectError;
    }
}

#pragma mark - IO Operations

static OSStatus SimpleAUHost_StartIO(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID) {
    (void)inClientID;
    if (inDriver != gDriverRef || inDeviceObjectID != kObjectID_Device) {
        return kAudioHardwareBadObjectError;
    }

    UInt32 prev = atomic_fetch_add_explicit(&gIOClientCount, 1, memory_order_acq_rel);
    if (prev == 0) {
        pthread_mutex_lock(&gStateMutex);
        memset(gRingBuffer, 0, sizeof(gRingBuffer));
        atomic_store_explicit(&gLastWriteEndSampleTime, 0, memory_order_release);
        gAnchorHostTime = mach_absolute_time();
        pthread_mutex_unlock(&gStateMutex);
    }
    return kAudioHardwareNoError;
}

static OSStatus SimpleAUHost_StopIO(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID) {
    (void)inClientID;
    if (inDriver != gDriverRef || inDeviceObjectID != kObjectID_Device) {
        return kAudioHardwareBadObjectError;
    }

    UInt32 prev = atomic_load_explicit(&gIOClientCount, memory_order_acquire);
    while (prev > 0) {
        if (atomic_compare_exchange_weak_explicit(&gIOClientCount, &prev, prev - 1,
                                                  memory_order_acq_rel,
                                                  memory_order_relaxed)) {
            if (prev == 1) {
                pthread_mutex_lock(&gStateMutex);
                memset(gRingBuffer, 0, sizeof(gRingBuffer));
                atomic_store_explicit(&gLastWriteEndSampleTime, 0, memory_order_release);
                pthread_mutex_unlock(&gStateMutex);
            }
            break;
        }
    }
    return kAudioHardwareNoError;
}

static OSStatus SimpleAUHost_GetZeroTimeStamp(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, Float64* outSampleTime, UInt64* outHostTime, UInt64* outSeed) {
    (void)inClientID;
    if (inDriver != gDriverRef || inDeviceObjectID != kObjectID_Device) {
        return kAudioHardwareBadObjectError;
    }

    uint64_t now = mach_absolute_time();

    pthread_mutex_lock(&gStateMutex);
    uint64_t anchor = gAnchorHostTime;
    Float64 ticksPerPeriod = gHostTicksPerFrame * (Float64)kRingBufferFrameSize;
    uint64_t seed = gClockSeed;
    pthread_mutex_unlock(&gStateMutex);

    uint64_t periods = 0;
    if (now >= anchor && ticksPerPeriod > 0.0) {
        periods = (uint64_t)((double)(now - anchor) / ticksPerPeriod);
    }

    if (outSampleTime != NULL) {
        *outSampleTime = (Float64)(periods * (uint64_t)kRingBufferFrameSize);
    }
    if (outHostTime != NULL) {
        *outHostTime = anchor + (uint64_t)((double)periods * ticksPerPeriod);
    }
    if (outSeed != NULL) {
        *outSeed = seed;
    }
    return kAudioHardwareNoError;
}

static OSStatus SimpleAUHost_WillDoIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, UInt32 inOperationID, Boolean* outWillDo, Boolean* outWillDoInPlace) {
    (void)inClientID;
    if (inDriver != gDriverRef || inDeviceObjectID != kObjectID_Device) {
        return kAudioHardwareBadObjectError;
    }

    bool willDo = (inOperationID == kAudioServerPlugInIOOperationWriteMix
                || inOperationID == kAudioServerPlugInIOOperationReadInput);
    if (outWillDo != NULL) {
        *outWillDo = willDo ? true : false;
    }
    if (outWillDoInPlace != NULL) {
        *outWillDoInPlace = willDo ? true : false;
    }
    return kAudioHardwareNoError;
}

static OSStatus SimpleAUHost_BeginIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, UInt32 inOperationID, UInt32 inIOBufferFrameSize, const AudioServerPlugInIOCycleInfo* inIOCycleInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientID;
    (void)inOperationID; (void)inIOBufferFrameSize; (void)inIOCycleInfo;
    return kAudioHardwareNoError;
}

static OSStatus SimpleAUHost_DoIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, AudioObjectID inStreamObjectID, UInt32 inClientID, UInt32 inOperationID, UInt32 inIOBufferFrameSize, const AudioServerPlugInIOCycleInfo* inIOCycleInfo, void* ioMainBuffer, void* ioSecondaryBuffer) {
    (void)inStreamObjectID; (void)inClientID; (void)ioSecondaryBuffer;
    if (inDriver != gDriverRef || inDeviceObjectID != kObjectID_Device) {
        return kAudioHardwareBadObjectError;
    }
    if (ioMainBuffer == NULL || inIOCycleInfo == NULL || inIOBufferFrameSize == 0) {
        return kAudioHardwareNoError;
    }

    const size_t totalBytes = (size_t)inIOBufferFrameSize * kNumber_Of_Channels * sizeof(Float32);

    if (inOperationID == kAudioServerPlugInIOOperationWriteMix) {
        int64_t rawTime = (int64_t)inIOCycleInfo->mOutputTime.mSampleTime;
        if (rawTime < 0) return kAudioHardwareNoError;
        uint64_t sampleTime = (uint64_t)rawTime;

        uint64_t lastWrite = atomic_load_explicit(&gLastWriteEndSampleTime, memory_order_relaxed);
        if (lastWrite > 0 && sampleTime > lastWrite) {
            uint64_t gap = sampleTime - lastWrite;
            if (gap < kRingBufferFrameSize) {
                ZeroRingBufferFrames(lastWrite, gap);
            } else {
                memset(gRingBuffer, 0, sizeof(gRingBuffer));
            }
        }

        const Float32* src = (const Float32*)ioMainBuffer;
        uint32_t framesToCopy = inIOBufferFrameSize;
        if (framesToCopy >= kRingBufferFrameSize) {
            src += (framesToCopy - kRingBufferFrameSize) * kNumber_Of_Channels;
            sampleTime += (framesToCopy - kRingBufferFrameSize);
            framesToCopy = kRingBufferFrameSize;
        }

        uint32_t ringStart = (uint32_t)(sampleTime % kRingBufferFrameSize);
        uint32_t firstPart = kRingBufferFrameSize - ringStart;
        if (firstPart > framesToCopy) firstPart = framesToCopy;
        memcpy(&gRingBuffer[ringStart * kNumber_Of_Channels],
               src,
               (size_t)firstPart * kNumber_Of_Channels * sizeof(Float32));
        uint32_t secondPart = framesToCopy - firstPart;
        if (secondPart > 0) {
            memcpy(&gRingBuffer[0],
                   src + (size_t)firstPart * kNumber_Of_Channels,
                   (size_t)secondPart * kNumber_Of_Channels * sizeof(Float32));
        }

        atomic_store_explicit(&gLastWriteEndSampleTime, sampleTime + framesToCopy, memory_order_release);
    } else if (inOperationID == kAudioServerPlugInIOOperationReadInput) {
        int64_t rawTime = (int64_t)inIOCycleInfo->mInputTime.mSampleTime;
        if (rawTime < 0) {
            memset(ioMainBuffer, 0, totalBytes);
            return kAudioHardwareNoError;
        }
        uint64_t sampleTime = (uint64_t)rawTime;
        uint64_t lastWrite = atomic_load_explicit(&gLastWriteEndSampleTime, memory_order_acquire);

        if (lastWrite == 0 || sampleTime >= lastWrite + kStaleReadThreshold) {
            memset(ioMainBuffer, 0, totalBytes);
            return kAudioHardwareNoError;
        }

        Float32* dst = (Float32*)ioMainBuffer;
        uint32_t ringStart = (uint32_t)(sampleTime % kRingBufferFrameSize);
        uint32_t firstPart = kRingBufferFrameSize - ringStart;
        if (firstPart > inIOBufferFrameSize) firstPart = inIOBufferFrameSize;
        memcpy(dst,
               &gRingBuffer[ringStart * kNumber_Of_Channels],
               (size_t)firstPart * kNumber_Of_Channels * sizeof(Float32));
        uint32_t secondPart = inIOBufferFrameSize - firstPart;
        if (secondPart > 0) {
            memcpy(dst + (size_t)firstPart * kNumber_Of_Channels,
                   &gRingBuffer[0],
                   (size_t)secondPart * kNumber_Of_Channels * sizeof(Float32));
        }
    }

    return kAudioHardwareNoError;
}

static OSStatus SimpleAUHost_EndIOOperation(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID, UInt32 inClientID, UInt32 inOperationID, UInt32 inIOBufferFrameSize, const AudioServerPlugInIOCycleInfo* inIOCycleInfo) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientID;
    (void)inOperationID; (void)inIOBufferFrameSize; (void)inIOCycleInfo;
    return kAudioHardwareNoError;
}
