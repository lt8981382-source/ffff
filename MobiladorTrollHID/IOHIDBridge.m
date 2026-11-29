// language: Objective-C, file: MobiladorTrollHID/IOHIDBridge.m, target: iOS 14.0+ (TrollStore)
#import "IOHIDBridge.h"

#import <CoreFoundation/CoreFoundation.h>
#import <dlfcn.h>
#import <mach/mach_time.h>

typedef CFTypeRef IOHIDEventRef;
typedef CFTypeRef IOHIDEventSystemClientRef;
typedef CFTypeRef IOHIDServiceClientRef;
typedef double IOHIDFloat;

typedef IOHIDEventSystemClientRef (*fn_IOHIDEventSystemClientCreate)(CFAllocatorRef allocator);
typedef void (*fn_IOHIDEventSystemClientDispatchEvent)(IOHIDEventSystemClientRef client, IOHIDEventRef event);
typedef CFArrayRef (*fn_IOHIDEventSystemClientCopyServices)(IOHIDEventSystemClientRef client);
typedef Boolean (*fn_IOHIDServiceClientConformsTo)(IOHIDServiceClientRef service, uint32_t usagePage, uint32_t usage);
typedef CFTypeRef (*fn_IOHIDServiceClientGetRegistryID)(IOHIDServiceClientRef service);
typedef IOHIDEventRef (*fn_IOHIDEventCreateDigitizerEvent)(
    CFAllocatorRef allocator,
    uint64_t timeStamp,
    uint32_t transducerType,
    uint32_t index,
    uint32_t identity,
    uint32_t eventMask,
    uint32_t buttonMask,
    IOHIDFloat x,
    IOHIDFloat y,
    IOHIDFloat z,
    IOHIDFloat tipPressure,
    IOHIDFloat barrelPressure,
    Boolean range,
    Boolean touch,
    uint32_t options);
typedef IOHIDEventRef (*fn_IOHIDEventCreateDigitizerFingerEvent)(
    CFAllocatorRef allocator,
    uint64_t timeStamp,
    uint32_t index,
    uint32_t identity,
    uint32_t eventMask,
    IOHIDFloat x,
    IOHIDFloat y,
    IOHIDFloat z,
    IOHIDFloat tipPressure,
    IOHIDFloat twist,
    Boolean range,
    Boolean touch,
    uint32_t options);
typedef void (*fn_IOHIDEventAppendEvent)(IOHIDEventRef parent, IOHIDEventRef child, uint32_t options);
typedef void (*fn_IOHIDEventSetIntegerValue)(IOHIDEventRef event, uint32_t field, CFIndex value);
typedef void (*fn_IOHIDEventSetFloatValue)(IOHIDEventRef event, uint32_t field, IOHIDFloat value);
typedef void (*fn_IOHIDEventSetSenderID)(IOHIDEventRef event, uint64_t senderID);

enum {
    kMobiladorDigitizerTransducerHand   = 3,
    kMobiladorDigitizerEventRange       = (1u << 0),
    kMobiladorDigitizerEventTouch       = (1u << 1),
    kMobiladorDigitizerEventPosition    = (1u << 2),
    kMobiladorDigitizerEventIdentity    = (1u << 5),
    kMobiladorFieldDigitizerCollection  = 0xB000Bu,
    kMobiladorFieldDigitizerMajorRadius = 0xB0014u,
    kMobiladorFieldDigitizerMinorRadius = 0xB0015u,
    kMobiladorFieldIsDisplayIntegrated  = 0xB0019u,
    kMobiladorMaxFingers = 5
};

static const uint64_t kMobiladorFallbackSenderID = 0x8000000817319372ULL;

@implementation IOHIDBridge {
    void *_iokitHandle;
    IOHIDEventSystemClientRef _client;
    uint64_t _senderID;
    fn_IOHIDEventSystemClientDispatchEvent _dispatchEvent;
    fn_IOHIDEventCreateDigitizerEvent _createDigitizer;
    fn_IOHIDEventCreateDigitizerFingerEvent _createFinger;
    fn_IOHIDEventAppendEvent _appendEvent;
    fn_IOHIDEventSetIntegerValue _setIntVal;
    fn_IOHIDEventSetFloatValue _setFloatVal;
    fn_IOHIDEventSetSenderID _setSenderID;

    BOOL _fingerDown[kMobiladorMaxFingers];
    IOHIDFloat _lastX[kMobiladorMaxFingers];
    IOHIDFloat _lastY[kMobiladorMaxFingers];
}

+ (instancetype)shared {
    static IOHIDBridge *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[IOHIDBridge alloc] init];
    });
    return instance;
}

