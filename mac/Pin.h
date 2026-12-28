#import "Canvas.h"

// Each panel owns only the flattened crop and outlives its capture session.
@interface ShadePin : NSImageView <NSWindowDelegate>
+ (NSPanel *)panelWithImage:(NSImage *)image inRect:(NSRect)rect help:(NSString *)help;
@end
