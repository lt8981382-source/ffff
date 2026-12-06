// language: Objective-C, file: MobiladorTrollHID/IOHIDBridge.m, target: iOS 14.0-17.0 (TrollStore)
#import "IOHIDBridge.h"

#import <CoreFoundation/CoreFoundation.h>
#import <dlfcn.h>
#import <mach/mach_time.h>
#import <unistd.h>

typedef CFTypeRef IOHIDEventRef;
typedef CFTypeRef IOHIDEventSystemClientRef;
typedef CFTypeRef IOHIDServiceClientRef;
typedef CFTypeRef IOHIDUserDeviceRef;
typedef double IOHIDFloat;
typedef uint32_t io_object_t;
typedef uint32_t io_iterator_t;
typedef uint32_t io_registry_entry_t;

typedef IOHIDEventSystemClientRef (*fn_IOHIDEventSystemClientCreate)(CFAllocatorRef allocator);
typedef IOHIDEventSystemClientRef (*fn_IOHIDEventSystemClientCreateWithType)(
    CFAllocatorRef allocator, int type, CFDictionaryRef attributes);
typedef void (*fn_IOHIDEventSystemClientSetMatching)(IOHIDEventSystemClientRef client, CFDictionaryRef match);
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

// IOHIDUserDevice (Kernel Virtual HID Digitizer — requires SetDispatchQueue + Activate on iOS 14-17!)
typedef IOHIDUserDeviceRef (*fn_IOHIDUserDeviceCreateWithProperties)(
    CFAllocatorRef allocator, CFDictionaryRef properties, uint32_t options);
typedef IOHIDUserDeviceRef (*fn_IOHIDUserDeviceCreate)(
    CFAllocatorRef allocator, CFDictionaryRef properties);
typedef void (*fn_IOHIDUserDeviceSetDispatchQueue)(
    IOHIDUserDeviceRef device, dispatch_queue_t queue);
typedef void (*fn_IOHIDUserDeviceActivate)(
    IOHIDUserDeviceRef device);
typedef void (*fn_IOHIDUserDeviceScheduleWithRunLoop)(
    IOHIDUserDeviceRef device, CFRunLoopRef runLoop, CFStringRef runLoopMode);
typedef int32_t (*fn_IOHIDUserDeviceHandleReportWithTimeStamp)(
    IOHIDUserDeviceRef device, uint64_t timestamp, const uint8_t *report, CFIndex reportLength);
typedef int32_t (*fn_IOHIDUserDeviceHandleReport)(
    IOHIDUserDeviceRef device, const uint8_t *report, CFIndex reportLength);

// Direct IORegistry lookup for hardware touchscreen RegistryEntryID (works even if CopyServices returns NULL)
typedef CFMutableDictionaryRef (*fn_IOServiceMatching)(const char *name);
typedef int32_t (*fn_IOServiceGetMatchingServices)(uint32_t mainPort, CFDictionaryRef matching, io_iterator_t *existing);
typedef io_object_t (*fn_IOIteratorNext)(io_iterator_t iterator);
typedef int32_t (*fn_IOObjectRelease)(io_object_t object);
typedef int32_t (*fn_IORegistryEntryGetRegistryEntryID)(io_registry_entry_t entry, uint64_t *entryID);
typedef CFTypeRef (*fn_IORegistryEntryCreateCFProperty)(
    io_registry_entry_t entry, CFStringRef key, CFAllocatorRef allocator, uint32_t options);

enum {
    kMobiladorDigitizerTransducerHand   = 3,
    kMobiladorDigitizerEventRange       = (1u << 0),
    kMobiladorDigitizerEventTouch       = (1u << 1),
    kMobiladorDigitizerEventPosition    = (1u << 2),
    kMobiladorDigitizerEventIdentity    = (1u << 5),

    kMobiladorEventOptionIsAbsolute     = (1u << 0),
    kMobiladorEventOptionIsCollection   = (1u << 1),

