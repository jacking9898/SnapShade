#import "Pin.h"

@implementation ShadePin
+ (NSMutableSet<NSPanel *> *)panels {
    static NSMutableSet<NSPanel *> *panels = [NSMutableSet new];
    return panels;
}

+ (NSPanel *)panelWithImage:(NSImage *)image inRect:(NSRect)rect help:(NSString *)help {
    if (!image.isValid) return nil;
    ShadePanel *panel = [[ShadePanel alloc] initWithContentRect:rect
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    if (!panel) return nil;
    ShadePin *view = [[ShadePin alloc] initWithFrame:NSMakeRect(0, 0, rect.size.width, rect.size.height)];
    view.image = image;
    view.imageScaling = NSImageScaleAxesIndependently;
    view.toolTip = help;
    view.accessibilityLabel = help;
    panel.contentView = view;
    panel.delegate = view;
    panel.level = NSFloatingWindowLevel;
    panel.hidesOnDeactivate = NO;
    panel.releasedWhenClosed = NO;
    panel.restorable = NO;
    panel.opaque = NO;
    panel.backgroundColor = NSColor.clearColor;
    panel.hasShadow = YES;
    panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                               NSWindowCollectionBehaviorFullScreenAuxiliary;
    [self.panels addObject:panel];
    [panel makeFirstResponder:view];
    return panel;
}

- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (void)mouseDown:(NSEvent *)event {
    if (event.clickCount >= 2 || (event.modifierFlags & NSEventModifierFlagControl))
        [self.window close];
    else [self.window performWindowDragWithEvent:event];
}
- (void)rightMouseDown:(NSEvent *)event { [self.window close]; }
- (void)cancelOperation:(id)sender { [self.window close]; }
- (void)windowWillClose:(NSNotification *)notification {
    [ShadePin.panels removeObject:notification.object];
}
@end
