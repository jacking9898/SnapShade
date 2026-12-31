#import "Canvas.h"
#import <Carbon/Carbon.h>
#import <ImageIO/ImageIO.h>
#import "Capture.h"
#import "LoginItem.h"
#import "Localization.h"
#import "MenuIcon.h"
#import "UpdateController.h"
#import "UpdatePackage.h"
#import "WindowTargets.h"

static NSScreen *currentScreen() {
    NSPoint cursor = NSEvent.mouseLocation;
    for (NSScreen *screen in NSScreen.screens) {
        if (NSPointInRect(cursor, screen.frame)) return screen;
    }
    return NSScreen.mainScreen;
}

static CGImageRef loadImage(NSString *path) CF_RETURNS_RETAINED {
    NSURL *url = [NSURL fileURLWithPath:path];
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url, nullptr);
    if (!src) return nullptr;
    CGImageRef image = CGImageSourceCreateImageAtIndex(src, 0, nullptr);
    CFRelease(src);
    return image;
}

@interface SnapApp : NSObject <NSApplicationDelegate, NSMenuDelegate>
- (void)capture:(id)sender;
@end

static OSStatus pressed(EventHandlerCallRef, EventRef event, void *context) {
    EventHotKeyID key;
    if (GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, nullptr,
                          sizeof(key), nullptr, &key) != noErr || key.signature != 'SnSh' || key.id != 1)
        return eventNotHandledErr;
    [(__bridge SnapApp *)context capture:nil];
    return noErr;
}

@implementation SnapApp {
    NSStatusItem *_status;
    NSMenuItem *_loginItem;
    EventHotKeyRef _hotkey;
    ShadePanel *_panel;
    ShadeCapture *_capture;
    ShadeUpdateController *_update;
    BOOL _restarting;
    BOOL _demo;
}

- (void)registerShortcut {
    EventHotKeyID key = {'SnSh', 1};
    RegisterEventHotKey(kVK_ANSI_A, optionKey, key, GetApplicationEventTarget(), 0, &_hotkey);
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    PrepareRecognizer();
    NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
    if (args.count == 3 && [args[1] isEqual:@"--demo"]) {
        _demo = YES;
        CGImageRef image = loadImage(args[2]);
        if (image) [self show:image screen:currentScreen()];
        else [NSApp terminate:nil];
        CGImageRelease(image);
        return;
    }

    EventTypeSpec type = {kEventClassKeyboard, kEventHotKeyPressed};
    if (InstallApplicationEventHandler(pressed, 1, &type, (__bridge void *)self, nullptr) == noErr) {
        [self registerShortcut];
    }
    _status = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    _status.button.image = ShadeMenuIcon();
    [self refreshStatusMenu];
    if (args.count == 2 && [args[1] isEqual:@"--request-direct-access"]) {
        // Only the explicit setup launch requests consent. Ordinary launches
        // and hotkey presses never request a change to system permissions.
        if (!CGPreflightScreenCaptureAccess()) CGRequestScreenCaptureAccess();
    } else if (!_hotkey || ![NSUserDefaults.standardUserDefaults boolForKey:@"sawIntroduction"]) {
        [self help:nil];
        [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"sawIntroduction"];
    }
}

- (void)refreshStatusMenu {
    _status.button.toolTip = ShadeText(@"menu.tooltip");
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"SnapShade"];
    menu.delegate = self;
    [menu addItemWithTitle:ShadeText(@"menu.heading") action:nil keyEquivalent:@""];
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *shot = [menu addItemWithTitle:ShadeText(@"menu.capture") action:@selector(capture:)
        keyEquivalent:_hotkey ? @"a" : @""];
    shot.target = self;
    shot.keyEquivalentModifierMask = NSEventModifierFlagOption;
    [menu addItem:NSMenuItem.separatorItem];
    _loginItem = [menu addItemWithTitle:ShadeText(@"menu.login") action:@selector(toggleLogin:) keyEquivalent:@""];
    _loginItem.target = self;
    _loginItem.toolTip = ShadeText(@"menu.loginTooltip");
    [menu addItem:ShadeLanguageMenuItem(self, @selector(selectLanguage:))];
    [menu addItemWithTitle:ShadeText(@"menu.permission") action:@selector(directAccess:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:ShadeText(@"menu.help") action:@selector(help:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:ShadeText(@"menu.update") action:@selector(checkUpdate:) keyEquivalent:@""].target = self;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:ShadeText(@"menu.quit") action:@selector(terminate:) keyEquivalent:@"q"];
    _status.menu = menu;
}

