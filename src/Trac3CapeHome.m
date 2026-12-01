#import "Trac3CapeHome.h"
#import "VTTheme.h"
#import "VTDiagnostics.h"
#import "BQCore.h"
#import "VTRecovery.h"
#import "VTPacks.h"
#import "VTModulesVC.h"
#import "VTSettingsVC.h"
#import "LogVC.h"
#import "VTCheckVC.h"
#import "FilesVC.h"
#import "GestaltVC.h"
#import "PosterBoardVC.h"

@interface Trac3CapeHomeVC () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UIButton *respringButton;
@property (nonatomic, copy) NSArray<NSDictionary *> *methods;
@end

static UITableViewCell *TCCell(UITableView *table, NSString *title, NSString *detail, NSString *icon, BOOL disclosure) {
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"tc-home-cell"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"tc-home-cell"];
    cell.backgroundColor = VTPanel();
    cell.textLabel.text = title;
    cell.textLabel.textColor = UIColor.whiteColor;
    cell.textLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    cell.detailTextLabel.text = detail;
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.detailTextLabel.font = [UIFont systemFontOfSize:12];
    cell.detailTextLabel.numberOfLines = 0;
    cell.imageView.image = [UIImage systemImageNamed:icon ?: @"circle"];
    cell.imageView.tintColor = VTAccent();
    cell.accessoryType = disclosure ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    return cell;
}

static NSString *TCMethodName(NSString *identifier) {
    NSDictionary *names = @{
        @"class13-traversal": @"Bad Query · class 13 traversal",
        @"class7-app-group": @"App Group · class 7",
        @"class13-direct": @"MobileGestalt · class 13 direct",
        @"class12-geod-traversal": @"Geod · class 12 traversal"
    };
    return names[identifier] ?: identifier ?: @"Unknown";
}

@implementation Trac3CapeHomeVC

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Trac3Cape";
    self.view.backgroundColor = UIColor.blackColor;
    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    self.tableView.translatesAutoresizingMaskIntoConstraints = NO;
    self.tableView.backgroundColor = UIColor.blackColor;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 70;
    [self.view addSubview:self.tableView];

    self.respringButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.respringButton.translatesAutoresizingMaskIntoConstraints = NO;
    [self.respringButton setTitle:@"Respring" forState:UIControlStateNormal];
    [self.respringButton setImage:[UIImage systemImageNamed:@"arrow.clockwise"] forState:UIControlStateNormal];
    self.respringButton.imageEdgeInsets = UIEdgeInsetsMake(0, -6, 0, 0);
    self.respringButton.titleEdgeInsets = UIEdgeInsetsMake(0, 6, 0, 0);
    self.respringButton.backgroundColor = VTAccent();
    [self.respringButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    self.respringButton.layer.cornerRadius = 12;
    self.respringButton.clipsToBounds = YES;
    [self.respringButton addTarget:self action:@selector(confirmRespring) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.respringButton];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.tableView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [self.tableView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.tableView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.tableView.bottomAnchor constraintEqualToAnchor:self.respringButton.topAnchor constant:-12],
        [self.respringButton.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [self.respringButton.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [self.respringButton.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-10],
        [self.respringButton.heightAnchor constraintEqualToConstant:50]
    ]];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh) name:VTDiagnosticsChanged object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh) name:VTRecoveryChanged object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh) name:VTFullBootCompleted object:nil];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self refresh]; // A check only starts when the user explicitly selects it.
}

- (void)refresh {
    NSDictionary *report = VTDiagnostics.shared.report;
    self.methods = [report[@"escapeMethods"] isKindOfClass:NSArray.class] ? report[@"escapeMethods"] : @[];
    dispatch_async(dispatch_get_main_queue(), ^{ [self.tableView reloadData]; });
}

