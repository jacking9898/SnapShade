#import <Foundation/Foundation.h>

// Staging and rollback stay on the same volume. No privileged helper is needed.
@interface ShadeUpdatePackage : NSObject
- (NSString *)prepare:(NSData *)archive version:(NSString *)version replacing:(NSURL *)app;
- (BOOL)install;
- (BOOL)rollback;
- (void)finish;
@end
