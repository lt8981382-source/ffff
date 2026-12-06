// language: Objective-C, file: MobiladorTrollHID/IOHIDBridge.h, target: iOS 14.0-17.0 (TrollStore)
#pragma once

#import <Foundation/Foundation.h>
#import <stdint.h>

NS_ASSUME_NONNULL_BEGIN

typedef struct __attribute__((packed)) {
    uint8_t finger_id;
    uint8_t touching;
    uint16_t hid_x;
    uint16_t hid_y;
    uint16_t reserved;
} MobiladorContactWire;

typedef NS_ENUM(NSInteger, MobiladorHIDBackendMode) {
    MobiladorHIDBackendAuto = 0,          // Prefer Kernel IOHIDUserDevice, fallback to IOHIDEventSystemClient
    MobiladorHIDBackendUserDevice = 1,    // Force Kernel IOHIDUserDevice virtual multitouch digitizer
    MobiladorHIDBackendEventSystem = 2    // Force IOHIDEventSystemClientDispatchEvent
};

@interface IOHIDBridge : NSObject

+ (instancetype)shared;

@property (nonatomic, readonly) BOOL ready;
@property (nonatomic, readonly) BOOL unsandboxed;
@property (nonatomic, readonly) BOOL userDeviceReady;
@property (nonatomic, readonly) BOOL eventSystemReady;
@property (nonatomic, readonly) BOOL senderIDVerified;
@property (nonatomic, readonly) uint64_t senderID;
@property (nonatomic, readonly) int32_t lastReportStatus;
@property (nonatomic, assign) MobiladorHIDBackendMode preferredBackend;
@property (nonatomic, readonly, copy) NSString *activeBackendName;
@property (nonatomic, readonly, copy) NSString *diagnosticText;

// Dispatches an atomic multi-touch frame (0..10 contacts) via Kernel Virtual HID or IOHIDEventSystem.
- (void)dispatchContacts:(const MobiladorContactWire * _Nullable)contacts
                   count:(uint8_t)count
              panicClear:(BOOL)panicClear;

// Lifts all currently active virtual fingers cleanly.
- (void)liftAllFingers;

@end

NS_ASSUME_NONNULL_END
