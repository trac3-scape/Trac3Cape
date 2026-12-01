#import "FilesVC.h"
#import "BQCore.h"
#import "BQUI.h"
#import "VTPacks.h"
#import "VTModulesVC.h"

@interface ContainerListVC : UITableViewController
@property (nonatomic, copy) NSString *rootPath;
@property (nonatomic, strong) NSArray<NSDictionary *> *entries;
@end

@interface ContainerBrowseVC : UITableViewController <UIDocumentPickerDelegate>
@property (nonatomic, copy) NSString *container;
@property (nonatomic, copy) NSString *rel;
@property (nonatomic, strong) NSArray<NSDictionary *> *entries;
@end

@interface FileViewVC : UIViewController
@property (nonatomic, copy) NSString *container;
@property (nonatomic, copy) NSString *rel;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, assign) BOOL editable;
@property (nonatomic, strong) NSData *original;
@property (nonatomic) NSPropertyListFormat plistFormat;
@property (nonatomic) BOOL isPlist;
@property (nonatomic) BOOL isJSON;
@property (nonatomic) BOOL busy;
@end

@implementation FilesVC

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = NSLocalizedString(@"Files", nil);
}

- (NSArray<NSDictionary *> *)roots {
    return @[
        @{@"title": NSLocalizedString(@"App Data", nil), @"path": @"/var/mobile/Containers/Data/Application"},
        @{@"title": NSLocalizedString(@"App Groups", nil), @"path": @"/var/mobile/Containers/Shared/AppGroup"},
        @{@"title": NSLocalizedString(@"System Groups", nil), @"path": @"/var/containers/Shared/SystemGroup"},
        @{@"title": NSLocalizedString(@"System Data", nil), @"path": @"/var/containers/Data/System"},
        @{@"title": NSLocalizedString(@"Internal Daemons", nil), @"path": @"/var/mobile/Containers/Data/InternalDaemon"},
        @{@"title": NSLocalizedString(@"Plugins", nil), @"path": @"/var/mobile/Containers/Data/PluginKitPlugin"},
    ];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.roots.count; }

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return NSLocalizedString(@"Full MCM container access: app data, app groups, system groups and system data.", nil);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"root"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"root"];
    NSDictionary *r = self.roots[indexPath.row];
    cell.textLabel.text = r[@"title"];
    cell.detailTextLabel.text = r[@"path"];
    cell.detailTextLabel.font = [UIFont monospacedSystemFontOfSize:10 weight:UIFontWeightRegular];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    ContainerListVC *vc = [[ContainerListVC alloc] init];
    vc.rootPath = self.roots[indexPath.row][@"path"];
    [self.navigationController pushViewController:vc animated:YES];
}

@end

@implementation ContainerListVC

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.rootPath.lastPathComponent;
    self.entries = @[];
    [self load];
}

- (void)load {
    NSString *root = self.rootPath;
    dispatch_async(BQWorkQueue(), ^{
        NSArray *paths = BQListContainers(root);
        NSMutableArray *out = [NSMutableArray array];
        for (NSString *p in paths) {
            NSDictionary *info = BQContainerInfo(p);
            NSString *ident = info[@"MCMMetadataIdentifier"];
            [out addObject:@{@"path": p, @"id": ident.length ? ident : p.lastPathComponent}];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self.entries = out;
            [self.tableView reloadData];
        });
    });
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.entries.count; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return self.entries.count ? NSLocalizedString(@"Containers", nil) : NSLocalizedString(@"Loading...", nil);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"container"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"container"];
    NSDictionary *e = self.entries[indexPath.row];
    cell.textLabel.text = e[@"id"];
    cell.detailTextLabel.text = e[@"path"];
    cell.detailTextLabel.font = [UIFont monospacedSystemFontOfSize:9 weight:UIFontWeightRegular];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    cell.detailTextLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    ContainerBrowseVC *vc = [[ContainerBrowseVC alloc] init];
    vc.container = self.entries[indexPath.row][@"path"];
    vc.rel = @"";
    [self.navigationController pushViewController:vc animated:YES];
}

@end

