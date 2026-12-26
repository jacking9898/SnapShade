#import <Foundation/Foundation.h>

@class NSMenuItem;

// SnapShade UI runs on the main thread. The system choice delegates to
// NSBundle, including any per-app language configured in System Settings.
NSString *ShadeText(NSString *key, NSString *table = nil);
NSMenuItem *ShadeLanguageMenuItem(id target, SEL action);
BOOL ShadeSelectLanguage(NSString *code);
