// Measures actual Canvas redraws on a hidden panel. Uses only synthetic files,
// local NSEvent objects and a private bitmap, never the desktop or pasteboard.
#import "../Canvas.h"
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#include <libproc.h>
#include <sys/resource.h>
#include <unistd.h>
#include "SnapShade.hpp"
#include "Sticker.hpp"
#include <algorithm>
#include <chrono>
#include <cstdio>
#include <thread>

using Clock = std::chrono::steady_clock;
using namespace std::chrono_literals;

static double ms(Clock::duration interval) {
    return std::chrono::duration<double, std::milli>(interval).count();
}

@interface ShadeCanvas (LatencyTest)
- (void)finish:(const snap::Result *)result;
- (void)selectAll:(id)sender;
- (NSData *)redactedPNG;
@end

@interface TimedCanvas : ShadeCanvas {
@public
    Clock::time_point finished;
    size_t count;
    snap::Rect mask;
}
@end

@implementation TimedCanvas
- (void)finish:(const snap::Result *)result {
    [super finish:result];
    finished = Clock::now();
    if (result) {
        count = result->boxes.size();
        for (auto r : result->boxes) {
            if (r.h >= 20 && NSContainsRect(NSMakeRect(260, 200, 2000, 1100),
                                             NSMakeRect(r.x, r.y, r.w, r.h))) {
                mask = r;
                break;
            }
        }
    }
}
@end

// Validate the final rendered sticker after stopping the timer. Sample a grid
// rather than one pixel because the cat includes both dark and light colors.
static bool hasSticker(NSBitmapImageRep *bitmap, snap::Rect box) {
    if (box.w <= 0 || box.h <= 0) return false;
    auto bounds = snap::stickerBounds(box);
    int left = box.x - bounds.x, top = box.y - bounds.y;
    std::vector<uint8_t> sticker(bounds.w*bounds.h*4);
    snap::drawSticker(sticker.data(), bounds.w, bounds.h, bounds.w*4, {left, top, box.w, box.h});
    int matched = 0;
    double brightest = 0, darkest = 1;
    for (int j = 1; j <= 9; ++j) for (int i = 1; i <= 9; ++i) {
        int x = i * box.w / 10, y = j * box.h / 10;
        NSColor *pixel = [[bitmap colorAtX:(box.x+x)*bitmap.pixelsWide/2560
                                         y:(box.y+y)*bitmap.pixelsHigh/1600]
            colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        if (!pixel || pixel.alphaComponent < 1) return false;
        auto expected = &sticker[((y+top)*bounds.w+x+left)*4];
        if (fabs(pixel.redComponent * 255 - expected[2]) < 24 &&
            fabs(pixel.greenComponent * 255 - expected[1]) < 24 &&
            fabs(pixel.blueComponent * 255 - expected[0]) < 24) ++matched;
        double average = (pixel.redComponent + pixel.greenComponent + pixel.blueComponent) / 3;
        brightest = std::max(brightest, average);
        darkest = std::min(darkest, average);
    }
    return matched >= 45 && brightest - darkest > .1;
}

static NSEvent *event(TimedCanvas *view, NSEventType type, NSPoint point) {
    return [NSEvent mouseEventWithType:type location:[view convertPoint:point toView:nil]
        modifierFlags:0 timestamp:0 windowNumber:view.window.windowNumber context:nil
        eventNumber:0 clickCount:1 pressure:1];
}

static void pumpUntil(Clock::time_point deadline, TimedCanvas *untilReady = nil) {
    // Keep the real main-queue completion handler responsive during the gesture.
    while (!untilReady || untilReady->finished == Clock::time_point{}) {
        auto now = Clock::now();
        if (now >= deadline) return;
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0, true);
        std::this_thread::sleep_until(std::min(deadline, now + 1ms));
    }
}

static double percentile(std::vector<double> samples, double p) {
    std::sort(samples.begin(), samples.end());
    return samples[size_t(ceil(p * samples.size())) - 1];
}

static CGImageRef sampleFrame(NSString *name, int width, int height) {
    NSURL *file = [NSURL fileURLWithPath:[NSString stringWithFormat:@"build/%@.png", name]];
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)file, nullptr);
    if (!src) return nullptr;
    CGImageRef png = CGImageSourceCreateImageAtIndex(src, 0, nullptr);
    CFRelease(src);
    if (!png) return nullptr;
    // Simulate an already captured BGRA frame. A lazily decoded PNG can
    // re-run decompression and color conversion on each synthetic redraw.
    auto color = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef frame = CGBitmapContextCreate(nullptr, width, height, 8, 0, color,
        kCGBitmapByteOrder32Little | (uint32_t)kCGImageAlphaPremultipliedFirst);
    CGColorSpaceRelease(color);
    if (!frame) {
        CGImageRelease(png);
        return nullptr;
    }
    CGContextDrawImage(frame, CGRectMake(0, 0, width, height), png);
    CGImageRelease(png);
    CGImageRef image = CGBitmapContextCreateImage(frame);
    CGContextRelease(frame);
    return image;
}

