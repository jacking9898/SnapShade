#import "Release.h"
#import <CommonCrypto/CommonDigest.h>

static BOOL validVersion(NSString *value) {
    if (![value isKindOfClass:NSString.class] || value.length > 17) return NO;
    NSArray<NSString *> *parts = [value componentsSeparatedByString:@"."];
    if (parts.count != 3) return NO;
    for (NSString *part in parts) {
        if (part.length < 1 || part.length > 5 || part.intValue > 65535 ||
            ![part isEqualToString:@(part.intValue).stringValue] || part.intValue < 0) return NO;
    }
    return YES;
}

@implementation ShadeRelease {
    NSString *_digest;
}

+ (instancetype)parse:(NSData *)data current:(NSString *)current {
    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![json isKindOfClass:NSDictionary.class] || json[@"draft"] != (__bridge id)kCFBooleanFalse ||
        json[@"prerelease"] != (__bridge id)kCFBooleanFalse || !validVersion(current)) return nil;
    NSString *tag = json[@"tag_name"];
    if (![tag isKindOfClass:NSString.class] || ![tag hasPrefix:@"v"]) return nil;
    NSString *version = [tag substringFromIndex:1];
    if (!validVersion(version)) return nil;
    ShadeRelease *release = [self new];
    release->_version = version;
    if ([version compare:current options:NSNumericSearch] != NSOrderedDescending) return release;

    NSString *name = [NSString stringWithFormat:@"SnapShade-%@-mac-arm64-reduced.zip", version];
    NSString *path = [NSString stringWithFormat:
        @"https://github.com/jacking9898/SnapShade/releases/download/%@/%@", tag, name];
    if (![json[@"assets"] isKindOfClass:NSArray.class]) return nil;
    for (NSDictionary *asset in json[@"assets"]) {
        if (![asset isKindOfClass:NSDictionary.class] || ![name isEqual:asset[@"name"]]) continue;
        NSString *digest = asset[@"digest"];
        NSNumber *size = asset[@"size"];
        if (release->_url || ![path isEqual:asset[@"browser_download_url"]] ||
            ![@"uploaded" isEqual:asset[@"state"]] ||
            ![size isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)size) == CFBooleanGetTypeID() ||
            size.doubleValue < 1 ||
            size.doubleValue > 64 * 1024 * 1024 || size.unsignedIntegerValue != size.doubleValue ||
            ![digest isKindOfClass:NSString.class] || digest.length != 71 ||
            [digest rangeOfString:@"^sha256:[0-9a-f]{64}$" options:NSRegularExpressionSearch].location != 0)
            return nil;
        release->_url = [NSURL URLWithString:path];
        release->_digest = digest;
        release->_size = size.unsignedIntegerValue;
    }
    return release.url ? release : nil;
}

- (BOOL)matches:(NSData *)archive {
    if (!_url || archive.length != _size) return NO;
    unsigned char bytes[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(archive.bytes, (CC_LONG)archive.length, bytes);
    NSMutableString *hash = [NSMutableString stringWithString:@"sha256:"];
    for (auto byte : bytes) [hash appendFormat:@"%02x", byte];
    return [_digest isEqualToString:hash];
}
@end

BOOL ShadeDeliveryURL(NSURL *url) {
    return [url.scheme isEqual:@"https"] && !url.user && !url.password && !url.port && !url.fragment &&
        ([url.host isEqual:@"release-assets.githubusercontent.com"] ||
         [url.host isEqual:@"objects.githubusercontent.com"]);
}

@implementation ShadeDownload {
    NSURLSession *_session;
    NSString *_current;
    ShadeRelease *_release;
    NSMutableData *_buffer;
    void (^_progress)(NSString *, double);
    void (^_completion)(ShadeRelease *, NSData *, NSString *);
}

- (void)check:(NSString *)version progress:(void (^)(NSString *, double))progress
   completion:(void (^)(ShadeRelease *, NSData *, NSString *))completion {
    _current = version;
    _progress = [progress copy];
    _completion = [completion copy];
    _buffer = [NSMutableData data];
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.URLCache = nil;
    config.URLCredentialStorage = nil;
    config.HTTPCookieStorage = nil;
    config.timeoutIntervalForRequest = 20;
    config.timeoutIntervalForResource = 180;
    config.HTTPAdditionalHeaders = @{@"User-Agent": @"SnapShade-Updater"};
    _session = [NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:NSOperationQueue.mainQueue];
    NSURL *url = [NSURL URLWithString:@"https://api.github.com/repos/jacking9898/SnapShade/releases/latest"];
    [[_session dataTaskWithURL:url] resume];
}

- (void)cancel {
    [_session invalidateAndCancel];
    _session = nil;
    _buffer = nil;
    _progress = nil;
    _completion = nil;
}

- (void)finish:(NSString *)errorKey {
    auto completion = _completion;
    NSData *archive = _release.url && !errorKey ? _buffer : nil;
    [self cancel];
    if (completion) completion(_release, archive, errorKey);
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
 willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
 completionHandler:(void (^)(NSURLRequest *))completion {
    // The metadata URL must not redirect. A single asset redirect goes to GitHub's CDN.
    completion([_release.url isEqual:task.currentRequest.URL] && ShadeDeliveryURL(request.URL) ? request : nil);
}

- (NSUInteger)limit { return _release ? _release.size : 1024 * 1024; }

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
 didReceiveResponse:(NSURLResponse *)response
 completionHandler:(void (^)(NSURLSessionResponseDisposition))completion {
    NSInteger status = [(NSHTTPURLResponse *)response statusCode];
    BOOL valid = status == 200 && response.expectedContentLength <= (int64_t)self.limit;
    completion(valid ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
    if (!valid) [self finish:(status == 403 || status == 429) ? @"update.limit" : @"update.network"];
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    if (!_session) return;
    if (data.length > self.limit - _buffer.length) {
        [self finish:@"update.invalid"];
        return;
    }
    [_buffer appendData:data];
    if (_release) _progress(_release.version, (double)_buffer.length / _release.size);
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (!_session) return;
    if (error) {
        [self finish:@"update.network"];
    } else if (!_release) {
        _release = [ShadeRelease parse:_buffer current:_current];
        if (!_release.url) {
            [self finish:_release ? nil : @"update.invalid"];
            return;
        }
        _buffer = [NSMutableData data];
        _progress(_release.version, 0);
        [[_session dataTaskWithURL:_release.url] resume];
    } else {
        [self finish:[_release matches:_buffer] ? nil : @"update.invalid"];
    }
}
@end
