// Hidden-window tests. No screen capture, pasteboard calls or model downloads.
#import "../Pin.h"
#import "../Scroll.h"
#import "../Recorder.h"
#import "../Canvas.h"
#import "../Localization.h"
#include "SnapShade.hpp"
#include "Sticker.hpp"
#include <cassert>
#include "../WindowShape.hpp"

namespace snap {
void warmup(const std::string &) {}
Result detect(const uint8_t *pixels, int width, int height, int stride) {
    if (width == 321) {
        assert(height > 0 && height <= 1800 && stride == width*4);
        Result tile{};
        tile.boxes = {{24,10,84,30}};
        tile.runs = {{{27,13,40,14},"private"}, {{42,300,100,20},"visible"}};
        return tile;
    }
    assert(width == 1600 && height == 1000 && stride == width * 4);
    // BGRA origin and channel ordering are part of the detector contract.
    assert(pixels[2] == 255 && pixels[0] == 0);
    assert(pixels[999 * stride] == 255 && pixels[999 * stride + 2] == 0);
    return {{{400, 300, 300, 80}}, 1.0};
}
}

@interface ShadeCanvas (Test)
- (void)finish:(const snap::Result *)result;
- (void)selectAll:(id)sender;
- (void)reselect:(id)sender;
- (NSRect)region;
- (CGRect)pixels:(NSRect)box;
- (NSRect)points:(CGRect)rect;
- (void)undo:(id)sender;
- (void)chooseTool:(NSButton *)sender;
- (void)finishText:(BOOL)commit;
- (void)pin:(id)sender;
- (NSString *)selectedText;
- (void)closeTextPreview:(id)sender;
- (void)extractText:(id)sender;
- (void)scrollCapture:(id)sender;
- (void)record:(id)sender;
- (void)endScroll:(CGImageRef)image error:(NSString *)error;
- (NSData *)redactedPNG;
@end

static NSEvent *event(ShadeCanvas *view, NSPoint point, NSEventType type) {
    return [NSEvent mouseEventWithType:type location:[view convertPoint:point toView:nil]
        modifierFlags:0 timestamp:0 windowNumber:view.window.windowNumber context:nil
        eventNumber:0 clickCount:1 pressure:1];
}

static void drag(ShadeCanvas *view, NSPoint start, NSPoint end) {
    [view mouseDown:event(view, start, NSEventTypeLeftMouseDown)];
    [view mouseDragged:event(view, end, NSEventTypeLeftMouseDragged)];
    [view mouseUp:event(view, end, NSEventTypeLeftMouseUp)];
}

static void click(ShadeCanvas *view, NSPoint point, bool secondary = false) {
    if (secondary) {
        [view rightMouseDown:event(view, point, NSEventTypeRightMouseDown)];
        [view rightMouseUp:event(view, point, NSEventTypeRightMouseUp)];
    } else {
        [view mouseDown:event(view, point, NSEventTypeLeftMouseDown)];
        [view mouseUp:event(view, point, NSEventTypeLeftMouseUp)];
    }
}

// A known 2x sRGB backing avoids display-specific color profiles in this
// pixel-for-pixel comparison of the actual preview and the exported PNG.
static NSBitmapImageRep *preview(ShadeCanvas *view) {
    auto space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    auto ctx = CGBitmapContextCreate(nullptr, 1600, 1000, 8, 0, space, kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(space);
    assert(ctx);
    CGContextTranslateCTM(ctx, 0, 1000);
    CGContextScaleCTM(ctx, 2, -2);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:YES];
    [view drawRect:view.bounds];
    [NSGraphicsContext restoreGraphicsState];
    auto image = CGBitmapContextCreateImage(ctx);
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithCGImage:image];
    CGImageRelease(image);
    CGContextRelease(ctx);
    return bitmap;
}

static NSBitmapImageRep *output(ShadeCanvas *canvas, int width = 1100, int height = 600) {
    NSData *data = [canvas redactedPNG];
    assert(data);
    NSBitmapImageRep *r = [NSBitmapImageRep imageRepWithData:data];
    assert(r.pixelsWide == width && r.pixelsHigh == height);
    return r;
}

static uint32_t rgb(NSBitmapImageRep *image, NSInteger x, NSInteger y) {
    NSUInteger components[4] = {};
    assert(image.bitsPerSample == 8 && image.samplesPerPixel >= 3 && image.samplesPerPixel <= 4);
    [image getPixel:components atX:x y:y];
    assert(!image.hasAlpha || components[3] == 255);
    return (uint32_t)(components[0] << 16 | components[1] << 8 | components[2]);
}

// Preview handles may cover the rim. Always check every pixel on export.
static void checkSticker(NSBitmapImageRep *first, NSBitmapImageRep *second, snap::Rect area, int inset = 0) {
    auto bounds = snap::stickerBounds(area);
    int left = area.x - bounds.x, top = area.y - bounds.y;
    std::vector<uint8_t> reference(bounds.w*bounds.h*4);
    snap::drawSticker(reference.data(), bounds.w, bounds.h, bounds.w*4, {left, top, area.w, area.h});
    bool varied = false;
    uint32_t corner = rgb(first, area.x+inset, area.y+inset);
    for (int y = inset; y < area.h-inset; ++y) {
        for (int x = inset; x < area.w-inset; ++x) {
            uint32_t pixel = rgb(first, area.x+x, area.y+y);
            if (second) assert(pixel == rgb(second, area.x+x, area.y+y));
            const uint8_t *bgra = &reference[((top+y)*bounds.w+left+x)*4];
            assert(bgra[3] == 255);
            assert(pixel == uint32_t(bgra[0] | bgra[1]<<8 | bgra[2]<<16));
            varied |= pixel != corner;
        }
    }
    assert(varied);
}

// The two images must be indistinguishable throughout the sensitive box
// (checked above), but only partially blended in the extra outer margin.
static void checkEdges(NSBitmapImageRep *red, NSBitmapImageRep *green, snap::Rect area) {
    auto bounds = snap::stickerBounds(area);
    assert(bounds.x < area.x && bounds.y < area.y);
    assert(bounds.x+bounds.w > area.x+area.w && bounds.y+bounds.h > area.y+area.h);
    int cx = area.x + area.w/2, cy = area.y + area.h/2;
    for (auto point : { NSMakePoint(bounds.x-1,cy), NSMakePoint(bounds.x+bounds.w,cy),
                        NSMakePoint(cx,bounds.y-1), NSMakePoint(cx,bounds.y+bounds.h) }) {
        assert(rgb(red,point.x,point.y) == 0xff0000);
        assert(rgb(green,point.x,point.y) == 0x00ff00);
    }
    bool blended = false;
    for (int x = bounds.x; x < area.x; ++x) {
        auto a = rgb(red, x, cy), b = rgb(green, x, cy);
        assert(a != 0 && b != 0);
        if (a != 0xff0000 && b != 0x00ff00 && a != b) blended = true;
    }
    assert(blended);
}

static void checkLiveDrawing(ShadeCanvas *canvas) {
    [canvas mouseDown:event(canvas, {100, 100}, NSEventTypeLeftMouseDown)];
    [canvas mouseDragged:event(canvas, {280, 250}, NSEventTypeLeftMouseDragged)];
    checkSticker(preview(canvas), nil, {400, 300, 160, 80}, 12); // partially selected auto mask
    [canvas mouseDragged:event(canvas, {650, 400}, NSEventTypeLeftMouseDragged)];
    checkSticker(preview(canvas), nil, {400, 300, 300, 80});
    [canvas mouseUp:event(canvas, {650, 400}, NSEventTypeLeftMouseUp)];

    // One continuous reverse drag, square to wide to tall, ending outside
    // the crop. No draft may be copied or saved before the button is up.
    [canvas mouseDown:event(canvas, {590, 334}, NSEventTypeLeftMouseDown)];
    [canvas mouseDragged:event(canvas, {550, 294}, NSEventTypeLeftMouseDragged)];
    assert(![canvas redactedPNG]);
    checkSticker(preview(canvas), nil, {1100, 588, 80, 80});
    [canvas mouseDragged:event(canvas, {390, 294}, NSEventTypeLeftMouseDragged)];
    checkSticker(preview(canvas), nil, {780, 588, 400, 80});
    [canvas mouseDragged:event(canvas, {555, 60}, NSEventTypeLeftMouseDragged)];
    NSBitmapImageRep *draft = preview(canvas);
    assert(![canvas redactedPNG]);
    assert(rgb(draft, 900, 620) == 0x0000ff);
    checkSticker(draft, nil, {1110, 200, 70, 468}, 12);
    [canvas mouseUp:event(canvas, {555, 60}, NSEventTypeLeftMouseUp)];
    checkSticker(preview(canvas), draft, {1110, 200, 70, 468}, 12);
    checkSticker(output(canvas), nil, {910, 0, 70, 468});
    [canvas undo:nil];
    assert(rgb(output(canvas), 940, 400) == 0x0000ff);

    drag(canvas, {490, 315}, {340, 315});
    auto stroke = output(canvas);
    assert(rgb(stroke, 550, 430) != 0x0000ff);
    assert(rgb(stroke, 550, 420) == 0x0000ff);
    [canvas undo:nil];
    assert(rgb(output(canvas), 550, 430) == 0x0000ff);
}

