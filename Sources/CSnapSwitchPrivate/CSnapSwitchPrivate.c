#include "CSnapSwitchPrivate.h"

#include <dlfcn.h>
#include <float.h>
#include <mach/mach_time.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>

// Private CGEvent fields and CGS event types used by Dock / WindowServer.
static const CGEventField kSSCGSEventTypeField = (CGEventField)55;
static const CGEventField kSSCGGestureHIDTypeField = (CGEventField)110;
static const CGEventField kSSCGGestureSwipeMaskField = (CGEventField)115;
static const CGEventField kSSCGScrollYField = (CGEventField)119;
static const CGEventField kSSCGGestureSwipeMotionField = (CGEventField)123;
static const CGEventField kSSCGGestureSwipeProgressField = (CGEventField)124;
static const CGEventField kSSCGGestureSwipePositionXField = (CGEventField)125;
static const CGEventField kSSCGGestureSwipePositionYField = (CGEventField)126;
static const CGEventField kSSCGGestureSwipeVelocityXField = (CGEventField)129;
static const CGEventField kSSCGGestureSwipeVelocityYField = (CGEventField)130;
static const CGEventField kSSCGGesturePhaseField = (CGEventField)132;
static const CGEventField kSSCGGesturePhaseAliasField = (CGEventField)134;
static const CGEventField kSSCGScrollGestureFlagBitsField = (CGEventField)135;
static const CGEventField kSSCGGestureZoomDeltaYField = (CGEventField)138;
static const CGEventField kSSCGGestureZoomDeltaXField = (CGEventField)139;
static const CGEventField kSSCGSourceUnixProcessIDAliasField = (CGEventField)169;
static const uint16_t kSSCGRawIOHIDPayloadField = 4205;

enum {
    kSSCGSEventGesture = 29,
    kSSCGSEventDockControl = 30
};

enum {
    kSSIOHIDEventTypeVelocity = 9,
    kSSIOHIDEventTypeDockSwipe = 23
};

enum {
    kSSCGGestureMotionHorizontal = 1
};

enum {
    kSSGesturePhaseBegan = 1,
    kSSGesturePhaseChanged = 2,
    kSSGesturePhaseEnded = 4
};

static const uint16_t kSSIOHIDGestureFlavorDockPrimary = 3;
static const double kSSModernFlingVelocity = 9999.0;
static const double kSSMinimalSwipeProgress = 0.000016;

// MARK: - Dynamic Private Framework Loading

static void * _Nullable skylight_handle(void) {
    static void *handle = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
    });
    return handle;
}

static void * _Nullable hiservices_handle(void) {
    static void *handle = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        handle = dlopen("/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/HIServices", RTLD_LAZY);
    });
    return handle;
}

SSCGSConnectionID ss_main_connection_id(void) {
    typedef SSCGSConnectionID (*fn_t)(void);
    static fn_t fn = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *h = skylight_handle();
        if (h) {
            fn = (fn_t)dlsym(h, "CGSMainConnectionID");
            if (!fn) {
                fn = (fn_t)dlsym(h, "_CGSDefaultConnection");
            }
        }
    });
    return fn ? fn() : 0;
}

SSCGSSpaceID ss_get_active_space(SSCGSConnectionID cid) {
    typedef SSCGSSpaceID (*fn_t)(SSCGSConnectionID);
    static fn_t fn = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *h = skylight_handle();
        if (h) {
            fn = (fn_t)dlsym(h, "CGSGetActiveSpace");
        }
    });
    return fn ? fn(cid) : 0;
}

CFArrayRef _Nullable ss_copy_managed_display_spaces(SSCGSConnectionID cid) {
    // Pass NULL as second register on arm64 so both 1-arg and 2-arg variants work safely.
    typedef CFArrayRef _Nullable (*fn_t)(SSCGSConnectionID, CFStringRef _Nullable);
    static fn_t fn = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *h = skylight_handle();
        if (h) {
            fn = (fn_t)dlsym(h, "CGSCopyManagedDisplaySpaces");
        }
    });
    return fn ? fn(cid, NULL) : NULL;
}