    // Verified Apple IOHIDEventFieldDefs.h constants (kIOHIDEventTypeDigitizer = 11 -> base 0xB0000):
    kMobiladorFieldIsBuiltIn            = 0x00000004u,
    kMobiladorFieldDigitizerMajorRadius = 0x000B0014u,
    kMobiladorFieldDigitizerMinorRadius = 0x000B0015u,
    kMobiladorFieldDigitizerCollection  = 0x000B0016u,
    kMobiladorFieldIsDisplayIntegrated  = 0x000B0019u,

    kMobiladorMaxFingers = 10
};

static const uint64_t kMobiladorFallbackSenderID = 0x8000000817319372ULL;

// Build a standard USB HID 1.11 10-Finger Display-Integrated Touch Screen Report Descriptor.
// Layout (Report ID 1, 62 bytes total):
//   byte 0: report_id = 0x01
//   bytes 1..60: 10 x 6-byte finger slots:
//     [0]: bit0 = TipSwitch (0x42), bit1 = InRange (0x32), bits2..7 = pad
//     [1]: Contact Identifier (0x51), 1..10
//     [2..3]: X (0..32767 LE, strictly positive signed 16-bit!)
//     [4..5]: Y (0..32767 LE, strictly positive signed 16-bit!)
//   byte 61: Contact Count (0x54), 0..10
static NSData *BuildMultitouchReportDescriptor(void) {
    static const uint8_t kHeader[] = {
        0x05, 0x0D,        // Usage Page (Digitizers)
        0x09, 0x04,        // Usage (Touch Screen)
        0xA1, 0x01,        // Collection (Application)
        0x85, 0x01         //   Report ID (1)
    };
    static const uint8_t kFingerSlot[] = {
        0x05, 0x0D,        //   Usage Page (Digitizers)
        0x09, 0x22,        //   Usage (Finger)
        0xA1, 0x02,        //   Collection (Logical)
        0x09, 0x42,        //     Usage (Tip Switch)
        0x09, 0x32,        //     Usage (In Range)
        0x15, 0x00,        //     Logical Minimum (0)
        0x25, 0x01,        //     Logical Maximum (1)
        0x75, 0x01,        //     Report Size (1)
        0x95, 0x02,        //     Report Count (2)
        0x81, 0x02,        //     Input (Data, Var, Abs)
        0x75, 0x06,        //     Report Size (6)
        0x95, 0x01,        //     Report Count (1)
        0x81, 0x03,        //     Input (Const, Var, Abs)  -- padding to 1 byte
        0x09, 0x51,        //     Usage (Contact Identifier)
        0x15, 0x00,        //     Logical Minimum (0)
        0x25, 0x7F,        //     Logical Maximum (127)
        0x75, 0x08,        //     Report Size (8)
        0x95, 0x01,        //     Report Count (1)
        0x81, 0x02,        //     Input (Data, Var, Abs)
        0x05, 0x01,        //     Usage Page (Generic Desktop)
        0x15, 0x00,        //     Logical Minimum (0)
        0x26, 0xFF, 0x7F,  //     Logical Maximum (32767)
        0x35, 0x00,        //     Physical Minimum (0)
        0x46, 0xFF, 0x7F,  //     Physical Maximum (32767)
        0x09, 0x30,        //     Usage (X)
        0x09, 0x31,        //     Usage (Y)
        0x75, 0x10,        //     Report Size (16)
        0x95, 0x02,        //     Report Count (2)
        0x81, 0x02,        //     Input (Data, Var, Abs)
        0xC0               //   End Collection (Logical)
    };
    static const uint8_t kFooter[] = {
        0x05, 0x0D,        //   Usage Page (Digitizers)
        0x09, 0x54,        //   Usage (Contact Count)
        0x15, 0x00,        //   Logical Minimum (0)
        0x25, 0x0A,        //   Logical Maximum (10)
        0x75, 0x08,        //   Report Size (8)
        0x95, 0x01,        //   Report Count (1)
        0x81, 0x02,        //   Input (Data, Var, Abs)
        0xC0               // End Collection (Application)
    };

    NSMutableData *desc = [NSMutableData dataWithCapacity:sizeof(kHeader) + sizeof(kFingerSlot) * kMobiladorMaxFingers + sizeof(kFooter)];
    [desc appendBytes:kHeader length:sizeof(kHeader)];
    for (int i = 0; i < kMobiladorMaxFingers; ++i) {
        [desc appendBytes:kFingerSlot length:sizeof(kFingerSlot)];
    }
    [desc appendBytes:kFooter length:sizeof(kFooter)];
    return desc;
}

