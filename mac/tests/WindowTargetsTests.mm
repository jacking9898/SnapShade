// Synthetic Quartz records only. No screen capture, accessibility or GUI session.
#import "../WindowTargets.h"
#include <cassert>
#include <initializer_list>

NSArray<NSValue *> *ShadeWindowTargetsFromList(NSArray<NSDictionary *> *windows, CGRect display,
                                               NSSize canvas, pid_t selfPID);

static NSDictionary *entry(CGRect rect, int level = kCGNormalWindowLevel, int owner = 11,
                           double alpha = 1, BOOL onScreen = YES) {
    return @{
        (__bridge NSString *)kCGWindowOwnerPID: @(owner),
        (__bridge NSString *)kCGWindowLayer: @(level),
        (__bridge NSString *)kCGWindowAlpha: @(alpha),
        (__bridge NSString *)kCGWindowIsOnscreen: @(onScreen),
        (__bridge NSString *)kCGWindowBounds: CFBridgingRelease(CGRectCreateDictionaryRepresentation(rect))
    };
}

int main() {
    @autoreleasepool {
        constexpr pid_t selfPID = 42;
        CGRect screen = CGRectMake(0, 0, 1512, 982);
        CGRect front = CGRectMake(151.5, 109, 305, 122);
        CGRect back = CGRectMake(60, 45, 1150, 850);
        NSArray *overlap = @[entry(front, kCGModalPanelWindowLevel), entry(back), entry(screen)];
        auto targets = ShadeWindowTargetsFromList(overlap, screen, screen.size, selfPID);
        assert(targets.count == 3);
        assert(NSEqualRects(targets[0].rectValue, front));
        assert(NSEqualRects(targets[1].rectValue, back));
        assert(NSEqualRects(targets[2].rectValue, screen));

        NSArray *noise = @[
            entry(back, kCGNormalWindowLevel, selfPID), entry(back, kCGNormalWindowLevel, 0),
            entry(back, kCGDesktopWindowLevel), entry(back, kCGDockWindowLevel),
            entry(back, kCGMainMenuWindowLevel), entry(back, kCGStatusWindowLevel),
            entry(back, kCGOverlayWindowLevel), entry(back, kCGNormalWindowLevel, 11, 0),
            entry(back, kCGNormalWindowLevel, 11, 1, NO), entry(CGRectMake(6, 5, 1, 1)),
            entry(CGRectMake(1511, 0, 500, 480)), entry(CGRectMake(-400, 0, 100, 80)), @{}
        ];
        assert(!ShadeWindowTargetsFromList(noise, screen, screen.size, selfPID).count);
        assert(!ShadeWindowTargetsFromList(nil, screen, screen.size, selfPID).count);
        assert(!ShadeWindowTargetsFromList(overlap, CGRectZero, screen.size, selfPID).count);
        assert(!ShadeWindowTargets(nil).count);

        // The visible menu bar is a single target even on displays with
        // 22-point bars, which are shorter than the helper window cutoff.
        for (int height : {22,24,33,37}) {
            CGRect bar = CGRectMake(0,0,1512,height);
            targets = ShadeWindowTargetsFromList(@[entry(CGRectMake(1430,0,82,height), kCGStatusWindowLevel),
                                 entry(bar,kCGMainMenuWindowLevel),entry(screen)],screen,screen.size,selfPID);
            assert(targets.count == 2 && NSEqualRects(targets[0].rectValue,bar));
            assert(NSEqualRects(targets[1].rectValue,screen));
        }
        // A hidden bar, status icon, menu popup or auto-hide sliver should
        // not take the first row of an application in full screen.
        CGRect bar = CGRectMake(0,0,1512,33);
        NSArray *hidden = @[entry(bar,kCGMainMenuWindowLevel,11,1,NO),
                            entry(bar,kCGMainMenuWindowLevel,11,0),
                            entry(bar,kCGMainMenuWindowLevel,selfPID),
                            entry(CGRectMake(0,-32,1512,33),kCGMainMenuWindowLevel),
                            entry(CGRectMake(0,0,160,25),kCGMainMenuWindowLevel),
                            entry(CGRectMake(0,23,1512,25),kCGMainMenuWindowLevel),
                            entry(bar,kCGDockWindowLevel),entry(screen)];
        targets = ShadeWindowTargetsFromList(hidden,screen,screen.size,selfPID);
        assert(targets.count == 1 && NSEqualRects(targets[0].rectValue,screen));

        // An external display above and left of the main one. Clip on all four
        // edges, leaving the upper-left origin intact even for negative coordinates.
        CGRect external = CGRectMake(-1280, -720, 1280, 720);
        NSArray *crossing = @[
            entry(CGRectMake(-1380, -780, 300, 180), kCGFloatingWindowLevel),
            entry(CGRectMake(-220, -90, 500, 180), kCGUtilityWindowLevel), entry(back)
        ];
        targets = ShadeWindowTargetsFromList(crossing, external, external.size, selfPID);
        assert(targets.count == 2);
        assert(NSEqualRects(targets[0].rectValue, NSMakeRect(0, 0, 200, 120)));
        assert(NSEqualRects(targets[1].rectValue, NSMakeRect(1060, 630, 220, 90)));

        // Mapping a display span to a differently sized canvas must scale only once.
        CGRect right = CGRectMake(1512, 128, 2560, 1440);
        targets = ShadeWindowTargetsFromList(@[entry(CGRectMake(1712, 288, 1600, 800))],
                                              right, NSMakeSize(1280, 720), selfPID);
        assert(targets.count == 1);
        assert(NSEqualRects(targets.firstObject.rectValue, NSMakeRect(100, 80, 800, 400)));
        // One display above the primary. A shorter menu bar on the
        // primary must not leak into this display's local coordinates.
        targets = ShadeWindowTargetsFromList(@[entry(bar,kCGMainMenuWindowLevel),
                         entry(CGRectMake(-1280,-720,1280,44),kCGMainMenuWindowLevel)],
                         external,NSMakeSize(640,360),selfPID);
        assert(targets.count == 1 && NSEqualRects(targets[0].rectValue,NSMakeRect(0,0,640,22)));
        puts("Window targets: stacking, filtering, clipping and display coordinates passed");
    }
}
