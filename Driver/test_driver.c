#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CoreFoundation.h>
#include <assert.h>
#include <dlfcn.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

typedef void* (*DriverCreateFn)(CFAllocatorRef, CFUUIDRef);

static AudioServerPlugInDriverRef gTestDriver = NULL;
static AudioObjectID gRequestedDevice = 0;
static UInt64 gRequestedAction = 0;
static int gConfigChangeCount = 0;

static OSStatus MockPropertiesChanged(AudioServerPlugInHostRef inHost, AudioObjectID inObjectID, UInt32 inNumberAddresses, const AudioObjectPropertyAddress* inAddresses) {
    (void)inHost; (void)inObjectID; (void)inNumberAddresses; (void)inAddresses;
    return kAudioHardwareNoError;
}

static OSStatus MockCopyFromStorage(AudioServerPlugInHostRef inHost, CFStringRef inKey, CFPropertyListRef* outData) {
    (void)inHost; (void)inKey;
    if (outData) *outData = NULL;
    return kAudioHardwareUnknownPropertyError;
}

static OSStatus MockWriteToStorage(AudioServerPlugInHostRef inHost, CFStringRef inKey, CFPropertyListRef inData) {
    (void)inHost; (void)inKey; (void)inData;
    return kAudioHardwareNoError;
}

static OSStatus MockDeleteFromStorage(AudioServerPlugInHostRef inHost, CFStringRef inKey) {
    (void)inHost; (void)inKey;
    return kAudioHardwareNoError;
}

static OSStatus MockRequestDeviceConfigurationChange(AudioServerPlugInHostRef inHost, AudioObjectID inDeviceObjectID, UInt64 inChangeAction, void* inChangeInfo) {
    (void)inHost;
    gRequestedDevice = inDeviceObjectID;
    gRequestedAction = inChangeAction;
    gConfigChangeCount += 1;
    return (*gTestDriver)->PerformDeviceConfigurationChange(gTestDriver, inDeviceObjectID, inChangeAction, inChangeInfo);
}

static AudioServerPlugInHostInterface gMockHost = {
    MockPropertiesChanged,
    MockCopyFromStorage,
    MockWriteToStorage,
    MockDeleteFromStorage,
    MockRequestDeviceConfigurationChange
};

static AudioObjectPropertyAddress MakeAddr(AudioObjectPropertySelector sel, AudioObjectPropertyScope scope) {
    AudioObjectPropertyAddress a = { sel, scope, kAudioObjectPropertyElementMain };
    return a;
}

