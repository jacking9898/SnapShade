#import <Cocoa/Cocoa.h>

// Frontmost first, in points from the top left of the captured screen.
// Take one snapshot before showing the editor. An empty list permits free selection.
NSArray<NSValue *> *ShadeWindowTargets(NSScreen *screen);
