#import "Canvas.h"
#import "Localization.h"
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include "SnapShade.hpp"
#include "Sticker.hpp"
#include <algorithm>
#include <cstring>
#include <memory>
#include <variant>

namespace {
dispatch_queue_t worker() {
    static dispatch_queue_t queue = dispatch_queue_create("dev.snapshade.scan",
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
    return queue;
}

bool ready = false; // Accessed only on worker().

struct Frame {
    CGImageRef image;
    int width, height;
    explicit Frame(CGImageRef source)
        : image(CGImageRetain(source)), width((int)CGImageGetWidth(source)),
          height((int)CGImageGetHeight(source)) {}
    ~Frame() { CGImageRelease(image); }
    Frame(const Frame &) = delete;

    // ScreenCaptureKit can supply the exact packed sRGB layout the detector
    // consumes. Reject compressed, padded and differently ordered sources.
    NSData *packedBGRA() const {
        CGColorSpaceRef space = CGImageGetColorSpace(image);
        CFStringRef name = space ? CGColorSpaceGetName(space) : nullptr;
        CGImageAlphaInfo alpha = CGImageGetAlphaInfo(image);
        if (!name || !CFEqual(name, kCGColorSpaceSRGB) || CGImageGetUTType(image) ||
            CGImageGetDecode(image) || CGImageGetBitsPerComponent(image) != 8 ||
            CGImageGetBitsPerPixel(image) != 32 || CGImageGetBytesPerRow(image) != size_t(width)*4 ||
            (CGImageGetBitmapInfo(image) & kCGBitmapByteOrderMask) != kCGBitmapByteOrder32Little ||
            (alpha != kCGImageAlphaPremultipliedFirst && alpha != kCGImageAlphaNoneSkipFirst)) return nil;
        CGDataProviderRef provider = CGImageGetDataProvider(image);
        NSData *data = provider ? CFBridgingRelease(CGDataProviderCopyData(provider)) : nil;
        return data.length == size_t(width)*height*4 ? data : nil;
    }

    std::unique_ptr<snap::Result> scan() const {
        if (!ready) return {};
        try {
            if (NSData *data = packedBGRA()) {
                auto bytes = static_cast<const uint8_t*>(data.bytes);
                return std::make_unique<snap::Result>(snap::detect(bytes, width, height, width * 4));
            }
            std::vector<uint8_t> pixels(size_t(width) * height * 4);
            CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
            CGContextRef context = CGBitmapContextCreate(pixels.data(), width, height, 8,
                width * 4, space, kCGBitmapByteOrder32Little | (uint32_t)kCGImageAlphaPremultipliedFirst);
            CGColorSpaceRelease(space);
            if (!context) return {};
            CGContextDrawImage(context, CGRectMake(0, 0, width, height), image);
            CGContextRelease(context);
            return std::make_unique<snap::Result>(snap::detect(pixels.data(), width, height, width * 4));
        } catch (const std::exception &) {
            return {};
        }
    }
};

struct Mask {
    CGRect pixels;
    bool manual = false;
};

struct Edit {
    size_t index;
    Mask previous;
    enum Kind { changed, added, removed } kind = changed;
};

enum Handle { top = 1, left = 2, bottom = 4, right = 8 };
enum Tool { undoTool, reselectTool, saveTool, cancelTool, copyTool };

// Hit test once on mouse-down. Crossing a mask or the crop boundary during
// a drag never changes what the user grabbed.
enum class Action { none, select, crop, draw, mask };
struct Hit {
    Action action = Action::none;
    size_t index = SIZE_MAX;
    int edges = 0;
    bool cropping() const { return action == Action::select || action == Action::crop; }
};

int edgesAt(NSPoint point, NSRect rect, CGFloat reach) {
    CGFloat x = MIN(reach, NSWidth(rect)/4), y = MIN(reach, NSHeight(rect)/4);
    int edges = 0;
    if (point.x <= NSMinX(rect)+x) edges |= left;
    else if (point.x >= NSMaxX(rect)-x) edges |= right;
    if (point.y <= NSMinY(rect)+y) edges |= top;
    else if (point.y >= NSMaxY(rect)-y) edges |= bottom;
    return edges;
}

NSCursor *cursorFor(Hit hit, bool dragging) {
    if (hit.edges) {
        if (@available(macOS 15.0, *)) {
            return [NSCursor frameResizeCursorFromPosition:static_cast<NSCursorFrameResizePosition>(hit.edges)
                                               inDirections:NSCursorFrameResizeDirectionsAll];
        }
        return hit.edges & (left|right) ? NSCursor.resizeLeftRightCursor : NSCursor.resizeUpDownCursor;
    }
    switch (hit.action) {
        case Action::crop: case Action::mask:
            return dragging ? NSCursor.closedHandCursor : NSCursor.openHandCursor;
        case Action::none: return NSCursor.arrowCursor;
        default: return NSCursor.crosshairCursor;
    }
}

// Rasterize against transparent pixels, never against the original frame.
// Only completed, reusable sizes should occupy the per-canvas cache.
id stickerImage(NSCache<NSValue *, id> *cache, CGSize size, snap::Rect bounds) {
    NSValue *key = cache ? [NSValue valueWithSize:size] : nil;
    id image = [cache objectForKey:key];
    if (image) return image;
    int w = bounds.w, h = bounds.h;
    snap::Rect core{-bounds.x, -bounds.y, (int)size.width, (int)size.height};
    if (core.x < 0 || core.y < 0 || core.x+core.w > w || core.y+core.h > h) return nil;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef surface = CGBitmapContextCreate(nullptr, w, h, 8, w*4, space,
        kCGBitmapByteOrder32Little | (uint32_t)kCGImageAlphaPremultipliedFirst);
    CGColorSpaceRelease(space);
    if (!surface) return nil;
    try {
        auto bgra = static_cast<uint8_t *>(CGBitmapContextGetData(surface));
        std::memset(bgra, 0, size_t(w)*h*4);
        snap::drawSticker(bgra, w, h, w*4, core);
        bool opaque = true;
        for (int y = core.y; opaque && y < core.y+core.h; ++y) {
            const uint8_t *row = bgra + size_t(y)*w*4;
            for (int x = core.x; x < core.x+core.w; ++x) {
                if (row[x*4+3] != 255) { opaque = false; break; }
            }
        }
        if (opaque) image = CFBridgingRelease(CGBitmapContextCreateImage(surface));
    } catch (...) {
        // A failed drawing must fall back to opaque black.
    }
    CGContextRelease(surface);
    size_t cost = size_t(w)*h*4;
    if (cache && image && cost <= cache.totalCostLimit) [cache setObject:image forKey:key cost:cost];
    return image;
}

void cover(CGContextRef context, NSCache<NSValue *, id> *cache, CGRect area, CGSize pixels, bool flipped) {
    if (CGRectIsEmpty(area) || pixels.width <= 0 || pixels.height <= 0) return;
    auto bounds = snap::stickerBounds({0, 0, (int)pixels.width, (int)pixels.height});
    CGFloat sx = area.size.width/pixels.width, sy = area.size.height/pixels.height;
    // AppKit's canvas is top-down, whereas the PNG bitmap is bottom-up.
    CGFloat dy = flipped ? bounds.y : pixels.height - bounds.y - bounds.h;
    CGRect outer = CGRectMake(area.origin.x + bounds.x*sx, area.origin.y + dy*sy,
                              bounds.w*sx, bounds.h*sy);
    if (!CGRectIntersectsRect(outer, CGContextGetClipBoundingBox(context))) return;
    CGContextSaveGState(context);
    id sticker = stickerImage(cache, pixels, bounds);
    if (sticker) {
        area = outer;
        if (flipped) {
            CGContextTranslateCTM(context, area.origin.x, CGRectGetMaxY(area));
            CGContextScaleCTM(context, 1, -1);
            area.origin = CGPointZero;
        }
        CGContextDrawImage(context, area, (__bridge CGImageRef)sticker);
    } else {
        CGContextSetRGBFillColor(context, 0, 0, 0, 1);
        CGContextFillRect(context, area);
    }
    CGContextRestoreGState(context);
}

enum class Output { none, copy, save };

NSColor *mint() { return [NSColor colorWithSRGBRed:.40 green:.96 blue:.78 alpha:1]; }
NSColor *ink() { return [NSColor colorWithSRGBRed:.065 green:.085 blue:.11 alpha:1]; }
NSColor *quiet() { return [NSColor colorWithWhite:1 alpha:.78]; }
NSColor *green() { return [NSColor colorWithSRGBRed:.015 green:.53 blue:.33 alpha:1]; }

NSRect span(NSPoint start, NSPoint end) {
    return NSMakeRect(MIN(start.x, end.x), MIN(start.y, end.y),
                      fabs(start.x - end.x), fabs(start.y - end.y));
}

void badge(NSRect box, CGFloat radius, bool light = false) {
    NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:box xRadius:radius yRadius:radius];
    [NSGraphicsContext saveGraphicsState];
    NSShadow *shadow = [NSShadow new];
    shadow.shadowColor = [NSColor colorWithWhite:0 alpha:.32];
    shadow.shadowBlurRadius = 12;
    shadow.shadowOffset = NSMakeSize(0, -2);
    [shadow set];
    [(light ? NSColor.whiteColor : [ink() colorWithAlphaComponent:.97]) setFill];
    [p fill];
    [NSGraphicsContext restoreGraphicsState];
    [[NSColor colorWithWhite:light ? 0 : 1 alpha:light ? .08 : .18] setStroke];
    p.lineWidth = 1;
    [p stroke];
}

NSString *editorText(NSString *key) { return ShadeText(key, @"Editor"); }

CGFloat labelWidth(NSString *text, CGFloat size) {
    auto font = [NSFont systemFontOfSize:size weight:NSFontWeightMedium];
    return ceil([text sizeWithAttributes:@{NSFontAttributeName:font}].width);
}

void label(NSString *text, NSRect box, NSColor *color, CGFloat size) {
    if (NSWidth(box) <= 0) return;
    NSDictionary *attrs = @{NSFontAttributeName:[NSFont systemFontOfSize:size weight:NSFontWeightMedium],
                            NSForegroundColorAttributeName:color};
    NSSize s = [text sizeWithAttributes:attrs];
    if (s.width > NSWidth(box)) {
        CGFloat fitted = size * NSWidth(box)/s.width;
        attrs = @{NSFontAttributeName:[NSFont systemFontOfSize:fitted weight:NSFontWeightMedium],
                  NSForegroundColorAttributeName:color};
        s = [text sizeWithAttributes:attrs];
    }
    [text drawAtPoint:NSMakePoint(round(NSMidX(box) - s.width/2), round(NSMidY(box) - s.height/2))
        withAttributes:attrs];
}

NSData *png(CGImageRef image) {
    if (!image) return nil;
    NSMutableData *bytes = [NSMutableData data];
    CGImageDestinationRef target = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)bytes,
        (__bridge CFStringRef)UTTypePNG.identifier, 1, nullptr);
    if (!target) return nil;
    CGImageDestinationAddImage(target, image, nullptr);
    BOOL ok = CGImageDestinationFinalize(target);
    CFRelease(target);
    return ok ? bytes : nil;
}
}

