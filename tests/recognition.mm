#include <cstring>
#include <cassert>
// Synthetic UI only. No access to the user's desktop or clipboard.
#import <Cocoa/Cocoa.h>
#include "CaptureTools.hpp"
#include "ScrollCapture.hpp"
#include "SnapShade.hpp"
#include <algorithm>
#include <chrono>
#include <cstdio>
#include <stdexcept>

using Clock = std::chrono::steady_clock;

static NSColor* color(int rgb) {
    return [NSColor colorWithSRGBRed:((rgb>>16)&255)/255. green:((rgb>>8)&255)/255.
        blue:(rgb&255)/255. alpha:1];
}

static void fill(int rgb, NSRect r, CGFloat radius = 0) {
    [color(rgb) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:r xRadius:radius yRadius:radius] fill];
}

static NSRect draw(NSString* text, int x, int y, int size = 19, int rgb = 0x19293e, bool bold = false) {
    auto font = [NSFont systemFontOfSize:size weight:bold ? NSFontWeightSemibold : NSFontWeightRegular];
    auto attr = @{ NSFontAttributeName:font, NSForegroundColorAttributeName:color(rgb) };
    [text drawAtPoint:NSMakePoint(x,y) withAttributes:attr];
    auto dim = [text sizeWithAttributes:attr];
    return NSMakeRect(x+2,y+4,dim.width-4,dim.height-8);
}

static int run(int scale, int iterations, bool dense) {
    int w = 1280 * scale, h = 800 * scale;
    std::vector<uint8_t> pixels(w*h*4);
    auto space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    auto ctx = CGBitmapContextCreate(pixels.data(), w, h, 8, w*4, space,
        uint32_t(kCGImageAlphaPremultipliedFirst) | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    [NSGraphicsContext saveGraphicsState];
    CGContextTranslateCTM(ctx, 0, h);
    CGContextScaleCTM(ctx, scale, -scale);
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:YES];
    fill(0xeff3f8, NSMakeRect(0,0,1280,800));
    fill(0xffffff, NSMakeRect(124,63,1032,670),24);
    draw(@"我的工作台   /   账户设置", 184,103,16,0x5b728c);
    draw(@"个人资料",184,155,30,0x17293c,true);
    draw(@"已验证",994,166,16,0x087865,true);
    fill(0xe7eef5, NSMakeRect(184,224,912,1));
    NSArray *keys = @[@"姓名", @"手机号码", @"邮箱", @"收货地址", @"IP 地址", @"所属部门", @"登录设备"];
    NSArray *values = @[@"李小明", @"138 0000 4321", @"demo@example.com", @"上海市示例路 123 号",
                        @"192.0.2.17", @"产品设计部", @"MacBook Air"];
    std::vector<NSRect> expected, plain;
    for (int i=0; i<7; ++i) {
        int y = 259 + i*62;
        draw(keys[i],184,y,19,0x56718b);
        auto r = draw(values[i],342,y);
        (i < 5 ? expected : plain).push_back(r);
    }
    if (dense) {
        for (int i=0; i<23; i++) {
            draw([NSString stringWithFormat:@"任务 %02d    检查",i],724,245+i*19,14);
            expected.push_back(draw([NSString stringWithFormat:@"demo%02d@example.org",i],842,245+i*19,14));
        }
    } else {
        fill(0xf4f7fa, NSMakeRect(825,259,266,307),20);
        draw(@"扫一扫添加联系人", 878,502,16,0x425970);
        // Version 1 QR fixture encoding example.org, 8 physical points per module.
        const char* qr[] = {
            "111111100101101111111",
            "100000101101001000001",
            "101110101100101011101",
            "101110100101001011101",
            "101110101000101011101",
            "100000101001101000001",
            "111111101010101111111",
            "000000001111100000000",
            "110100110110001110110",
            "011110000110001111101",
            "101111101000110000101",
            "101001000111001001001",
            "001011101100100110011",
            "000000001101011101001",
            "111111101000011110110",
            "100000100011100100001",
            "101110100101000110010",
            "101110101100011111111",
            "101110100000100111101",
            "100000101110110110000",
            "111111101100101010010",
        };
        fill(0xffffff, NSMakeRect(858,286,200,200));
        for (int y=0; y<21; ++y)
            for (int x=0; x<21; ++x)
                if (qr[y][x] == '1') fill(0,NSMakeRect(874+8*x,302+8*y,8,8));
        expected.push_back(NSMakeRect(874,302,168,168));
    }
    [NSGraphicsContext restoreGraphicsState];
    CGImageRef fixture = CGBitmapContextCreateImage(ctx);
    NSString* path = [NSString stringWithFormat:@"build/sample-%dx%@.png",scale,dense?@"-dense":@""];
    auto rep = [[NSBitmapImageRep alloc] initWithCGImage:fixture];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
    CGImageRelease(fixture);
    CGContextRelease(ctx);
    snap::Result result;
    std::vector<double> times;
    for (int i = 0; i < iterations; ++i) {
        result = snap::detect(pixels.data(),w,h,w*4);
        times.push_back(result.milliseconds);
    }
    std::sort(times.begin(), times.end());
    printf("%dx%d dense=%d samples=%d median=%.1f ms p95=%.1f ms masks=%zu\n",
        w,h,dense,iterations,times[times.size()/2],times[int(std::ceil(.95*times.size()))-1],result.boxes.size());
    auto covered = [&](NSRect r) {
        for (auto b : result.boxes) {
            if (NSContainsRect(NSMakeRect(double(b.x)/scale,double(b.y)/scale,
                double(b.w)/scale,double(b.h)/scale), r)) return true;
        }
        return false;
    };
    int missed = 0;
    for (size_t i = 0; i < expected.size(); ++i) if (!covered(expected[i])) {
        printf("  missed fixture #%zu\n",i);
        ++missed;
    }
    for (auto r : plain) if (covered(r)) {
        printf("  plain field covered\n");
        ++missed;
    }
    // Feed real rasterized Chinese text through the stitching and local OCR
    // pipeline. A manual mask must take effect without a second model run.
    if (scale == 2 && !dense) {
        const int page = h*3/4;
        snap::ScrollCapture capture(w,page);
        assert(capture.append(pixels.data(),w*4) == snap::Join::First);
        assert(capture.append(pixels.data()+size_t(h-page)*w*4,w*4) == snap::Join::Added);
        assert(capture.height() == h && std::memcmp(capture.data(),pixels.data(),pixels.size()) == 0);
        auto doc = snap::scanCapture(capture.data(),w,h,w*4,true);
        auto visible = snap::visibleText(doc.runs,{0,0,w,h},doc.boxes);
        assert(!visible.empty() && visible.find("MacBook") != std::string::npos);
        assert(visible.find("example.com") == std::string::npos);
        assert(visible.find("4321") == std::string::npos);
        doc.boxes.push_back({0,0,w,h});
        assert(snap::visibleText(doc.runs,{0,0,w,h},doc.boxes).empty());
        puts("Stitched local OCR and automatic / manual filtering passed");
    }
    if (missed) for (auto b : result.boxes)
        printf("  mask %d %d %d %d\n",b.x/scale,b.y/scale,b.w/scale,b.h/scale);
    return missed;
}

