#import "AppDelegate.h"
#import "SceneDelegate.h"
#import "VTLaunchJournal.h"

@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    VTJournalSetStage(VTStageApplication, "AppDelegate: launch accepted; no defaults migration, theme, entitlements or diagnostics");
    return YES;
}
- (UISceneConfiguration *)application:(UIApplication *)application configurationForConnectingSceneSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    VTJournalWrite("AppDelegate: configuring UIWindowScene with SceneDelegate");
    UISceneConfiguration *configuration = [[UISceneConfiguration alloc] initWithName:@"Default Configuration" sessionRole:session.role];
    configuration.delegateClass = SceneDelegate.class;
    return configuration;
}
- (void)applicationWillTerminate:(UIApplication *)application { VTJournalCleanExit(); }
@end
