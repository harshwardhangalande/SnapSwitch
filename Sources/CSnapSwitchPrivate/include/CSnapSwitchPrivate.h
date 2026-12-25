#ifndef CSNAPSWITCH_PRIVATE_H
#define CSNAPSWITCH_PRIVATE_H

#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <ApplicationServices/ApplicationServices.h>
#include <stdint.h>
#include <stdbool.h>

CF_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

typedef int32_t SSCGSConnectionID;
typedef uint64_t SSCGSSpaceID;

/// Returns the active SkyLight / CoreGraphics connection ID, or 0 if unavailable.
SSCGSConnectionID ss_main_connection_id(void);

/// Returns the global active space ID, or 0 if unavailable.
SSCGSSpaceID ss_get_active_space(SSCGSConnectionID cid);

/// Returns an array of dictionaries describing managed displays and their Spaces.
/// Caller owns the returned CFArrayRef (Create/Copy rule).
CFArrayRef _Nullable ss_copy_managed_display_spaces(SSCGSConnectionID cid);

/// Returns the active menu bar display UUID string, if available.
/// Caller owns the returned CFStringRef.
CFStringRef _Nullable ss_copy_active_menubar_display_identifier(SSCGSConnectionID cid);

/// Returns an array of Space IDs (CFNumberRef) for the supplied CGWindowID array.
/// Caller owns the returned CFArrayRef.
CFArrayRef _Nullable ss_copy_spaces_for_windows(SSCGSConnectionID cid, uint32_t mask, CFArrayRef window_ids);

/// Brings a target process and optional window to the front using SkyLight private SPI.
bool ss_set_front_process(pid_t pid, uint32_t wid);

/// Sends a SkyLight key-window event record for the specified process and window ID.
bool ss_make_key_window(pid_t pid, uint32_t wid);

/// Resolves the CGWindowID backing an AXUIElement window using _AXUIElementGetWindow.
bool ss_ax_element_window_id(AXUIElementRef element, CGWindowID *out_window_id);

/// Captures a window backing surface directly from SkyLight (works across inactive Spaces).
/// Caller owns the returned CGImageRef (Create/Copy rule).
CGImageRef _Nullable ss_capture_window_image(uint32_t wid);

/// Returns true on macOS 27+ where synthetic dock swipes require serialized IOHID augmentation.
bool ss_requires_modern_dock_swipe(void);

/// Reads the user's current natural scrolling preference (defaults to true when unset).
bool ss_natural_scrolling_enabled(void);

/// Posts an instant Space-switch synthetic dock-swipe sequence for macOS 27+.
/// direction: -1 for left, +1 for right.
bool ss_post_modern_dock_swipe(int32_t direction, bool natural_scrolling);

/// Posts an instant Space-switch synthetic dock-swipe sequence for macOS 13-26.
/// direction: -1 for left, +1 for right.
bool ss_post_legacy_dock_swipe(int32_t direction, double velocity);

#ifdef __cplusplus
}
#endif

CF_ASSUME_NONNULL_END

#endif
