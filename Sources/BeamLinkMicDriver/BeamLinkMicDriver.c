// BeamLinkMicDriver.c — Real-time-safe CoreAudio HAL AudioServerPlugIn.
// Exposes "BeamLink Phone Mic" as a system-wide virtual microphone on macOS
// backed by a lock-free SPSC Float32 48 kHz mono ring buffer.
// BeamLink writes incoming Android phone mic audio to the device's output stream,
// and Zoom/Meet/FaceTime/Discord/Voice Memos read it from the input stream.

#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach_time.h>
#include <stdatomic.h>
#include <string.h>

enum {
    kObjectID_PlugIn              = kAudioObjectPlugInObject, // 1
    kObjectID_Device              = 2,
    kObjectID_Stream_Input        = 3,
    kObjectID_Stream_Output       = 4,
    kObjectID_Volume_Input_Master = 5,
    kObjectID_Mute_Input_Master   = 6
};

#define kMinVolumeDB -60.0f
#define kMaxVolumeDB   0.0f

#define kSampleRate          48000.0
#define kNumChannels         1
#define kZeroTimeStampPeriod 512
#define kRingSize            65536
#define kRingMask            (kRingSize - 1)
#define kMaxLatencyFrames    8192
#define kSnapBackFrames      1024

// Factory UUID: 7B2E4E4A-8A1C-4C1D-9B7E-1A2B3C4D5E6F
#define kBeamLinkMicFactoryUUID \
    CFUUIDGetConstantUUIDWithBytes(NULL, \
        0x7B, 0x2E, 0x4E, 0x4A, 0x8A, 0x1C, 0x4C, 0x1D, \
        0x9B, 0x7E, 0x1A, 0x2B, 0x3C, 0x4D, 0x5E, 0x6F)

static AudioServerPlugInHostRef gPlugInHost = NULL;
static UInt32 gPlugInRefCount = 0;

static float gRingBuffer[kRingSize];
static _Atomic uint64_t gWriteIdx = 0;
static _Atomic uint64_t gReadIdx = 0;
static _Atomic uint32_t gIOClientCount = 0;
static _Atomic uint64_t gAnchorHostTime = 0;
static _Atomic float gInputVolumeScalar = 1.0f;
static _Atomic uint32_t gInputMute = 0;
static double gHostTicksPerFrame = 0.0;

static float scalar_to_db(float scalar) {
    if (scalar <= 0.0f) return kMinVolumeDB;
    if (scalar >= 1.0f) return kMaxVolumeDB;
    return kMinVolumeDB + scalar * (kMaxVolumeDB - kMinVolumeDB);
}

static float db_to_scalar(float db) {
    if (db <= kMinVolumeDB) return 0.0f;
    if (db >= kMaxVolumeDB) return 1.0f;
    return (db - kMinVolumeDB) / (kMaxVolumeDB - kMinVolumeDB);
}

// MARK: - Helper

static inline Boolean is_input_scope(AudioObjectPropertyScope scope) {
    return scope == kAudioObjectPropertyScopeInput;
}

static inline Boolean is_output_scope(AudioObjectPropertyScope scope) {
    return scope == kAudioObjectPropertyScopeOutput;
}

static inline Boolean is_global_scope(AudioObjectPropertyScope scope) {
    return scope == kAudioObjectPropertyScopeGlobal;
}

static void fill_stream_description(AudioStreamBasicDescription* outDesc) {
    outDesc->mSampleRate       = kSampleRate;
    outDesc->mFormatID         = kAudioFormatLinearPCM;
    outDesc->mFormatFlags      = kAudioFormatFlagIsFloat | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked;
    outDesc->mBytesPerPacket   = sizeof(float) * kNumChannels;
    outDesc->mFramesPerPacket  = 1;
    outDesc->mBytesPerFrame    = sizeof(float) * kNumChannels;
    outDesc->mChannelsPerFrame = kNumChannels;
    outDesc->mBitsPerChannel   = 32;
    outDesc->mReserved         = 0;
}

// MARK: - IUnknown

static HRESULT BeamLinkMic_QueryInterface(void* inDriver, REFIID inUUID, LPVOID* outInterface) {
    (void)inDriver;
    CFUUIDRef requested = CFUUIDCreateFromUUIDBytes(NULL, inUUID);
    if (!requested) return E_NOINTERFACE;

    HRESULT result = E_NOINTERFACE;
    if (CFEqual(requested, IUnknownUUID) || CFEqual(requested, kAudioServerPlugInDriverInterfaceUUID)) {
        gPlugInRefCount++;
        *outInterface = inDriver;
        result = S_OK;
    }
    CFRelease(requested);
    return result;
}

static ULONG BeamLinkMic_AddRef(void* inDriver) {
    (void)inDriver;
    return ++gPlugInRefCount;
}

static ULONG BeamLinkMic_Release(void* inDriver) {
    (void)inDriver;
    if (gPlugInRefCount > 0) gPlugInRefCount--;
    return gPlugInRefCount;
}

// MARK: - Lifecycle