CFStringRef _Nullable ss_copy_active_menubar_display_identifier(SSCGSConnectionID cid) {
    typedef CFStringRef _Nullable (*fn_t)(SSCGSConnectionID);
    static fn_t fn = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *h = skylight_handle();
        if (h) {
            fn = (fn_t)dlsym(h, "CGSCopyActiveMenuBarDisplayIdentifier");
        }
    });
    return fn ? fn(cid) : NULL;
}

CFArrayRef _Nullable ss_copy_spaces_for_windows(SSCGSConnectionID cid, uint32_t mask, CFArrayRef window_ids) {
    typedef CFArrayRef _Nullable (*fn_t)(SSCGSConnectionID, uint32_t, CFArrayRef);
    static fn_t fn = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *h = skylight_handle();
        if (h) {
            fn = (fn_t)dlsym(h, "CGSCopySpacesForWindows");
        }
    });
    return fn ? fn(cid, mask, window_ids) : NULL;
}

typedef struct {
    uint32_t highLongOfPSN;
    uint32_t lowLongOfPSN;
} SSProcessSerialNumber;

bool ss_set_front_process(pid_t pid, uint32_t wid) {
    typedef OSStatus (*get_psn_fn_t)(pid_t, SSProcessSerialNumber *);
    typedef CGError (*set_front_fn_t)(SSProcessSerialNumber *, uint32_t, uint32_t);

    static get_psn_fn_t get_psn_fn = NULL;
    static set_front_fn_t set_front_fn = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *hi = hiservices_handle();
        if (hi) {
            get_psn_fn = (get_psn_fn_t)dlsym(hi, "GetProcessForPID");
        }
        void *sl = skylight_handle();
        if (sl) {
            set_front_fn = (set_front_fn_t)dlsym(sl, "_SLPSSetFrontProcessWithOptions");
            if (!set_front_fn) {
                set_front_fn = (set_front_fn_t)dlsym(sl, "SLPSSetFrontProcessWithOptions");
            }
        }
    });

    if (!get_psn_fn || !set_front_fn) {
        return false;
    }

    SSProcessSerialNumber psn = {0, 0};
    if (get_psn_fn(pid, &psn) != noErr) {
        return false;
    }

    // 0x200 (kCPSUserGenerated) matches user-generated window focus.
    CGError err = set_front_fn(&psn, wid, 0x200);
    return err == kCGErrorSuccess;
}

bool ss_make_key_window(pid_t pid, uint32_t wid) {
    if (wid == 0) {
        return false;
    }

    typedef OSStatus (*get_psn_fn_t)(pid_t, SSProcessSerialNumber *);
    typedef CGError (*post_event_fn_t)(SSProcessSerialNumber *, uint8_t *);

    static get_psn_fn_t get_psn_fn = NULL;
    static post_event_fn_t post_event_fn = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *hi = hiservices_handle();
        if (hi) {
            get_psn_fn = (get_psn_fn_t)dlsym(hi, "GetProcessForPID");
        }
        void *sl = skylight_handle();
        if (sl) {
            post_event_fn = (post_event_fn_t)dlsym(sl, "SLPSPostEventRecordTo");
        }
    });

    if (!get_psn_fn || !post_event_fn) {
        return false;
    }

    SSProcessSerialNumber psn = {0, 0};
    if (get_psn_fn(pid, &psn) != noErr) {
        return false;
    }

    uint8_t bytes[0xf8] = {0};
    bytes[0x04] = 0xf8;
    bytes[0x3a] = 0x10;
    memcpy(bytes + 0x3c, &wid, sizeof(uint32_t));
    memcpy(bytes + 0x14, "\x80\x84\x2e\xc1", 4);
    memcpy(bytes + 0x1c, "\x80\x84\x2e\xc1", 4);
    memcpy(bytes + 0x24, "\x80\x84\x2e\xc1", 4);
    memcpy(bytes + 0x2c, "\x80\x84\x2e\xc1", 4);

    bytes[0x08] = 0x01;
    CGError err1 = post_event_fn(&psn, bytes);
    bytes[0x08] = 0x02;
    CGError err2 = post_event_fn(&psn, bytes);
    return err1 == kCGErrorSuccess && err2 == kCGErrorSuccess;
}