void PrepareRecognizer(void) {
    NSString *path = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"models"];
    dispatch_async(worker(), ^{
        try {
            if (path) {
                snap::warmup(path.fileSystemRepresentation);
                ready = true;
            }
        } catch (const std::exception &) {
            ready = false;
        }
    });
}

void FinishRecognizer(void) {
    // The queue may still hold a canceled scan when the panel closes.
    // Its completions dispatch asynchronously to the main thread.
    dispatch_sync(worker(), ^{ ready = false; });
}

@implementation ShadePanel
- (BOOL)canBecomeKeyWindow { return YES; }
@end

// Real NSButtons retain keyboard focus rings, accessibility labels and hit testing.
@interface ShadeButton : NSButton
@property BOOL primary;
@property (copy) NSString *symbol;
@end

@implementation ShadeButton
- (void)drawRect:(NSRect)dirtyRect {
    NSRect r = NSInsetRect(self.bounds, 1, 1);
    BOOL pressed = self.cell.isHighlighted;
    NSColor *fill = self.primary ? [green() colorWithAlphaComponent:pressed ? .75 : 1] :
        [green() colorWithAlphaComponent:pressed ? .18 : 0];
    if (!self.enabled) fill = self.primary ? [NSColor colorWithWhite:.90 alpha:1] : NSColor.clearColor;
    [fill setFill];
    [[NSBezierPath bezierPathWithRoundedRect:r xRadius:7 yRadius:7] fill];
    NSColor *text = self.primary ? NSColor.whiteColor : ink();
    if (!self.enabled) text = [ink() colorWithAlphaComponent:.30];
    NSImageSymbolConfiguration *config = [NSImageSymbolConfiguration
        configurationWithPointSize:15 weight:self.primary ? NSFontWeightBold : NSFontWeightMedium];
    config = [config configurationByApplyingConfiguration:
        [NSImageSymbolConfiguration configurationWithPaletteColors:@[text]]];
    NSImage *icon = [[NSImage imageWithSystemSymbolName:self.symbol accessibilityDescription:nil]
        imageWithSymbolConfiguration:config];
    CGFloat titleWidth = self.title.length ? labelWidth(self.title, 13) + 5 : 0;
    CGFloat x = round(NSMidX(r) - (icon.size.width+titleWidth)/2);
    [icon drawInRect:NSMakeRect(x, round(NSMidY(r)-icon.size.height/2), icon.size.width, icon.size.height)
            fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
    if (titleWidth) label(self.title, NSMakeRect(x+icon.size.width+5, NSMinY(r), titleWidth-5, NSHeight(r)), text, 13);
}
@end

@implementation ShadeCanvas {
    std::shared_ptr<Frame> _frame;
    NSRect _imageBox, _selection, _toolbar;
    NSArray<NSValue *> *_windowTargets;
    NSRect _windowPreview;
    NSPoint _start, _end;
    BOOL _done, _failed;
    Hit _drag, _hover;
    Output _pending;
    std::vector<Mask> _masks;
    std::vector<std::variant<Edit, NSRect>> _history;
    NSCache<NSValue *, id> *_stickers;
    NSArray<ShadeButton *> *_buttons;
    NSString *_status;
    CGFloat _statusWidth, _hintWidth, _copyWidth;
}

- (instancetype)initWithImage:(CGImageRef)image frame:(NSRect)frame {
    return [self initWithImage:image frame:frame inset:NSZeroSize];
}

- (instancetype)initWithImage:(CGImageRef)image frame:(NSRect)frame inset:(NSSize)margin {
    if ((self = [super initWithFrame:frame])) {
        _frame = std::make_shared<Frame>(image);
        _stickers = [NSCache new];
        _stickers.totalCostLimit = 8 * 1024 * 1024;
        CGFloat scale = MIN((frame.size.width-2*margin.width)/_frame->width,
                            (frame.size.height-2*margin.height)/_frame->height);
        NSSize size = NSMakeSize(_frame->width*scale, _frame->height*scale);
        _imageBox = NSMakeRect((frame.size.width-size.width)/2, (frame.size.height-size.height)/2,
                               size.width, size.height);
        self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        _buttons = @[
            [self button:@"" icon:@"arrow.uturn.backward" action:@selector(undo:) help:editorText(@"tool.undo")],
            [self button:@"" icon:@"rectangle.dashed" action:@selector(reselect:) help:editorText(@"tool.reselect")],
            [self button:@"" icon:@"square.and.arrow.down" action:@selector(save:) help:editorText(@"tool.save")],
            [self button:@"" icon:@"xmark" action:@selector(cancelOperation:) help:editorText(@"tool.cancel")],
            [self button:editorText(@"tool.copy") icon:@"checkmark" action:@selector(copy:) help:editorText(@"tool.copy.help")]
        ];
        _buttons[copyTool].primary = YES;
        // Reserve the widest localized hint up front, so moving the pointer
        // between targets never moves the buttons beneath it.
        _copyWidth = MAX(69., labelWidth(_buttons[copyTool].title, 13)+43);
        CGFloat space = MAX(0., NSWidth(self.bounds)-16-161-_copyWidth);
        _statusWidth = MAX(115., labelWidth([NSString stringWithFormat:editorText(@"status.counts"), 99u, 99u], 12)+16);
        for (NSString *key in @[@"status.failed", @"status.pending.copy", @"status.pending.save",
                                @"status.scanning", @"status.export.failed"])
            _statusWidth = MAX(_statusWidth, labelWidth(editorText(key), 12)+16);
        _statusWidth = MIN(space, _statusWidth);
        _hintWidth = 159;
        for (NSString *key in @[@"hint.crop.resize", @"hint.crop.move", @"hint.mask.resize",
                                @"hint.mask.move", @"hint.draw"])
            _hintWidth = MAX(_hintWidth, labelWidth(editorText(key), 12)+18);
        _hintWidth = space-_statusWidth >= .85*_hintWidth ? MIN(_hintWidth, space-_statusWidth) : 0;
        self.accessibilityLabel = editorText(@"canvas.accessibility");
        [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
            options:NSTrackingActiveAlways | NSTrackingInVisibleRect | NSTrackingCursorUpdate |
                    NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited owner:self userInfo:nil]];
    }
    return self;
}

