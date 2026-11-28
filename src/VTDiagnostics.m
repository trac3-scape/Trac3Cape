#import "VTDiagnostics.h"
#import "BQCore.h"
#import "VTRecipes.h"
#import "VTRecovery.h"
#import "VTAccessManager.h"
#import <sys/sysctl.h>
#import <sys/stat.h>

NSString *const VTDiagnosticsChanged = @"VTDiagnosticsChanged";
static NSString *VTSystemString(const char *name) {
    size_t length = 0;
    if (sysctlbyname(name, NULL, &length, NULL, 0) != 0 || length == 0) return @"unknown";
    char *buffer = calloc(length, 1);
    if (!buffer) return @"unknown";
    NSString *value = sysctlbyname(name, buffer, &length, NULL, 0) == 0 ? [NSString stringWithUTF8String:buffer] : nil;
    free(buffer); return value ?: @"unknown";
}
NSString *VTDeviceModel(void) { return VTSystemString("hw.machine"); }
NSString *VTOSBuild(void) { return VTSystemString("kern.osversion"); }
BOOL VTIsSupportedIOSVersion(void) {
    NSOperatingSystemVersion version = NSProcessInfo.processInfo.operatingSystemVersion;
    if (version.majorVersion < 16 || version.majorVersion > 27) return NO;
    return version.majorVersion < 27 || version.minorVersion <= 3;
}
