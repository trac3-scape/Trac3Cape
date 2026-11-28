#pragma once
#include <stddef.h>

// C-only API: safe to use before UIKit and independent of App Groups.
enum VTJournalStage {
    VTStageLoader = 1, VTStageMain, VTStageApplication, VTStageScene,
    VTStageMenu, VTStageVisible, VTStageActive, VTStageBackground,
    VTStageManualCheck = 20, VTStageSignature, VTStageAppGroups,
    VTStageWorkingDirectory, VTStageMCM, VTStageCacheExtra,
    VTStageSystemWrite, VTStageRecipes, VTStageCheckComplete
};
void VTJournalBeginAt(const char *documentsDirectory);
void VTJournalWrite(const char *message);
void VTJournalSetStage(enum VTJournalStage stage, const char *description);
void VTJournalCleanExit(void);
const char *VTJournalPath(void);
const char *VTJournalPreviousPath(void);
void VTJournalInstallSignals(void);
