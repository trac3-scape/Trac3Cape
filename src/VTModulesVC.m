#import "VTModulesVC.h"
#import "VTTheme.h"
#import "VTDiagnostics.h"
#import "VTPacks.h"
#import "BQCore.h"
#import "BQUI.h"
#import "GestaltVC.h"
#import "PosterBoardVC.h"
#import "FilesVC.h"
#import "VTRecipes.h"
#import "VTRecovery.h"
#import "VTSettingsVC.h"

NSArray<NSDictionary *> *VTModules(void) {
    static NSArray *modules; static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSData *data = [NSData dataWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"modules" ofType:@"json"]];
        id value = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        modules = [value isKindOfClass:NSArray.class] ? value : @[];
    }); return modules;
}
static UITableViewCell *VTCell(UITableView *table, NSString *title, NSString *detail, NSString *icon, BOOL disclosure) {
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"vt"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"vt"];
    cell.textLabel.text = title; cell.textLabel.textColor = UIColor.whiteColor;
    cell.textLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    cell.detailTextLabel.text = detail; cell.detailTextLabel.numberOfLines = 0;
    cell.detailTextLabel.font = [UIFont systemFontOfSize:12]; cell.detailTextLabel.textColor = UIColor.lightGrayColor;
    cell.imageView.image = [UIImage systemImageNamed:icon ?: @"square"];
    cell.imageView.tintColor = VTAccent();
    cell.accessoryType = disclosure ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    return cell;
}
static void VTShare(UIViewController *vc, NSArray *items) {
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:items applicationActivities:nil];
    share.popoverPresentationController.sourceView = vc.view;
    share.popoverPresentationController.sourceRect = CGRectMake(vc.view.bounds.size.width/2, vc.view.bounds.size.height/2, 1, 1);
    [vc presentViewController:share animated:YES completion:nil];
}

@implementation VTHomeVC
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"Trac3Cape";
    self.tableView.rowHeight = UITableViewAutomaticDimension; self.tableView.estimatedRowHeight = 76;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh) name:VTDiagnosticsChanged object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh) name:VTRecoveryChanged object:nil];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"waveform.path.ecg"] style:UIBarButtonItemStylePlain target:self action:@selector(check)];
}
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self refresh]; }
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat width = self.tableView.bounds.size.width;
    if (!self.tableView.tableHeaderView || fabs(self.tableView.tableHeaderView.frame.size.width - width) > 1) {
        self.tableView.tableHeaderView = VTHeader(width, @"Твой iPhone. Твои твики.", @"Красный OLED · классическое оформление\nДвижки доступа и проверяемые операции");
    }
}
- (void)refresh { [self.tableView reloadData]; }
- (void)check { [VTDiagnostics.shared run]; }
- (void)respring { BQConfirm(self, @"Respring", @"Применить уже сохранённые твики перезапуском SpringBoard? Работа способа WebKit зависит от сборки iOS.", ^{ BQRespring(); }); }
- (void)fullBoot { VTShowFullBoot(self); }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section == 0 ? 2 : section == 1 ? 5 : 4; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return @[@"ДВИЖОК", @"ИНСТРУМЕНТЫ", @"ВОССТАНОВЛЕНИЕ"][section]; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)index {
    if (index.section == 0) {
        if (index.row == 1) return VTCell(tableView, @"Устройство и подпись", @"Откройте вкладку «Проверка» и нажмите кнопку. Автоматических запросов нет.", @"iphone", NO);
        VTDiagnostics *diag = VTDiagnostics.shared;
        NSString *detail = diag.report ? diag.report[@"reason"] : @"Нажмите для проверки реального чтения и записи через MCM.";
        UITableViewCell *cell = VTCell(tableView, [@"MCM Escape · " stringByAppendingString:diag.status], detail, @"waveform.path.ecg", NO);
        cell.textLabel.textColor = diag.report && [diag.report[@"works"] boolValue] ? [UIColor systemGreenColor] : VTAccent(); return cell;
    }
    if (index.section == 1) {
        NSArray *rows = @[
            @[@"Каталог твиков", @"19 модулей: встроенные инструменты и пакеты оформления", @"square.grid.2x2"],
            @[@"MobileGestalt / CacheExtra", @"Пресеты, типизированные ключи, применение и оригинал", @"slider.horizontal.3"],
            @[@"PosterBoard", @"Пакеты .tendies и обои экрана блокировки", @"photo.on.rectangle"],
            @[@"MCM-контейнеры", @"Приложения, группы, системные контейнеры и плагины", @"folder"],
            @[@"Готовые рецепты", @"16 рецептов MobileGestalt с экспортом пакетов для вашего устройства", @"wand.and.stars"]
        ]; NSArray *row = rows[index.row]; return VTCell(tableView, row[0], row[1], row[2], YES);
    }
    if (index.row == 2) return VTCell(tableView, @"Respring", @"Перезапустить SpringBoard для применения сохранённых твиков", @"arrow.clockwise", NO);
    if (index.row == 3) return VTCell(tableView, @"Full Boot — полный откат", @"Восстановить твики, пакеты, обои и файлы из копий", @"arrow.uturn.backward.circle", NO);
    return index.row == 0 ? VTCell(tableView, @"Резервные копии", @"Журналы применения пакетов и восстановление исходников", @"clock.arrow.circlepath", YES) : VTCell(tableView, @"Настройки и диагностика", @"Результаты проверок, модель, сборка и журнал", @"gearshape", YES);
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)index {
    [tableView deselectRowAtIndexPath:index animated:YES];
    if (index.section == 0) { [self check]; return; }
    if (index.section == 2) { if (index.row == 2) [self respring]; else if (index.row == 3) [self fullBoot]; else if (index.row == 1) [self.navigationController pushViewController:[VTSettingsVC new] animated:YES]; else [self.navigationController pushViewController:[VTBackupsVC new] animated:YES]; return; }
    if (index.row == 4) { [self.navigationController pushViewController:[[VTRecipesVC alloc] initWithModule:nil] animated:YES]; return; }
    if (index.row == 0) { [self.navigationController pushViewController:[VTModulesVC new] animated:YES]; return; }
    UIViewController *vc = index.row == 1 ? [GestaltVC new] : index.row == 2 ? [PosterBoardVC new] : [FilesVC new];
    [self.navigationController pushViewController:vc animated:YES];
}
@end