bool ss_ax_element_window_id(AXUIElementRef element, CGWindowID *out_window_id) {
    if (!element || !out_window_id) {
        return false;
    }
    typedef AXError (*fn_t)(AXUIElementRef, CGWindowID *);
    static fn_t fn = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *hi = hiservices_handle();
        if (hi) {
            fn = (fn_t)dlsym(hi, "_AXUIElementGetWindow");
        }
        if (!fn) {
            fn = (fn_t)dlsym(RTLD_DEFAULT, "_AXUIElementGetWindow");
        }
    });
    if (!fn) {
        return false;
    }
    CGWindowID wid = kCGNullWindowID;
    if (fn(element, &wid) == kAXErrorSuccess && wid != kCGNullWindowID) {
        *out_window_id = wid;
        return true;
    }
    return false;
}

static bool ss_cgimage_is_usable(CGImageRef _Nullable img) {
    return img != NULL && CGImageGetWidth(img) >= 2 && CGImageGetHeight(img) >= 2;
}

CGImageRef _Nullable ss_capture_window_image(uint32_t wid) {
    if (wid == 0) {
        return NULL;
    }

    typedef CFArrayRef _Nullable (*hw_capture_fn_t)(SSCGSConnectionID, uint32_t *, int32_t, uint32_t);
    static hw_capture_fn_t hw_capture_fn = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *sl = skylight_handle();
        if (sl) {
            hw_capture_fn = (hw_capture_fn_t)dlsym(sl, "SLSHWCaptureWindowList");
            if (!hw_capture_fn) {
                hw_capture_fn = (hw_capture_fn_t)dlsym(sl, "CGSHWCaptureWindowList");
            }
        }
    });

    SSCGSConnectionID cid = ss_main_connection_id();
    if (!hw_capture_fn || cid == 0) {
        return NULL;
    }

    uint32_t window_id = wid;
    // (1 << 11): IgnoreGlobalClipShape, (1 << 9): NominalResolution, (1 << 8): BestResolution.
    const uint32_t hw_option_candidates[4] = {
        (1u << 11) | (1u << 9),
        (1u << 11) | (1u << 8),
        (1u << 11),
        0u
    };

    for (size_t i = 0; i < 4; i++) {
        CFArrayRef images = hw_capture_fn(cid, &window_id, 1, hw_option_candidates[i]);
        if (!images) {
            continue;
        }
        CGImageRef captured = NULL;
        if (CFArrayGetCount(images) > 0) {
            const void *item = CFArrayGetValueAtIndex(images, 0);
            if (item && CFGetTypeID(item) == CGImageGetTypeID()) {
                CGImageRef candidate = (CGImageRef)item;
                if (ss_cgimage_is_usable(candidate)) {
                    captured = (CGImageRef)CGImageRetain(candidate);
                }
            }
        }
        CFRelease(images);
        if (captured) {
            return captured;
        }
    }

    return NULL;
}

// MARK: - OS & Preferences Detection

bool ss_requires_modern_dock_swipe(void) {
    char version[32] = {0};
    size_t size = sizeof(version);
    if (sysctlbyname("kern.osproductversion", version, &size, NULL, 0) != 0) {
        return false;
    }
    int major = 0;
    if (sscanf(version, "%d", &major) < 1) {
        return false;
    }
    return major >= 27;
}

bool ss_natural_scrolling_enabled(void) {
    Boolean valid = false;
    Boolean natural = CFPreferencesGetAppBooleanValue(
        CFSTR("com.apple.swipescrolldirection"),
        kCFPreferencesAnyApplication,
        &valid
    );
    return !valid || natural;
}

// MARK: - macOS 27+ Serialized IOHID Payload (MIT/0BSD reference)

#pragma pack(push, 1)

