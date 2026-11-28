const fs=require('node:fs'),path=require('node:path'),zlib=require('node:zlib'),assert=require('node:assert/strict');
const {crc32}=require('../tools/archive.cjs');
const root=path.resolve(__dirname,'..'),ipa=path.join(root,'output','Trac3Cape-1.0.0.ipa');
function readZip(file){const data=fs.readFileSync(file);let end=data.length-22;assert.equal(data.readUInt32LE(end),0x06054b50,'ZIP end record');const count=data.readUInt16LE(end+10);let offset=data.readUInt32LE(end+16);const entries=new Map();for(let i=0;i<count;i++){assert.equal(data.readUInt32LE(offset),0x02014b50);const method=data.readUInt16LE(offset+10),crc=data.readUInt32LE(offset+16),packed=data.readUInt32LE(offset+20),size=data.readUInt32LE(offset+24),n=data.readUInt16LE(offset+28),e=data.readUInt16LE(offset+30),c=data.readUInt16LE(offset+32),mode=data.readUInt32LE(offset+38)>>>16,local=data.readUInt32LE(offset+42),name=data.toString('utf8',offset+46,offset+46+n);assert(!name.startsWith('/')&&!name.split('/').includes('..'),'ZIP path stays inside destination');assert(!entries.has(name),'Unique ZIP entries');assert.equal(data.readUInt32LE(local),0x04034b50);const start=local+30+data.readUInt16LE(local+26)+data.readUInt16LE(local+28);const compressed=data.subarray(start,start+packed);const bytes=method===8?zlib.inflateRawSync(compressed):compressed;assert.equal(bytes.length,size,'Uncompressed size');assert.equal(crc32(bytes),crc,'CRC-32');entries.set(name,{data:bytes,mode});offset+=46+n+e+c;}return entries;}
function plist(xml){const tokens=xml.replace(/<\?[^>]*\?>/g,'').replace(/<!DOCTYPE[^>]*>/g,'').match(/<[^>]+>|[^<]+/g).filter(x=>x.trim());let i=0;function value(){const tag=tokens[i++];if(tag==='<dict>'){const obj={};while(tokens[i]!=='</dict>'){assert.equal(tokens[i++],'<key>');const key=tokens[i++];assert.equal(tokens[i++],'</key>');assert(!(key in obj),'Unique plist keys');obj[key]=value();}i++;return obj;}if(tag==='<array>'){const arr=[];while(tokens[i]!=='</array>')arr.push(value());i++;return arr;}if(tag==='<true/>')return true;if(tag==='<false/>')return false;if(tag==='<dict/>')return {};if(tag==='<string>'||tag==='<integer>'){const val=tokens[i++];assert.equal(tokens[i++],tag==='<string>'?'</string>':'</integer>');return tag==='<integer>'?Number(val):val;}throw new Error('Unexpected plist tag: '+tag);}assert(tokens[i++].startsWith('<plist'));const result=value();assert.equal(tokens[i++],'</plist>');return result;}
const entries=readZip(ipa),prefix='Payload/Trac3Cape.app/';
const requireFile=name=>{assert(entries.has(prefix+name),'Required resource: '+name);return entries.get(prefix+name).data;};
const info=plist(requireFile('Info.plist').toString('utf8'));
assert.equal(info.CFBundleDisplayName,'Trac3Cape');assert.equal(info.CFBundleExecutable,'Trac3Cape');assert.equal(info.CFBundleIdentifier,'com.trac3cape.app');assert.equal(info.MinimumOSVersion,'16.0');assert.equal(info.UIUserInterfaceStyle,'Dark');assert.equal(info.UIDesignRequiresCompatibility,true);assert.equal(info.UIApplicationSceneManifest.UISceneConfigurations.UIWindowSceneSessionRoleApplication[0].UISceneDelegateClassName,'SceneDelegate');
assert.equal(info.CFBundleVersion,'104','Recovery and recipe build number');
const binary=requireFile('Trac3Cape');assert.equal(binary.readUInt32LE(0),0xfeedfacf,'64-bit Mach-O');assert.equal(binary.readUInt32LE(4),0x0100000c,'arm64');assert.equal(binary.readUInt32LE(12),2,'MH_EXECUTE');assert(entries.get(prefix+'Trac3Cape').mode&0o111,'Executable permission in IPA');
let offset=32,minOS=null,platform=null;const libs=[],rpaths=[];let signature=false;
for(let i=0;i<binary.readUInt32LE(16);i++){const cmd=binary.readUInt32LE(offset),length=binary.readUInt32LE(offset+4);assert(length>=8&&offset+length<=binary.length);if(cmd===0x32){platform=binary.readUInt32LE(offset+8);minOS=binary.readUInt32LE(offset+12);}if(cmd===0x25){platform=2;minOS=binary.readUInt32LE(offset+8);}if([0xc,0x80000018,0x8000001f,0x80000023,0x20].includes(cmd)){const start=offset+binary.readUInt32LE(offset+8),end=binary.indexOf(0,start);libs.push(binary.toString('utf8',start,end));}if(cmd===0x8000001c){const start=offset+binary.readUInt32LE(offset+8),end=binary.indexOf(0,start);rpaths.push(binary.toString('utf8',start,end));}if(cmd===0x1d)signature=true;offset+=length;}
assert.equal(platform,2,'iOS Mach-O platform');assert.equal(minOS,16<<16,'Deployment target iOS 16.0');
assert(rpaths.includes('@executable_path/Frameworks'),'LC_RPATH for signing and embedded frameworks');
for(const name of ['UIKit','Foundation','WebKit'])assert(libs.some(x=>x.includes(name+'.framework')),'Framework linked: '+name);
for(const name of ['VTHomeVC','VTModulesVC','VTSettingsVC','VTDiagnostics','VTAccessManager','VTSafeMenuVC','VTCheckVC','VTLogBrowserVC','vtEarliestJournal','VTJournalWrite','VTRecipesVC','VTShowFullBoot','VTBeginChange','container_query_create','sandbox_extension_consume'])assert(binary.includes(Buffer.from(name)),'Real compiled symbol/string: '+name);
const modules=JSON.parse(requireFile('modules.json'));assert.equal(modules.length,19);assert.equal(new Set(modules.map(x=>x.id)).size,modules.length);assert(modules.some(x=>x.id==='passtheme'&&x.route==='pack'));assert(modules.some(x=>x.id==='springboard'&&x.route==='pack'));
const recipes=JSON.parse(requireFile('recipes.json'));assert.equal(recipes.length,16);assert.equal(new Set(recipes.map(x=>x.id)).size,recipes.length);
for(const recipe of recipes){assert(recipe.title&&recipe.warning);assert(recipe.minOS>=16);assert(recipe.modules.every(id=>modules.some(m=>m.id===id)));assert(Object.keys(recipe.values).length>0);const pack=JSON.parse(requireFile(`RecipePacks/${recipe.id}.json`));assert.equal(pack.schemaVersion,2);assert.equal(pack.recipeID,recipe.id);assert(recipe.modules.includes(pack.module));}
for(const code of ['ru','en','ko','ar','tr','uk','vi'])assert(requireFile(code+'.lproj/Localizable.strings').length>100);
assert(requireFile('KAMUI-LICENSE.txt').toString().includes('MIT License'));assert.equal(JSON.parse(requireFile('KAMUI-UPSTREAM.json')).commit,'b53259242b43fd11a14542d8aff48c4a5f74ccc0');assert(requireFile('respring.html').length>100);
for(const [name,size] of [['AppIcon60x60@2x.png',120],['AppIcon60x60@3x.png',180],['AppIcon.png',1024]]){const png=requireFile(name);assert.equal(png.readUInt32BE(16),size);assert.equal(png.readUInt32BE(20),size);assert.equal(png[25],2,'Opaque RGB icon');}
const source=readZip(path.join(root,'output','Trac3Cape-1.0.0-source.zip'));assert(source.has('Trac3Cape/VezdTW.xcodeproj/project.pbxproj'));assert(source.has('Trac3Cape/VezdTW.entitlements'));assert(source.has('Trac3Cape/src/BQCore.m'));assert(![...source.keys()].some(x=>x.includes('/.toolchain/')||x.includes('/build/')));
for(const [name,entry] of source){const relative=name.replace(/^Trac3Cape\//,'');assert(entry.data.equals(fs.readFileSync(path.join(root,relative))),'Source archive is current: '+relative);}
for(const name of ['Info.plist','modules.json','recipes.json',...recipes.map(x=>`RecipePacks/${x.id}.json`)])assert(requireFile(name).equals(fs.readFileSync(path.join(root,'src',name))),'IPA contains current resource: '+name);
const recipeArchive=readZip(path.join(root,'output','Trac3Cape-recipe-packs.zip'));assert.equal(recipeArchive.size,recipes.length);for(const recipe of recipes)assert(recipeArchive.get(`RecipePacks/${recipe.id}.json`).data.equals(requireFile(`RecipePacks/${recipe.id}.json`)),'Distributed pack matches bundled pack');
const ent=plist(source.get('Trac3Cape/VezdTW.entitlements').data.toString());assert.deepEqual(ent['com.apple.security.application-groups'],undefined);
assert(fs.readFileSync(path.join(root,'output','Trac3Cape.entitlements')).equals(fs.readFileSync(path.join(root,'VezdTW.entitlements'))),'Distributed signing entitlements are current');
const project=source.get('Trac3Cape/VezdTW.xcodeproj/project.pbxproj').data.toString();const ids=new Set([...project.matchAll(/([A-F0-9]{24}) = \{ isa =/g)].map(x=>x[1]));for(const m of project.matchAll(/\b[A-F0-9]{24}\b/g))assert(ids.has(m[0]),'Xcode reference resolves: '+m[0]);

for (const library of libs) assert(!/MobileGestalt|MobileContainerManager|libsystem_containermanager/.test(library), 'No mandatory private dependency: ' + library);
assert.equal(ent['get-task-allow'], undefined, 'Debug entitlement is optional');
assert(source.has('Trac3Cape/src/VTAccessManager.h') && source.has('Trac3Cape/src/VTAccessManager.m'), 'Access manager sources are distributed');
let commandOffset = 32;
for (let i = 0; i < binary.readUInt32LE(16); i++) {
  const command = binary.readUInt32LE(commandOffset), length = binary.readUInt32LE(commandOffset + 4);
  if (command === 2) {
    const symbols = binary.readUInt32LE(commandOffset + 8), count = binary.readUInt32LE(commandOffset + 12), strings = binary.readUInt32LE(commandOffset + 16);
    for (let index = 0; index < count; index++) {
      const entry = symbols + index * 16;
      if ((binary[entry + 4] & 0x0e) !== 0 || (binary[entry + 4] & 0xe0)) continue;
      const start = strings + binary.readUInt32LE(entry), end = binary.indexOf(0, start);
      const name = binary.toString('utf8', start, end);
      assert(!/^_(?:container_query_|container_copy_sandbox|container_object_|container_error_|sandbox_extension_|MGCopy|MGSet|SecTask)/.test(name), 'Private symbol must use dlsym: ' + name);
    }
  }
  commandOffset += length;
}
const result={passed:true,ipa,build:info.CFBundleVersion,files:entries.size,sourceFiles:source.size,architecture:'arm64',minimumIOS:'16.0',modules:modules.length,recipes:recipes.length,bundledRecipePacks:recipeArchive.size,machOSignaturePresent:signature,deviceValidSigningVerified:false,onDeviceRuntimeVerified:false,rpaths,frameworks:libs};
fs.writeFileSync(path.join(root,'output','verification.json'),JSON.stringify(result,null,2)+'\n');console.log(JSON.stringify(result,null,2));