- (uint64_t)discoverTouchscreenSenderID {
    if (!_client || !_iokitHandle) return kMobiladorFallbackSenderID;

    fn_IOHIDEventSystemClientCopyServices copyServices =
        (fn_IOHIDEventSystemClientCopyServices)dlsym(_iokitHandle, "IOHIDEventSystemClientCopyServices");
    fn_IOHIDServiceClientConformsTo conformsTo =
        (fn_IOHIDServiceClientConformsTo)dlsym(_iokitHandle, "IOHIDServiceClientConformsTo");
    fn_IOHIDServiceClientGetRegistryID getRegID =
        (fn_IOHIDServiceClientGetRegistryID)dlsym(_iokitHandle, "IOHIDServiceClientGetRegistryID");

    if (!copyServices || !getRegID) return kMobiladorFallbackSenderID;

    CFArrayRef services = copyServices(_client);
    if (!services) return kMobiladorFallbackSenderID;

    uint64_t foundID = 0;
    CFIndex count = CFArrayGetCount(services);
    for (CFIndex i = 0; i < count; ++i) {
        IOHIDServiceClientRef svc = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(services, i);
        if (!svc) continue;
        // Usage Page 0x0D (Digitizer), Usage 0x04 (Touch Screen) or 0x05 (Touch Pad / Multi-touch)
        BOOL isTouch = conformsTo && (conformsTo(svc, 0x0D, 0x04) || conformsTo(svc, 0x0D, 0x05));
        if (!isTouch) continue;
        CFTypeRef regObj = getRegID(svc);
        if (regObj && CFGetTypeID(regObj) == CFNumberGetTypeID()) {
            uint64_t val = 0;
            if (CFNumberGetValue((CFNumberRef)regObj, kCFNumberSInt64Type, &val) && val != 0) {
                foundID = val;
                break;
            }
        }
    }
    CFRelease(services);
    return (foundID != 0) ? foundID : kMobiladorFallbackSenderID;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _senderID = kMobiladorFallbackSenderID;
        _iokitHandle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
        if (_iokitHandle) {
            fn_IOHIDEventSystemClientCreate createClient =
                (fn_IOHIDEventSystemClientCreate)dlsym(_iokitHandle, "IOHIDEventSystemClientCreate");
            _dispatchEvent =
                (fn_IOHIDEventSystemClientDispatchEvent)dlsym(_iokitHandle, "IOHIDEventSystemClientDispatchEvent");
            _createDigitizer =
                (fn_IOHIDEventCreateDigitizerEvent)dlsym(_iokitHandle, "IOHIDEventCreateDigitizerEvent");
            _createFinger =
                (fn_IOHIDEventCreateDigitizerFingerEvent)dlsym(_iokitHandle, "IOHIDEventCreateDigitizerFingerEvent");
            _appendEvent =
                (fn_IOHIDEventAppendEvent)dlsym(_iokitHandle, "IOHIDEventAppendEvent");
            _setIntVal =
                (fn_IOHIDEventSetIntegerValue)dlsym(_iokitHandle, "IOHIDEventSetIntegerValue");
            _setFloatVal =
                (fn_IOHIDEventSetFloatValue)dlsym(_iokitHandle, "IOHIDEventSetFloatValue");
            _setSenderID =
                (fn_IOHIDEventSetSenderID)dlsym(_iokitHandle, "IOHIDEventSetSenderID");

            if (createClient && _dispatchEvent && _createDigitizer && _createFinger && _appendEvent) {
                _client = createClient(kCFAllocatorDefault);
                if (_client) {
                    _senderID = [self discoverTouchscreenSenderID];
                }
            }
        }
        for (int i = 0; i < kMobiladorMaxFingers; ++i) {
            _fingerDown[i] = NO;
            _lastX[i] = 0.5;
            _lastY[i] = 0.5;
        }
    }
    return self;
}

- (BOOL)ready {
    return (_client != NULL);
}

- (uint64_t)senderID {
    return _senderID;
}

