#import "Canvas.h"
#import "Scroll.h"
#import "Recorder.h"
#include "CaptureTools.hpp"
#import "Pin.h"
#import "Annotation.h"
#import "Localization.h"
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include "SnapShade.hpp"
#include "Sticker.hpp"
#include "WindowShape.hpp"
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
    bool stitched = false;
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
                return std::make_unique<snap::Result>(snap::scanCapture(bytes, width, height, width * 4, stitched));
            }
            std::vector<uint8_t> pixels(size_t(width) * height * 4);
            CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
            CGContextRef context = CGBitmapContextCreate(pixels.data(), width, height, 8,
                width * 4, space, kCGBitmapByteOrder32Little | (uint32_t)kCGImageAlphaPremultipliedFirst);
            CGColorSpaceRelease(space);
            if (!context) return {};
            CGContextDrawImage(context, CGRectMake(0, 0, width, height), image);
            CGContextRelease(context);
            return std::make_unique<snap::Result>(snap::scanCapture(pixels.data(), width, height, width * 4, stitched));
        } catch (const std::exception &) {
            return {};
        }
    }
};

struct Selection {
    NSRect rect;
    CGFloat radius; // canvas points
};

NSBezierPath *selectionPath(NSRect box, CGFloat radius) {
    if (!radius) return [NSBezierPath bezierPathWithRect:box];
    return [NSBezierPath bezierPathWithRoundedRect:box xRadius:radius yRadius:radius];
}

struct Mask {
    CGRect pixels;
    bool manual = false;
    bool adjusted = false;
};

struct Edit {
    size_t index;
    Mask previous;
    enum Kind { changed, added, removed } kind = changed;
};

enum Handle { top = 1, left = 2, bottom = 4, right = 8 };
using snap::Mark;
enum Tool { maskTool, rectTool, ellipseTool, arrowTool, penTool, textTool, undoTool, scrollTool, recordTool, ocrTool, pinTool, reselectTool, saveTool, cancelTool, copyTool };
constexpr CGFloat toolWidth = copyTool*35 + 2*7 + 14;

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

enum class Output { none, copy, save, pin };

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
@property BOOL activeTool;
@property (copy) NSString *symbol;
@end

@implementation ShadeButton
- (void)drawRect:(NSRect)dirtyRect {
    NSRect r = NSInsetRect(self.bounds, 1, 1);
    BOOL pressed = self.cell.isHighlighted;
    NSColor *fill = self.primary ? [green() colorWithAlphaComponent:pressed ? .75 : 1] :
        [green() colorWithAlphaComponent:pressed ? .18 : 0];
    if (!self.enabled) fill = self.primary ? [NSColor colorWithWhite:.90 alpha:1] : NSColor.clearColor;
    NSColor *accent = [self.symbol isEqual:@"cat.fill"] ? green() : markColor();
    if (self.activeTool) fill = [accent colorWithAlphaComponent:.13];
    [fill setFill];
    [[NSBezierPath bezierPathWithRoundedRect:r xRadius:7 yRadius:7] fill];
    NSColor *text = self.primary ? NSColor.whiteColor : ink();
    if (self.activeTool) text = accent;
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

@interface ShadeCanvas () <NSTextFieldDelegate>
- (void)closeTextPreview:(id)sender;
- (void)copyExtractedText:(id)sender;
- (void)extractText:(id)sender;
@end

// The editor is a nonactivating screen-saver-level panel. Keep the preview
// in its responder chain so a separate modal window cannot strand the user.
@interface ShadeTextPreview : NSView
@property(nonatomic, readonly) NSTextView *body;
@property(nonatomic, readonly) NSString *chosenText;
- (instancetype)initWithFrame:(NSRect)bounds text:(NSString *)value note:(NSString *)noteText target:(ShadeCanvas *)target;
@end

@implementation ShadeTextPreview {
    NSRect _card;
    NSButton *_copyButton, *_backButton;
}

- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }

- (instancetype)initWithFrame:(NSRect)bounds text:(NSString *)value note:(NSString *)noteText target:(ShadeCanvas *)target {
    self = [super initWithFrame:bounds];
    if (!self) return nil;
    self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    CGFloat w = MIN(508., NSWidth(bounds)-32);
    CGFloat h = value.length ? MIN(374., NSHeight(bounds)-32) : 156.;
    CGFloat x = round((NSWidth(bounds)-w)/2), y = round((NSHeight(bounds)-h)/2);
    _card = NSMakeRect(x,y,w,h);
    NSTextField *title = [NSTextField labelWithString:editorText(@"ocr.title")];
    title.font = [NSFont boldSystemFontOfSize:17];
    title.frame = NSMakeRect(x+20,y+16,w-40,24);
    [self addSubview:title];
    NSTextField *note = [NSTextField wrappingLabelWithString:noteText];
    note.textColor = NSColor.secondaryLabelColor;
    note.frame = NSMakeRect(x+20,y+46,w-40,42);
    [self addSubview:note];
    if (value.length) {
        NSScrollView *scroll = [NSTextView scrollableTextView];
        scroll.frame = NSMakeRect(x+20,y+90,w-40,h-152);
        scroll.borderType = NSBezelBorder;
        _body = (NSTextView *)scroll.documentView;
        _body.editable = NO;
        _body.selectable = YES;
        _body.font = [NSFont systemFontOfSize:15];
        _body.textContainerInset = NSMakeSize(8,8);
        _body.string = value;
        _body.automaticLinkDetectionEnabled = NO;
        [self addSubview:scroll];
        _copyButton = [NSButton buttonWithTitle:editorText(@"ocr.copy") target:target action:@selector(copyExtractedText:)];
        _copyButton.frame = NSMakeRect(x+w-142,y+h-48,120,34);
        _copyButton.keyEquivalent = @"\r";
        _copyButton.bezelColor = green();
        [self addSubview:_copyButton];
    }
    _backButton = [NSButton buttonWithTitle:editorText(@"ocr.back") target:target action:@selector(closeTextPreview:)];
    _backButton.keyEquivalent = @"\033";
    _backButton.frame = NSMakeRect(x+w-(_copyButton ? 253 : 122),y+h-48,100,34);
    [self addSubview:_backButton];
    return self;
}

