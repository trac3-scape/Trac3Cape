#pragma once
#import <UIKit/UIKit.h>
NSArray<NSDictionary *> *VTModules(void);
@interface VTHomeVC : UITableViewController
@end
@interface VTModulesVC : UITableViewController
@end
@interface VTPacksVC : UITableViewController <UIDocumentPickerDelegate>
- (instancetype)initWithModule:(NSString *)module;
@end
@interface VTBackupsVC : UITableViewController
@end