static OSStatus BeamLinkMic_Initialize(AudioServerPlugInDriverRef inDriver, AudioServerPlugInHostRef inHost) {
    (void)inDriver;
    gPlugInHost = inHost;

    mach_timebase_info_data_t tb = {0, 0};
    mach_timebase_info(&tb);
    if (tb.numer > 0) {
        gHostTicksPerFrame = ((double)tb.denom / (double)tb.numer) * 1000000000.0 / kSampleRate;
    } else {
        gHostTicksPerFrame = 1000000000.0 / kSampleRate;
    }
    memset(gRingBuffer, 0, sizeof(gRingBuffer));
    atomic_store(&gWriteIdx, 0);
    atomic_store(&gReadIdx, 0);
    atomic_store(&gIOClientCount, 0);
    atomic_store(&gAnchorHostTime, mach_absolute_time());
    return kAudioHardwareNoError;
}

static OSStatus BeamLinkMic_CreateDevice(
    AudioServerPlugInDriverRef inDriver,
    CFDictionaryRef inDescription,
    const AudioServerPlugInClientInfo* inClientInfo,
    AudioObjectID* outDeviceObjectID
) {
    (void)inDriver; (void)inDescription; (void)inClientInfo; (void)outDeviceObjectID;
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus BeamLinkMic_DestroyDevice(AudioServerPlugInDriverRef inDriver, AudioObjectID inDeviceObjectID) {
    (void)inDriver; (void)inDeviceObjectID;
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus BeamLinkMic_AddDeviceClient(
    AudioServerPlugInDriverRef inDriver,
    AudioObjectID inDeviceObjectID,
    const AudioServerPlugInClientInfo* inClientInfo
) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientInfo;
    return kAudioHardwareNoError;
}

static OSStatus BeamLinkMic_RemoveDeviceClient(
    AudioServerPlugInDriverRef inDriver,
    AudioObjectID inDeviceObjectID,
    const AudioServerPlugInClientInfo* inClientInfo
) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientInfo;
    return kAudioHardwareNoError;
}

static OSStatus BeamLinkMic_PerformDeviceConfigurationChange(
    AudioServerPlugInDriverRef inDriver,
    AudioObjectID inDeviceObjectID,
    UInt64 inChangeAction,
    void* inChangeInfo
) {
    (void)inDriver; (void)inDeviceObjectID; (void)inChangeAction; (void)inChangeInfo;
    return kAudioHardwareNoError;
}

static OSStatus BeamLinkMic_AbortDeviceConfigurationChange(
    AudioServerPlugInDriverRef inDriver,
    AudioObjectID inDeviceObjectID,
    UInt64 inChangeAction,
    void* inChangeInfo
) {
    (void)inDriver; (void)inDeviceObjectID; (void)inChangeAction; (void)inChangeInfo;
    return kAudioHardwareNoError;
}

// MARK: - Property Dispatch

static Boolean plugin_has_property(const AudioObjectPropertyAddress* addr) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
        case kAudioObjectPropertyManufacturer:
        case kAudioObjectPropertyOwnedObjects:
        case kAudioPlugInPropertyDeviceList:
        case kAudioPlugInPropertyTranslateUIDToDevice:
        case kAudioPlugInPropertyResourceBundle:
            return true;
        default:
            return false;
    }
}

static Boolean device_has_property(const AudioObjectPropertyAddress* addr) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
        case kAudioObjectPropertyName:
        case kAudioObjectPropertyManufacturer:
        case kAudioObjectPropertyOwnedObjects:
        case kAudioDevicePropertyDeviceUID:
        case kAudioDevicePropertyModelUID:
        case kAudioDevicePropertyTransportType:
        case kAudioDevicePropertyRelatedDevices:
        case kAudioDevicePropertyClockDomain:
        case kAudioDevicePropertyDeviceIsAlive:
        case kAudioDevicePropertyDeviceIsRunning:
        case kAudioDevicePropertyDeviceCanBeDefaultDevice:
        case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
        case kAudioDevicePropertyLatency:
        case kAudioDevicePropertyStreams:
        case kAudioObjectPropertyControlList:
        case kAudioDevicePropertySafetyOffset:
        case kAudioDevicePropertyNominalSampleRate:
        case kAudioDevicePropertyAvailableNominalSampleRates:
        case kAudioDevicePropertyIsHidden:
        case kAudioDevicePropertyZeroTimeStampPeriod:
            return true;
        default:
            return false;
    }
}

static Boolean stream_has_property(const AudioObjectPropertyAddress* addr) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
        case kAudioObjectPropertyOwnedObjects:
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

static Boolean volume_control_has_property(const AudioObjectPropertyAddress* addr) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
        case kAudioObjectPropertyOwnedObjects:
        case kAudioControlPropertyScope:
        case kAudioControlPropertyElement:
        case kAudioLevelControlPropertyScalarValue:
        case kAudioLevelControlPropertyDecibelValue:
        case kAudioLevelControlPropertyDecibelRange:
        case kAudioLevelControlPropertyConvertScalarToDecibels:
        case kAudioLevelControlPropertyConvertDecibelsToScalar:
            return true;
        default:
            return false;
    }
}

static Boolean mute_control_has_property(const AudioObjectPropertyAddress* addr) {
    switch (addr->mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
        case kAudioObjectPropertyOwnedObjects:
        case kAudioControlPropertyScope:
        case kAudioControlPropertyElement:
        case kAudioBooleanControlPropertyValue:
            return true;
        default:
            return false;
    }
}