static NSButton *tool(NSView *canvas, SEL action) {
    for (NSButton *button in canvas.subviews)
        if ([button isKindOfClass:NSButton.class] && button.action == action) return button;
    assert(false);
    return nil;
}

static void chooseTool(ShadeCanvas *canvas, NSString *name) {
    for (NSButton *button in canvas.subviews) {
        if ([button isKindOfClass:NSButton.class] && button.action == @selector(chooseTool:) &&
            [button.accessibilityLabel isEqual:ShadeText(name, @"Editor")]) {
            [button performClick:nil];
            return;
        }
    }
    assert(false);
}

// Real button and shortcut, with the same nonactivating panel as a capture.
// No modal loop, no clipboard access, and no call to the system capture APIs.
static void checkTextPreview(CGImageRef image) {
    NSRect bounds = NSMakeRect(0,0,800,500);
    ShadePanel *panel = [[ShadePanel alloc] initWithContentRect:bounds
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    panel.releasedWhenClosed = NO;
    panel.level = NSScreenSaverWindowLevel;
    ShadeCanvas *canvas = [[ShadeCanvas alloc] initWithImage:image frame:bounds];
    panel.contentView = canvas;
    [panel makeFirstResponder:canvas];
    __block int exits = 0;
    canvas.onExit = ^{ ++exits; };
    drag(canvas, {100,100}, {650,400});
    auto sendKey = ^(NSString *key, NSUInteger code) {
        return [panel performKeyEquivalent:[NSEvent keyEventWithType:NSEventTypeKeyDown
            location:NSZeroPoint modifierFlags:(code == 53 ? 0 : NSEventModifierFlagCommand) timestamp:0
            windowNumber:panel.windowNumber context:nil characters:key charactersIgnoringModifiers:key
            isARepeat:NO keyCode:code]];
    };
    NSButton *extract = tool(canvas, @selector(extractText:));
    auto card = ^NSView *{
        NSView *last = canvas.subviews.lastObject;
        return [last isKindOfClass:NSButton.class] ? nil : last;
    };
    auto back = ^{
        assert(sendKey(@"\033",53));
        assert(!card() && !exits);
    };
    assert(extract.enabled && !card());
    [extract performClick:nil];
    assert(card() && card().window == panel && !NSApp.modalWindow);
    assert([[card() valueForKey:@"chosenText"] length] == 0);
    snap::Result result = {{{400,300,300,80}}, 1.0};
    result.runs = {{{210,240,100,32},"可复制"}, {{380,310,72,24},"hidden"},
                   {{10,10,10,10},"outside"}, {{740,560,120,40},"line 2"}};
    [canvas finish:&result];
    assert([[card() valueForKey:@"chosenText"] isEqual:@"可复制\nline 2"]);
    NSTextView *body = [card() valueForKey:@"body"];
    assert(body.selectable && !body.editable && body.window == panel);
    body.selectedRange = NSMakeRange(0,3);
    assert([[card() valueForKey:@"chosenText"] isEqual:@"可复制"]);
    assert(![canvas redactedPNG] && !NSApp.modalWindow);
    back();
    assert(panel.firstResponder == canvas && [canvas redactedPNG]);
    assert(sendKey(@"t",17));
    assert([[card() valueForKey:@"chosenText"] isEqual:@"可复制\nline 2"]);
    assert(sendKey(@"a",0));
    assert(NSEqualRects(canvas.region,NSMakeRect(100,100,550,300)));
    [tool(card(), @selector(closeTextPreview:)) performClick:nil];
    assert(!card() && !exits);
    snap::Result empty{};
    [canvas finish:&empty];
    [extract performClick:nil];
    assert(card() && ![card() valueForKey:@"body"]);
    back();
    [canvas finish:nullptr];
    assert(sendKey(@"t",17) && card() && ![card() valueForKey:@"body"]);
    back();
    [canvas keyDown:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:NSEventModifierFlagCommand timestamp:0 windowNumber:panel.windowNumber
        context:nil characters:@"t" charactersIgnoringModifiers:@"t" isARepeat:NO keyCode:17]];
    assert(card() && !NSApp.modalWindow);
    back();
    [panel close];
}

static void checkToolNames(ShadePanel *panel, CGImageRef image) {
    ShadeCanvas *canvas = [[ShadeCanvas alloc] initWithImage:image frame:NSMakeRect(0,0,800,500)];
    panel.contentView = canvas;
    drag(canvas, {100,100}, {650,350});
    auto before = preview(canvas);
    auto move = ^(NSPoint p) { [canvas mouseMoved:event(canvas,p,NSEventTypeMouseMoved)]; };
    int count = 0;
    for (NSButton *button in canvas.subviews) {
        if (![button isKindOfClass:NSButton.class]) continue;
        @autoreleasepool {
            ++count;
            auto frame = button.frame;
            move({NSMidX(frame), NSMidY(frame)});
            auto hover = preview(canvas);
            int x = int(2*NSMidX(frame)), y = int(2*(NSMaxY(frame)+25));
            assert(rgb(hover,x,y) != rgb(before,x,y));
            move({160,200});
            assert(rgb(preview(canvas),x,y) == rgb(before,x,y));
            assert(NSEqualRects(frame,button.frame));
        }
    }
    assert(count == 15);
    assert(!tool(canvas,@selector(record:)).enabled);
    snap::Result empty{};
    [canvas finish:&empty];
    assert(tool(canvas,@selector(record:)).enabled);
    assert(tool(canvas,@selector(extractText:)).enabled);
    assert(!tool(canvas,@selector(undo:)).enabled);
    // With a full-screen crop the caption must flip above the strip.
    [canvas selectAll:nil];
    NSRect scroll = tool(canvas,@selector(scrollCapture:)).frame;
    before = preview(canvas);
    move({NSMidX(scroll),NSMidY(scroll)});
    int x = int(2*NSMidX(scroll)), y = int(2*(NSMinY(scroll)-21));
    assert(rgb(preview(canvas),x,y) != rgb(before,x,y));
    [canvas mouseExited:[NSEvent enterExitEventWithType:NSEventTypeMouseExited
        location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:panel.windowNumber
        context:nil eventNumber:0 trackingNumber:0 userData:nullptr]];
    assert(rgb(preview(canvas),x,y) == rgb(before,x,y));
}

// Feed synthetic viewports to the same callback used by ScreenCaptureKit.
// A suspended or late callback must never discard or extend a paused strip.
@interface ShadeRecorder (Test)
- (void)beginSampling;
- (void)start:(id)sender;
- (void)cancel:(id)sender;
- (void)captured:(CGImageRef)image time:(double)elapsed;
- (void)exportTo:(NSURL *)target gif:(BOOL)gif;
@end

// Substitute only the screen source, permission check and window visibility.
// Exercise the production timer, worker, stop, preview and export callbacks.
@interface TestRecorder : ShadeRecorder
@property(nonatomic) BOOL granted;
@property(nonatomic) CGImageRef image;
@property(nonatomic) int requests;
@property(nonatomic, strong) NSPanel *controls;
@end
@implementation TestRecorder
- (BOOL)hasDirectAccess { return self.granted; }
- (void)present:(NSPanel *)window { self.controls = window; }
- (void)prepareDisplay:(int)retries { [self beginSampling]; }
- (void)requestFrameAt:(double)elapsed {
    ++_requests;
    [self captured:self.image time:elapsed];
}
@end

