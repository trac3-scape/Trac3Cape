#import "VTSigningInfo.h"
#import "VTAccessManager.h"
#import "VTLaunchJournal.h"
#import <CoreFoundation/CoreFoundation.h>
#import <dlfcn.h>

NSDictionary *VTReadSigningInfo(void) {
    VTJournalSetStage(VTStageSignature, "Manual check: inspecting embedded provisioning metadata and allowed certificate subjects");
    NSMutableDictionary *result = [@{@"profilePresent":@NO, @"profileParsed":@NO, @"cryptographicVerification":@NO, @"debugAllowed":@(VTAccessManager.shared.debugAllowed), @"entitlementsKnown":@(VTAccessManager.shared.entitlementsKnown), @"applicationGroups":VTAccessManager.shared.applicationGroups ?: @[], @"certificateSubjects":@[]} mutableCopy];
    @try {
        NSString *path = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"embedded.mobileprovision"];
        NSNumber *size = nil;
        [[NSURL fileURLWithPath:path] getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
        if (!size || size.unsignedLongLongValue > 4 * 1024 * 1024) {
            result[@"reason"] = @"Профиль не встроен или его размер недопустим. Права определяются по подписи процесса.";
            return result;
        }
        NSData *data = [NSData dataWithContentsOfFile:path options:0 error:nil];
        result[@"profilePresent"] = @(data.length > 0);
        NSData *begin = [@"<plist" dataUsingEncoding:NSUTF8StringEncoding], *end = [@"</plist>" dataUsingEncoding:NSUTF8StringEncoding];
        NSRange start = [data rangeOfData:begin options:0 range:NSMakeRange(0, data.length)];
        if (start.location == NSNotFound) { result[@"reason"] = @"Метаданные профиля не распознаны; это не означает недействительную подпись."; return result; }
        NSRange finish = [data rangeOfData:end options:0 range:NSMakeRange(start.location, data.length - start.location)];
        if (finish.location == NSNotFound) { result[@"reason"] = @"Встроенный профиль не содержит завершённый plist."; return result; }
        NSData *xml = [data subdataWithRange:NSMakeRange(start.location, NSMaxRange(finish) - start.location)];
        id parsed = [NSPropertyListSerialization propertyListWithData:xml options:0 format:NULL error:nil];
        if (![parsed isKindOfClass:NSDictionary.class]) { result[@"reason"] = @"Не удалось разобрать метаданные профиля."; return result; }
        NSDictionary *profile = parsed;
        result[@"profileParsed"] = @YES;
        result[@"profileName"] = [profile[@"Name"] isKindOfClass:NSString.class] ? profile[@"Name"] : @"Без имени";
        NSDictionary *entitlements = [profile[@"Entitlements"] isKindOfClass:NSDictionary.class] ? profile[@"Entitlements"] : @{};
        NSArray *devices = [profile[@"ProvisionedDevices"] isKindOfClass:NSArray.class] ? profile[@"ProvisionedDevices"] : @[];
        BOOL development = [entitlements[@"get-task-allow"] respondsToSelector:@selector(boolValue)] && [entitlements[@"get-task-allow"] boolValue];
        BOOL allDevices = [profile[@"ProvisionsAllDevices"] respondsToSelector:@selector(boolValue)] && [profile[@"ProvisionsAllDevices"] boolValue];
        result[@"kind"] = allDevices ? @"Enterprise" : devices.count ? (development ? @"Developer" : @"Ad Hoc") : @"Distribution / неизвестный тип";
        result[@"profileDebugAllowed"] = @(development);
        NSDate *expiry = [profile[@"ExpirationDate"] isKindOfClass:NSDate.class] ? profile[@"ExpirationDate"] : nil;
        result[@"expiryKnown"] = @(expiry != nil);
        result[@"expired"] = @(expiry && [expiry compare:NSDate.date] != NSOrderedDescending);
        if (expiry) result[@"expiresAt"] = [NSISO8601DateFormatter.new stringFromDate:expiry];
        NSArray *certificates = [profile[@"DeveloperCertificates"] isKindOfClass:NSArray.class] ? profile[@"DeveloperCertificates"] : @[];
        NSMutableArray *subjects = [NSMutableArray new];
        void *security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW | RTLD_LOCAL);
        @try {
            typedef CFTypeRef (*CertificateCreate)(CFAllocatorRef, CFDataRef);
            typedef CFStringRef (*CertificateSubject)(CFTypeRef);
            CertificateCreate create = security ? (CertificateCreate)dlsym(security, "SecCertificateCreateWithData") : NULL;
            CertificateSubject subject = security ? (CertificateSubject)dlsym(security, "SecCertificateCopySubjectSummary") : NULL;
            if (create && subject) for (id bytes in certificates) {
                if (![bytes isKindOfClass:NSData.class]) continue;
                CFTypeRef certificate = NULL; CFStringRef name = NULL;
                @try {
                    certificate = create(kCFAllocatorDefault, (__bridge CFDataRef)bytes);
                    if (certificate) name = subject(certificate);
                    if (name) [subjects addObject:(__bridge NSString *)name];
                } @finally { if (name) CFRelease(name); if (certificate) CFRelease(certificate); }
            }
        } @finally { if (security) dlclose(security); }
        result[@"certificateSubjects"] = subjects;
        result[@"reason"] = @"Тип и срок относятся к встроенному профилю. Показаны разрешённые сертификаты; действительность цепочки и отзыв сертификата здесь не подтверждаются.";
    } @catch (NSException *exception) {
        result[@"reason"] = exception.reason ?: @"Ошибка чтения метаданных подписи.";
        VTJournalWrite("Signing metadata exception was caught");
    }
    return result;
}