typedef struct {
    uint32_t size;
    uint32_t type;
    uint32_t options;
    uint8_t depth;
    uint8_t reserved[3];
} SSIOHIDEventBase;

typedef struct {
    SSIOHIDEventBase base;
    int32_t position_x;
    int32_t position_y;
    int32_t position_z;
    uint32_t swipe_mask;
    uint16_t gesture_motion;
    uint16_t gesture_flavor;
    int32_t swipe_progress;
} SSIOHIDFluidTouchGestureData;

typedef struct {
    SSIOHIDEventBase base;
    int32_t velocity_x;
    int32_t velocity_y;
    int32_t velocity_z;
} SSIOHIDVelocityEventData;

typedef struct {
    uint64_t timestamp;
    uint64_t sender_id;
    uint32_t options;
    uint32_t attribute_length;
    uint32_t event_count;
} SSIOHIDSystemQueueElementHeader;

#pragma pack(pop)

_Static_assert(sizeof(SSIOHIDEventBase) == 16, "unexpected IOHID event base layout");
_Static_assert(sizeof(SSIOHIDFluidTouchGestureData) == 40, "unexpected IOHID fluid gesture layout");
_Static_assert(sizeof(SSIOHIDVelocityEventData) == 28, "unexpected IOHID velocity layout");
_Static_assert(sizeof(SSIOHIDSystemQueueElementHeader) == 28, "unexpected IOHID queue header layout");

static int32_t ss_double_to_fixed1616(double value) {
    int32_t fixed = (int32_t)(value * 65536.0);
    if (fixed == 0 && value != 0.0) {
        return value > 0.0 ? 1 : -1;
    }
    return fixed;
}

static uint8_t * _Nullable ss_generate_iohid_payload(CGEventRef event, size_t *out_length) {
    int64_t phase = CGEventGetIntegerValueField(event, kSSCGGesturePhaseField);
    int64_t motion = CGEventGetIntegerValueField(event, kSSCGGestureSwipeMotionField);
    double progress = CGEventGetDoubleValueField(event, kSSCGGestureSwipeProgressField);
    double pos_x = CGEventGetDoubleValueField(event, kSSCGGestureSwipePositionXField);
    double pos_y = CGEventGetDoubleValueField(event, kSSCGGestureSwipePositionYField);
    double vel_x = CGEventGetDoubleValueField(event, kSSCGGestureSwipeVelocityXField);
    double vel_y = CGEventGetDoubleValueField(event, kSSCGGestureSwipeVelocityYField);
    int64_t swipe_mask = CGEventGetIntegerValueField(event, kSSCGGestureSwipeMaskField);

    bool include_velocity = (vel_x != 0.0 || vel_y != 0.0 || phase == kSSGesturePhaseEnded);
    uint32_t event_count = include_velocity ? 2 : 1;
    size_t payload_length = sizeof(SSIOHIDSystemQueueElementHeader) + sizeof(SSIOHIDFluidTouchGestureData);
    if (include_velocity) {
        payload_length += sizeof(SSIOHIDVelocityEventData);
    }

    uint8_t *payload = (uint8_t *)calloc(1, payload_length);
    if (!payload) {
        return NULL;
    }

    SSIOHIDSystemQueueElementHeader *header = (SSIOHIDSystemQueueElementHeader *)payload;
    uint64_t timestamp = CGEventGetTimestamp(event);
    header->timestamp = timestamp ? timestamp : mach_absolute_time();
    header->event_count = event_count;

    SSIOHIDFluidTouchGestureData *fluid =
        (SSIOHIDFluidTouchGestureData *)(payload + sizeof(SSIOHIDSystemQueueElementHeader));
    fluid->base.size = sizeof(SSIOHIDFluidTouchGestureData);
    fluid->base.type = kSSIOHIDEventTypeDockSwipe;
    fluid->base.options = (uint32_t)((phase & 0xFF) << 24);
    fluid->base.depth = 0;
    fluid->position_x = ss_double_to_fixed1616(pos_x);
    fluid->position_y = ss_double_to_fixed1616(pos_y);
    fluid->swipe_mask = (uint32_t)swipe_mask;
    fluid->gesture_motion = (uint16_t)motion;
    fluid->gesture_flavor = kSSIOHIDGestureFlavorDockPrimary;
    fluid->swipe_progress = ss_double_to_fixed1616(progress);

    if (include_velocity) {
        SSIOHIDVelocityEventData *velocity = (SSIOHIDVelocityEventData *)(
            payload + sizeof(SSIOHIDSystemQueueElementHeader) + sizeof(SSIOHIDFluidTouchGestureData)
        );
        velocity->base.size = sizeof(SSIOHIDVelocityEventData);
        velocity->base.type = kSSIOHIDEventTypeVelocity;
        velocity->base.depth = 1;
        velocity->velocity_x = ss_double_to_fixed1616(vel_x);
        velocity->velocity_y = ss_double_to_fixed1616(vel_y);
    }

    *out_length = payload_length;
    return payload;
}

