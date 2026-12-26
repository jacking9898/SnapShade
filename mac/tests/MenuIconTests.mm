#import "../MenuIcon.h"
#include <cassert>

// Exercise the same template as the status button without adding a menu item.
static NSBitmapImageRep *render(NSImage *icon, int scale, bool preview) {
    int w = preview ? 68 : 20, h = preview ? 26 : 18;
    auto bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nullptr
        pixelsWide:w*scale pixelsHigh:h*scale bitsPerSample:8 samplesPerPixel:4
        hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
        bytesPerRow:0 bitsPerPixel:0];
    assert(bitmap);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
    CGContextScaleCTM(NSGraphicsContext.currentContext.CGContext, scale, scale);
    NSRectFillUsingOperation(NSMakeRect(0,0,w,h), NSCompositingOperationClear);
    [icon drawAtPoint:preview ? NSMakePoint(7,4) : NSZeroPoint fromRect:NSZeroRect
            operation:NSCompositingOperationSourceOver fraction:1];
    if (preview) {
        [icon drawAtPoint:NSMakePoint(41,4) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
        [NSColor.whiteColor setFill];
        NSRectFillUsingOperation(NSMakeRect(34,0,34,h), NSCompositingOperationSourceIn);
        [[NSColor colorWithWhite:.95 alpha:1] setFill];
        NSRectFillUsingOperation(NSMakeRect(0,0,34,h), NSCompositingOperationDestinationOver);
        [[NSColor colorWithWhite:.14 alpha:1] setFill];
        NSRectFillUsingOperation(NSMakeRect(34,0,34,h), NSCompositingOperationDestinationOver);
    }
    [NSGraphicsContext restoreGraphicsState];
    return bitmap;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
        NSImage *icon = ShadeMenuIcon();
        assert(icon.isTemplate && NSEqualSizes(icon.size, NSMakeSize(20,18)));
        assert(icon.accessibilityDescription.length);
        for (int scale = 1; scale <= 2; ++scale) {
            auto bitmap = render(icon, scale, false);
            auto alpha = [&](int x, int y) {
                NSUInteger components[4] = {};
                [bitmap getPixel:components atX:x*scale y:y*scale];
                return components[3];
            };
            // Empty corners, ears above the brow, opaque forehead and pupils,
            // clear space in both eyes, with no enclosing square.
            assert(alpha(0,0) == 0 && alpha(19,17) == 0 && alpha(10,1) == 0);
            assert(alpha(2,2) > 160 && alpha(17,2) > 160 && alpha(10,5) > 220);
            assert(alpha(4,10) < 80 && alpha(15,10) < 80);
            assert(alpha(7,10) > 180 && alpha(12,10) > 180);
        }
        if (argc == 2) {
            auto preview = render(icon, 6, true);
            NSData *png = [preview representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
            assert([png writeToFile:@(argv[1]) atomically:YES]);
        }
        puts("Menu icon tests passed");
    }
}
