#import "VTCheckVC.h"
#import "VTDiagnostics.h"
#import "VTLaunchJournal.h"
#import "BQCore.h"
#import "BQUI.h"
#import "VTModulesVC.h"
#import "VTSettingsVC.h"
#import "VTRecovery.h"
#import "VTRecipes.h"
#import "GestaltVC.h"
#import "PosterBoardVC.h"
#import "FilesVC.h"
#import <fcntl.h>
#import <unistd.h>
#import <sys/stat.h>
#import <stdlib.h>
#import <errno.h>

static NSString *VTReadJournalTail(NSString *path) {
    int descriptor = open(path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
    if (descriptor < 0) return @"Не удалось открыть TXT. Файл можно экспортировать через приложение «Файлы».";
    struct stat attributes;
    if (fstat(descriptor, &attributes) != 0 || attributes.st_size < 0) { close(descriptor); return @"Не удалось определить размер журнала."; }
    size_t count = (size_t)(attributes.st_size > 1024 * 1024 ? 1024 * 1024 : attributes.st_size);
    char *buffer = malloc(count ?: 1);
    if (!buffer) { close(descriptor); return @"Недостаточно памяти для просмотра. Экспортируйте TXT."; }
    off_t offset = attributes.st_size - (off_t)count;
    ssize_t length;
    do { length = pread(descriptor, buffer, count, offset); } while (length < 0 && errno == EINTR);
    close(descriptor);
    NSString *text = nil;
    if (length >= 0) {
        size_t skip = 0;
        while (skip < (size_t)length && skip < 3 && (((unsigned char)buffer[skip] & 0xc0) == 0x80)) skip++;
        text = [[NSString alloc] initWithBytes:buffer + skip length:(size_t)length - skip encoding:NSUTF8StringEncoding];
    }
    free(buffer);
    return text ?: @"TXT не удалось декодировать. Экспортируйте полный файл.";
}

static UITableViewCell *VTPlainCell(UITableView *table, NSString *title, NSString *detail) {
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"plain"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"plain"];
    cell.textLabel.text = title; cell.textLabel.textColor = UIColor.whiteColor;
    cell.detailTextLabel.text = detail; cell.detailTextLabel.numberOfLines = 0;
    cell.detailTextLabel.textColor = UIColor.lightGrayColor;
    cell.accessoryType = UITableViewCellAccessoryNone; cell.backgroundColor = [UIColor colorWithWhite:0.08 alpha:1];
    return cell;
}
static void VTConfigurePlainTable(UITableViewController *controller) {
    controller.view.backgroundColor = UIColor.blackColor;
    controller.tableView.rowHeight = UITableViewAutomaticDimension;
    controller.tableView.estimatedRowHeight = 72;
    controller.tableView.separatorColor = [UIColor colorWithWhite:0.2 alpha:1];
}