- (void)drawRect:(NSRect)dirty {
    [[NSColor colorWithWhite:0 alpha:.4] setFill];
    NSRectFillUsingOperation(self.bounds, NSCompositingOperationSourceOver);
    badge(_card, 14, true);
}

- (NSString *)chosenText {
    if (!_body) return nil;
    NSRange range = _body.selectedRange;
    return range.length ? [_body.string substringWithRange:range] : _body.string;
}

- (void)mouseDown:(NSEvent *)event {
    if (!NSPointInRect([self convertPoint:event.locationInWindow fromView:nil],_card))
        [_backButton performClick:nil];
}

- (void)rightMouseDown:(NSEvent *)event { [_backButton performClick:nil]; }

- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (event.keyCode == 53) { [_backButton performClick:nil]; return YES; }
    if (event.keyCode == 36 || event.keyCode == 76) {
        [(_copyButton ?: _backButton) performClick:nil];
        return YES;
    }
    if (event.modifierFlags & NSEventModifierFlagCommand) {
        NSString *key = event.charactersIgnoringModifiers.lowercaseString;
        if ([key isEqual:@"a"]) [_body selectAll:nil];
        if ([key isEqual:@"c"]) [_copyButton performClick:nil];
        return YES;
    }
    return [super performKeyEquivalent:event];
}
@end

