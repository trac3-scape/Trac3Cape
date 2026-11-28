#pragma once
#import <UIKit/UIKit.h>

extern NSString *const VTRecoveryChanged;
extern NSString *const VTFullBootCompleted;
NSString *VTBeginChange(NSString *container, NSString *relativePath, NSString **error);
void VTFinishChange(NSString *journal, BOOL success);
BOOL VTRecoveryBusy(void);
void VTShowFullBoot(UIViewController *controller);
NSArray<NSDictionary *> *VTRecoveryEntries(void);
