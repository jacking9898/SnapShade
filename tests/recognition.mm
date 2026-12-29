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

// A mask must cover a whole value without spilling into controls or help.
static int checkProfile(const char *name, int scale, const snap::Result& result,
                        const std::vector<NSRect>& expected, int verticalPad = 10) {
    auto remaining = result.boxes;
    int missed = 0;
    for (auto r : expected) {
        auto it = std::find_if(remaining.begin(),remaining.end(),[&](snap::Rect b) {
            NSRect mask = NSMakeRect(double(b.x)/scale,double(b.y)/scale,
                                     double(b.w)/scale,double(b.h)/scale);
            return NSContainsRect(mask,r) && NSContainsRect(NSInsetRect(r,-12,-verticalPad),mask);
        });
        if (it == remaining.end()) {
            printf("  missing value at y=%.0f\n",r.origin.y);
            ++missed;
        } else remaining.erase(it);
    }
    for (auto b : remaining) printf("  unexpected mask at %d/%d\n",b.x/scale,b.y/scale);
    printf("%s %dx: %zu masks, %d missed, %zu extra\n",name,scale,result.boxes.size(),missed,remaining.size());
    return missed || !remaining.empty();
}

static int accountSettings(int scale) {
    int w = 1512*scale, h = 875*scale;
    std::vector<uint8_t> pixels(w*h*4);
    auto space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    auto ctx = CGBitmapContextCreate(pixels.data(), w, h, 8, w*4, space,
        uint32_t(kCGImageAlphaPremultipliedFirst) | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    [NSGraphicsContext saveGraphicsState];
    CGContextTranslateCTM(ctx, 0, h);
    CGContextScaleCTM(ctx, scale, -scale);
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:YES];
    fill(0x181818, NSMakeRect(0,0,1512,875));
    fill(0x212121, NSMakeRect(0,0,272,875));
    draw(@"Account",40,255,16,0xffffff);
    draw(@"Parental controls",40,285,16,0xffffff);
    draw(@"Account",503,110,26,0xffffff);
    draw(@"Review your account details",503,152,15,0xaaaaaa);
    draw(@"Details",503,215,16,0xffffff,true);
    NSArray *labels = @[@"Name", @"Username", @"Email", @"Plan", @"Age", @"Delete account"];
    NSArray *help = @[@"The name used on your account", @"Your unique handle on ChatGPT",
        @"The email address linked to your account", @"The plan for your current workspace",
        @"The age range used to apply account safeguards", @"Permanently delete your account and data"];
    NSArray *values = @[@"Riley Chen", @"sunset.canvas", @"sample@example.org", @"Pro", @"18 or older", @"Delete"];
    std::vector<NSRect> expected;
    for (int i=0; i<6; ++i) {
        int y = 252 + 75*i;
        fill(0x303030, NSMakeRect(503,y,768,1));
        draw(labels[i],503,y+15,15,0xffffff,true);
        draw(help[i],503,y+40,15,0xaaaaaa);
        int end = i == 2 ? 1246 : 1271;
        CGFloat width = [values[i] sizeWithAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:15]}].width;
        auto r = draw(values[i],end-ceil(width),y+28,15,0xffffff);
        if (i < 3) expected.push_back(r);
    }
    [NSGraphicsContext restoreGraphicsState];
    CGContextRelease(ctx);
    auto result = snap::detect(pixels.data(),w,h,w*4);
    return checkProfile("Account settings",scale,result,expected);
}

