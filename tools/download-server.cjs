const http = require('node:http');
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const {pipeline} = require('node:stream');
const output = path.resolve(__dirname, '..', 'output');
const site = path.resolve(__dirname, '..', 'site');
const filename = 'Trac3Cape-1.0.0.ipa';
const downloads = new Set([filename, 'Trac3Cape-recipe-packs.zip', 'Trac3Cape-1.0.0-source.zip']);
let cached;
function release() {
  const file = path.join(output, filename), stat = fs.statSync(file);
  const info = fs.readFileSync(path.resolve(__dirname, '..', 'src', 'Info.plist'), 'utf8');
  if (!cached || cached.mtime !== stat.mtimeMs || cached.size !== stat.size) {
    cached = {mtime: stat.mtimeMs, size: stat.size, sha256: crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex')};
  }
  const field = name => info.match(new RegExp('<key>' + name + '</key>\\s*<string>([^<]+)</string>'))?.[1];
  return {name: 'Trac3Cape', filename, version: field('CFBundleShortVersionString'), build: field('CFBundleVersion'), bytes: stat.size, sha256: cached.sha256, directInstallAvailable: false};
}
function createServer() {
  return http.createServer((req, res) => {
    const headers = {'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff', 'Referrer-Policy': 'no-referrer'};
    function send(status, body, type = 'text/plain; charset=utf-8', extra = {}) {
      const bytes = Buffer.from(body);
      res.writeHead(status, {...headers, 'Content-Type': type, 'Content-Length': bytes.length, ...extra});
      res.end(req.method === 'HEAD' ? undefined : bytes);
    }
    if (req.method !== 'GET' && req.method !== 'HEAD') { send(405, 'Method not allowed', undefined, {Allow: 'GET, HEAD'}); return; }
    let pathname;
    try { pathname = new URL(req.url, 'http://localhost').pathname; }
    catch { send(400, 'Bad request'); return; }
    try {
      if (pathname === '/' || pathname === '/index.html') {
        const data = release();
        let html = fs.readFileSync(path.join(site, 'index.html'), 'utf8');
        const values = {BUILD: data.build, VERSION: data.version, SIZE: (data.bytes / 1024).toFixed(0) + ' KB', SHA256: data.sha256};
        for (const [key, value] of Object.entries(values)) html = html.replaceAll('__' + key + '__', String(value).replace(/[&<>"]/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c])));
        send(200, html, 'text/html; charset=utf-8', {'Content-Security-Policy': "default-src 'none'; style-src 'unsafe-inline'; img-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'"});
        return;
      }
      if (pathname === '/health' || pathname === '/api/release') { send(200, JSON.stringify(release()), 'application/json; charset=utf-8'); return; }
      if (pathname === '/icon.png' || pathname === '/favicon.ico') {
        const bytes = fs.readFileSync(path.resolve(__dirname, '..', 'src', 'AppIcon.png'));
        res.writeHead(200, {...headers, 'Content-Type': 'image/png', 'Content-Length': bytes.length});
        res.end(req.method === 'HEAD' ? undefined : bytes); return;
      }
      const name = pathname.slice(1);
      if (!downloads.has(name)) { send(404, 'Not found'); return; }
      const file = path.join(output, name), size = fs.statSync(file).size;
      let start = 0, end = size - 1, status = 200;
      if (req.headers.range) {
        const match = /^bytes=(\d*)-(\d*)$/.exec(req.headers.range);
        if (!match || (!match[1] && !match[2])) { send(416, 'Invalid range', undefined, {'Content-Range': 'bytes */' + size}); return; }
        if (!match[1]) start = Math.max(0, size - Number(match[2]));
        else { start = Number(match[1]); if (match[2]) end = Math.min(Number(match[2]), size - 1); }
        if (!Number.isSafeInteger(start) || !Number.isSafeInteger(end) || start > end || start >= size) { send(416, 'Invalid range', undefined, {'Content-Range': 'bytes */' + size}); return; }
        status = 206;
      }
      res.writeHead(status, {...headers, 'Content-Type': name.endsWith('.zip') ? 'application/zip' : 'application/octet-stream', 'Content-Disposition': 'attachment; filename="' + name + '"', 'Content-Length': end - start + 1, 'Accept-Ranges': 'bytes', ...(status === 206 ? {'Content-Range': 'bytes ' + start + '-' + end + '/' + size} : {})});
      if (req.method === 'HEAD') { res.end(); return; }
      pipeline(fs.createReadStream(file, {start, end}), res, error => { if (error && !res.destroyed) res.destroy(error); });
    } catch (error) { if (!res.headersSent) send(503, 'File temporarily unavailable.'); else res.destroy(error); }
  });
}
if (require.main === module) {
  const port = Number(process.argv[2] || 8080), address = process.argv[3] || '127.0.0.1';
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('Invalid port');
  const server = createServer();
  server.on('error', error => { console.error(error.message); process.exitCode = 1; });
  server.listen(port, address, () => {
    const host = address === '127.0.0.1' ? 'localhost' : address;
    const info = {pid: process.pid, url: 'http://' + host + ':' + port + '/', ipaURL: 'http://' + host + ':' + port + '/' + filename, address, port, file: path.join(output, filename), sha256: release().sha256};
    fs.writeFileSync(path.join(output, address === '127.0.0.1' ? 'download-server.json' : 'download-server-lan.json'), JSON.stringify(info, null, 2) + '\n');
    console.log(info.url);
  });
  const close = () => server.close(() => process.exit(0));
  process.on('SIGINT', close); process.on('SIGTERM', close);
}
module.exports = {createServer, release};
