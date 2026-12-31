#import "Recorder.h"
#import "RecordingClip.h"
#import "Localization.h"
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <atomic>
#include <memory>
#include <unistd.h>

namespace {
NSString *tr(NSString *key) { return ShadeText(key, @"Editor"); }
double now() { return NSProcessInfo.processInfo.systemUptime; }
NSString *clockText(double seconds) {
    int n = int(seconds);
    return [NSString stringWithFormat:@"%02d:%02d",n/60,n%60];
}

enum class Phase { setup, starting, recording, finishing, review, saving, closed };

NSPanel *panel(NSRect frame) {
    NSPanel *p = [[NSPanel alloc] initWithContentRect:frame
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    p.level = NSScreenSaverWindowLevel;
    p.hidesOnDeactivate = NO;
    p.releasedWhenClosed = NO;
    p.opaque = NO;
    p.movableByWindowBackground = YES;
    p.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
    p.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    p.backgroundColor = NSColor.clearColor;
    p.contentView.wantsLayer = YES;
    p.contentView.layer.cornerRadius = 14;
    p.contentView.layer.backgroundColor = [NSColor colorWithSRGBRed:.08 green:.1 blue:.14 alpha:.99].CGColor;
    return p;
}

NSTextField *label(NSView *view, NSRect rect, NSString *title, CGFloat size) {
    NSTextField *text = [NSTextField wrappingLabelWithString:title];
    text.frame = rect;
    text.textColor = NSColor.whiteColor;
    text.font = [NSFont systemFontOfSize:size weight:NSFontWeightMedium];
    [view addSubview:text];
    return text;
}

NSButton *button(NSView *view, NSRect rect, NSString *name, id owner, SEL action, bool primary=false) {
    NSButton *b = [NSButton buttonWithTitle:tr(name) target:owner action:action];
    b.frame = rect;
    b.bezelStyle = NSBezelStylePush;
    if (primary) b.bezelColor = [NSColor colorWithSRGBRed:.02 green:.50 blue:.34 alpha:1];
    [view addSubview:b];
    return b;
}
}

@implementation ShadeRecorder {
    Phase _phase;
    ShadeRecordingClip *_clip;
    void (^_completion)(BOOL,NSString *);
    dispatch_queue_t _queue;
    NSPanel *_panel, *_outline;
    NSScreen *_screen;
    CGRect _area;
    SCStreamConfiguration *_config;
    SCContentFilter *_filter;
    NSTextField *_status;
    NSTimer *_timer;
    NSButton *_stop;
    BOOL _waiting, _interrupted;
    double _start, _requested, _elapsed;
    NSImageView *_preview;
    NSSegmentedControl *_gifSize;
    NSSlider *_slider;
    NSSavePanel *_save;
    std::shared_ptr<std::atomic<bool>> _cancelled;
}

- (void)invalidate {
    _phase = Phase::closed;
    if (_cancelled) *_cancelled = true;
    _completion = nil;
    [_timer invalidate];
    _timer = nil;
    [_panel close];
    [_outline close];
    [_save cancel:nil];
    _panel = _outline = nil;
    _clip = nil;
}

- (void)complete:(BOOL)saved error:(NSString *)error {
    auto callback = _completion;
    [self invalidate];
    if (callback) callback(saved,error);
}

- (void)cancel:(id)sender { [self complete:NO error:nil]; }

- (BOOL)hasDirectAccess { return CGPreflightScreenCaptureAccess(); }
- (void)present:(NSPanel *)window { [window orderFrontRegardless]; }

- (void)begin:(NSWindow *)editor crop:(CGRect)crop source:(CGImageRef)image
       radius:(CGFloat)radius automatic:(const std::vector<snap::Rect>&)automatic
       manual:(const std::vector<snap::Rect>&)manual queue:(dispatch_queue_t)queue
   completion:(void (^)(BOOL,NSString *))completion {
    _completion = [completion copy];
    _screen = editor.screen;
    _queue = queue;
    if (!_screen || ![self hasDirectAccess]) {
        [self complete:NO error:tr(@"scroll.permission")];
        return;
    }
    _clip = [[ShadeRecordingClip alloc] initWithCrop:crop radius:radius];
    if (!_clip) {
        [self complete:NO error:tr(@"record.size")];
        return;
    }
    if (![_clip seed:image automatic:automatic manual:manual]) {
        [self complete:NO error:tr(@"record.error")];
        return;
    }
    double sx = NSWidth(_screen.frame)/CGImageGetWidth(image), sy = NSHeight(_screen.frame)/CGImageGetHeight(image);
    _area = NSMakeRect(NSMinX(_screen.frame)+crop.origin.x*sx, NSMaxY(_screen.frame)-CGRectGetMaxY(crop)*sy,
                       crop.size.width*sx,crop.size.height*sy);
    _config = [SCStreamConfiguration new];
    _config.width = _clip.width;
    _config.height = _clip.height;
    _config.sourceRect = CGRectMake(crop.origin.x*sx,crop.origin.y*sy,_area.size.width,_area.size.height);
    _config.captureResolution = SCCaptureResolutionBest;
    _config.scalesToFit = NO;
    _config.preservesAspectRatio = NO;
    _config.showsCursor = YES;
    _config.capturesAudio = NO;
    _config.colorSpaceName = kCGColorSpaceSRGB;
    [editor orderOut:nil];
    _outline = panel(NSInsetRect(_area,-2,-2));
    _outline.hasShadow = NO;
    _outline.ignoresMouseEvents = YES;
    auto layer = _outline.contentView.layer;
    layer.backgroundColor = NSColor.clearColor.CGColor;
    layer.cornerRadius = 4;
    layer.borderWidth = 2;
    layer.borderColor = [NSColor colorWithSRGBRed:.3 green:.94 blue:.76 alpha:1].CGColor;
    [self present:_outline];
    _phase = Phase::setup;
    [self showPanel:NSMakeSize(444,158)];
    NSView *view = _panel.contentView;
    label(view,NSMakeRect(18,116,408,24),[NSString stringWithFormat:tr(@"record.title"),
          _clip.width,_clip.height],16);
    label(view,NSMakeRect(18,48,408,64),tr(@"record.note"),13).textColor = NSColor.secondaryLabelColor;
    button(view,NSMakeRect(186,10,94,34),@"scroll.cancel",self,@selector(cancel:));
    button(view,NSMakeRect(280,10,150,34),@"record.start",self,@selector(start:),true);
}

- (void)showPanel:(NSSize)size {
    [_panel close];
    NSRect visible = _screen.visibleFrame;
    CGFloat x = std::clamp(NSMidX(_area)-size.width/2,NSMinX(visible),
                           MAX(NSMinX(visible),NSMaxX(visible)-size.width));
    CGFloat y = NSMinY(_area)-size.height-10;
    if (y < NSMinY(visible)) y = MIN(NSMaxY(_area)+10,NSMaxY(visible)-size.height-12);
    _panel = panel(NSMakeRect(round(x),round(y),size.width,size.height));
    [self present:_panel];
}

- (void)start:(id)sender {
    if (_phase != Phase::setup) return;
    _phase = Phase::starting;
    [self showPanel:NSMakeSize(362,52)];
    NSView *view = _panel.contentView;
    _status = label(view,NSMakeRect(17,14,166,23),tr(@"record.preparing"),13);
    _status.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightSemibold];
    button(view,NSMakeRect(185,9,79,34),@"scroll.cancel",self,@selector(cancel:));
    _stop = button(view,NSMakeRect(264,9,88,34),@"record.stop",self,@selector(stop:));
    _stop.bezelColor = NSColor.systemRedColor;
    _stop.enabled = NO;
    __weak ShadeRecorder *owner = self;
    _requested = now();
    _timer = [NSTimer scheduledTimerWithTimeInterval:.025 repeats:YES block:^(NSTimer *) { [owner tick]; }];
    [self prepareDisplay:3];
}