@implementation IOHIDBridge {
    void *_iokitHandle;
    BOOL _unsandboxed;
    int32_t _lastReportStatus;

    // Backend 1: Kernel Virtual HID Digitizer (IOHIDUserDevice)
    IOHIDUserDeviceRef _userDevice;
    dispatch_queue_t _userDevQueue;
    BOOL _userDeviceFailedAtRuntime;
    fn_IOHIDUserDeviceHandleReportWithTimeStamp _handleReportTs;
    fn_IOHIDUserDeviceHandleReport _handleReport;

    // Backend 2: Direct IOHIDEventSystemClient
    IOHIDEventSystemClientRef _client;
    uint64_t _senderID;
    BOOL _senderIDVerified;
    fn_IOHIDEventSystemClientDispatchEvent _dispatchEvent;
    fn_IOHIDEventCreateDigitizerEvent _createDigitizer;
    fn_IOHIDEventCreateDigitizerFingerEvent _createFinger;
    fn_IOHIDEventAppendEvent _appendEvent;
    fn_IOHIDEventSetIntegerValue _setIntVal;
    fn_IOHIDEventSetFloatValue _setFloatVal;
    fn_IOHIDEventSetSenderID _setSenderID;

    NSString *_diagnosticText;

    BOOL _fingerDown[kMobiladorMaxFingers];
    IOHIDFloat _lastX[kMobiladorMaxFingers];
    IOHIDFloat _lastY[kMobiladorMaxFingers];
    uint16_t _lastRawX[kMobiladorMaxFingers];
    uint16_t _lastRawY[kMobiladorMaxFingers];
}

+ (instancetype)shared {
    static IOHIDBridge *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[IOHIDBridge alloc] init];
    });
    return instance;
}