static Boolean BeamLinkMic_HasProperty(
    AudioServerPlugInDriverRef inDriver,
    AudioObjectID inObjectID,
    pid_t inClientProcessID,
    const AudioObjectPropertyAddress* inAddress
) {
    (void)inDriver; (void)inClientProcessID;
    if (!inAddress) return false;
    switch (inObjectID) {
        case kObjectID_PlugIn: return plugin_has_property(inAddress);
        case kObjectID_Device: return device_has_property(inAddress);
        case kObjectID_Stream_Input:
        case kObjectID_Stream_Output: return stream_has_property(inAddress);
        case kObjectID_Volume_Input_Master: return volume_control_has_property(inAddress);
        case kObjectID_Mute_Input_Master: return mute_control_has_property(inAddress);
        default: return false;
    }
}

static OSStatus BeamLinkMic_IsPropertySettable(
    AudioServerPlugInDriverRef inDriver,
    AudioObjectID inObjectID,
    pid_t inClientProcessID,
    const AudioObjectPropertyAddress* inAddress,
    Boolean* outIsSettable
) {
    (void)inDriver; (void)inClientProcessID;
    if (!inAddress || !outIsSettable) return kAudioHardwareIllegalOperationError;
    *outIsSettable = false;
    if (inObjectID == kObjectID_Volume_Input_Master) {
        if (inAddress->mSelector == kAudioLevelControlPropertyScalarValue ||
            inAddress->mSelector == kAudioLevelControlPropertyDecibelValue) {
            *outIsSettable = true;
        }
    } else if (inObjectID == kObjectID_Mute_Input_Master) {
        if (inAddress->mSelector == kAudioBooleanControlPropertyValue) {
            *outIsSettable = true;
        }
    }
    return kAudioHardwareNoError;
}

static OSStatus BeamLinkMic_GetPropertyDataSize(
    AudioServerPlugInDriverRef inDriver,
    AudioObjectID inObjectID,
    pid_t inClientProcessID,
    const AudioObjectPropertyAddress* inAddress,
    UInt32 inQualifierDataSize,
    const void* inQualifierData,
    UInt32* outDataSize
) {
    (void)inDriver; (void)inClientProcessID; (void)inQualifierDataSize; (void)inQualifierData;
    if (!inAddress || !outDataSize) return kAudioHardwareIllegalOperationError;

    switch (inObjectID) {
        case kObjectID_PlugIn:
            switch (inAddress->mSelector) {
                case kAudioObjectPropertyBaseClass:
                case kAudioObjectPropertyClass:
                case kAudioObjectPropertyOwner:
                case kAudioPlugInPropertyTranslateUIDToDevice:
                    *outDataSize = sizeof(AudioObjectID);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyManufacturer:
                case kAudioPlugInPropertyResourceBundle:
                    *outDataSize = sizeof(CFStringRef);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyOwnedObjects:
                case kAudioPlugInPropertyDeviceList:
                    *outDataSize = sizeof(AudioObjectID);
                    return kAudioHardwareNoError;
                default:
                    return kAudioHardwareUnknownPropertyError;
            }

        case kObjectID_Device:
            switch (inAddress->mSelector) {
                case kAudioObjectPropertyBaseClass:
                case kAudioObjectPropertyClass:
                case kAudioObjectPropertyOwner:
                case kAudioDevicePropertyTransportType:
                case kAudioDevicePropertyClockDomain:
                case kAudioDevicePropertyDeviceIsAlive:
                case kAudioDevicePropertyDeviceIsRunning:
                case kAudioDevicePropertyDeviceCanBeDefaultDevice:
                case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
                case kAudioDevicePropertyLatency:
                case kAudioDevicePropertySafetyOffset:
                case kAudioDevicePropertyIsHidden:
                case kAudioDevicePropertyZeroTimeStampPeriod:
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyName:
                case kAudioObjectPropertyManufacturer:
                case kAudioDevicePropertyDeviceUID:
                case kAudioDevicePropertyModelUID:
                    *outDataSize = sizeof(CFStringRef);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyRelatedDevices:
                    *outDataSize = sizeof(AudioObjectID);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyOwnedObjects:
                    if (is_input_scope(inAddress->mScope)) {
                        *outDataSize = 3 * sizeof(AudioObjectID); // input stream + volume + mute
                    } else if (is_output_scope(inAddress->mScope)) {
                        *outDataSize = sizeof(AudioObjectID); // output stream
                    } else {
                        *outDataSize = 4 * sizeof(AudioObjectID); // both streams + volume + mute
                    }
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyStreams:
                    if (is_input_scope(inAddress->mScope) || is_output_scope(inAddress->mScope)) {
                        *outDataSize = sizeof(AudioObjectID);
                    } else {
                        *outDataSize = 2 * sizeof(AudioObjectID);
                    }
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyControlList:
                    if (is_output_scope(inAddress->mScope)) {
                        *outDataSize = 0;
                    } else {
                        *outDataSize = 2 * sizeof(AudioObjectID);
                    }
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyNominalSampleRate:
                    *outDataSize = sizeof(Float64);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyAvailableNominalSampleRates:
                    *outDataSize = sizeof(AudioValueRange);
                    return kAudioHardwareNoError;
                default:
                    return kAudioHardwareUnknownPropertyError;
            }

        case kObjectID_Stream_Input:
        case kObjectID_Stream_Output:
            switch (inAddress->mSelector) {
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
                case kAudioObjectPropertyOwnedObjects:
                    *outDataSize = 0;
                    return kAudioHardwareNoError;
                case kAudioStreamPropertyVirtualFormat:
                case kAudioStreamPropertyPhysicalFormat:
                    *outDataSize = sizeof(AudioStreamBasicDescription);
                    return kAudioHardwareNoError;
                case kAudioStreamPropertyAvailableVirtualFormats:
                case kAudioStreamPropertyAvailablePhysicalFormats:
                    *outDataSize = sizeof(AudioStreamRangedDescription);
                    return kAudioHardwareNoError;
                default:
                    return kAudioHardwareUnknownPropertyError;
            }

        case kObjectID_Volume_Input_Master:
            switch (inAddress->mSelector) {
                case kAudioObjectPropertyBaseClass:
                case kAudioObjectPropertyClass:
                case kAudioObjectPropertyOwner:
                case kAudioControlPropertyScope:
                case kAudioControlPropertyElement:
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyOwnedObjects:
                    *outDataSize = 0;
                    return kAudioHardwareNoError;
                case kAudioLevelControlPropertyScalarValue:
                case kAudioLevelControlPropertyDecibelValue:
                case kAudioLevelControlPropertyConvertScalarToDecibels:
                case kAudioLevelControlPropertyConvertDecibelsToScalar:
                    *outDataSize = sizeof(Float32);
                    return kAudioHardwareNoError;
                case kAudioLevelControlPropertyDecibelRange:
                    *outDataSize = sizeof(AudioValueRange);
                    return kAudioHardwareNoError;
                default:
                    return kAudioHardwareUnknownPropertyError;
            }

        case kObjectID_Mute_Input_Master:
            switch (inAddress->mSelector) {
                case kAudioObjectPropertyBaseClass:
                case kAudioObjectPropertyClass:
                case kAudioObjectPropertyOwner:
                case kAudioControlPropertyScope:
                case kAudioControlPropertyElement:
                case kAudioBooleanControlPropertyValue:
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyOwnedObjects:
                    *outDataSize = 0;
                    return kAudioHardwareNoError;
                default:
                    return kAudioHardwareUnknownPropertyError;
            }

        default:
            return kAudioHardwareBadObjectError;
    }
}