- (void)selectLanguage:(NSMenuItem *)sender {
    if (ShadeSelectLanguage(sender.representedObject)) [self refreshStatusMenu];
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    RefreshLoginItem(_loginItem, SMAppService.mainAppService.status);
}

- (void)checkUpdate:(id)sender {
    if (_capture || _panel || NSApp.modalWindow || _restarting) return;
    if (_update) {
        [_update show];
        return;
    }
    _update = [ShadeUpdateController new];
    [_update check:^(ShadeUpdatePackage *package) {
        self->_update = nil;
        if (package && !self->_capture && !self->_panel) [self restartWith:package];
    }];
}

- (void)restartWith:(ShadeUpdatePackage *)package {
    _restarting = YES;
    NSURL *target = NSBundle.mainBundle.bundleURL;
    if (![package install]) {
        _restarting = NO;
        ShadeUpdateError(@"update.replaceFailed");
        return;
    }
    // Keep the old process available for rollback, but release its shortcut
    // before the new instance registers Option+A.
    if (_hotkey) UnregisterEventHotKey(_hotkey);
    _hotkey = nullptr;
    _status.button.enabled = NO;
    NSWorkspaceOpenConfiguration *launch = NSWorkspaceOpenConfiguration.configuration;
    launch.createsNewApplicationInstance = YES;
    launch.activates = NO;
    [NSWorkspace.sharedWorkspace openApplicationAtURL:target configuration:launch
        completionHandler:^(NSRunningApplication *app, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                self->_restarting = NO;
                if (app && !error && !app.terminated && app.processIdentifier != getpid()) {
                    [package finish];
                    [NSApp terminate:nil];
                } else {
                    BOOL restored = [package rollback];
                    [self registerShortcut];
                    [self refreshStatusMenu];
                    self->_status.button.enabled = YES;
                    ShadeUpdateError(restored ? @"update.replaceFailed" : @"update.restoreFailed");
                }
            });
        }];
}

- (void)toggleLogin:(id)sender {
    SMAppService *service = SMAppService.mainAppService;
    BOOL enable = service.status != SMAppServiceStatusEnabled;
    NSError *error = nil;
    auto status = SetLoginItem(service, enable, &error);
    RefreshLoginItem(_loginItem, status);
    if (status == (enable ? SMAppServiceStatusEnabled : SMAppServiceStatusNotRegistered)) return;

    NSAlert *alert = [NSAlert new];
    if (status == SMAppServiceStatusRequiresApproval) {
        alert.messageText = ShadeText(@"login.approvalTitle");
        alert.informativeText = ShadeText(@"login.approvalMessage");
        [alert addButtonWithTitle:ShadeText(@"login.openSettings")];
        [alert addButtonWithTitle:ShadeText(@"button.cancel")];
        [NSApp activate];
        if ([alert runModal] == NSAlertFirstButtonReturn) [SMAppService openSystemSettingsLoginItems];
    } else {
        alert.messageText = enable ? ShadeText(@"login.enableFailed") : ShadeText(@"login.disableFailed");
        alert.informativeText = error.localizedDescription ?: ShadeText(@"login.checkSettings");
        [alert addButtonWithTitle:ShadeText(@"button.ok")];
        [NSApp activate];
        [alert runModal];
    }
}

- (void)help:(id)sender {
    if (_capture || _panel || NSApp.modalWindow) return;
    NSAlert *alert = [NSAlert new];
    alert.messageText = _hotkey ? ShadeText(@"help.title") : ShadeText(@"help.noShortcutTitle");
    NSString *intro = _hotkey ? ShadeText(@"help.intro") : ShadeText(@"help.noShortcutIntro");
    alert.informativeText = [intro stringByAppendingFormat:@"\n\n%@", ShadeText(@"help.instructions")];
    [alert addButtonWithTitle:ShadeText(@"help.start")];
    [alert addButtonWithTitle:ShadeText(@"button.ok")];
    [NSApp activate];
    if ([alert runModal] == NSAlertFirstButtonReturn) [self capture:alert];
}

- (void)capture:(id)sender {
    if (_panel && !sender) [(ShadeCanvas *)_panel.contentView finishRecording];
    if (_capture || _panel || NSApp.modalWindow || _demo || _restarting) return;
    _update.suspended = YES;
    _capture = [ShadeCapture new];
    NSScreen *screen = currentScreen();
    // Let the status menu close before freezing the screen or showing the picker.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, sender ? 130 * NSEC_PER_MSEC : 0),
                   dispatch_get_main_queue(), ^{
        [self->_capture startOnScreen:screen completion:^(CGImageRef image, NSScreen *target, NSString *error) {
            self->_capture = nil;
            if (image) [self show:image screen:target];
            else if (error) {
                NSAlert *alert = [NSAlert new];
                alert.messageText = ShadeText(@"capture.errorTitle");
                alert.informativeText = error;
                [alert addButtonWithTitle:ShadeText(@"button.close")];
                [NSApp activate];
                [alert runModal];
            }
            if (!self->_panel) self->_update.suspended = NO;
        }];
    });
}