- (UIView *)tableViewHeader {
    CGFloat width = self.tableView.bounds.size.width;
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 158)];
    UILabel *brand = [[UILabel alloc] initWithFrame:CGRectMake(20, 18, width - 40, 28)];
    brand.text = @"Trac3Cape"; brand.textColor = UIColor.whiteColor; brand.font = [UIFont systemFontOfSize:28 weight:UIFontWeightBold]; [header addSubview:brand];
    UILabel *caption = [[UILabel alloc] initWithFrame:CGRectMake(22, 50, width - 44, 18)];
    caption.text = @"iOS customization / device-aware engine"; caption.textColor = UIColor.secondaryLabelColor; caption.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium]; [header addSubview:caption];
    UIButton *telegram = [UIButton buttonWithType:UIButtonTypeSystem];
    telegram.frame = CGRectMake(20, 84, width - 40, 46); telegram.autoresizingMask = UIViewAutoresizingFlexibleWidth; telegram.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [telegram setTitle:@"  @pvpgnida" forState:UIControlStateNormal]; [telegram setImage:[UIImage systemImageNamed:@"paperplane.fill"] forState:UIControlStateNormal]; telegram.tintColor = UIColor.systemBlueColor; [telegram setTitleColor:UIColor.systemBlueColor forState:UIControlStateNormal]; telegram.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold]; telegram.backgroundColor = [UIColor colorWithWhite:0.12 alpha:1]; telegram.layer.cornerRadius = 10;
    [telegram addTarget:self action:@selector(openTelegram) forControlEvents:UIControlEventTouchUpInside]; [header addSubview:telegram];
    return header;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat width = self.tableView.bounds.size.width;
    if (!self.tableView.tableHeaderView || fabs(self.tableView.tableHeaderView.frame.size.width - width) > 1) self.tableView.tableHeaderView = [self tableViewHeader];
}

- (void)openTelegram { [UIApplication.sharedApplication openURL:[NSURL URLWithString:@"https://t.me/pvpgnida"] options:@{} completionHandler:nil]; }

- (NSArray<NSDictionary *> *)availableMethods {
    NSPredicate *predicate = [NSPredicate predicateWithBlock:^BOOL(NSDictionary *method, NSDictionary *_) {
        return [method isKindOfClass:NSDictionary.class] && [method[@"available"] boolValue];
    }];
    return [self.methods filteredArrayUsingPredicate:predicate];
}

- (NSString *)methodSummary {
    VTDiagnostics *diagnostics = VTDiagnostics.shared;
    if (diagnostics.running) return diagnostics.phase ?: @"Detecting available methods...";
    if (!diagnostics.report[@"checksCompleted"]) return @"Tap to run a manual access check";
    if (!self.methods.count) return [diagnostics.report[@"escapeError"] length] ? diagnostics.report[@"escapeError"] : @"No method reached MobileGestalt";
    NSMutableArray *names = [NSMutableArray array];
    for (NSDictionary *method in self.methods) {
        NSString *identifier = method[@"id"] ?: method[@"name"] ?: @"";
        NSString *state = [method[@"available"] boolValue] ? @"доступен" : @"недоступен";
        NSString *reason = method[@"reason"] ?: @"";
        [names addObject:[NSString stringWithFormat:@"%@ · %@\n%@", TCMethodName(identifier), state, reason]];
    }
    return [names componentsJoinedByString:@"\n"];
}

- (NSString *)pendingChangesSummary {
    NSMutableArray *changes = [NSMutableArray array];
    NSDictionary *report = VTDiagnostics.shared.report;
    if ([report[@"works"] boolValue]) [changes addObject:@"Saved MobileGestalt / CacheExtra values remain in place."];
    NSUInteger recovery = VTRecoveryEntries().count;
    NSUInteger packs = VTReceipts().count;
    if (recovery) [changes addObject:[NSString stringWithFormat:@"%lu tracked file change(s) have a recovery copy.", (unsigned long)recovery]];
    if (packs) [changes addObject:[NSString stringWithFormat:@"%lu tweak package receipt(s) are available for rollback.", (unsigned long)packs]];
    if (!changes.count) [changes addObject:@"No staged file changes were found. Only SpringBoard will be restarted."];
    [changes addObject:@"Open apps may close while SpringBoard restarts."];
    return [changes componentsJoinedByString:@"\n\n"];
}

