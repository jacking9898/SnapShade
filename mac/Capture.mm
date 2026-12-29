#import "Capture.h"
#import "Localization.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>

static CGDirectDisplayID displayID(NSScreen *screen) {
    return [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
}

static NSScreen *selectedScreen(SCContentFilter *filter) {
    if (filter.style != SCShareableContentStyleDisplay) return nil;
    if (@available(macOS 15.2, *)) {
        NSArray<SCDisplay *> *displays = filter.includedDisplays;
        if (displays.count > 1) return nil;
        if (displays.count == 1) {
            for (NSScreen *screen in NSScreen.screens)
                if (displayID(screen) == displays.firstObject.displayID) return screen;
            return nil; // The chosen display has been disconnected.
        }
    }
    // Older systems expose only the selected display's bounds in points.
    for (NSScreen *screen in NSScreen.screens)
        if (CGRectEqualToRect(CGDisplayBounds(displayID(screen)), filter.contentRect)) return screen;
    return NSScreen.screens.count == 1 ? NSScreen.screens.firstObject : nil;
}

static BOOL denied(NSError *error) {
    return [error.domain isEqualToString:SCStreamErrorDomain] && error.code == SCStreamErrorUserDeclined;
}

@interface ShadeCapture () <SCContentSharingPickerObserver>
@end

@implementation ShadeCapture {
    ShadeCaptureCompletion _completion;
    SCContentSharingPicker *_picker;
    BOOL _choosing;
}

- (BOOL)hasDirectAccess { return CGPreflightScreenCaptureAccess(); }
- (SCContentSharingPicker *)systemPicker { return SCContentSharingPicker.sharedPicker; }

- (void)startOnScreen:(NSScreen *)screen completion:(ShadeCaptureCompletion)completion {
    _completion = [completion copy];
    if ([self hasDirectAccess]) [self captureDirectly:screen];
    else [self chooseScreen];
}

- (void)finish:(CGImageRef)image screen:(NSScreen *)screen error:(NSString *)message {
    ShadeCaptureCompletion done = _completion;
    _completion = nil;
    _choosing = NO;
    if (_picker) {
        [_picker removeObserver:self];
        _picker.active = NO;
        _picker = nil;
    }
    if (done) done(image, screen, message);
}

- (void)cancel { [self finish:nullptr screen:nil error:nil]; }

- (void)chooseScreen {
    // The system grants access to the chosen filter for this request only.
    // Do not enumerate other displays or ask for permanent access here.
    _picker = [self systemPicker];
    _choosing = YES;
    SCContentSharingPickerConfiguration *config = [SCContentSharingPickerConfiguration new];
    config.allowedPickerModes = SCContentSharingPickerModeSingleDisplay;
    config.allowsChangingSelectedContent = NO;
    _picker.defaultConfiguration = config;
    [_picker addObserver:self];
    _picker.active = YES;
    [_picker presentPickerUsingContentStyle:SCShareableContentStyleDisplay];
}

- (void)contentSharingPicker:(SCContentSharingPicker *)picker
        didUpdateWithFilter:(SCContentFilter *)filter forStream:(SCStream *)stream {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self->_choosing || picker != self->_picker || stream) return;
        self->_choosing = NO;
        NSScreen *screen = selectedScreen(filter);
        if (!screen) [self finish:nullptr screen:nil error:ShadeText(@"capture.missingScreen")];
        else [self screenshot:filter screen:screen];
    });
}

- (void)contentSharingPicker:(SCContentSharingPicker *)picker didCancelForStream:(SCStream *)stream {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_choosing && picker == self->_picker && !stream) [self cancel];
    });
}

- (void)contentSharingPickerStartDidFailWithError:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_choosing) [self finish:nullptr screen:nil error:ShadeText(@"capture.pickerFailed")];
    });
}

- (void)captureDirectly:(NSScreen *)screen {
    CGDirectDisplayID target = displayID(screen);
    [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:YES
        completionHandler:^(SCShareableContent *content, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!self->_completion) return;
                if (denied(error) || (!content && ![self hasDirectAccess])) {
                    [self chooseScreen];
                    return;
                }
                for (SCDisplay *display in content.displays) {
                    if (display.displayID == target) {
                        SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:display excludingWindows:@[]];
                        [self screenshot:filter screen:screen];
                        return;
                    }
                }
                [self finish:nullptr screen:nil error:error ? ShadeText(@"capture.failed") : ShadeText(@"capture.missingScreen")];
            });
        }];
}

- (void)requestImage:(SCContentFilter *)filter configuration:(SCStreamConfiguration *)config
          completion:(void (^)(CGImageRef, NSError *))handler {
    [SCScreenshotManager captureImageWithFilter:filter configuration:config completionHandler:handler];
}

- (void)screenshot:(SCContentFilter *)filter screen:(NSScreen *)screen {
    // Apply the same display policy to both direct capture and system selection.
    if (@available(macOS 14.2, *)) filter.includeMenuBar = YES;
    SCStreamConfiguration *config = [SCStreamConfiguration new];
    config.width = lround(screen.frame.size.width * screen.backingScaleFactor);
    config.height = lround(screen.frame.size.height * screen.backingScaleFactor);
    config.colorSpaceName = kCGColorSpaceSRGB;
    config.showsCursor = NO;
    [self requestImage:filter configuration:config completion:^(CGImageRef image, NSError *error) {
        if (image) CGImageRetain(image);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self->_completion) {
                if (![NSScreen.screens containsObject:screen]) [self finish:nullptr screen:nil error:ShadeText(@"capture.missingScreen")];
                else if (image) [self finish:image screen:screen error:nil];
                else if (!self->_picker && (denied(error) || ![self hasDirectAccess])) [self chooseScreen];
                else [self finish:nullptr screen:nil error:ShadeText(@"capture.failed")];
            }
            if (image) CGImageRelease(image);
        });
    }];
}
@end
