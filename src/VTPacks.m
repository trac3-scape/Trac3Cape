#import "VTPacks.h"
#import "BQCore.h"
#import "VTDiagnostics.h"
#import "VTRecipes.h"
#import <CommonCrypto/CommonDigest.h>

NSString *VTSHA256(NSData *data) {
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *result = [NSMutableString new];
    for (unsigned i = 0; i < sizeof(digest); i++) [result appendFormat:@"%02x", digest[i]];
    return result;
}
static NSString *VTDirectory(NSString *name) {
    NSString *dir = [BQDocuments() stringByAppendingPathComponent:name];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}
NSString *VTPacksDirectory(void) { return VTDirectory(@"Packs"); }
static BOOL VTFail(NSString **error, NSString *message) { if (error) *error = message; return NO; }
static BOOL VTString(id value) { return [value isKindOfClass:NSString.class] && [value length] > 0; }
static BOOL VTRelativePath(NSString *value) {
    if (!VTString(value) || value.isAbsolutePath || [value containsString:@"\\"] || [value rangeOfString:[NSString stringWithFormat:@"%C", (unichar)0]].location != NSNotFound) return NO;
    for (NSString *part in [value componentsSeparatedByString:@"/"]) if (!part.length || [part isEqual:@"."] || [part isEqual:@".."]) return NO;
    return YES;
}
static BOOL VTContainerPath(NSString *value) {
    if ([value isEqual:@"@self"]) return YES;
    if (!VTString(value)) return NO;
    for (NSString *root in BQContainerRoots()) {
        NSString *prefix = [root stringByAppendingString:@"/"];
        if ([value hasPrefix:prefix]) {
            NSString *leaf = [value substringFromIndex:prefix.length];
            return VTRelativePath(leaf) && ![leaf containsString:@"/"];
        }
    }
    return NO;
}
static NSString *VTResolveContainer(NSString *path) { return [path isEqual:@"@self"] ? NSHomeDirectory() : path; }
static BOOL VTValidatePack(NSDictionary *pack, NSString **error) {
    if ([pack isKindOfClass:NSDictionary.class] && [pack[@"schemaVersion"] isKindOfClass:NSNumber.class] && [pack[@"schemaVersion"] integerValue] == 2) {
        if (!VTString(pack[@"name"]) || !VTString(pack[@"module"]) || !VTString(pack[@"recipeID"])) return VTFail(error, @"В пакете отсутствует рецепт или название.");
        for (NSDictionary *recipe in VTRecipes()) if ([recipe[@"id"] isEqual:pack[@"recipeID"]] && [recipe[@"modules"] containsObject:pack[@"module"]]) return YES;
        return VTFail(error, @"Этот готовый рецепт отсутствует в текущей версии приложения.");
    }
    if (![pack isKindOfClass:NSDictionary.class] || ![pack[@"schemaVersion"] isKindOfClass:NSNumber.class] || [pack[@"schemaVersion"] integerValue] != 1) return VTFail(error, @"Неподдерживаемый формат пакета: нужен schemaVersion 1.");
    if (!VTString(pack[@"name"]) || !VTString(pack[@"module"])) return VTFail(error, @"В пакете отсутствует название или модуль.");
    NSArray *operations = pack[@"operations"];
    if (![operations isKindOfClass:NSArray.class] || operations.count == 0 || operations.count > 32) return VTFail(error, @"Пакет должен содержать от 1 до 32 изменений.");
    NSRegularExpression *hash = [NSRegularExpression regularExpressionWithPattern:@"^[a-f0-9]{64}$" options:0 error:nil];
    NSMutableSet *targets = [NSMutableSet new];
    NSUInteger total = 0;
    for (id object in operations) {
        if (![object isKindOfClass:NSDictionary.class]) return VTFail(error, @"Некорректная операция.");
        NSDictionary *op = object;
        if (!VTContainerPath(op[@"container"]) || !VTRelativePath(op[@"path"])) return VTFail(error, @"Цель должна находиться внутри известного MCM-контейнера.");
        NSString *key = [NSString stringWithFormat:@"%@/%@", op[@"container"], op[@"path"]];
        if ([targets containsObject:key]) return VTFail(error, @"Один файл указан в пакете несколько раз.");
        [targets addObject:key];
        if (!VTString(op[@"expectedSHA256"]) || [hash numberOfMatchesInString:op[@"expectedSHA256"] options:0 range:NSMakeRange(0, [op[@"expectedSHA256"] length])] != 1) return VTFail(error, @"Для каждого файла требуется SHA-256 исходника.");
        if (![op[@"dataBase64"] isKindOfClass:NSString.class]) return VTFail(error, @"Не заданы данные замены.");
        NSData *replacement = [[NSData alloc] initWithBase64EncodedString:op[@"dataBase64"] options:0];
        if (!replacement || replacement.length > 8 * 1024 * 1024) return VTFail(error, @"Данные замены некорректны или превышают 8 МБ.");
        total += replacement.length;
        if (total > 20 * 1024 * 1024) return VTFail(error, @"Размер изменений превышает 20 МБ.");
    }
    for (NSString *constraint in @[@"models", @"builds"]) {
        id values = pack[constraint];
        if (values && (![values isKindOfClass:NSArray.class] || [values count] == 0)) return VTFail(error, @"Некорректные ограничения совместимости.");
        for (id value in values) if (!VTString(value)) return VTFail(error, @"Ограничение совместимости должно быть строкой.");
    }
    return YES;
}
static BOOL VTWriteJSON(NSDictionary *object, NSString *path, NSString **error) {
    NSError *e = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:NSJSONWritingPrettyPrinted error:&e];
    BOOL ok = data && [data writeToFile:path options:NSDataWritingAtomic error:&e];
    return ok ?: VTFail(error, e.localizedDescription ?: @"Не удалось сохранить журнал изменений.");
}
NSDictionary *VTImportPack(NSData *data, NSString **error) {
    if (data.length > 30 * 1024 * 1024) { VTFail(error, @"Пакет превышает 30 МБ."); return nil; }
    NSError *e = nil;
    id pack = [NSJSONSerialization JSONObjectWithData:data options:0 error:&e];
    if (!VTValidatePack(pack, error)) return nil;
    NSString *filename = [[VTSHA256(data) substringToIndex:20] stringByAppendingPathExtension:@"json"];
    NSString *path = [VTPacksDirectory() stringByAppendingPathComponent:filename];
    if (!VTWriteJSON(pack, path, error)) return nil;
    NSMutableDictionary *result = [pack mutableCopy]; result[@"localPath"] = path; return result;
}
NSArray<NSDictionary *> *VTInstalledPacks(NSString *module) {
    NSMutableArray *items = [NSMutableArray new];
    NSString *bundled = [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"RecipePacks"];
    for (NSDictionary *recipe in VTRecipes()) {
        if (module.length && ![recipe[@"modules"] containsObject:module]) continue;
        NSString *path = [bundled stringByAppendingPathComponent:[recipe[@"id"] stringByAppendingPathExtension:@"json"]];
        NSDictionary *pack = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:path] ?: NSData.data options:0 error:nil];
        if (!VTValidatePack(pack, NULL)) continue;
        NSMutableDictionary *entry = [pack mutableCopy]; entry[@"localPath"] = path; entry[@"bundled"] = @YES; [items addObject:entry];
    }
    for (NSString *filename in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:VTPacksDirectory() error:nil]) {
        if (![filename.pathExtension isEqual:@"json"]) continue;
        NSString *path = [VTPacksDirectory() stringByAppendingPathComponent:filename];
        NSDictionary *pack = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:path] ?: NSData.data options:0 error:nil];
        if (!VTValidatePack(pack, NULL) || (module.length && ![pack[@"module"] isEqual:module])) continue;
        NSMutableDictionary *entry = [pack mutableCopy]; entry[@"localPath"] = path; [items addObject:entry];
    }
    [items sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]]; }];
    return items;
}
NSDictionary *VTPreparePack(NSDictionary *pack, NSString **error) {
    if (!VTValidatePack(pack, error)) return nil;
    if ([pack[@"schemaVersion"] integerValue] == 2) {
        NSDictionary *selected = nil;
        for (NSDictionary *recipe in VTRecipes()) if ([recipe[@"id"] isEqual:pack[@"recipeID"]]) { selected = recipe; break; }
        if (!selected || NSProcessInfo.processInfo.operatingSystemVersion.majorVersion < [selected[@"minOS"] integerValue]) { VTFail(error, @"Версия iOS ниже требуемой рецептом."); return nil; }
        if (!BQLoadGestalt(error)) return nil;
        NSString *container = BQMobileGestaltPath().stringByDeletingLastPathComponent.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
        NSString *relative = @"Library/Caches/com.apple.MobileGestalt.plist";
        NSData *before = BQReadPath(container, relative, error);
        id live = before ? [NSPropertyListSerialization propertyListWithData:before options:NSPropertyListMutableContainersAndLeaves format:NULL error:nil] : nil;
        if (![live isKindOfClass:NSMutableDictionary.class] || ![live[@"CacheExtra"] isKindOfClass:NSDictionary.class]) { VTFail(error, @"MobileGestalt недоступен или повреждён."); return nil; }
        NSMutableDictionary *extra = [live[@"CacheExtra"] mutableCopy]; [extra addEntriesFromDictionary:selected[@"values"]]; live[@"CacheExtra"] = extra;
        NSData *after = [NSPropertyListSerialization dataWithPropertyList:live format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
        if (!after) { VTFail(error, @"Рецепт не удалось сериализовать."); return nil; }
        NSMutableDictionary *generated = [VTMakeFilePack(pack[@"name"], container, relative, before, after) mutableCopy]; generated[@"module"] = pack[@"module"];
        NSDictionary *prepared = VTPreparePack(generated, error);
        if (!prepared) return nil;
        return @{@"pack":pack, @"operations":prepared[@"operations"]};
    }
    if (pack[@"models"] && ![pack[@"models"] containsObject:VTDeviceModel()]) { VTFail(error, @"Пакет не предназначен для этой модели iPhone."); return nil; }
    if (pack[@"builds"] && ![pack[@"builds"] containsObject:VTOSBuild()]) { VTFail(error, @"Пакет не предназначен для этой сборки iOS."); return nil; }
    NSMutableArray *prepared = [NSMutableArray new];
    NSUInteger totalOriginal = 0;
    for (NSDictionary *op in pack[@"operations"]) {
        NSString *container = VTResolveContainer(op[@"container"]);
        NSDictionary *stat = BQStatPath(container, op[@"path"], error);
        if (!stat || [stat[@"isDir"] boolValue] || [stat[@"size"] unsignedLongLongValue] > 8 * 1024 * 1024) { VTFail(error, @"Целевой файл отсутствует, является папкой или превышает 8 МБ."); return nil; }
        NSData *original = BQReadPath(container, op[@"path"], error);
        if (!original) return nil;
        totalOriginal += original.length;
        if (totalOriginal > 20 * 1024 * 1024) { VTFail(error, @"Исходные файлы превышают 20 МБ."); return nil; }
        if (![VTSHA256(original) isEqual:op[@"expectedSHA256"]]) { VTFail(error, [NSString stringWithFormat:@"Исходник %@ отличается от ожидаемого. Этот пакет сейчас несовместим.", op[@"path"]]); return nil; }
        NSData *replacement = [[NSData alloc] initWithBase64EncodedString:op[@"dataBase64"] options:0];
        [prepared addObject:@{@"container":container, @"path":op[@"path"], @"before":original, @"after":replacement, @"beforeSHA256":VTSHA256(original), @"afterSHA256":VTSHA256(replacement)}];
    }
    return @{@"pack":pack, @"operations":prepared};
}
static BOOL VTRollbackEntries(NSArray *entries, NSString *dir, BOOL checkCurrent, NSString **error) {
    BOOL complete = YES; NSMutableArray *failures = [NSMutableArray new];
    for (NSDictionary *entry in [entries reverseObjectEnumerator]) {
        NSData *original = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:entry[@"backup"]]];
        NSData *current = BQReadPath(entry[@"container"], entry[@"path"], NULL);
        if (current && [VTSHA256(current) isEqual:entry[@"beforeSHA256"]]) continue;
        if (!original || ![VTSHA256(original) isEqual:entry[@"beforeSHA256"]] || (checkCurrent && (!current || ![VTSHA256(current) isEqual:entry[@"afterSHA256"]]))) {
            complete = NO; [failures addObject:[NSString stringWithFormat:@"%@: файл изменён или копия повреждена", entry[@"path"]]]; continue;
        }
        NSString *writeError = nil;
        BOOL ok = BQWritePath(entry[@"container"], entry[@"path"], original, &writeError);
        NSData *verified = ok ? BQReadPath(entry[@"container"], entry[@"path"], &writeError) : nil;
        if (!verified || ![verified isEqualToData:original]) { complete = NO; [failures addObject:writeError ?: entry[@"path"]]; }
    }
    if (!complete) VTFail(error, [failures componentsJoinedByString:@"\n"]);
    return complete;
}
BOOL VTApplyPack(NSDictionary *pack, NSString **receiptPath, NSString **error) {
    NSDictionary *prepared = VTPreparePack(pack, error); if (!prepared) return NO;
    NSString *dir = [VTDirectory(@"Backups") stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    NSError *e = nil;
    if (![[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:&e]) return VTFail(error, e.localizedDescription);
    NSMutableArray *entries = [NSMutableArray new]; NSUInteger index = 0;
    for (NSDictionary *op in prepared[@"operations"]) {
        NSString *filename = [NSString stringWithFormat:@"%lu.bin", (unsigned long)index++];
        if (![op[@"before"] writeToFile:[dir stringByAppendingPathComponent:filename] options:NSDataWritingAtomic error:&e]) return VTFail(error, e.localizedDescription);
        [entries addObject:@{@"container":op[@"container"], @"path":op[@"path"], @"backup":filename, @"beforeSHA256":op[@"beforeSHA256"], @"afterSHA256":op[@"afterSHA256"]}];
    }
    NSString *receipt = [dir stringByAppendingPathComponent:@"receipt.json"];
    NSMutableDictionary *journal = [@{@"schemaVersion":@1, @"name":pack[@"name"], @"module":pack[@"module"], @"createdAt":[NSISO8601DateFormatter.new stringFromDate:NSDate.date], @"model":VTDeviceModel(), @"build":VTOSBuild(), @"state":@"prepared", @"operations":entries} mutableCopy];
    journal[@"recoveryTracked"] = @YES;
    if (!VTWriteJSON(journal, receipt, error)) return NO;
    if (receiptPath) *receiptPath = receipt;
    NSMutableArray *attempted = [NSMutableArray new];
    for (NSUInteger i = 0; i < entries.count; i++) {
        NSDictionary *op = prepared[@"operations"][i];
        NSData *current = BQReadPath(op[@"container"], op[@"path"], error);
        if (!current || ![VTSHA256(current) isEqual:op[@"beforeSHA256"]]) { VTFail(error, @"Файл изменился после проверки совместимости."); goto rollback; }
        journal[@"state"] = @"applying"; journal[@"attempted"] = @(i + 1);
        if (!VTWriteJSON(journal, receipt, error)) goto rollback;
        [attempted addObject:entries[i]];
        if (!BQWritePath(op[@"container"], op[@"path"], op[@"after"], error)) goto rollback;
        NSData *verify = BQReadPath(op[@"container"], op[@"path"], error);
        if (!verify || ![verify isEqualToData:op[@"after"]]) { VTFail(error, @"Повторное чтение не подтвердило запись."); goto rollback; }
    }
    journal[@"state"] = @"applied";
    if (!VTWriteJSON(journal, receipt, error)) goto rollback;
    BQLog(@"Trac3Cape pack applied: %@ | receipt %@", pack[@"name"], receipt); return YES;
rollback: {
    NSString *failure = error ? *error : nil, *restoreError = nil;
    BOOL restored = VTRollbackEntries(attempted, dir, NO, &restoreError);
    journal[@"state"] = restored ? @"rolledBack" : @"rollbackFailed";
    journal[@"error"] = failure ?: @"Ошибка применения";
    VTWriteJSON(journal, receipt, NULL);
    BQLog(@"Trac3Cape pack failed: %@ | rollback=%d %@", pack[@"name"], restored, restoreError ?: @"");
    return VTFail(error, [NSString stringWithFormat:@"%@\n%@", failure ?: @"Ошибка применения", restored ? @"Исходные файлы восстановлены." : restoreError ?: @"Откат не завершён; сохранён журнал восстановления."]);
}}
NSArray<NSDictionary *> *VTReceipts(void) {
    NSMutableArray *result = [NSMutableArray new]; NSString *dir = VTDirectory(@"Backups");
    for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil]) {
        NSString *path = [[dir stringByAppendingPathComponent:name] stringByAppendingPathComponent:@"receipt.json"];
        NSDictionary *receipt = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:path] ?: NSData.data options:0 error:nil];
        if (![receipt isKindOfClass:NSDictionary.class] || ![receipt[@"operations"] isKindOfClass:NSArray.class] || ![receipt[@"name"] isKindOfClass:NSString.class] || ![receipt[@"createdAt"] isKindOfClass:NSString.class] || ![receipt[@"state"] isKindOfClass:NSString.class]) continue;
        NSMutableDictionary *entry = [receipt mutableCopy]; entry[@"localPath"] = path; [result addObject:entry];
    }
    [result sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [b[@"createdAt"] compare:a[@"createdAt"]]; }]; return result;
}
BOOL VTRestoreReceipt(NSString *path, NSString **error) {
    NSString *root = VTDirectory(@"Backups").stringByStandardizingPath;
    NSString *dir = path.stringByDeletingLastPathComponent.stringByStandardizingPath;
    if (![dir.stringByDeletingLastPathComponent isEqual:root] || ![path isEqual:[dir stringByAppendingPathComponent:@"receipt.json"]]) return VTFail(error, @"Некорректный путь копии.");
    NSMutableDictionary *receipt = [[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:path] ?: NSData.data options:0 error:nil] mutableCopy];
    if (![receipt isKindOfClass:NSMutableDictionary.class] || ![receipt[@"operations"] isKindOfClass:NSArray.class] || ![receipt[@"model"] isEqual:VTDeviceModel()] || ![receipt[@"build"] isEqual:VTOSBuild()]) return VTFail(error, @"Журнал копии повреждён или создан на другой сборке iOS.");
    for (NSDictionary *entry in receipt[@"operations"]) {
        if (![entry isKindOfClass:NSDictionary.class] || !(VTContainerPath(entry[@"container"]) || [entry[@"container"] isEqual:NSHomeDirectory()]) || !VTRelativePath(entry[@"path"]) || !VTRelativePath(entry[@"backup"]) || [entry[@"backup"] containsString:@"/"]) return VTFail(error, @"Журнал содержит некорректную цель.");
    }
    if (!VTRollbackEntries(receipt[@"operations"], path.stringByDeletingLastPathComponent, YES, error)) return NO;
    receipt[@"state"] = @"restored"; return VTWriteJSON(receipt, path, error);
}
NSDictionary *VTMakeFilePack(NSString *name, NSString *container, NSString *relativePath, NSData *original, NSData *replacement) {
    return @{@"schemaVersion":@1, @"name":name, @"module":@"custom", @"models":@[VTDeviceModel()], @"builds":@[VTOSBuild()], @"operations":@[@{@"container":container, @"path":relativePath, @"expectedSHA256":VTSHA256(original), @"dataBase64":[replacement base64EncodedStringWithOptions:0]}]};
}
