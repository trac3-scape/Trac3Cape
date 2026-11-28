const fs=require('node:fs'),path=require('node:path'),https=require('node:https'),crypto=require('node:crypto');
const {spawnSync}=require('node:child_process');
const root=path.resolve(__dirname,'..','.toolchain');fs.mkdirSync(root,{recursive:true});
const sdkCommit='0222fd5413cf4b9af096f37b4621afa2688572f7';
const downloads=[
 {name:'zig-windows.zip',url:'https://api.github.com/repos/oven-sh/zig/releases/assets/406274551?download=1',sha256:'990d2bf0939a1d5ce32483c787be98535503affc98da31609e4fb3356ecc7c5e',headers:{Accept:'application/octet-stream'}},
 {name:'theos-sdks.tar.gz',url:`https://codeload.github.com/theos/sdks/tar.gz/${sdkCommit}`,sha256:'62ba3de9ec83d211e4dd09b1c62854f12bbd4d532642d57ed6e8c7fc728f47c1',headers:{}}
];
function request(url,destination,headers,redirects=0){return new Promise((resolve,reject)=>{const req=https.get(url,{headers:{'User-Agent':'VezdTW-build',...headers}},res=>{if(res.statusCode>=300&&res.statusCode<400&&res.headers.location&&redirects<5){res.resume();request(new URL(res.headers.location,url).href,destination,headers,redirects+1).then(resolve,reject);return;}if(res.statusCode!==200){res.resume();reject(new Error(`HTTP ${res.statusCode}`));return;}const out=fs.createWriteStream(destination);res.pipe(out);out.on('finish',resolve);out.on('error',reject);res.on('error',reject);});req.setTimeout(30000,()=>req.destroy(new Error('Network timeout')));req.on('error',reject);});}
function hash(file){return crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex');}
function tar(args){const result=spawnSync('tar',args,{stdio:'inherit'});if(result.error)throw result.error;if(result.status!==0)throw new Error('Archive extraction failed');}
(async()=>{
 if(process.platform!=='win32')throw new Error('This bootstrap installs the Windows toolchain. On Linux/macOS use build.sh with your iOS SDK.');
 for(const item of downloads){const file=path.join(root,item.name);if(!fs.existsSync(file)||hash(file)!==item.sha256){console.log(`Downloading ${item.name}`);const partial=file+'.part';await request(item.url,partial,item.headers);if(hash(partial)!==item.sha256)throw new Error(`${item.name}: SHA-256 mismatch`);fs.renameSync(partial,file);}console.log(`Verified ${item.name}`);}
 fs.writeFileSync(path.join(root,'sdk-index.json'),JSON.stringify({sha:sdkCommit,sdk:{sha:'86d3d6563c2fa5b0d25c457dca258ff9093e0d22',path:'iPhoneOS14.5.sdk'}},null,2));
 tar(['-xf',path.join(root,'zig-windows.zip'),'-C',root]);
 tar(['-xzf',path.join(root,'theos-sdks.tar.gz'),'-C',root,`sdks-${sdkCommit}/iPhoneOS14.5.sdk`,`sdks-${sdkCommit}/LICENSE.md`]);
 const version=spawnSync(path.join(root,'bootstrap-x86_64-windows-gnu','zig.exe'),['version'],{encoding:'utf8'});
 if(version.status!==0||version.stdout.trim()!=='0.15.2')throw new Error('Unexpected Zig version');
 console.log('Windows toolchain ready: Zig 0.15.2 / iPhoneOS14.5 SDK.');
})().catch(error=>{console.error(error.message);process.exitCode=1;});
