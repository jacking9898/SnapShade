// All values are fictional. The invalid district prefix cannot identify anyone.
// Only the explicit --write-fixtures option saves the generated test cards.
#import <Cocoa/Cocoa.h>
#include "Card.hpp"
#include <algorithm>
#include <cassert>
#include <cstdio>
#include <stdexcept>

namespace {
void text(NSString* value, int x, int y, int size, NSColor* color) {
    auto font = [NSFont monospacedSystemFontOfSize:size weight:NSFontWeightRegular];
    [value drawAtPoint:NSMakePoint(x,y)
        withAttributes:@{NSFontAttributeName:font, NSForegroundColorAttributeName:color}];
}

int run(int turn, int rows, double scale, bool desktop = false, bool writeFixture = false) {
    constexpr int cardWidth = 1184, cardHeight = 752;
    const int width = desktop ? 2560 : (turn ? 900 : 1440);
    const int height = desktop ? 1600 : (turn ? 1440 : 900);
    std::vector<uint8_t> image(width*height*4);
    auto space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    auto ctx = CGBitmapContextCreate(image.data(),width,height,8,width*4,space,
        uint32_t(kCGImageAlphaPremultipliedFirst) | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    if (!ctx) throw std::runtime_error("Card bitmap allocation failed");
    [NSGraphicsContext saveGraphicsState];
    CGContextTranslateCTM(ctx,0,height);
    CGContextScaleCTM(ctx,1,-1);
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:YES];
    [[NSColor colorWithWhite:.94 alpha:1] setFill];
    NSRectFill(NSMakeRect(0,0,width,height));
    auto green = [NSColor colorWithSRGBRed:.07 green:.49 blue:.14 alpha:1];
    text(@"订单日期   2025-01-17",28,14,22,green);
    CGContextTranslateCTM(ctx,width/2,height/2);
    CGContextRotateCTM(ctx,turn*M_PI_2);
    CGContextScaleCTM(ctx,scale,scale);
    CGContextTranslateCTM(ctx,-cardWidth/2,-cardHeight/2);
    [NSColor.whiteColor setFill];
    NSRectFill(NSMakeRect(0,0,cardWidth,cardHeight));
    auto blue = [NSColor colorWithSRGBRed:.14 green:.39 blue:.63 alpha:1];
    auto label = [&](NSString* first, NSString* last, int y) {
        text(first,76,y,36,blue);
        text(last,139,y,36,blue);
    };
    label(@"姓",@"名",115);
    text(desktop ? @"小黑" : @"小黑猫",218,112,40,NSColor.blackColor);
    label(@"性",@"别",203);
    text(@"女       民 族   汉",218,203,36,blue);
    label(@"出",@"生",296);
    text(@"2000 年   1 月   1 日",218,293,36,NSColor.blackColor);
    label(@"住",@"址",390);
    text(@"虚构省示例市云朵区测试街",218,387,38,NSColor.blackColor);
    text(rows == 2 ? @"星光路8号" : @"星光路8号样例小区",218,447,38,NSColor.blackColor);
    if (rows == 3) text(@"7室",218,507,38,NSColor.blackColor);
    text(@"公民身份号码",76,640,37,blue);
    text(@"00000020000101321X",372,632,53,NSColor.blackColor);
    text(@"合成样本",846,405,34,green);
    [NSGraphicsContext restoreGraphicsState];
    if (writeFixture) {
        auto sample = CGBitmapContextCreateImage(ctx);
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:sample];
        CGImageRelease(sample);
        NSString *path = [NSString stringWithFormat:@"build/card-%d.png", turn];
        if (![[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
                writeToFile:path atomically:YES]) throw std::runtime_error("Could not write test card");
    }
    CGContextRelease(ctx);

    auto result = snap::detect(image.data(),width,height,width*4);
    std::vector<uint8_t> mask(width*height);
    for (auto b : result.boxes) {
        if (b.x < 0 || b.y < 0 || b.w <= 0 || b.h <= 0 || b.x+b.w > width || b.y+b.h > height)
            throw std::runtime_error("Invalid mask bounds");
        for (int y=b.y; y<b.y+b.h; ++y) std::fill_n(mask.begin()+y*width+b.x,b.w,1);
    }
    // Compare complete ink coverage, including the first and last characters
    // of every line. A mask over the middle of a value does not pass.
    struct Field {
        const char* name;
        int top, bottom;
        int ink = 0, missed = 0, left = cardWidth, right = -1;
    };
    std::vector<Field> fields = {{"name",90,190}, {"birth",270,370}, {"address1",380,445},
                                 {"address2",445,505}};
    if (rows == 3) fields.push_back({"address3",505,580});
    fields.push_back({"id",610,720});
    int ordinary = 0, covered = 0;
    for (int i=0; i<width*height; ++i) {
        auto p = image.data()+4*i;
        if (p[1] > p[2]+55 && p[1] > p[0]+55) {
            ++ordinary;
            covered += mask[i];
        }
        // Only neutral ink belongs to a value. The anti-aliased edges of
        // the green and blue controls can be dark, but are never neutral.
        if (p[0] >= 220 || p[0] != p[1] || p[0] != p[2]) continue;
        double dy = turn ? -turn*(i%width+.5-width/2) : i/width+.5-height/2;
        double y = cardHeight/2 + dy/scale;
        for (auto& f : fields) if (y >= f.top && y < f.bottom) {
            ++f.ink;
            if (!mask[i]) {
                ++f.missed;
                double dx = turn ? turn*(i/width+.5-height/2) : i%width+.5-width/2;
                int x = int(cardWidth/2 + dx/scale);
                f.left = std::min(f.left,x);
                f.right = std::max(f.right,x);
            }
        }
    }
    if (!ordinary) throw std::runtime_error("Missing unrelated text");
    bool failed = covered != 0;
    printf("card %dx%d turn=%d rows=%d scale=%.2f %.1f ms missed",
           width,height,turn,rows,scale,result.milliseconds);
    for (auto f : fields) {
        if (!f.ink) throw std::runtime_error("Missing synthetic field");
        printf(" %s=%d/%d",f.name,f.missed,f.ink);
        if (f.missed) printf("[x=%d..%d]",f.left,f.right);
        failed |= f.missed != 0;
    }
    printf(" ordinary covered=%d/%d\n",covered,ordinary);
    if (failed) for (auto b : result.boxes) printf("  mask %d,%d %dx%d\n",b.x,b.y,b.w,b.h);
    return failed;
}

// Exercise the small-photo fallback independently of the model. Even if
// recognition produced no name or address glyphs, the four printed labels
// must line up with the ID title. Neither cue may trigger masking alone.
void checkLayout() {
    constexpr int w=560, h=360;
    std::vector<uint8_t> frame(w*h*4,255);
    snap::Image image{frame.data(),w,h,w*4};
    snap::OcrLine id{{40,288,120,28},"公民身份号码",{}};
    std::vector<snap::Rect> masks;
    snap::protectCardFields(masks,{id},{},image);
    assert(masks.empty());
    for (int j=0;j<4;++j) {
        for (int x : {40,66}) for (int i=x;i<x+13;++i) {
            for (int y=70+40*j;y<84+40*j;++y) {
                auto pixel = frame.data()+(y*w+i)*4;
                pixel[0]=170; pixel[1]=115; pixel[2]=50;
            }
        }
    }
    snap::protectCardFields(masks,{{id.box,"普通文字标题",{}}},{},image);
    assert(masks.empty());
    id.text="公民·身份号";
    masks.push_back({103,218,160,15});
    snap::protectCardFields(masks,{id},{},image);
    assert(masks.size()==4);
    auto covered = [&](int x,int y) {
        return std::any_of(masks.begin(),masks.end(),[&](auto r) {
            return x>=r.x && x<r.x+r.w && y>=r.y && y<r.y+r.h;
        });
    };
    assert(covered(110,77) && covered(110,157));
    assert(covered(110,197) && covered(110,222) && covered(110,248));
    assert(!covered(110,117) && !covered(440,197));
}
} // namespace

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        try {
            checkLayout();
            bool writeFixtures = argc == 2 && std::string(argv[1]) == "--write-fixtures";
            snap::warmup("models");
            int failed = 0;
            for (int turn : {0,1,-1}) {
                failed += run(turn,2,1);
                failed += run(turn,3,.75,false,writeFixtures);
            }
            // In a full desktop capture, the detector shrinks the image.
            // Two-character names and separated labels become short strips.
            failed += run(1,2,.62,true);
            failed += run(1,3,.75,true);
            failed += run(-1,3,.60,true);
            return failed ? 1 : 0;
        } catch (const std::exception& e) {
            fprintf(stderr,"%s\n",e.what());
            return 2;
        }
    }
}