static CGEventRef _Nullable ss_augment_dock_swipe_event(CGEventRef event) {
    CFDataRef data = CGEventCreateData(kCFAllocatorDefault, event);
    if (!data) {
        return NULL;
    }

    const uint8_t *bytes = CFDataGetBytePtr(data);
    CFIndex length = CFDataGetLength(data);
    if (length < 4 || bytes[0] != 0 || bytes[1] != 0 || bytes[2] != 0 || bytes[3] != 2) {
        CFRelease(data);
        return NULL;
    }

    size_t payload_length = 0;
    uint8_t *payload = ss_generate_iohid_payload(event, &payload_length);
    if (!payload) {
        CFRelease(data);
        return NULL;
    }

    size_t new_length = (size_t)length + 4 + payload_length;
    uint8_t *new_bytes = (uint8_t *)malloc(new_length);
    if (!new_bytes) {
        free(payload);
        CFRelease(data);
        return NULL;
    }

    memcpy(new_bytes, bytes, (size_t)length);
    new_bytes[length] = (uint8_t)((payload_length >> 8) & 0xFF);
    new_bytes[length + 1] = (uint8_t)(payload_length & 0xFF);
    new_bytes[length + 2] = (uint8_t)((kSSCGRawIOHIDPayloadField >> 8) & 0xFF);
    new_bytes[length + 3] = (uint8_t)(kSSCGRawIOHIDPayloadField & 0xFF);
    memcpy(new_bytes + length + 4, payload, payload_length);

    free(payload);
    CFRelease(data);

    CFDataRef new_data = CFDataCreate(kCFAllocatorDefault, new_bytes, (CFIndex)new_length);
    free(new_bytes);
    if (!new_data) {
        return NULL;
    }

    CGEventRef result = CGEventCreateFromData(kCFAllocatorDefault, new_data);
    CFRelease(new_data);
    return result;
}

static bool ss_post_modern_phase(int32_t phase, double signed_value) {
    CGEventRef ev = CGEventCreate(NULL);
    if (!ev) {
        return false;
    }

    CGEventSetIntegerValueField(ev, kSSCGSEventTypeField, kSSCGSEventDockControl);
    CGEventSetIntegerValueField(ev, kSSCGGestureHIDTypeField, kSSIOHIDEventTypeDockSwipe);
    CGEventSetIntegerValueField(ev, kSSCGGesturePhaseField, phase);
    CGEventSetIntegerValueField(ev, kSSCGGestureSwipeMotionField, kSSCGGestureMotionHorizontal);
    CGEventSetDoubleValueField(ev, kSSCGGestureSwipeProgressField, signed_value * kSSMinimalSwipeProgress);
    CGEventSetIntegerValueField(ev, kSSCGGesturePhaseAliasField, phase);
    CGEventSetDoubleValueField(ev, kSSCGGestureZoomDeltaYField, 3.0);
    CGEventSetDoubleValueField(ev, kSSCGSourceUnixProcessIDAliasField, (double)mach_absolute_time());
    CGEventSetDoubleValueField(ev, kSSCGGestureSwipePositionXField, 0.1);
    if (phase == kSSGesturePhaseEnded) {
        CGEventSetDoubleValueField(ev, kSSCGGestureSwipeVelocityXField, signed_value * kSSModernFlingVelocity);
    }

    CGEventRef augmented = ss_augment_dock_swipe_event(ev);
    CFRelease(ev);
    if (!augmented) {
        return false;
    }

    CGEventRef companion = CGEventCreate(NULL);
    if (!companion) {
        CFRelease(augmented);
        return false;
    }
    CGEventSetIntegerValueField(companion, kSSCGSEventTypeField, kSSCGSEventGesture);

    CGEventPost(kCGSessionEventTap, augmented);
    CGEventPost(kCGSessionEventTap, companion);
    CFRelease(augmented);
    CFRelease(companion);
    return true;
}

