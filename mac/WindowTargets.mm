#import "WindowTargets.h"
#include <unistd.h>

// Separate the Quartz query from the geometry so tests need no live windows.
NSArray<NSValue *> *ShadeWindowTargetsFromList(NSArray<NSDictionary *> *windows, CGRect display,
                                               NSSize canvas, pid_t selfPID) {
    if (CGRectIsEmpty(display) || canvas.width <= 0 || canvas.height <= 0) return @[];
    // Quartz display and window bounds both use the main display's top left.
    // The flipped view wants points, not the Retina screenshot's pixel size.
    const CGFloat sx = canvas.width / display.size.width;
    const CGFloat sy = canvas.height / display.size.height;
    NSMutableArray<NSValue *> *targets = [NSMutableArray array];
    for (NSDictionary *window in windows) {
        pid_t owner = [window[(__bridge NSString *)kCGWindowOwnerPID] intValue];
        NSNumber *level = window[(__bridge NSString *)kCGWindowLayer];
        // Only admit the display's menu bar above the normal window range.
        // Dock, status items, drop-down menus and overlays stay excluded.
        BOOL menuBar = level.intValue == kCGMainMenuWindowLevel;
        if (owner <= 0 || owner == selfPID || !level ||
            level.intValue < kCGNormalWindowLevel || (level.intValue >= kCGDockWindowLevel && !menuBar) ||
            ![window[(__bridge NSString *)kCGWindowIsOnscreen] boolValue] ||
            [window[(__bridge NSString *)kCGWindowAlpha] doubleValue] <= 0.01) continue;

        NSDictionary *bounds = window[(__bridge NSString *)kCGWindowBounds];
        CGRect rect;
        if (!bounds || !CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bounds, &rect) ||
            CGRectIsEmpty(rect)) continue;
        CGRect visible = CGRectIntersection(rect, display);
        if (CGRectIsEmpty(visible)) continue;
        if (menuBar) {
            // Use the visible system window, not the reserved notch area or
            // a guessed height. A hidden bar must leave the top row selectable.
            if (CGRectGetMinY(rect) != CGRectGetMinY(display) ||
                CGRectGetWidth(visible) != CGRectGetWidth(display) ||
                CGRectGetHeight(visible) >= display.size.height/4) continue;
            [targets addObject:[NSValue valueWithRect:NSMakeRect(0,0,canvas.width,visible.size.height*sy)]];
            continue;
        }
        NSRect local = NSMakeRect((visible.origin.x - display.origin.x) * sx,
                                  (visible.origin.y - display.origin.y) * sy,
                                  visible.size.width * sx, visible.size.height * sy);
        // Ignore helper windows and tiny slivers on the edge of another monitor.
        if (local.size.width >= 32 && local.size.height >= 24)
            [targets addObject:[NSValue valueWithRect:local]];
    }
    return [targets copy];
}

NSArray<NSValue *> *ShadeWindowTargets(NSScreen *screen) {
    CGDirectDisplayID displayID = [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
    if (!displayID) return @[];
    CGRect display = CGDisplayBounds(displayID);
    if (CGRectIsEmpty(display)) return @[];
    @autoreleasepool {
        NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(
            kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
        return ShadeWindowTargetsFromList(windows, display, screen.frame.size, getpid());
    }
}