static void checkRecording(ShadePanel *panel, CGImageRef image) {
    auto queue = dispatch_queue_create("test.recording",DISPATCH_QUEUE_SERIAL);
    for (int scenario=0; scenario<4; ++scenario) @autoreleasepool {
        auto recorder = [TestRecorder new];
        recorder.image = image;
        recorder.granted = scenario > 0;
        __block int callbacks = 0;
        [recorder begin:panel crop:CGRectMake(0,0,1600,1000) source:image radius:0
              automatic:{} manual:{{32,32,80,40}} queue:queue
             completion:^(BOOL saved, NSString *error) {
                 ++callbacks;
                 assert((error.length > 0) == (scenario==0));
                 assert(saved == (scenario==3));
             }];
        assert(!recorder.requests);
        if (!scenario) { assert(callbacks==1); continue; }
        assert(recorder.controls && !recorder.controls.visible);
        if (scenario==1) {
            [recorder cancel:nil];
            assert(!recorder.requests && callbacks==1);
            continue;
        }
        [recorder start:nil];
        assert(recorder.requests==1);
        [recorder finishCapture]; // stop before the worker completes
        auto wait = ^(BOOL (^ready)(void)) {
            for (int n=0; n<500 && !ready(); ++n)
                [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
            assert(ready());
        };
        wait(^BOOL{
            for (NSView *v in recorder.controls.contentView.subviews)
                if ([v isKindOfClass:NSImageView.class] && ((NSImageView *)v).image) return YES;
            return NO;
        });
        assert(callbacks==0 && recorder.requests==1 && !recorder.controls.visible);
        NSSegmentedControl *sizes = nil;
        for (NSView *v in recorder.controls.contentView.subviews)
            if ([v isKindOfClass:NSSegmentedControl.class]) sizes = (NSSegmentedControl *)v;
        assert(sizes && sizes.segmentCount==3 && sizes.selectedSegment==1);
        assert([[sizes labelForSegment:1] isEqual:@"1440"] && sizes.accessibilityLabel.length);
        if (scenario==2) [recorder cancel:nil];
        else {
            NSURL *dest = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:
                [NSUUID.UUID.UUIDString stringByAppendingString:@".gif"]]];
            sizes.selectedSegment = 0;
            [recorder exportTo:dest gif:YES];
            wait(^BOOL{ return callbacks==1; });
            auto data = [NSData dataWithContentsOfURL:dest];
            assert(data.length>6 && !memcmp(data.bytes,"GIF89a",6));
            auto header = static_cast<const uint8_t *>(data.bytes);
            assert(data.length>=10 && header[6]+256*header[7]==960 && header[8]+256*header[9]==600);
            assert([NSFileManager.defaultManager removeItemAtURL:dest error:nil]);
        }
        [recorder invalidate];
        assert(callbacks==1);
    }
    puts("Recording controls: permission, cancel, stop in-flight, preview, GIF save passed");
}

@interface ShadeScroll (Test)
- (BOOL)seed:(CGImageRef)image crop:(CGRect)crop;
- (void)accept:(CGImageRef)image finalSample:(BOOL)finalSample;
- (void)sample;
- (void)finish:(id)sender;
@end

static void checkInterruptedScroll() {
    constexpr int w = 216, h = 240, step = 68;
    auto space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    auto ctx = CGBitmapContextCreate(nullptr,w,h+2*step,8,w*4,space,
        kCGBitmapByteOrder32Little | uint32_t(kCGImageAlphaNoneSkipFirst));
    CGColorSpaceRelease(space);
    for (int y=0; y<h+2*step; ++y) {
        CGContextSetRGBFillColor(ctx,(y*13%227)/255.,.25,.4,1);
        CGContextFillRect(ctx,CGRectMake(0,y,w,1));
        CGContextSetRGBFillColor(ctx,.8,.9,.3,1);
        CGContextFillRect(ctx,CGRectMake(18+y*17%130,y,52,1));
    }
    auto page = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    auto first = CGRectMake(0,0,w,h);
    auto second = CGImageCreateWithImageInRect(page,CGRectMake(0,step,w,h));
    auto third = CGImageCreateWithImageInRect(page,CGRectMake(0,2*step,w,h));
    enum class Scenario { startup, recovered, interrupted, timeout, resized };
    for (auto scenario : {Scenario::startup, Scenario::recovered, Scenario::interrupted,
                          Scenario::timeout, Scenario::resized}) {
        auto session = [ShadeScroll new];
        auto done = [NSButton new];
        done.enabled = NO;
        auto status = [NSTextField labelWithString:@""];
        auto timer = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(NSTimer *) {}];
        __block int completed = 0;
        __block CGImageRef retained = nullptr;
        auto callback = ^(CGImageRef image, NSString *error) {
            ++completed;
            if (scenario == Scenario::startup) assert(!image && error);
            else {
                size_t added = scenario == Scenario::recovered ? 2*step : step;
                assert(!error && image && CGImageGetHeight(image) == h+added);
                retained = CGImageRetain(image);
            }
        };
        assert([session seed:page crop:first]);
        [session setValue:timer forKey:@"timer"];
        [session setValue:done forKey:@"done"];
        [session setValue:status forKey:@"status"];
        [session setValue:[callback copy] forKey:@"completion"];
        if (scenario != Scenario::startup) {
            [session accept:second finalSample:NO];
            assert(done.enabled && !completed);
        }
        if (scenario == Scenario::timeout) {
            [session setValue:@YES forKey:@"waiting"];
            [session setValue:@(NSProcessInfo.processInfo.systemUptime-5) forKey:@"requestTime"];
            [session sample];
        } else if (scenario == Scenario::resized) {
            [session accept:page finalSample:NO];
        } else {
            for (int n=0; n<2; ++n) [session accept:nullptr finalSample:NO];
            assert(!completed && timer.isValid);
            if (scenario == Scenario::recovered) {
                [session accept:third finalSample:YES];
                assert(completed == 1 && retained);
                CGImageRelease(retained);
                continue;
            }
            [session accept:nullptr finalSample:YES];
        }
        assert(!timer.isValid);
        if (scenario != Scenario::startup) {
            assert(!completed && done.enabled);
            assert([status.stringValue isEqual:ShadeText(@"scroll.interrupted",@"Editor")]);
            [session accept:third finalSample:YES];
            assert(!completed);
            [session finish:nil];
            // PNG export/recognition can outlive the scroll session.
            assert(retained);
            auto data = CGDataProviderCopyData(CGImageGetDataProvider(retained));
            assert(data && CFDataGetLength(data) == w*4*(h+step));
            auto original = CGDataProviderCopyData(CGImageGetDataProvider(page));
            // Both images use BGRX. Only the three color bytes are defined.
            for (int i=0; i<w*(h+step); ++i)
                assert(!memcmp(CFDataGetBytePtr(data)+4*i,CFDataGetBytePtr(original)+4*i,3));
            CFRelease(original);
            CFRelease(data);
            CGImageRelease(retained);
        }
        assert(completed == 1);
    }
    CGImageRelease(second);
    CGImageRelease(third);
    CGImageRelease(page);
}

