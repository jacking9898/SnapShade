#import <Cocoa/Cocoa.h>

// A single user-initiated screenshot. A nil image and nil error means cancel.
typedef void (^ShadeCaptureCompletion)(CGImageRef image, NSScreen *screen, NSString *error);

@interface ShadeCapture : NSObject
- (void)startOnScreen:(NSScreen *)screen completion:(ShadeCaptureCompletion)completion;
- (void)cancel;
@end
