#pragma once
#import <UIKit/UIKit.h>
NSArray<NSDictionary *> *VTRecipes(void);
NSDictionary *VTRecipeState(NSDictionary *recipe, NSDictionary *gestalt);
NSString *VTRecipeWarning(NSDictionary *recipe, NSDictionary *gestalt);
UIView *VTWarningSwitch(UISwitch *toggle, NSString *warning);
@interface VTRecipesVC : UITableViewController
- (instancetype)initWithModule:(NSString *)module;
@end
