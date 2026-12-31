#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#include "SnapShade.hpp"

// Use the serial recognition queue to append. Once sealed the masked clip
// can be scrubbed on the main thread or exported on a background queue.
@interface ShadeRecordingClip : NSObject
@property(nonatomic, readonly) int width, height;
@property(nonatomic, readonly) int analysisWidth, analysisHeight;
@property(nonatomic, readonly) NSUInteger count;
@property(nonatomic, readonly) double duration;
- (instancetype)initWithCrop:(CGRect)crop radius:(CGFloat)pixelRadius;
- (BOOL)seed:(CGImageRef)screen automatic:(const std::vector<snap::Rect>&)automatic
      manual:(const std::vector<snap::Rect>&)manual;
- (BOOL)append:(CGImageRef)frame at:(double)seconds;
- (void)seal:(double)seconds;
- (CGImageRef)previewAt:(double)seconds CF_RETURNS_RETAINED;
- (BOOL)write:(NSURL *)file gif:(BOOL)gif progress:(BOOL (^)(double))progress;
- (BOOL)write:(NSURL *)file gif:(BOOL)gif gifEdge:(int)edge progress:(BOOL (^)(double))progress;
@end
