#import "../UpdatePackage.h"
#include <cassert>

// Usage: update-package-tests path/to/old.app path/to/new.zip version [invalid.zip]
// All modifications are confined to a disposable copy of the old app.
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc != 4 && argc != 5) return 2;
        NSFileManager *manager = NSFileManager.defaultManager;
        NSURL *root = [manager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
        NSURL *app = [root URLByAppendingPathComponent:@"SnapShade.app"];
        assert([manager createDirectoryAtURL:root withIntermediateDirectories:NO attributes:nil error:nil]);
        assert([manager copyItemAtURL:[NSURL fileURLWithPath:@(argv[1])] toURL:app error:nil]);
        NSData *archive = [NSData dataWithContentsOfFile:@(argv[2])];
        NSString *version = @(argv[3]);
        NSURL *info = [app URLByAppendingPathComponent:@"Contents/Info.plist"];
        auto readVersion = [&]() {
            return [NSDictionary dictionaryWithContentsOfURL:info error:nil][@"CFBundleShortVersionString"];
        };
        NSString *old = readVersion();
        assert(old && archive);
        assert([[[ShadeUpdatePackage new] prepare:archive version:@"0.0.0" replacing:app] isEqual:@"update.signature"]);
        if (argc == 5) {
            NSData *broken = [NSData dataWithContentsOfFile:@(argv[4])];
            assert(broken && [[[ShadeUpdatePackage new] prepare:broken version:version replacing:app]
                              isEqual:@"update.signature"]);
        }
        ShadeUpdatePackage *package = [ShadeUpdatePackage new];
        NSString *failure = [package prepare:archive version:version replacing:app];
        if (failure) fprintf(stderr, "Staging failed: %s\n", failure.UTF8String);
        assert(!failure && [readVersion() isEqual:old]);
        assert([package install] && [readVersion() isEqual:version]);
        assert([package rollback] && [readVersion() isEqual:old]);
        assert([package install] && [readVersion() isEqual:version]);
        [package finish];
        assert([readVersion() isEqual:version]);
        assert([manager removeItemAtURL:root error:nil]);
        printf("Signed update %s -> %s, rejection and rollback passed\n", old.UTF8String, version.UTF8String);
    }
}
