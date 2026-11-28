const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const root = path.resolve(__dirname,'..');
const read = name => fs.readFileSync(path.join(root,'src',name),'utf8');
// Guard the exact regression: a permission getter in a startup cell renderer.
for (const name of ['main.m','AppDelegate.m','SceneDelegate.m','RootTabBarController.m']) {
  assert(!/VTAccessManager|BQGroupID\s*\(|BQGroupRoot\s*\(|BQCoreInit\s*\(|prepareDeviceProfile|VTInstallTheme\s*\(|VTCheckOnLaunch/.test(read(name)), 'No hidden startup check: ' + name);
}
const ui = read('VTCheckVC.m');
const menu = ui.slice(ui.indexOf('@implementation VTSafeMenuVC'), ui.indexOf('@implementation VTCheckVC'));
const cells = menu.slice(menu.indexOf('cellForRowAtIndexPath:'), menu.indexOf('didSelectRowAtIndexPath:'));
assert(!/BQGroup|VTAccess|VTDiagnostics|VTDeviceModel|VTOSBuild|VTRecoveryBusy/.test(cells), 'Menu renders only static data');
const rootController = read('RootTabBarController.m');
assert(rootController.includes('VTLazyTabRoot'));
assert(!/\[(?:VTHomeVC|VTSettingsVC|FilesVC|GestaltVC|PosterBoardVC|VTModulesVC) new\]/.test(rootController), 'Optional modules are not instantiated during startup');
const access = read('VTAccessManager.m');
assert(access.indexOf('if (!self.checksRequested) return;') < access.indexOf('dlopen('), 'Access getters cannot trigger signature introspection before the button');
const journal = read('VTLaunchJournal.m');
assert(!/#import|Foundation|NSFileHandle/.test(journal.replace(/"[^"\n]*"/g,'')), 'Early logger uses C APIs only');
const signalHandler = journal.slice(journal.indexOf('static void vtFatalSignal'), journal.indexOf('void VTJournalInstallSignals',journal.indexOf('static void vtFatalSignal')));
assert(!/snprintf|malloc|NSLog|BQLog|pthread_mutex|gmtime/.test(signalHandler), 'Fatal signal handler avoids unsafe formatting, allocation and locks');
assert(read('VTManualDiagnostics.m').includes('MANUAL_CHECK_BUTTON'));
console.log('PASS: startup and menu contain no implicit checks; modules are lazy; access requires a button; fatal handler is separate from normal logging.');
