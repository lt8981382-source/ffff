// language: Objective-C, file: MobiladorTrollHID/IOHIDBridge.h, target: iOS 14.0+ (TrollStore)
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

@interface IOHIDBridge : NSObject

+ (instancetype)shared;
@property (nonatomic, readonly) BOOL ready;
@property (nonatomic, readonly) uint64_t senderID;

// Dispatches an atomic multi-touch frame (0..5 contacts) directly to backboardd via IOHIDEvent.
- (void)dispatchContacts:(const MobiladorContactWire * _Nullable)contacts
                   count:(uint8_t)count
              panicClear:(BOOL)panicClear;

// Lifts all currently active virtual fingers cleanly.
- (void)liftAllFingers;

@end

NS_ASSUME_NONNULL_END
