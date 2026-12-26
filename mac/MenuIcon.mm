#import "MenuIcon.h"
#include <initializer_list>

void ShadeDrawCat(NSColor *ink, NSColor *details) {
    NSBezierPath *face = [NSBezierPath bezierPath];
    face.windingRule = NSWindingRuleEvenOdd;
    [face moveToPoint:{1.4, 1.75}];
    [face curveToPoint:{2.55, 1.1} controlPoint1:{1.4, 1.1} controlPoint2:{1.88, .8}];
    [face curveToPoint:{7.1, 3.9} controlPoint1:{4.15, 1.65} controlPoint2:{5.85, 2.75}];
    [face curveToPoint:{12.9, 3.9} controlPoint1:{8.95, 3.4} controlPoint2:{11.05, 3.4}];
    [face curveToPoint:{17.45, 1.1} controlPoint1:{14.15, 2.75} controlPoint2:{15.85, 1.65}];
    [face curveToPoint:{18.6, 1.75} controlPoint1:{18.12, .8} controlPoint2:{18.6, 1.1}];
    [face curveToPoint:{18, 7.5} controlPoint1:{18.72, 3.45} controlPoint2:{18.46, 5.84}];
    [face curveToPoint:{10, 17} controlPoint1:{20.5, 13.8} controlPoint2:{15.9, 17}];
    [face curveToPoint:{2, 7.5} controlPoint1:{4.1, 17} controlPoint2:{-.5, 13.8}];
    [face curveToPoint:{1.4, 1.75} controlPoint1:{1.54, 5.84} controlPoint2:{1.28, 3.45}];
    [face closePath];
    if (details) {
        [details setFill];
        [face fill];
    }

    for (CGFloat side : {-1., 1.}) {
        CGFloat x = 10 + side*3.55;
        [face appendBezierPathWithOvalInRect:NSMakeRect(x-2.95, 6.9, 5.9, 6.6)];
        [face appendBezierPathWithOvalInRect:NSMakeRect(x-side*.4-1.25, 8.7, 2.5, 3.2)];
    }
    [face moveToPoint:{8.1, 14.25}];
    [face curveToPoint:{9, 14.2} controlPoint1:{8.1, 13.69} controlPoint2:{8.94, 13.69}];
    [face curveToPoint:{9.6, 14.1} controlPoint1:{9.08, 14.86} controlPoint2:{9.55, 14.86}];
    [face curveToPoint:{10.4, 14.1} controlPoint1:{9.65, 13.6} controlPoint2:{10.35, 13.6}];
    [face curveToPoint:{11, 14.2} controlPoint1:{10.45, 14.86} controlPoint2:{10.92, 14.86}];
    [face curveToPoint:{11.9, 14.25} controlPoint1:{11.06, 13.69} controlPoint2:{11.9, 13.69}];
    [face curveToPoint:{10, 15.22} controlPoint1:{11.9, 15.34} controlPoint2:{10.92, 15.95}];
    [face curveToPoint:{8.1, 14.25} controlPoint1:{9.08, 15.95} controlPoint2:{8.1, 15.34}];
    [face closePath];
    [ink setFill];
    [face fill];
    NSBezierPath *whiskers = [NSBezierPath bezierPath];
    whiskers.lineWidth = .95;
    whiskers.lineCapStyle = NSLineCapStyleRound;
    for (CGFloat side : {-1., 1.}) {
        [whiskers moveToPoint:{10+side*7.85, 10.65}];
        [whiskers lineToPoint:{10+side*9.45, 10.4}];
        [whiskers moveToPoint:{10+side*7.65, 12.2}];
        [whiskers lineToPoint:{10+side*9.1, 12.85}];
    }
    [ink setStroke];
    [whiskers stroke];
}

NSImage *ShadeMenuIcon(void) {
    // Use the alpha channel for the eyes so the system can tint the entire
    // image when the menu bar changes appearance or the menu opens.
    NSImage *icon = [NSImage imageWithSize:NSMakeSize(20, 18) flipped:YES drawingHandler:^BOOL(NSRect) {
        ShadeDrawCat(NSColor.blackColor, nil);
        return YES;
    }];
    [icon setTemplate:YES];
    icon.accessibilityDescription = @"SnapShade";
    return icon;
}
