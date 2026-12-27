#import <Foundation/Foundation.h>

// Only a newer, stable release has a download URL.
@interface ShadeRelease : NSObject
@property(nonatomic, readonly) NSString *version;
@property(nonatomic, readonly) NSURL *url;
@property(nonatomic, readonly) NSUInteger size;
+ (instancetype)parse:(NSData *)data current:(NSString *)current;
- (BOOL)matches:(NSData *)archive;
@end

// One session per menu action, with callbacks on the main thread.
@interface ShadeDownload : NSObject <NSURLSessionDataDelegate>
- (void)check:(NSString *)version
     progress:(void (^)(NSString *version, double fraction))progress
   completion:(void (^)(ShadeRelease *release, NSData *archive, NSString *errorKey))completion;
- (void)cancel;
@end