static void checkLongReview(ShadePanel *panel, CGImageRef image) {
    ShadeCanvas *original = [[ShadeCanvas alloc] initWithImage:image frame:NSMakeRect(0,0,800,500)];
    panel.contentView = original;
    drag(original, {100,100}, {650,400});
    // Failed starts must stay visible above the toolbar even if recognition
    // finishes immediately afterwards. Keep the same crop available to retry.
    auto button = tool(original,@selector(scrollCapture:));
    int x = int(2*NSMidX(button.frame)), y = int(2*(NSMaxY(button.frame)+24));
    auto initial = rgb(preview(original),x,y);
    [original endScroll:nullptr error:ShadeText(@"scroll.permission",@"Editor")];
    assert(rgb(preview(original),x,y) != initial);
    [original finish:nullptr];
    assert(rgb(preview(original),x,y) != initial);
    assert(button.enabled);
    assert(NSEqualRects(original.region,NSMakeRect(100,100,550,300)));
    [original endScroll:nullptr error:nil];
    assert(panel.contentView == original);
    auto space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(nullptr,321,4097,8,0,space,kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(space);
    CGContextSetRGBFillColor(ctx,0,0,1,1);
    CGContextFillRect(ctx,CGRectMake(0,0,321,4097));
    auto longPage = CGBitmapContextCreateImage(ctx);
    [original endScroll:longPage error:nil];
    CGImageRelease(longPage);
    CGContextRelease(ctx);
    ShadeCanvas *editor = (ShadeCanvas *)panel.contentView;
    assert(editor != original && !tool(editor,@selector(scrollCapture:)).enabled);
    assert(!tool(editor,@selector(record:)).enabled);
    auto deadline = [NSDate dateWithTimeIntervalSinceNow:3];
    while (![editor selectedText] && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
    assert(tool(editor,@selector(extractText:)).enabled);
    assert([[editor selectedText] isEqual:@"visible\nvisible\nvisible"]);
    // This canvas is scaled down and centered with fractional margins.
    // Converting an aligned selection twice must not add adjacent pixels.
    for (int i=1; i<150; ++i) {
        CGRect crop = CGRectMake(i,i*21,140,181);
        assert(CGRectEqualToRect([editor pixels:[editor points:crop]],crop));
    }
    CGRect partial = CGRectMake(20.25,23.75,130.5,80.5);
    assert(CGRectEqualToRect([editor pixels:[editor points:partial]],CGRectIntegral(partial)));
    auto png = output(editor,321,4097);
    assert(rgb(png,50,20) != 0x0000ff);
    assert(rgb(png,50,4096) == 0x0000ff);
}

static void checkAnnotations(ShadePanel *panel, CGImageRef image) {
    ShadeCanvas *canvas = [[ShadeCanvas alloc] initWithImage:image frame:NSMakeRect(0,0,800,500)];
    panel.contentView = canvas;
    drag(canvas, {100,100}, {650,400});
    chooseTool(canvas, @"tool.rect");
    drag(canvas, {500,350}, {400,300});
    assert(![canvas redactedPNG]); // still scanning
    assert(tool(canvas, @selector(extractText:)).enabled);
    assert(![canvas selectedText]);
    snap::Result result = {{{400,300,300,80}}, 1.0};
    result.runs = {{{210,240,100,32},"visible"}, {{350,310,110,32},"partly covered"},
                   {{0,0,65,20},"off crop"}, {{740,560,120,40},"second line"}};
    [canvas finish:&result];
    assert(tool(canvas, @selector(extractText:)).enabled);
    assert([[canvas selectedText] isEqual:@"visible\nsecond line"]);
    auto red = [](uint32_t color) {
        return (color >> 16) > 220 && (color & 255) > 40 && (color & 255) < 130;
    };
    assert(red(rgb(preview(canvas), 900, 600)));
    assert(red(rgb(output(canvas), 700, 400)));
    assert(rgb(output(canvas), 700, 440) == 0x0000ff);
    chooseTool(canvas, @"tool.ellipse");
    drag(canvas, {250,300}, {350,350});
    assert(red(rgb(output(canvas), 400, 400)));
    chooseTool(canvas, @"tool.arrow");
    drag(canvas, {500,280}, {400,280});
    assert(red(rgb(output(canvas), 650, 360)));
    chooseTool(canvas, @"tool.pen");
    [canvas mouseDown:event(canvas, {180,320}, NSEventTypeLeftMouseDown)];
    [canvas mouseDragged:event(canvas, {200,350}, NSEventTypeLeftMouseDragged)];
    [canvas mouseUp:event(canvas, {220,320}, NSEventTypeLeftMouseUp)];
    assert(red(rgb(output(canvas), 200, 500)));
    chooseTool(canvas, @"tool.text");
    click(canvas, {420,200});
    NSTextField *field = nil;
    for (NSView *view in canvas.subviews)
        if ([view isKindOfClass:NSTextField.class]) field = (NSTextField *)view;
    assert(field);
    field.stringValue = @"标注 R";
    [canvas finishText:YES];
    auto marked = output(canvas);
    auto shown = preview(canvas);
    int written = 0;
    for (int y = 200; y < 260; ++y) for (int x = 640; x < 810; ++x) {
        if (!red(rgb(marked,x,y))) continue;
        ++written;
        assert(red(rgb(shown,x+200,y+200)));
    }
    assert(written > 100);
    // Exercise panel lifetime without displaying or copying any real screen data.
    NSImage *imageOnly = [[NSImage alloc] initWithData:[canvas redactedPNG]];
    NSRect frame = NSMakeRect(-800, 42, 550, 300);
    NSPanel *pin = [ShadePin panelWithImage:imageOnly inRect:frame help:@"Pin"];
    NSPanel *other = [ShadePin panelWithImage:imageOnly inRect:frame help:@"Pin"];
    assert(pin && other && pin != other && pin.level == NSFloatingWindowLevel);
    assert(!pin.hidesOnDeactivate && NSEqualSizes(pin.frame.size, frame.size));
    assert(((NSImageView *)pin.contentView).image == imageOnly);
    [pin close];
    assert(other.contentView && !pin.isVisible);
    [other close];
    [canvas undo:nil];
    assert(rgb(output(canvas), 200, 500) != 0x0000ff);
    for (int i = 0; i < 4; ++i) [canvas undo:nil];
    assert(!tool(canvas, @selector(undo:)).enabled);
    assert(rgb(output(canvas), 700, 400) == 0x0000ff);
    checkSticker(output(canvas), nil, {200,100,300,80});
    chooseTool(canvas, @"tool.mask");
    drag(canvas, {103+12,112}, {166,139});
    assert([[canvas selectedText] isEqual:@"second line"]);
    [canvas undo:nil];
    assert([[canvas selectedText] isEqual:@"visible\nsecond line"]);
    [canvas finish:nullptr];
    assert(!tool(canvas, @selector(pin:)).enabled);
    assert(![canvas selectedText]);
    assert(tool(canvas, @selector(extractText:)).enabled);
}

static void checkAutomaticMask(ShadeCanvas *canvas) {
    const snap::Rect original{200, 100, 300, 80};
    // An unselected mask can be moved or resized in one drag.
    drag(canvas, {270, 170}, {280, 175});
    checkSticker(output(canvas), nil, {220, 110, 300, 80});
    [canvas undo:nil];
    drag(canvas, {350, 170}, {365, 170});
    checkSticker(output(canvas), nil, {200, 100, 330, 80});
    [canvas undo:nil];

    NSPoint point = {240, 160};
    click(canvas, point);
    drag(canvas, point, {242,161});
    checkSticker(output(canvas), nil, original);
    click(canvas, point, true);
    // Inspect the editor too. The old dashed border only existed in the
    // preview, so checking the exported PNG alone would miss a regression.
    auto cleared = preview(canvas);
    for (NSInteger y = 291; y < 389; ++y)
        for (NSInteger x = 391; x < 709; ++x)
            assert(rgb(cleared, x, y) == 0xff0000);
    click(canvas, point);
    click(canvas, point, true);
    assert(rgb(output(canvas), 280, 120) == 0xff0000);
    drag(canvas, point, {300,180});
    checkSticker(output(canvas), nil, {280,120,120,40});
    [canvas undo:nil]; // undo the replacement
    assert(rgb(output(canvas), 280, 120) == 0xff0000);
    [tool(canvas, @selector(undo:)) performClick:nil]; // restore the original
    checkSticker(output(canvas), nil, original);
    assert(!tool(canvas, @selector(undo:)).enabled);

    // Remove only the uppermost mask in an overlap. Undo must restore its
    // original stacking order so removing it again exposes the same mask.
    drag(canvas, {375, 140}, {260, 180});
    NSPoint overlap = {300, 160};
    click(canvas, overlap, true);
    checkSticker(output(canvas), nil, original);
    [canvas undo:nil];
    checkSticker(output(canvas), nil, {320,80,230,80});
    click(canvas, overlap, true);
    checkSticker(output(canvas), nil, original);
    [canvas undo:nil];
    [canvas undo:nil];
    checkSticker(output(canvas), nil, original);
    assert(!tool(canvas, @selector(undo:)).enabled);
}

static void checkCrop(ShadeCanvas *canvas) {
    // Physical pixels are twice the AppKit coordinates. Both masks must
    // stay anchored to the source image while any edge or corner moves.
    struct Case { NSPoint start, end; int x, y, w, h; };
    const Case cases[] = {
        {{100,215}, {120,215}, 120,100,530,300}, // cropped automatic mask touches this edge
        {{650,250}, {630,250}, 100,100,530,300},
        {{375,100}, {375,120}, 100,120,550,280},
        {{375,400}, {375,380}, 100,100,550,280},
        {{100,100}, {120,120}, 120,120,530,280},
        {{650,100}, {630,120}, 100,120,530,280},
        {{650,400}, {630,380}, 100,100,530,280},
        {{100,400}, {120,380}, 120,100,530,280},
        {{155, 81}, {215,121}, 160,140,550,300}, // move using the size badge
        {{100,215}, { 60,215},  60,100,590,300}, // reveal the previously clipped part
    };
    for (auto c : cases) @autoreleasepool {
        drag(canvas, c.start, c.end);
        auto image = output(canvas, 2*c.w, 2*c.h);
        checkSticker(image, nil, {400-2*c.x, 300-2*c.y, 300, 80});
        checkSticker(image, nil, {1000-2*c.x, 600-2*c.y, 60, 60});
        if (c.x <= 120) checkSticker(image, nil, {0, 390-2*c.y, 300-2*c.x, 80});
        [canvas undo:nil];
        checkSticker(output(canvas), nil, {0, 190, 100, 80});
    }

    // An outward drag on an already-clipped mask must keep its hidden part.
    drag(canvas, {108,215}, {80,215});
    drag(canvas, {100,215}, {60,215});
    checkSticker(output(canvas, 1180, 600), nil, {0, 190, 180, 80});
    [canvas undo:nil];

    // The live crop clips the first automatic mask and hides the manual one.
    [canvas mouseDown:event(canvas, {650, 250}, NSEventTypeLeftMouseDown)];
    [canvas mouseDragged:event(canvas, {320, 250}, NSEventTypeLeftMouseDragged)];
    assert(![canvas redactedPNG]);
    checkSticker(preview(canvas), nil, {400, 300, 240, 80}, 12);
    [canvas mouseUp:event(canvas, {320, 250}, NSEventTypeLeftMouseUp)];
    checkSticker(output(canvas, 440, 600), nil, {200, 100, 240, 80});
    drag(canvas, {320, 170}, {650, 170}); // same edge now overlaps the automatic mask
    checkSticker(output(canvas), nil, {200, 100, 300, 80});
    checkSticker(output(canvas), nil, {800, 400, 60, 60});
    [canvas undo:nil];
    [canvas undo:nil];
}

static void checkMenuBarSelection(ShadePanel *panel, CGImageRef image) {
    ShadeCanvas *canvas = [[ShadeCanvas alloc] initWithImage:image frame:NSMakeRect(0,0,800,500)];
    panel.contentView = canvas;
    NSRect bar = NSMakeRect(0,0,800,22);
    NSRect full = canvas.bounds;
    [canvas setWindowTargets:@[[NSValue valueWithRect:bar], [NSValue valueWithRect:full]]
              initialPointer:{0,0}];
    assert(NSEqualRects(canvas.region,bar));
    [canvas mouseMoved:event(canvas,{799,21},NSEventTypeMouseMoved)];
    assert(NSEqualRects(canvas.region,bar));
    [canvas mouseMoved:event(canvas,{799,22},NSEventTypeMouseMoved)];
    assert(NSEqualRects(canvas.region,full));
    click(canvas,{731,12});
    assert(NSEqualRects(canvas.region,bar));
    snap::Result empty{};
    [canvas finish:&empty];
    output(canvas,1600,44);
    [canvas reselect:nil];
    drag(canvas,{40,2},{180,19});
    output(canvas,280,34);
}

// A system alert can include a transparent hit area around the visible
// surface. Simulate the composited desktop, not an image with alpha.
static void checkDialogSelection(ShadePanel *panel, CGImageRef image) {
    NSRect bounds = NSMakeRect(0,0,CGImageGetWidth(image)/2.,CGImageGetHeight(image)/2.);
    ShadeCanvas *canvas = [[ShadeCanvas alloc] initWithImage:image frame:bounds];
    panel.contentView = canvas;
    NSRect box = NSMakeRect(75,75,260,384);
    NSPoint middle = {205,267};
    [canvas setWindowTargets:@[[NSValue valueWithRect:bounds]] initialPointer:middle];
    assert(NSEqualRects(canvas.region,box));
    [canvas mouseMoved:event(canvas,{76,76},NSEventTypeMouseMoved)];
    assert(NSIsEmptyRect(canvas.region));
    [canvas mouseMoved:event(canvas,{50,200},NSEventTypeMouseMoved)];
    assert(NSIsEmptyRect(canvas.region));
    click(canvas,middle);
    snap::Result result{};
    result.runs = {{{150,150,12,12},"outside"}, {{310,500,32,18},"inside"}};
    [canvas finish:&result];
    assert([canvas.selectedText isEqualToString:@"inside"]);
    auto checkCorners = [&] {
        auto imageRep = output(canvas,520,768);
        assert(imageRep.hasAlpha);
        for (int x : {0,10,509,519}) {
            for (int y : {0,10,757,767}) {
                NSUInteger components[4] = {};
                [imageRep getPixel:components atX:x y:y];
                assert(!components[3]);
            }
        }
        rgb(imageRep,260,384);
        rgb(imageRep,260,0);
        rgb(imageRep,0,384);
    };
    checkCorners();
    drag(canvas,{335,459},{348,469});
    rgb(output(canvas,546,788),0,0);
    [canvas undo:nil];
    checkCorners();
    [canvas reselect:nil];
    [canvas setWindowTargets:@[[NSValue valueWithRect:box]] initialPointer:middle];
    click(canvas,middle);
    checkCorners();
    [canvas reselect:nil];
    drag(canvas,{75,75},{335,459});
    rgb(output(canvas,520,768),0,0);
    assert([canvas.selectedText containsString:@"outside"]);
}

// Test visible geometry independently of the hover/click pipeline.
static int shapeCases() {
    auto space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    int failures = 0;
    for (int scale : {1,2}) {
        CGRect frame = CGRectMake(19*scale,33*scale,420*scale,360*scale);
        int w = 510*scale, h = 460*scale;
        auto ctx = CGBitmapContextCreate(nullptr,w,h,8,0,space,kCGImageAlphaNoneSkipLast);
        CGContextTranslateCTM(ctx,0,h);
        CGContextScaleCTM(ctx,scale,-scale);
        auto panel = [&](CGRect rect, int radius, double gray) {
            CGContextSetGrayFillColor(ctx,gray,1);
            auto path = CGPathCreateWithRoundedRect(rect,radius,radius,nullptr);
            CGContextAddPath(ctx,path);
            CGContextFillPath(ctx);
            CGPathRelease(path);
        };
        auto check = [&](const char *name,int mx,int my,int radius,double bg,double face,bool crop,
                         bool outer = false, bool occluded = false) {
            CGContextSetGrayFillColor(ctx,bg,1);
            CGContextFillRect(ctx,CGRectMake(0,0,510,460));
            if (outer) {
                panel(CGRectMake(19,33,420,360),0,.8);
                panel(CGRectMake(20,34,418,358),0,bg);
            }
            auto bounds = CGRectMake(19+mx,33+my,420-2*mx,360-2*my);
            panel(bounds,radius,face);
            if (mx == 0 && my == 0 && radius) {
                // Interior highlight strips are part of the tight window.
                CGContextSetGrayFillColor(ctx,.85,1);
                CGContextFillRect(ctx,CGRectMake(99,33,260,1));
                CGContextFillRect(ctx,CGRectMake(99,392,260,1));
            }
            if (occluded) {
                CGContextSetGrayFillColor(ctx,bg,1);
                CGContextFillRect(ctx,CGRectMake(19+mx,33+my,80,80));
            }
            auto image = CGBitmapContextCreateImage(ctx);
            auto shape = shade::windowShape(image,frame,scale);
            CGImageRelease(image);
            CGRect expected = crop ? CGRectInset(frame,mx*scale,my*scale) : frame;
            bool ok = CGRectEqualToRect(shape.bounds,expected) &&
                      (crop ? std::abs(shape.radius/scale-radius) <= 5 && shape.radius > 0 : !shape.radius);
            if (!ok) {
                ++failures;
                printf("%s %dx got offset %.1f/%.1f radius %.1f\n",name,scale,
                       (shape.bounds.origin.x-frame.origin.x)/scale,
                       (shape.bounds.origin.y-frame.origin.y)/scale,shape.radius/scale);
            }
        };
        check("light",28,28,22,.2,.95,true);
        check("dark",75,75,26,.03,.25,true);
        check("tight",0,0,14,.85,.3,true);
        check("asymmetric",43,57,18,.1,.9,true);
        check("thin",17,18,12,.8,.2,true);
        check("small radius",8,8,7,.25,.85,true);
        check("square",40,40,0,.8,.15,false);
        check("flat",40,40,20,.4,.4,false);
        check("framed card",20,20,16,.15,.9,false,true);
        check("partly hidden",25,25,18,.2,.8,false,false,true);
        CGContextRelease(ctx);
    }
    CGColorSpaceRelease(space);
    return failures;
}

static void checkRoundedAlert(ShadePanel *panel) {
    auto space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    auto ctx = CGBitmapContextCreate(nullptr,820,1068,8,0,space,kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(space);
    CGContextSetRGBFillColor(ctx,1,0,0,1);
    CGContextFillRect(ctx,CGRectMake(0,0,820,1068));
    CGContextSetRGBFillColor(ctx,.25,.25,.25,1);
    CGContextFillRect(ctx,CGRectMake(150,150,520,768));
    auto square = CGBitmapContextCreateImage(ctx);
    NSRect target = NSMakeRect(0,0,410,534);
    auto canvas = [[ShadeCanvas alloc] initWithImage:square frame:target];
    panel.contentView = canvas;
    [canvas setWindowTargets:@[[NSValue valueWithRect:target]] initialPointer:{200,200}];
    assert(NSEqualRects(canvas.region,target));
    CGImageRelease(square);
    CGContextSetRGBFillColor(ctx,1,0,0,1);
    CGContextFillRect(ctx,CGRectMake(0,0,820,1068));
    CGContextSetRGBFillColor(ctx,.25,.25,.25,1);
    auto path = CGPathCreateWithRoundedRect(CGRectMake(150,150,520,768),52,52,nullptr);
    CGContextAddPath(ctx,path);
    CGContextFillPath(ctx);
    CGPathRelease(path);
    auto image = CGBitmapContextCreateImage(ctx);
    checkDialogSelection(panel,image);
    // The same frame at 1x, with a smaller margin supplied by Quartz.
    auto scaled = CGBitmapContextCreate(nullptr,410,534,8,0,CGBitmapContextGetColorSpace(ctx),
                                        kCGImageAlphaNoneSkipLast);
    CGContextDrawImage(scaled,CGRectMake(0,0,410,534),image);
    auto small = CGBitmapContextCreateImage(scaled);
    canvas = [[ShadeCanvas alloc] initWithImage:small frame:target];
    panel.contentView = canvas;
    [canvas setWindowTargets:@[[NSValue valueWithRect:NSMakeRect(55,55,300,424)]] initialPointer:{200,200}];
    assert(NSEqualRects(canvas.region,NSMakeRect(75,75,260,384)));
    CGImageRelease(small);
    CGContextRelease(scaled);
    CGImageRelease(image);
    CGContextRelease(ctx);
}

static void checkWindowSelection(ShadePanel *panel, CGImageRef image) {
    ShadeCanvas *canvas = [[ShadeCanvas alloc] initWithImage:image frame:NSMakeRect(0,0,800,500)];
    panel.contentView = canvas;
    NSRect front = NSMakeRect(160, 100, 320, 240), back = NSMakeRect(40, 45, 610, 370);
    [canvas setWindowTargets:@[[NSValue valueWithRect:front], [NSValue valueWithRect:back]]
              initialPointer:{200, 200}];
    // Even before a mouse-move or the first OCR result the front window
    // should light up. Hovering alone must never enable export.
    assert(NSEqualRects(canvas.region, front));
    assert(![canvas redactedPNG]);
    auto move = ^(NSPoint p) { [canvas mouseMoved:event(canvas, p, NSEventTypeMouseMoved)]; };
    move({90, 180});
    assert(NSEqualRects(canvas.region, back));
    move({160, 100}); // Top and left edges are inclusive in a flipped canvas.
    assert(NSEqualRects(canvas.region, front));
    move({400, 340});
    assert(NSEqualRects(canvas.region, back));
    move({240, 210});
    assert(NSEqualRects(canvas.region, front));
    [canvas mouseExited:[NSEvent enterExitEventWithType:NSEventTypeMouseExited
        location:NSMakePoint(801,220) modifierFlags:0 timestamp:0 windowNumber:panel.windowNumber
        context:nil eventNumber:0 trackingNumber:0 userData:nullptr]];
    assert(NSIsEmptyRect(canvas.region));

    // A click with slight jitter across a boundary still chooses the window
    // pressed. OCR may finish after the click.
    drag(canvas, {479, 210}, {481, 211});
    assert(NSEqualRects(canvas.region, front));
    assert(![canvas redactedPNG]);
    snap::Result result = {{{400, 300, 100, 80}}, 1.0};
    [canvas finish:&result];
    checkSticker(output(canvas, 640, 480), nil, {80, 100, 100, 80});
    move({80, 110});
    assert(NSEqualRects(canvas.region, front));
    drag(canvas, {480, 340}, {510, 360});
    output(canvas, 700, 520);
    [canvas undo:nil];
    drag(canvas, {300, 220}, {410, 250});
    checkSticker(output(canvas, 640, 480), nil, {280, 240, 220, 60});
    click(canvas, {340, 235}, true);
    assert(rgb(output(canvas, 640, 480), 360, 270) == 0xff0000);

    [canvas reselect:nil];
    move({260, 240});
    assert(![canvas redactedPNG] && NSEqualRects(canvas.region, front));
    checkSticker(preview(canvas), nil, {400, 300, 100, 80});
    [canvas selectAll:nil];
    output(canvas, 1600, 1000);
    [canvas reselect:nil];
    click(canvas, {705, 230});
    assert(![canvas redactedPNG] && NSIsEmptyRect(canvas.region));
    click(canvas, {85, 200});
    output(canvas, 1220, 740);

    [canvas reselect:nil];
    drag(canvas, {410, 310}, {88, 120}); // across two windows, in reverse
    output(canvas, 644, 380);
    [canvas reselect:nil];
    drag(canvas, {300, 220}, {304, 224});
    output(canvas, 8, 8);
    [canvas reselect:nil];
    [canvas mouseDown:event(canvas, {300, 220}, NSEventTypeLeftMouseDown)];
    [canvas mouseDragged:event(canvas, {610, 220}, NSEventTypeLeftMouseDragged)];
    [canvas mouseUp:event(canvas, {300, 220}, NSEventTypeLeftMouseUp)];
    assert(![canvas redactedPNG]); // A reversed drag is not a click.
    [canvas mouseDown:event(canvas, {320, 215}, NSEventTypeLeftMouseDown)];
    [canvas mouseUp:event(canvas, {345, 235}, NSEventTypeLeftMouseUp)];
    output(canvas, 50, 40); // Coalesced drag, only down and up delivered.
    [canvas reselect:nil];
    [canvas setWindowTargets:@[] initialPointer:{290, 175}];
    click(canvas, {290, 175});
    assert(![canvas redactedPNG]);
    drag(canvas, {110, 85}, {400, 275});
    output(canvas, 580, 380);
    puts("Window hover, click, drag, reselect and masked export passed");
}

static void checkAdjustments(ShadeCanvas *canvas) {
    NSButton *undo = tool(canvas, @selector(undo:));
    assert(undo.enabled && !undo.hidden);
    assert(NSMinY(undo.frame) > 400);
    click(canvas, {515, 315});
    checkSticker(output(canvas), nil, {800, 400, 60, 60});
    [canvas mouseDown:event(canvas, {530, 315}, NSEventTypeLeftMouseDown)];
    [canvas mouseDragged:event(canvas, {590, 315}, NSEventTypeLeftMouseDragged)];
    assert(![canvas redactedPNG]);
    assert(rgb(preview(canvas), 1140, 630) != 0x0000ff);
    [canvas mouseUp:event(canvas, {590, 315}, NSEventTypeLeftMouseUp)];
    checkSticker(output(canvas), nil, {800, 400, 180, 60});
    drag(canvas, {545, 315}, {525, 285});
    checkSticker(output(canvas), nil, {760, 340, 180, 60});
    drag(canvas, {570, 300}, {740, 440});
    checkSticker(output(canvas), nil, {760, 340, 340, 260});
    drag(canvas, {650, 400}, {570, 300}); // Outer corner has priority over the mask.
    checkSticker(output(canvas, 940, 400), nil, {760, 340, 180, 60});
    [undo performClick:nil];
    checkSticker(output(canvas), nil, {760, 340, 340, 260});
    drag(canvas, {642, 392}, {562, 292}); // The inset mask grip remains usable.
    checkSticker(output(canvas), nil, {760, 340, 180, 60});
    [undo performClick:nil];
    checkSticker(output(canvas), nil, {760, 340, 340, 260});
    [undo performClick:nil];
    checkSticker(output(canvas), nil, {760, 340, 180, 60});
    [undo performClick:nil];
    checkSticker(output(canvas), nil, {800, 400, 180, 60});
    [undo performClick:nil];
    checkSticker(output(canvas), nil, {800, 400, 60, 60});
    [undo performClick:nil];
    assert(!undo.enabled);
    assert(rgb(output(canvas), 840, 440) == 0x0000ff);
    [canvas selectAll:nil];
    for (NSButton *button in canvas.subviews) assert(NSContainsRect(canvas.bounds, button.frame));
    drag(canvas, {0, 0}, {100, 100});
    checkSticker(output(canvas, 1400, 800), nil, {200, 100, 300, 80});
}

// Reproduce the size gallery through the editor and the PNG path used for
// copy/save. The fixture has two physical pixels per AppKit point.
static void exportPatterns(ShadePanel *panel, CGContextRef bitmap, NSString *path) {
    CGContextSetRGBFillColor(bitmap, .977, .977, .981, 1);
    CGContextFillRect(bitmap, CGRectMake(0, 0, 1600, 1000));
    CGImageRef image = CGBitmapContextCreateImage(bitmap);
    ShadeCanvas *canvas = [[ShadeCanvas alloc] initWithImage:image frame:NSMakeRect(0, 0, 800, 500)];
    CGImageRelease(image);
    panel.contentView = canvas;
    snap::Result empty{};
    [canvas finish:&empty];
    // Leave space above the gallery for the crop controls.
    drag(canvas, {0, 62}, {620, 497});
    const snap::Rect areas[] = {
        {40,35,312,312}, {406,35,646,312}, {1104,35,92,792},
        {40,402,241,145}, {337,402,303,145}, {698,402,352,145},
        {42,606,1010,129}, {40,801,262,26}, {356,794,348,35},
        {805,785,51,51}, {938,797,26,26}, {1000,802,15,15}
    };
    for (auto r : areas)
        drag(canvas, {r.x*.5, 62+r.y*.5}, {(r.x+r.w)*.5, 62+(r.y+r.h)*.5});
    NSData *data = [canvas redactedPNG];
    NSBitmapImageRep *result = [NSBitmapImageRep imageRepWithData:data];
    assert(result.pixelsWide == 1240 && result.pixelsHigh == 870);
    for (auto r : areas) checkSticker(result, nil, r);
    assert([data writeToFile:path atomically:YES]);
}

// Optional fixture for reviewing the full editor, including the actual buttons,
// on a generated form. Never reads a real window, address book or pasteboard.
static void exportEditor(ShadePanel *panel, CGContextRef bitmap, NSString *path) {
    CGContextSaveGState(bitmap);
    CGContextTranslateCTM(bitmap, 0, 1000);
    CGContextScaleCTM(bitmap, 2, -2);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:bitmap flipped:YES];
    [[NSColor colorWithSRGBRed:.89 green:.93 blue:.96 alpha:1] setFill];
    NSRectFill(NSMakeRect(0, 0, 800, 500));
    [NSColor.whiteColor setFill];
    NSRectFill(NSMakeRect(94, 76, 612, 294));
    NSColor *dark = [NSColor colorWithSRGBRed:.10 green:.14 blue:.2 alpha:1];
    NSColor *gray = [NSColor colorWithWhite:.40 alpha:1];
    auto text = [](NSString *s, CGFloat x, CGFloat y, CGFloat size, NSColor *color) {
        [s drawAtPoint:NSMakePoint(x,y) withAttributes:@{
            NSFontAttributeName:[NSFont systemFontOfSize:size weight:NSFontWeightMedium],
            NSForegroundColorAttributeName:color}];
    };
    text(@"收件信息", 129, 103, 20, dark);
    text(@"示例订单", 608, 108, 13, gray);
    [[NSColor colorWithWhite:.91 alpha:1] setFill];
    NSRectFill(NSMakeRect(129, 148, 532, 1));
    text(@"收件人", 130, 178, 15, gray);
    text(@"示例用户", 256, 178, 16, dark);
    text(@"联系电话", 130, 237, 15, gray);
    text(@"000 0000 0000", 256, 237, 16, dark);
    text(@"收件地址", 130, 296, 15, gray);
    text(@"示例市 · 测试区", 256, 296, 16, dark);
    text(@"示例街道 00 号 00 室", 380, 296, 16, dark);
    [NSGraphicsContext restoreGraphicsState];
    CGContextRestoreGState(bitmap);
    CGImageRef image = CGBitmapContextCreateImage(bitmap);
    ShadeCanvas *canvas = [[ShadeCanvas alloc] initWithImage:image frame:NSMakeRect(0, 0, 800, 500)];
    CGImageRelease(image);
    panel.contentView = canvas;
    snap::Result result = {{{502, 343, 152, 70}, {502, 461, 264, 70}}, 1.0};
    [canvas finish:&result];
    [canvas setWindowTargets:@[[NSValue valueWithRect:NSMakeRect(94,76,612,294)]]
              initialPointer:{340, 220}];
    NSData *hover = [preview(canvas) representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    assert([hover writeToFile:[path stringByAppendingString:@"-window.png"] atomically:YES]);
    click(canvas, {340, 220});
    drag(canvas, {251, 289}, {563, 326});
    click(canvas, {311, 248});
    NSBitmapImageRep *rep = [canvas bitmapImageRepForCachingDisplayInRect:canvas.bounds];
    [canvas cacheDisplayInRect:canvas.bounds toBitmapImageRep:rep];
    NSData *data = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    assert([data writeToFile:[path stringByAppendingString:@"-direct.png"] atomically:YES]);
    // Exercise the real toolbar, pen samples and flattened PNG using only the fixture above.
    chooseTool(canvas, @"tool.rect");
    drag(canvas, {119, 165}, {347, 216});
    chooseTool(canvas, @"tool.ellipse");
    drag(canvas, {586, 95}, {693, 139});
    chooseTool(canvas, @"tool.pen");
    [canvas mouseDown:event(canvas, {129, 261}, NSEventTypeLeftMouseDown)];
    for (NSPoint p : {NSMakePoint(148,258), NSMakePoint(166,263), NSMakePoint(185,259)})
        [canvas mouseDragged:event(canvas, p, NSEventTypeLeftMouseDragged)];
    [canvas mouseUp:event(canvas, {196,261}, NSEventTypeLeftMouseUp)];
    chooseTool(canvas, @"tool.text");
    click(canvas, {510, 191});
    for (NSView *view in canvas.subviews)
        if ([view isKindOfClass:NSTextField.class]) ((NSTextField *)view).stringValue = @"请核对";
    [canvas finishText:YES];
    chooseTool(canvas, @"tool.arrow");
    drag(canvas, {503,208}, {359,192});
    [canvas cacheDisplayInRect:canvas.bounds toBitmapImageRep:rep];
    NSData *markup = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    assert([markup writeToFile:[path stringByAppendingString:@"-markup.png"] atomically:YES]);
    assert([[canvas redactedPNG] writeToFile:[path stringByAppendingString:@"-marked.png"] atomically:YES]);
    NSButton *scroll = tool(canvas, @selector(scrollCapture:));
    [canvas mouseMoved:event(canvas, {NSMidX(scroll.frame),NSMidY(scroll.frame)}, NSEventTypeMouseMoved)];
    [canvas cacheDisplayInRect:canvas.bounds toBitmapImageRep:rep];
    NSData *caption = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    assert([caption writeToFile:[path stringByAppendingString:@"-hover.png"] atomically:YES]);
    // The preview uses only the synthetic order form and its live masks.
    result.runs = {{{258,206,160,44},"示例订单"}, {{512,357,128,32},"hidden"},
                   {{258,475,136,32},"联系电话"}, {{512,476,230,32},"hidden"},
                   {{260,593,140,34},"收件地址"}, {{511,589,320,44},"hidden"}};
    [canvas finish:&result];
    [tool(canvas,@selector(extractText:)) performClick:nil];
    [canvas cacheDisplayInRect:canvas.bounds toBitmapImageRep:rep];
    NSData *review = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    assert([review writeToFile:[path stringByAppendingString:@"-ocr.png"] atomically:YES]);
    [canvas closeTextPreview:nil];
}

static void checkLanguage(NSString *locale, ShadeCanvas *canvas) {
    NSBundle *bundle = NSBundle.mainBundle;
    NSString *expected = [locale hasPrefix:@"zh-Hant"] ? @"zh-Hant" :
        [locale hasPrefix:@"zh-Hans"] ? @"zh-Hans" : @"en";
    assert(bundle.localizations.count == 3);
    assert([bundle.preferredLocalizations.firstObject isEqual:expected]);
    for (NSString *table in @[@"Editor", @"Localizable", @"InfoPlist"]) {
        auto entries = ^NSDictionary *(NSString *lang) {
            NSString *name = [NSString stringWithFormat:@"%@.lproj/%@.strings", lang, table];
            NSURL *url = [bundle.resourceURL URLByAppendingPathComponent:name];
            return [NSDictionary dictionaryWithContentsOfURL:url error:nil];
        };
        NSDictionary *reference = entries(@"en"), *translated = entries(expected);
        assert(reference.count && translated.count == reference.count);
        for (NSString *key in reference) {
            NSString *resolved = [table isEqual:@"InfoPlist"] ?
                [bundle objectForInfoDictionaryKey:key] : ShadeText(key, table);
            assert([translated[key] length] && [resolved isEqual:translated[key]]);
        }
    }
    NSString *copy = [expected isEqual:@"en"] ? @"Copy" : [expected isEqual:@"zh-Hant"] ? @"複製" : @"复制";
    assert([tool(canvas, @selector(copy:)).title isEqual:copy]);
    assert([canvas.accessibilityLabel isEqual:ShadeText(@"canvas.accessibility", @"Editor")]);
    for (NSButton *button in canvas.subviews)
        assert(button.accessibilityLabel.length && ![button.accessibilityLabel hasPrefix:@"tool."] &&
               ![button.accessibilityLabel containsString:@"("] && !button.toolTip);
    printf("UI %s → %s (%s)\n", locale.UTF8String, expected.UTF8String, copy.UTF8String);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
        PrepareRecognizer();
        CGSize size = CGSizeMake(1600, 1000);
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef bitmap = CGBitmapContextCreate(nullptr, size.width, size.height, 8, 0, space,
                                                     kCGImageAlphaNoneSkipLast);
        CGColorSpaceRelease(space);
        CGContextSetRGBFillColor(bitmap, 1, 0, 0, 1);
        CGContextFillRect(bitmap, CGRectMake(0, 500, 1600, 500));
        CGContextSetRGBFillColor(bitmap, 0, 0, 1, 1);
        CGContextFillRect(bitmap, CGRectMake(0, 0, 1600, 500));
        CGImageRef image = CGBitmapContextCreateImage(bitmap);
        CGContextSetRGBFillColor(bitmap, 0, 1, 0, 1);
        CGContextFillRect(bitmap, CGRectMake(0, 0, 1600, 1000));
        CGImageRef alternate = CGBitmapContextCreateImage(bitmap);

        NSRect frame = NSMakeRect(0, 0, 800, 500);
        ShadePanel *panel = [[ShadePanel alloc] initWithContentRect:frame styleMask:NSWindowStyleMaskBorderless
            backing:NSBackingStoreBuffered defer:NO];
        ShadeCanvas *canvas = [[ShadeCanvas alloc] initWithImage:image frame:frame];
        panel.contentView = canvas;
        if (argc >= 4 && [@(argv[1]) isEqual:@"--test-language"]) {
            checkLanguage(@(argv[2]), canvas);
            exportEditor(panel, bitmap, @(argv[3]));
            CGImageRelease(image);
            CGImageRelease(alternate);
            CGContextRelease(bitmap);
            FinishRecognizer();
            return 0;
        }
        @autoreleasepool { checkMenuBarSelection(panel, image); }
        if (shapeCases()) return 1;
        @autoreleasepool { checkRoundedAlert(panel); }
        @autoreleasepool { checkWindowSelection(panel, image); }
        @autoreleasepool { checkTextPreview(image); }
        @autoreleasepool { checkToolNames(panel, image); }
        @autoreleasepool { checkInterruptedScroll(); }
        @autoreleasepool { checkRecording(panel, image); }
        @autoreleasepool { checkLongReview(panel, image); }
        @autoreleasepool { checkAnnotations(panel, image); }
        panel.contentView = canvas;
        drag(canvas, {100, 100}, {650, 400});
        assert(![canvas redactedPNG]);
        snap::Result result = {{{400, 300, 300, 80}, {120, 390, 180, 80}}, 1.0};
        [canvas finish:&result];
        NSBitmapImageRep *rep = output(canvas);
        ShadeCanvas *other = [[ShadeCanvas alloc] initWithImage:alternate frame:frame];
        CGImageRelease(alternate);
        panel.contentView = other;
        drag(other, {100, 100}, {650, 400});
        [other finish:&result];
        NSBitmapImageRep *second = output(other);
        panel.contentView = canvas;
        checkSticker(rep, second, {200, 100, 300, 80});
        checkSticker(rep, second, {0, 190, 100, 80}); // clipped at the left selection edge
        checkEdges(rep, second, {200, 100, 300, 80});
        @autoreleasepool { checkAutomaticMask(canvas); }
        drag(canvas, {500, 300}, {530, 330});
        checkSticker(output(canvas), nil, {800, 400, 60, 60});
        @autoreleasepool { checkCrop(canvas); }
        checkAdjustments(canvas);
        [canvas finish:nullptr];
        assert(![canvas redactedPNG]);
        assert(!tool(canvas, @selector(copy:)).enabled);
        assert(!tool(canvas, @selector(save:)).enabled);

        ShadeCanvas *live = [[ShadeCanvas alloc] initWithImage:image frame:frame];
        panel.contentView = live;
        [live finish:&result];
        checkLiveDrawing(live);
        if (argc >= 2) exportPatterns(panel, bitmap, [NSString stringWithUTF8String:argv[1]]);
        if (argc >= 3) exportEditor(panel, bitmap, [NSString stringWithUTF8String:argv[2]]);
        CGContextRelease(bitmap);

        NSURL *preview = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"%@.png", NSUUID.UUID.UUIDString]]];
        assert(RenderPreview(image, preview));
        // Compare packed screenshot pixels and the padded-row conversion path.
        for (size_t stride : {size_t(6400), size_t(6464)}) {
            auto srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
            auto bgra = CGBitmapContextCreate(nullptr, 1600, 1000, 8, stride, srgb,
                kCGBitmapByteOrder32Little | uint32_t(kCGImageAlphaPremultipliedFirst));
            CGColorSpaceRelease(srgb);
            assert(bgra);
            CGContextDrawImage(bgra, CGRectMake(0, 0, 1600, 1000), image);
            auto sample = CGBitmapContextCreateImage(bgra);
            CGContextRelease(bgra);
            assert(sample && RenderPreview(sample, preview));
            CGImageRelease(sample);
        }
        FinishRecognizer();
        assert(!RenderPreview(image, preview));
        CGImageRelease(image);
        assert([NSFileManager.defaultManager removeItemAtURL:preview error:nil]);
        puts("Canvas tests passed");
    }
}
