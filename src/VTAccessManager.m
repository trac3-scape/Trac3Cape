#import "VTAccessManager.h"
#import "BQCore.h"
#import "VTLaunchJournal.h"
#import <CoreFoundation/CoreFoundation.h>
#import <dlfcn.h>
#import <fcntl.h>
#import <unistd.h>
#import <errno.h>
#import <string.h>

static BOOL VTProbeDirectory(NSURL *directory, NSString **error) {
    if (!directory.isFileURL || !directory.path.length) {
        if (error) *error = @"Доступ к файловой системе заблокирован: рабочая директория недоступна.";
        return NO;
    }
    NSString *path = [directory.path stringByAppendingPathComponent:
        [@".trac3cape_access_" stringByAppendingString:NSUUID.UUID.UUIDString]];
    int fd = open(path.fileSystemRepresentation, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
    int failure = fd < 0 ? errno : 0;
    if (fd >= 0) {
        const char marker[] = "Trac3Cape access probe";
        char readback[sizeof(marker)] = {0};
        ssize_t count;
        do { count = write(fd, marker, sizeof(marker)); } while (count < 0 && errno == EINTR);
        if (count != sizeof(marker)) failure = count < 0 ? errno : EIO;
        if (!failure && fsync(fd) != 0) failure = errno;
        if (!failure && lseek(fd, 0, SEEK_SET) != 0) failure = errno;
        if (!failure) {
            do { count = read(fd, readback, sizeof(readback)); } while (count < 0 && errno == EINTR);
            if (count != sizeof(marker) || memcmp(marker, readback, sizeof(marker))) failure = count < 0 ? errno : EIO;
        }
        if (close(fd) != 0 && !failure) failure = errno;
        // Delete only the uniquely named file created by this probe.
        if (unlink(path.fileSystemRepresentation) != 0 && !failure) failure = errno;
    }
    if (failure) {
        NSString *reason = [NSString stringWithFormat:@"Доступ к файловой системе заблокирован: %@ (%d, %s).", directory.path, failure, strerror(failure)];
        BQLog(@"%@", reason);
        if (error) *error = reason;
        return NO;
    }
    return YES;
}

@interface VTAccessManager ()
@property (nonatomic, readwrite) BOOL checksRequested;
@property (nonatomic) BOOL permissionsPrepared;
@property (nonatomic, copy, readwrite) NSArray<NSString *> *applicationGroups;
@property (nonatomic, copy, readwrite) NSString *groupIdentifier;
@property (nonatomic, strong, readwrite) NSURL *groupURL;
@property (nonatomic, strong, readwrite) NSURL *workingURL;
@property (nonatomic, readwrite) BOOL entitlementsKnown;
@property (nonatomic, readwrite) BOOL debugAllowed;
@property (nonatomic, copy, readwrite) NSString *startupWarning;
@end

@implementation VTAccessManager
+ (instancetype)shared {
    static VTAccessManager *manager; static dispatch_once_t once;
    dispatch_once(&once, ^{ manager = [VTAccessManager new]; });
    return manager;
}
- (void)activateChecks {
    @synchronized (self) { self.checksRequested = YES; }
}
- (void)prepare {
    @synchronized (self) {
        if (self.permissionsPrepared) return;
        NSFileManager *fm = NSFileManager.defaultManager;
        self.applicationGroups = @[];
        // Install the fallback before consulting optional APIs.
        NSString *docs = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
        if (!docs.length) docs = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"];
        self.workingURL = [NSURL fileURLWithPath:docs isDirectory:YES];
        // Even an accidental getter on a menu must not start introspection.
        if (!self.checksRequested) return;
        VTJournalSetStage(VTStageSignature, "Manual check: reading the running signature through optional SecTask symbols");
        BOOL preparationCompleted = NO;
        @try {
            NSError *directoryError = nil;
            if (![fm createDirectoryAtURL:self.workingURL withIntermediateDirectories:YES attributes:nil error:&directoryError])
                BQLog(@"Documents setup failed: %@", directoryError);
            // FileManager resolves a known group; it cannot enumerate entitlements.
            void *security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW | RTLD_LOCAL);
            typedef CFTypeRef (*CreateTask)(CFAllocatorRef);
            typedef CFTypeRef (*CopyEntitlement)(CFTypeRef, CFStringRef, CFErrorRef *);
            CreateTask create = (CreateTask)dlsym(RTLD_DEFAULT, "SecTaskCreateFromSelf");
            CopyEntitlement copy = (CopyEntitlement)dlsym(RTLD_DEFAULT, "SecTaskCopyValueForEntitlement");
            if (!create && security) create = (CreateTask)dlsym(security, "SecTaskCreateFromSelf");
            if (!copy && security) copy = (CopyEntitlement)dlsym(security, "SecTaskCopyValueForEntitlement");
            CFTypeRef task = NULL, groups = NULL, debug = NULL;
            CFErrorRef groupError = NULL, debugError = NULL;
            @try {
                if (create && copy) task = create(kCFAllocatorDefault);
                if (task) {
                    groups = copy(task, CFSTR("com.apple.security.application-groups"), &groupError);
                    debug = copy(task, CFSTR("get-task-allow"), &debugError);
                    self.entitlementsKnown = groupError == NULL && debugError == NULL;
                    if (groups && CFGetTypeID(groups) == CFArrayGetTypeID()) {
                        NSMutableArray *candidates = [NSMutableArray new];
                        for (id candidate in (__bridge NSArray *)groups) {
                            if ([candidate isKindOfClass:NSString.class] && [candidate length] &&
                                [candidate rangeOfString:@"*"].location == NSNotFound && ![candidates containsObject:candidate])
                                [candidates addObject:candidate];
                        }
                        self.applicationGroups = candidates;
                    }
                    self.debugAllowed = debug && !debugError && CFGetTypeID(debug) == CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)debug);
                } else BQLog(@"Signature introspection unavailable; Documents and restricted mode selected");
            } @finally {
                if (groups) CFRelease(groups);
                if (debug) CFRelease(debug);
                if (task) CFRelease(task);
                if (groupError) CFRelease(groupError);
                if (debugError) CFRelease(debugError);
                if (security) dlclose(security);
            }
            for (NSString *identifier in self.applicationGroups) {
                @try {
                    VTJournalSetStage(VTStageAppGroups, "Manual check: resolving an entitled App Group and probing its directory");
                    NSURL *url = [fm containerURLForSecurityApplicationGroupIdentifier:identifier];
                    if (VTProbeDirectory(url, NULL)) {
                        self.groupIdentifier = identifier;
                        self.groupURL = url;
                        self.workingURL = url;
                        break;
                    }
                    BQLog(@"App Group rejected: %@", identifier);
                } @catch (NSException *exception) {
                    BQLog(@"App Group %@ exception: %@", identifier, exception.reason);
                }
            }
            preparationCompleted = YES;
        } @catch (NSException *exception) {
            self.debugAllowed = NO;
            BQLog(@"Access preparation exception: %@", exception.reason);
        }
        if (!preparationCompleted) return;
        NSString *writeError = nil;
        VTJournalSetStage(VTStageWorkingDirectory, "Manual check: testing the selected working directory");
        VTProbeDirectory(self.workingURL, &writeError);
        // get-task-allow controls debugger attachment, not MCM sandbox extensions.
        // Missing it is useful signing information, but cannot decide whether a
        // private query or a verified file operation will succeed on this device.
        NSString *debugWarning = self.debugAllowed ? nil : @"get-task-allow отсутствует: отладка процесса недоступна. Доступ MCM определяется отдельной проверкой чтения и записи на устройстве.";
        self.startupWarning = writeError && debugWarning ? [debugWarning stringByAppendingFormat:@"\n\n%@", writeError] : writeError ?: debugWarning;
        BQLog(@"Access: signatureKnown=%d get-task-allow=%d groups=%@ selected=%@ work=%@", self.entitlementsKnown, self.debugAllowed, self.applicationGroups, self.groupIdentifier ?: @"Documents", self.workingURL.path);
        self.permissionsPrepared = YES;
    }
}
- (BOOL)checkWorkingDirectory:(NSString **)error {
    [self prepare];
    @try { return VTProbeDirectory(self.workingURL, error); }
    @catch (NSException *exception) {
        if (error) *error = @"Доступ к файловой системе заблокирован.";
        BQLog(@"Working directory probe exception: %@", exception.reason);
        return NO;
    }
}
- (BOOL)allowPrivateOperations:(NSString **)error {
    [self prepare];
    if (!self.checksRequested) {
        if (error) *error = @"Сначала откройте вкладку «Проверка» и нажмите «Проверить работоспособность».";
        return NO;
    }
    // This gates only the explicit user action. A debugger entitlement neither
    // grants MCM extensions nor proves that the target container is accessible.
    // BQCore checks symbols, token consumption, and actual target I/O separately.
    return YES;
}
@end
