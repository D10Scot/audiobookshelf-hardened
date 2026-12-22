#!/bin/sh
# Extra probes, run by the central smoke job against the already-running hardened container
# (read-only rootfs, cap_drop ALL, no-new-privileges, uid 99:100). Evidence for the dependency jumps, the
# self-built ffmpeg, the system-SQLite add-on and the nunicode extension.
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

echo "== socket.io: handshake and event round trip over long-polling, websocket and the upgrade (engine.io and ws overrides)"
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

echo "== CVE-2024-4367 mitigation: the PDF reader bundle passes isEvalSupported:false to pdf.js"
$X node -e "
const fs = require('fs'), path = require('path');
const d = '/app/client/dist/_nuxt';
const hit = fs.readdirSync(d).filter((f) => f.endsWith('.js')).filter((f) => /isEvalSupported:(!1|false)/.test(fs.readFileSync(path.join(d, f), 'utf8')));
if (!hit.length) { console.error('no client chunk sets isEvalSupported:false (UD-003 mitigation missing)'); process.exit(1); }
console.log('isEvalSupported:false in', hit.join(' '));
"

echo "== provenance files shipped"
$X node -e "
const fs = require('fs');
for (const f of ['LICENSE', 'SOURCE.md', 'third-party/ffmpeg/COPYING.LGPLv2.1', 'third-party/ffmpeg/build-configuration.txt', 'dependency-overlay/lock-changes.txt'])
  if (!fs.existsSync('/usr/share/doc/audiobookshelf/' + f)) { console.error('missing ' + f); process.exit(1); }
if (fs.existsSync('/app/node_modules/tar') || fs.existsSync('/app/node_modules/prebuild-install')) { console.error('install-only packages shipped'); process.exit(1); }
"
echo "smoke.sh ok"