// Free text without field names, plus a credential embedded on a single line.
static int darkScreen() {
    constexpr int w = 1440, h = 900;
    std::vector<uint8_t> pixels(w*h*4);
    auto space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    auto ctx = CGBitmapContextCreate(pixels.data(), w, h, 8, w*4, space,
        uint32_t(kCGImageAlphaPremultipliedFirst) | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    [NSGraphicsContext saveGraphicsState];
    CGContextTranslateCTM(ctx, 0, h);
    CGContextScaleCTM(ctx, 1, -1);
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:YES];
    fill(0x1d222a, NSMakeRect(0,0,w,h));
    std::vector<NSRect> expected;
    expected.push_back(draw(@"13800004321",175,210,19,0xf5f7ff));
    expected.push_back(draw(@"example@example.org",175,260,19,0xf5f7ff));
    auto header = draw(@"Token: ",175,310,19,0xf5f7ff);
    expected.push_back(draw(@"sample-for-testing",NSMaxX(header)+2,310,19,0xf5f7ff));
    auto plain = draw(@"README.md",175,360,19,0xf5f7ff);
    [NSGraphicsContext restoreGraphicsState];
    CGContextRelease(ctx);
    auto result = snap::detect(pixels.data(),w,h,w*4);
    int missed = 0;
    for (auto r : expected) {
        bool covered = false;
        for (auto b : result.boxes) {
            NSRect region = NSMakeRect(b.x,b.y,b.w,b.h);
            if (NSContainsRect(region,r)) covered = true;
            if (NSIntersectsRect(region,plain)) return 1;
        }
        if (!covered) {
            ++missed;
            printf("  uncovered dark field at %.0f/%.0f (%.0f x %.0f)\n",r.origin.x,r.origin.y,r.size.width,r.size.height);
        }
    }
    printf("Dark interface: %zu masks, %d uncovered fields\n",result.boxes.size(),missed);
    if (missed) for (auto b : result.boxes) printf("  mask %d %d %d %d\n",b.x,b.y,b.w,b.h);
    return missed;
}

int main(int argc, char** argv) {

    @autoreleasepool {
        try {
            int n = argc > 1 ? std::clamp(atoi(argv[1]),1,100) : 3;
            auto start = Clock::now();
            snap::warmup("models");
            printf("Preload %.1f ms\n",std::chrono::duration<double,std::milli>(Clock::now()-start).count());
            int misses = run(1,n,false);
            misses += run(2,n,false);
            misses += run(2,n,true);
            misses += darkScreen();
            return misses ? 1 : 0;
        } catch (const std::exception& ex) {
            fprintf(stderr,"Inference failed: %s\n",ex.what());
            return 2;
        }
    }
}
