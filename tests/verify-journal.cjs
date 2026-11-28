const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');
const {spawnSync} = require('node:child_process');
const root = path.resolve(__dirname, '..');
const executable = path.join(root, 'build', process.platform === 'win32' ? 'journal-tests.exe' : 'journal-tests');
const zig = process.env.VEZDTW_ZIG || path.join(root, '.toolchain', 'bootstrap-x86_64-windows-gnu', 'zig.exe');
const compile = spawnSync(zig, ['cc', '-x', 'c', '-DVT_JOURNAL_TEST', 'src/VTLaunchJournal.m', 'tests/launch-journal-driver.c', '-o', executable], {
  cwd:root, encoding:'utf8', env:{...process.env, ZIG_GLOBAL_CACHE_DIR:path.join(root,'.toolchain','cache'), ZIG_LOCAL_CACHE_DIR:path.join(root,'.toolchain','local-cache')}
});
if (compile.error || compile.status !== 0) throw new Error(compile.error?.message || compile.stderr || compile.stdout);
const directory = fs.mkdtempSync(path.join(root, 'build', 'journal-test-'));
const documents = path.relative(root, path.join(directory, 'Documents')).replaceAll('\\', '/');
fs.mkdirSync(path.join(root, documents));
function run(mode) {
  const result = spawnSync(executable, [documents, mode], {cwd:root, encoding:'utf8'});
  assert(!result.error, result.error?.message);
  const filename = result.stdout.trim(); assert(filename.endsWith('.txt'));
  return {result, filename:path.resolve(root, filename), text:fs.readFileSync(path.resolve(root, filename),'utf8')};
}
const interrupted = run('unclean'); assert.equal(interrupted.result.status, 9);
assert.match(interrupted.text, /\[\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ\] pid=\d+ stage=\d+/);
assert(interrupted.text.includes('TEST_OPERATION'));
const restarted = run('clean'); assert.equal(restarted.result.status, 0);
assert.notEqual(interrupted.filename, restarted.filename);
assert(restarted.text.includes('PREVIOUS_SESSION_WITHOUT_CLEAN_EXIT'));
assert(fs.readFileSync(interrupted.filename,'utf8').includes('[next-launch unix='));
assert(!fs.existsSync(path.join(root, documents, 'Trac3Cape-logs', '.active-launch')));
const clean = run('clean'); assert(!clean.text.includes('PREVIOUS_SESSION_WITHOUT_CLEAN_EXIT'));
if (process.platform !== 'win32') {
  const crash = run('signal');
  assert(crash.text.includes('FATAL_SIGNAL'));
  assert(crash.text.includes('stage=25'));
  assert.equal(crash.result.signal, 'SIGABRT');
}
console.log('PASS: native TXT creation, UTC timestamps, stage persistence after abrupt exit, previous-session detection, clean-exit marker. Signal runtime test: ' + (process.platform === 'win32' ? 'requires POSIX/iOS' : 'passed'));
