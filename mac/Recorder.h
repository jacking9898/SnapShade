#import <Cocoa/Cocoa.h>
#include "SnapShade.hpp"

@interface ShadeRecorder : NSObject
- (void)begin:(NSWindow *)editor crop:(CGRect)crop source:(CGImageRef)image
       radius:(CGFloat)pixelRadius automatic:(const std::vector<snap::Rect>&)automatic
       manual:(const std::vector<snap::Rect>&)manual queue:(dispatch_queue_t)recognition
   completion:(void (^)(BOOL saved, NSString *error))completion;
- (void)finishCapture;
- (void)invalidate;
@end
