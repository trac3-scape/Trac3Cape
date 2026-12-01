const fs = require('node:fs');
const path = require('node:path');
const {spawnSync} = require('node:child_process');
const root = path.resolve(__dirname, '..');
const toolchain = path.join(root,'.toolchain');
const zig = process.env.VEZDTW_ZIG || path.join(toolchain,'bootstrap-x86_64-windows-gnu','zig.exe');
const sdkIndex = JSON.parse(fs.readFileSync(path.join(toolchain,'sdk-index.json'),'utf8'));
const sdk = process.env.SDK || path.join(toolchain,`sdks-${sdkIndex.sha}`,'iPhoneOS14.5.sdk');
const build = path.join(root,'build');
const app = path.join(build,'Payload','Trac3Cape.app');
const objects = path.join(build,'objects');
fs.mkdirSync(app,{recursive:true}); fs.mkdirSync(objects,{recursive:true});
const env={...process.env,ZIG_GLOBAL_CACHE_DIR:path.join(toolchain,'cache'),ZIG_LOCAL_CACHE_DIR:path.join(toolchain,'local-cache')};
const flags=['-target','aarch64-ios.16.0','-isysroot',sdk,'-F',path.join(sdk,'System','Library','Frameworks'),'-isystem',path.join(sdk,'usr','include'),'-fobjc-arc','-fblocks','-O2','-Wall','-Wno-unused-parameter','-Wno-deprecated-declarations','-Wno-unused-command-line-argument'];
function run(args){const r=spawnSync(zig,args,{cwd:root,env,stdio:'inherit'});if(r.error)throw r.error;if(r.status!==0)throw new Error(`Compiler exited ${r.status}`);}
const names=fs.readdirSync(path.join(root,'src')).filter(x=>x.endsWith('.m'));
const fileArg=process.argv.indexOf('--file');
if(fileArg>=0&&!names.includes(process.argv[fileArg+1]))throw new Error('Unknown source file');
const selected=process.argv.includes('--link-only')?[]:fileArg>=0?[process.argv[fileArg+1]]:process.argv.includes('--one')?['VTDiagnostics.m']:names;
for(const name of selected){console.log(`Compile ${name}`);run(['cc',...flags,'-c',path.join(root,'src',name),'-o',path.join(objects,name.replace(/\.m$/,'.o'))]);}
if(process.argv.includes('--one'))process.exit(0);
console.log('Link Trac3Cape');
run(['cc',...flags,...names.map(x=>path.join(objects,x.replace(/\.m$/,'.o'))),'-L',path.join(sdk,'usr','lib'),'-framework','UIKit','-framework','Foundation','-framework','CoreFoundation','-framework','CoreGraphics','-framework','WebKit','-framework','QuartzCore','-lz','-lobjc','-lc','-Wl,-rpath,@executable_path/Frameworks','-Wl,-headerpad,0x1000','-o',path.join(app,'Trac3Cape')]);
for(const name of fs.readdirSync(path.join(root,'src'))){if(name.endsWith('.lproj')||name==='RecipePacks'||name==='Info.plist'||name.endsWith('.png')||name==='respring.html'||name.endsWith('.json')){fs.cpSync(path.join(root,'src',name),path.join(app,name),{recursive:true});}}
fs.copyFileSync(path.join(root,'Resources','THIRD-PARTY-NOTICES.txt'),path.join(app,'THIRD-PARTY-NOTICES.txt'));
fs.copyFileSync(path.join(root,'UPSTREAM.json'),path.join(app,'UPSTREAM.json'));
console.log(`Built native app: ${app}`);