@implementation ContainerBrowseVC

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.rel.length ? self.rel.lastPathComponent : NSLocalizedString(@"Container", nil);
    self.entries = @[];
    UIBarButtonItem *imp = [[UIBarButtonItem alloc] initWithTitle:NSLocalizedString(@"Import", nil)
                                                             style:UIBarButtonItemStylePlain
                                                            target:self action:@selector(importFile)];
    self.navigationItem.rightBarButtonItem = imp;
    [self load];
}

- (void)load {
    NSString *container = self.container;
    NSString *rel = self.rel;
    dispatch_async(BQWorkQueue(), ^{
        NSMutableArray *out = [NSMutableArray array];
        NSArray *names = BQListPath(container, rel, NULL);
        for (NSString *name in names) {
            NSString *child = rel.length ? [rel stringByAppendingPathComponent:name] : name;
            NSDictionary *st = BQStatPath(container, child, NULL);
            if (!st) continue;
            [out addObject:@{@"name": name, @"rel": child, @"dir": st[@"isDir"], @"size": st[@"size"]}];
        }
        [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            BOOL da = [a[@"dir"] boolValue], db = [b[@"dir"] boolValue];
            if (da != db) return da ? NSOrderedAscending : NSOrderedDescending;
            return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
        }];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.entries = out;
            [self.tableView reloadData];
        });
    });
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.entries.count; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return self.entries.count ? (self.rel.length ? self.rel : NSLocalizedString(@"Container", nil)) : NSLocalizedString(@"Empty", nil);
}
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return self.container;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"entry"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"entry"];
    NSDictionary *e = self.entries[indexPath.row];
    BOOL isDir = [e[@"dir"] boolValue];
    cell.textLabel.text = e[@"name"];
    cell.accessoryType = isDir ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    cell.detailTextLabel.text = isDir ? NSLocalizedString(@"Directory", nil)
                                      : [NSByteCountFormatter stringFromByteCount:[e[@"size"] longLongValue]
                                                                       countStyle:NSByteCountFormatterCountStyleFile];
    cell.detailTextLabel.textColor = [UIColor secondaryLabelColor];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *e = self.entries[indexPath.row];
    if ([e[@"dir"] boolValue]) {
        ContainerBrowseVC *vc = [[ContainerBrowseVC alloc] init];
        vc.container = self.container;
        vc.rel = e[@"rel"];
        [self.navigationController pushViewController:vc animated:YES];
    } else {
        FileViewVC *vc = [[FileViewVC alloc] init];
        vc.container = self.container;
        vc.rel = e[@"rel"];
        vc.displayName = e[@"name"];
        [self.navigationController pushViewController:vc animated:YES];
    }
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
                                                                     title:NSLocalizedString(@"Delete", nil)
                                                                   handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
        NSDictionary *e = self.entries[indexPath.row];
        BQConfirm(self, NSLocalizedString(@"Delete file?", nil), e[@"rel"], ^{
            dispatch_async(BQWorkQueue(), ^{
                NSString *err = nil;
                BOOL ok = BQDeletePath(self.container, e[@"rel"], &err);
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!ok) BQAlert(self, NSLocalizedString(@"Delete failed", nil), err ?: @"-");
                    [self load];
                });
            });
        });
        done(YES);
    }];
    return [UISwipeActionsConfiguration configurationWithActions:@[del]];
}

