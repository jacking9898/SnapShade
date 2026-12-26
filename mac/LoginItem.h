#import <Cocoa/Cocoa.h>
#import <ServiceManagement/ServiceManagement.h>

// The system is the sole source of truth, including changes in System Settings.
void RefreshLoginItem(NSMenuItem *item, SMAppServiceStatus status);
SMAppServiceStatus SetLoginItem(SMAppService *service, BOOL enable, NSError **error);
int LoginItemCommand(SMAppService *service, BOOL enable);
