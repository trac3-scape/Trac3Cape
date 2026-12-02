#import "VTRecovery.h"
#import "BQCore.h"
#import "BQUI.h"
#import "VTPacks.h"
#import "VTDiagnostics.h"
#import "VTAccessManager.h"
#import <sys/stat.h>
#import <errno.h>

NSString *const VTRecoveryChanged = @"VTRecoveryChanged";
NSString *const VTFullBootCompleted = @"VTFullBootCompleted";
static BOOL gRestoring;
static NSString *VTRoot(void) { return [BQDocuments() stringByAppendingPathComponent:@"Recovery"]; }
static BOOL VTRecoveryError(NSString **error, NSString *message) { if (error) *error = message; return NO; }
static BOOL VTSafeRelative(NSString *path) {
    if (![path isKindOfClass:NSString.class] || !path.length || path.isAbsolutePath || [path containsString:@"\\"] || [path rangeOfString:[NSString stringWithFormat:@"%C", (unichar)0]].location != NSNotFound) return NO;
    for (NSString *part in path.pathComponents) if ([part isEqual:@".."] || [part isEqual:@"."]) return NO;
    return YES;
}
static BOOL VTSafeContainer(NSString *path) {
    if (![path isKindOfClass:NSString.class]) return NO;
    if ([path isEqual:NSHomeDirectory()]) return YES;
    for (NSString *root in BQContainerRoots()) {
        NSString *prefix = [root stringByAppendingString:@"/"];
        if ([path hasPrefix:prefix] && VTSafeRelative([path substringFromIndex:prefix.length]) && ![[path substringFromIndex:prefix.length] containsString:@"/"]) return YES;
    }
    return NO;
}
static BOOL VTJournal(NSDictionary *journal, NSString *path, NSString **error) {
    NSError *e = nil;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:journal format:NSPropertyListBinaryFormat_v1_0 options:0 error:&e];
    return (data && [data writeToFile:path options:NSDataWritingAtomic error:&e]) || VTRecoveryError(error, e.localizedDescription ?: @"Не удалось записать журнал восстановления.");
}
// Reject links, device nodes and unbounded trees before copying or restoring.
static NSDictionary *VTTree(NSString *path, NSString **error) {
    NSFileManager *fm = NSFileManager.defaultManager;
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) != 0) {
        VTRecoveryError(error, @"Не удалось прочитать исходник для резервной копии."); return nil;
    }
    if (!S_ISDIR(st.st_mode) && !S_ISREG(st.st_mode)) { VTRecoveryError(error, @"Символические ссылки и специальные файлы не поддерживаются."); return nil; }
    NSMutableDictionary *tree = [NSMutableDictionary new];
    NSArray *names = S_ISDIR(st.st_mode) ? [fm subpathsOfDirectoryAtPath:path error:nil] : @[@""];
    if (!names || names.count > 4096) { VTRecoveryError(error, @"Резервная копия превышает 4096 файлов."); return nil; }
    unsigned long long total = 0;
    for (NSString *name in names) {
        NSString *child = name.length ? [path stringByAppendingPathComponent:name] : path;
        if (lstat(child.fileSystemRepresentation, &st) != 0 || (!S_ISREG(st.st_mode) && !S_ISDIR(st.st_mode))) { VTRecoveryError(error, @"В исходнике обнаружена ссылка или недоступный файл."); return nil; }
        if (S_ISDIR(st.st_mode)) { tree[name] = @"directory"; continue; }
        total += st.st_size;
        if (total > 128ULL * 1024 * 1024) { VTRecoveryError(error, @"Резервная копия превышает 128 МБ. Изменение отменено."); return nil; }
        NSData *data = [NSData dataWithContentsOfFile:child];
        if (!data) { VTRecoveryError(error, @"Не удалось прочитать файл резервной копии."); return nil; }
        tree[name] = VTSHA256(data);
    }
    return tree;
}
BOOL VTRecoveryBusy(void) { @synchronized(NSFileManager.class) { return gRestoring; } }
NSString *VTBeginChange(NSString *container, NSString *relativePath, NSString **error) {
    if (![VTAccessManager.shared checkWorkingDirectory:error]) return nil;
    if ([NSThread.currentThread.threadDictionary[@"VTReplaying"] boolValue]) return @"";
    if (VTRecoveryBusy()) { VTRecoveryError(error, @"Выполняется Full Boot. Дождитесь завершения отката."); return nil; }
    if (!VTSafeContainer(container) || !VTSafeRelative(relativePath) || ([container isEqual:NSHomeDirectory()] && ([relativePath hasPrefix:@"Documents/Recovery"] || [relativePath hasPrefix:@"Documents/Backups"]))) {
        VTRecoveryError(error, @"Нельзя изменять служебные копии или цель вне контейнера."); return nil;
    }
    NSString *link = nil; int64_t handle = BQEscape(container, &link);
    if (handle < 0) { VTRecoveryError(error, @"Не удалось получить доступ для резервной копии."); return nil; }
    NSString *result = nil;
    @try {
        NSString *source = [link stringByAppendingPathComponent:relativePath];
        // Parent links must not redirect the target beyond the leased container.
        NSString *root = link.stringByResolvingSymlinksInPath;
        if (![[source.stringByDeletingLastPathComponent.stringByResolvingSymlinksInPath stringByAppendingString:@"/"] hasPrefix:[root stringByAppendingString:@"/"]]) { VTRecoveryError(error, @"Цель выходит за пределы контейнера."); return nil; }
        struct stat st; BOOL exists = lstat(source.fileSystemRepresentation, &st) == 0;
        if (!exists && errno != ENOENT) { VTRecoveryError(error, @"Не удалось проверить исходный файл."); return nil; }
        NSDictionary *tree = exists ? VTTree(source, error) : @{};
        if (!tree) return nil;
        NSString *dir = [VTRoot() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        NSError *e = nil;
        if (![NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:&e]) { VTRecoveryError(error, e.localizedDescription); return nil; }
        NSString *backup = [dir stringByAppendingPathComponent:@"before"];
        if (exists && (![NSFileManager.defaultManager copyItemAtPath:source toPath:backup error:&e] || ![tree isEqual:VTTree(backup, error)])) { VTRecoveryError(error, e.localizedDescription ?: @"Резервная копия не прошла проверку."); return nil; }
        NSDictionary *journal = @{@"container":container, @"path":relativePath, @"existed":@(exists), @"directory":@(exists && S_ISDIR(st.st_mode)), @"tree":tree, @"created":@([NSDate.date timeIntervalSince1970]), @"model":VTDeviceModel(), @"build":VTOSBuild(), @"state":@"pending"};
        NSString *path = [dir stringByAppendingPathComponent:@"journal.plist"];
        if (VTJournal(journal, path, error)) result = path;
    } @catch (NSException *exception) { VTRecoveryError(error, exception.reason ?: @"Ошибка резервного копирования."); }
    @finally { BQEndEscape(handle); }
    return result;
}
void VTFinishChange(NSString *path, BOOL success) {
    if (!path.length) return;
    NSMutableDictionary *journal = [[NSDictionary dictionaryWithContentsOfFile:path] mutableCopy];
    if (!journal) return;
    journal[@"state"] = success ? @"changed" : @"needsReview";
    if (success) {
        NSString *container = journal[@"container"], *relative = journal[@"path"];
        NSString *link = nil;
        int64_t handle = BQEscape(container, &link);
        if (handle >= 0) {
            NSString *target = [link stringByAppendingPathComponent:relative];
            NSString *treeError = nil;
            NSDictionary *afterTree = VTTree(target, &treeError);
            if (afterTree) journal[@"afterTree"] = afterTree;
            else BQLog(@"Recovery after-state unavailable for %@: %@", relative, treeError ?: @"unknown error");
            BQEndEscape(handle);
        }
    }
    VTJournal(journal, path, NULL);
    dispatch_async(dispatch_get_main_queue(), ^{ [NSNotificationCenter.defaultCenter postNotificationName:VTRecoveryChanged object:nil]; });
}
NSArray<NSDictionary *> *VTRecoveryEntries(void) {
    NSMutableArray *items = [NSMutableArray new];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:VTRoot() error:nil]) {
        NSString *path = [[VTRoot() stringByAppendingPathComponent:name] stringByAppendingPathComponent:@"journal.plist"];
        NSMutableDictionary *journal = [[NSDictionary dictionaryWithContentsOfFile:path] mutableCopy];
        if (!journal || ![journal[@"created"] isKindOfClass:NSNumber.class]) {
            if ([NSFileManager.defaultManager fileExistsAtPath:path]) [items addObject:@{@"journalPath":path, @"path":name, @"created":@0, @"state":@"invalid"}];
            continue;
        }
        journal[@"journalPath"] = path; [items addObject:journal];
    }
    [items sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [b[@"created"] compare:a[@"created"]]; }];
    return items;
}
static BOOL VTRestoreChange(NSDictionary *entry, NSString **error) {
    if (![VTAccessManager.shared checkWorkingDirectory:error]) return NO;
    NSString *container = entry[@"container"], *relative = entry[@"path"];
    if (!VTSafeContainer(container) || !VTSafeRelative(relative) || ![entry[@"tree"] isKindOfClass:NSDictionary.class] || ![entry[@"model"] isEqual:VTDeviceModel()] || ![entry[@"build"] isEqual:VTOSBuild()]) return VTRecoveryError(error, @"Копия повреждена или создана на другой сборке iOS.");
    NSString *journalPath = entry[@"journalPath"], *backup = [journalPath.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"before"];
    if (![entry[@"afterTree"] isKindOfClass:NSDictionary.class]) return VTRecoveryError(error, @"Для этой операции нет подтверждённого состояния после записи; автоматический откат заблокирован.");
    if ([entry[@"existed"] boolValue] && ![entry[@"tree"] isEqual:VTTree(backup, error)]) return VTRecoveryError(error, @"Контрольные суммы резервной копии не совпадают.");
    if ([[[container stringByAppendingPathComponent:relative] stringByStandardizingPath] isEqual:BQMobileGestaltPath()] && [entry[@"existed"] boolValue]) {
        NSString *link = nil;
        int64_t probeHandle = BQEscape(container, &link);
        if (probeHandle < 0) return VTRecoveryError(error, @"Нет доступа к MobileGestalt для проверки отката.");
        NSString *current = [link stringByAppendingPathComponent:relative];
        NSDictionary *currentTree = VTTree(current, error);
        BOOL matches = currentTree && [currentTree isEqual:entry[@"afterTree"]];
        BQEndEscape(probeHandle);
        if (!matches) return VTRecoveryError(error, @"MobileGestalt изменён после операции; откат заблокирован.");
        NSData *data = [NSData dataWithContentsOfFile:backup];
        if (!BQWritePath(container, relative, data, error)) return NO;
        NSMutableDictionary *journal = [entry mutableCopy]; [journal removeObjectForKey:@"journalPath"]; journal[@"state"] = @"restored";
        return VTJournal(journal, journalPath, error);
    }
    NSString *link = nil; int64_t handle = BQEscape(container, &link);
    if (handle < 0) return VTRecoveryError(error, @"Нет доступа к контейнеру для отката.");
    BOOL ok = NO;
    @try {
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *target = [link stringByAppendingPathComponent:relative];
        NSString *root = link.stringByResolvingSymlinksInPath;
        if (![[target.stringByDeletingLastPathComponent.stringByResolvingSymlinksInPath stringByAppendingString:@"/"] hasPrefix:[root stringByAppendingString:@"/"]]) return VTRecoveryError(error, @"Цель отката выходит за контейнер.");
        NSError *e = nil; struct stat st;
        BOOL exists = lstat(target.fileSystemRepresentation, &st) == 0;
        if (!exists && errno != ENOENT) return VTRecoveryError(error, @"Не удалось проверить текущий файл перед откатом.");
        if (exists && !VTTree(target, error)) return NO;
        if ([entry[@"existed"] boolValue]) {
            NSString *stage = [target stringByAppendingFormat:@".vt-restore-%@", NSUUID.UUID.UUIDString];
            NSString *old = [target stringByAppendingFormat:@".vt-old-%@", NSUUID.UUID.UUIDString];
            [fm createDirectoryAtPath:target.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:&e];
            if (![fm copyItemAtPath:backup toPath:stage error:&e]) return VTRecoveryError(error, e.localizedDescription);
            if (exists && ![fm moveItemAtPath:target toPath:old error:&e]) { [fm removeItemAtPath:stage error:nil]; return VTRecoveryError(error, e.localizedDescription); }
            ok = [fm moveItemAtPath:stage toPath:target error:&e] && [entry[@"tree"] isEqual:VTTree(target, error)];
            if (!ok) {
                [fm removeItemAtPath:target error:nil];
                if (exists) [fm moveItemAtPath:old toPath:target error:nil];
                [fm removeItemAtPath:stage error:nil];
                VTRecoveryError(error, e.localizedDescription ?: @"Запись исходника не прошла проверку.");
            } else if (exists) [fm removeItemAtPath:old error:nil];
        } else {
            // The journal only proves that the target was absent at backup time.
            // It does not prove that a later file was created by this operation.
            // Never delete unrelated data during Full Boot without an after-state
            // identity recorded by the writer.
            if (exists) {
                NSDictionary *afterTree = entry[@"afterTree"];
                NSDictionary *currentTree = afterTree ? VTTree(target, error) : nil;
                if (afterTree && currentTree && [afterTree isEqual:currentTree]) {
                    ok = [fm removeItemAtPath:target error:&e];
                    if (!ok) VTRecoveryError(error, e.localizedDescription);
                } else {
                    ok = NO;
                    VTRecoveryError(error, @"Цель была создана или изменена после операции; удаление заблокировано для защиты данных.");
                }
            } else {
                ok = YES;
            }
        }
        if (ok) {
            NSMutableDictionary *journal = [entry mutableCopy]; [journal removeObjectForKey:@"journalPath"]; journal[@"state"] = @"restored";
            ok = VTJournal(journal, journalPath, error);
        }
    } @catch (NSException *exception) { VTRecoveryError(error, exception.reason); }
    @finally { BQEndEscape(handle); }
    return ok;
}
void VTShowFullBoot(UIViewController *controller) {
    if (VTRecoveryBusy()) return;
    BQConfirm(controller, @"Full Boot — полный откат", @"Восстановить MobileGestalt, обои, пакеты и файлы из сохранённых копий? Изменения откатываются от новых к старым. После завершения можно выполнить Respring. Это не перезагрузка телефона.", ^{
        @synchronized(NSFileManager.class) { gRestoring = YES; }
        [NSNotificationCenter.defaultCenter postNotificationName:VTRecoveryChanged object:nil];
        BQBusyView *busy = [BQBusyView showInView:controller.view text:@"Восстановление исходных файлов…"];
        dispatch_async(BQWorkQueue(), ^{
            NSMutableArray *failures = [NSMutableArray new]; NSUInteger restored = 0;
            NSThread.currentThread.threadDictionary[@"VTReplaying"] = @YES;
            @try {
                for (NSDictionary *entry in VTRecoveryEntries()) {
                    if ([entry[@"state"] isEqual:@"restored"]) continue;
                    NSString *error = nil;
                    if (!VTRestoreChange(entry, &error)) { [failures addObject:[NSString stringWithFormat:@"%@: %@", entry[@"path"], error ?: @"ошибка"]]; break; }
                    restored++;
                }
                if (!failures.count) for (NSDictionary *receipt in VTReceipts()) {
                    if ([receipt[@"state"] isEqual:@"restored"] || [receipt[@"state"] isEqual:@"rolledBack"]) continue;
                    NSString *error = nil;
                    if ([receipt[@"recoveryTracked"] boolValue]) {
                        NSMutableDictionary *updated = [receipt mutableCopy]; [updated removeObjectForKey:@"localPath"]; updated[@"state"] = @"restored";
                        NSData *data = [NSJSONSerialization dataWithJSONObject:updated options:NSJSONWritingPrettyPrinted error:nil];
                        if (![data writeToFile:receipt[@"localPath"] atomically:YES]) [failures addObject:@"Не удалось обновить журнал пакета."];
                    } else if (!VTRestoreReceipt(receipt[@"localPath"], &error)) { [failures addObject:error ?: @"Ошибка старого пакета."]; break; }
                }
                if (!failures.count && BQBackupExists()) { NSString *error = nil; if (!BQRestoreGestalt(&error)) [failures addObject:error ?: @"Ошибка восстановления MobileGestalt."]; }
            } @catch (NSException *exception) { [failures addObject:exception.reason ?: @"Ошибка отката."]; }
            @finally { [NSThread.currentThread.threadDictionary removeObjectForKey:@"VTReplaying"]; @synchronized(NSFileManager.class) { gRestoring = NO; } }
            BQLog(@"Full Boot: restored=%lu failures=%@", (unsigned long)restored, failures);
            dispatch_async(dispatch_get_main_queue(), ^{
                [busy hide]; [NSNotificationCenter.defaultCenter postNotificationName:VTRecoveryChanged object:nil];
                [NSNotificationCenter.defaultCenter postNotificationName:VTFullBootCompleted object:nil];
                if (failures.count) BQAlert(controller, @"Откат не завершён", [failures componentsJoinedByString:@"\n"]);
                else {
                    BQConfirm(controller, @"Full Boot завершён", @"Исходные файлы восстановлены. Выполнить Respring для применения?", ^{ BQRespring(); });
                    [VTDiagnostics.shared run];
                }
            });
        });
    });
}