- (void)initKernelVirtualTouchscreen {
    if (!_iokitHandle || _userDevice != NULL) return;

    fn_IOHIDUserDeviceCreateWithProperties createWithProps =
        (fn_IOHIDUserDeviceCreateWithProperties)dlsym(_iokitHandle, "IOHIDUserDeviceCreateWithProperties");
    fn_IOHIDUserDeviceCreate createLegacy =
        (fn_IOHIDUserDeviceCreate)dlsym(_iokitHandle, "IOHIDUserDeviceCreate");
    fn_IOHIDUserDeviceSetDispatchQueue setQueue =
        (fn_IOHIDUserDeviceSetDispatchQueue)dlsym(_iokitHandle, "IOHIDUserDeviceSetDispatchQueue");
    fn_IOHIDUserDeviceActivate activateDev =
        (fn_IOHIDUserDeviceActivate)dlsym(_iokitHandle, "IOHIDUserDeviceActivate");
    fn_IOHIDUserDeviceScheduleWithRunLoop schedRunLoop =
        (fn_IOHIDUserDeviceScheduleWithRunLoop)dlsym(_iokitHandle, "IOHIDUserDeviceScheduleWithRunLoop");
    _handleReportTs =
        (fn_IOHIDUserDeviceHandleReportWithTimeStamp)dlsym(_iokitHandle, "IOHIDUserDeviceHandleReportWithTimeStamp");
    _handleReport =
        (fn_IOHIDUserDeviceHandleReport)dlsym(_iokitHandle, "IOHIDUserDeviceHandleReport");

    if ((!createWithProps && !createLegacy) || (!_handleReportTs && !_handleReport)) {
        return;
    }

    NSData *descriptor = BuildMultitouchReportDescriptor();
    // NOTE: Do NOT set @"Built-In": @YES on virtual IOHIDUserDevice — on iOS 15/16 claiming Built-In SPI touchscreen
    // collides with AppleMultitouchSPI and can panic/crash backboardd (causing SpringBoard respring)!
    NSDictionary *props = @{
        @"ReportDescriptor" : descriptor,
        @"Transport" : @"Virtual",
        @"VendorID" : @(0x05AC),
        @"ProductID" : @(0x0265),
        @"Product" : @"Mobilador Virtual Touchscreen",
        @"PrimaryUsagePage" : @(0x0D),
        @"PrimaryUsage" : @(0x04),
        @"DisplayIntegrated" : @YES,
        @"MaxInputReportSize" : @(64),
        @"ReportInterval" : @(4000)
    };

    BOOL usedModern = NO;
    if (createWithProps) {
        _userDevice = createWithProps(kCFAllocatorDefault, (__bridge CFDictionaryRef)props, 0);
        if (_userDevice) {
            usedModern = YES;
        }
    }
    if (!_userDevice && createLegacy) {
        _userDevice = createLegacy(kCFAllocatorDefault, (__bridge CFDictionaryRef)props);
    }
    if (_userDevice) {
        if (!_userDevQueue) {
            _userDevQueue = dispatch_queue_create("com.mobilador.trollhid.userdev", DISPATCH_QUEUE_SERIAL);
        }
        // CRITICAL: On iOS 14-17, IOHIDUserDeviceCreateWithProperties stays inert until SetDispatchQueue + Activate!
        if (usedModern && setQueue && activateDev) {
            setQueue(_userDevice, _userDevQueue);
            activateDev(_userDevice);
        } else if (schedRunLoop) {
            schedRunLoop(_userDevice, CFRunLoopGetMain(), kCFRunLoopCommonModes);
        }
        _userDeviceFailedAtRuntime = NO;
    }
}

- (uint64_t)discoverSenderIDFromIORegistry {
    if (!_iokitHandle) return 0;

    fn_IOServiceMatching serviceMatching =
        (fn_IOServiceMatching)dlsym(_iokitHandle, "IOServiceMatching");
    fn_IOServiceGetMatchingServices getMatchingServices =
        (fn_IOServiceGetMatchingServices)dlsym(_iokitHandle, "IOServiceGetMatchingServices");
    fn_IOIteratorNext iterNext =
        (fn_IOIteratorNext)dlsym(_iokitHandle, "IOIteratorNext");
    fn_IOObjectRelease objRelease =
        (fn_IOObjectRelease)dlsym(_iokitHandle, "IOObjectRelease");
    fn_IORegistryEntryGetRegistryEntryID getRegID =
        (fn_IORegistryEntryGetRegistryEntryID)dlsym(_iokitHandle, "IORegistryEntryGetRegistryEntryID");
    fn_IORegistryEntryCreateCFProperty createProp =
        (fn_IORegistryEntryCreateCFProperty)dlsym(_iokitHandle, "IORegistryEntryCreateCFProperty");

    if (!serviceMatching || !getMatchingServices || !iterNext || !objRelease || !getRegID) {
        return 0;
    }

    // 1. Direct Apple hardware touchscreen driver classes
    const char *touchClasses[] = {
        "AppleMultitouchSPI",
        "AppleMultitouchDevice",
        "AppleEmbeddedOSSupportHost",
        "AppleMultitouchTrackpadHIDEventDriver"
    };
    for (size_t c = 0; c < sizeof(touchClasses) / sizeof(touchClasses[0]); ++c) {
        CFMutableDictionaryRef match = serviceMatching(touchClasses[c]);
        if (!match) continue;
        io_iterator_t iter = 0;
        if (getMatchingServices(0, match, &iter) == 0 && iter != 0) {
            io_object_t obj = 0;
            uint64_t found = 0;
            while ((obj = iterNext(iter)) != 0) {
                uint64_t rid = 0;
                if (getRegID(obj, &rid) == 0 && rid != 0) {
                    found = rid;
                }
                objRelease(obj);
                if (found != 0) break;
            }
            objRelease(iter);
            if (found != 0) return found;
        }
    }

    // 2. Scan IOHIDEventService entries with PrimaryUsagePage == 0x0D (Digitizer)
    if (createProp) {
        CFMutableDictionaryRef match = serviceMatching("IOHIDEventService");
        if (match) {
            io_iterator_t iter = 0;
            if (getMatchingServices(0, match, &iter) == 0 && iter != 0) {
                io_object_t obj = 0;
                uint64_t found = 0;
                while ((obj = iterNext(iter)) != 0) {
                    CFTypeRef upProp = createProp(obj, CFSTR("PrimaryUsagePage"), kCFAllocatorDefault, 0);
                    int64_t upVal = 0;
                    if (upProp) {
                        if (CFGetTypeID(upProp) == CFNumberGetTypeID()) {
                            CFNumberGetValue((CFNumberRef)upProp, kCFNumberSInt64Type, &upVal);
                        }
                        CFRelease(upProp);
                    }
                    if (upVal == 0x0D) {
                        uint64_t rid = 0;
                        if (getRegID(obj, &rid) == 0 && rid != 0) {
                            found = rid;
                        }
                    }
                    objRelease(obj);
                    if (found != 0) break;
                }
                objRelease(iter);
                if (found != 0) return found;
            }
        }
    }
    return 0;
}