@implementation ShadeCanvas {
    BOOL _alternateToolbar;
    Mark _tool;
    std::vector<snap::Annotation> _marks;
    snap::Annotation _draft;
    NSTextField *_input;
    ShadeTextPreview *_textPreview;
    std::vector<snap::TextRun> _runs;
    ShadeScroll *_session;
    ShadeRecorder *_recorder;
    Tool _noticeTool;
    BOOL _stitched;
    std::shared_ptr<Frame> _frame;
    NSRect _imageBox, _selection, _toolbar;
    ShadeButton *_hoverButton;
    NSRect _hoverLabel;
    NSString *_scrollNotice;
    NSArray<NSValue *> *_windowTargets;
    std::vector<Selection> _windowShapes;
    NSRect _windowPreview;
    CGFloat _previewRadius, _selectionRadius;
    NSPoint _start, _end;
    BOOL _done, _failed;
    Hit _drag, _hover;
    Output _pending;
    std::vector<Mask> _masks;
    std::vector<std::variant<Edit, Selection, Mark>> _history;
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
            [self button:@"" icon:@"cat.fill" action:@selector(chooseTool:) help:editorText(@"tool.mask")],
            [self button:@"" icon:@"rectangle" action:@selector(chooseTool:) help:editorText(@"tool.rect")],
            [self button:@"" icon:@"circle" action:@selector(chooseTool:) help:editorText(@"tool.ellipse")],
            [self button:@"" icon:@"arrow.up.right" action:@selector(chooseTool:) help:editorText(@"tool.arrow")],
            [self button:@"" icon:@"pencil.tip" action:@selector(chooseTool:) help:editorText(@"tool.pen")],
            [self button:@"" icon:@"textformat" action:@selector(chooseTool:) help:editorText(@"tool.text")],
            [self button:@"" icon:@"arrow.uturn.backward" action:@selector(undo:) help:editorText(@"tool.undo")],
            [self button:@"" icon:@"arrow.up.and.down.square" action:@selector(scrollCapture:) help:editorText(@"tool.scroll")],
            [self button:@"" icon:@"video.fill" action:@selector(record:) help:editorText(@"tool.record")],
            [self button:@"" icon:@"text.viewfinder" action:@selector(extractText:) help:editorText(@"tool.ocr")],
            [self button:@"" icon:@"pin.fill" action:@selector(pin:) help:editorText(@"tool.pin")],
            [self button:@"" icon:@"rectangle.dashed" action:@selector(reselect:) help:editorText(@"tool.reselect")],
            [self button:@"" icon:@"square.and.arrow.down" action:@selector(save:) help:editorText(@"tool.save")],
            [self button:@"" icon:@"xmark" action:@selector(cancelOperation:) help:editorText(@"tool.cancel")],
            [self button:editorText(@"tool.copy") icon:@"checkmark" action:@selector(copy:) help:editorText(@"tool.copy.help")]
        ];
        _buttons[copyTool].primary = YES;
        // Reserve the widest localized hint up front, so moving the pointer
        // between targets never moves the buttons beneath it.
        _copyWidth = MAX(69., labelWidth(_buttons[copyTool].title, 13)+43);
        CGFloat space = MAX(0., NSWidth(self.bounds)-16-toolWidth-_copyWidth);
        _statusWidth = MAX(115., labelWidth([NSString stringWithFormat:editorText(@"status.counts"), 99u, 99u], 12)+16);
        for (NSString *key in @[@"status.failed", @"status.pending.copy", @"status.pending.save",
                                @"status.scanning", @"status.pending.pin", @"status.export.failed"])
            _statusWidth = MAX(_statusWidth, labelWidth(editorText(key), 12)+16);
        _statusWidth = space >= _statusWidth ? _statusWidth : 0;
        _hintWidth = 159;
        for (NSString *key in @[@"hint.crop.resize", @"hint.crop.move", @"hint.mask.resize",
                                @"hint.mask.move", @"hint.draw", @"hint.mark", @"hint.text"])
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
    // Draw the caption in the capture overlay, including on disabled tools.
    // A native tooltip here would appear a second time after AppKit's delay.
    button.accessibilityLabel = title.length ? title : help;
    button.accessibilityHelp = help;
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
        _runs = result->runs;
        for (auto box : result->boxes) {
            if (box.w > 0 && box.h > 0) _masks.push_back({CGRectMake(box.x, box.y, box.w, box.h)});
        }
    }
    Output action = _pending;
    _pending = Output::none;
    [self refresh];
    if (_textPreview) [self extractText:self];
    else if (!_failed && action != Output::none && _drag.action == Action::none) [self output:action];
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
    if (_tool != Mark::Mask) return {Action::draw};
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
    CGFloat radius = 0;
    for (NSUInteger i=0; i<_windowTargets.count; ++i) {
        NSRect window = _windowTargets[i].rectValue;
        if (!NSMouseInRect(p, window, YES)) continue;
        auto &shape = _windowShapes[i];
        if (NSIsEmptyRect(shape.rect)) {
            CGFloat scale = _frame->width / NSWidth(_imageBox);
            auto detected = shade::windowShape(_frame->image, [self pixels:window], scale);
            shape = {[self points:detected.bounds], detected.radius/scale};
        }
        if (!NSMouseInRect(p,shape.rect,YES) ||
            (shape.radius && ![selectionPath(shape.rect,shape.radius) containsPoint:p])) continue;
        next = shape.rect;
        radius = shape.radius;
        break;
    }
    if (!NSEqualRects(_windowPreview, next) || _previewRadius != radius) {
        _windowPreview = next;
        _previewRadius = radius;
        self.needsDisplay = YES;
    }
}

- (void)setWindowTargets:(NSArray<NSValue *> *)targets initialPointer:(NSPoint)pointer {
    _windowTargets = [targets copy];
    _windowShapes.assign(_windowTargets.count, {});
    _windowPreview = NSZeroRect;
    [self previewWindowAt:pointer];
    self.needsDisplay = YES;
}

- (void)showToolName:(ShadeButton *)button {
    if (button == _hoverButton) return;
    if (_hoverButton) [self setNeedsDisplayInRect:NSInsetRect(_hoverLabel,-16,-16)];
    _hoverButton = button;
    _hoverLabel = NSZeroRect;
    if (!button) return;

    _hoverLabel = [self captionRect:button.accessibilityLabel anchor:button.frame];
    [self setNeedsDisplayInRect:NSInsetRect(_hoverLabel,-16,-16)];
}

- (NSRect)captionRect:(NSString *)text anchor:(NSRect)anchor {
    CGFloat width = MIN(labelWidth(text, 13)+22, MAX(1.,NSWidth(self.bounds)-12));
    CGFloat x = std::clamp(round(NSMidX(anchor)-width/2), 6., MAX(6.,NSWidth(self.bounds)-width-6));
    CGFloat y = NSMinY(_toolbar)-36;
    if (y < 6 || (NSMinY(_toolbar) >= NSMaxY(_selection) && NSMaxY(_toolbar)+42 <= NSHeight(self.bounds)))
        y = NSMaxY(_toolbar)+6;
    return NSMakeRect(x, y, width, 30);
}

- (void)showScrollNotice:(NSString *)message {
    _noticeTool = scrollTool;
    _scrollNotice = message;
    self.needsDisplay = YES;
    NSAccessibilityPostNotificationWithUserInfo(self, NSAccessibilityAnnouncementRequestedNotification,
        @{NSAccessibilityAnnouncementKey:message, NSAccessibilityPriorityKey:@(NSAccessibilityPriorityHigh)});
}

