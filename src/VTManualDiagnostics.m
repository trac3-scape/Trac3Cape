#import "VTDiagnostics.h"
#import "VTAccessManager.h"
#import "VTSigningInfo.h"
#import "VTLaunchJournal.h"
#import "VTRecovery.h"
#import "VTRecipes.h"
#import "BQCore.h"
#import <sys/stat.h>

@interface VTDiagnostics ()
@property (nonatomic, readwrite) BOOL running;
@property (nonatomic, copy, readwrite) NSDictionary *report;
@property (nonatomic, copy, readwrite) NSString *phase;
@property (nonatomic) NSUInteger runNumber;
@end
static NSDictionary *VTCheckResult(NSString *title, NSString *status, NSString *detail) {
    BQLog(@"CHECK %@: %@ | %@", title, status, detail);
    return @{@"title":title, @"status":status, @"detail":detail ?: @""};
}
@implementation VTDiagnostics
+ (instancetype)shared {
    static VTDiagnostics *instance; static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [VTDiagnostics new]; }); return instance;
}
- (NSString *)status {
    if (self.running) return self.phase ?: @"Проверяется…";
    if (!self.report) return @"Не проверено";
    if (![self.report[@"checksCompleted"] boolValue]) return @"Проверка не завершена";
    return [self.report[@"works"] boolValue] ? @"Доступ подтверждён" : @"Есть ограничения";
}
- (void)prepareDeviceProfile {
    // Kept for older callers; this method never reads entitlements or App Groups.
    if (self.running) return;
    self.report = @{@"accessChecked":@NO, @"checksCompleted":@NO, @"model":VTDeviceModel(), @"ios":UIDevice.currentDevice.systemVersion, @"build":VTOSBuild(), @"reason":@"Для проверки подписи и системного доступа нажмите кнопку во вкладке «Проверка»."};
    [NSNotificationCenter.defaultCenter postNotificationName:VTDiagnosticsChanged object:self];
}
- (void)progress:(NSString *)title stage:(enum VTJournalStage)stage checks:(NSArray *)checks {
    VTJournalSetStage(stage, title.UTF8String);
    NSArray *snapshot = [checks copy];
    dispatch_async(dispatch_get_main_queue(), ^{
        self.phase = title;
        NSMutableDictionary *report = [self.report mutableCopy] ?: [NSMutableDictionary new];
        report[@"checks"] = snapshot; report[@"reason"] = title; self.report = report;
        [NSNotificationCenter.defaultCenter postNotificationName:VTDiagnosticsChanged object:self];
    });
}
- (void)run {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ [self run]; }); return; }
    if (self.running || VTRecoveryBusy()) return;
    self.running = YES; self.phase = @"Начинаем ручную проверку…";
    NSUInteger runNumber = ++self.runNumber;
    NSDictionary *device = @{@"model":VTDeviceModel(), @"ios":UIDevice.currentDevice.systemVersion, @"build":VTOSBuild(), @"appBuild":NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"] ?: @"?"};
    self.report = @{@"checksCompleted":@NO, @"accessChecked":@NO, @"checks":@[], @"recipes":@[], @"reason":self.phase};
    VTJournalSetStage(VTStageManualCheck, "MANUAL_CHECK_BUTTON: user explicitly requested capability analysis");
    [NSNotificationCenter.defaultCenter postNotificationName:VTDiagnosticsChanged object:self];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (!self.running || self.runNumber != runNumber) return;
        NSMutableDictionary *report = [self.report mutableCopy];
        report[@"reason"] = [NSString stringWithFormat:@"Этап «%@» выполняется дольше 30 секунд. Интерфейс доступен; повторный запуск заблокирован до завершения. Последний этап сохранён в TXT.", self.phase];
        self.report = report; [NSNotificationCenter.defaultCenter postNotificationName:VTDiagnosticsChanged object:self];
        VTJournalWrite("CHECK_SLOW: background operation has exceeded 30 seconds; UI remains responsive");
    });
    dispatch_async(BQWorkQueue(), ^{
        @autoreleasepool {
            NSDate *started = NSDate.date;
            NSMutableDictionary *result = [device mutableCopy];
            NSMutableArray *checks = [NSMutableArray new], *recipes = [NSMutableArray new];
            @try {
                [self progress:@"Подпись и App Groups" stage:VTStageSignature checks:checks];
                [VTAccessManager.shared activateChecks];
                [VTAccessManager.shared prepare];
                NSDictionary *signing = VTReadSigningInfo();
                result[@"signing"] = signing;
                NSString *signatureDetail = [NSString stringWithFormat:@"Права процесса: %@; get-task-allow=%@. %@", VTAccessManager.shared.entitlementsKnown ? @"прочитаны" : @"не подтверждены", VTAccessManager.shared.debugAllowed ? @"true" : @"false / отсутствует", signing[@"reason"] ?: @""];
                [checks addObject:VTCheckResult(@"Подпись / сертификаты", [signing[@"expired"] boolValue] ? @"Ограничение" : (VTAccessManager.shared.entitlementsKnown ? @"Проверено" : @"Нет данных"), signatureDetail)];
                result[@"appGroup"] = BQGroupID() ?: @"";
                result[@"groupPath"] = BQGroupRoot() ?: @"";
                [checks addObject:VTCheckResult(@"App Groups", BQGroupID().length ? @"Пройдено" : @"Documents", BQGroupID().length ? [NSString stringWithFormat:@"%@ → %@", BQGroupID(), BQGroupRoot()] : @"Нет группы, прошедшей пробную запись; используется собственная Documents.")];

                [self progress:@"Пробная запись в рабочую папку" stage:VTStageWorkingDirectory checks:checks];
                NSString *localError = nil;
                BOOL localWrite = [VTAccessManager.shared checkWorkingDirectory:&localError];
                [checks addObject:VTCheckResult(@"Рабочая файловая система", localWrite ? @"Пройдено" : @"Ошибка", localError ?: @"Создание → запись → fsync → чтение → сравнение → удаление пройдены.")];
                result[@"localWrite"] = @(localWrite);

                [self progress:@"Доступность MCM" stage:VTStageMCM checks:checks];
                NSString *permissionError = nil;
                BOOL supportedIOS = VTIsSupportedIOSVersion();
                BOOL accessAllowed = [VTAccessManager.shared allowPrivateOperations:&permissionError];
                BOOL privateAllowed = supportedIOS && accessAllowed && localWrite && ![signing[@"expired"] boolValue];
                BOOL mcmReady = privateAllowed && BQCoreInit();
                NSString *escapeError = nil;
                NSArray *escapeMethods = mcmReady ? BQDetectEscapeMethods(&escapeError) : @[];
                result[@"supportedIOS"] = @(supportedIOS);
                result[@"escapeMethods"] = escapeMethods;
                result[@"escapeError"] = escapeError ?: @"";
                NSUInteger workingMethods = 0;
                for (NSDictionary *method in escapeMethods) if ([method[@"available"] boolValue]) workingMethods++;
                NSString *mcmReason = mcmReady ? [NSString stringWithFormat:@"MCM загружен; рабочих методов доступа: %lu из %lu. %@ Реальный доступ подтверждается отдельными проверками чтения и записи.", (unsigned long)workingMethods, (unsigned long)escapeMethods.count, workingMethods ? @"Используется рабочий метод App Group." : (escapeError ?: @"")] : permissionError ?: localError ?: ([signing[@"expired"] boolValue] ? @"Срок встроенного профиля истёк; системные операции пропущены." : @"Обязательные MCM-функции отсутствуют или отключены после ошибки.");
                [checks addObject:VTCheckResult(@"MCM / методы доступа", mcmReady ? (workingMethods ? @"Рабочий метод найден" : @"Методы не найдены") : @"Пропущено", mcmReason)];

                [self progress:@"MobileGestalt / CacheExtra" stage:VTStageCacheExtra checks:checks];
                NSString *readError = nil, *parseError = nil, *writeError = nil;
                NSString *target = BQMobileGestaltPath().stringByDeletingLastPathComponent;
                BOOL readable = mcmReady && BQCheckAccess(target, NO, &readError);
                NSMutableDictionary *gestalt = readable ? BQLoadGestalt(&parseError) : nil;
                BOOL parsed = [gestalt[@"CacheExtra"] isKindOfClass:NSDictionary.class];
                [checks addObject:VTCheckResult(@"Чтение CacheExtra", parsed ? @"Пройдено" : (mcmReady ? @"Недоступно" : @"Пропущено"), parsed ? [NSString stringWithFormat:@"Прочитано %lu ключей; оригинальная копия сохранена.", (unsigned long)[gestalt[@"CacheExtra"] count]] : readError ?: parseError ?: mcmReason)];

                [self progress:@"Запись в фактический системный контейнер" stage:VTStageSystemWrite checks:checks];
                BOOL writable = parsed && BQCheckAccess(target, YES, &writeError);
                BOOL restored = YES;
                if (BQGroupID().length) {
                    NSString *cache = [BQGroupRoot() stringByAppendingPathComponent:@"Library/Caches"];
                    struct stat state;
                    if (lstat(cache.fileSystemRepresentation, &state) == 0 && S_ISLNK(state.st_mode)) restored = NO;
                    if ([NSFileManager.defaultManager fileExistsAtPath:[cache stringByAppendingString:@".bqtool"]]) restored = NO;
                }
                [checks addObject:VTCheckResult(@"Запись / работоспособность пути доступа", writable && restored ? @"Пройдено" : (parsed ? @"Недоступно" : @"Пропущено"), !restored ? @"Рабочая папка группы не восстановлена; изменения блокируются." : writable ? @"В системном контейнере проверен только уникальный временный файл. Значения MobileGestalt не изменялись." : writeError ?: readError ?: mcmReason)];
                BOOL works = readable && parsed && writable && restored;
                result[@"accessChecked"] = @(mcmReady); result[@"works"] = @(works);
                result[@"read"] = @(readable); result[@"parsed"] = @(parsed); result[@"write"] = @(writable); result[@"restored"] = @(restored);
                result[@"cacheExtraKeys"] = @([gestalt[@"CacheExtra"] count]);
                NSString *posterError = nil;
                NSString *posterContainer = mcmReady ? BQFindPosterBoardContainer(&posterError) : nil;
                BOOL posterWritable = posterContainer.length && BQCheckAccess(posterContainer, YES, &posterError);
                result[@"posterWrite"] = @(posterWritable);
                result[@"posterContainer"] = posterContainer ?: @"";
                result[@"posterError"] = posterWritable ? [NSString stringWithFormat:@"Контейнер найден и пробная запись пройдена; активное хранилище: %@.", BQPosterBoardDescriptorsPath(BQPosterBoardExtensions().firstObject) ?: @"не определено"] : (posterError ?: @"PosterBoard-контейнер не найден.");

                [self progress:@"Рецепты и ключи CacheExtra" stage:VTStageRecipes checks:checks];
                for (NSDictionary *recipe in VTRecipes()) {
                    NSDictionary *state = VTRecipeState(recipe, gestalt);
                    [recipes addObject:@{@"id":recipe[@"id"], @"title":recipe[@"title"], @"keysPresent":state[@"keysPresent"], @"canEdit":@([state[@"canEdit"] boolValue] && works), @"enabled":state[@"on"], @"effectVerified":@NO, @"warning":VTRecipeWarning(recipe, gestalt)}];
                    BQLog(@"Recipe %@: keysPresent=%@ writable=%d effectVerified=NO", recipe[@"id"], state[@"keysPresent"], works);
                }
                result[@"reason"] = works ? @"MCM-доступ к MobileGestalt подтверждён: чтение CacheExtra и пробная запись пройдены. Эффект конкретного твика проверяется отдельно." : permissionError ?: localError ?: readError ?: parseError ?: writeError ?: (escapeError.length ? escapeError : mcmReason);
                result[@"restricted"] = @(!privateAllowed);
            } @catch (NSException *exception) {
                result[@"works"] = @NO; result[@"reason"] = exception.reason ?: @"Исключение ручной проверки перехвачено.";
                [checks addObject:VTCheckResult(@"Исключение", @"Ошибка", exception.reason ?: exception.name)];
                BQLog(@"Manual check exception: %@ %@\n%@", exception.name, exception.reason, exception.callStackSymbols);
            }
            result[@"checksCompleted"] = @YES; result[@"checks"] = checks; result[@"recipes"] = recipes;
            result[@"checkedAt"] = [NSISO8601DateFormatter.new stringFromDate:NSDate.date];
            result[@"duration"] = @(-started.timeIntervalSinceNow); result[@"logPath"] = BQLogPath();
            @try {
                NSError *error = nil;
                NSData *json = [NSJSONSerialization dataWithJSONObject:result options:NSJSONWritingPrettyPrinted error:&error];
                if (!json || ![json writeToFile:[BQDocuments() stringByAppendingPathComponent:@"Trac3Cape-diagnostics.json"] options:NSDataWritingAtomic error:&error]) BQLog(@"Diagnostic JSON write failed: %@", error);
                BQLog(@"CHECK_COMPLETE %@", [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding] ?: result.description);
            } @catch (NSException *exception) { BQLog(@"Result export exception: %@", exception.reason); }
            VTJournalSetStage(VTStageCheckComplete, "MANUAL_CHECK_COMPLETE: result saved; returning to idle UI");
            dispatch_async(dispatch_get_main_queue(), ^{
                self.report = result; self.running = NO; self.phase = nil;
                [NSNotificationCenter.defaultCenter postNotificationName:VTDiagnosticsChanged object:self];
            });
        }
    });
}
@end
