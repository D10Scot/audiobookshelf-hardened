#!/bin/sh
# Extra probes, run by the central smoke job against the already-running hardened container
# (read-only rootfs, cap_drop ALL, no-new-privileges, uid 99:100). Evidence for the dependency jumps, the
# self-built ffmpeg, the system-SQLite add-on, the nunicode extension, the web client, the shipped source and what the server loaded.
set -eu
X="docker exec ${CONTAINER}"

echo "== no runtime binary downloads, extension loaded"
LOGS=$(docker logs "${CONTAINER}" 2>&1)
echo "${LOGS}" | grep -q 'Db supports unaccent and unicode foldings' || { echo 'nunicode extension did not load' >&2; echo "${LOGS}" | tail -40 >&2; exit 1; }
if echo "${LOGS}" | grep -qiE 'ffbinaries|BinaryManager'; then echo 'server tried to manage binaries at runtime (SOURCE=docker not honoured)' >&2; exit 1; fi

echo "== sqlite3 add-on links the system SQLite (not the bundled 3.44.2), nunicode works"
$X node -e "
const sqlite3 = require('sqlite3');
const db = new sqlite3.Database(':memory:');
db.loadExtension(process.env.NUSQLITE3_PATH, (e) => {
  if (e) { console.error('loadExtension', e); process.exit(1); }
  db.get(\"select sqlite_version() as v, unaccent('Éclair') as u, 'a' = 'A' collate NU1300_NOCASE as ci\", (err, r) => {
    if (err) { console.error(err); process.exit(1); }
    console.log(JSON.stringify(r));
    if (!/^3\.46\./.test(r.v)) { console.error('unexpected sqlite ' + r.v); process.exit(1); }
    if (r.u !== 'Eclair') { console.error('unaccent gave ' + r.u); process.exit(1); }
    if (r.ci !== 1) { console.error('NU1300_NOCASE collation did not match'); process.exit(1); }
  });
});
"

echo "== overlaid dependencies work: axios 0.35 GET, nodemailer 10 send, sequelize 6.37 on sqlite"
$X node -e "
const axios = require('axios');
const nodemailer = require('nodemailer');
const { Sequelize, DataTypes } = require('sequelize');
(async () => {
  const r = await axios.get('http://127.0.0.1:' + process.env.PORT + '/healthcheck');
  if (r.status !== 200) throw new Error('axios status ' + r.status);
  const t = nodemailer.createTransport({ jsonTransport: true });
  const info = await t.sendMail({ from: 'a@example.invalid', to: 'b@example.invalid', subject: 'smoke', text: 'x', attachments: [{ filename: 'a.txt', content: 'hi' }] });
  if (!JSON.parse(info.message).subject) throw new Error('nodemailer produced no message');
  const s = new Sequelize({ dialect: 'sqlite', storage: ':memory:', logging: false });
  const M = s.define('M', { n: DataTypes.STRING });
  await s.sync();
  await M.create({ n: 'x' });
  if ((await M.count()) !== 1) throw new Error('sequelize count');
  console.log('axios', require('axios/package.json').version, 'nodemailer', require('nodemailer/package.json').version, 'sequelize', require('sequelize/package.json').version);
})().catch((e) => { console.error(e); process.exit(1); });
"

echo "== socket.io: handshake and event round trip over long-polling, websocket and the upgrade (KD-015)"
docker exec -i "${CONTAINER}" node --input-type=module - < "$(dirname "$0")/socketio.mjs"

echo "== ffmpeg: encoders the server needs, webp cover, aac stream, ffprobe, concat/hls muxers"
FF=/usr/local/bin/ffmpeg
FP=/usr/local/bin/ffprobe
ENC=$($X $FF -hide_banner -encoders)
for e in libwebp aac png mjpeg; do echo "${ENC}" | grep -qE "^ [A-Z.]+ ${e} " || { echo "ffmpeg lacks encoder ${e}" >&2; exit 1; }; done
$X $FF -hide_banner -loglevel error -filter_complex "color=c=red:s=64x64[v]" -map "[v]" -frames:v 1 -y /tmp/cover.webp
$X $FF -hide_banner -loglevel error -filter_complex "sine=frequency=440:duration=2[a]" -map "[a]" -c:a aac -b:a 64k -y /tmp/a.m4a
$X $FP -v error -show_entries stream=codec_name,codec_type -of csv=p=0 /tmp/a.m4a | grep -q 'aac,audio'
$X $FF -hide_banner -loglevel error -i /tmp/a.m4a -f hls -hls_time 1 -hls_segment_type mpegts -hls_playlist_type vod -y /tmp/h.m3u8
$X $FF -hide_banner -loglevel error -i /tmp/cover.webp -frames:v 1 -y /tmp/cover.png
MUX=$($X $FF -hide_banner -muxers)
for m in hls mp4 ipod ffmetadata; do echo "${MUX}" | grep -qE "^ [A-Z. ]+ ${m} " || { echo "ffmpeg lacks muxer ${m}" >&2; exit 1; }; done
$X $FF -version | head -1

