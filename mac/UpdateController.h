#import <Cocoa/Cocoa.h>

@class ShadeUpdatePackage;
@interface ShadeUpdateController : NSObject
@property(nonatomic) BOOL suspended;
- (void)check:(void (^)(ShadeUpdatePackage *package))completion;
- (void)show;
- (void)cancel;
@end

void ShadeUpdateError(NSString *key);
