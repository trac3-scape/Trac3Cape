#include "VTLaunchJournal.h"
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <time.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <signal.h>
#ifdef __APPLE__
#include <sys/ucontext.h>
#endif
#ifdef _WIN32
#include <direct.h>
#include <io.h>
#define VT_MKDIR(path) _mkdir(path)
#define fsync _commit
#ifndef O_CLOEXEC
#define O_CLOEXEC 0
#endif
#else
#define VT_MKDIR(path) mkdir(path, 0700)
#endif

static int vtJournalFD = -1;
static char vtJournalFile[4096];
static char vtPreviousFile[4096];
static char vtActiveMarker[4096];
static volatile sig_atomic_t vtCurrentStage = VTStageLoader;

static void vtWriteAll(int fd, const char *bytes, size_t count) {
    if (fd < 0) return;
    while (count) {
        ssize_t written = write(fd, bytes, count);
        if (written < 0 && errno == EINTR) continue;
        if (written <= 0) return;
        bytes += written; count -= (size_t)written;
    }
}
void VTJournalWrite(const char *message) {
    char line[8192];
    time_t now = time(NULL);
    struct tm utc;
    char timestamp[40] = "time-unavailable";
#ifdef _WIN32
    if (gmtime_s(&utc, &now) == 0)
#else
    if (gmtime_r(&now, &utc))
#endif
        strftime(timestamp, sizeof(timestamp), "%Y-%m-%dT%H:%M:%SZ", &utc);
    int count = snprintf(line, sizeof(line), "[%s] pid=%ld stage=%d %s\n", timestamp, (long)getpid(), (int)vtCurrentStage, message ? message : "(null)");
    if (count <= 0) return;
    size_t length = (size_t)count < sizeof(line) ? (size_t)count : sizeof(line) - 1;
    vtWriteAll(vtJournalFD, line, length);
    if (vtJournalFD >= 0) fsync(vtJournalFD);
    vtWriteAll(STDERR_FILENO, line, length);
}
void VTJournalSetStage(enum VTJournalStage stage, const char *description) {
    vtCurrentStage = stage;
    VTJournalWrite(description);
}
const char *VTJournalPath(void) { return vtJournalFile; }
const char *VTJournalPreviousPath(void) { return vtPreviousFile; }

