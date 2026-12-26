#import "../mac/MenuIcon.h"
#include <vector>

// Redraw the menu cat at each native resolution, with a mint app tile.
static NSData *image(int size, bool inset) {
    auto s = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    auto c = CGBitmapContextCreate(nullptr, size, size, 8, 0, s, kCGImageAlphaPremultipliedLast);
    CGContextScaleCTM(c, size / 1024., size / 1024.);
    if (inset) {
        CGContextTranslateCTM(c, 90, 90);
        CGContextScaleCTM(c,.824,.824);
    }
    CGRect tile = CGRectMake(0, 0, 1024, 1024);
    auto path = CGPathCreateWithRoundedRect(tile, 228, 228, nullptr);
    CGContextAddPath(c, path);
    CGContextClip(c);
    CGFloat colors[] = {.81,1,.93,1, .53,.97,.84,1, .28,.83,.70,1};
    auto gradient = CGGradientCreateWithColorComponents(s, colors, nullptr, 3);
    CGContextDrawLinearGradient(c, gradient, CGPointMake(470,1024), CGPointMake(554,0),
                                kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    CGGradientRelease(gradient);
    CGContextAddPath(c, path);
    CGContextSetLineWidth(c, 10);
    CGContextSetRGBStrokeColor(c, 1, 1, 1, .37);
    CGContextStrokePath(c);
    CGPathRelease(path);

    // Slightly larger silhouette on small Finder and Explorer icons.
    CGFloat scale = size <= 32 ? 44 : 41;
    CGContextTranslateCTM(c, 512-10*scale, 512+9*scale);
    CGContextScaleCTM(c, scale, -scale);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:c flipped:YES];
    ShadeDrawCat([NSColor colorWithSRGBRed:.058 green:.066 blue:.092 alpha:1],
                 [NSColor colorWithSRGBRed:1 green:1 blue:.985 alpha:1]);
    [NSGraphicsContext restoreGraphicsState];

    CGImageRef cg = CGBitmapContextCreateImage(c);
    auto rep = [[NSBitmapImageRep alloc] initWithCGImage:cg];
    auto bytes = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    CGImageRelease(cg);
    CGContextRelease(c);
    CGColorSpaceRelease(s);
    return bytes;
}

static void appendLE(NSMutableData* data, uint32_t value, int count) {
    [data appendBytes:&value length:count];
}

int main() {
    @autoreleasepool {
        for (int size : {16,32,128,256,512}) {
            for (int ratio : {1,2}) {
                auto name = [NSString stringWithFormat:@"build/SnapShade.iconset/icon_%dx%d%@.png",
                    size, size, ratio==2?@"@2x":@""];
                if (![image(size*ratio,true) writeToFile:name atomically:YES]) return 1;
            }
        }
        NSMutableData *ico = [NSMutableData data], *body = [NSMutableData data];
        std::vector<int> sizes{16,20,24,32,40,48,64,128,256};
        appendLE(ico,0,2);
        appendLE(ico,1,2);
        appendLE(ico,(int)sizes.size(),2);
        for (int size : sizes) {
            auto png = image(size,false);
            appendLE(ico,size,1);
            appendLE(ico,size,1);
            appendLE(ico,0,2);
            appendLE(ico,1,2);
            appendLE(ico,32,2);
            appendLE(ico,(uint32_t)png.length,4);
            appendLE(ico,(uint32_t)(6+sizes.size()*16+body.length),4);
            [body appendData:png];
        }
        [ico appendData:body];
        return [ico writeToFile:@"windows/SnapShade.ico" atomically:YES] ? 0 : 1;
    }
}