- (ShadeButton *)button:(NSString *)title icon:(NSString *)icon action:(SEL)action help:(NSString *)help {
    ShadeButton *button = [ShadeButton new];
    button.title = title;
    button.symbol = icon;
    button.target = self;
    button.action = action;
    button.bordered = NO;
    button.toolTip = help;
    button.accessibilityLabel = help;
    button.hidden = YES;
    [self addSubview:button];
    return button;
}

- (BOOL)isOpaque { return YES; }
- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }

- (void)scan {
    __weak ShadeCanvas *view = self;
    auto source = _frame;
    dispatch_async(worker(), ^{
        @autoreleasepool {
            if (!view) return;
            std::shared_ptr<snap::Result> result = source->scan();
            dispatch_async(dispatch_get_main_queue(), ^{
                [view finish:result.get()];
            });
        }
    });
}

- (void)finish:(const snap::Result *)result {
    _failed = !result;
    _done = YES;
    if (result) {
        for (auto box : result->boxes) {
            if (box.w > 0 && box.h > 0) _masks.push_back({CGRectMake(box.x, box.y, box.w, box.h)});
        }
    }
    Output action = _pending;
    _pending = Output::none;
    [self refresh];
    if (!_failed && action != Output::none && _drag.action == Action::none) [self output:action];
}