@implementation VTModulesVC {
    NSArray *_builtIns; NSArray *_packages;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"Твики";
    _builtIns = [VTModules() filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *m, NSDictionary *b) { return ![m[@"route"] isEqual:@"pack"]; }]];
    _packages = [VTModules() filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *m, NSDictionary *b) { return [m[@"route"] isEqual:@"pack"]; }]];
    self.tableView.rowHeight = UITableViewAutomaticDimension; self.tableView.estimatedRowHeight = 82;
}
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self.tableView reloadData]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return (section == 0 ? _builtIns : _packages).count; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return section == 0 ? @"ВСТРОЕННЫЕ ИНСТРУМЕНТЫ" : @"ОФОРМЛЕНИЕ ЧЕРЕЗ ПАКЕТЫ"; }
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section { return section == 1 ? @"Пакет должен соответствовать вашим файлам и доступным контейнерам. До применения проверяется SHA-256 каждого исходника. Наличие пакета не подтверждает, что iOS подхватит его оформление." : nil; }
- (NSDictionary *)moduleAt:(NSIndexPath *)index { return (index.section == 0 ? _builtIns : _packages)[index.row]; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)index {
    NSDictionary *module = [self moduleAt:index]; NSString *detail = module[@"summary"];
    if ([module[@"route"] isEqual:@"pack"]) { NSUInteger count = VTInstalledPacks(module[@"id"]).count; detail = [detail stringByAppendingFormat:@"\n%@", count ? [NSString stringWithFormat:@"Пакетов: %lu · требуется проверка", (unsigned long)count] : @"Пакет не установлен"]; }
    return VTCell(tableView, module[@"name"], detail, module[@"icon"], YES);
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)index {
    [tableView deselectRowAtIndexPath:index animated:YES]; NSDictionary *module = [self moduleAt:index];
    UIViewController *vc;
    if ([module[@"route"] isEqual:@"gestalt"]) { GestaltVC *editor = [GestaltVC new]; editor.focusSection = [module[@"section"] integerValue]; vc = editor; }
    else if ([module[@"route"] isEqual:@"posterboard"]) vc = [PosterBoardVC new];
    else if ([module[@"route"] isEqual:@"builder"]) { vc = [FilesVC new]; BQAlert(nil, @"Tweak Builder", @"Откройте файл в контейнере, отредактируйте его и нажмите «Пакет». Пакет сохранит SHA-256 исходника и данные замены."); }
    else vc = [[VTPacksVC alloc] initWithModule:module[@"id"]];
    [self.navigationController pushViewController:vc animated:YES];
}
@end