@implementation VTSafeMenuVC
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"Trac3Cape · 104"; VTConfigurePlainTable(self);
    VTJournalWrite("SAFE_MENU_VIEW_LOADED: static rows only, no queries or permission getters");
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table { return 3; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return section == 0 ? 2 : section == 1 ? 6 : 3; }
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section { return @[@"НАЧАЛО", @"ИНСТРУМЕНТЫ", @"ВОССТАНОВЛЕНИЕ"][section]; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    NSArray *titles = index.section == 0 ? @[@"Проверить работоспособность", @"TXT-журналы запусков"] : index.section == 1 ? @[@"Каталог твиков", @"Пакеты", @"MobileGestalt / CacheExtra", @"PosterBoard", @"Файлы и контейнеры", @"Настройки"] : @[@"Резервные копии", @"Respring", @"Full Boot"];
    NSArray *details = index.section == 0 ? @[@"Откройте вкладку «Проверка» и нажмите кнопку. Ничего не проверяется автоматически.", @"Время, этапы запуска, исключения и перехваченные сигналы. Файлы доступны для экспорта."] : index.section == 1 ? @[@"Открыть список модулей", @"Импорт и применение пакетов", @"Открывается после ручной проверки", @"Открывается после ручной проверки", @"Открывается после ручной проверки", @"Параметры приложения"] : @[@"Оригиналы и журналы изменений", @"Перезапуск SpringBoard по подтверждению", @"Восстановление сохранённых изменений"];
    UITableViewCell *cell = VTPlainCell(table, titles[index.row], details[index.row]);
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator; return cell;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    if (index.section == 0) { self.tabBarController.selectedIndex = index.row == 0 ? 1 : 2; return; }
    @try {
        UIViewController *controller = nil;
        if (index.section == 1) {
            if (index.row >= 2 && index.row <= 4 && ![VTDiagnostics.shared.report[@"checksCompleted"] boolValue]) {
                self.tabBarController.selectedIndex = 1;
                BQAlert(nil, @"Сначала проверка", @"Нажмите «Проверить работоспособность». Системные инструменты не запускаются из стартового меню автоматически."); return;
            }
            switch (index.row) {
                case 0: controller = [VTModulesVC new]; break;
                case 1: controller = [[VTPacksVC alloc] initWithModule:nil]; break;
                case 2: controller = [GestaltVC new]; break;
                case 3: controller = [PosterBoardVC new]; break;
                case 4: controller = [FilesVC new]; break;
                case 5: controller = [VTSettingsVC new]; break;
            }
        } else {
            if (index.row == 0) controller = [VTBackupsVC new];
            else if (index.row == 1) { BQConfirm(self, @"Respring", @"Перезапустить SpringBoard?", ^{ BQRespring(); }); return; }
            else { VTShowFullBoot(self); return; }
        }
        if (controller) { VTJournalWrite("User opened an optional module"); [self.navigationController pushViewController:controller animated:YES]; }
    } @catch (NSException *exception) { BQLog(@"Module open exception: %@", exception.reason); BQAlert(self, @"Не удалось открыть модуль", exception.reason ?: @"Причина записана в TXT-журнал."); }
}
@end

@implementation VTCheckVC
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"Проверка"; VTConfigurePlainTable(self);
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refresh) name:VTDiagnosticsChanged object:nil];
    // Opening this tab does not start a check either.
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
- (void)refresh { [self.tableView reloadData]; }
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self refresh]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table { return 4; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
    if (section == 0) return 2;
    if (section == 1) return 6;
    if (section == 2) return [VTDiagnostics.shared.report[@"checks"] count];
    return [VTDiagnostics.shared.report[@"recipes"] count];
}
- (NSString *)tableView:(UITableView *)table titleForHeaderInSection:(NSInteger)section { return @[@"РУЧНАЯ ПРОВЕРКА", @"УСТРОЙСТВО И ПОДПИСЬ", @"ЭТАПЫ", @"РЕЦЕПТЫ / CACHEEXTRA"][section]; }
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section {
    if (section == 0) return @"Проверка читает подпись и CacheExtra, проверяет MCM и запись уникального временного файла. Значения твиков не изменяются. Результат и этапы сохраняются в TXT.";
    if (section == 3) return @"Наличие ключей и доступ к записи не доказывают визуальный или аппаратный эффект твика.";
    return nil;
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    VTDiagnostics *diagnostics = VTDiagnostics.shared; NSDictionary *report = diagnostics.report ?: @{};
    if (index.section == 0) {
        UITableViewCell *cell = VTPlainCell(table, index.row == 0 ? (diagnostics.running ? @"Проверяется…" : @"Проверить работоспособность") : diagnostics.status, index.row == 0 ? @"Подпись → App Groups → MCM → CacheExtra → запись → рецепты" : report[@"reason"] ?: @"Ещё не проверено. Нажмите кнопку выше.");
        if (index.row == 0) cell.textLabel.textColor = diagnostics.running ? UIColor.grayColor : UIColor.systemRedColor;
        return cell;
    }
    if (index.section == 1) {
        NSDictionary *signing = report[@"signing"] ?: @{};
        NSArray *titles = @[@"Модель / iOS", @"Профиль", @"Отладочные права процесса", @"Рабочая директория", @"Разрешённые сертификаты", @"TXT-журнал"];
        NSArray *subjects = signing[@"certificateSubjects"] ?: @[];
        NSString *profile = signing[@"kind"] ? [NSString stringWithFormat:@"%@ · %@\nСрок: %@%@", signing[@"kind"], signing[@"profileName"] ?: @"", signing[@"expiresAt"] ?: @"неизвестен", [signing[@"expired"] boolValue] ? @" (истёк)" : @""] : signing[@"reason"] ?: @"Не проверено";
        NSArray *values = @[report[@"model"] ? [NSString stringWithFormat:@"%@ · iOS %@ (%@)", report[@"model"], report[@"ios"], report[@"build"]] : @"Не проверено", profile, report[@"signing"] ? ([signing[@"debugAllowed"] boolValue] ? @"get-task-allow=true" : @"get-task-allow отсутствует / false") : @"Не проверено", report[@"groupPath"] ?: @"Не проверено", subjects.count ? [subjects componentsJoinedByString:@"\n"] : @"Нет данных. Цепочка и отзыв не подтверждаются.", BQLogPath()];
        return VTPlainCell(table, titles[index.row], values[index.row]);
    }
    if (index.section == 2) { NSDictionary *check = report[@"checks"][index.row]; return VTPlainCell(table, [NSString stringWithFormat:@"%@ · %@", check[@"title"], check[@"status"]], check[@"detail"]); }
    NSDictionary *recipe = report[@"recipes"][index.row];
    NSString *detail = [NSString stringWithFormat:@"Ключи: %@ · изменение: %@\n%@", [recipe[@"keysPresent"] boolValue] ? @"присутствуют" : @"не подтверждены", [recipe[@"canEdit"] boolValue] ? @"доступно" : @"недоступно", recipe[@"warning"] ?: @""];
    return VTPlainCell(table, recipe[@"title"], detail);
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES];
    if (index.section == 0 && index.row == 0) [VTDiagnostics.shared run];
    if (index.section == 1 && index.row == 5) self.tabBarController.selectedIndex = 2;
}
@end