- (void)prepareDisplay:(int)retries {
    if (_phase != Phase::starting) return;
    __weak ShadeRecorder *owner = self;
    [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:YES
        completionHandler:^(SCShareableContent *content, NSError *) {
            dispatch_async(dispatch_get_main_queue(), ^{ [owner prepare:content retries:retries]; });
        }];
}

- (void)prepare:(SCShareableContent *)content retries:(int)retries {
    if (_phase != Phase::starting) return;
    auto displayID = [_screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
    SCDisplay *target = nil;
    SCRunningApplication *app = nil;
    for (SCDisplay *d in content.displays) if (d.displayID == displayID) target = d;
    for (SCRunningApplication *a in content.applications) if (a.processID == getpid()) app = a;
    // The window server may still be registering the new control panel.
    if (target && !app && retries > 0) {
        __weak ShadeRecorder *owner = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,100*NSEC_PER_MSEC),dispatch_get_main_queue(), ^{
            [owner prepareDisplay:retries-1];
        });
        return;
    }
    // Exclude this entire process, including floating controls, borders and pins.
    if (!target || !app) {
        [self complete:NO error:tr(@"record.error")];
        return;
    }
    _filter = [[SCContentFilter alloc] initWithDisplay:target excludingApplications:@[app] exceptingWindows:@[]];
    if (@available(macOS 14.2, *)) _filter.includeMenuBar = YES;
    [self beginSampling];
}