- (void)confirmRespring {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Respring" message:[NSString stringWithFormat:@"%@\n\nSaved changes are already written before this action. Unsaved editor values will not be applied.", [self pendingChangesSummary]] preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"No" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Yes, respring" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) { BQRespring(); }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)chooseMethod {
    NSArray<NSDictionary *> *available = [self availableMethods];
    if (available.count < 2) return;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Choose engine" message:@"Select the working escape method for the next operation." preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *method in available) {
        NSString *identifier = method[@"id"] ?: method[@"name"] ?: @"";
        if (![method[@"available"] boolValue]) continue;
        [sheet addAction:[UIAlertAction actionWithTitle:TCMethodName(identifier) style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) { BQSetPreferredEscapeMethod(identifier); [VTDiagnostics.shared run]; }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Automatic" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) { BQSetPreferredEscapeMethod(nil); [VTDiagnostics.shared run]; }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.tableView;
    sheet.popoverPresentationController.sourceRect = [self.tableView rectForRowAtIndexPath:[NSIndexPath indexPathForRow:3 inSection:0]];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section == 0 ? 4 : section == 1 ? 4 : 2; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return section == 0 ? @"DEVICE" : section == 1 ? @"TOOLS" : @"SYSTEM"; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)index {
    if (index.section == 0) {
        if (index.row == 0) return TCCell(tableView, @"Telegram", @"Open @pvpgnida", @"paperplane.fill", NO);
        if (index.row == 1) return TCCell(tableView, @"Device", [NSString stringWithFormat:@"%@ (%@)", UIDevice.currentDevice.name, VTDeviceModel()], @"iphone", NO);
        if (index.row == 2) return TCCell(tableView, @"iOS", [NSString stringWithFormat:@"%@ / build %@ / supported range 16.0-27.3", UIDevice.currentDevice.systemVersion, VTOSBuild()], @"gearshape.2", NO);
        NSArray *available = [self availableMethods];
        UITableViewCell *cell = TCCell(tableView, @"MobileGestalt access candidates", [self methodSummary], @"checkmark.shield", available.count > 1);
        cell.textLabel.textColor = available.count > 0 && [VTDiagnostics.shared.report[@"works"] boolValue] ? UIColor.systemGreenColor : VTAccent();
        return cell;
    }
    if (index.section == 1) {
        NSArray *rows = @[
            @[@"All tweaks", @"MobileGestalt, themes, recipes and recovery", @"square.grid.2x2"],
            @[@"MobileGestalt", @"Real CacheExtra editor with backup and verification", @"slider.horizontal.3"],
            @[@"PosterBoard", @"Import and manage .tendies wallpapers", @"photo.on.rectangle"],
            @[@"MCM files", @"Browse, edit, import and export accessible containers", @"folder"]
        ];
        NSArray *row = rows[index.row]; return TCCell(tableView, row[0], row[1], row[2], YES);
    }
    if (index.row == 0) return TCCell(tableView, @"Settings and diagnostics", @"Signing, access checks, logs and backups", @"gearshape", YES);
    return TCCell(tableView, @"Launch journal", @"Inspect the native launch and exploit log", @"doc.text", YES);
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)index {
    [tableView deselectRowAtIndexPath:index animated:YES];
    if (index.section == 0) {
        if (index.row == 0) [self openTelegram];
        else if (index.row == 3) [self availableMethods].count > 1 ? [self chooseMethod] : [VTDiagnostics.shared run];
        return;
    }
    UIViewController *controller = nil;
    if (index.section == 1) controller = index.row == 0 ? [VTModulesVC new] : index.row == 1 ? [GestaltVC new] : index.row == 2 ? [PosterBoardVC new] : [FilesVC new];
    else controller = index.row == 0 ? [VTSettingsVC new] : [VTLogBrowserVC new];
    [self.navigationController pushViewController:controller animated:YES];
}

@end
