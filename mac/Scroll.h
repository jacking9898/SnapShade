#import <Cocoa/Cocoa.h>

@interface ShadeScroll : NSObject
// Top-left physical pixels in the original screen capture. Completion runs
// on the main thread. A null result restores the old editor exactly as it was.
- (void)begin:(NSWindow *)editor crop:(CGRect)crop source:(CGImageRef)image
   completion:(void (^)(CGImageRef, NSString *))completion;
- (void)invalidate;
@end