- (void)mouseMoved:(NSEvent *)event {
    if (_textPreview) return;
    if (_drag.action != Action::none) return;
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    ShadeButton *hovered = nil;
    if (NSPointInRect(point, _toolbar)) {
        for (ShadeButton *button in _buttons) {
            if (!button.hidden && NSPointInRect(point,button.frame)) {
                hovered = button;
                break;
            }
        }
    }
    [self showToolName:hovered];
    [self previewWindowAt:point];
    Hit hit = [self hitAt:point];
    [self updateHover:hit];
    if (self.window.isVisible) [cursorFor(hit, false) set];
}

- (void)cursorUpdate:(NSEvent *)event { [self mouseMoved:event]; }
- (void)mouseEntered:(NSEvent *)event { [self mouseMoved:event]; }
- (void)mouseExited:(NSEvent *)event {
    [self showToolName:nil];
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
    if (NSEqualRects(view,_imageBox)) return CGRectMake(0,0,_frame->width,_frame->height);
    // Long previews can be smaller than a tenth of the physical image.
    // Undo only floating-point noise at integral edges, then round outward
    // for genuinely partial pixels (including manual redactions).
    auto edge = [scale](CGFloat points) {
        CGFloat px = points*scale;
        CGFloat nearest = std::round(px);
        return std::abs(px-nearest) < 1e-7 ? nearest : px;
    };
    CGFloat left = std::floor(edge(NSMinX(view)-NSMinX(_imageBox)));
    CGFloat top = std::floor(edge(NSMinY(view)-NSMinY(_imageBox)));
    CGFloat right = std::ceil(edge(NSMaxX(view)-NSMinX(_imageBox)));
    CGFloat bottom = std::ceil(edge(NSMaxY(view)-NSMinY(_imageBox)));
    CGRect result = CGRectMake(left,top,right-left,bottom-top);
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
    if (_drag.action == Action::draw && _tool != Mark::Mask) {
        [self setNeedsDisplayInRect:_selection];
        return;
    }
    if (_drag.cropping()) { self.needsDisplay = YES; return; }
    CGRect core = _drag.action == Action::mask ? CGRectIntersection([self adjustedPixels], [self pixels:_selection]) : [self draftPixels];
    if (CGRectIsEmpty(core)) return;
    auto r = snap::stickerBounds({(int)core.origin.x, (int)core.origin.y,
                                  (int)core.size.width, (int)core.size.height});
    NSRect drawn = [self points:CGRectMake(r.x, r.y, r.w, r.h)];
    [self setNeedsDisplayInRect:NSInsetRect(drawn, -6, -6)];
}

- (void)chooseTool:(ShadeButton *)sender {
    [self finishText:YES];
    _pending = Output::none;
    _tool = static_cast<Mark>([_buttons indexOfObjectIdenticalTo:sender]);
    _hover = {};
    [self.window makeFirstResponder:self];
    [self refresh];
}

- (snap::Point)markPoint:(NSPoint)p {
    CGFloat scale = _frame->width / NSWidth(_imageBox);
    return {(std::clamp(p.x, NSMinX(_selection), NSMaxX(_selection))-NSMinX(_imageBox))*scale,
            (std::clamp(p.y, NSMinY(_selection), NSMaxY(_selection))-NSMinY(_imageBox))*scale};
}

- (void)commitMark {
    if (_draft.visible()) {
        _history.emplace_back(_draft.kind);
        _marks.push_back(std::move(_draft));
    }
    _draft = {};
}

- (void)beginText:(NSPoint)point {
    CGFloat x = MIN(point.x, MAX(NSMinX(_selection), NSMaxX(_selection)-80));
    CGFloat y = MIN(point.y, MAX(NSMinY(_selection), NSMaxY(_selection)-30));
    _draft.points = {[self markPoint:NSMakePoint(x,y)]};
    _input = [[NSTextField alloc] initWithFrame:NSMakeRect(x, y, NSMaxX(_selection)-x, 28)];
    _input.font = [NSFont boldSystemFontOfSize:20];
    _input.textColor = markColor();
    _input.usesSingleLineMode = YES;
    _input.focusRingType = NSFocusRingTypeNone;
    _input.placeholderString = editorText(@"tool.text");
    _input.delegate = self;
    [self addSubview:_input];
    [self.window makeFirstResponder:_input];
    [self refresh];
}

- (void)finishText:(BOOL)commit {
    if (!_input) return;
    NSTextField *field = _input;
    _input = nil;
    field.delegate = nil;
    NSString *value = field.stringValue;
    [field abortEditing];
    [field removeFromSuperview];
    if (commit && [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) {
        _draft.text.resize(value.length);
        [value getCharacters:(unichar *)_draft.text.data() range:NSMakeRange(0,value.length)];
    }
    [self commitMark];
    [self.window makeFirstResponder:self];
    [self refresh];
}

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    if (_input && notification.object == _input) [self finishText:YES];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)view doCommandBySelector:(SEL)command {
    if (command != @selector(insertNewline:) && command != @selector(cancelOperation:)) return NO;
    [self finishText:command == @selector(insertNewline:)];
    return YES;
}

- (void)drawMarks {
    for (const auto &mark : _marks) drawMark(mark);
    drawMark(_draft);
}