// Use fresh panels and full-size exports. Do not keep a second display bitmap,
// the source frame or encoded PNG alive across the idle measurements.
static bool footprint(int iterations) {
    constexpr int w = 3024, h = 1964;
    NSRect bounds = NSMakeRect(0, 0, w/2, h/2);
    for (int i = 0; i < iterations; ++i) {
        __weak ShadeCanvas *view = nil;
        __weak ShadePanel *window = nil;
        double elapsed = 0;
        @autoreleasepool {
            auto image = sampleFrame(i % 2 ? @"sample-2x-dense" : @"sample-2x", w, h);
            if (!image) return false;
            TimedCanvas *canvas = [[TimedCanvas alloc] initWithImage:image frame:bounds];
            CGImageRelease(image);
            ShadePanel *panel = [[ShadePanel alloc] initWithContentRect:bounds
                styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                backing:NSBackingStoreBuffered defer:NO];
            panel.releasedWhenClosed = NO;
            panel.restorable = NO;
            panel.hasShadow = NO;
            panel.contentView = canvas;
            window = panel;
            view = canvas;
            auto start = Clock::now();
            [canvas scan];
            [panel display];
            pumpUntil(start + 30s, canvas);
            if (canvas->count != (i % 2 ? 28u : 6u)) return false;
            elapsed = ms(canvas->finished - start);
            [canvas selectAll:nil];
            [panel display];
            if (![canvas redactedPNG].length) return false;
            [panel close];
            [CATransaction flush];
        }
        @autoreleasepool { pumpUntil(Clock::now() + 300ms); }
        if (view || window) return false;
        struct rusage_info_v4 usage{};
        if (proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t*)&usage)) return false;
        printf("round=%d masks=%d scan_ms=%.1f lifetime_peak_MiB=%.2f closed_MiB=%.2f\n",
               i+1, i % 2 ? 28 : 6, elapsed, usage.ri_lifetime_max_phys_footprint/1048576.,
               usage.ri_phys_footprint/1048576.);
    }
    return true;
}

static bool benchmark(NSString *name, int iterations, int delay) {
    auto image = sampleFrame(name, 2560, 1600);
    if (!image) return false;
    NSRect bounds = NSMakeRect(0, 0, 1280, 800);
    ShadePanel *panel = [[ShadePanel alloc] initWithContentRect:bounds styleMask:NSWindowStyleMaskBorderless
        backing:NSBackingStoreBuffered defer:NO];
    NSBitmapImageRep *bitmap = nil;
    std::vector<double> scan, gesture, wait, total;
    int finishedDuringDrag = 0;
    size_t count = 0;
    // Discard one run per fixture, including model warmup and font caches.
    for (int i = 0; i <= iterations; ++i) @autoreleasepool {
        // Hold implicit layer updates until after sampling. Every measurement
        // below rasterizes the full canvas and subviews directly into a bitmap.
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        TimedCanvas *canvas = [[TimedCanvas alloc] initWithImage:image frame:bounds];
        panel.contentView = canvas;
        if (!bitmap) bitmap = [canvas bitmapImageRepForCachingDisplayInRect:bounds];
        auto render = ^{ [canvas cacheDisplayInRect:bounds toBitmapImageRep:bitmap]; };
        auto start = Clock::now();
        [canvas scan];
        [canvas mouseDown:event(canvas, NSEventTypeLeftMouseDown, {105, 46})];
        render();
        for (int step = 1; step < 5; ++step) {
            pumpUntil(start + std::chrono::milliseconds(delay * step / 5));
            if (Clock::now() >= start + std::chrono::milliseconds(delay)) break;
            [canvas mouseDragged:event(canvas, NSEventTypeLeftMouseDragged,
                {105. + 214*step, 46. + 139*step})];
            render();
        }
        pumpUntil(start + std::chrono::milliseconds(delay));
        auto release = Clock::now();
        [canvas mouseUp:event(canvas, NSEventTypeLeftMouseUp, {1175, 741})];
        render();
        if (canvas->finished == Clock::time_point{}) {
            pumpUntil(start + 30s, canvas);
            render();
        }
        auto end = Clock::now();
        [CATransaction commit];
        [CATransaction flush];
        count = canvas->count;
        if (canvas->finished == Clock::time_point{} || !count || !hasSticker(bitmap,canvas->mask)) {
            fprintf(stderr, "Expected a completed masked redraw for %s, boxes=%zu\n", name.UTF8String, count);
            CGImageRelease(image);
            return false;
        }
        if (i == 0) continue;
        if (canvas->finished <= release) ++finishedDuringDrag;
        scan.push_back(ms(canvas->finished - start));
        gesture.push_back(ms(release - start));
        wait.push_back(ms(end - release));
        total.push_back(ms(end - start));
    }
    CGImageRelease(image);
    printf("%s 2560x1600 n=%d masks=%zu ready_by_release=%d/%d "
           "scan_ms(p50/p95)=%.1f/%.1f drag_ms(p50/p95)=%.1f/%.1f "
           "release_to_redraw_ms(p50/p95)=%.1f/%.1f total_ms(p50/p95)=%.1f/%.1f\n",
           name.UTF8String, iterations, count, finishedDuringDrag, iterations,
           percentile(scan,.5), percentile(scan,.95), percentile(gesture,.5), percentile(gesture,.95),
           percentile(wait,.5), percentile(wait,.95), percentile(total,.5), percentile(total,.95));
    return true;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
        int n = argc > 1 ? std::clamp(atoi(argv[1]), 1, 100) : 10;
        int delay = argc > 2 ? std::clamp(atoi(argv[2]), 30, 2000) : 150;
        PrepareRecognizer();
        bool memory = argc > 2 && [@(argv[2]) isEqualToString:@"--memory"];
        bool ok = memory ? footprint(n)
                         : benchmark(@"sample-2x", n, delay) && benchmark(@"sample-2x-dense", n, delay);
        FinishRecognizer();
        return ok ? 0 : 1;
    }
}
