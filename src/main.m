#import <UIKit/UIKit.h>
#import "AppDelegate.h"
#import "VTLaunchJournal.h"

static void VTUncaughtException(NSException *exception) {
    VTJournalWrite("UNCAUGHT_OBJECTIVE_C_EXCEPTION");
    @try {
        VTJournalWrite(exception.name.UTF8String);
        VTJournalWrite(exception.reason.UTF8String);
        VTJournalWrite([exception.callStackSymbols componentsJoinedByString:@"\n"].UTF8String);
    } @catch (__unused NSException *nested) { VTJournalWrite("Exception details could not be formatted"); }
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        VTJournalSetStage(VTStageMain, "main entered; build=104; starting UIKit only");
        NSSetUncaughtExceptionHandler(VTUncaughtException);
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
