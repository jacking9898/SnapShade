#import "Localization.h"
#import <Cocoa/Cocoa.h>

namespace {
NSString *const preference = @"interfaceLanguage";
NSString *const systemChoice = @"system";
NSBundle *currentBundle;

NSArray<NSString *> *languageCodes() {
    return @[systemChoice, @"zh-Hans", @"zh-Hant", @"en"];
}

NSString *selection() {
    NSString *value = [NSUserDefaults.standardUserDefaults stringForKey:preference];
    return value && [languageCodes() containsObject:value] ? value : systemChoice;
}

NSBundle *bundleFor(NSString *code) {
    if ([code isEqual:systemChoice]) return NSBundle.mainBundle;
    NSURL *folder = [NSBundle.mainBundle URLForResource:code withExtension:@"lproj"];
    return folder ? [NSBundle bundleWithURL:folder] : nil;
}
}

NSString *ShadeText(NSString *key, NSString *table) {
    if (!currentBundle) currentBundle = bundleFor(selection()) ?: NSBundle.mainBundle;
    return [currentBundle localizedStringForKey:key value:nil table:table];
}

BOOL ShadeSelectLanguage(NSString *code) {
    if (!code || ![languageCodes() containsObject:code]) return NO;
    NSBundle *bundle = bundleFor(code);
    if (!bundle) return NO;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if ([code isEqual:systemChoice]) [defaults removeObjectForKey:preference];
    else [defaults setObject:code forKey:preference];
    currentBundle = bundle;
    return YES;
}

NSMenuItem *ShadeLanguageMenuItem(id target, SEL action) {
    NSMenuItem *parent = [[NSMenuItem alloc] initWithTitle:ShadeText(@"menu.language")
                                                   action:nil keyEquivalent:@""];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:parent.title];
    NSString *chosen = selection();
    // Keep names readable even when the previous choice is unfamiliar.
    NSDictionary *names = @{systemChoice: ShadeText(@"language.system"),
                            @"zh-Hans": @"简体中文", @"zh-Hant": @"繁體中文", @"en": @"English"};
    for (NSString *code in languageCodes()) {
        NSMenuItem *item = [menu addItemWithTitle:names[code] action:action keyEquivalent:@""];
        item.representedObject = code;
        item.target = target;
        item.state = [code isEqual:chosen] ? NSControlStateValueOn : NSControlStateValueOff;
        if ([code isEqual:systemChoice]) [menu addItem:NSMenuItem.separatorItem];
    }
    parent.submenu = menu;
    return parent;
}