- (uint64_t)discoverTouchscreenSenderID:(BOOL *)outVerified {
    if (outVerified) *outVerified = NO;
    if (!_iokitHandle) return kMobiladorFallbackSenderID;

    // Tier 1: Direct IORegistry hardware touchscreen discovery (read-only, 100% safe, never mutates backboardd state!)
    uint64_t regID = [self discoverSenderIDFromIORegistry];
    if (regID != 0) {
        if (outVerified) *outVerified = YES;
        return regID;
    }

    // Tier 2: Query IOHIDEventSystemClient services (read-only CopyServices without SetMatching)
    if (_client) {
        fn_IOHIDEventSystemClientCopyServices copyServices =
            (fn_IOHIDEventSystemClientCopyServices)dlsym(_iokitHandle, "IOHIDEventSystemClientCopyServices");
        fn_IOHIDServiceClientConformsTo conformsTo =
            (fn_IOHIDServiceClientConformsTo)dlsym(_iokitHandle, "IOHIDServiceClientConformsTo");
        fn_IOHIDServiceClientGetRegistryID getRegID =
            (fn_IOHIDServiceClientGetRegistryID)dlsym(_iokitHandle, "IOHIDServiceClientGetRegistryID");

        if (copyServices && getRegID) {
            CFArrayRef services = copyServices(_client);
            if (services) {
                uint64_t foundID = 0;
                CFIndex count = CFArrayGetCount(services);
                for (CFIndex i = 0; i < count; ++i) {
                    IOHIDServiceClientRef svc = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(services, i);
                    if (!svc) continue;
                    BOOL isTouch = (!conformsTo) || conformsTo(svc, 0x0D, 0x04) || conformsTo(svc, 0x0D, 0x05);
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
                if (foundID != 0) {
                    if (outVerified) *outVerified = YES;
                    return foundID;
                }
            }
        }
    }

    return kMobiladorFallbackSenderID;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _senderID = kMobiladorFallbackSenderID;
        _senderIDVerified = NO;
        _unsandboxed = (access("/var/mobile/Library/Preferences", R_OK) == 0);
        _lastReportStatus = 0;
        _userDeviceFailedAtRuntime = NO;
        _preferredBackend = MobiladorHIDBackendAuto;
        _iokitHandle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
        if (_iokitHandle) {
            // Backend 1: On TrollStore (unsandboxed), create & ACTIVATE Kernel Virtual Touchscreen (without Built-In=YES!)
            if (_unsandboxed) {
                [self initKernelVirtualTouchscreen];
            }

            // Backend 2: Standard IOHIDEventSystemClient + read-only IORegistry real hardware SenderID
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
                    BOOL verified = NO;
                    _senderID = [self discoverTouchscreenSenderID:&verified];
                    _senderIDVerified = verified;
                }
            }
        }
        for (int i = 0; i < kMobiladorMaxFingers; ++i) {
            _fingerDown[i] = NO;
            _lastX[i] = 0.5;
            _lastY[i] = 0.5;
            _lastRawX[i] = 32767;
            _lastRawY[i] = 32767;
        }
        [self refreshDiagnosticText];
    }
    return self;
}