// Keep the size badge outside the crop when space allows. It doubles as
// the move handle, leaving the empty interior available for new masks.
- (NSRect)sizeTag:(NSRect)region {
    CGFloat x = std::clamp(NSMinX(region), 6., MAX(6., NSWidth(self.bounds)-134));
    CGFloat y = NSMinY(region)-32;
    NSRect box = NSMakeRect(x, y, 128, 25);
    if (y < 6 || NSIntersectsRect(box, _toolbar)) {
        CGFloat sideY = MAX(6., NSMinY(region));
        if (NSMaxX(region)+142 <= NSWidth(self.bounds))
            return NSMakeRect(NSMaxX(region)+8, sideY, 128, 25);
        if (NSMinX(region) >= 142) return NSMakeRect(NSMinX(region)-136, sideY, 128, 25);
        box.origin.y = NSMaxY(region)+8;
        if (NSMaxY(box) > NSHeight(self.bounds)-6 || NSIntersectsRect(box, _toolbar)) {
            box.origin.x = MIN(x+10, MAX(6., NSWidth(self.bounds)-134));
            box.origin.y = NSMinY(region)+10;
        }
    }
    return box;
}

// At a shared edge the crop owns the outer four points. Shift the mask's
// grips inwards so both remain independently reachable.
- (NSRect)gripRect:(NSRect)area {
    NSRect inset = NSIntersectionRect(area, NSInsetRect(_selection, 8, 8));
    return NSWidth(inset) >= 12 && NSHeight(inset) >= 12 ? inset : area;
}

- (Hit)maskAt:(NSPoint)p {
    if (!NSPointInRect(p, _selection)) return {};
    Hit near;
    for (size_t i = _masks.size(); i > 0; --i) {
        const auto &mask = _masks[i-1];
        NSRect r = NSIntersectionRect([self points:mask.pixels], _selection);
        if (NSIsEmptyRect(r) || !NSPointInRect(p, NSInsetRect(r,-4,-4))) continue;
        Hit hit{Action::mask, i-1, edgesAt(p, [self gripRect:r], 5)};
        if (NSPointInRect(p,r)) return hit;
        if (near.action == Action::none) near = hit;
    }
    return near;
}

- (Hit)hitAt:(NSPoint)p {
    if (NSPointInRect(p, _toolbar)) return {};
    if (NSIsEmptyRect(_selection)) return {Action::select};
    if (NSPointInRect(p, [self sizeTag:_selection])) return {Action::crop};
    if (!NSPointInRect(p, NSInsetRect(_selection,-5,-5))) return {Action::select};
    int edges = edgesAt(p, _selection, 4);
    if (edges) return {Action::crop, SIZE_MAX, edges};
    Hit mask = [self maskAt:p];
    return mask.action == Action::none ? Hit{Action::draw} : mask;
}

- (void)updateHover:(Hit)hit {
    if (_hover.action == hit.action && _hover.index == hit.index && _hover.edges == hit.edges) return;
    for (Hit item : {_hover, hit}) {
        if (item.action == Action::mask && item.index < _masks.size())
            [self setNeedsDisplayInRect:NSInsetRect([self points:_masks[item.index].pixels], -6, -6)];
    }
    _hover = hit;
    [self setNeedsDisplayInRect:_toolbar];
}

// Hovering never commits a crop. Mouse-down latches the target even if a
// small amount of pointer jitter then takes the cursor over another window.
- (void)previewWindowAt:(NSPoint)p {
    if (!NSIsEmptyRect(_selection) || !_windowTargets.count) return;
    NSRect next = NSZeroRect;
    for (NSValue *value in _windowTargets) {
        NSRect window = value.rectValue;
        if (!NSMouseInRect(p, window, YES)) continue;
        next = [self points:[self pixels:window]];
        break;
    }
    if (!NSEqualRects(_windowPreview, next)) {
        _windowPreview = next;
        self.needsDisplay = YES;
    }
}

- (void)setWindowTargets:(NSArray<NSValue *> *)targets initialPointer:(NSPoint)pointer {
    _windowTargets = [targets copy];
    _windowPreview = NSZeroRect;
    [self previewWindowAt:pointer];
    self.needsDisplay = YES;
}

- (void)mouseMoved:(NSEvent *)event {
    if (_drag.action != Action::none) return;
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    [self previewWindowAt:point];
    Hit hit = [self hitAt:point];
    [self updateHover:hit];
    if (self.window.isVisible) [cursorFor(hit, false) set];
}

- (void)cursorUpdate:(NSEvent *)event { [self mouseMoved:event]; }
- (void)mouseEntered:(NSEvent *)event { [self mouseMoved:event]; }
- (void)mouseExited:(NSEvent *)event {
    if (_drag.action == Action::none && !NSIsEmptyRect(_windowPreview)) {
        _windowPreview = NSZeroRect;
        self.needsDisplay = YES;
    }
    [self updateHover:Hit{}];
}