- (void)beginSampling {
    _phase = Phase::recording;
    _start = now();
    _requested = 0;
    [self tick];
}

- (void)tick {
    double time = now();
    if (_phase == Phase::starting || _waiting) {
        if (time-_requested > 8) {
            // A late capture callback must never enter a completed clip.
            [self complete:NO error:tr(@"record.error")];
            return;
        }
        if (_phase != Phase::recording) return;
    }
    if (_phase != Phase::recording) return;
    double elapsed = time-_start;
    if (elapsed >= 60) { [self finishCapture]; return; }
    NSString *stamp = [NSString stringWithFormat:@"🔴  %@ / 01:00",clockText(elapsed)];
    if (![_status.stringValue isEqualToString:stamp]) _status.stringValue = stamp;
    if (_waiting || time-_requested < .1) return;
    _requested = time;
    _waiting = YES;
    [self requestFrameAt:elapsed];
}

- (void)requestFrameAt:(double)elapsed {
    __weak ShadeRecorder *owner = self;
    [SCScreenshotManager captureImageWithFilter:_filter configuration:_config
        completionHandler:^(CGImageRef frame, NSError *) {
            if (frame) CGImageRetain(frame);
            dispatch_async(dispatch_get_main_queue(), ^{
                [owner captured:frame time:elapsed];
                if (frame) CGImageRelease(frame);
            });
        }];
}

- (void)captured:(CGImageRef)frame time:(double)elapsed {
    if (!_waiting || !_completion) return;
    if (!frame) { [self processed:NO]; return; }
    // Exactly one frame may be in flight. Never enqueue a backlog of raw
    // frames if recognition is slower than the display.
    __weak ShadeRecorder *owner = self;
    ShadeRecordingClip *clip = _clip;
    CGImageRetain(frame);
    dispatch_async(_queue, ^{
        @autoreleasepool {
            BOOL ok = owner && [clip append:frame at:elapsed];
            CGImageRelease(frame);
            dispatch_async(dispatch_get_main_queue(), ^{ [owner processed:ok]; });
        }
    });
}

- (void)processed:(BOOL)ok {
    if (!_completion) return;
    _waiting = NO;
    _stop.enabled = YES;
    if (!ok) {
        _interrupted = YES;
        if (!_clip.count) { [self complete:NO error:tr(@"record.error")]; return; }
        if (_phase == Phase::recording) { [self finishCapture]; return; }
    }
    if (_phase == Phase::finishing) [self review];
    // If OCR consumed the entire 100 ms interval, request the next frame
    // immediately instead of losing up to another timer tick.
    else if (_phase == Phase::recording) [self tick];
}

- (void)stop:(id)sender { [self finishCapture]; }

- (void)finishCapture {
    if (_phase != Phase::recording) return;
    _phase = Phase::finishing;
    _elapsed = MIN(60.,now()-_start);
    _stop.enabled = NO;
    _status.stringValue = tr(@"record.finishing");
    if (!_waiting) [self review];
}

- (void)review {
    [_timer invalidate];
    [_outline close];
    [_clip seal:_elapsed];
    _phase = Phase::review;
    NSRect visible = _screen.visibleFrame;
    CGFloat width = MIN(780.,NSWidth(visible)-24), height = MIN(620.,NSHeight(visible)-24);
    [self showPanel:NSMakeSize(width,height)];
    [_panel setFrameOrigin:NSMakePoint(round(NSMidX(visible)-width/2),round(NSMidY(visible)-height/2))];
    NSView *view = _panel.contentView;
    label(view,NSMakeRect(18,height-38,width-36,24),tr(_interrupted ? @"record.partial" : @"record.review"),14);
    _preview = [[NSImageView alloc] initWithFrame:NSMakeRect(16,140,width-32,height-188)];
    _preview.imageScaling = NSImageScaleProportionallyUpOrDown;
    [view addSubview:_preview];
    _status = label(view,NSMakeRect(width-141,104,130,23),@"",13);
    _status.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightMedium];
    _slider = [NSSlider sliderWithValue:0 minValue:0 maxValue:_clip.duration target:self action:@selector(scrub:)];
    _slider.frame = NSMakeRect(16,104,width-164,24);
    _slider.continuous = YES;
    _slider.accessibilityLabel = tr(@"record.seek");
    [view addSubview:_slider];
    label(view,NSMakeRect(18,61,110,23),tr(@"record.gifSize"),13);
    _gifSize = [NSSegmentedControl segmentedControlWithLabels:@[@"960",@"1440",@"1920"]
        trackingMode:NSSegmentSwitchTrackingSelectOne target:nil action:nil];
    _gifSize.frame = NSMakeRect(132,58,196,30);
    _gifSize.selectedSegment = 1;
    _gifSize.accessibilityLabel = tr(@"record.gifSize");
    _gifSize.toolTip = tr(@"record.gifTip");
    [view addSubview:_gifSize];
    NSString *size = [NSString stringWithFormat:@"MP4   %d × %d",(_clip.width+1)&~1,(_clip.height+1)&~1];
    auto dimensions = label(view,NSMakeRect(width-185,61,165,23),size,13);
    dimensions.alignment = NSTextAlignmentRight;
    dimensions.textColor = NSColor.secondaryLabelColor;
    button(view,NSMakeRect(10,15,142,34),@"record.back",self,@selector(cancel:));
    button(view,NSMakeRect(width-289,15,133,34),@"record.gif",self,@selector(save:)).tag = 1;
    button(view,NSMakeRect(width-156,15,146,34),@"record.mp4",self,@selector(save:),true);
    [self scrub:_slider];
}