- (void)refreshDiagnosticText {
    _diagnosticText = [NSString stringWithFormat:@"TS=%@ | UserDev=%@(0x%X) | EventSys=%@ | Sender=%@(0x%llX)",
                       _unsandboxed ? @"OK" : @"SANDBOX",
                       _userDevice ? (_userDeviceFailedAtRuntime ? @"ERR" : @"OK") : @"NO",
                       (unsigned int)_lastReportStatus,
                       _client ? @"OK" : @"NO",
                       _senderIDVerified ? @"REAL" : @"FB",
                       _senderID];
}

- (void)setPreferredBackend:(MobiladorHIDBackendMode)preferredBackend {
    _preferredBackend = preferredBackend;
    if (preferredBackend == MobiladorHIDBackendUserDevice) {
        _userDeviceFailedAtRuntime = NO;
        if (!_userDevice) {
            [self initKernelVirtualTouchscreen];
        }
    }
    [self refreshDiagnosticText];
}

- (BOOL)unsandboxed {
    return _unsandboxed;
}

- (int32_t)lastReportStatus {
    return _lastReportStatus;
}

- (BOOL)userDeviceReady {
    return (_userDevice != NULL && !_userDeviceFailedAtRuntime);
}

- (BOOL)eventSystemReady {
    return (_client != NULL);
}

- (BOOL)ready {
    return (_userDevice != NULL || _client != NULL);
}

- (BOOL)senderIDVerified {
    return _senderIDVerified;
}

- (uint64_t)senderID {
    return _senderID;
}

- (NSString *)diagnosticText {
    return _diagnosticText ?: @"";
}

- (BOOL)shouldUseUserDevice {
    if (_preferredBackend == MobiladorHIDBackendUserDevice) {
        return (_userDevice != NULL);
    }
    if (_preferredBackend == MobiladorHIDBackendEventSystem) {
        return NO;
    }
    return (_userDevice != NULL && !_userDeviceFailedAtRuntime);
}

- (NSString *)activeBackendName {
    if ([self shouldUseUserDevice]) {
        return @"Kernel IOHIDUserDevice (10 ngón)";
    }
    if (_client != NULL) {
        return _senderIDVerified
            ? @"IOHIDEventSystem (SenderID THẬT)"
            : @"IOHIDEventSystem (Fallback ID)";
    }
    return @"KHÔNG CÓ QUYỀN (Cần cài bằng TrollStore)";
}

