// Synthetic, invalid district code. Never opens the desktop or clipboard.
#import <Cocoa/Cocoa.h>
#include "SnapShade.hpp"
#include <algorithm>
#include <cstdio>
#include <stdexcept>

namespace {
constexpr int width = 1440, height = 900;
NSString* const sample = @"00000020000101321X";

void writeText(NSString* text, int x, int y, int size, NSColor* color) {
    auto font = [NSFont monospacedSystemFontOfSize:size weight:NSFontWeightRegular];
    [text drawAtPoint:NSMakePoint(x,y)
       withAttributes:@{NSFontAttributeName:font, NSForegroundColorAttributeName:color}];
}

void column(NSString* text, int x, int y, NSColor* color) {
    for (NSUInteger i = 0; i < text.length; ++i)
        writeText([text substringWithRange:NSMakeRange(i,1)],x,y+i*27,21,color);
}

enum class Layout { Card, Bare, Form, Profile, Portrait };

int run(NSString* name, int rotation, Layout layout, NSString* birth = nil) {
    std::vector<uint8_t> pixels(width*height*4);
    auto space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    auto ctx = CGBitmapContextCreate(pixels.data(),width,height,8,width*4,space,
        uint32_t(kCGImageAlphaPremultipliedFirst) | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    [NSGraphicsContext saveGraphicsState];
    CGContextTranslateCTM(ctx,0,height);
    CGContextScaleCTM(ctx,1,-1);
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:YES];
    [[NSColor colorWithWhite:.94 alpha:1] setFill];
    NSRectFill(NSMakeRect(0,0,width,height));
    auto gray = [NSColor colorWithWhite:.50 alpha:1];
    auto blue = [NSColor colorWithSRGBRed:.12 green:.31 blue:.66 alpha:1];
    writeText(@"图片预览     /     本地合成测试",68,65,21,gray);
    column(@"普通竖排文字测试样例",1100,288,blue);
    if (birth) {
        auto green = [NSColor colorWithSRGBRed:.12 green:.46 blue:.22 alpha:1];
        writeText(@"订单日期   2025-01-17",65,174,20,green);
    }
    if (rotation || birth) {
        CGContextSaveGState(ctx);
        CGContextTranslateCTM(ctx,720,450);
        CGContextRotateCTM(ctx,rotation*M_PI_2);
        [NSColor.whiteColor setFill];
        NSRectFill(NSMakeRect(-305,-187,610,374));
        if (layout == Layout::Profile || layout == Layout::Portrait) {
            writeText(@"合成示例 · 无效证件",42,-161,18,gray);
            writeText(@"姓 名",-245,-128,20,gray);
            writeText(@"小黑猫",-166,-128,20,NSColor.blackColor);
            writeText(@"性 别   男      民 族   汉",-245,-82,20,gray);
            writeText(@"出 生",-245,-34,20,gray);
            writeText(birth,-166,-34,20,NSColor.blackColor);
            writeText(@"住 址",-245,14,20,gray);
            writeText(@"示例市虚构街道一号",-166,14,20,NSColor.blackColor);
            writeText(@"公民身份号码",-245,95,20,gray);
            writeText(sample,-94,94,22,NSColor.blackColor);
            if (layout == Layout::Portrait) {
                [@"🧑🏻‍🦱" drawAtPoint:NSMakePoint(103,-100)
                     withAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:136]}];
            }
        } else if (layout == Layout::Form) {
            writeText(@"出生日期",-212,-78,20,gray);
            writeText(birth,-212,-38,20,NSColor.blackColor);
        } else {
            if (layout == Layout::Card || birth) {
                writeText(@"居民身份证   测试样本 · 无效", -245,-137,22,gray);
                writeText(@"公民身份号码",-245,95,20,gray);
            }
            if (birth) {
                bool month = [birth isEqualToString:@"2000-01"];
                if (layout == Layout::Card) writeText(month ? @"出生年月" : @"出生",-245,-34,20,gray);
                writeText(birth,month ? -140 : -166,-34,20,NSColor.blackColor);
            }
            writeText(sample,-94,94,22,birth ? gray : NSColor.blackColor);
        }
        CGContextRestoreGState(ctx);
    } else {
        [NSColor.whiteColor setFill];
        NSRectFill(NSMakeRect(533,145,374,610));
        if (layout == Layout::Card) writeText(@"身份证号码",660,172,19,gray);
        column(sample,710,215,NSColor.blackColor);
    }
    [NSGraphicsContext restoreGraphicsState];
    CGImageRef bitmap = CGBitmapContextCreateImage(ctx);
    NSString* path = [NSString stringWithFormat:@"build/vertical-%@.png",name];
    auto rep = [[NSBitmapImageRep alloc] initWithCGImage:bitmap];
    if (![[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
          writeToFile:path atomically:YES]) throw std::runtime_error("Could not write fixture");
    CGImageRelease(bitmap);
    CGContextRelease(ctx);

    auto result = snap::detect(pixels.data(),width,height,width*4);
    std::vector<uint8_t> masked(width*height);
    for (auto b : result.boxes) {
        if (b.x < 0 || b.y < 0 || b.w <= 0 || b.h <= 0 || b.x+b.w > width || b.y+b.h > height)
            throw std::runtime_error("Invalid rectangle");
        for (int y=b.y; y<b.y+b.h; ++y)
            std::fill_n(masked.begin()+y*width+b.x,b.w,1);
    }
    // Only the field under test is black. Unrelated vertical text is
    // blue and the ordinary order date is green.
    int dark = 0, missed = 0, negative = 0, extra = 0;
    int order = 0, orderMasked = 0;
    int faceMissed = 0;
    int top = height, bottom = -1, left = width, right = -1;
    for (int i=0; i<width*height; ++i) {
        const auto* p = pixels.data()+i*4;
        if (layout == Layout::Portrait) {
            // Check the face and the visible portrait outline (including
            // hair) against the white card in its unrotated coordinates.
            int dx = i%width-width/2, dy = i/width-height/2;
            int x = rotation ? rotation*dy : dx;
            int y = rotation ? -rotation*dx : dy;
            if (x >= 94 && x < 273 && y >= -112 && y < 83) {
                bool face = x >= 145 && x < 200 && y >= -42 && y < 12;
                if (face || std::min({p[0], p[1], p[2]}) < 240) faceMissed += !masked[i];
                continue;
            }
        }
        if (p[0]<90 && p[1]<90 && p[2]<90) {
            ++dark;
            missed += !masked[i];
            int y = i/width, x = i%width;
            top = std::min(top,y); bottom = std::max(bottom,y);
            left = std::min(left,x); right = std::max(right,x);
        }
        if (p[0] > p[2]+70) {
            ++negative;
            extra += masked[i];
        }
        if (p[1] > p[2]+50 && p[1] > p[0]+35) {
            ++order;
            orderMasked += masked[i];
        }
    }
    if (!dark || !negative || (birth && !order)) throw std::runtime_error("Missing fixture text");
    printf("%s %.1f ms, x=%d..%d y=%d..%d missed=%d/%d, plain covered=%d/%d, order=%d/%d, masks=%zu\n",
           path.UTF8String,result.milliseconds,left,right,top,bottom,missed,dark,extra,negative,
           orderMasked,order,result.boxes.size());
    if (faceMissed) printf("  uncovered portrait pixels: %d\n",faceMissed);
    if (missed || extra || orderMasked || faceMissed)
        for (auto b : result.boxes) printf("  box %d,%d %dx%d\n",b.x,b.y,b.w,b.h);
    return missed || extra || orderMasked || faceMissed;
}
} // namespace