- (void)dispatchContacts:(const MobiladorContactWire *)contacts
                   count:(uint8_t)count
              panicClear:(BOOL)panicClear {
    if (!_client) return;

    if (panicClear || count == 0 || contacts == NULL) {
        [self liftAllFingers];
        return;
    }

    const uint64_t ts = mach_absolute_time();
    BOOL anyTouching = NO;
    BOOL present[kMobiladorMaxFingers] = {NO, NO, NO, NO, NO};
    BOOL nextDown[kMobiladorMaxFingers] = {NO, NO, NO, NO, NO};
    IOHIDFloat nextX[kMobiladorMaxFingers];
    IOHIDFloat nextY[kMobiladorMaxFingers];
    for (int i = 0; i < kMobiladorMaxFingers; ++i) {
        nextX[i] = _lastX[i];
        nextY[i] = _lastY[i];
    }

    uint8_t n = (count > kMobiladorMaxFingers) ? kMobiladorMaxFingers : count;
    for (uint8_t i = 0; i < n; ++i) {
        uint8_t fid = contacts[i].finger_id;
        if (fid >= kMobiladorMaxFingers) continue;
        present[fid] = YES;
        nextDown[fid] = (contacts[i].touching != 0);
        nextX[fid] = (IOHIDFloat)contacts[i].hid_x / 65535.0;
        nextY[fid] = (IOHIDFloat)contacts[i].hid_y / 65535.0;
        if (nextDown[fid]) anyTouching = YES;
    }

    uint32_t parentMask = kMobiladorDigitizerEventRange | kMobiladorDigitizerEventTouch;
    IOHIDEventRef parent = _createDigitizer(
        kCFAllocatorDefault,
        ts,
        kMobiladorDigitizerTransducerHand,
        0,
        0,
        parentMask,
        0,
        0.0, 0.0, 0.0,
        0.0, 0.0,
        anyTouching ? true : false,
        anyTouching ? true : false,
        0);
    if (!parent) return;

    if (_setIntVal) {
        _setIntVal(parent, kMobiladorFieldIsDisplayIntegrated, 1);
        _setIntVal(parent, kMobiladorFieldDigitizerCollection, 1);
    }

    BOOL appendedAny = NO;
    for (int fid = 0; fid < kMobiladorMaxFingers; ++fid) {
        BOOL wasDown = _fingerDown[fid];
        BOOL isDown = present[fid] ? nextDown[fid] : NO;

        if (!wasDown && !isDown) {
            continue;
        }

        uint32_t fmask = 0;
        if (!wasDown && isDown) {
            fmask = kMobiladorDigitizerEventIdentity | kMobiladorDigitizerEventRange |
                    kMobiladorDigitizerEventTouch | kMobiladorDigitizerEventPosition;
        } else if (wasDown && isDown) {
            fmask = kMobiladorDigitizerEventPosition;
        } else {
            fmask = kMobiladorDigitizerEventRange | kMobiladorDigitizerEventTouch;
        }

        IOHIDFloat fx = present[fid] ? nextX[fid] : _lastX[fid];
        IOHIDFloat fy = present[fid] ? nextY[fid] : _lastY[fid];
        IOHIDEventRef child = _createFinger(
            kCFAllocatorDefault,
            ts,
            (uint32_t)(fid + 1),
            (uint32_t)(fid + 1),
            fmask,
            fx,
            fy,
            0.0,
            isDown ? 1.0 : 0.0,
            0.0,
            isDown ? true : false,
            isDown ? true : false,
            0);
        if (child) {
            if (_setIntVal) {
                _setIntVal(child, kMobiladorFieldIsDisplayIntegrated, 1);
            }
            if (_setFloatVal && isDown) {
                _setFloatVal(child, kMobiladorFieldDigitizerMajorRadius, 0.04);
                _setFloatVal(child, kMobiladorFieldDigitizerMinorRadius, 0.04);
            }
            _appendEvent(parent, child, 0);
            CFRelease(child);
            appendedAny = YES;
        }

        _fingerDown[fid] = isDown;
        _lastX[fid] = fx;
        _lastY[fid] = fy;
    }

    if (appendedAny) {
        if (_setSenderID) {
            _setSenderID(parent, _senderID);
        }
        _dispatchEvent(_client, parent);
    }
    CFRelease(parent);
}

- (void)liftAllFingers {
    if (!_client) return;
    BOOL anyWasDown = NO;
    for (int i = 0; i < kMobiladorMaxFingers; ++i) {
        if (_fingerDown[i]) {
            anyWasDown = YES;
            break;
        }
    }
    if (!anyWasDown) return;

    const uint64_t ts = mach_absolute_time();
    IOHIDEventRef parent = _createDigitizer(
        kCFAllocatorDefault,
        ts,
        kMobiladorDigitizerTransducerHand,
        0,
        0,
        kMobiladorDigitizerEventRange | kMobiladorDigitizerEventTouch,
        0,
        0.0, 0.0, 0.0,
        0.0, 0.0,
        false,
        false,
        0);
    if (!parent) return;

    if (_setIntVal) {
        _setIntVal(parent, kMobiladorFieldIsDisplayIntegrated, 1);
        _setIntVal(parent, kMobiladorFieldDigitizerCollection, 1);
    }
    for (int fid = 0; fid < kMobiladorMaxFingers; ++fid) {
        if (!_fingerDown[fid]) continue;
        IOHIDEventRef child = _createFinger(
            kCFAllocatorDefault,
            ts,
            (uint32_t)(fid + 1),
            (uint32_t)(fid + 1),
            kMobiladorDigitizerEventRange | kMobiladorDigitizerEventTouch,
            _lastX[fid],
            _lastY[fid],
            0.0,
            0.0,
            0.0,
            false,
            false,
            0);
        if (child) {
            if (_setIntVal) {
                _setIntVal(child, kMobiladorFieldIsDisplayIntegrated, 1);
            }
            _appendEvent(parent, child, 0);
            CFRelease(child);
        }
        _fingerDown[fid] = NO;
    }
    if (_setSenderID) {
        _setSenderID(parent, _senderID);
    }
    _dispatchEvent(_client, parent);
    CFRelease(parent);
}

@end
