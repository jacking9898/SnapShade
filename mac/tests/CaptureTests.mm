// Only the display geometry is real. Never open the picker or capture the desktop.
#import "../Capture.h"
#import "../Localization.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#include <cassert>
#include <initializer_list>

@interface ShadeCapture (Testing)
- (void)screenshot:(SCContentFilter *)filter screen:(NSScreen *)screen;
@end

@interface TestPicker : NSObject
@property(nonatomic, copy) SCContentSharingPickerConfiguration *defaultConfiguration;
@property(nonatomic, weak) id<SCContentSharingPickerObserver> observer;
@property(nonatomic) BOOL active;
@property(nonatomic) int presented;
@end

@implementation TestPicker
- (void)addObserver:(id)observer { self.observer = observer; }
- (void)removeObserver:(id)observer {
    assert(self.observer == observer);
    self.observer = nil;
}
- (void)presentPickerUsingContentStyle:(SCShareableContentStyle)style {
    assert(self.active && self.observer);
    assert(style == SCShareableContentStyleDisplay);
    assert(self.defaultConfiguration.allowedPickerModes == SCContentSharingPickerModeSingleDisplay);
    assert(!self.defaultConfiguration.allowsChangingSelectedContent);
    ++_presented;
}
@end

@interface TestFilter : NSObject
@property(nonatomic) BOOL includeMenuBar;
@property(nonatomic) CGDirectDisplayID displayID;
@property(nonatomic) SCShareableContentStyle style;
@end

@implementation TestFilter
- (NSArray *)includedDisplays { return @[self]; }
- (CGRect)contentRect { return CGDisplayBounds(self.displayID); }
@end

@interface TestCapture : ShadeCapture
@property(nonatomic, strong) TestPicker *picker;
@property(nonatomic, strong) TestFilter *filter;
@property(nonatomic) BOOL granted, revoke, fail;
@property(nonatomic) int directCount, imageCount;
@end

@implementation TestCapture
- (BOOL)hasDirectAccess { return self.granted; }
- (SCContentSharingPicker *)systemPicker { return (id)self.picker; }
- (void)captureDirectly:(NSScreen *)screen {
    ++_directCount;
    [self screenshot:(id)self.filter screen:screen];
}
- (void)requestImage:(SCContentFilter *)filter configuration:(SCStreamConfiguration *)config
          completion:(void (^)(CGImageRef, NSError *))handler {
    assert(filter == (id)self.filter);
    assert(config.width && config.height && !config.showsCursor);
    if (@available(macOS 14.2, *)) assert(self.filter.includeMenuBar);
    ++_imageCount;
    if (self.revoke || self.fail) {
        self.revoke = NO;
        handler(nullptr, [NSError errorWithDomain:SCStreamErrorDomain code:SCStreamErrorUserDeclined userInfo:nil]);
        return;
    }
    auto space = CGColorSpaceCreateDeviceRGB();
    auto bitmap = CGBitmapContextCreate(nullptr, 4, 4, 8, 16, space, kCGImageAlphaPremultipliedLast);
    auto image = CGBitmapContextCreateImage(bitmap);
    assert(image);
    handler(image, nil);
    CGImageRelease(image);
    CGContextRelease(bitmap);
    CGColorSpaceRelease(space);
}
@end

enum class Test { Direct, Pick, Cancel, Revoked, PickerFailed, ImageFailed, Unsupported, Quit };

static void pump() {
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.04]];
}

static void check(Test scenario) {
    NSScreen *screen = NSScreen.mainScreen;
    assert(screen);
    TestPicker *picker = [TestPicker new];
    TestFilter *filter = [TestFilter new];
    filter.displayID = [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
    filter.style = scenario == Test::Unsupported ? SCShareableContentStyleWindow : SCShareableContentStyleDisplay;
    TestCapture *shot = [TestCapture new];
    shot.picker = picker;
    shot.filter = filter;
    shot.granted = scenario == Test::Direct || scenario == Test::Revoked;
    shot.revoke = scenario == Test::Revoked;
    shot.fail = scenario == Test::ImageFailed;
    bool success = scenario == Test::Direct || scenario == Test::Pick || scenario == Test::Revoked;
    NSString *failureKey = nil;
    if (scenario == Test::PickerFailed) failureKey = @"capture.pickerFailed";
    if (scenario == Test::ImageFailed) failureKey = @"capture.failed";
    if (scenario == Test::Unsupported) failureKey = @"capture.missingScreen";
    __block int finished = 0;
    [shot startOnScreen:screen completion:^(CGImageRef image, NSScreen *target, NSString *error) {
        assert(NSThread.isMainThread);
        assert(!picker.active && !picker.observer);
        assert(success == (image != nullptr) && success == (target == screen));
        if (failureKey) {
            assert(error.length && ![error isEqual:failureKey] && [error isEqual:ShadeText(failureKey)]);
        } else {
            assert(!error);
        }
        ++finished;
    }];
    pump();
    assert(shot.directCount == (shot.granted ? 1 : 0));
    if (scenario != Test::Direct) {
        assert(!finished && picker.active && picker.presented == 1);
        id<SCContentSharingPickerObserver> observer = picker.observer;
        if (scenario == Test::PickerFailed) {
            [observer contentSharingPickerStartDidFailWithError:[NSError errorWithDomain:@"test" code:1 userInfo:nil]];
        } else if (scenario == Test::Cancel) {
            [observer contentSharingPicker:(id)picker didCancelForStream:nil];
        } else if (scenario == Test::Quit) {
            [shot cancel];
        } else {
            [observer contentSharingPicker:(id)picker didUpdateWithFilter:(id)filter forStream:nil];
        }
        // Late callbacks must never cause another capture.
        [observer contentSharingPicker:(id)picker didUpdateWithFilter:(id)filter forStream:nil];
        pump();
    }
    assert(picker.presented == (scenario == Test::Direct ? 0 : 1));
    assert(shot.imageCount == (scenario == Test::Revoked ? 2 : success || shot.fail ? 1 : 0));
    assert(finished == 1);
}

int main() {
    @autoreleasepool {
        [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
        for (Test scenario : {Test::Direct, Test::Pick, Test::Cancel, Test::Revoked,
                              Test::PickerFailed, Test::ImageFailed, Test::Unsupported, Test::Quit})
            check(scenario);
        puts("8 capture routing tests passed");
    }
}
