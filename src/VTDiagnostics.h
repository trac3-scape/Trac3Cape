#pragma once
#import <Foundation/Foundation.h>
extern NSString *const VTDiagnosticsChanged;
NSString *VTDeviceModel(void);
NSString *VTOSBuild(void);
BOOL VTIsSupportedIOSVersion(void);
@interface VTDiagnostics : NSObject
@property (nonatomic, readonly) BOOL running;
@property (nonatomic, copy, readonly) NSDictionary *report;
@property (nonatomic, copy, readonly) NSString *phase;
+ (instancetype)shared;
- (void)run;
- (void)prepareDeviceProfile;
- (NSString *)status;
@end