// View, selection and model share a top-left origin. Round once in physical
// pixels, so the exported crop and the preview use the same mask boundaries.
- (CGRect)pixels:(NSRect)view {
    CGFloat scale = _frame->width / NSWidth(_imageBox);
    CGRect result = CGRectIntegral(CGRectMake((NSMinX(view) - NSMinX(_imageBox))*scale,
        (NSMinY(view) - NSMinY(_imageBox))*scale, NSWidth(view)*scale, NSHeight(view)*scale));
    return CGRectIntersection(result, CGRectMake(0, 0, _frame->width, _frame->height));
}

- (NSRect)points:(CGRect)rect {
    CGFloat scale = NSWidth(_imageBox) / _frame->width;
    return NSMakeRect(NSMinX(_imageBox) + rect.origin.x*scale, NSMinY(_imageBox) + rect.origin.y*scale,
                      rect.size.width*scale, rect.size.height*scale);
}

// Use identical crop and rounding for every drag frame and the final export.
- (CGRect)draftPixels {
    NSRect box = span(_start, _end);
    if (NSWidth(box) < 3 && NSHeight(box) < 3) return CGRectZero;
    // A perfectly horizontal or vertical stroke still covers one pixel.
    CGFloat pixel = NSWidth(_imageBox) / _frame->width;
    if (NSWidth(box) == 0) box.size.width = pixel;
    if (NSHeight(box) == 0) box.size.height = pixel;
    NSRect clipped = NSIntersectionRect(box, _selection);
    return NSIsEmptyRect(clipped) ? CGRectZero : [self pixels:clipped];
}

// Edits stay in source pixels until mouse-up. The crop never modifies
// masks, including portions temporarily outside it.
- (CGRect)adjustedPixels {
    bool crop = _drag.action == Action::crop;
    CGRect limit = crop ? CGRectMake(0, 0, _frame->width, _frame->height) : [self pixels:_selection];
    CGRect core = crop ? [self pixels:_selection] : _masks[_drag.index].pixels;
    // A click with slight trackpad movement should not reveal a strip of text.
    if (!crop && fabs(_end.x-_start.x) < 3 && fabs(_end.y-_start.y) < 3) return core;
    CGFloat scale = _frame->width / NSWidth(_imageBox);
    CGFloat dx = round((_end.x-_start.x)*scale), dy = round((_end.y-_start.y)*scale);
    if (!dx && !dy) return core;
    CGRect visible = CGRectIntersection(limit, core);
    if (!_drag.edges) {
        dx = std::clamp(dx, CGRectGetMinX(limit)-CGRectGetMinX(visible), CGRectGetMaxX(limit)-CGRectGetMaxX(visible));
        dy = std::clamp(dy, CGRectGetMinY(limit)-CGRectGetMinY(visible), CGRectGetMaxY(limit)-CGRectGetMaxY(visible));
        return CGRectOffset(core, dx, dy);
    }
    CGFloat x = CGRectGetMinX(core), y = CGRectGetMinY(core);
    CGFloat x2 = CGRectGetMaxX(core), y2 = CGRectGetMaxY(core);
    CGFloat w = crop ? MIN(ceil(3*scale), CGRectGetWidth(visible)) : 1;
    CGFloat h = crop ? MIN(ceil(3*scale), CGRectGetHeight(visible)) : 1;
    // Pulling outwards on an already clipped side must not discard the
    // hidden portion of a mask when the crop is later enlarged.
    if ((_drag.edges & left) && (dx > 0 || x >= CGRectGetMinX(limit)))
        x = std::clamp(CGRectGetMinX(visible)+dx, CGRectGetMinX(limit), CGRectGetMaxX(visible)-w);
    if ((_drag.edges & right) && (dx < 0 || x2 <= CGRectGetMaxX(limit)))
        x2 = std::clamp(CGRectGetMaxX(visible)+dx, CGRectGetMinX(visible)+w, CGRectGetMaxX(limit));
    if ((_drag.edges & top) && (dy > 0 || y >= CGRectGetMinY(limit)))
        y = std::clamp(CGRectGetMinY(visible)+dy, CGRectGetMinY(limit), CGRectGetMaxY(visible)-h);
    if ((_drag.edges & bottom) && (dy < 0 || y2 <= CGRectGetMaxY(limit)))
        y2 = std::clamp(CGRectGetMaxY(visible)+dy, CGRectGetMinY(visible)+h, CGRectGetMaxY(limit));
    return CGRectMake(x, y, x2-x, y2-y);
}

- (NSRect)region {
    if (!NSIsEmptyRect(_windowPreview)) return _windowPreview;
    if (_drag.action == Action::crop) return [self points:[self adjustedPixels]];
    if (_drag.action == Action::select) {
        NSRect box = span(_start, _end);
        if (NSWidth(box) < 3 || NSHeight(box) < 3) return NSZeroRect;
        return [self points:[self pixels:box]];
    }
    return _selection;
}

- (void)invalidateDraft {
    if (_drag.cropping()) { self.needsDisplay = YES; return; }
    CGRect core = _drag.action == Action::mask ? CGRectIntersection([self adjustedPixels], [self pixels:_selection]) : [self draftPixels];
    if (CGRectIsEmpty(core)) return;
    auto r = snap::stickerBounds({(int)core.origin.x, (int)core.origin.y,
                                  (int)core.size.width, (int)core.size.height});
    NSRect drawn = [self points:CGRectMake(r.x, r.y, r.w, r.h)];
    [self setNeedsDisplayInRect:NSInsetRect(drawn, -6, -6)];
}

- (NSString *)hint {
    switch (_hover.action) {
        case Action::crop: return _hover.edges ? editorText(@"hint.crop.resize") : editorText(@"hint.crop.move");
        case Action::mask: return _hover.edges ? editorText(@"hint.mask.resize") : editorText(@"hint.mask.move");
        default: return editorText(@"hint.draw");
    }
}

