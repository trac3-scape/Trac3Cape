#import "VTRecipes.h"
#import "BQCore.h"
#import "BQUI.h"
#import "VTDiagnostics.h"
#import "VTRecovery.h"
#import "VTPacks.h"
#import "VTTheme.h"

NSArray<NSDictionary *> *VTRecipes(void) {
    static NSArray *recipes; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSData *data = [NSData dataWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"recipes" ofType:@"json"]];
        id value = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSMutableArray *valid = [NSMutableArray new];
        if ([value isKindOfClass:NSArray.class]) for (id entry in value) {
            if ([entry isKindOfClass:NSDictionary.class] && [entry[@"id"] isKindOfClass:NSString.class] && [entry[@"title"] isKindOfClass:NSString.class] && [entry[@"values"] isKindOfClass:NSDictionary.class] && [entry[@"values"] count]) [valid addObject:entry];
        }
        recipes = [valid copy];
    }); return recipes;
}
NSDictionary *VTRecipeState(NSDictionary *recipe, NSDictionary *gestalt) {
    NSDictionary *extra = [gestalt[@"CacheExtra"] isKindOfClass:NSDictionary.class] ? gestalt[@"CacheExtra"] : nil;
    BOOL enabled = extra != nil, present = extra != nil;
    for (NSString *key in recipe[@"values"]) {
        id current = extra[key];
        if (!current) present = NO;
        if (![current isEqual:recipe[@"values"][key]]) enabled = NO;
    }
    return @{@"on":@(enabled), @"keysPresent":@(present), @"canEdit":@(extra != nil && NSProcessInfo.processInfo.operatingSystemVersion.majorVersion >= [recipe[@"minOS"] integerValue])};
}
NSString *VTRecipeWarning(NSDictionary *recipe, NSDictionary *gestalt) {
    NSDictionary *state = VTRecipeState(recipe, gestalt);
    if (![state[@"canEdit"] boolValue]) return @"Нет доступа к MobileGestalt или версия iOS ниже требуемой.";
    NSMutableArray *reasons = [NSMutableArray new];
    if (![state[@"keysPresent"] boolValue]) [reasons addObject:@"Часть флагов отсутствует в кэше этого устройства."];
    [reasons addObject:[NSString stringWithFormat:@"Эффект на %@, iOS %@ (%@) не проверен.", VTDeviceModel(), UIDevice.currentDevice.systemVersion, VTOSBuild()]];
    if ([recipe[@"warning"] isKindOfClass:NSString.class]) [reasons addObject:recipe[@"warning"]];
    return [reasons componentsJoinedByString:@" "];
}
UIView *VTWarningSwitch(UISwitch *toggle, NSString *warning) {
    if (!warning.length) return toggle;
    UIView *view = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 88, 36)];
    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"exclamationmark.triangle.fill"]];
    icon.frame = CGRectMake(0, 8, 22, 22); icon.tintColor = UIColor.systemOrangeColor;
    icon.isAccessibilityElement = YES; icon.accessibilityLabel = warning;
    toggle.frame = CGRectMake(35, 2, 51, 31);
    [view addSubview:icon]; [view addSubview:toggle];
    toggle.accessibilityHint = warning;
    return view;
}
@interface VTRecipesVC ()
@property (nonatomic, copy) NSString *module;
@property (nonatomic, copy) NSArray *recipes;
@property (nonatomic, strong) NSDictionary *gestalt;
@property (nonatomic) BOOL busy;
@property (nonatomic, copy) NSString *failure;
@end
@implementation VTRecipesVC
- (instancetype)initWithModule:(NSString *)module { self = [super initWithStyle:UITableViewStyleInsetGrouped]; if (self) _module = [module copy]; return self; }
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"Готовые рецепты";
    self.tableView.rowHeight = UITableViewAutomaticDimension; self.tableView.estimatedRowHeight = 105;
    NSMutableArray *items = [NSMutableArray new];
    for (NSDictionary *recipe in VTRecipes()) if (!self.module.length || [recipe[@"modules"] containsObject:self.module]) [items addObject:recipe];
    self.recipes = items;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(load)];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(recoveryChanged) name:VTRecoveryChanged object:nil];
    [self load];
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
- (void)recoveryChanged { if (!VTRecoveryBusy()) [self load]; else [self.tableView reloadData]; }
- (void)load {
    if (self.busy || VTRecoveryBusy()) return;
    self.busy = YES; [self.tableView reloadData];
    dispatch_async(BQWorkQueue(), ^{
        NSString *error = nil; NSDictionary *gestalt = nil;
        @try { gestalt = BQLoadGestalt(&error); } @catch (NSException *exception) { error = exception.reason; }
        dispatch_async(dispatch_get_main_queue(), ^{ self.busy = NO; self.gestalt = gestalt; self.failure = error; [self.tableView reloadData]; });
    });
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section == 0 ? 1 : MAX((NSUInteger)1, self.recipes.count); }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return section == 0 ? @"АНАЛИЗ УСТРОЙСТВА" : @"ПЕРЕКЛЮЧЕНИЕ И ЭКСПОРТ"; }
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section { return section == 1 ? @"Тумблер сразу сохраняет изменение с резервной копией. Нажмите строку, чтобы экспортировать пакет для этой модели и сборки iOS. Для применения сохранённых флагов выполните Respring или перезагрузку." : nil; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.detailTextLabel.numberOfLines = 0; cell.detailTextLabel.textColor = UIColor.lightGrayColor;
    if (index.section == 0) {
        cell.textLabel.text = [NSString stringWithFormat:@"%@ · iOS %@", VTDeviceModel(), UIDevice.currentDevice.systemVersion];
        cell.detailTextLabel.text = self.busy ? @"Чтение устройства…" : self.gestalt ? @"MobileGestalt прочитан; исходная копия сохранена. ⚠ означает, что работа функции на этой сборке не проверена." : self.failure ?: @"Нет доступа. Запустите диагностику на главной.";
        return cell;
    }
    if (!self.recipes.count) { cell.textLabel.text = @"Для категории нет проверенного рецепта"; cell.detailTextLabel.text = @"Нужны реальные ресурсы и пути этой сборки iOS. Совместимый пакет можно импортировать или создать в браузере файлов."; return cell; }
    NSDictionary *recipe = self.recipes[index.row]; NSString *warning = VTRecipeWarning(recipe, self.gestalt);
    cell.textLabel.text = recipe[@"title"]; cell.detailTextLabel.text = warning;
    UISwitch *toggle = [UISwitch new]; toggle.tag = index.row;
    toggle.on = [VTRecipeState(recipe, self.gestalt)[@"on"] boolValue];
    toggle.enabled = !self.busy && !VTRecoveryBusy() && [VTRecipeState(recipe, self.gestalt)[@"canEdit"] boolValue];
    [toggle addTarget:self action:@selector(toggle:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = VTWarningSwitch(toggle, warning);
    return cell;
}
- (void)change:(NSDictionary *)recipe on:(BOOL)on {
    if (self.busy || VTRecoveryBusy()) return;
    NSDictionary *snapshot = self.gestalt;
    if (!snapshot) { BQAlert(self, @"Изменение не применено", @"Сначала прочитайте MobileGestalt."); return; }
    self.busy = YES; [self.tableView reloadData];
    dispatch_async(BQWorkQueue(), ^{
        NSString *error = nil; BOOL ok = NO; NSDictionary *updated = nil;
        @try {
            NSMutableDictionary *live = BQLoadGestalt(&error);
            NSDictionary *baseline = [NSDictionary dictionaryWithContentsOfFile:BQBackupPath()];
            NSDictionary *original = [baseline[@"CacheExtra"] isKindOfClass:NSDictionary.class] ? baseline[@"CacheExtra"] : nil;
            if (live && original) {
                if (![live isEqualToDictionary:snapshot]) {
                    error = @"MobileGestalt изменён после последнего чтения. Обновите рецепты перед применением.";
                } else {
                    NSMutableDictionary *extra = [live[@"CacheExtra"] mutableCopy];
                    for (NSString *key in recipe[@"values"]) { if (on) extra[key] = recipe[@"values"][key]; else if (original[key]) extra[key] = original[key]; else [extra removeObjectForKey:key]; }
                    live[@"CacheExtra"] = extra;
                    ok = BQSaveGestalt(live, &error); if (ok) updated = live;
                }
            } else if (!error) error = @"Нет проверенной исходной копии MobileGestalt.";
        } @catch (NSException *exception) { error = exception.reason; }
        dispatch_async(dispatch_get_main_queue(), ^{
            self.busy = NO; if (updated) self.gestalt = updated; [self.tableView reloadData];
            BQAlert(self, ok ? @"Сохранено" : @"Изменение не применено", ok ? @"Запись проверена. Выполните Respring на главном экране. Работа самой функции требует проверки на устройстве." : error ?: @"Ошибка записи.");
        });
    });
}
- (void)toggle:(UISwitch *)toggle {
    if (toggle.tag < 0 || toggle.tag >= (NSInteger)self.recipes.count) return;
    NSDictionary *recipe = self.recipes[toggle.tag]; BOOL on = toggle.on;
    if (!on) { [self change:recipe on:NO]; return; }
    [self.tableView reloadData];
    BQConfirm(self, recipe[@"title"], VTRecipeWarning(recipe, self.gestalt), ^{ [self change:recipe on:YES]; });
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)index {
    [tableView deselectRowAtIndexPath:index animated:YES];
    if (index.section != 1 || !self.recipes.count || self.busy || VTRecoveryBusy()) return;
    NSDictionary *recipe = self.recipes[index.row]; self.busy = YES; [tableView reloadData];
    dispatch_async(BQWorkQueue(), ^{
        NSString *error = nil; NSDictionary *pack = nil;
        @try {
            NSString *path = BQMobileGestaltPath(), *container = path.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
            NSString *relative = @"Library/Caches/com.apple.MobileGestalt.plist";
            NSData *before = BQReadPath(container, relative, &error);
            id live = before ? [NSPropertyListSerialization propertyListWithData:before options:NSPropertyListMutableContainersAndLeaves format:NULL error:nil] : nil;
            if ([live isKindOfClass:NSMutableDictionary.class] && [live[@"CacheExtra"] isKindOfClass:NSDictionary.class]) {
                NSMutableDictionary *extra = [live[@"CacheExtra"] mutableCopy]; [extra addEntriesFromDictionary:recipe[@"values"]]; live[@"CacheExtra"] = extra;
                NSData *after = [NSPropertyListSerialization dataWithPropertyList:live format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
                NSMutableDictionary *generated = [VTMakeFilePack(recipe[@"title"], container, relative, before, after) mutableCopy]; generated[@"module"] = recipe[@"modules"][0]; generated[@"warning"] = VTRecipeWarning(recipe, live);
                pack = VTImportPack([NSJSONSerialization dataWithJSONObject:generated options:0 error:nil], &error);
            }
        } @catch (NSException *exception) { error = exception.reason; }
        dispatch_async(dispatch_get_main_queue(), ^{
            self.busy = NO; [self.tableView reloadData];
            if (!pack) { BQAlert(self, @"Пакет не создан", error ?: @"Нет доступного MobileGestalt."); return; }
            UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:pack[@"localPath"]]] applicationActivities:nil];
            share.popoverPresentationController.sourceView = self.view; share.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2, self.view.bounds.size.height / 2, 1, 1);
            [self presentViewController:share animated:YES completion:nil];
        });
    });
}
@end
