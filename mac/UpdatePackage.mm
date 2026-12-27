#import "UpdatePackage.h"
#import <Security/Security.h>
#include <stdio.h>

namespace {
BOOL runTar(NSURL *directory, NSArray<NSString *> *arguments, NSString **listing) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/tar"];
    task.arguments = arguments;
    task.currentDirectoryURL = directory;
    task.environment = @{@"LC_ALL": @"C", @"COPYFILE_DISABLE": @"1"};
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    NSPipe *pipe = listing ? [NSPipe pipe] : nil;
    if (pipe) task.standardOutput = pipe;
    if (![task launchAndReturnError:nil]) return NO;
    if (listing) {
        NSMutableData *data = [NSMutableData data];
        for (;;) {
            NSData *chunk = pipe.fileHandleForReading.availableData;
            if (!chunk.length) break;
            if (data.length + chunk.length > 128 * 1024) {
                [task terminate];
                [pipe.fileHandleForReading closeFile];
                [task waitUntilExit];
                return NO;
            }
            [data appendData:chunk];
        }
        *listing = [[NSString alloc] initWithData:data encoding:NSASCIIStringEncoding];
    }
    [task waitUntilExit];
    return task.terminationStatus == 0;
}

// SnapShade's ZIP contains only regular files and directories under one app.
// Reject links, traversal, unexpected paths and oversized archives before extraction.
BOOL unpack(NSURL *directory) {
    NSString *listing = nil;
    if (!runTar(directory, @[@"--numeric-owner", @"-tvf", @"update.zip"], &listing) ||
        !listing.length) return NO;
    NSRegularExpression *record = [NSRegularExpression regularExpressionWithPattern:
        @"^[-d][rwx-]{9}\\s+\\d+\\s+\\d+\\s+\\d+\\s+(\\d{1,9})\\s+\\S+\\s+\\d+\\s+\\S+\\s+"
         "SnapShade\\.app/(?:[A-Za-z0-9_-][A-Za-z0-9_.-]*/)*(?:[A-Za-z0-9_-][A-Za-z0-9_.-]*)?$"
        options:0 error:nil];
    NSUInteger bytes = 0;
    for (NSString *line in [listing componentsSeparatedByString:@"\n"]) {
        if (!line.length) continue;
        NSTextCheckingResult *match = [record firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
        if (!match) return NO;
        bytes += [line substringWithRange:[match rangeAtIndex:1]].integerValue;
        if (bytes > 128 * 1024 * 1024) return NO;
    }
    return runTar(directory, @[@"-xkf", @"update.zip", @"--no-same-owner",
                               @"--no-same-permissions", @"SnapShade.app"], nullptr);
}

NSDictionary *info(NSURL *app) {
    return [NSDictionary dictionaryWithContentsOfURL:
        [app URLByAppendingPathComponent:@"Contents/Info.plist"] error:nil];
}

BOOL sameSigner(NSURL *current, NSURL *candidate) {
    SecStaticCodeRef installed = nullptr, next = nullptr;
    SecRequirementRef identity = nullptr;
    SecCSFlags flags = kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode;
    BOOL ok = SecStaticCodeCreateWithPath((__bridge CFURLRef)current, 0, &installed) == errSecSuccess &&
        SecStaticCodeCheckValidity(installed, flags, nullptr) == errSecSuccess &&
        SecCodeCopyDesignatedRequirement(installed, 0, &identity) == errSecSuccess &&
        SecStaticCodeCreateWithPath((__bridge CFURLRef)candidate, 0, &next) == errSecSuccess &&
        SecStaticCodeCheckValidity(next, flags, identity) == errSecSuccess;
    if (next) CFRelease(next);
    if (identity) CFRelease(identity);
    if (installed) CFRelease(installed);
    return ok;
}
}

@implementation ShadeUpdatePackage {
    NSURL *_app;
    NSURL *_directory;
    NSURL *_candidate;
    NSString *_version;
    BOOL _swapped;
}

- (BOOL)valid {
    NSDictionary *current = info(_app), *next = info(_candidate);
    NSString *previous = current[@"CFBundleShortVersionString"];
    return [@"dev.snapshade.app" isEqual:current[@"CFBundleIdentifier"]] &&
        [@"dev.snapshade.app" isEqual:next[@"CFBundleIdentifier"]] &&
        [@"SnapShade" isEqual:next[@"CFBundleExecutable"]] &&
        [_version isEqual:next[@"CFBundleShortVersionString"]] &&
        [previous isKindOfClass:NSString.class] &&
        [_version compare:previous options:NSNumericSearch] == NSOrderedDescending &&
        sameSigner(_app, _candidate);
}

- (NSString *)prepare:(NSData *)archive version:(NSString *)version replacing:(NSURL *)app {
    NSFileManager *manager = NSFileManager.defaultManager;
    NSNumber *link = nil;
    BOOL writable = [app getResourceValue:&link forKey:NSURLIsSymbolicLinkKey error:nil] && !link.boolValue &&
        ![app.pathComponents containsObject:@"AppTranslocation"] &&
        [manager isWritableFileAtPath:app.URLByDeletingLastPathComponent.path];
    _app = app;
    _version = version;
    if (writable)
        _directory = [manager URLForDirectory:NSItemReplacementDirectory inDomain:NSUserDomainMask
                            appropriateForURL:app create:YES error:nil];
    // Verify the signature even when only a manual ZIP export is possible.
    if (!_directory) {
        writable = NO;
        NSURL *temp = [manager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
        if (![manager createDirectoryAtURL:temp withIntermediateDirectories:NO
             attributes:@{NSFilePosixPermissions: @0700} error:nil]) return @"update.writeFailed";
        _directory = temp;
    }
    if (![archive writeToURL:[_directory URLByAppendingPathComponent:@"update.zip"]
                     options:NSDataWritingWithoutOverwriting error:nil]) return @"update.writeFailed";
    _candidate = [_directory URLByAppendingPathComponent:@"SnapShade.app"];
    if (!unpack(_directory) || ![self valid]) return @"update.signature";
    return writable ? nil : @"update.readOnly";
}

- (BOOL)install {
    if (_swapped || !_candidate || ![self valid]) return NO;
    _swapped = renamex_np(_candidate.fileSystemRepresentation, _app.fileSystemRepresentation, RENAME_SWAP) == 0;
    return _swapped;
}

- (BOOL)rollback {
    if (!_swapped || renamex_np(_candidate.fileSystemRepresentation, _app.fileSystemRepresentation,
                                RENAME_SWAP) != 0) return NO;
    _swapped = NO;
    return YES;
}

- (void)finish {
    _swapped = NO;
    [self clean];
}

- (void)clean {
    // Never remove the backup after an unsuccessful rollback.
    if (!_swapped && _directory) {
        [NSFileManager.defaultManager removeItemAtURL:_directory error:nil];
        _directory = nil;
    }
}

- (void)dealloc { [self clean]; }
@end