@interface VTJournalDetailVC : UIViewController
@property (nonatomic, copy) NSString *path;
@end
@implementation VTJournalDetailVC
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = self.path.lastPathComponent;
    UITextView *text = [[UITextView alloc] initWithFrame:self.view.bounds];
    text.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    text.editable = NO; text.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    text.backgroundColor = UIColor.blackColor; text.textColor = UIColor.whiteColor;
    // Show a bounded tail while preserving the entire file for export.
    @try { text.text = VTReadJournalTail(self.path); }
    @catch (NSException *exception) { text.text = exception.reason; }
    self.view = text;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction target:self action:@selector(share)];
}
- (void)share {
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:self.path]] applicationActivities:nil];
    share.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    [self presentViewController:share animated:YES completion:nil];
}
@end

@interface VTLogBrowserVC ()
@property (nonatomic, copy) NSArray<NSString *> *paths;
@end
@implementation VTLogBrowserVC
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"TXT-журналы"; VTConfigurePlainTable(self); self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(refresh)]; }
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self refresh]; }
- (void)refresh {
    NSString *directory = BQLogPath().stringByDeletingLastPathComponent;
    NSMutableArray *paths = [NSMutableArray new];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:directory error:nil]) {
        if ([name hasPrefix:@"launch-"] && [name.pathExtension isEqual:@"txt"]) [paths addObject:[directory stringByAppendingPathComponent:name]];
    }
    self.paths = [paths sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) { return [b.lastPathComponent compare:a.lastPathComponent options:NSNumericSearch]; }];
    [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return self.paths.count ?: 1; }
- (NSString *)tableView:(UITableView *)table titleForFooterInSection:(NSInteger)section { return @"Файлы → На моём iPhone → Trac3Cape → Trac3Cape-logs. После SIGKILL или отказа подписи точная причина доступна только в системной аналитике; журнал хранит последний этап, если код успел запуститься."; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)index {
    if (!self.paths.count) return VTPlainCell(table, @"Журналы недоступны", @"Не удалось создать TXT в Documents. Проверьте системный отчёт iOS.");
    NSString *path = self.paths[index.row];
    BOOL current = [path isEqual:BQLogPath()];
    return VTPlainCell(table, path.lastPathComponent, current ? @"Текущий запуск · открыть / экспортировать TXT" : @"Предыдущий запуск · открыть / экспортировать TXT");
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)index {
    [table deselectRowAtIndexPath:index animated:YES]; if (!self.paths.count) return;
    VTJournalDetailVC *controller = [VTJournalDetailVC new]; controller.path = self.paths[index.row];
    [self.navigationController pushViewController:controller animated:YES];
}
@end
