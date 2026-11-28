#import "SceneDelegate.h"
#import "RootTabBarController.h"
#import "VTLaunchJournal.h"

@implementation SceneDelegate

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions {
    VTJournalSetStage(VTStageScene, "SceneDelegate: willConnect entered");
    if (![scene isKindOfClass:UIWindowScene.class]) { VTJournalWrite("Unsupported scene class"); return; }
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.window.backgroundColor = UIColor.blackColor;
    @try {
        VTJournalSetStage(VTStageMenu, "Creating menu and lazy tabs; no access-manager or diagnostics calls");
        self.window.rootViewController = [RootTabBarController new];
        [self.window makeKeyAndVisible];
        VTJournalSetStage(VTStageVisible, "Window visible; checks require the button in the Check tab");
    } @catch (NSException *exception) {
        VTJournalWrite("MENU_EXCEPTION: installing minimal recovery screen");
        VTJournalWrite(exception.reason.UTF8String);
        UIViewController *fallback = [UIViewController new];
        fallback.view.backgroundColor = UIColor.blackColor;
        UILabel *label = [[UILabel alloc] initWithFrame:self.window.bounds];
        label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        label.numberOfLines = 0; label.textAlignment = NSTextAlignmentCenter; label.textColor = UIColor.whiteColor;
        label.text = @"Не удалось создать меню. TXT-журнал сохранён в Файлы → Trac3Cape → Trac3Cape-logs.";
        [fallback.view addSubview:label];
        self.window.rootViewController = fallback;
        [self.window makeKeyAndVisible];
        VTJournalWrite("Minimal recovery window visible");
    }
}

- (void)sceneDidBecomeActive:(UIScene *)scene {
    VTJournalWrite("SCENE_ACTIVE: no automatic work scheduled");
}
- (void)sceneWillResignActive:(UIScene *)scene { VTJournalWrite("SCENE_RESIGN_ACTIVE"); }
- (void)sceneDidEnterBackground:(UIScene *)scene { VTJournalWrite("SCENE_BACKGROUND: later OS eviction may be normal, not necessarily a crash"); }
- (void)sceneWillEnterForeground:(UIScene *)scene { VTJournalWrite("SCENE_FOREGROUND: automatic checks disabled"); }
- (void)sceneDidDisconnect:(UIScene *)scene { VTJournalWrite("SCENE_DISCONNECTED"); }
@end
