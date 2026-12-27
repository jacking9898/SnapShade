#import <Cocoa/Cocoa.h>
#import "../Localization.h"
#include <cassert>

@interface LanguageTarget : NSObject
@property(nonatomic, strong) NSMenuItem *parent;
@end

@implementation LanguageTarget
- (void)refresh {
    self.parent = ShadeLanguageMenuItem(self, @selector(selectLanguage:));
}
- (void)selectLanguage:(NSMenuItem *)sender {
    BOOL selected = ShadeSelectLanguage(sender.representedObject);
    assert(selected);
    [self refresh];
}
- (void)choose:(NSString *)code {
    NSMenu *menu = self.parent.submenu;
    NSInteger index = [menu indexOfItemWithRepresentedObject:code];
    assert(index >= 0);
    [menu performActionForItemAtIndex:index];
}
- (void)check:(NSString *)code title:(NSString *)title system:(NSString *)system
      capture:(NSString *)capture copy:(NSString *)copy {
    assert([self.parent.title isEqual:title]);
    NSMenu *menu = self.parent.submenu;
    assert(menu.numberOfItems == 5);
    assert([[menu itemAtIndex:0].title isEqual:system]);
    assert([[menu itemAtIndex:2].title isEqual:@"简体中文"]);
    assert([[menu itemAtIndex:3].title isEqual:@"繁體中文"]);
    assert([[menu itemAtIndex:4].title isEqual:@"English"]);
    NSInteger checked = 0;
    for (NSMenuItem *item in menu.itemArray) {
        if (item.state == NSControlStateValueOn) {
            ++checked;
            assert([item.representedObject isEqual:code]);
        }
    }
    assert(checked == 1);
    assert([ShadeText(@"menu.capture") isEqual:capture]);
    assert([ShadeText(@"tool.copy", @"Editor") isEqual:copy]);
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 2 || ![NSBundle.mainBundle.bundleIdentifier
                          isEqual:@"dev.snapshade.tests.language-tests"]) return 1;
        [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
        NSString *phase = @(argv[1]);
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        if ([phase isEqual:@"choose"]) [defaults removeObjectForKey:@"interfaceLanguage"];
        LanguageTarget *target = [LanguageTarget new];
        [target refresh];
        if ([phase isEqual:@"choose"]) {
            [target check:@"system" title:@"Language" system:@"Follow System" capture:@"Capture Area" copy:@"Copy"];
            [target choose:@"zh-Hant"];
            assert([ShadeText(@"menu.update") isEqual:@"檢查更新…"]);
            [target check:@"zh-Hant" title:@"語言" system:@"跟隨系統" capture:@"擷取範圍" copy:@"複製"];
            [target choose:@"en"];
            assert([ShadeText(@"menu.update") isEqual:@"Check for Updates…"]);
            [target check:@"en" title:@"Language" system:@"Follow System" capture:@"Capture Area" copy:@"Copy"];
            [target choose:@"zh-Hans"];
            assert([ShadeText(@"menu.update") isEqual:@"检查更新…"]);
            assert(!ShadeSelectLanguage(@"invalid"));
            [target check:@"zh-Hans" title:@"语言" system:@"跟随系统" capture:@"截取区域" copy:@"复制"];
        } else if ([phase isEqual:@"reopen"]) {
            [target check:@"zh-Hans" title:@"语言" system:@"跟随系统" capture:@"截取区域" copy:@"复制"];
            [target choose:@"system"];
            assert(![defaults objectForKey:@"interfaceLanguage"]);
            [target check:@"system" title:@"Language" system:@"Follow System" capture:@"Capture Area" copy:@"Copy"];
        } else if ([phase isEqual:@"system"]) {
            [target check:@"system" title:@"語言" system:@"跟隨系統" capture:@"擷取範圍" copy:@"複製"];
        } else return 1;
        [defaults synchronize];
        printf("Language menu %s passed\n", argv[1]);
    }
}
