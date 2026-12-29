#import "Scroll.h"
#import "Localization.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <CoreGraphics/CoreGraphics.h>
#include "ScrollCapture.hpp"
#include <memory>

namespace {
NSString *tr(NSString *key) { return ShadeText(key, @"Editor"); }

snap::Join pushFrame(snap::ScrollCapture& strip, CGImageRef image) {
    int w = strip.width(), h = int(CGImageGetHeight(image));
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(nullptr,w,h,8,w*4,space,
        kCGBitmapByteOrder32Little | uint32_t(kCGImageAlphaNoneSkipFirst));
    CGColorSpaceRelease(space);
    if (!ctx) return snap::Join::Limit;
    CGContextDrawImage(ctx,CGRectMake(0,0,w,h),image);
    auto bytes = static_cast<const uint8_t*>(CGBitmapContextGetData(ctx));
    snap::Join result;
    try { result = strip.append(bytes,w*4); }
    catch (const std::exception&) { result = snap::Join::Limit; }
    CGContextRelease(ctx);
    return result;
}

CGImageRef longImage(std::unique_ptr<snap::ScrollCapture> strip) {
    int w = strip->width(), h = strip->height();
    // Transfer ownership to the immutable image. A second full-size
    // buffer at the stitch limit would cost another 128 MiB on Finish.
    CGDataProviderRef provider = CGDataProviderCreateWithData(strip.get(),strip->data(),
        size_t(w)*h*4, [](void *owner, const void *, size_t) {
            delete static_cast<snap::ScrollCapture *>(owner);
        });
    if (!provider) return nullptr;
    strip.release();
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image = CGImageCreate(w,h,8,32,w*4,space,
        kCGBitmapByteOrder32Little | uint32_t(kCGImageAlphaNoneSkipFirst),provider,nullptr,false,kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    return image;
}
}

@implementation ShadeScroll {
    std::unique_ptr<snap::ScrollCapture> _strip;
    void (^_completion)(CGImageRef, NSString *);
    NSPanel *_controls;
    NSTextField *_status;
    NSButton *_done;
    NSTimer *_timer;
    SCContentFilter *_filter;
    SCStreamConfiguration *_config;
    BOOL _waiting, _finishing;
    int _misses, _captureFailures;
    NSTimeInterval _requestTime;
}

- (void)invalidate {
    [_timer invalidate];
    _timer = nil;
    [_controls close];
    _controls = nil;
    _completion = nil;
    _strip.reset();
}

- (void)complete:(CGImageRef)image error:(NSString *)error {
    auto callback = _completion;
    [self invalidate];
    if (callback) callback(image,error);
}

- (void)cancel:(id)sender { [self complete:nullptr error:nil]; }
- (void)finish:(id)sender {
    if (!_completion || !_done.enabled || !_strip || !_strip->added()) return;
    if (!_timer.isValid) { [self exportStrip]; return; } // Stopped with a partial image.
    // A click can beat the last capture callback. Read the current viewport
    // once more before handing the strip to the editor.
    _done.enabled = NO;
    _finishing = YES;
    [self sample];
}

- (void)exportStrip {
    CGImageRef result = longImage(std::move(_strip));
    [self complete:result error:result ? nil : tr(@"scroll.error")];
    if (result) CGImageRelease(result);
}

- (void)showControls:(NSScreen *)screen region:(CGRect)region {
    NSRect area = screen.visibleFrame;
    NSRect box = NSMakeRect(NSMidX(area)-192, NSMaxY(area)-58, 384, 46);
    // Keep the pointer over the actual page, even when the control strip
    // must sit inside a full-screen selection.
    if (NSMinY(region) >= 64) box.origin.y = MIN(NSMaxY(area)-54,NSMaxY(screen.frame)-NSMinY(region)+8);
    else if (NSMaxY(region)+64 < NSHeight(screen.frame))
        box.origin.y = NSMaxY(screen.frame)-NSMaxY(region)-54;
    _controls = [[NSPanel alloc] initWithContentRect:box
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    _controls.level = NSScreenSaverWindowLevel;
    _controls.hidesOnDeactivate = NO;
    _controls.releasedWhenClosed = NO;
    _controls.movableByWindowBackground = YES;
    _controls.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                                   NSWindowCollectionBehaviorFullScreenAuxiliary;
    _controls.backgroundColor = [NSColor colorWithSRGBRed:.08 green:.10 blue:.14 alpha:1];
    _status = [NSTextField labelWithString:tr(@"scroll.start")];
    _status.textColor = NSColor.whiteColor;
    _status.frame = NSMakeRect(12,12,218,21);
    _status.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    [_controls.contentView addSubview:_status];
    NSButton *cancel = [NSButton buttonWithTitle:tr(@"scroll.cancel") target:self action:@selector(cancel:)];
    _done = [NSButton buttonWithTitle:tr(@"scroll.done") target:self action:@selector(finish:)];
    _done.enabled = NO;
    _done.bezelColor = [NSColor colorWithSRGBRed:.02 green:.54 blue:.34 alpha:1];
    cancel.frame = NSMakeRect(228,7,74,32);
    _done.frame = NSMakeRect(302,7,76,32);
    [_controls.contentView addSubview:cancel];
    [_controls.contentView addSubview:_done];
    [_controls orderFrontRegardless];
}

// A stopped capture must never silently discard a successfully stitched
// strip or silently save it as if the last viewport were included.
- (void)pauseWithPartialImage:(NSString *)reason {
    if (!_strip->added()) {
        [self complete:nullptr error:tr(@"scroll.error")];
        return;
    }
    [_timer invalidate];
    _finishing = NO;
    _done.enabled = YES;
    _status.stringValue = reason;
}

- (void)sample {
    if (!_completion || !_timer.isValid) return;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (_waiting) {
        // Only one read in flight. If the system never calls back, keep
        // Cancel and Finish available without queuing more screenshots.
        if (now-_requestTime >= 3) [self pauseWithPartialImage:tr(@"scroll.interrupted")];
        return;
    }
    _waiting = YES;
    _requestTime = now;
    BOOL finalSample = _finishing;
    __weak ShadeScroll *owner = self;
    [SCScreenshotManager captureImageWithFilter:_filter configuration:_config
        completionHandler:^(CGImageRef image, NSError *__unused error) {
            if (image) CGImageRetain(image);
            dispatch_async(dispatch_get_main_queue(), ^{
                [owner accept:image finalSample:finalSample];
                if (image) CGImageRelease(image);
            });
        }];
}

- (void)accept:(CGImageRef)image finalSample:(BOOL)finalSample {
    // Ignore completions delivered after cancellation or timeout.
    if (!_completion || !_timer.isValid) return;
    _waiting = NO;
    // Retry missing frames on the normal timer. Keep the last successful
    // viewport as the anchor, including when the user just clicked Finish.
    if (!image && ++_captureFailures < 3) return;
    if (!image || CGImageGetWidth(image) != _config.width || CGImageGetHeight(image) != _config.height) {
        [self pauseWithPartialImage:tr(@"scroll.interrupted")];
        return;
    }
    _captureFailures = 0;
    auto result = pushFrame(*_strip,image);
    if (_finishing && !finalSample && result != snap::Join::Limit) {
        [self sample];
        return;
    }
    _finishing = NO;
    switch (result) {
        case snap::Join::First: case snap::Join::Still: case snap::Join::Added:
            _misses = 0;
            _done.enabled = _strip->added() > 0;
            if (finalSample && _done.enabled) {
                [self exportStrip];
                return;
            }
            _status.stringValue = _done.enabled
                ? [NSString stringWithFormat:tr(@"scroll.height"), _strip->height()]
                : tr(@"scroll.hint");
            break;
        case snap::Join::Mismatch:
            // Keep Finish stable through transient changes. A confirmed
            // gap still blocks export, including on the final read.
            if (finalSample || ++_misses == 3) {
                _done.enabled = NO;
                _status.stringValue = tr(@"scroll.mismatch");
            }
            break;
        case snap::Join::Limit:
            [self pauseWithPartialImage:tr(@"scroll.limit")];
            break;
    }
}

- (BOOL)seed:(CGImageRef)image crop:(CGRect)crop {
    _strip = std::make_unique<snap::ScrollCapture>(int(crop.size.width),int(crop.size.height));
    CGImageRef seed = CGImageCreateWithImageInRect(image,crop);
    bool ok = seed && pushFrame(*_strip,seed) == snap::Join::First;
    if (seed) CGImageRelease(seed);
    if (!ok) return NO;
    _config = [SCStreamConfiguration new];
    _config.width = crop.size.width;
    _config.height = crop.size.height;
    return YES;
}

- (void)begin:(NSWindow *)editor crop:(CGRect)crop source:(CGImageRef)image
   completion:(void (^)(CGImageRef, NSString *))completion {
    _completion = [completion copy];
    NSScreen *screen = editor.screen;
    if (!screen) {
        [self complete:nullptr error:tr(@"scroll.error")];
        return;
    }
    if (!CGPreflightScreenCaptureAccess()) {
        [self complete:nullptr error:tr(@"scroll.permission")];
        return;
    }
    auto displayID = [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
    CGFloat sx = NSWidth(screen.frame)/CGImageGetWidth(image);
    CGFloat sy = NSHeight(screen.frame)/CGImageGetHeight(image);
    CGRect area = CGRectMake(crop.origin.x*sx,crop.origin.y*sy,crop.size.width*sx,crop.size.height*sy);
    if (area.size.width < 48 || area.size.height < 80) {
        [self complete:nullptr error:tr(@"scroll.small")];
        return;
    }
    if (![self seed:image crop:crop]) {
        [self complete:nullptr error:tr(@"scroll.limit")];
        return;
    }
    _config.sourceRect = area;
    _config.showsCursor = NO;
    _config.colorSpaceName = kCGColorSpaceSRGB;
    [editor orderOut:nil];
    [self showControls:screen region:area];
    [self prepareDisplay:displayID retries:3];
}

- (void)prepareDisplay:(CGDirectDisplayID)displayID retries:(int)retries {
    __weak ShadeScroll *owner = self;
    [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:YES
        completionHandler:^(SCShareableContent *content, NSError *__unused error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                ShadeScroll *session = owner;
                if (!session || !session->_completion) return;
                SCDisplay *target = nil;
                for (SCDisplay *display in content.displays)
                    if (display.displayID == displayID) target = display;
                SCWindow *bar = nil;
                for (SCWindow *window in content.windows)
                    if (window.windowID == session->_controls.windowNumber) bar = window;
                // The window server may still be registering the new panel.
                // Never sample without excluding it from a full-screen crop.
                if (target && !bar && retries > 0) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100*NSEC_PER_MSEC),
                                   dispatch_get_main_queue(), ^{
                        ShadeScroll *pending = owner;
                        if (pending && pending->_completion)
                            [pending prepareDisplay:displayID retries:retries-1];
                    });
                    return;
                }
                if (!target || !bar) {
                    [session complete:nullptr error:tr(target ? @"scroll.controls" : @"scroll.error")];
                    return;
                }
                session->_filter = [[SCContentFilter alloc] initWithDisplay:target excludingWindows:@[bar]];
                session->_status.stringValue = tr(@"scroll.hint");
                session->_timer = [NSTimer scheduledTimerWithTimeInterval:1./30 repeats:YES
                    block:^(NSTimer *__unused timer) { [owner sample]; }];
                [session sample];
            });
        }];
}
@end
