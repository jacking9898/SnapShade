#import <Cocoa/Cocoa.h>
#include "Annotation.hpp"

namespace {
NSColor *markColor() {
    return [NSColor colorWithSRGBRed:1 green:.31 blue:.31 alpha:1];
}

// The caller sets up a flipped, clipped context in source pixel coordinates.
void drawMark(const snap::Annotation &mark) {
    if (!mark.visible()) return;
    auto point = [](snap::Point p) { return NSMakePoint(p.x, p.y); };
    NSPoint a = point(mark.points.front()), b = point(mark.points.back());
    NSRect box = NSMakeRect(MIN(a.x,b.x), MIN(a.y,b.y), fabs(a.x-b.x), fabs(a.y-b.y));
    [markColor() set];
    NSBezierPath *path;
    switch (mark.kind) {
        case snap::Mark::Rectangle:
            path = [NSBezierPath bezierPathWithRect:box];
            break;
        case snap::Mark::Ellipse:
            path = [NSBezierPath bezierPathWithOvalInRect:box];
            break;
        case snap::Mark::Arrow: {
            auto arrow = mark.arrow();
            path = [NSBezierPath bezierPath];
            [path moveToPoint:point(arrow.front())];
            for (size_t i = 1; i < arrow.size(); ++i) [path lineToPoint:point(arrow[i])];
            [path fill];
            return;
        }
        case snap::Mark::Pen:
            path = [NSBezierPath bezierPath];
            [path moveToPoint:a];
            for (size_t i = 1; i < mark.points.size(); ++i) [path lineToPoint:point(mark.points[i])];
            path.lineCapStyle = NSLineCapStyleRound;
            break;
        case snap::Mark::Text: {
            NSString *text = [[NSString alloc] initWithCharacters:(const unichar *)mark.text.data()
                                                           length:mark.text.size()];
            [text drawAtPoint:a withAttributes:@{
                NSFontAttributeName:[NSFont boldSystemFontOfSize:mark.width*5],
                NSForegroundColorAttributeName:markColor()
            }];
            return;
        }
        case snap::Mark::Mask: return;
    }
    path.lineJoinStyle = NSLineJoinStyleRound;
    path.lineWidth = mark.width;
    [path stroke];
}
}