- (void)importFile {
    UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.data"]
                                                                                                inMode:UIDocumentPickerModeImport];
    p.delegate = self;
    p.allowsMultipleSelection = NO;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *u = urls.firstObject;
    if (!u) return;
    BOOL access = [u startAccessingSecurityScopedResource];
    NSData *data = [NSData dataWithContentsOfURL:u];
    if (access) [u stopAccessingSecurityScopedResource];
    if (!data) { BQAlert(self, NSLocalizedString(@"Import failed", nil), NSLocalizedString(@"The selected file could not be read.", nil)); return; }
    if (data.length > 8 * 1024 * 1024) { BQAlert(self, NSLocalizedString(@"Import failed", nil), @"Файл превышает лимит импорта 8 МБ."); return; }
    NSString *name = u.lastPathComponent.length ? u.lastPathComponent : NSLocalizedString(@"File", nil);
    NSString *rel = self.rel.length ? [self.rel stringByAppendingPathComponent:name] : name;
    BQConfirm(self, @"Импортировать файл?", rel, ^{
        dispatch_async(BQWorkQueue(), ^{
            NSString *err = nil;
            NSDictionary *stat = BQStatPath(self.container, rel, NULL);
            BOOL ok = NO;
            if (stat) {
                if ([stat[@"isDir"] boolValue] || [stat[@"size"] unsignedLongLongValue] > 8 * 1024 * 1024) err = @"Цель является папкой или превышает лимит 8 МБ.";
                else {
                    NSData *original = BQReadPath(self.container, rel, &err);
                    if (original) ok = VTApplyPack(VTMakeFilePack([@"Импорт: " stringByAppendingString:name], self.container, rel, original, data), NULL, &err);
                }
            } else {
                NSString *parent = rel.stringByDeletingLastPathComponent;
                NSDictionary *parentStat = BQStatPath(self.container, [parent isEqual:@"."] ? @"" : parent, &err);
                if (parentStat && [parentStat[@"isDir"] boolValue]) {
                    err = nil;
                    ok = BQWritePath(self.container, rel, data, &err);
                    NSData *check = ok ? BQReadPath(self.container, rel, &err) : nil;
                    ok = check && [check isEqualToData:data];
                    if (!ok && !err) err = @"Не пройдена проверка записи импортированного файла";
                } else if (parentStat) err = @"Папка назначения недоступна.";
            }
            dispatch_async(dispatch_get_main_queue(), ^{ if (!ok) BQAlert(self, @"Импорт не выполнен", err ?: @"Ошибка записи"); [self load]; });
        });
    });
}

@end

@implementation FileViewVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    self.title = self.displayName ?: NSLocalizedString(@"File", nil);
    self.textView = [[UITextView alloc] initWithFrame:self.view.bounds];
    self.textView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.textView.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    self.textView.alwaysBounceVertical = YES;
    self.textView.editable = NO;
    [self.view addSubview:self.textView];
    self.textView.text = @"Чтение файла…";
    dispatch_async(BQWorkQueue(), ^{
        NSString *err = nil;
        NSDictionary *stat = BQStatPath(self.container, self.rel, &err);
        NSData *data = stat && [stat[@"size"] unsignedLongLongValue] <= 8 * 1024 * 1024 ? BQReadPath(self.container, self.rel, &err) : nil;
        if (!data && !err) err = @"Файл превышает лимит редактора 8 МБ";
        dispatch_async(dispatch_get_main_queue(), ^{ if (!data) { self.textView.text = err ?: @"Не удалось прочитать файл"; return; } [self showData:data]; });
    });
}

