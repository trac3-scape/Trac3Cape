const fs=require('node:fs'),path=require('node:path'),zlib=require('node:zlib');
const table=Array.from({length:256},(_,n)=>{for(let k=0;k<8;k++)n=(n&1)?0xedb88320^(n>>>1):n>>>1;return n>>>0;});
function crc32(data){let crc=0xffffffff;for(const byte of data)crc=table[(crc^byte)&255]^(crc>>>8);return (crc^0xffffffff)>>>0;}
function zip(entries,destination){
 const chunks=[],central=[];let offset=0;const date=0x5d6d,time=0;
 for(const entry of entries){const name=Buffer.from(entry.name.replaceAll('\\','/'),'utf8');const data=fs.readFileSync(entry.path);const packed=zlib.deflateRawSync(data,{level:9});const crc=crc32(data);const local=Buffer.alloc(30);local.writeUInt32LE(0x04034b50);local.writeUInt16LE(20,4);local.writeUInt16LE(0x800,6);local.writeUInt16LE(8,8);local.writeUInt16LE(time,10);local.writeUInt16LE(date,12);local.writeUInt32LE(crc,14);local.writeUInt32LE(packed.length,18);local.writeUInt32LE(data.length,22);local.writeUInt16LE(name.length,26);
 const cd=Buffer.alloc(46);cd.writeUInt32LE(0x02014b50);cd.writeUInt16LE(0x314,4);cd.writeUInt16LE(20,6);cd.writeUInt16LE(0x800,8);cd.writeUInt16LE(8,10);cd.writeUInt16LE(time,12);cd.writeUInt16LE(date,14);cd.writeUInt32LE(crc,16);cd.writeUInt32LE(packed.length,20);cd.writeUInt32LE(data.length,24);cd.writeUInt16LE(name.length,28);cd.writeUInt32LE(((entry.executable?0x81ed:0x81a4)*65536)>>>0,38);cd.writeUInt32LE(offset,42);
 chunks.push(local,name,packed);central.push(cd,name);offset+=local.length+name.length+packed.length;
 }
 const directory=Buffer.concat(central),end=Buffer.alloc(22);end.writeUInt32LE(0x06054b50);end.writeUInt16LE(entries.length,8);end.writeUInt16LE(entries.length,10);end.writeUInt32LE(directory.length,12);end.writeUInt32LE(offset,16);fs.mkdirSync(path.dirname(destination),{recursive:true});fs.writeFileSync(destination,Buffer.concat([...chunks,directory,end]));
}
function walk(root,prefix=''){return fs.readdirSync(root,{withFileTypes:true}).sort((a,b)=>a.name.localeCompare(b.name)).flatMap(entry=>{const target=path.join(root,entry.name);const name=prefix?`${prefix}/${entry.name}`:entry.name;return entry.isDirectory()?walk(target,name):entry.isFile()?[{name,path:target,executable:entry.name==='Trac3Cape'||entry.name.endsWith('.sh')}]:[];});}
module.exports={crc32,zip,walk};
