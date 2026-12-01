#import "VTTheme.h"
#import <objc/message.h>

UIColor *VTAccent(void) { return [UIColor colorWithRed:1 green:0.18 blue:0.24 alpha:1]; }
UIColor *VTPanel(void) { return [UIColor colorWithRed:0.085 green:0.065 blue:0.07 alpha:1]; }
void VTInstallTheme(void) {
    [[UIView appearance] setTintColor:VTAccent()];
    [[UISwitch appearance] setOnTintColor:VTAccent()];
    [[UITableView appearance] setBackgroundColor:UIColor.blackColor];
    [[UITableView appearance] setSeparatorColor:[UIColor colorWithWhite:0.19 alpha:1]];
    [[UITableViewCell appearance] setBackgroundColor:VTPanel()];
    [[UITextView appearance] setBackgroundColor:VTPanel()];
    [[UITextView appearance] setTextColor:UIColor.whiteColor];
    UINavigationBarAppearance *nav = [UINavigationBarAppearance new];
    [nav configureWithOpaqueBackground];
    nav.backgroundColor = UIColor.blackColor;
    nav.shadowColor = [UIColor colorWithRed:0.25 green:0.035 blue:0.055 alpha:1];
    nav.titleTextAttributes = @{NSForegroundColorAttributeName:UIColor.whiteColor};
    nav.largeTitleTextAttributes = @{NSForegroundColorAttributeName:UIColor.whiteColor};
    [UINavigationBar appearance].standardAppearance = nav;
    [UINavigationBar appearance].scrollEdgeAppearance = nav;
    [UINavigationBar appearance].compactAppearance = nav;
    [UINavigationBar appearance].translucent = NO;
    UITabBarAppearance *tabs = [UITabBarAppearance new];
    [tabs configureWithOpaqueBackground];
    tabs.backgroundColor = UIColor.blackColor;
    tabs.shadowColor = [UIColor colorWithRed:0.25 green:0.035 blue:0.055 alpha:1];
    for (UITabBarItemAppearance *item in @[tabs.stackedLayoutAppearance, tabs.inlineLayoutAppearance, tabs.compactInlineLayoutAppearance]) {
        item.normal.iconColor = UIColor.grayColor;
        item.normal.titleTextAttributes = @{NSForegroundColorAttributeName:UIColor.grayColor};
        item.selected.iconColor = VTAccent();
        item.selected.titleTextAttributes = @{NSForegroundColorAttributeName:VTAccent()};
    }
    [UITabBar appearance].standardAppearance = tabs;
    [UITabBar appearance].translucent = NO;
}

void VTStyleTabBar(UITabBar *bar) {
    UITabBarAppearance *appearance = [bar.standardAppearance copy];
    [appearance configureWithOpaqueBackground];
    appearance.backgroundColor = UIColor.blackColor;
    bar.standardAppearance = appearance;
    SEL setter = NSSelectorFromString(@"setScrollEdgeAppearance:");
    if ([bar respondsToSelector:setter]) ((void (*)(id,SEL,id))objc_msgSend)(bar,setter,appearance);
    bar.translucent = NO;
    bar.tintColor = VTAccent();
}

UIView *VTHeader(CGFloat width, NSString *title, NSString *subtitle) {
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 142)];
    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(20, 18, 4, 102)];
    line.backgroundColor = VTAccent(); line.layer.cornerRadius = 2;
    [header addSubview:line];
    UILabel *brand = [[UILabel alloc] initWithFrame:CGRectMake(38, 20, width - 58, 18)];
    brand.text = @"TRAC3CAPE / ACCESS ENGINE";
    brand.textColor = VTAccent(); brand.font = [UIFont monospacedSystemFontOfSize:10 weight:UIFontWeightBold];
    [header addSubview:brand];
    UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(36, 42, width - 56, 38)];
    name.text = title; name.textColor = UIColor.whiteColor;
    name.font = [UIFont systemFontOfSize:30 weight:UIFontWeightBold];
    name.adjustsFontSizeToFitWidth = YES;
    [header addSubview:name];
    UILabel *caption = [[UILabel alloc] initWithFrame:CGRectMake(38, 84, width - 58, 42)];
    caption.text = subtitle; caption.textColor = UIColor.lightGrayColor;
    caption.numberOfLines = 0; caption.font = [UIFont systemFontOfSize:12];
    caption.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [header addSubview:caption];
    return header;
}