void VTJournalBeginAt(const char *documentsDirectory) {
    if (vtJournalFD >= 0 || !documentsDirectory || !*documentsDirectory) return;
    char directory[4096], previousName[256] = {0}, filename[128];
    if (snprintf(directory, sizeof(directory), "%s/Trac3Cape-logs", documentsDirectory) >= sizeof(directory)) return;
    VT_MKDIR(documentsDirectory);
    VT_MKDIR(directory);
    if (snprintf(vtActiveMarker, sizeof(vtActiveMarker), "%s/.active-launch", directory) >= sizeof(vtActiveMarker)) return;
    int prior = open(vtActiveMarker, O_RDONLY | O_CLOEXEC);
    if (prior >= 0) {
        ssize_t count = read(prior, previousName, sizeof(previousName) - 1);
        close(prior);
        if (count > 0) previousName[count] = '\0';
        if (strncmp(previousName, "launch-", 7) == 0 && !strchr(previousName, '/') && !strchr(previousName, '\\') && !strstr(previousName, ".."))
            snprintf(vtPreviousFile, sizeof(vtPreviousFile), "%s/%s", directory, previousName);
    }
    time_t now = time(NULL);
    snprintf(filename, sizeof(filename), "launch-%lld-%ld.txt", (long long)now, (long)getpid());
    if (snprintf(vtJournalFile, sizeof(vtJournalFile), "%s/%s", directory, filename) >= sizeof(vtJournalFile)) return;
    vtJournalFD = open(vtJournalFile, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0600);
    if (vtJournalFD < 0) {
        char failure[256]; snprintf(failure, sizeof(failure), "TXT journal open failed errno=%d (%s)", errno, strerror(errno));
        VTJournalWrite(failure); return;
    }
    VTJournalWrite("PROCESS_START: native TXT journal opened before main; UTC timestamps; no Foundation, App Groups or private frameworks");
    if (*vtPreviousFile) {
        VTJournalWrite("PREVIOUS_SESSION_WITHOUT_CLEAN_EXIT: previous TXT contains the last completed stage. Possible crash, force quit, watchdog, SIGKILL or normal background eviction; exact cause needs the iOS Analytics report.");
        int previousFD = open(vtPreviousFile, O_WRONLY | O_APPEND | O_CLOEXEC);
        if (previousFD >= 0) {
            char note[512];
            int count = snprintf(note, sizeof(note), "\n[next-launch unix=%lld] Previous process ended without termination callback. Cause unavailable in-process; see recorded exception/signal or iOS Analytics. Next journal: %s\n", (long long)now, filename);
            if (count > 0) vtWriteAll(previousFD, note, (size_t)count < sizeof(note) ? (size_t)count : sizeof(note) - 1);
            fsync(previousFD); close(previousFD);
        }
    }
    int marker = open(vtActiveMarker, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
    if (marker >= 0) { vtWriteAll(marker, filename, strlen(filename)); fsync(marker); close(marker); }
    else VTJournalWrite("Could not persist active-launch marker; incomplete-session detection unavailable");
}
void VTJournalCleanExit(void) {
    VTJournalWrite("APPLICATION_TERMINATION_CALLBACK: clean exit recorded");
    if (*vtActiveMarker) unlink(vtActiveMarker);
}

#ifndef _WIN32
// Fatal-signal path uses only bounded stack buffers and async-signal-safe calls.
static char vtSignalStack[65536];
static char *vtAppendText(char *cursor, const char *text) {
    while (*text) *cursor++ = *text++;
    return cursor;
}
static char *vtAppendNumber(char *cursor, uint64_t value, unsigned base) {
    char digits[32]; size_t count = 0;
    do { digits[count++] = "0123456789abcdef"[value % base]; value /= base; } while (value && count < sizeof(digits));
    while (count) *cursor++ = digits[--count];
    return cursor;
}
static void vtFatalSignal(int number, siginfo_t *info, void *context) {
    char buffer[512]; char *cursor = buffer;
    struct timespec now = {0}; clock_gettime(CLOCK_REALTIME, &now);
    cursor = vtAppendText(cursor, "\nFATAL_SIGNAL unix="); cursor = vtAppendNumber(cursor, (uint64_t)now.tv_sec, 10);
    cursor = vtAppendText(cursor, " signal="); cursor = vtAppendNumber(cursor, (unsigned)number, 10);
    cursor = vtAppendText(cursor, " stage="); cursor = vtAppendNumber(cursor, (unsigned)vtCurrentStage, 10);
    cursor = vtAppendText(cursor, " fault_address=0x"); cursor = vtAppendNumber(cursor, (uintptr_t)(info ? info->si_addr : NULL), 16);
#if defined(__APPLE__) && defined(__aarch64__)
    ucontext_t *state = context;
    if (state && state->uc_mcontext) {
        cursor = vtAppendText(cursor, " pc=0x"); cursor = vtAppendNumber(cursor, state->uc_mcontext->__ss.__pc, 16);
        cursor = vtAppendText(cursor, " lr=0x"); cursor = vtAppendNumber(cursor, state->uc_mcontext->__ss.__lr, 16);
        cursor = vtAppendText(cursor, " sp=0x"); cursor = vtAppendNumber(cursor, state->uc_mcontext->__ss.__sp, 16);
    }
#else
    (void)context;
#endif
    cursor = vtAppendText(cursor, "\nSignal re-raised for the system crash report.\n");
    vtWriteAll(vtJournalFD, buffer, (size_t)(cursor - buffer));
    if (vtJournalFD >= 0) fsync(vtJournalFD);
    vtWriteAll(STDERR_FILENO, buffer, (size_t)(cursor - buffer));
    // SA_RESETHAND restored the default disposition; preserve the fatal signal.
    sigset_t unblocked; sigemptyset(&unblocked); sigaddset(&unblocked, number);
    sigprocmask(SIG_UNBLOCK, &unblocked, NULL);
    kill(getpid(), number);
    _exit(128 + number);
}
void VTJournalInstallSignals(void) {
    stack_t alternate = {.ss_sp = vtSignalStack, .ss_size = sizeof(vtSignalStack), .ss_flags = 0};
    sigaltstack(&alternate, NULL);
    const int signals[] = {SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGTRAP};
    struct sigaction action; memset(&action, 0, sizeof(action));
    action.sa_sigaction = vtFatalSignal; action.sa_flags = SA_SIGINFO | SA_ONSTACK | SA_RESETHAND;
    sigemptyset(&action.sa_mask);
    for (size_t index = 0; index < sizeof(signals) / sizeof(signals[0]); index++) sigaction(signals[index], &action, NULL);
}
#else
void VTJournalInstallSignals(void) {}
#endif

#ifndef VT_JOURNAL_TEST
__attribute__((constructor)) static void vtEarliestJournal(void) {
    const char *homeDirectory = getenv("HOME");
    char documents[4096];
    if (homeDirectory && snprintf(documents, sizeof(documents), "%s/Documents", homeDirectory) < sizeof(documents))
        VTJournalBeginAt(documents);
    VTJournalInstallSignals();
}
#endif
