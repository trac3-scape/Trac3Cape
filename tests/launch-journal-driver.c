#include "../src/VTLaunchJournal.h"
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <signal.h>

int main(int argc, char **argv) {
    if (argc != 3) return 2;
    VTJournalBeginAt(argv[1]);
    VTJournalInstallSignals();
    VTJournalSetStage(VTStageCacheExtra, "TEST_OPERATION: persisted before abrupt termination");
    printf("%s\n", VTJournalPath()); fflush(stdout);
    if (!strcmp(argv[2], "unclean")) _exit(9);
    if (!strcmp(argv[2], "signal")) raise(SIGABRT);
    VTJournalCleanExit();
    return 0;
}