bool ss_post_modern_dock_swipe(int32_t direction, bool natural_scrolling) {
    // On macOS 27+, right is negative when natural scrolling is on, and flips when off.
    const double base_sign = (direction > 0) ? -1.0 : 1.0;
    const double signed_value = natural_scrolling ? base_sign : -base_sign;

    return ss_post_modern_phase(kSSGesturePhaseBegan, signed_value)
        && ss_post_modern_phase(kSSGesturePhaseChanged, signed_value)
        && ss_post_modern_phase(kSSGesturePhaseEnded, signed_value);
}

static bool ss_post_legacy_phase(int32_t phase, int32_t direction, double velocity) {
    const bool is_right = direction > 0;
    const float flags_progress = is_right ? FLT_TRUE_MIN : -FLT_TRUE_MIN;
    int32_t flag_bits = 0;
    memcpy(&flag_bits, &flags_progress, sizeof(flag_bits));

    CGEventRef ev = CGEventCreate(NULL);
    if (!ev) {
        return false;
    }
    CGEventSetIntegerValueField(ev, kSSCGSEventTypeField, kSSCGSEventDockControl);
    CGEventSetIntegerValueField(ev, kSSCGGestureHIDTypeField, kSSIOHIDEventTypeDockSwipe);
    CGEventSetIntegerValueField(ev, kSSCGGesturePhaseField, phase);
    CGEventSetIntegerValueField(ev, kSSCGScrollGestureFlagBitsField, flag_bits);
    CGEventSetIntegerValueField(ev, kSSCGGestureSwipeMotionField, kSSCGGestureMotionHorizontal);
    CGEventSetDoubleValueField(ev, kSSCGScrollYField, 0.0);
    CGEventSetDoubleValueField(ev, kSSCGGestureZoomDeltaXField, FLT_TRUE_MIN);
    CGEventSetDoubleValueField(ev, kSSCGGestureSwipeProgressField, is_right ? kSSMinimalSwipeProgress : -kSSMinimalSwipeProgress);
    if (phase == kSSGesturePhaseEnded) {
        const double signed_vel = is_right ? velocity : -velocity;
        CGEventSetDoubleValueField(ev, kSSCGGestureSwipeVelocityXField, signed_vel);
        CGEventSetDoubleValueField(ev, kSSCGGestureSwipeVelocityYField, 0.0);
    }

    CGEventRef companion = CGEventCreate(NULL);
    if (!companion) {
        CFRelease(ev);
        return false;
    }
    CGEventSetIntegerValueField(companion, kSSCGSEventTypeField, kSSCGSEventGesture);

    CGEventPost(kCGSessionEventTap, ev);
    CGEventPost(kCGSessionEventTap, companion);
    CFRelease(ev);
    CFRelease(companion);
    return true;
}

bool ss_post_legacy_dock_swipe(int32_t direction, double velocity) {
    return ss_post_legacy_phase(kSSGesturePhaseBegan, direction, velocity)
        && ss_post_legacy_phase(kSSGesturePhaseChanged, direction, velocity)
        && ss_post_legacy_phase(kSSGesturePhaseEnded, direction, velocity);
}