- (void)sendUserDeviceReportWithPresent:(const BOOL *)present
                               nextDown:(const BOOL *)nextDown
                               nextRawX:(const uint16_t *)nextRawX
                               nextRawY:(const uint16_t *)nextRawY
                              timestamp:(uint64_t)ts {
    if (!_userDevice) return;

    uint8_t report[62];
    memset(report, 0, sizeof(report));
    report[0] = 0x01; // Report ID 1

    uint8_t slotCount = 0;
    for (int fid = 0; fid < kMobiladorMaxFingers; ++fid) {
        BOOL wasDown = _fingerDown[fid];
        BOOL isDown = present[fid] ? nextDown[fid] : NO;
        if (!wasDown && !isDown) {
            continue;
        }
        uint16_t rx = present[fid] ? nextRawX[fid] : _lastRawX[fid];
        uint16_t ry = present[fid] ? nextRawY[fid] : _lastRawY[fid];
        // Scale 0..65535 -> 0..32767 (strictly positive 16-bit signed HID range)
        uint16_t hx = (uint16_t)(rx >> 1);
        uint16_t hy = (uint16_t)(ry >> 1);

        size_t off = 1u + (size_t)slotCount * 6u;
        report[off + 0] = isDown ? 0x03 : 0x00; // bit0=TipSwitch, bit1=InRange
        report[off + 1] = (uint8_t)(fid + 1);   // 1-based Contact Identifier
        report[off + 2] = (uint8_t)(hx & 0xFF);
        report[off + 3] = (uint8_t)((hx >> 8) & 0xFF);
        report[off + 4] = (uint8_t)(hy & 0xFF);
        report[off + 5] = (uint8_t)((hy >> 8) & 0xFF);
        slotCount++;

        _fingerDown[fid] = isDown;
        _lastRawX[fid] = rx;
        _lastRawY[fid] = ry;
        _lastX[fid] = (IOHIDFloat)rx / 65535.0;
        _lastY[fid] = (IOHIDFloat)ry / 65535.0;
    }

    if (slotCount == 0) return;
    report[61] = slotCount;

    int32_t ret = -1;
    if (_handleReportTs) {
        ret = _handleReportTs(_userDevice, ts, report, (CFIndex)sizeof(report));
    } else if (_handleReport) {
        ret = _handleReport(_userDevice, report, (CFIndex)sizeof(report));
    }
    if (ret != _lastReportStatus) {
        _lastReportStatus = ret;
        if (ret != 0 && _preferredBackend == MobiladorHIDBackendAuto) {
            _userDeviceFailedAtRuntime = YES;
        }
        [self refreshDiagnosticText];
    }
}