- (void)scrub:(NSSlider *)sender {
    if (_phase != Phase::review) return;
    double time = sender.doubleValue;
    auto image = [_clip previewAt:time];
    if (!image) { _status.stringValue = tr(@"record.failed"); return; }
    _preview.image = [[NSImage alloc] initWithCGImage:image size:NSZeroSize];
    CGImageRelease(image);
    _status.stringValue = [NSString stringWithFormat:@"%@ / %@",clockText(time),clockText(_clip.duration)];
}

- (void)save:(NSButton *)sender {
    if (_phase != Phase::review || _save) return;
    BOOL gif = sender.tag == 1;
    _save = NSSavePanel.savePanel;
    _save.allowedContentTypes = @[gif ? UTTypeGIF : UTTypeMPEG4Movie];
    _save.nameFieldStringValue = gif ? @"SnapShade.gif" : @"SnapShade.mp4";
    [_panel orderOut:nil];
    [NSApp activate];
    __weak ShadeRecorder *owner = self;
    [_save beginWithCompletionHandler:^(NSModalResponse result) {
        ShadeRecorder *self = owner;
        if (!self || self->_phase != Phase::review) return;
        NSURL *target = result == NSModalResponseOK ? self->_save.URL : nil;
        self->_save = nil;
        [self present:self->_panel];
        if (target) [self exportTo:target gif:gif];
    }];
}

- (void)exportTo:(NSURL *)target gif:(BOOL)gif {
    int gifEdge = _gifSize.selectedSegment == 0 ? 960 : _gifSize.selectedSegment == 2 ? 1920 : 1440;
    _phase = Phase::saving;
    for (NSView *v in _panel.contentView.subviews)
        if ([v isKindOfClass:NSControl.class]) ((NSControl *)v).enabled = NO;
    _status.stringValue = tr(@"record.saving");
    _status.enabled = YES;
    ShadeRecordingClip *clip = _clip;
    __weak ShadeRecorder *owner = self;
    auto cancelled = _cancelled = std::make_shared<std::atomic<bool>>(false);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        @autoreleasepool {
            NSFileManager *fm = NSFileManager.defaultManager;
            NSURL *dir = [fm URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask
                          appropriateForURL:target create:YES error:nil];
            NSURL *temp = [dir URLByAppendingPathComponent:gif ? @"video.gif" : @"video.mp4"];
            __block int last = -1;
            BOOL ok = temp && [clip write:temp gif:gif gifEdge:gifEdge progress:^BOOL(double progress) {
                int percent = int(100*progress);
                if (percent != last) {
                    last = percent;
                    dispatch_async(dispatch_get_main_queue(), ^{
                        ShadeRecorder *self = owner;
                        if (self && self->_phase == Phase::saving)
                            self->_status.stringValue = [NSString stringWithFormat:@"%@ %d%%",tr(@"record.saving"),percent];
                    });
                }
                return !cancelled->load();
            }];
            dispatch_async(dispatch_get_main_queue(), ^{
                ShadeRecorder *self = owner;
                if (self && self->_phase == Phase::saving) {
                    if (ok && rename(temp.fileSystemRepresentation,target.fileSystemRepresentation) == 0)
                        [self complete:YES error:nil];
                    else {
                        self->_phase = Phase::review;
                        for (NSView *v in self->_panel.contentView.subviews)
                            if ([v isKindOfClass:NSControl.class]) ((NSControl *)v).enabled = YES;
                        self->_status.stringValue = tr(@"record.failed");
                        NSBeep();
                    }
                }
                if (dir) [fm removeItemAtURL:dir error:nil];
            });
        }
    });
}
@end
