#import "UpdateController.h"
#import "UpdatePackage.h"
#import "Localization.h"
#import "Release.h"

static NSAlert *message(NSString *title, NSString *details) {
    NSAlert *alert = [NSAlert new];
    alert.messageText = ShadeText(title);
    alert.informativeText = details;
    [NSApp activate];
    return alert;
}

void ShadeUpdateError(NSString *key) {
    NSAlert *alert = message(@"update.failed", ShadeText(key));
    [alert addButtonWithTitle:ShadeText(@"button.ok")];
    [alert runModal];
}

@implementation ShadeUpdateController {
    ShadeDownload *_download;
    NSPanel *_panel;
    NSProgressIndicator *_bar;
    NSTextField *_label;
    NSString *_current;
    NSString *_error;
    ShadeRelease *_release;
    ShadeUpdatePackage *_package;
    NSData *_manualArchive;
    BOOL _ready;
    void (^_completion)(ShadeUpdatePackage *);
}

- (void)check:(void (^)(ShadeUpdatePackage *))completion {
    _completion = [completion copy];
    _current = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    _panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 384, 120)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    _panel.releasedWhenClosed = NO;
    _panel.hidesOnDeactivate = NO;
    _panel.title = @"SnapShade";
    _label = [NSTextField labelWithString:ShadeText(@"update.checking")];
    _label.frame = NSMakeRect(20, 81, 344, 22);
    _bar = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(20, 57, 344, 16)];
    _bar.indeterminate = YES;
    [_bar startAnimation:nil];
    NSButton *cancel = [NSButton buttonWithTitle:ShadeText(@"button.cancel") target:self action:@selector(stop:)];
    cancel.frame = NSMakeRect(251, 12, 118, 32);
    cancel.keyEquivalent = @"\033";
    [_panel.contentView addSubview:_label];
    [_panel.contentView addSubview:_bar];
    [_panel.contentView addSubview:cancel];
    [_panel center];
    [self show];

    _download = [ShadeDownload new];
    __weak ShadeUpdateController *owner = self;
    [_download check:_current progress:^(NSString *version, double fraction) {
        [owner progress:version fraction:fraction];
    } completion:^(ShadeRelease *release, NSData *data, NSString *error) {
        [owner received:release data:data error:error];
    }];
}

- (void)progress:(NSString *)version fraction:(double)fraction {
    _bar.indeterminate = NO;
    _bar.doubleValue = 100 * fraction;
    _label.stringValue = [NSString stringWithFormat:ShadeText(@"update.downloading"), version, 100 * fraction];
}

- (void)received:(ShadeRelease *)release data:(NSData *)archive error:(NSString *)error {
    _download = nil;
    _release = release;
    if (!archive) {
        _error = error;
        _ready = YES;
        [self show];
        return;
    }
    _label.stringValue = ShadeText(@"update.verifying");
    NSURL *app = NSBundle.mainBundle.bundleURL;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        ShadeUpdatePackage *package = [ShadeUpdatePackage new];
        NSString *failure = [package prepare:archive version:release.version replacing:app];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self->_completion) return;
            self->_error = failure;
            if ([failure isEqual:@"update.readOnly"]) self->_manualArchive = archive;
            if (!failure) self->_package = package;
            self->_ready = YES;
            [self show];
        });
    });
}

- (void)setSuspended:(BOOL)value {
    _suspended = value;
    if (value) [_panel orderOut:nil];
    else [self show];
}

- (void)show {
    if (!_completion || _suspended) return;
    if (!_ready) {
        [NSApp activate];
        [_panel makeKeyAndOrderFront:nil];
        return;
    }
    [_panel orderOut:nil];
    if (NSApp.modalWindow) {
        [self performSelector:@selector(show) withObject:nil afterDelay:0.4];
        return;
    }
    ShadeUpdatePackage *selected = nil;
    if (_package) {
        NSAlert *alert = message(@"update.ready", [NSString stringWithFormat:
            ShadeText(@"update.details"), _current, _release.version]);
        [alert addButtonWithTitle:ShadeText(@"update.install")];
        [alert addButtonWithTitle:ShadeText(@"update.later")].keyEquivalent = @"\033";
        if ([alert runModal] == NSAlertFirstButtonReturn) selected = _package;
    } else if (_manualArchive) {
        NSAlert *alert = message(@"update.manual", ShadeText(_error));
        [alert addButtonWithTitle:ShadeText(@"update.save")];
        [alert addButtonWithTitle:ShadeText(@"button.cancel")];
        if ([alert runModal] == NSAlertFirstButtonReturn) {
            NSSavePanel *save = NSSavePanel.savePanel;
            save.nameFieldStringValue = _release.url.lastPathComponent;
            if ([save runModal] == NSModalResponseOK &&
                ![_manualArchive writeToURL:save.URL options:NSDataWritingAtomic error:nil])
                ShadeUpdateError(@"update.writeFailed");
        }
    } else if (_error) {
        ShadeUpdateError(_error);
    } else {
        NSAlert *alert = message(@"update.current", [NSString stringWithFormat:
            ShadeText(@"update.version"), _current, _release.version]);
        [alert addButtonWithTitle:ShadeText(@"button.ok")];
        [alert runModal];
    }
    [self finish:selected];
}

- (void)finish:(ShadeUpdatePackage *)selection {
    [_panel close];
    [_download cancel];
    auto completion = _completion;
    _completion = nil;
    if (completion) completion(selection);
}

- (void)stop:(id)sender { [self cancel]; }
- (void)cancel { [self finish:nil]; }
@end
