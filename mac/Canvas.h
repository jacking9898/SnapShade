#import <Cocoa/Cocoa.h>

// All requests share the same serial inference queue. The model stays warm
// between captures, but views and their pixels are short lived.
void PrepareRecognizer(void);
void FinishRecognizer(void);

@interface ShadePanel : NSPanel
@end

@interface ShadeCanvas : NSView
- (instancetype)initWithImage:(CGImageRef)image frame:(NSRect)frame;
// Frozen front-to-back bounds in the canvas's top-left coordinate system.
- (void)setWindowTargets:(NSArray<NSValue *> *)targets initialPointer:(NSPoint)pointer;
- (void)scan;
- (void)stopScroll;
- (void)finishRecording;
- (void)stopRecording;
@property(nonatomic) BOOL demo;
@property(nonatomic, copy) void (^onExit)(void);
@end

// Renders a synthetic image through the normal view without showing a window.
BOOL RenderPreview(CGImageRef image, NSURL *destination);
