const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const {once} = require('node:events');
const {createServer, release} = require('../tools/download-server.cjs');
(async () => {
  const server = createServer(); server.listen(0, '127.0.0.1'); await once(server, 'listening');
  const base = `http://127.0.0.1:${server.address().port}`;
  try {
    const page = await fetch(base), html = await page.text();
    assert.equal(page.status, 200); assert.match(page.headers.get('content-type'), /text\/html/);
    assert(html.includes('Download IPA')); assert(html.includes('Sign it for your device')); assert(html.toLowerCase().includes('a successful flag write does not guarantee hardware support')); assert(html.includes('Build 104')); assert(html.includes('?build=104')); assert(html.includes('start manual diagnostics')); assert(!/__BUILD__|__VERSION__|__SIZE__|__SHA256__/.test(html));
    const meta = await (await fetch(base + '/health')).json();
    assert.equal(meta.build, '104'); assert.equal(meta.directInstallAvailable, false);
    const binary = Buffer.from(await (await fetch(base + '/' + meta.filename)).arrayBuffer());
    assert.equal(binary.length, meta.bytes); assert.equal(crypto.createHash('sha256').update(binary).digest('hex'), meta.sha256);
    const head = await fetch(base + '/' + meta.filename, {method: 'HEAD'});
    assert.equal(Number(head.headers.get('content-length')), binary.length); assert.equal((await head.arrayBuffer()).byteLength, 0);
    for (const range of ['bytes=0-31', 'bytes=-32']) {
      const response = await fetch(base + '/' + meta.filename, {headers: {Range: range}});
      assert.equal(response.status, 206); const data = Buffer.from(await response.arrayBuffer());
      assert(data.equals(range === 'bytes=0-31' ? binary.subarray(0, 32) : binary.subarray(-32)));
    }
    assert.equal((await fetch(base + '/' + meta.filename, {headers: {Range: 'bytes=999999999-'}})).status, 416);
    for (const name of ['Trac3Cape-recipe-packs.zip', 'Trac3Cape-1.0.0-source.zip']) {
      const data = Buffer.from(await (await fetch(base + '/' + name)).arrayBuffer());
      assert(data.equals(fs.readFileSync(path.resolve(__dirname, '..', 'output', name))));
    }
    for (const url of ['/README.md', '/output/verification.json', '/..%2fREADME.md', '/.git/config', '/manifest.plist']) assert.equal((await fetch(base + url)).status, 404);
    assert.equal((await fetch(base, {method: 'POST'})).status, 405);
    assert.equal((await fetch(base + '/icon.png')).headers.get('content-type'), 'image/png');
    assert.equal(meta.sha256, release().sha256);
    console.log('PASS: page, release metadata, IPA hash, HEAD, resumed downloads, archives, private paths, methods.');
  } finally { await new Promise(resolve => server.close(resolve)); }
})().catch(error => { console.error(error); process.exitCode = 1; });