- (void)directAccess:(id)sender {
    if (_capture || _panel || NSApp.modalWindow) return;
    BOOL granted = CGPreflightScreenCaptureAccess();
    NSAlert *alert = [NSAlert new];
    alert.messageText = granted ? ShadeText(@"permission.grantedTitle") : ShadeText(@"permission.title");
    alert.informativeText = granted ? ShadeText(@"permission.grantedMessage") : ShadeText(@"permission.message");
    [alert addButtonWithTitle:granted ? ShadeText(@"button.ok") : ShadeText(@"permission.keepPicker")];
    if (!granted) [alert addButtonWithTitle:ShadeText(@"permission.request")];
    [alert addButtonWithTitle:ShadeText(@"permission.openSettings")];
    [NSApp activate];
    NSModalResponse choice = [alert runModal];
    if (!granted && choice == NSAlertSecondButtonReturn) {
        CGRequestScreenCaptureAccess();
    } else if (choice == (granted ? NSAlertSecondButtonReturn : NSAlertThirdButtonReturn)) {
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:
            @"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"]];
    }
}

- (void)show:(CGImageRef)image screen:(NSScreen *)screen {
    NSRect bounds = NSMakeRect(0, 0, screen.frame.size.width, screen.frame.size.height);
    ShadeCanvas *canvas = [[ShadeCanvas alloc] initWithImage:image frame:bounds];
    canvas.demo = _demo;
    __weak SnapApp *owner = self;
    canvas.onExit = ^{ [owner endCapture]; };
    _panel = [[ShadePanel alloc] initWithContentRect:screen.frame
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    _panel.releasedWhenClosed = NO;
    _panel.restorable = NO;
    _panel.hidesOnDeactivate = NO;
    _panel.hasShadow = NO;
    _panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
        NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorIgnoresCycle;
    _panel.level = NSScreenSaverWindowLevel;
    _panel.contentView = canvas;
    [canvas scan];
    if (!_demo) {
        NSArray<NSValue *> *targets = ShadeWindowTargets(screen);
        NSPoint cursor = [_panel convertPointFromScreen:NSEvent.mouseLocation];
        [canvas setWindowTargets:targets initialPointer:[canvas convertPoint:cursor fromView:nil]];
        _panel.acceptsMouseMovedEvents = YES;
    }
    [_panel makeKeyAndOrderFront:nil];
    [_panel makeFirstResponder:canvas];
}

- (void)endCapture {
    [(ShadeCanvas *)_panel.contentView stopRecording];
    [(ShadeCanvas *)_panel.contentView stopScroll];
    [_panel close];
    _panel = nil;
    _update.suspended = NO;
    if (_demo) [NSApp terminate:nil];
}

- (void)applicationDidChangeScreenParameters:(NSNotification *)notification {
    if (_panel) [self endCapture];
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    return _restarting ? NSTerminateCancel : NSTerminateNow;
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    [(ShadeCanvas *)_panel.contentView stopRecording];
    [_update cancel];
    [_capture cancel];
    if (_hotkey) UnregisterEventHotKey(_hotkey);
    FinishRecognizer();
}
@end

int main(int argc, const char *[]) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
        // Exit before installing another status item or registering the hotkey.
        if (argc == 2 && ([args[1] isEqual:@"--check-login-item"] ||
                          [args[1] isEqual:@"--enable-login-item"])) {
            return LoginItemCommand(SMAppService.mainAppService, [args[1] isEqual:@"--enable-login-item"]);
        }
        if (argc == 2 && [args[1] isEqual:@"--check-direct-access"]) {
            puts(CGPreflightScreenCaptureAccess() ? "granted" : "not-granted");
            return 0;
        }
        // Allow process-local language preferences after the two preview paths.
        if (argc >= 4 && [args[1] isEqual:@"--preview"]) {
            CGImageRef image = loadImage(args[2]);
            if (!image) return 2;
            PrepareRecognizer();
            BOOL ok = RenderPreview(image, [NSURL fileURLWithPath:args[3]]);
            FinishRecognizer();
            CGImageRelease(image);
            return ok ? 0 : 1;
        }
        SnapApp *__attribute__((objc_precise_lifetime)) delegate = [SnapApp new];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