- (NSString *)hint {
    if (_stitched && _tool == Mark::Mask && _hover.action == Action::draw) return editorText(@"scroll.review");
    if (_tool == Mark::Text) return editorText(@"hint.text");
    if (_tool != Mark::Mask) return editorText(@"hint.mark");
    switch (_hover.action) {
        case Action::crop: return _hover.edges ? editorText(@"hint.crop.resize") : editorText(@"hint.crop.move");
        case Action::mask: return _hover.edges ? editorText(@"hint.mask.resize") : editorText(@"hint.mask.move");
        default: return editorText(@"hint.draw");
    }
}

- (void)refresh {
    NSRect previousBar = _toolbar;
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
        else if (_pending == Output::pin) _status = editorText(@"status.pending.pin");
        else if (_pending == Output::save) _status = editorText(@"status.pending.save");
        else if (!_done) _status = editorText(@"status.scanning");
        else _status = [NSString stringWithFormat:editorText(@"status.counts"), automatic, manual];
        _buttons[undoTool].enabled = !_history.empty() || _input != nil;
        for (NSUInteger i = maskTool; i <= textTool; ++i) {
            _buttons[i].activeTool = i == static_cast<NSUInteger>(_tool);
            _buttons[i].accessibilityValue = @(_buttons[i].activeTool);
        }
        _buttons[scrollTool].enabled = !_stitched;
        _buttons[recordTool].enabled = !_demo && !_stitched && _done && !_failed;
        _buttons[pinTool].enabled = _buttons[saveTool].enabled = _buttons[copyTool].enabled = !_failed;

        CGFloat width = _statusWidth+_hintWidth+toolWidth+_copyWidth, height = 46;
        CGFloat scale = MIN(1., MAX(1., NSWidth(self.bounds)-16)/width);
        width *= scale;
        CGFloat x = std::clamp(NSMaxX(_selection) - width, 8., MAX(8., NSWidth(self.bounds)-width-8));
        CGFloat y = NSMaxY(_selection) + 8;
        if (y + height + 8 > NSHeight(self.bounds)) {
            y = NSMinY(_selection) - height - 8;
            if (y < 8) y = NSHeight(self.bounds) - height - 12;
        }
        // Tab exposes the strip covered by the toolbar on full-screen crops.
        if (_alternateToolbar) y = y >= NSMidY(_selection) ?
            MAX(8., NSMinY(_selection)-height-8) : MIN(NSHeight(self.bounds)-height-8, NSMaxY(_selection)+8);
        _toolbar = NSMakeRect(round(x), round(y), width, height);
        CGFloat offset = _statusWidth+_hintWidth+6;
        for (NSUInteger i = 0; i < _buttons.count; ++i) {
            if (i == undoTool || i == cancelTool) offset += 7;
            CGFloat slot = i == copyTool ? _copyWidth : 33;
            _buttons[i].frame = NSMakeRect(NSMinX(_toolbar)+round(offset*scale), NSMinY(_toolbar)+6,
                                            floor(slot*scale), 34);
            _buttons[i].needsDisplay = YES;
            offset += slot + 2;
        }
    }
    if (!NSEqualRects(previousBar,_toolbar)) [self showToolName:nil];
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
    CGFloat radius = _previewRadius;
    if (NSIsEmptyRect(_windowPreview))
        radius = NSEqualRects(region,_selection) ? _selectionRadius : 0;
    NSBezierPath *boundary = selectionPath(region,radius);
    [outside appendBezierPath:boundary];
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
    [boundary addClip];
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
    if (!_marks.empty() || _draft.visible()) {
        CGContextTranslateCTM(ctx, NSMinX(_imageBox), NSMinY(_imageBox));
        CGFloat scale = NSWidth(_imageBox)/_frame->width;
        CGContextScaleCTM(ctx, scale, scale);
        [self drawMarks];
    }
    if (_drag.action == Action::draw && _tool == Mark::Mask) {
        CGRect draft = [self draftPixels];
        if (!CGRectIsEmpty(draft)) cover(ctx, nil, [self points:draft], draft.size, true);
    }
    [NSGraphicsContext restoreGraphicsState];

    if (!NSIsEmptyRect(_windowPreview)) {
        NSBezierPath *border = selectionPath(NSInsetRect(region, 1, 1), MAX(0.,radius-1));
        border.lineWidth = 2;
        [mint() setStroke];
        [border stroke];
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
    [selectionPath(NSInsetRect(region,-.5,-.5), radius ? radius+.5 : 0) stroke];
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
        if (_statusWidth > 0) label(_status, NSMakeRect(NSMinX(_toolbar)+6, NSMinY(_toolbar), _statusWidth-12, NSHeight(_toolbar)),
              _failed ? NSColor.systemRedColor : [ink() colorWithAlphaComponent:.72], 12);
        if (_hintWidth > 0)
            label([self hint], NSMakeRect(NSMinX(_toolbar)+_statusWidth+6, NSMinY(_toolbar), _hintWidth-12, NSHeight(_toolbar)), green(), 12);
        [[ink() colorWithAlphaComponent:.14] setFill];
        if (_statusWidth > 0 && _hintWidth > 0)
            [NSBezierPath fillRect:NSMakeRect(NSMinX(_toolbar)+_statusWidth, NSMinY(_toolbar)+13, 1, 20)];
        if (_statusWidth > 0)
            [NSBezierPath fillRect:NSMakeRect(NSMinX(_buttons[maskTool].frame)-6, NSMinY(_toolbar)+13, 1, 20)];
        for (CGFloat x : {NSMinX(_buttons[undoTool].frame)-6, NSMinX(_buttons[cancelTool].frame)-5})
            [NSBezierPath fillRect:NSMakeRect(x, NSMinY(_toolbar)+13, 1, 20)];
        // Recognition can refresh the status, and narrow toolbars omit it.
        if (_scrollNotice && (!_hoverButton || _hoverButton == _buttons[_noticeTool])) {
            NSRect notice = [self captionRect:_scrollNotice anchor:_buttons[_noticeTool].frame];
            badge(notice, 8);
            label(_scrollNotice, notice, NSColor.whiteColor, 13);
        } else if (_hoverButton) {
            badge(_hoverLabel, 8);
            label(_hoverButton.accessibilityLabel, _hoverLabel, NSColor.whiteColor, 13);
        }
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
    if (_textPreview) return;
    if (_drag.action != Action::none) return;
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    if (NSPointInRect(p, _toolbar) || NSPointInRect(p, [self sizeTag:_selection])) return;
    if (_tool != Mark::Mask) return;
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
    if (_textPreview) return;
    if (_scrollNotice) {
        _scrollNotice = nil;
        self.needsDisplay = YES;
    }
    [self showToolName:nil];
    if (_drag.action != Action::none) return;
    if (event.modifierFlags & NSEventModifierFlagControl) { [self rightMouseDown:event]; return; }
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    if (_input) {
        [self finishText:YES];
        return;
    }
    [self previewWindowAt:point];
    _drag = [self hitAt:point];
    if (_drag.action == Action::none) return;
    [self.window makeFirstResponder:self];
    _pending = Output::none;
    _start = _end = [self location:event];
    if (_drag.action == Action::draw && _tool != Mark::Mask) {
        _draft.kind = _tool;
        _draft.width = 4*_frame->width/NSWidth(_imageBox);
        _draft.points = {[self markPoint:_start]};
        if (_tool == Mark::Text) {
            _drag = {};
            [self beginText:_start];
            return;
        }
    }
    if (self.window.isVisible) [cursorFor(_drag, true) set];
    [self refresh];
}