- (void)refresh {
    _toolbar = NSZeroRect;
    BOOL selected = !NSIsEmptyRect(_selection) && _drag.action == Action::none;
    for (NSButton *button in _buttons) button.hidden = !selected;
    if (selected) {
        CGRect crop = [self pixels:_selection];
        unsigned automatic = 0, manual = 0;
        for (auto &mask : _masks) {
            if (CGRectIntersectsRect(crop, mask.pixels)) mask.manual ? ++manual : ++automatic;
        }
        if (_failed) _status = editorText(@"status.failed");
        else if (_pending == Output::copy) _status = editorText(@"status.pending.copy");
        else if (_pending == Output::save) _status = editorText(@"status.pending.save");
        else if (!_done) _status = editorText(@"status.scanning");
        else _status = [NSString stringWithFormat:editorText(@"status.counts"), automatic, manual];
        _buttons[undoTool].enabled = !_history.empty();
        _buttons[saveTool].enabled = _buttons[copyTool].enabled = !_failed;

        CGFloat width = _statusWidth+_hintWidth+161+_copyWidth, height = 46;
        CGFloat x = std::clamp(NSMaxX(_selection) - width, 8., MAX(8., NSWidth(self.bounds)-width-8));
        CGFloat y = NSMaxY(_selection) + 8;
        if (y + height + 8 > NSHeight(self.bounds)) {
            y = NSMinY(_selection) - height - 8;
            if (y < 8) y = NSHeight(self.bounds) - height - 12;
        }
        _toolbar = NSMakeRect(round(x), round(y), width, height);
        CGFloat offset = _statusWidth+_hintWidth+6;
        const CGFloat widths[] = {33, 33, 33, 33, _copyWidth};
        for (NSUInteger i = 0; i < _buttons.count; ++i) {
            if (i == cancelTool) offset += 7;
            _buttons[i].frame = NSMakeRect(NSMinX(_toolbar)+offset, NSMinY(_toolbar)+6, widths[i], 34);
            _buttons[i].needsDisplay = YES;
            offset += widths[i] + 2;
        }
    }
    self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirty {
    [ink() setFill];
    NSRectFill(self.bounds);
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
    CGContextSaveGState(ctx);
    CGContextTranslateCTM(ctx, NSMinX(_imageBox), NSMaxY(_imageBox));
    CGContextScaleCTM(ctx, 1, -1);
    CGContextDrawImage(ctx, CGRectMake(0, 0, NSWidth(_imageBox), NSHeight(_imageBox)), _frame->image);
    CGContextRestoreGState(ctx);

    NSRect region = [self region];
    NSBezierPath *outside = [NSBezierPath bezierPathWithRect:self.bounds];
    [outside appendBezierPathWithRect:region];
    outside.windingRule = NSWindingRuleEvenOdd;
    [[ink() colorWithAlphaComponent:.54] setFill];
    [outside fill];
    if (NSIsEmptyRect(region)) {
        NSString *instruction = editorText(_windowTargets.count ? @"hint.window" : @"hint.select");
        CGFloat width = MIN(NSWidth(self.bounds)-16, MAX(410., 118+labelWidth(instruction, 13)));
        NSRect box = NSMakeRect(round(NSMidX(self.bounds)-width/2), 52, width, 44);
        badge(box, 12);
        label(@"SnapShade", NSMakeRect(box.origin.x+12, box.origin.y, 90, 44), mint(), 14);
        label(instruction, NSMakeRect(box.origin.x+94, box.origin.y, width-104, 44), quiet(), 13);
        return;
    }

    [NSGraphicsContext saveGraphicsState];
    NSRectClip(region);
    CGRect px = [self pixels:region];
    for (size_t i = 0; i < _masks.size(); ++i) {
        const auto &mask = _masks[i];
        bool adjusting = _drag.action == Action::mask && _drag.index == i;
        CGRect clipped = CGRectIntersection(adjusting ? [self adjustedPixels] : mask.pixels, px);
        if (CGRectIsEmpty(clipped)) continue;
        NSRect area = [self points:clipped];
        bool resizing = _drag.cropping() && !CGRectEqualToRect(clipped, mask.pixels);
        cover(ctx, resizing || adjusting ? nil : _stickers, area, clipped.size, true);
        if (adjusting || (_drag.action == Action::none && _hover.action == Action::mask && _hover.index == i)) {
            [green() setStroke];
            [NSBezierPath strokeRect:NSInsetRect(area, -.5, -.5)];
            [NSColor.whiteColor setFill];
            NSRect grips = [self gripRect:area];
            for (CGFloat x : {NSMinX(grips), NSMaxX(grips)}) {
                for (CGFloat y : {NSMinY(grips), NSMaxY(grips)}) {
                    NSBezierPath *grip = [NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x-3,y-3,6,6)];
                    [grip fill];
                    [grip stroke];
                }
            }
        }
    }
    if (_drag.action == Action::draw) {
        CGRect draft = [self draftPixels];
        if (!CGRectIsEmpty(draft)) cover(ctx, nil, [self points:draft], draft.size, true);
    }
    [NSGraphicsContext restoreGraphicsState];

    if (!NSIsEmptyRect(_windowPreview)) {
        NSBezierPath *outline = [NSBezierPath bezierPathWithRect:NSInsetRect(region, 1, 1)];
        outline.lineWidth = 2;
        [mint() setStroke];
        [outline stroke];
        NSString *size = [NSString stringWithFormat:@"%.0f × %.0f", px.size.width, px.size.height];
        NSString *hint = editorText(@"hint.window");
        CGFloat left = labelWidth(size, 13)+28;
        CGFloat width = MIN(NSWidth(self.bounds)-16, left+labelWidth(hint, 13)+28);
        CGFloat x = std::clamp(round(NSMidX(region)-width/2), 8., NSWidth(self.bounds)-width-8);
        CGFloat y = NSMinY(region)-46;
        if (y < 8) y = NSMaxY(region)+46 <= NSHeight(self.bounds)-8 ? NSMaxY(region)+8 : 16;
        NSRect box = NSMakeRect(x, y, width, 38);
        badge(box, 10);
        label(size, NSMakeRect(x, y, left, 38), mint(), 13);
        [[NSColor colorWithWhite:1 alpha:.24] setFill];
        NSRectFill(NSMakeRect(x+left, y+11, 1, 16));
        label(hint, NSMakeRect(x+left+10, y, width-left-20, 38), quiet(), 13);
        return;
    }

    [mint() setStroke];
    [NSBezierPath strokeRect:NSInsetRect(region, -.5, -.5)];
    [NSColor.whiteColor setFill];
    [green() setStroke];
    for (CGFloat x : {NSMinX(region), NSMidX(region), NSMaxX(region)}) {
        for (CGFloat y : {NSMinY(region), NSMidY(region), NSMaxY(region)}) {
            if (x == NSMidX(region) && (y == NSMidY(region) || NSWidth(region) < 32)) continue;
            if (y == NSMidY(region) && NSHeight(region) < 32) continue;
            auto handle = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x-3.5, y-3.5, 7, 7) xRadius:2 yRadius:2];
            [handle fill];
            [handle stroke];
        }
    }

    NSRect info = [self sizeTag:region];
    if (!NSIntersectsRect(info, _toolbar)) {
        badge(info, 7);
        [mint() setFill];
        for (int i = 0; i < 6; ++i)
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(info.origin.x+10+4*(i%2),
                NSMidY(info)-5+4*(i/2), 2, 2)] fill];
        label([NSString stringWithFormat:@"%.0f × %.0f", px.size.width, px.size.height],
              NSOffsetRect(info, 8, 0), quiet(), 12);
    }
    if (!NSIsEmptyRect(_toolbar)) {
        badge(_toolbar, 12, true);
        label(_status, NSMakeRect(NSMinX(_toolbar)+6, NSMinY(_toolbar), _statusWidth-12, NSHeight(_toolbar)),
              _failed ? NSColor.systemRedColor : [ink() colorWithAlphaComponent:.72], 12);
        if (_hintWidth > 0)
            label([self hint], NSMakeRect(NSMinX(_toolbar)+_statusWidth+6, NSMinY(_toolbar), _hintWidth-12, NSHeight(_toolbar)), green(), 12);
        [[ink() colorWithAlphaComponent:.14] setFill];
        if (_hintWidth > 0)
            [NSBezierPath fillRect:NSMakeRect(NSMinX(_toolbar)+_statusWidth, NSMinY(_toolbar)+13, 1, 20)];
        for (CGFloat x : {NSMinX(_buttons[undoTool].frame)-6, NSMinX(_buttons[cancelTool].frame)-5})
            [NSBezierPath fillRect:NSMakeRect(x, NSMinY(_toolbar)+13, 1, 20)];
    }
}