static OSStatus BeamLinkMic_GetPropertyData(
    AudioServerPlugInDriverRef inDriver,
    AudioObjectID inObjectID,
    pid_t inClientProcessID,
    const AudioObjectPropertyAddress* inAddress,
    UInt32 inQualifierDataSize,
    const void* inQualifierData,
    UInt32 inDataSize,
    UInt32* outDataSize,
    void* outData
) {
    (void)inDriver; (void)inClientProcessID;
    if (!inAddress || !outDataSize || !outData) return kAudioHardwareIllegalOperationError;

    switch (inObjectID) {
        case kObjectID_PlugIn:
            switch (inAddress->mSelector) {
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
                case kAudioObjectPropertyManufacturer:
                    if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
                    *(CFStringRef*)outData = CFSTR("BeamLink");
                    *outDataSize = sizeof(CFStringRef);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyOwnedObjects:
                case kAudioPlugInPropertyDeviceList:
                    if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                    *(AudioObjectID*)outData = kObjectID_Device;
                    *outDataSize = sizeof(AudioObjectID);
                    return kAudioHardwareNoError;
                case kAudioPlugInPropertyTranslateUIDToDevice:
                    if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                    if (inQualifierDataSize == sizeof(CFStringRef) && inQualifierData) {
                        CFStringRef uid = *(const CFStringRef*)inQualifierData;
                        if (uid && CFEqual(uid, CFSTR("com.beamlink.virtualmic.device"))) {
                            *(AudioObjectID*)outData = kObjectID_Device;
                        } else {
                            *(AudioObjectID*)outData = kAudioObjectUnknown;
                        }
                    } else {
                        *(AudioObjectID*)outData = kAudioObjectUnknown;
                    }
                    *outDataSize = sizeof(AudioObjectID);
                    return kAudioHardwareNoError;
                case kAudioPlugInPropertyResourceBundle:
                    if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
                    *(CFStringRef*)outData = CFSTR("");
                    *outDataSize = sizeof(CFStringRef);
                    return kAudioHardwareNoError;
                default:
                    return kAudioHardwareUnknownPropertyError;
            }

        case kObjectID_Device:
            switch (inAddress->mSelector) {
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
                    *(CFStringRef*)outData = CFSTR("BeamLink Phone Mic");
                    *outDataSize = sizeof(CFStringRef);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyManufacturer:
                    if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
                    *(CFStringRef*)outData = CFSTR("BeamLink");
                    *outDataSize = sizeof(CFStringRef);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyDeviceUID:
                    if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
                    *(CFStringRef*)outData = CFSTR("com.beamlink.virtualmic.device");
                    *outDataSize = sizeof(CFStringRef);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyModelUID:
                    if (inDataSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
                    *(CFStringRef*)outData = CFSTR("com.beamlink.virtualmic.model");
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
                case kAudioDevicePropertyLatency:
                case kAudioDevicePropertyIsHidden:
                case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
                    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    *(UInt32*)outData = 0;
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyDeviceIsAlive:
                    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    *(UInt32*)outData = 1;
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyDeviceIsRunning:
                    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    *(UInt32*)outData = (atomic_load(&gIOClientCount) > 0) ? 1 : 0;
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyDeviceCanBeDefaultDevice:
                    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    // Allow becoming default INPUT (mic), never default OUTPUT (speakers).
                    *(UInt32*)outData = is_input_scope(inAddress->mScope) ? 1 : 0;
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertySafetyOffset:
                    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    *(UInt32*)outData = 64;
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyZeroTimeStampPeriod:
                    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    *(UInt32*)outData = kZeroTimeStampPeriod;
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyOwnedObjects:
                    if (is_input_scope(inAddress->mScope)) {
                        if (inDataSize < 3 * sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                        ((AudioObjectID*)outData)[0] = kObjectID_Stream_Input;
                        ((AudioObjectID*)outData)[1] = kObjectID_Volume_Input_Master;
                        ((AudioObjectID*)outData)[2] = kObjectID_Mute_Input_Master;
                        *outDataSize = 3 * sizeof(AudioObjectID);
                    } else if (is_output_scope(inAddress->mScope)) {
                        if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                        *(AudioObjectID*)outData = kObjectID_Stream_Output;
                        *outDataSize = sizeof(AudioObjectID);
                    } else {
                        if (inDataSize < 4 * sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                        ((AudioObjectID*)outData)[0] = kObjectID_Stream_Input;
                        ((AudioObjectID*)outData)[1] = kObjectID_Stream_Output;
                        ((AudioObjectID*)outData)[2] = kObjectID_Volume_Input_Master;
                        ((AudioObjectID*)outData)[3] = kObjectID_Mute_Input_Master;
                        *outDataSize = 4 * sizeof(AudioObjectID);
                    }
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyStreams:
                    if (is_input_scope(inAddress->mScope)) {
                        if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                        *(AudioObjectID*)outData = kObjectID_Stream_Input;
                        *outDataSize = sizeof(AudioObjectID);
                    } else if (is_output_scope(inAddress->mScope)) {
                        if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                        *(AudioObjectID*)outData = kObjectID_Stream_Output;
                        *outDataSize = sizeof(AudioObjectID);
                    } else if (is_global_scope(inAddress->mScope)) {
                        if (inDataSize < 2 * sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                        ((AudioObjectID*)outData)[0] = kObjectID_Stream_Input;
                        ((AudioObjectID*)outData)[1] = kObjectID_Stream_Output;
                        *outDataSize = 2 * sizeof(AudioObjectID);
                    } else {
                        *outDataSize = 0;
                    }
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyControlList:
                    if (is_output_scope(inAddress->mScope)) {
                        *outDataSize = 0;
                    } else {
                        if (inDataSize < 2 * sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                        ((AudioObjectID*)outData)[0] = kObjectID_Volume_Input_Master;
                        ((AudioObjectID*)outData)[1] = kObjectID_Mute_Input_Master;
                        *outDataSize = 2 * sizeof(AudioObjectID);
                    }
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyNominalSampleRate:
                    if (inDataSize < sizeof(Float64)) return kAudioHardwareBadPropertySizeError;
                    *(Float64*)outData = kSampleRate;
                    *outDataSize = sizeof(Float64);
                    return kAudioHardwareNoError;
                case kAudioDevicePropertyAvailableNominalSampleRates:
                    if (inDataSize < sizeof(AudioValueRange)) return kAudioHardwareBadPropertySizeError;
                    ((AudioValueRange*)outData)->mMinimum = kSampleRate;
                    ((AudioValueRange*)outData)->mMaximum = kSampleRate;
                    *outDataSize = sizeof(AudioValueRange);
                    return kAudioHardwareNoError;
                default:
                    return kAudioHardwareUnknownPropertyError;
            }

        case kObjectID_Stream_Input:
        case kObjectID_Stream_Output: {
            Boolean isInput = (inObjectID == kObjectID_Stream_Input);
            switch (inAddress->mSelector) {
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
                case kAudioObjectPropertyOwnedObjects:
                    *outDataSize = 0;
                    return kAudioHardwareNoError;
                case kAudioStreamPropertyIsActive:
                    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    *(UInt32*)outData = 1;
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioStreamPropertyDirection:
                    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    *(UInt32*)outData = isInput ? 1 : 0; // 1 = input, 0 = output
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                case kAudioStreamPropertyTerminalType:
                    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    *(UInt32*)outData = isInput ? kAudioStreamTerminalTypeMicrophone : kAudioStreamTerminalTypeSpeaker;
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
                    fill_stream_description((AudioStreamBasicDescription*)outData);
                    *outDataSize = sizeof(AudioStreamBasicDescription);
                    return kAudioHardwareNoError;
                case kAudioStreamPropertyAvailableVirtualFormats:
                case kAudioStreamPropertyAvailablePhysicalFormats: {
                    if (inDataSize < sizeof(AudioStreamRangedDescription)) return kAudioHardwareBadPropertySizeError;
                    AudioStreamRangedDescription* ranged = (AudioStreamRangedDescription*)outData;
                    fill_stream_description(&ranged->mFormat);
                    ranged->mSampleRateRange.mMinimum = kSampleRate;
                    ranged->mSampleRateRange.mMaximum = kSampleRate;
                    *outDataSize = sizeof(AudioStreamRangedDescription);
                    return kAudioHardwareNoError;
                }
                default:
                    return kAudioHardwareUnknownPropertyError;
            }
        }

        case kObjectID_Volume_Input_Master:
            switch (inAddress->mSelector) {
                case kAudioObjectPropertyBaseClass:
                    if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                    *(AudioClassID*)outData = kAudioLevelControlClassID;
                    *outDataSize = sizeof(AudioClassID);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyClass:
                    if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                    *(AudioClassID*)outData = kAudioVolumeControlClassID;
                    *outDataSize = sizeof(AudioClassID);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyOwner:
                    if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                    *(AudioObjectID*)outData = kObjectID_Device;
                    *outDataSize = sizeof(AudioObjectID);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyOwnedObjects:
                    *outDataSize = 0;
                    return kAudioHardwareNoError;
                case kAudioControlPropertyScope:
                    if (inDataSize < sizeof(AudioObjectPropertyScope)) return kAudioHardwareBadPropertySizeError;
                    *(AudioObjectPropertyScope*)outData = kAudioObjectPropertyScopeInput;
                    *outDataSize = sizeof(AudioObjectPropertyScope);
                    return kAudioHardwareNoError;
                case kAudioControlPropertyElement:
                    if (inDataSize < sizeof(AudioObjectPropertyElement)) return kAudioHardwareBadPropertySizeError;
                    *(AudioObjectPropertyElement*)outData = kAudioObjectPropertyElementMain;
                    *outDataSize = sizeof(AudioObjectPropertyElement);
                    return kAudioHardwareNoError;
                case kAudioLevelControlPropertyScalarValue:
                    if (inDataSize < sizeof(Float32)) return kAudioHardwareBadPropertySizeError;
                    *(Float32*)outData = atomic_load(&gInputVolumeScalar);
                    *outDataSize = sizeof(Float32);
                    return kAudioHardwareNoError;
                case kAudioLevelControlPropertyDecibelValue:
                    if (inDataSize < sizeof(Float32)) return kAudioHardwareBadPropertySizeError;
                    *(Float32*)outData = scalar_to_db(atomic_load(&gInputVolumeScalar));
                    *outDataSize = sizeof(Float32);
                    return kAudioHardwareNoError;
                case kAudioLevelControlPropertyDecibelRange:
                    if (inDataSize < sizeof(AudioValueRange)) return kAudioHardwareBadPropertySizeError;
                    ((AudioValueRange*)outData)->mMinimum = kMinVolumeDB;
                    ((AudioValueRange*)outData)->mMaximum = kMaxVolumeDB;
                    *outDataSize = sizeof(AudioValueRange);
                    return kAudioHardwareNoError;
                case kAudioLevelControlPropertyConvertScalarToDecibels: {
                    if (inDataSize < sizeof(Float32)) return kAudioHardwareBadPropertySizeError;
                    Float32 s = *(Float32*)outData;
                    *(Float32*)outData = scalar_to_db(s);
                    *outDataSize = sizeof(Float32);
                    return kAudioHardwareNoError;
                }
                case kAudioLevelControlPropertyConvertDecibelsToScalar: {
                    if (inDataSize < sizeof(Float32)) return kAudioHardwareBadPropertySizeError;
                    Float32 d = *(Float32*)outData;
                    *(Float32*)outData = db_to_scalar(d);
                    *outDataSize = sizeof(Float32);
                    return kAudioHardwareNoError;
                }
                default:
                    return kAudioHardwareUnknownPropertyError;
            }

        case kObjectID_Mute_Input_Master:
            switch (inAddress->mSelector) {
                case kAudioObjectPropertyBaseClass:
                    if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                    *(AudioClassID*)outData = kAudioBooleanControlClassID;
                    *outDataSize = sizeof(AudioClassID);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyClass:
                    if (inDataSize < sizeof(AudioClassID)) return kAudioHardwareBadPropertySizeError;
                    *(AudioClassID*)outData = kAudioMuteControlClassID;
                    *outDataSize = sizeof(AudioClassID);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyOwner:
                    if (inDataSize < sizeof(AudioObjectID)) return kAudioHardwareBadPropertySizeError;
                    *(AudioObjectID*)outData = kObjectID_Device;
                    *outDataSize = sizeof(AudioObjectID);
                    return kAudioHardwareNoError;
                case kAudioObjectPropertyOwnedObjects:
                    *outDataSize = 0;
                    return kAudioHardwareNoError;
                case kAudioControlPropertyScope:
                    if (inDataSize < sizeof(AudioObjectPropertyScope)) return kAudioHardwareBadPropertySizeError;
                    *(AudioObjectPropertyScope*)outData = kAudioObjectPropertyScopeInput;
                    *outDataSize = sizeof(AudioObjectPropertyScope);
                    return kAudioHardwareNoError;
                case kAudioControlPropertyElement:
                    if (inDataSize < sizeof(AudioObjectPropertyElement)) return kAudioHardwareBadPropertySizeError;
                    *(AudioObjectPropertyElement*)outData = kAudioObjectPropertyElementMain;
                    *outDataSize = sizeof(AudioObjectPropertyElement);
                    return kAudioHardwareNoError;
                case kAudioBooleanControlPropertyValue:
                    if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                    *(UInt32*)outData = atomic_load(&gInputMute);
                    *outDataSize = sizeof(UInt32);
                    return kAudioHardwareNoError;
                default:
                    return kAudioHardwareUnknownPropertyError;
            }

        default:
            return kAudioHardwareBadObjectError;
    }
}

static OSStatus BeamLinkMic_SetPropertyData(
    AudioServerPlugInDriverRef inDriver,
    AudioObjectID inObjectID,
    pid_t inClientProcessID,
    const AudioObjectPropertyAddress* inAddress,
    UInt32 inQualifierDataSize,
    const void* inQualifierData,
    UInt32 inDataSize,
    const void* inData
) {
    (void)inDriver; (void)inClientProcessID;
    (void)inQualifierDataSize; (void)inQualifierData;
    if (!inAddress || !inData) return kAudioHardwareIllegalOperationError;

    if (inObjectID == kObjectID_Volume_Input_Master) {
        if (inDataSize < sizeof(Float32)) return kAudioHardwareBadPropertySizeError;
        float scalar = atomic_load(&gInputVolumeScalar);
        if (inAddress->mSelector == kAudioLevelControlPropertyScalarValue) {
            scalar = *(const Float32*)inData;
        } else if (inAddress->mSelector == kAudioLevelControlPropertyDecibelValue) {
            scalar = db_to_scalar(*(const Float32*)inData);
        } else {
            return kAudioHardwareUnsupportedOperationError;
        }
        if (scalar < 0.0f) scalar = 0.0f;
        if (scalar > 1.0f) scalar = 1.0f;
        atomic_store(&gInputVolumeScalar, scalar);
        if (gPlugInHost) {
            AudioObjectPropertyAddress changed[2] = {
                { kAudioLevelControlPropertyScalarValue, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain },
                { kAudioLevelControlPropertyDecibelValue, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain }
            };
            gPlugInHost->PropertiesChanged(gPlugInHost, kObjectID_Volume_Input_Master, 2, changed);
        }
        return kAudioHardwareNoError;
    }

    if (inObjectID == kObjectID_Mute_Input_Master) {
        if (inAddress->mSelector != kAudioBooleanControlPropertyValue) return kAudioHardwareUnsupportedOperationError;
        if (inDataSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
        UInt32 muteVal = (*(const UInt32*)inData) ? 1 : 0;
        atomic_store(&gInputMute, muteVal);
        if (gPlugInHost) {
            AudioObjectPropertyAddress changed = {
                kAudioBooleanControlPropertyValue, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain
            };
            gPlugInHost->PropertiesChanged(gPlugInHost, kObjectID_Mute_Input_Master, 1, &changed);
        }
        return kAudioHardwareNoError;
    }

    return kAudioHardwareUnsupportedOperationError;
}

// MARK: - Real-time IO (lock-free SPSC ring buffer)

static OSStatus BeamLinkMic_StartIO(
    AudioServerPlugInDriverRef inDriver,
    AudioObjectID inDeviceObjectID,
    UInt32 inClientID
) {
    (void)inDriver; (void)inClientID;
    if (inDeviceObjectID != kObjectID_Device) return kAudioHardwareBadObjectError;
    uint32_t prev = atomic_fetch_add(&gIOClientCount, 1);
    if (prev == 0) {
        memset(gRingBuffer, 0, sizeof(gRingBuffer));
        atomic_store(&gWriteIdx, 0);
        atomic_store(&gReadIdx, 0);
        atomic_store(&gAnchorHostTime, mach_absolute_time());
    }
    return kAudioHardwareNoError;
}

static OSStatus BeamLinkMic_StopIO(
    AudioServerPlugInDriverRef inDriver,
    AudioObjectID inDeviceObjectID,
    UInt32 inClientID
) {
    (void)inDriver; (void)inClientID;
    if (inDeviceObjectID != kObjectID_Device) return kAudioHardwareBadObjectError;
    uint32_t cur = atomic_load(&gIOClientCount);
    if (cur > 0) {
        atomic_fetch_sub(&gIOClientCount, 1);
    }
    return kAudioHardwareNoError;
}

static OSStatus BeamLinkMic_GetZeroTimeStamp(
    AudioServerPlugInDriverRef inDriver,
    AudioObjectID inDeviceObjectID,
    UInt32 inClientID,
    Float64* outSampleTime,
    UInt64* outHostTime,
    UInt64* outSeed
) {
    (void)inDriver; (void)inClientID;
    if (inDeviceObjectID != kObjectID_Device) return kAudioHardwareBadObjectError;
    uint64_t anchor = atomic_load(&gAnchorHostTime);
    uint64_t now = mach_absolute_time();
    double ticksPerCycle = (double)kZeroTimeStampPeriod * gHostTicksPerFrame;
    if (ticksPerCycle <= 0.0) ticksPerCycle = 1.0;

    double elapsed = (now >= anchor) ? (double)(now - anchor) : 0.0;
    uint64_t cycle = (uint64_t)(elapsed / ticksPerCycle);
    *outSampleTime = (Float64)(cycle * kZeroTimeStampPeriod);
    *outHostTime   = anchor + (uint64_t)((double)cycle * ticksPerCycle);
    *outSeed       = 1;
    return kAudioHardwareNoError;
}

static OSStatus BeamLinkMic_WillDoIOOperation(
    AudioServerPlugInDriverRef inDriver,
    AudioObjectID inDeviceObjectID,
    UInt32 inClientID,
    UInt32 inOperationID,
    Boolean* outWillDo,
    Boolean* outIsInPlace
) {
    (void)inDriver; (void)inClientID;
    if (inDeviceObjectID != kObjectID_Device) return kAudioHardwareBadObjectError;
    Boolean willDo = (inOperationID == kAudioServerPlugInIOOperationWriteMix ||
                      inOperationID == kAudioServerPlugInIOOperationReadInput);
    *outWillDo = willDo;
    *outIsInPlace = true;
    return kAudioHardwareNoError;
}

static OSStatus BeamLinkMic_BeginIOOperation(
    AudioServerPlugInDriverRef inDriver,
    AudioObjectID inDeviceObjectID,
    UInt32 inClientID,
    UInt32 inOperationID,
    UInt32 inIOBufferFrameSize,
    const AudioServerPlugInIOCycleInfo* inIOCycleInfo
) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientID;
    (void)inOperationID; (void)inIOBufferFrameSize; (void)inIOCycleInfo;
    return kAudioHardwareNoError;
}

static OSStatus BeamLinkMic_DoIOOperation(
    AudioServerPlugInDriverRef inDriver,
    AudioObjectID inDeviceObjectID,
    AudioObjectID inStreamObjectID,
    UInt32 inClientID,
    UInt32 inOperationID,
    UInt32 inIOBufferFrameSize,
    const AudioServerPlugInIOCycleInfo* inIOCycleInfo,
    void* ioMainBuffer,
    void* ioSecondaryBuffer
) {
    (void)inDriver; (void)inStreamObjectID; (void)inClientID;
    (void)inIOCycleInfo; (void)ioSecondaryBuffer;
    if (inDeviceObjectID != kObjectID_Device || !ioMainBuffer) return kAudioHardwareNoError;

    float* buf = (float*)ioMainBuffer;
    uint32_t frames = inIOBufferFrameSize;

    if (inOperationID == kAudioServerPlugInIOOperationWriteMix) {
        uint64_t w = atomic_load_explicit(&gWriteIdx, memory_order_relaxed);
        for (uint32_t i = 0; i < frames; i++) {
            gRingBuffer[(w + i) & kRingMask] = buf[i];
        }
        atomic_store_explicit(&gWriteIdx, w + frames, memory_order_release);
    } else if (inOperationID == kAudioServerPlugInIOOperationReadInput) {
        uint64_t w = atomic_load_explicit(&gWriteIdx, memory_order_acquire);
        uint64_t r = atomic_load_explicit(&gReadIdx, memory_order_relaxed);
        uint64_t avail = (w >= r) ? (w - r) : 0;

        // Keep latency bounded if writer got ahead of reader.
        if (avail > kMaxLatencyFrames) {
            r = w - kSnapBackFrames;
            avail = kSnapBackFrames;
        }
        float gain = atomic_load_explicit(&gInputMute, memory_order_relaxed)
            ? 0.0f
            : atomic_load_explicit(&gInputVolumeScalar, memory_order_relaxed);
        if (avail >= frames) {
            for (uint32_t i = 0; i < frames; i++) {
                buf[i] = gRingBuffer[(r + i) & kRingMask] * gain;
            }
            atomic_store_explicit(&gReadIdx, r + frames, memory_order_relaxed);
        } else {
            for (uint32_t i = 0; i < avail; i++) {
                buf[i] = gRingBuffer[(r + i) & kRingMask] * gain;
            }
            if (frames > avail) {
                memset(buf + avail, 0, (frames - avail) * sizeof(float));
            }
            atomic_store_explicit(&gReadIdx, r + avail, memory_order_relaxed);
        }
    }
    return kAudioHardwareNoError;
}

static OSStatus BeamLinkMic_EndIOOperation(
    AudioServerPlugInDriverRef inDriver,
    AudioObjectID inDeviceObjectID,
    UInt32 inClientID,
    UInt32 inOperationID,
    UInt32 inIOBufferFrameSize,
    const AudioServerPlugInIOCycleInfo* inIOCycleInfo
) {
    (void)inDriver; (void)inDeviceObjectID; (void)inClientID;
    (void)inOperationID; (void)inIOBufferFrameSize; (void)inIOCycleInfo;
    return kAudioHardwareNoError;
}

// MARK: - Driver Interface Table & Factory

static AudioServerPlugInDriverInterface gDriverInterface = {
    NULL,
    BeamLinkMic_QueryInterface,
    BeamLinkMic_AddRef,
    BeamLinkMic_Release,
    BeamLinkMic_Initialize,
    BeamLinkMic_CreateDevice,
    BeamLinkMic_DestroyDevice,
    BeamLinkMic_AddDeviceClient,
    BeamLinkMic_RemoveDeviceClient,
    BeamLinkMic_PerformDeviceConfigurationChange,
    BeamLinkMic_AbortDeviceConfigurationChange,
    BeamLinkMic_HasProperty,
    BeamLinkMic_IsPropertySettable,
    BeamLinkMic_GetPropertyDataSize,
    BeamLinkMic_GetPropertyData,
    BeamLinkMic_SetPropertyData,
    BeamLinkMic_StartIO,
    BeamLinkMic_StopIO,
    BeamLinkMic_GetZeroTimeStamp,
    BeamLinkMic_WillDoIOOperation,
    BeamLinkMic_BeginIOOperation,
    BeamLinkMic_DoIOOperation,
    BeamLinkMic_EndIOOperation
};

static AudioServerPlugInDriverInterface* gDriverInterfacePtr = &gDriverInterface;

void* BeamLinkMic_Create(CFAllocatorRef inAllocator, CFUUIDRef inRequestedTypeUUID) {
    (void)inAllocator;
    if (inRequestedTypeUUID && CFEqual(inRequestedTypeUUID, kAudioServerPlugInTypeUUID)) {
        gPlugInRefCount++;
        return &gDriverInterfacePtr;
    }
    return NULL;
}