- (void)updateDragEnd:(NSEvent *)event {
    _end = [self location:event];
    if (_drag.action == Action::draw && _tool != Mark::Mask) _draft.extend([self markPoint:_end]);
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
    CGFloat radius = !NSIsEmptyRect(_windowPreview) && NSEqualRects(rect,_windowPreview) ?
        _previewRadius : 0;
    if (!NSIsEmptyRect(_selection)) {
        if (NSEqualRects(rect,_selection)) return;
        _history.emplace_back(Selection{_selection,_selectionRadius});
    }
    _selectionRadius = radius;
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
            mask.adjusted = true;
        }
    } else if (_tool != Mark::Mask) {
        [self commitMark];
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
    [self finishText:YES];
    if (_drag.action != Action::none) return;
    _pending = Output::none;
    _hover = {};
    [self changeSelection:_imageBox];
    [self refresh];
}

- (void)reselect:(id)sender {
    [self finishText:YES];
    if (_drag.action != Action::none) return;
    _pending = Output::none;
    _hover = {};
    _tool = Mark::Mask;
    [self changeSelection:NSZeroRect];
    if (self.window.isVisible)
        [self previewWindowAt:[self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil]];
    [self.window makeFirstResponder:self];
    [self refresh];
}

- (void)undo:(id)sender {
    [self finishText:YES];
    if (_drag.action != Action::none) return;
    _pending = Output::none;
    _hover = {};
    if (!_history.empty()) {
        if (auto previous = std::get_if<Selection>(&_history.back())) {
            _windowPreview = NSZeroRect;
            _selection = previous->rect;
            _selectionRadius = previous->radius;
        } else if (std::holds_alternative<Mark>(_history.back())) {
            _marks.pop_back();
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
    if (_textPreview) return [_textPreview performKeyEquivalent:event];
    if (event.modifierFlags & NSEventModifierFlagCommand) {
        NSString *key = event.charactersIgnoringModifiers.lowercaseString;
        if ([key isEqual:@"t"]) { [self extractText:self]; return YES; }
        if (_input && ![key isEqual:@"s"] && ![key isEqual:@"p"]) {
            if ([key isEqual:@"z"]) [_input.currentEditor.undoManager undo];
            else {
                NSString *action = @{@"a":@"selectAll:", @"c":@"copy:", @"v":@"paste:", @"x":@"cut:"}[key];
                if (!action) return [super performKeyEquivalent:event];
                [NSApp sendAction:NSSelectorFromString(action) to:_input.currentEditor from:self];
            }
            return YES;
        }
        if ([key isEqual:@"c"]) [self copy:self];
        else if ([key isEqual:@"s"]) [self save:self];
        else if ([key isEqual:@"p"]) [self pin:self];
        else if ([key isEqual:@"a"]) [self selectAll:self];
        else if ([key isEqual:@"z"]) [self undo:self];
        else return [super performKeyEquivalent:event];
        return YES;
    }
    return [super performKeyEquivalent:event];
}

- (void)keyDown:(NSEvent *)event {
    if (_textPreview) {
        if (![_textPreview performKeyEquivalent:event]) [super keyDown:event];
        return;
    }
    if ((event.modifierFlags & NSEventModifierFlagCommand) &&
        [event.charactersIgnoringModifiers.lowercaseString isEqual:@"t"]) [self extractText:self];
    else if (event.keyCode == 53) [self cancelOperation:self];
    else if (event.keyCode == 48 && !NSIsEmptyRect(_selection) && _drag.action == Action::none) {
        _alternateToolbar = !_alternateToolbar;
        [self refresh];
    }
    else if (event.keyCode == 36 || event.keyCode == 76) [self copy:self];
    else if ([event.charactersIgnoringModifiers.lowercaseString isEqual:@"r"]) [self reselect:self];
    else [super keyDown:event];
}

- (void)cancelOperation:(id)sender {
    if (_textPreview) { [self closeTextPreview:sender]; return; }
    if (_input && sender != _buttons[cancelTool]) { [self finishText:NO]; return; }
    _pending = Output::none;
    if (self.onExit) self.onExit();
}

- (NSString *)selectedText {
    if (!_done || _failed || NSIsEmptyRect(_selection) || _drag.action != Action::none) return nil;
    auto rect = [](CGRect b) {
        return snap::Rect{int(b.origin.x),int(b.origin.y),int(b.size.width),int(b.size.height)};
    };
    std::vector<snap::Rect> masks;
    for (const auto &mask : _masks) masks.push_back(rect(mask.pixels));
    // Exclude OCR runs from the transparent corners as well.
    if (_selectionRadius) {
        auto path = selectionPath(_selection,_selectionRadius);
        for (const auto &run : _runs) {
            auto b = run.box;
            NSRect r = [self points:CGRectMake(b.x,b.y,b.w,b.h)];
            if (![path containsPoint:r.origin] ||
                ![path containsPoint:{NSMaxX(r),NSMinY(r)}] ||
                ![path containsPoint:{NSMinX(r),NSMaxY(r)}] ||
                ![path containsPoint:{NSMaxX(r),NSMaxY(r)}]) masks.push_back(b);
        }
    }
    auto text = snap::visibleText(_runs,rect([self pixels:_selection]),masks);
    return [[NSString alloc] initWithBytes:text.data() length:text.size() encoding:NSUTF8StringEncoding];
}

- (void)extractText:(id)sender {
    [self finishText:YES];
    if (_session || _drag.action != Action::none || NSIsEmptyRect(_selection)) return;
    _pending = Output::none;
    [self showToolName:nil];
    NSString *value = [self selectedText];
    NSString *key = !_done ? @"status.scanning" : _failed || !value ? @"status.failed" :
                    value.length ? @"ocr.note" : @"ocr.empty";
    [_textPreview removeFromSuperview];
    _textPreview = [[ShadeTextPreview alloc] initWithFrame:self.bounds text:value
        note:editorText(key) target:self];
    [self addSubview:_textPreview];
    NSResponder *focus = _textPreview.body;
    [self.window makeFirstResponder:focus ?: _textPreview];
}

- (void)closeTextPreview:(id)sender {
    [self.window makeFirstResponder:self];
    [_textPreview removeFromSuperview];
    _textPreview = nil;
    [self refresh];
}

- (void)copyExtractedText:(id)sender {
    NSString *chosen = _textPreview.chosenText;
    if (!chosen.length) return;
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    [board clearContents];
    BOOL copied = [board setString:chosen forType:NSPasteboardTypeString];
    [self closeTextPreview:self];
    if (copied) [self cancelOperation:self];
    else { _status = editorText(@"status.export.failed"); self.needsDisplay = YES; }
}

- (void)record:(id)sender {
    [self finishText:YES];
    if (_demo || _recorder || _session || _stitched || _textPreview || !_done || _failed ||
        _drag.action != Action::none || NSIsEmptyRect(_selection) || !self.window.isVisible) return;
    _pending = Output::none;
    _scrollNotice = nil;
    std::vector<snap::Rect> automatic, manual;
    for (auto &mask : _masks) {
        CGRect b = mask.pixels;
        (mask.manual || mask.adjusted ? manual : automatic).push_back(
            {int(b.origin.x),int(b.origin.y),int(b.size.width),int(b.size.height)});
    }
    _recorder = [ShadeRecorder new];
    __weak ShadeCanvas *owner = self;
    [_recorder begin:self.window crop:[self pixels:_selection] source:_frame->image
              radius:_selectionRadius*_frame->width/NSWidth(_imageBox)
           automatic:automatic manual:manual queue:worker()
          completion:^(BOOL saved, NSString *error) {
        ShadeCanvas *view = owner;
        if (!view) return;
        view->_recorder = nil;
        if (saved) { if (view.onExit) view.onExit(); return; }
        [view refresh];
        [view.window makeKeyAndOrderFront:nil];
        [view.window makeFirstResponder:view];
        if (error) {
            [view showScrollNotice:error];
            view->_noticeTool = recordTool;
            NSBeep();
        }
    }];
}

- (void)finishRecording { [_recorder finishCapture]; }
- (void)stopRecording {
    [_recorder invalidate];
    _recorder = nil;
}

- (void)scrollCapture:(id)sender {
    [self finishText:YES];
    if (_textPreview || _session || _recorder || _stitched || NSIsEmptyRect(_selection) || _drag.action != Action::none) return;
    _pending = Output::none;
    // Never silently discard edits or deliberately removed automatic masks.
    if (!_marks.empty() || std::any_of(_history.begin(), _history.end(), [](const auto &edit) {
        return std::holds_alternative<Edit>(edit);
    })) {
        [self showScrollNotice:editorText(@"scroll.before")];
        NSBeep();
        return;
    }
    _scrollNotice = nil;
    _session = [ShadeScroll new];
    __weak ShadeCanvas *weakView = self;
    [_session begin:self.window crop:[self pixels:_selection] source:_frame->image
        completion:^(CGImageRef image, NSString *error) {
            ShadeCanvas *view = weakView;
            [view endScroll:image error:error];
        }];
}

- (void)stopScroll {
    [_session invalidate];
    _session = nil;
}

- (void)endScroll:(CGImageRef)image error:(NSString *)error {
    BOOL restoreWindow = _session != nil;
    [self stopScroll];
    NSWindow *window = self.window;
    if (!window) return;
    ShadeCanvas *next = self;
    if (image) {
        next = [[ShadeCanvas alloc] initWithImage:image frame:self.bounds inset:NSMakeSize(16,62)];
        next->_stitched = YES;
        next->_frame->stitched = true;
        next.onExit = self.onExit;
        window.contentView = next;
        [next selectAll:nil];
        [next scan];
    } else {
        [self refresh];
        if (error) {
            [self showScrollNotice:error];
            NSBeep();
        }
    }
    if (restoreWindow) {
        [window makeKeyAndOrderFront:nil];
        [window makeFirstResponder:next];
    }
}

- (void)copy:(id)sender { [self output:Output::copy]; }
- (void)pin:(id)sender { [self output:Output::pin]; }
- (void)save:(id)sender { [self output:Output::save]; }

// Flatten onto a fresh raster. Never give the clipboard or a save
// panel the original image, layered view, or source file metadata.
- (NSData *)redactedPNG {
    if (_textPreview || !_done || _failed || _session || _drag.action != Action::none || NSIsEmptyRect(_selection)) return nil;
    CGRect crop = [self pixels:_selection];
    size_t w = (size_t)crop.size.width, h = (size_t)crop.size.height;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    auto alpha = _selectionRadius ? kCGImageAlphaPremultipliedLast : kCGImageAlphaNoneSkipLast;
    CGContextRef ctx = CGBitmapContextCreate(nullptr, w, h, 8, 0, space, alpha);
    CGColorSpaceRelease(space);
    if (!ctx) return nil;
    if (_selectionRadius) {
        CGFloat radius = _selectionRadius * _frame->width / NSWidth(_imageBox);
        CGRect bounds = CGRectMake(0,0,w,h);
        CGContextClearRect(ctx,bounds);
        auto path = CGPathCreateWithRoundedRect(bounds,radius,radius,nullptr);
        CGContextAddPath(ctx,path);
        CGContextClip(ctx);
        CGPathRelease(path);
    }
    CGContextDrawImage(ctx, CGRectMake(-crop.origin.x, CGRectGetMaxY(crop)-_frame->height,
                                      _frame->width, _frame->height), _frame->image);
    for (const auto &mask : _masks) {
        CGRect clipped = CGRectIntersection(mask.pixels, crop);
        if (CGRectIsEmpty(clipped)) continue;
        CGRect area = CGRectMake(clipped.origin.x-crop.origin.x, CGRectGetMaxY(crop)-CGRectGetMaxY(clipped),
                                 clipped.size.width, clipped.size.height);
        cover(ctx, _stickers, area, clipped.size, false);
    }
    if (!_marks.empty()) {
        CGContextTranslateCTM(ctx, -crop.origin.x, CGRectGetMaxY(crop));
        CGContextScaleCTM(ctx, 1, -1);
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:YES];
        [self drawMarks];
        [NSGraphicsContext restoreGraphicsState];
    }
    CGImageRef safe = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    NSData *data = png(safe);
    CGImageRelease(safe);
    return data;
}

- (void)output:(Output)action {
    [self finishText:YES];
    if (_textPreview || _session || _drag.action != Action::none || NSIsEmptyRect(_selection) || _failed || !self.window.isVisible) return;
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
    } else if (data && action == Output::pin) {
        NSRect rect = [self.window convertRectToScreen:[self convertRect:_selection toView:nil]];
        NSPanel *pin = [ShadePin panelWithImage:[[NSImage alloc] initWithData:data] inRect:rect help:editorText(@"pin.help")];
        [pin orderFrontRegardless];
        ok = pin != nil;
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
