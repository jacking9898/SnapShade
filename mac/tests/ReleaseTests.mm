#import "../Release.h"
#include <cassert>

BOOL ShadeDeliveryURL(NSURL *url);

static void offline() {
    NSString *name = @"SnapShade-0.1.12-mac-arm64-reduced.zip";
    NSString *link = [@"https://github.com/jacking9898/SnapShade/releases/download/v0.1.12/"
                      stringByAppendingString:name];
    NSMutableDictionary *asset = [@{
        @"name": name, @"state": @"uploaded", @"browser_download_url": link, @"size": @3,
        @"digest": @"sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    } mutableCopy];
    NSMutableDictionary *info = [@{@"tag_name": @"v0.1.12", @"draft": @NO,
        @"prerelease": @NO, @"assets": @[asset]} mutableCopy];
    auto parse = [&](NSString *current) {
        NSData *json = [NSJSONSerialization dataWithJSONObject:info options:0 error:nil];
        return [ShadeRelease parse:json current:current];
    };
    assert(!parse(@"0.1.12").url && !parse(@"0.1.13").url && !parse(@"0.10.0").url);
    assert([parse(@"0.1.9").url.absoluteString isEqual:link]);
    assert([parse(@"0.1.9") matches:[NSData dataWithBytes:"abc" length:3]]);
    assert(![parse(@"0.1.9") matches:[NSData dataWithBytes:"xyz" length:3]]);
    assert(![parse(@"0.1.9") matches:[NSData dataWithBytes:"ab" length:2]]);
    for (id value in @[@"v0.1.012", @"v0.1.13-beta.1", @"v0.2", @"v1.0.0/..", @3, NSNull.null]) {
        info[@"tag_name"] = value;
        assert(!parse(@"1.0.0"));
    }
    info[@"tag_name"] = @"v0.1.12";
    for (NSString *key in @[@"prerelease", @"draft"]) {
        info[key] = @YES;
        assert(!parse(@"0.1.9"));
        info[key] = @NO;
    }
    info[@"assets"] = @[asset, asset];
    assert(!parse(@"0.1.9"));
    info[@"assets"] = @[asset];
    NSDictionary *invalid = @{@"browser_download_url": @"https://github.com/other",
        @"digest": @"sha256:invalid", @"name": @"other.zip", @"size": @(1 << 30), @"state": @"new"};
    for (NSString *key in invalid) {
        id original = asset[key];
        asset[key] = invalid[key];
        assert(!parse(@"0.1.9"));
        [asset removeObjectForKey:key];
        assert(!parse(@"0.1.9"));
        asset[key] = original;
    }
    assert(ShadeDeliveryURL([NSURL URLWithString:@"https://release-assets.githubusercontent.com/a?b=c"]));
    for (NSString *url in @[@"http://objects.githubusercontent.com/a",
                            @"https://objects.githubusercontent.com.evil.example/a",
                            @"https://user@objects.githubusercontent.com/a", @"https://example.com/a"])
        assert(!ShadeDeliveryURL([NSURL URLWithString:url]));
    puts("Update metadata, versions, redirects and SHA-256 passed");
}

// Optional smoke test against the public release, never installs or starts it.
int main(int argc, char **argv) {
    @autoreleasepool {
        offline();
        if (argc != 3) return 0;
        __block BOOL done = NO;
        __block BOOL ok = NO;
        ShadeDownload *download = [ShadeDownload new];
        [download check:@(argv[1]) progress:^(NSString *, double) {}
            completion:^(ShadeRelease *release, NSData *data, NSString *key) {
                printf("GitHub: %s, %lu bytes, %s\n", release.version.UTF8String ?: "-",
                       (unsigned long)data.length, key.UTF8String ?: "ok");
                ok = !key && (data ? [data writeToFile:@(argv[2]) options:NSDataWritingWithoutOverwriting error:nil]
                                   : strcmp(argv[2], "-") == 0);
                done = YES;
            }];
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:190];
        while (!done && deadline.timeIntervalSinceNow > 0)
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
        return ok ? 0 : 1;
    }
}