int main(int argc, char** argv) {
    const char* path = (argc > 1) ? argv[1] : "build/ScuttlebuttAudioFX4ch.driver/Contents/MacOS/ScuttlebuttAudioFX4ch";
    void* handle = dlopen(path, RTLD_NOW);
    if (!handle) {
        fprintf(stderr, "dlopen failed: %s\n", dlerror());
        return 1;
    }

    DriverCreateFn createFn = (DriverCreateFn)dlsym(handle, "SimpleAUHostDriver_Create");
    if (!createFn) {
        fprintf(stderr, "dlsym failed: %s\n", dlerror());
        return 1;
    }

    AudioServerPlugInDriverRef driver = (AudioServerPlugInDriverRef)createFn(NULL, kAudioServerPlugInTypeUUID);
    assert(driver != NULL);
    gTestDriver = driver;

    /* Test QueryInterface for IUnknown and AudioServerPlugInDriverInterface */
    void* iface = NULL;
    assert((*driver)->QueryInterface(driver, CFUUIDGetUUIDBytes(kAudioServerPlugInDriverInterfaceUUID), &iface) == S_OK);
    assert(iface == driver);
    (*driver)->Release(driver);

    assert((*driver)->QueryInterface(driver, CFUUIDGetUUIDBytes(IUnknownUUID), &iface) == S_OK);
    assert(iface == driver);
    (*driver)->Release(driver);

    /* Initialize */
    assert((*driver)->Initialize(driver, &gMockHost) == kAudioHardwareNoError);

    /* TranslateUIDToDevice */
    AudioObjectPropertyAddress addr = MakeAddr(kAudioPlugInPropertyTranslateUIDToDevice, kAudioObjectPropertyScopeGlobal);
    CFStringRef targetUID = CFSTR("ScuttlebuttAudioFX4ch_UID");
    AudioObjectID devID = 0;
    UInt32 outSize = 0;
    assert((*driver)->GetPropertyData(driver, kAudioObjectPlugInObject, 0, &addr, sizeof(CFStringRef), &targetUID, sizeof(devID), &outSize, &devID) == kAudioHardwareNoError);
    assert(devID == 2);

    /* Name & UID */
    CFStringRef name = NULL;
    addr = MakeAddr(kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal);
    assert((*driver)->GetPropertyData(driver, devID, 0, &addr, 0, NULL, sizeof(CFStringRef), &outSize, &name) == kAudioHardwareNoError);
    assert(CFEqual(name, CFSTR("Scuttlebutt Audio FX 4ch")));
    CFRelease(name);

    /* Clock domain & stable */
    UInt32 u32 = 99;
    addr = MakeAddr(kAudioDevicePropertyClockDomain, kAudioObjectPropertyScopeGlobal);
    assert((*driver)->GetPropertyData(driver, devID, 0, &addr, 0, NULL, sizeof(u32), &outSize, &u32) == kAudioHardwareNoError);
    assert(u32 == 0);
    addr = MakeAddr(kAudioDevicePropertyClockIsStable, kAudioObjectPropertyScopeGlobal);
    assert((*driver)->GetPropertyData(driver, devID, 0, &addr, 0, NULL, sizeof(u32), &outSize, &u32) == kAudioHardwareNoError);
    assert(u32 == 1);

    /* PlugIn required metadata properties */
    UInt32 dataSize = 99;
    addr = MakeAddr(kAudioObjectPropertyCustomPropertyInfoList, kAudioObjectPropertyScopeGlobal);
    assert((*driver)->GetPropertyDataSize(driver, kAudioObjectPlugInObject, 0, &addr, 0, NULL, &dataSize) == kAudioHardwareNoError);
    assert(dataSize == 0);
    dataSize = 99;
    addr = MakeAddr(kAudioPlugInPropertyBoxList, kAudioObjectPropertyScopeGlobal);
    assert((*driver)->GetPropertyDataSize(driver, kAudioObjectPlugInObject, 0, &addr, 0, NULL, &dataSize) == kAudioHardwareNoError);
    assert(dataSize == 0);
    dataSize = 99;
    addr = MakeAddr(kAudioPlugInPropertyClockDeviceList, kAudioObjectPropertyScopeGlobal);
    assert((*driver)->GetPropertyDataSize(driver, kAudioObjectPlugInObject, 0, &addr, 0, NULL, &dataSize) == kAudioHardwareNoError);
    assert(dataSize == 0);
    CFStringRef plugInName = NULL;
    addr = MakeAddr(kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal);
    assert((*driver)->GetPropertyData(driver, kAudioObjectPlugInObject, 0, &addr, 0, NULL, sizeof(CFStringRef), &outSize, &plugInName) == kAudioHardwareNoError);
    assert(CFEqual(plugInName, CFSTR("Scuttlebutt Audio FX 4ch")));
    CFRelease(plugInName);

    /* Channel element names for Main/Cue routing */
    CFStringRef expectedChannelNames[4] = {
        CFSTR("Main Left"),
        CFSTR("Main Right"),
        CFSTR("Cue Left"),
        CFSTR("Cue Right")
    };
    for (UInt32 ch = 1; ch <= 4; ++ch) {
        AudioObjectPropertyAddress chAddr = { kAudioObjectPropertyElementName, kAudioObjectPropertyScopeGlobal, ch };
        CFStringRef chName = NULL;
        assert((*driver)->GetPropertyData(driver, devID, 0, &chAddr, 0, NULL, sizeof(CFStringRef), &outSize, &chName) == kAudioHardwareNoError);
        assert(CFEqual(chName, expectedChannelNames[ch - 1]));
        CFRelease(chName);
    }

    /* Device required metadata properties (ControlList, CustomPropertyInfoList, ClockAlgorithm, OwnedObjects qualifiers) */
    dataSize = 99;
    addr = MakeAddr(kAudioObjectPropertyControlList, kAudioObjectPropertyScopeGlobal);
    assert((*driver)->GetPropertyDataSize(driver, devID, 0, &addr, 0, NULL, &dataSize) == kAudioHardwareNoError);
    assert(dataSize == 0);
    dataSize = 99;
    addr = MakeAddr(kAudioObjectPropertyCustomPropertyInfoList, kAudioObjectPropertyScopeGlobal);
    assert((*driver)->GetPropertyDataSize(driver, devID, 0, &addr, 0, NULL, &dataSize) == kAudioHardwareNoError);
    assert(dataSize == 0);
    addr = MakeAddr(kAudioDevicePropertyClockAlgorithm, kAudioObjectPropertyScopeGlobal);
    assert((*driver)->GetPropertyData(driver, devID, 0, &addr, 0, NULL, sizeof(u32), &outSize, &u32) == kAudioHardwareNoError);
    assert(u32 == kAudioDeviceClockAlgorithmSimpleIIR);

    AudioClassID controlClass = kAudioControlClassID;
    addr = MakeAddr(kAudioObjectPropertyOwnedObjects, kAudioObjectPropertyScopeGlobal);
    dataSize = 99;
    assert((*driver)->GetPropertyDataSize(driver, devID, 0, &addr, sizeof(controlClass), &controlClass, &dataSize) == kAudioHardwareNoError);
    assert(dataSize == 0);
    AudioClassID streamClass = kAudioStreamClassID;
    dataSize = 0;
    assert((*driver)->GetPropertyDataSize(driver, devID, 0, &addr, sizeof(streamClass), &streamClass, &dataSize) == kAudioHardwareNoError);
    assert(dataSize == 2 * sizeof(AudioObjectID));

    /* Stream formats and required metadata properties */
    addr = MakeAddr(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput);
    AudioObjectID inStream = 0;
    assert((*driver)->GetPropertyData(driver, devID, 0, &addr, 0, NULL, sizeof(inStream), &outSize, &inStream) == kAudioHardwareNoError);
    assert(inStream == 3);

    addr = MakeAddr(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput);
    AudioObjectID outStream = 0;
    assert((*driver)->GetPropertyData(driver, devID, 0, &addr, 0, NULL, sizeof(outStream), &outSize, &outStream) == kAudioHardwareNoError);
    assert(outStream == 4);

    AudioObjectID streamsToCheck[2] = { inStream, outStream };
    CFStringRef expectedStreamNames[2] = { CFSTR("Scuttlebutt Audio FX 4ch Input"), CFSTR("Scuttlebutt Audio FX 4ch Output") };
    for (int s = 0; s < 2; ++s) {
        CFStringRef streamName = NULL;
        addr = MakeAddr(kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal);
        assert((*driver)->GetPropertyData(driver, streamsToCheck[s], 0, &addr, 0, NULL, sizeof(CFStringRef), &outSize, &streamName) == kAudioHardwareNoError);
        assert(CFEqual(streamName, expectedStreamNames[s]));
        CFRelease(streamName);

        dataSize = 99;
        addr = MakeAddr(kAudioObjectPropertyControlList, kAudioObjectPropertyScopeGlobal);
        assert((*driver)->GetPropertyDataSize(driver, streamsToCheck[s], 0, &addr, 0, NULL, &dataSize) == kAudioHardwareNoError);
        assert(dataSize == 0);

        dataSize = 99;
        addr = MakeAddr(kAudioObjectPropertyOwnedObjects, kAudioObjectPropertyScopeGlobal);
        assert((*driver)->GetPropertyDataSize(driver, streamsToCheck[s], 0, &addr, 0, NULL, &dataSize) == kAudioHardwareNoError);
        assert(dataSize == 0);

        dataSize = 99;
        addr = MakeAddr(kAudioObjectPropertyCustomPropertyInfoList, kAudioObjectPropertyScopeGlobal);
        assert((*driver)->GetPropertyDataSize(driver, streamsToCheck[s], 0, &addr, 0, NULL, &dataSize) == kAudioHardwareNoError);
        assert(dataSize == 0);
    }

    AudioStreamBasicDescription fmt;
    addr = MakeAddr(kAudioStreamPropertyVirtualFormat, kAudioObjectPropertyScopeGlobal);
    assert((*driver)->GetPropertyData(driver, inStream, 0, &addr, 0, NULL, sizeof(fmt), &outSize, &fmt) == kAudioHardwareNoError);
    assert(fmt.mChannelsPerFrame == 4);
    assert(fmt.mBytesPerFrame == 16);
    assert(fmt.mSampleRate == 48000.0);

    /* Sample rate change via SetPropertyData -> async RequestDeviceConfigurationChange */
    Float64 newRate = 96000.0;
    addr = MakeAddr(kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal);
    assert((*driver)->SetPropertyData(driver, devID, 0, &addr, 0, NULL, sizeof(newRate), &newRate) == kAudioHardwareNoError);
    for (int i = 0; i < 50 && gConfigChangeCount == 0; ++i) {
        usleep(10000);
    }
    assert(gConfigChangeCount == 1);
    assert(gRequestedDevice == devID);

    Float64 actualRate = 0.0;
    assert((*driver)->GetPropertyData(driver, devID, 0, &addr, 0, NULL, sizeof(actualRate), &outSize, &actualRate) == kAudioHardwareNoError);
    assert(actualRate == 96000.0);

    /* WillDoIOOperation */
    Boolean willDo = false, inPlace = false;
    assert((*driver)->WillDoIOOperation(driver, devID, 1, kAudioServerPlugInIOOperationWriteMix, &willDo, &inPlace) == kAudioHardwareNoError);
    assert(willDo && inPlace);
    assert((*driver)->WillDoIOOperation(driver, devID, 1, kAudioServerPlugInIOOperationReadInput, &willDo, &inPlace) == kAudioHardwareNoError);
    assert(willDo && inPlace);

    /* StartIO */
    assert((*driver)->StartIO(driver, devID, 1) == kAudioHardwareNoError);

    /* Write and read 4 distinct channel waveforms across ring buffer wrap boundary (16384 frames) */
    const UInt32 ch = 4;
    const UInt32 frames = 512;
    Float32 writeBuf[512 * 4];
    Float32 readBuf[512 * 4];
    uint64_t baseSampleTime = 16128; /* 256 frames before wrap, 256 after wrap */

    for (UInt32 i = 0; i < frames; ++i) {
        double phase = 2.0 * M_PI * 1000.0 * (double)i / 96000.0;
        writeBuf[i * ch + 0] = (Float32)sin(phase);          /* Main Left */
        writeBuf[i * ch + 1] = (Float32)cos(phase);          /* Main Right */
        writeBuf[i * ch + 2] = (Float32)(0.5 * sin(phase * 2.0)); /* Cue Left */
        writeBuf[i * ch + 3] = (Float32)(0.5 * cos(phase * 2.0)); /* Cue Right */
    }

    AudioServerPlugInIOCycleInfo cycle;
    memset(&cycle, 0, sizeof(cycle));
    cycle.mOutputTime.mSampleTime = (Float64)baseSampleTime;
    cycle.mInputTime.mSampleTime  = (Float64)baseSampleTime;

    assert((*driver)->DoIOOperation(driver, devID, 4, 1, kAudioServerPlugInIOOperationWriteMix, frames, &cycle, writeBuf, NULL) == kAudioHardwareNoError);
    memset(readBuf, 0, sizeof(readBuf));
    assert((*driver)->DoIOOperation(driver, devID, 3, 1, kAudioServerPlugInIOOperationReadInput, frames, &cycle, readBuf, NULL) == kAudioHardwareNoError);

    double maxErr = 0.0;
    for (UInt32 i = 0; i < frames * ch; ++i) {
        double err = fabs((double)(writeBuf[i] - readBuf[i]));
        if (err > maxErr) maxErr = err;
    }
    printf("4ch wrap-around loopback maxErr = %.9f\n", maxErr);
    assert(maxErr < 1e-6);

    /* Advance past stale threshold without writing; expect silence */
    cycle.mInputTime.mSampleTime = (Float64)(baseSampleTime + frames + 4096);
    for (UInt32 i = 0; i < frames * ch; ++i) readBuf[i] = 1.0f;
    assert((*driver)->DoIOOperation(driver, devID, 3, 1, kAudioServerPlugInIOOperationReadInput, frames, &cycle, readBuf, NULL) == kAudioHardwareNoError);
    for (UInt32 i = 0; i < frames * ch; ++i) {
        assert(readBuf[i] == 0.0f);
    }

    /* StopIO */
    assert((*driver)->StopIO(driver, devID, 1) == kAudioHardwareNoError);
    (*driver)->Release(driver);
    dlclose(handle);

    printf("ALL DRIVER TESTS PASSED\n");
    return 0;
}