# domutils 4.1.2 is outside htmlparser2 8's ^3 range (KD-001). Only the htmlparser2.parseFeed and DomUtils calls below run
# domutils code. The app's OPML import and sanitiser use htmlparser2's parser alone, so those two checks show that they still
# work beside domutils 4, not that domutils ran.
echo "== OPML import and sanitiser; htmlparser2's own domutils helpers with domutils 4.1.2"
$X node -e "
const fail = (m) => { console.error('GATE smoke-domutils: ' + m); process.exit(1); };
try {
  const opml = require('/app/dist-server/server/utils/parsers/parseOPML').parse('<opml><body><outline type=\\\"rss\\\" text=\\\"a\\\" xmlUrl=\\\"http://example.invalid/f\\\"/></body></opml>');
  if (opml.length !== 1) fail('OPML import gave ' + opml.length + ' feeds');
  const clean = require('/app/dist-server/server/utils/htmlSanitizer').sanitize('<p>x<script>y</script></p>');
  if (clean !== '<p>x</p>') fail('the sanitiser returned ' + clean);
  const h = require('/app/node_modules/htmlparser2');
  const feed = h.parseFeed('<rss><channel><title>t</title><item><title>i</title></item></channel></rss>');
  const text = h.DomUtils.textContent(h.parseDocument('<a>q<b>r</b></a>'));
  if (!feed || feed.items.length !== 1 || text !== 'qr') fail('htmlparser2 with domutils gave ' + JSON.stringify([feed && feed.items.length, text]));
  console.log('OPML import, sanitiser, and htmlparser2 domutils helpers ok');
} catch (e) { fail(e.stack); }
"

echo "== web client: the release the server pins, served under /audiobookshelf, pdf.js past CVE-2024-4367 (fixed in 4.2.67)"
$X node -e "
const fs = require('fs');
const fail = (m) => { console.error('GATE smoke-client: ' + m); process.exit(1); };
const want = require('/app/package.json').clientReactRelease, got = 'v' + JSON.parse(fs.readFileSync('/app/client-react/package.json')).version;
if (got !== want) fail('web client is ' + got + ', the server pins ' + want);
const versions = ['pdf.mjs', 'pdf.worker.mjs'].map((name) => {
  const file = '/app/client-react/public/vendor/pdfjs/' + name;
  if (!fs.existsSync(file)) fail('the vendored ' + name + ' is missing');
  const m = /pdfjsVersion = (\\d+)\\.(\\d+)\\.(\\d+)/.exec(fs.readFileSync(file, 'utf8'));
  if (!m) fail('no pdf.js version found in the vendored ' + name);
  const [a, b, c] = m.slice(1).map(Number);
  if (a < 4 || (a === 4 && (b < 2 || (b === 2 && c < 67)))) fail('vendored ' + name + ' is ' + m[0] + ', older than 4.2.67');
  return name + ' ' + a + '.' + b + '.' + c;
});
(async () => {
  const base = 'http://127.0.0.1:' + process.env.PORT + '/audiobookshelf';
  const page = await fetch(base + '/login', { signal: AbortSignal.timeout(20000) });
  const html = await page.text();
  if (page.status !== 200) fail('GET /audiobookshelf/login returned ' + page.status);
  const asset = /\/audiobookshelf\/_next\/static\/[^\"' ]+\\.js/.exec(html);
  if (!asset) fail('the login page references no script under /audiobookshelf/_next/static/');
  const js = await fetch('http://127.0.0.1:' + process.env.PORT + asset[0], { signal: AbortSignal.timeout(20000) });
  if (js.status !== 200) fail('GET ' + asset[0] + ' returned ' + js.status);
  console.log('web client', got, versions.join(', '), 'login page and', asset[0], 'served');
})().catch((e) => fail(String(e)));
"

echo "== provenance and corresponding source shipped"
$X node -e "
const fs = require('fs'), crypto = require('crypto');
const fail = (m) => { console.error('GATE smoke-source: ' + m); process.exit(1); };
const doc = '/usr/share/doc/audiobookshelf/';
for (const f of ['LICENSE', 'SOURCE.md', 'third-party/ffmpeg/COPYING.LGPLv2.1', 'third-party/ffmpeg/build-configuration.txt', 'dependency-overlay/lock-changes.txt', 'source/SHA256SUMS'])
  if (!fs.existsSync(doc + f)) fail('missing ' + f);
const listed = new Map(fs.readFileSync(doc + 'source/SHA256SUMS', 'utf8').trim().split('\\n').map((l) => l.split(/ +/).reverse()));
for (const want of [/^audiobookshelf-[0-9a-f]{40}\\.tar\\.gz\$/, /^audiobookshelf-client-react-[0-9a-f]{40}\\.tar\\.gz\$/, /^foliate-js-[0-9a-f]{40}\\.tar\\.gz\$/, /^ffmpeg-[0-9.]+\\.tar\\.xz\$/, /^audiobookshelf-hardened-recipe\\.tar\\.gz\$/])
  if (![...listed.keys()].some((n) => want.test(n))) fail('no source archive matching ' + want);
for (const [name, sum] of listed) {
  if (!fs.existsSync(doc + 'source/' + name)) fail('missing source archive ' + name);
  if (crypto.createHash('sha256').update(fs.readFileSync(doc + 'source/' + name)).digest('hex') !== sum) fail('source archive ' + name + ' does not match SHA256SUMS');
  console.log('source', name, fs.statSync(doc + 'source/' + name).size);
}
if (fs.existsSync('/app/node_modules/tar') || fs.existsSync('/app/node_modules/prebuild-install')) fail('install-only packages shipped');
"

# Last: it opens the server's inspector, which stays open until the container is removed.
echo "== versions loaded inside the server process"
docker exec -i "${CONTAINER}" node --input-type=module - < "$(dirname "$0")/server-versions.mjs"
echo "smoke.sh ok"
