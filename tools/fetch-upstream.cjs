const fs = require('node:fs');
const path = require('node:path');
const https = require('node:https');
const root = path.resolve(__dirname, '..');
function get(url, redirects = 0) {
  return new Promise((resolve, reject) => {
    const req = https.get(url, { headers: { 'User-Agent': 'Trac3Cape-build' } }, res => {
      if (res.statusCode >= 300 && res.statusCode < 400 && res.headers.location && redirects < 5) {
        res.resume(); get(new URL(res.headers.location, url).href, redirects + 1).then(resolve, reject); return;
      }
      const parts = []; res.on('data', c => parts.push(c));
      res.on('end', () => res.statusCode === 200 ? resolve(Buffer.concat(parts)) : reject(new Error(`${res.statusCode}: ${url}`)));
    });
    req.setTimeout(30000, () => req.destroy(new Error(`Timeout: ${url}`)));
    req.on('error', reject);
  });
}
(async () => {
  const repo = 'murk-sus/kamui-escape';
  const pin = 'b53259242b43fd11a14542d8aff48c4a5f74ccc0';
  const tree = JSON.parse(await get(`https://api.github.com/repos/${repo}/git/trees/${pin}?recursive=1`));
  if (!tree.sha || !tree.tree) throw new Error('Invalid upstream tree');
  const entries = tree.tree.filter(x => x.type === 'blob' && (x.path.startsWith('src/') || ['LICENSE','README.md','build.sh','docs/EXPLOIT.md'].includes(x.path)));
  const upstream = path.join(root, 'vendor', 'kamui');
  for (let i = 0; i < entries.length; i += 6) {
    await Promise.all(entries.slice(i, i + 6).map(async item => {
      const filename = path.resolve(upstream, item.path);
      if (!filename.startsWith(upstream + path.sep)) throw new Error('Unsafe path');
      const bytes = await get(`https://raw.githubusercontent.com/${repo}/${tree.sha}/${item.path}`);
      fs.mkdirSync(path.dirname(filename), {recursive:true}); fs.writeFileSync(filename, bytes);
    }));
  }
  // Refresh only the vendor snapshot; keep the Trac3Cape implementation intact.
  fs.writeFileSync(path.join(root, 'UPSTREAM.json'), JSON.stringify({repository:`https://github.com/${repo}`, commit:tree.sha, fetchedAt:new Date().toISOString(), license:'MIT', files:entries.map(x=>({path:x.path, gitBlob:x.sha}))},null,2)+'\n');
  console.log(`Downloaded ${entries.length} upstream files at ${tree.sha}`);
})().catch(e => { console.error(e); process.exitCode=1; });