// Pairing must survive different fonts, offsets and column widths. All
// values are fictional. Check the whole value and reject extra stickers.
static int profileVariants(int scale, bool light) {
    int w = 1120*scale, h = 1620*scale;
    std::vector<uint8_t> pixels(w*h*4);
    auto space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    auto ctx = CGBitmapContextCreate(pixels.data(),w,h,8,w*4,space,
        uint32_t(kCGImageAlphaPremultipliedFirst) | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    [NSGraphicsContext saveGraphicsState];
    CGContextTranslateCTM(ctx,0,h);
    CGContextScaleCTM(ctx,scale,-scale);
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:YES];
    int fg = light ? 0x222222 : 0xeeeeee;
    int muted = light ? 0x575757 : 0xaaaaaa;
    fill(light ? 0xffffff : 0x161616,NSMakeRect(0,0,1120,1620));
    std::vector<NSRect> expected;
    auto row = [&](int y, NSString* key, NSString* details, NSString* value, bool sensitive,
                   int offset, int left, bool action = false) {
        draw(key,72,y,16,fg,true);
        if (details) draw(details,72,y+27,15,muted);
        if (value) {
            auto r = draw(value,left,y+offset,16,fg);
            if (sensitive) expected.push_back(r);
        }
        if (action) draw(@"Edit",1010,y+offset,16,fg);
    };
    row(36,@"Full name",@"The name shown on your profile",@"Robin Taylor",true,12,657,true);
    row(119,@"Username",@"Choose a unique handle",@"riley_sun",true,12,657,true);
    row(202,@"Email address",@"Used for sign-in and recovery",@"demo@example.org",true,12,657,true);
    row(285,@"Plan",@"Manage your account settings",@"Team",false,12,657);
    row(365,@"姓名",nil,@"林小雨",true,0,802);
    row(425,@"用户名",nil,@"spring.snow",true,0,802);
    row(485,@"订阅方案",nil,@"普通版",false,0,802);
    row(560,@"Name",@"Visible to your team",@"Casey Gray",true,10,725);
    row(631,@"Username",@"Shown on your profile",@"Not set",false,10,725);
    row(715,@"Email",@"Receive account updates",@"Add",false,10,725);
    // At 2x the OCR overlap is centered at y=810 points.
    row(795,@"Email",nil,@"seam@example.org",true,0,725);
    // A separate section with only one sensitive row and no sibling cue.
    row(920,@"Display name",@"The name visible to others",@"Avery Snow",true,13,852);
    row(1000,@"Language",@"Select a language",@"English",false,13,852);
    row(1080,@"Account",@"Review your account preferences",@"Manage",false,13,852);
    row(1160,@"Notifications",@"Email notifications",@"Enabled",false,13,852);
    // Right-aligned values in another section, with widely different widths.
    row(1290,@"Name",nil,@"Morgan Avery Quinn",true,0,840);
    row(1350,@"Username",nil,@"river_72",true,0,923);
    row(1410,@"Email",nil,@"未设置",false,0,950);
    // Compact controls use the normal same-baseline recognizer too.
    row(1480,@"Username",nil,@"Edit",false,0,270);
    row(1545,@"Name",nil,@"Robin",true,0,270);
    [NSGraphicsContext restoreGraphicsState];
    CGContextRelease(ctx);
    auto result = snap::detect(pixels.data(),w,h,w*4);
    if (scale == 2) {
        auto stitched = snap::scanCapture(pixels.data(),w,h,w*4,true);
        auto visible = snap::visibleText(stitched.runs,{0,0,w,h},stitched.boxes);
        if (visible.find("example.org") != std::string::npos) return 1;
        if (checkProfile(light ? "Stitched light" : "Stitched dark",scale,stitched,expected)) return 1;
    }
    return checkProfile(light ? "Profile light" : "Profile dark",scale,result,expected);
}

// Independent cells in a network grid are not a name/value pair.
// Keep actual values in the grid and a nearby profile field protected.
static int networkGrid(int scale, bool light) {
    int w = 760*scale, h = 385*scale;
    std::vector<uint8_t> pixels(w*h*4);
    auto space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    auto ctx = CGBitmapContextCreate(pixels.data(),w,h,8,w*4,space,
        uint32_t(kCGImageAlphaPremultipliedFirst) | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    [NSGraphicsContext saveGraphicsState];
    CGContextTranslateCTM(ctx,0,h);
    CGContextScaleCTM(ctx,scale,-scale);
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:YES];
    int fg = light ? 0x253138 : 0xe0e6e7;
    int rule = light ? 0xc1cdcf : 0x405457;
    fill(light ? 0xffffff : 0x171d1e,NSMakeRect(0,0,760,385));
    fill(light ? 0xf0f3f4 : 0x1c2628,NSMakeRect(70,90,576,27));
    for (int x : {70,211,275,356,446,501,646}) fill(rule,NSMakeRect(x,90,1,140));
    for (int y : {90,117,145,173,201,229}) fill(rule,NSMakeRect(70,y,576,1));
    NSArray *headings = @[@"Name", @"Status", @"Type", @"Initiator", @"Size", @"Time"];
    int col[] = {76,216,280,361,451,506};
    for (int i=0; i<6; ++i) draw(headings[i],col[i],96,12,fg);
    draw(@"response.json",76,123,12,fg);
    draw(@"200",216,123,12,fg);
    draw(@"fetch",280,123,12,fg);
    draw(@"index.js",361,123,12,fg);
    draw(@"4 kB",451,123,12,fg);
    draw(@"120 ms",506,123,12,fg);
    std::vector<NSRect> expected;
    expected.push_back(draw(@"test@example.org",76,152,12,fg));
    draw(@"Name",76,273,16,fg);
    expected.push_back(draw(@"Jamie Taylor",218,273,16,fg));
    // A neighboring grid must not turn the nearby real name into a title.
    for (int x : {380,466,550}) fill(rule,NSMakeRect(x,258,1,60));
    draw(@"Region",386,273,16,fg);
    draw(@"Count",472,273,16,fg);
    draw(@"Name:",76,329,16,fg);
    expected.push_back(draw(@"Alex Jordan",218,329,16,fg));
    for (int x : {211,380,466}) fill(rule,NSMakeRect(x,315,1,60));
    draw(@"Region",386,329,16,fg);
    [NSGraphicsContext restoreGraphicsState];
    CGContextRelease(ctx);
    auto result = snap::detect(pixels.data(),w,h,w*4);
    return checkProfile(light ? "Grid light" : "Grid dark",scale,result,expected,14);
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
            misses += accountSettings(1);
            misses += accountSettings(2);
            for (int scale : {1,2}) {
                misses += profileVariants(scale,true);
                misses += profileVariants(scale,false);
                misses += networkGrid(scale,false);
                misses += networkGrid(scale,true);
            }
            return misses ? 1 : 0;
        } catch (const std::exception& ex) {
            fprintf(stderr,"Inference failed: %s\n",ex.what());
            return 2;
        }
    }
}
