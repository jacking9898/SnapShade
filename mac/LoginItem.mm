#import "LoginItem.h"
#import "Localization.h"

void RefreshLoginItem(NSMenuItem *item, SMAppServiceStatus status) {
    item.state = status == SMAppServiceStatusEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    item.title = status == SMAppServiceStatusRequiresApproval
        ? ShadeText(@"menu.loginPending") : ShadeText(@"menu.login");
}

SMAppServiceStatus SetLoginItem(SMAppService *service, BOOL enable, NSError **error) {
    if (error) *error = nil;
    SMAppServiceStatus current = service.status;
    if (enable) {
        if (current == SMAppServiceStatusEnabled || current == SMAppServiceStatusRequiresApproval)
            return current;
        [service registerAndReturnError:error];
    } else {
        if (current == SMAppServiceStatusNotRegistered) return current;
        [service unregisterAndReturnError:error];
    }
    // Successful registration can still leave the app awaiting user approval.
    return service.status;
}

int LoginItemCommand(SMAppService *service, BOOL enable) {
    NSError *error = nil;
    auto status = enable ? SetLoginItem(service, YES, &error) : service.status;
    if (error && status != SMAppServiceStatusEnabled)
        fprintf(stderr, "%s (%ld)\n", error.domain.UTF8String, (long)error.code);
    switch (status) {
        case SMAppServiceStatusEnabled: puts("enabled"); return 0;
        case SMAppServiceStatusRequiresApproval: puts("requires-approval"); return 2;
        case SMAppServiceStatusNotRegistered: puts("not-registered"); return 1;
        default: puts("unavailable"); return 3;
    }
}