- (NSPoint)location:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    // The size tag and crop grips can be slightly outside the image.
    if (_drag.action != Action::crop) {
        p.x = std::clamp(p.x, NSMinX(_imageBox), NSMaxX(_imageBox));
        p.y = std::clamp(p.y, NSMinY(_imageBox), NSMaxY(_imageBox));
    }
    return p;
}

- (void)rightMouseDown:(NSEvent *)event {
    if (_drag.action != Action::none) return;
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    if (NSPointInRect(p, _toolbar) || NSPointInRect(p, [self sizeTag:_selection])) return;
    Hit hit = [self maskAt:p];
    if (hit.index == SIZE_MAX || !NSPointInRect(p, [self points:_masks[hit.index].pixels])) return;
    _pending = Output::none;
    [self.window makeFirstResponder:self];
    // Only undo retains the removed mask. Keep its stacking order on restore.
    _history.emplace_back(Edit{hit.index, _masks[hit.index], Edit::removed});
    _masks.erase(_masks.begin()+hit.index);
    _hover = {};
    [self refresh];
    [self mouseMoved:event];
}

- (void)mouseDown:(NSEvent *)event {
    if (_drag.action != Action::none) return;
    if (event.modifierFlags & NSEventModifierFlagControl) { [self rightMouseDown:event]; return; }
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    [self previewWindowAt:point];
    _drag = [self hitAt:point];
    if (_drag.action == Action::none) return;
    [self.window makeFirstResponder:self];
    _pending = Output::none;
    _start = _end = [self location:event];
    if (self.window.isVisible) [cursorFor(_drag, true) set];
    [self refresh];
}

- (void)updateDragEnd:(NSEvent *)event {
    _end = [self location:event];
    // Once a drag starts it stays freeform, even on a return to the start.
    if (_drag.action == Action::select &&
        (fabs(_end.x - _start.x) >= 4 || fabs(_end.y - _start.y) >= 4))
        _windowPreview = NSZeroRect;
}

- (void)mouseDragged:(NSEvent *)event {
    if (_drag.action == Action::none) return;
    // Clear the previous footprint when shrinking a mask or reversing.
    [self invalidateDraft];
    [self updateDragEnd:event];
    [self invalidateDraft];
}

- (void)changeSelection:(NSRect)rect {
    if (!NSIsEmptyRect(_selection) && !NSEqualRects(rect, _selection)) _history.emplace_back(_selection);
    _windowPreview = NSZeroRect;
    _selection = rect;
}

- (void)mouseUp:(NSEvent *)event {
    if (_drag.action == Action::none) return;
    [self updateDragEnd:event];
    if (_drag.cropping()) {
        NSRect region = [self region];
        if (!NSIsEmptyRect(region)) [self changeSelection:region];
    } else if (_drag.action == Action::mask) {
        auto &mask = _masks[_drag.index];
        CGRect changed = [self adjustedPixels];
        if (!CGRectEqualToRect(changed, mask.pixels)) {
            _history.emplace_back(Edit{_drag.index, mask});
            mask.pixels = changed;
        }
    } else {
        CGRect draft = [self draftPixels];
        if (!CGRectIsEmpty(draft)) {
            _history.emplace_back(Edit{_masks.size(), {}, Edit::added});
            _masks.push_back({draft, true});
        }
    }
    _drag = {};
    [self refresh];
    [self mouseMoved:event];
}