- (void)showData:(NSData *)data {
    self.original = data;
    NSPropertyListFormat format = NSPropertyListXMLFormat_v1_0;
    id plist = [NSPropertyListSerialization propertyListWithData:data options:0 format:&format error:nil];
    id json = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingFragmentsAllowed error:nil];
    self.isPlist = plist != nil; self.isJSON = !plist && ([json isKindOfClass:NSDictionary.class] || [json isKindOfClass:NSArray.class]); self.plistFormat = format;
    if (plist) {
        NSData *xml = [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
        self.textView.text = [[NSString alloc] initWithData:xml encoding:NSUTF8StringEncoding]; self.editable = YES;
    } else if (self.isJSON) {
        NSData *pretty = [NSJSONSerialization dataWithJSONObject:json options:NSJSONWritingPrettyPrinted error:nil];
        self.textView.text = [[NSString alloc] initWithData:pretty encoding:NSUTF8StringEncoding]; self.editable = YES;
    } else {
        NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (text) { self.textView.text = text; self.editable = YES; }
        else {
            NSMutableString *hex = [NSMutableString new]; const uint8_t *bytes = data.bytes;
            for (NSUInteger i = 0; i < MIN(data.length,(NSUInteger)4096); i++) { [hex appendFormat:@"%02x ",bytes[i]]; if ((i+1)%16==0) [hex appendString:@"\n"]; }
            self.textView.text = [NSString stringWithFormat:@"Бинарный файл · %lu байт\nSHA-256: %@\n\n%@",(unsigned long)data.length,VTSHA256(data),hex]; self.editable = NO;
        }
    }
    self.textView.editable = self.editable;
    UIBarButtonItem *share = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction target:self action:@selector(exportFile)];
    if (self.editable) {
        UIBarButtonItem *save = [[UIBarButtonItem alloc] initWithTitle:@"Сохранить" style:UIBarButtonItemStyleDone target:self action:@selector(save)];
        UIBarButtonItem *pack = [[UIBarButtonItem alloc] initWithTitle:@"Пакет" style:UIBarButtonItemStylePlain target:self action:@selector(makePack)];
        self.navigationItem.rightBarButtonItems = @[save,pack,share];
    } else self.navigationItem.rightBarButtonItem = share;
}
- (NSData *)editedData:(NSString **)error {
    NSData *raw = [self.textView.text dataUsingEncoding:NSUTF8StringEncoding]; NSError *e = nil;
    if (self.isPlist) { id value = [NSPropertyListSerialization propertyListWithData:raw options:0 format:NULL error:&e]; NSData *result = value ? [NSPropertyListSerialization dataWithPropertyList:value format:self.plistFormat options:0 error:&e] : nil; if (!result && error) *error = e.localizedDescription; return result; }
    if (self.isJSON) { id value = [NSJSONSerialization JSONObjectWithData:raw options:0 error:&e]; NSData *result = value ? [NSJSONSerialization dataWithJSONObject:value options:NSJSONWritingPrettyPrinted error:&e] : nil; if (!result && error) *error = e.localizedDescription; return result; }
    return raw;
}
- (void)save {
    if (self.busy || !self.original) return;
    NSString *error = nil; NSData *data = [self editedData:&error];
    if (!data) { BQAlert(self, @"Формат файла некорректен", error ?: @"Ошибка разбора"); return; }
    NSDictionary *pack = VTMakeFilePack([@"Редактор: " stringByAppendingString:self.rel.lastPathComponent], self.container, self.rel, self.original, data);
    BQConfirm(self, @"Сохранить изменения?", @"Перед записью будет создана копия исходника. После записи содержимое проверяется повторным чтением.", ^{
        self.busy = YES; self.textView.editable = NO;
        dispatch_async(BQWorkQueue(), ^{
            NSString *err = nil; BOOL ok = VTApplyPack(pack, NULL, &err);
            dispatch_async(dispatch_get_main_queue(), ^{ self.busy = NO; self.textView.editable = self.editable; if (ok) [self showData:data]; BQAlert(self, ok ? @"Сохранено и проверено" : @"Не удалось сохранить", err ?: @"Копия исходника находится в разделе «Копии»."); });
        });
    });
}
- (void)makePack {
    if (self.busy || !self.original) return;
    NSString *error = nil; NSData *replacement = [self editedData:&error];
    if (!replacement) { BQAlert(self, @"Некорректный файл", error ?: @"Ошибка разбора"); return; }
    NSDictionary *base = VTMakeFilePack(self.rel.lastPathComponent, self.container, self.rel, self.original, replacement);
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Модуль пакета" message:@"Выберите категорию. Цель и SHA-256 исходника будут сохранены в пакете." preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *module in VTModules()) {
        if (![module[@"route"] isEqual:@"pack"] && ![module[@"id"] isEqual:@"custom"]) continue;
        [sheet addAction:[UIAlertAction actionWithTitle:module[@"name"] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            NSMutableDictionary *pack = [base mutableCopy]; pack[@"module"] = module[@"id"];
            NSData *json = [NSJSONSerialization dataWithJSONObject:pack options:NSJSONWritingPrettyPrinted error:nil]; NSString *err = nil;
            NSDictionary *saved = VTImportPack(json, &err);
            BQAlert(self, saved ? @"Пакет создан" : @"Не удалось создать пакет", saved ? @"Он доступен на вкладке «Пакеты» и в выбранном модуле." : err);
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Отмена" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view; sheet.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width/2,self.view.bounds.size.height/2,1,1);
    [self presentViewController:sheet animated:YES completion:nil];
}
- (void)exportFile {
    if (!self.original) return;
    NSString *dir = [[BQDocuments() stringByAppendingPathComponent:@"Exports"] stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *path = [dir stringByAppendingPathComponent:self.rel.lastPathComponent];
    NSError *err = nil; if (![self.original writeToFile:path options:NSDataWritingAtomic error:&err]) { BQAlert(self,@"Экспорт не выполнен",err.localizedDescription);return; }
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
    share.popoverPresentationController.sourceView = self.view; share.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width/2,self.view.bounds.size.height/2,1,1);
    [self presentViewController:share animated:YES completion:nil];
}
@end