int main() {
    @autoreleasepool {
        try {
            snap::warmup("models");
            int failed = run(@"clockwise",1,Layout::Card);
            failed += run(@"counterclockwise",-1,Layout::Card);
            failed += run(@"clockwise-bare",1,Layout::Bare);
            failed += run(@"counterclockwise-bare",-1,Layout::Bare);
            failed += run(@"stacked",0,Layout::Card);
            failed += run(@"stacked-bare",0,Layout::Bare);
            for (NSString* type in @[@"birth-day", @"birth-month", @"birth-unlabelled"]) {
                NSString* value = [type isEqualToString:@"birth-day"] ? @"2000 年 1 月 1 日" : @"2000-01";
                Layout layout = Layout::Card;
                if ([type isEqualToString:@"birth-unlabelled"]) {
                    layout = Layout::Bare;
                    value = @"2000-01-01";
                }
                failed += run(type,0,layout,value);
                failed += run([type stringByAppendingString:@"-clockwise"],1,layout,value);
                failed += run([type stringByAppendingString:@"-counterclockwise"],-1,layout,value);
            }
            failed += run(@"birth-form",0,Layout::Form,@"2000-01-01");
            for (int turn : {0,1,-1}) {
                NSString* name = [NSString stringWithFormat:@"profile-%d",turn];
                failed += run(name,turn,Layout::Profile,@"2000 年   1 月   1 日");
                NSString* portrait = [NSString stringWithFormat:@"portrait-%d",turn];
                failed += run(portrait,turn,Layout::Portrait,@"2000 年   1 月   1 日");
            }
            return failed ? 1 : 0;
        } catch (const std::exception& error) {
            fprintf(stderr,"%s\n",error.what());
            return 2;
        }
    }
}