- (void)selectAll:(id)sender {
    if (_drag.action != Action::none) return;
    _pending = Output::none;
    _hover = {};
    [self changeSelection:_imageBox];
    [self refresh];
}

- (void)reselect:(id)sender {
    if (_drag.action != Action::none) return;
    _pending = Output::none;
    _hover = {};
    [self changeSelection:NSZeroRect];
    if (self.window.isVisible)
        [self previewWindowAt:[self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil]];
    [self.window makeFirstResponder:self];
    [self refresh];
}

- (void)undo:(id)sender {
    if (_drag.action != Action::none) return;
    _pending = Output::none;
    _hover = {};
    if (!_history.empty()) {
        if (auto previous = std::get_if<NSRect>(&_history.back())) {
            _windowPreview = NSZeroRect;
            _selection = *previous;
        } else {
            const Edit &edit = std::get<Edit>(_history.back());
            switch (edit.kind) {
                case Edit::added: _masks.erase(_masks.begin()+edit.index); break;
                case Edit::removed: _masks.insert(_masks.begin()+edit.index, edit.previous); break;
                case Edit::changed: _masks[edit.index] = edit.previous; break;
            }
        }
        _history.pop_back();
    }
    [self refresh];
}

- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (event.modifierFlags & NSEventModifierFlagCommand) {
        NSString *key = event.charactersIgnoringModifiers.lowercaseString;
        if ([key isEqual:@"c"]) [self copy:self];
        else if ([key isEqual:@"s"]) [self save:self];
        else if ([key isEqual:@"a"]) [self selectAll:self];
        else if ([key isEqual:@"z"]) [self undo:self];
        else return [super performKeyEquivalent:event];
        return YES;
    }
    return [super performKeyEquivalent:event];
}

- (void)keyDown:(NSEvent *)event {
    if (event.keyCode == 53) [self cancelOperation:self];
    else if (event.keyCode == 36 || event.keyCode == 76) [self copy:self];
    else if ([event.charactersIgnoringModifiers.lowercaseString isEqual:@"r"]) [self reselect:self];
    else [super keyDown:event];
}

- (void)cancelOperation:(id)sender {
    _pending = Output::none;
    if (self.onExit) self.onExit();
}

- (void)copy:(id)sender { [self output:Output::copy]; }
- (void)save:(id)sender { [self output:Output::save]; }

// Flatten onto a fresh opaque raster. Never give the clipboard or a save
// panel the original image, layered view, or source file metadata.
- (NSData *)redactedPNG {
    if (!_done || _failed || _drag.action != Action::none || NSIsEmptyRect(_selection)) return nil;
    CGRect crop = [self pixels:_selection];
    size_t w = (size_t)crop.size.width, h = (size_t)crop.size.height;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(nullptr, w, h, 8, 0, space, kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(space);
    if (!ctx) return nil;
    CGContextDrawImage(ctx, CGRectMake(-crop.origin.x, CGRectGetMaxY(crop)-_frame->height,
                                      _frame->width, _frame->height), _frame->image);
    for (const auto &mask : _masks) {
        CGRect clipped = CGRectIntersection(mask.pixels, crop);
        if (CGRectIsEmpty(clipped)) continue;
        CGRect area = CGRectMake(clipped.origin.x-crop.origin.x, CGRectGetMaxY(crop)-CGRectGetMaxY(clipped),
                                 clipped.size.width, clipped.size.height);
        cover(ctx, _stickers, area, clipped.size, false);
    }
    CGImageRef safe = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    NSData *data = png(safe);
    CGImageRelease(safe);
    return data;
}

- (void)output:(Output)action {
    if (_drag.action != Action::none || NSIsEmptyRect(_selection) || _failed || !self.window.isVisible) return;
    if (!_done) {
        _pending = action;
        [self refresh];
        return;
    }
    NSData *data = [self redactedPNG];
    BOOL ok = NO;
    if (data && action == Output::copy) {
        NSPasteboard *board = NSPasteboard.generalPasteboard;
        [board clearContents];
        ok = [board setData:data forType:NSPasteboardTypePNG];
    } else if (data && action == Output::save) {
        NSSavePanel *panel = [NSSavePanel savePanel];
        panel.allowedContentTypes = @[UTTypePNG];
        panel.nameFieldStringValue = @"SnapShade.png";
        [self.window orderOut:nil];
        [NSApp activate];
        NSModalResponse choice = [panel runModal];
        if (choice == NSModalResponseOK) ok = [data writeToURL:panel.URL atomically:YES];
        if (!ok) [self.window makeKeyAndOrderFront:nil];
        if (choice != NSModalResponseOK) return;
    }
    if (ok) [self cancelOperation:self];
    else {
        _status = editorText(@"status.export.failed");
        self.needsDisplay = YES;
    }
}
@end

BOOL RenderPreview(CGImageRef image, NSURL *destination) {
    CGFloat w = CGImageGetWidth(image), h = CGImageGetHeight(image);
    CGFloat scale = MIN(1., MIN(1000/w, 720/h));
    NSRect r = NSMakeRect(0, 0, MAX(520., ceil(w*scale)+100), MAX(320., ceil(h*scale)+200));
    ShadePanel *panel = [[ShadePanel alloc] initWithContentRect:r styleMask:NSWindowStyleMaskBorderless
        backing:NSBackingStoreBuffered defer:NO];
    ShadeCanvas *canvas = [[ShadeCanvas alloc] initWithImage:image frame:r inset:NSMakeSize(50, 100)];
    panel.contentView = canvas;
    __block std::shared_ptr<snap::Result> result;
    dispatch_sync(worker(), ^{
        result = Frame(image).scan();
    });
    if (!result) return NO;
    [canvas finish:result.get()];
    [canvas selectAll:nil];
    NSBitmapImageRep *rep = [canvas bitmapImageRepForCachingDisplayInRect:canvas.bounds];
    [canvas cacheDisplayInRect:canvas.bounds toBitmapImageRep:rep];
    return [png(rep.CGImage) writeToURL:destination atomically:YES];
}