@interface VTPackDetailVC : UITableViewController
@property NSDictionary *pack;
@property BOOL compatible;
@property BOOL busy;
@property NSString *statusText;
@end
@implementation VTPackDetailVC
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = self.pack[@"name"]; self.statusText = @"Не проверено"; self.tableView.rowHeight = UITableViewAutomaticDimension; self.tableView.estimatedRowHeight = 75; self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction target:self action:@selector(export)]; }
- (void)export { VTShare(self, @[[NSURL fileURLWithPath:self.pack[@"localPath"]]]); }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section == 0 ? 1 : section == 1 ? 2 : [self.pack[@"schemaVersion"] integerValue] == 2 ? 1 : [self.pack[@"operations"] count]; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return @[@"СОВМЕСТИМОСТЬ", @"ДЕЙСТВИЯ", @"ИЗМЕНЯЕМЫЕ ФАЙЛЫ"][section]; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)index {
    if (index.section == 0) return VTCell(tableView, self.statusText, [NSString stringWithFormat:@"Проверяются доступ и SHA-256 файлов. ⚠ Эффект на этой сборке iOS не проверен. %@", [self.pack[@"warning"] isKindOfClass:NSString.class] ? self.pack[@"warning"] : @""], @"exclamationmark.triangle", NO);
    if (index.section == 1) {
        UITableViewCell *cell = VTCell(tableView, index.row == 0 ? @"Проверить пакет" : @"Применить с резервной копией", index.row == 0 ? @"Файлы остаются в исходном состоянии" : @"Запись, повторное чтение и журнал восстановления", index.row == 0 ? @"waveform.path.ecg" : @"square.and.arrow.down", NO);
        cell.textLabel.textColor = (self.busy || (index.row == 1 && !self.compatible)) ? UIColor.grayColor : VTAccent(); return cell;
    }
    if ([self.pack[@"schemaVersion"] integerValue] == 2) return VTCell(tableView, @"MobileGestalt / CacheExtra", @"Рецепт меняет свои флаги в текущем файле; остальные значения сохраняются. SHA-256 и копия определяются перед записью.", @"doc", NO);
    NSDictionary *op = self.pack[@"operations"][index.row];
    NSString *detail = [NSString stringWithFormat:@"%@\nSHA-256: %@", op[@"container"], op[@"expectedSHA256"]];
    return VTCell(tableView, op[@"path"], detail, @"doc", NO);
}
- (void)checkOrApply:(BOOL)apply {
    if (self.busy || (apply && !self.compatible)) return;
    self.busy = YES; self.statusText = apply ? @"Применение…" : @"Проверяется…"; [self.tableView reloadData];
    NSDictionary *pack = self.pack;
    dispatch_async(BQWorkQueue(), ^{
        NSString *error = nil, *receipt = nil;
        BOOL ok = apply ? VTApplyPack(pack, &receipt, &error) : VTPreparePack(pack, &error) != nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            self.busy = NO; self.compatible = ok && !apply;
            self.statusText = ok ? (apply ? @"Запись подтверждена" : @"Проверка пройдена") : @"Проверка / применение не пройдены";
            [self.tableView reloadData];
            BQAlert(self, self.statusText, ok ? (apply ? @"Файлы записаны и проверены. Резервная копия доступна в разделе «Копии». Отображение темы проверяется после её применения в iOS." : @"Исходные файлы доступны и совпадают с ожидаемыми. Можно применить пакет.") : error ?: @"Неизвестная ошибка");
        });
    });
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)index {
    [tableView deselectRowAtIndexPath:index animated:YES]; if (index.section != 1) return;
    if (index.row == 0) [self checkOrApply:NO];
    else if (self.compatible) BQConfirm(self, @"Применить пакет?", @"Выбранные файлы будут заменены. Перед записью сохраняются исходники и журнал восстановления.", ^{ [self checkOrApply:YES]; });
}
@end

