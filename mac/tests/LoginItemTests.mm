// Substitute a test service. None of these checks register real login items.
#import "../LoginItem.h"
#import "../Localization.h"
#include <cassert>

@interface TestLoginService : NSObject
@property SMAppServiceStatus status;
@property BOOL deny, needsConsent;
@property int registrations, removals;
@end

@implementation TestLoginService
- (BOOL)registerAndReturnError:(NSError **)error {
    ++_registrations;
    if (_deny) {
        *error = [NSError errorWithDomain:@"test" code:1 userInfo:nil];
        return NO;
    }
    _status = _needsConsent ? SMAppServiceStatusRequiresApproval : SMAppServiceStatusEnabled;
    return YES;
}
- (BOOL)unregisterAndReturnError:(NSError **)error {
    ++_removals;
    if (_deny) {
        *error = [NSError errorWithDomain:@"test" code:2 userInfo:nil];
        return NO;
    }
    _status = SMAppServiceStatusNotRegistered;
    return YES;
}
@end

int main() {
    @autoreleasepool {
        TestLoginService *fake = [TestLoginService new];
        SMAppService *service = (id)fake;
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"" action:nil keyEquivalent:@""];
        NSString *normal = ShadeText(@"menu.login");
        NSString *pending = ShadeText(@"menu.loginPending");
        assert(normal.length && ![normal isEqual:@"menu.login"]);
        assert(pending.length && ![pending isEqual:@"menu.loginPending"] && ![pending isEqual:normal]);
        NSError *error = nil;
        auto refresh = [&]{ RefreshLoginItem(item, service.status); };
        refresh();
        assert(item.state == NSControlStateValueOff && [item.title isEqual:normal] && !fake.registrations);
        assert(LoginItemCommand(service, NO) == 1 && !fake.registrations);
        assert(LoginItemCommand(service, YES) == 0);
        assert(LoginItemCommand(service, YES) == 0 && fake.registrations == 1);
        refresh();
        assert(item.state == NSControlStateValueOn && [item.title isEqual:normal]);
        fake.deny = YES;
        assert(SetLoginItem(service, NO, &error) == SMAppServiceStatusEnabled && error);
        fake.deny = NO;
        assert(SetLoginItem(service, NO, &error) == SMAppServiceStatusNotRegistered && !error);
        assert(SetLoginItem(service, NO, &error) == SMAppServiceStatusNotRegistered && fake.removals == 2);
        fake.deny = YES;
        assert(SetLoginItem(service, YES, &error) == SMAppServiceStatusNotRegistered && error);
        fake.deny = NO;
        fake.needsConsent = YES;
        assert(LoginItemCommand(service, YES) == 2);
        refresh();
        assert(item.state == NSControlStateValueOff && [item.title isEqual:pending]);
        assert(LoginItemCommand(service, YES) == 2 && fake.registrations == 3);
        fake.status = SMAppServiceStatusEnabled;
        refresh();
        assert(item.state == NSControlStateValueOn && [item.title isEqual:normal]);
        fake.status = SMAppServiceStatusNotRegistered;
        refresh();
        assert(item.state == NSControlStateValueOff && fake.registrations == 3);
        printf("Login item menu and service tests passed [%s] %s\n",
               NSBundle.mainBundle.preferredLocalizations.firstObject.UTF8String, item.title.UTF8String);
    }
}
