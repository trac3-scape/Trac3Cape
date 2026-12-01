#import "VTSettingsVC.h"
#import "VTDiagnostics.h"
#import "VTTheme.h"
#import "VTModulesVC.h"
#import "BQCore.h"
#import "BQUI.h"
#import "LogVC.h"
#import "VTRecipes.h"
#import "VTRecovery.h"

@implementation VTSettingsVC
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad]; self.title = @"Настройки";
    self.tableView.rowHeight = UITableViewAutomaticDimension; self.tableView.estimatedRowHeight = 65;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh) name:VTDiagnosticsChanged object:nil];
}
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self refresh]; }
- (void)refresh { [self.tableView reloadData]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 6; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return [@[@3,@5,@5,@2,@5,@3][section] integerValue]; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return @[@"ПРОВЕРКА MCM ESCAPE", @"РЕЗУЛЬТАТЫ", @"УСТРОЙСТВО И ПОДПИСЬ", @"ПОВЕДЕНИЕ", @"ИНСТРУМЕНТЫ", @"TRAC3CAPE"][section]; }
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) return @"«Работает» означает подтверждённый доступ к MobileGestalt в текущем запуске. Каждый системный твик и пакет проверяются отдельно.";
    if (section == 2 && !BQGroupID().length) return @"Нет доступной для записи App Group. Рабочие файлы сохраняются в Documents; доступ к системным файлам проверяется отдельно.";
    if (section == 5) return @"UIKit · классический непрозрачный интерфейс · красный OLED. Сведения о сторонних компонентах и их лицензиях включены в проект.";
    return nil;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)index {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"settings"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"settings"];
    cell.accessoryView = nil; cell.accessoryType = UITableViewCellAccessoryNone;
    cell.textLabel.textColor = UIColor.whiteColor; cell.textLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
    cell.detailTextLabel.textColor = UIColor.lightGrayColor; cell.detailTextLabel.font = [UIFont systemFontOfSize:12];
    cell.detailTextLabel.numberOfLines = 0; cell.detailTextLabel.text = nil;
    VTDiagnostics *diag = VTDiagnostics.shared; NSDictionary *r = diag.report;
    switch (index.section) {
        case 0:
            if (index.row == 0) { cell.textLabel.text = [@"MCM Escape: " stringByAppendingString:diag.status]; cell.textLabel.textColor = [r[@"works"] boolValue] ? UIColor.systemGreenColor : VTAccent(); cell.detailTextLabel.text = r[@"checkedAt"] ? [@"Проверено: " stringByAppendingString:r[@"checkedAt"]] : @"Проверка запускается кнопкой во вкладке «Проверка»."; }
            else if (index.row == 1) { cell.textLabel.text = diag.running ? @"Проверяется…" : @"Запустить проверку"; cell.textLabel.textColor = diag.running ? UIColor.grayColor : VTAccent(); cell.detailTextLabel.text = @"Чтение, запись маркера, повторное чтение, удаление и восстановление App Group"; }
            else { cell.textLabel.text = @"Анализ результата"; cell.detailTextLabel.text = r ? r[@"reason"] : @"Проверка ещё не завершена."; }
            break;
        case 1: {
            NSArray *keys = @[@"read", @"parsed", @"write", @"restored", @"posterWrite"];
            NSArray *titles = @[@"Чтение контейнера MobileGestalt", @"Разбор MobileGestalt / CacheExtra", @"Запись и проверка содержимого", @"Восстановление рабочей папки", @"Доступ к PosterBoard"];
            cell.textLabel.text = titles[index.row];
            cell.detailTextLabel.text = ![r[@"accessChecked"] boolValue] ? @"Не проверено" : [r[keys[index.row]] boolValue] ? @"Проверка пройдена" : @"Проверка не пройдена";
            if (index.row == 4 && [r[@"accessChecked"] boolValue] && ![r[@"posterWrite"] boolValue]) cell.detailTextLabel.text = r[@"posterError"] ?: @"Не проверено";
            break;
        }
        case 2: {
            NSArray *titles = @[@"Модель", @"Версия iOS", @"Сборка системы", @"Доступная App Group", @"Рабочая директория"];
            NSArray *values = @[VTDeviceModel(), UIDevice.currentDevice.systemVersion, VTOSBuild(), BQGroupID() ?: @"Не выдан", BQGroupRoot() ?: @"Недоступен"];
            cell.textLabel.text = titles[index.row]; cell.detailTextLabel.text = values[index.row]; break;
        }
        case 3: {
            if (index.row == 0) { cell.textLabel.text = @"Запуск: только меню"; cell.detailTextLabel.text = @"Все проверки выполняются вручную во вкладке «Проверка». Автопроверка выключена независимо от старых настроек."; break; }
            cell.textLabel.text = @"Запись MobileGestalt на месте";
            cell.detailTextLabel.text = @"Использовать проверяемую запись с резервной копией и откатом";
            UISwitch *sw = [UISwitch new]; sw.tag = index.row;
            sw.on = BQInPlaceWrite();
            [sw addTarget:self action:@selector(toggle:) forControlEvents:UIControlEventValueChanged]; cell.accessoryView = index.row == 1 ? VTWarningSwitch(sw, @"Возможность записи зависит от прав приложения и сборки iOS. Запись всегда проверяется повторным чтением.") : sw; break;
        }
        case 4:
            cell.textLabel.text = @[@"Журнал работы", @"Экспорт диагностики и журнала", @"Копии изменений", @"Экспорт оригинального MobileGestalt", @"Respring"][index.row];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            if (index.row == 4) cell.textLabel.textColor = VTAccent(); break;
        case 5:
            cell.textLabel.text = @[@"Trac3Cape 1.0.0", @"Сторонние компоненты", @"Лицензии и уведомления"][index.row];
            if (index.row == 0) cell.detailTextLabel.text = @"19 модулей · проверяемые пакеты · восстановление";
            else cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            break;
    }
    return cell;
}
- (void)toggle:(UISwitch *)sw { if (sw.tag == 1) BQSetInPlaceWrite(sw.isOn); }
- (void)shareFiles:(NSArray<NSString *> *)paths {
    NSMutableArray *urls = [NSMutableArray new]; for (NSString *path in paths) if ([NSFileManager.defaultManager fileExistsAtPath:path]) [urls addObject:[NSURL fileURLWithPath:path]];
    if (!urls.count) { BQAlert(self, @"Файлов пока нет", @"Запустите диагностику или откройте MobileGestalt, чтобы создать оригинальную копию."); return; }
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:urls applicationActivities:nil];
    share.popoverPresentationController.sourceView = self.view; share.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width/2,self.view.bounds.size.height/2,1,1);
    [self presentViewController:share animated:YES completion:nil];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)index {
    [tableView deselectRowAtIndexPath:index animated:YES];
    if (index.section == 0 && index.row == 1) { [VTDiagnostics.shared run]; return; }
    if (index.section == 4) {
        switch (index.row) {
            case 0: [self.navigationController pushViewController:[LogVC new] animated:YES]; break;
            case 1: [self shareFiles:@[BQLogPath(), [BQDocuments() stringByAppendingPathComponent:@"Trac3Cape-diagnostics.json"]]]; break;
            case 2: [self.navigationController pushViewController:[VTBackupsVC new] animated:YES]; break;
            case 3: [self shareFiles:@[BQBackupPath()]]; break;
            case 4: BQConfirm(self, @"Перезапустить SpringBoard?", @"Сохраните изменения в открытых приложениях. Способ перезапуска зависит от сборки iOS.", ^{ BQRespring(); }); break;
        }
    }
    if (index.section == 5 && index.row == 1) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Сторонние компоненты" message:@"Этот выпуск содержит компоненты с отдельными лицензиями. Текст уведомлений и исходные ссылки доступны в архиве исходников." preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Открыть репозиторий" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            [UIApplication.sharedApplication openURL:[NSURL URLWithString:@"https://github.com/trac3-scape/Trac3Cape"] options:@{} completionHandler:nil];
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"Закрыть" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    }
    if (index.section == 5 && index.row == 2) {
        UIViewController *vc = [UIViewController new]; vc.title = @"Лицензии";
        UITextView *text = [[UITextView alloc] initWithFrame:self.view.bounds]; text.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; text.editable = NO;
        text.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular]; text.textContainerInset = UIEdgeInsetsMake(20,16,20,16);
        NSString *license = [NSString stringWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"THIRD-PARTY-NOTICES" ofType:@"txt"] encoding:NSUTF8StringEncoding error:nil];
        text.text = license ?: @"Тексты лицензий находятся в архиве исходников."; vc.view = text;
        [self.navigationController pushViewController:vc animated:YES];
    }
}
@end