@implementation VTPacksVC {
    NSString *_module; NSArray *_packs;
}
- (instancetype)init { return [self initWithModule:nil]; }
- (instancetype)initWithModule:(NSString *)module { self = [super initWithStyle:UITableViewStyleInsetGrouped]; if (self) _module = [module copy]; return self; }
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"Пакеты";
    for (NSDictionary *m in VTModules()) if ([m[@"id"] isEqual:_module]) self.title = m[@"name"];
    self.tableView.rowHeight = UITableViewAutomaticDimension; self.tableView.estimatedRowHeight = 72;
    UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(importPack)];
    UIBarButtonItem *backups = [[UIBarButtonItem alloc] initWithTitle:@"Копии" style:UIBarButtonItemStylePlain target:self action:@selector(backups)];
    self.navigationItem.rightBarButtonItems = @[add, backups];
}
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self refresh]; }
- (void)refresh { _packs = VTInstalledPacks(_module); [self.tableView reloadData]; }
- (void)backups { [self.navigationController pushViewController:[VTBackupsVC new] animated:YES]; }
- (void)importPack {
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.json", @"public.data"] inMode:UIDocumentPickerModeImport];
    picker.delegate = self; [self presentViewController:picker animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject; if (!url) return;
    BOOL access = [url startAccessingSecurityScopedResource]; NSData *data = [NSData dataWithContentsOfURL:url];
    if (access) [url stopAccessingSecurityScopedResource];
    NSString *error = nil;
    NSDictionary *pack = data ? VTImportPack(data, &error) : nil;
    if (!pack) { BQAlert(self, @"Импорт не выполнен", error ?: @"Не удалось прочитать файл"); return; }
    if (_module && ![pack[@"module"] isEqual:_module]) BQAlert(self, @"Пакет импортирован", @"Пакет принадлежит другому модулю. Он доступен на общей вкладке «Пакеты».");
    [self refresh];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section == 0 ? 1 : MAX(_packs.count, (NSUInteger)1); }
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section { return @"Импортируйте JSON-пакет Trac3Cape или создайте его из файла в браузере контейнеров. Совместимость проверяется перед записью."; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)index {
    if (index.section == 0) return VTCell(tableView, @"Готовые рецепты", @"Флаги MobileGestalt и экспорт пакетов под найденные файлы устройства", @"wand.and.stars", YES);
    if (!_packs.count) return VTCell(tableView, @"Пакеты не установлены", @"Нажмите + для импорта совместимого пакета", @"shippingbox", NO);
    NSDictionary *pack = _packs[index.row]; return VTCell(tableView, pack[@"name"], [pack[@"schemaVersion"] integerValue] == 2 ? @"Готовый рецепт · адаптация к файлам устройства · ⚠ эффект не проверен" : [NSString stringWithFormat:@"%@ · изменений: %lu", pack[@"module"], (unsigned long)[pack[@"operations"] count]], @"shippingbox", YES);
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)index { [tableView deselectRowAtIndexPath:index animated:YES]; if (index.section == 0) { [self.navigationController pushViewController:[[VTRecipesVC alloc] initWithModule:_module] animated:YES]; return; } if (!_packs.count) { [self importPack]; return; } VTPackDetailVC *vc = [VTPackDetailVC new]; vc.pack = _packs[index.row]; [self.navigationController pushViewController:vc animated:YES]; }
@end

@implementation VTBackupsVC {
    NSArray *_receipts;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Резервные копии"; self.tableView.rowHeight = UITableViewAutomaticDimension; self.tableView.estimatedRowHeight = 76; }
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self refresh]; }
- (void)refresh { _receipts = VTReceipts(); [self.tableView reloadData]; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return MAX(_receipts.count, (NSUInteger)1); }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)index {
    if (!_receipts.count) return VTCell(tableView, @"Копий пока нет", @"Они создаются перед применением пакета или сохранением файла", @"clock.arrow.circlepath", NO);
    NSDictionary *receipt = _receipts[index.row];
    NSDictionary *states = @{@"prepared":@"Подготовлено", @"applying":@"Применение не завершено", @"applied":@"Применено", @"rolledBack":@"Откат выполнен", @"rollbackFailed":@"Нужен разбор ошибки отката", @"restored":@"Восстановлено"};
    return VTCell(tableView, receipt[@"name"], [NSString stringWithFormat:@"%@\n%@", states[receipt[@"state"]] ?: receipt[@"state"], receipt[@"createdAt"]], @"clock.arrow.circlepath", YES);
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)index {
    [tableView deselectRowAtIndexPath:index animated:YES]; if (!_receipts.count) return;
    NSDictionary *receipt = _receipts[index.row];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:receipt[@"name"] message:@"Восстановление сверяет исходники и текущее состояние файлов." preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Восстановить исходники" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        BQBusyView *busy = [BQBusyView showInView:self.view text:@"Восстановление…"];
        dispatch_async(BQWorkQueue(), ^{
            NSString *error = nil; BOOL ok = VTRestoreReceipt(receipt[@"localPath"], &error);
            dispatch_async(dispatch_get_main_queue(), ^{ [busy hide]; [self refresh]; BQAlert(self, ok ? @"Исходники восстановлены" : @"Восстановление не завершено", error ?: @"Запись подтверждена повторным чтением."); });
        });
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Экспорт копии" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSMutableArray *urls = [NSMutableArray arrayWithObject:[NSURL fileURLWithPath:receipt[@"localPath"]]];
        NSString *dir = [receipt[@"localPath"] stringByDeletingLastPathComponent];
        for (NSDictionary *op in receipt[@"operations"]) [urls addObject:[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:op[@"backup"]]]];
        VTShare(self, urls);
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view; sheet.popoverPresentationController.sourceRect = [tableView rectForRowAtIndexPath:index];
    [self presentViewController:sheet animated:YES completion:nil];
}
@end