- (void)dispatchContacts:(const MobiladorContactWire *)contacts
                   count:(uint8_t)count
              panicClear:(BOOL)panicClear {
    if (!self.ready) return;

    if (panicClear || count == 0 || contacts == NULL) {
        [self liftAllFingers];
        return;
    }

    const uint64_t ts = mach_absolute_time();
    BOOL anyTouching = NO;
    BOOL present[kMobiladorMaxFingers] = {NO};
    BOOL nextDown[kMobiladorMaxFingers] = {NO};
    IOHIDFloat nextX[kMobiladorMaxFingers];
    IOHIDFloat nextY[kMobiladorMaxFingers];
    uint16_t nextRawX[kMobiladorMaxFingers];
    uint16_t nextRawY[kMobiladorMaxFingers];
    for (int i = 0; i < kMobiladorMaxFingers; ++i) {
        nextX[i] = _lastX[i];
        nextY[i] = _lastY[i];
        nextRawX[i] = _lastRawX[i];
        nextRawY[i] = _lastRawY[i];
    }

    uint8_t n = (count > kMobiladorMaxFingers) ? kMobiladorMaxFingers : count;
    for (uint8_t i = 0; i < n; ++i) {
        uint8_t fid = contacts[i].finger_id;
        if (fid >= kMobiladorMaxFingers) continue;
        present[fid] = YES;
        nextDown[fid] = (contacts[i].touching != 0);
        nextRawX[fid] = contacts[i].hid_x;
        nextRawY[fid] = contacts[i].hid_y;
        nextX[fid] = (IOHIDFloat)contacts[i].hid_x / 65535.0;
        nextY[fid] = (IOHIDFloat)contacts[i].hid_y / 65535.0;
        if (nextDown[fid]) anyTouching = YES;
    }

    // Backend 1: Kernel Virtual HID Touchscreen (preferred on TrollStore iOS 14-17.0!)
    if ([self shouldUseUserDevice]) {
        [self sendUserDeviceReportWithPresent:present
                                     nextDown:nextDown
                                     nextRawX:nextRawX
                                     nextRawY:nextRawY
                                    timestamp:ts];
        return;
    }

    if (!_client) return;

    // Backend 2: Fixed IOHIDEventSystemClientDispatchEvent (correct field IDs, IsBuiltIn, Collection, parentMask & primary X/Y)
    uint32_t parentMask = 0;
    IOHIDFloat primaryX = 0.5;
    IOHIDFloat primaryY = 0.5;
    BOOL hasPrimary = NO;
    for (int fid = 0; fid < kMobiladorMaxFingers; ++fid) {
        BOOL wasDown = _fingerDown[fid];
        BOOL isDown = present[fid] ? nextDown[fid] : NO;
        if (!wasDown && !isDown) continue;
        if (!wasDown && isDown) {
            parentMask |= (kMobiladorDigitizerEventRange | kMobiladorDigitizerEventTouch | kMobiladorDigitizerEventPosition);
        } else if (wasDown && isDown) {
            parentMask |= kMobiladorDigitizerEventPosition;
        } else {
            parentMask |= (kMobiladorDigitizerEventRange | kMobiladorDigitizerEventTouch);
        }
        if (!hasPrimary || isDown) {
            primaryX = present[fid] ? nextX[fid] : _lastX[fid];
            primaryY = present[fid] ? nextY[fid] : _lastY[fid];
            hasPrimary = YES;
        }
    }
    if (parentMask == 0) return;

    IOHIDEventRef parent = _createDigitizer(
        kCFAllocatorDefault,
        ts,
        kMobiladorDigitizerTransducerHand,
        0,
        0,
        parentMask,
        0,
        primaryX, primaryY, 0.0,
        0.0, 0.0,
        anyTouching ? true : false,
        anyTouching ? true : false,
        kMobiladorEventOptionIsAbsolute | kMobiladorEventOptionIsCollection);
    if (!parent) return;

    if (_setIntVal) {
        _setIntVal(parent, kMobiladorFieldIsBuiltIn, 1);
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
            fmask = kMobiladorDigitizerEventRange | kMobiladorDigitizerEventTouch | kMobiladorDigitizerEventPosition;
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
            kMobiladorEventOptionIsAbsolute);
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
        _lastRawX[fid] = present[fid] ? nextRawX[fid] : _lastRawX[fid];
        _lastRawY[fid] = present[fid] ? nextRawY[fid] : _lastRawY[fid];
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
    if (!self.ready) return;
    BOOL anyWasDown = NO;
    for (int i = 0; i < kMobiladorMaxFingers; ++i) {
        if (_fingerDown[i]) {
            anyWasDown = YES;
            break;
        }
    }
    if (!anyWasDown) return;

    const uint64_t ts = mach_absolute_time();

    if ([self shouldUseUserDevice]) {
        BOOL present[kMobiladorMaxFingers] = {NO};
        BOOL nextDown[kMobiladorMaxFingers] = {NO};
        [self sendUserDeviceReportWithPresent:present
                                     nextDown:nextDown
                                     nextRawX:_lastRawX
                                     nextRawY:_lastRawY
                                    timestamp:ts];
        return;
    }

    if (!_client) return;

    IOHIDFloat primaryX = 0.5;
    IOHIDFloat primaryY = 0.5;
    for (int fid = 0; fid < kMobiladorMaxFingers; ++fid) {
        if (_fingerDown[fid]) {
            primaryX = _lastX[fid];
            primaryY = _lastY[fid];
            break;
        }
    }

    IOHIDEventRef parent = _createDigitizer(
        kCFAllocatorDefault,
        ts,
        kMobiladorDigitizerTransducerHand,
        0,
        0,
        kMobiladorDigitizerEventRange | kMobiladorDigitizerEventTouch,
        0,
        primaryX, primaryY, 0.0,
        0.0, 0.0,
        false,
        false,
        kMobiladorEventOptionIsAbsolute | kMobiladorEventOptionIsCollection);
    if (!parent) return;

    if (_setIntVal) {
        _setIntVal(parent, kMobiladorFieldIsBuiltIn, 1);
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
            kMobiladorEventOptionIsAbsolute);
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
