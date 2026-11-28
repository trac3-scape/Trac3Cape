#import "RootTabBarController.h"
#import "VTCheckVC.h"
#import "VTLaunchJournal.h"
#import "Trac3CapeHome.h"
#import "LogVC.h"

@interface VTLazyTabRoot : UIViewController
@property (nonatomic, copy) UIViewController *(^factory)(void);
@property (nonatomic) BOOL opened;
@end

@implementation VTLazyTabRoot
- (void)viewDidLoad { [super viewDidLoad]; self.view.backgroundColor = UIColor.blackColor; }
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.opened || !self.factory) return;
    self.opened = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            VTJournalWrite("User selected a lazy tab; constructing its controller");
            UIViewController *controller = self.factory();
            if (controller) [self.navigationController setViewControllers:@[controller] animated:NO];
        } @catch (NSException *exception) {
            VTJournalWrite("LAZY_TAB_EXCEPTION");
            VTJournalWrite(exception.reason.UTF8String);
            self.opened = NO;
        }
    });
}
@end

@implementation RootTabBarController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.tabBar.tintColor = UIColor.systemRedColor;
    self.tabBar.barTintColor = UIColor.blackColor;
    UINavigationController *(^nav)(UIViewController *, NSString *, NSString *) = ^UINavigationController *(UIViewController *root, NSString *title, NSString *icon) {
        root.title = title;
        UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:root];
        navigation.tabBarItem = [[UITabBarItem alloc] initWithTitle:title image:[UIImage systemImageNamed:icon] selectedImage:[UIImage systemImageNamed:icon]];
        navigation.navigationBar.barTintColor = UIColor.blackColor;
        navigation.navigationBar.tintColor = UIColor.systemRedColor;
        navigation.navigationBar.titleTextAttributes = @{NSForegroundColorAttributeName:UIColor.whiteColor};
        return navigation;
    };
    VTLazyTabRoot *check = [VTLazyTabRoot new]; check.factory = ^{ return [VTCheckVC new]; };
    VTLazyTabRoot *logs = [VTLazyTabRoot new]; logs.factory = ^{ return [VTLogBrowserVC new]; };
    self.viewControllers = @[nav([Trac3CapeHomeVC new], @"Home", @"house"), nav(check, @"Check", @"checkmark.shield"), nav(logs, @"Journal", @"doc.text")];
    self.selectedIndex = 0;
}
@end
