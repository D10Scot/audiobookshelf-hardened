// Prints, and checks, what the running server process (PID 1) has really loaded. It opens Node's inspector in that process
// (SIGUSR1, loopback inside the container only) and lists every script V8 has parsed there, CommonJS and ES modules alike.
// Run inside the container: docker exec -i <container> node --input-type=module - < tests/server-versions.mjs
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'

const fail = (message) => { console.error(`GATE server-versions: ${message}`); process.exit(1) }
setTimeout(() => fail('timed out talking to the inspector of the server process'), 30000)

// Exact versions that must be what the server loaded from /app/node_modules (known-defects KD-001, KD-015).
const WANT = {
  axios: '0.35.0', domutils: '4.1.2', 'engine.io': '6.6.13', nodemailer: '10.2.1', sequelize: '6.37.8',
  'socket.io': '4.8.4', 'socket.io-adapter': '2.5.9', 'socket.io-parser': '4.2.7', uuid: '11.1.1', ws: '8.23.0',
}

process.kill(1, 'SIGUSR1')
let target
for (let i = 0; i < 100 && !target; i++) {
  await new Promise((r) => setTimeout(r, 100))
  target = await fetch('http://127.0.0.1:9229/json/list').then((r) => r.json()).then((l) => l[0], () => undefined)
}
if (!target) fail('the inspector of PID 1 did not open')

const ws = new WebSocket(target.webSocketDebuggerUrl)
await new Promise((resolve, reject) => { ws.onopen = resolve; ws.onerror = () => reject(new Error('inspector websocket failed')) })
const urls = []
const waiting = new Map()
let id = 0
ws.onmessage = (e) => {
  const m = JSON.parse(e.data)
  if (m.method === 'Debugger.scriptParsed') urls.push(m.params.url)
  else if (waiting.has(m.id)) waiting.get(m.id)(m)
}
const call = (method, params) => new Promise((resolve) => { waiting.set(++id, resolve); ws.send(JSON.stringify({ id, method, params })) })

await call('Debugger.enable')
const evaluated = await call('Runtime.evaluate', {
  expression: '({ pid: process.pid, main: process.mainModule.filename, node: process.version, sqlite: process.mainModule.require("sqlite3").VERSION })',
  returnByValue: true,
})
await call('Debugger.disable')
const self = evaluated.result?.result?.value
if (!self) fail(`could not evaluate in the server process: ${JSON.stringify(evaluated)}`)
if (self.pid !== 1 || self.main !== '/app/dist-server/index.js') fail(`attached to the wrong process: ${JSON.stringify(self)}`)

// root -> name -> set of versions
const loaded = new Map()
for (const url of urls) {
  const file = url.startsWith('file://') ? fileURLToPath(url) : url
  const at = file.lastIndexOf('/node_modules/')
  if (at < 0 || !file.startsWith('/app/')) continue
  const [a, b] = file.slice(at + '/node_modules/'.length).split('/')
  const name = a.startsWith('@') ? `${a}/${b}` : a
  const version = JSON.parse(readFileSync(`${file.slice(0, at)}/node_modules/${name}/package.json`, 'utf8')).version
  const root = file.startsWith('/app/client-react/') ? 'client' : 'server'
  if (!loaded.has(root)) loaded.set(root, new Map())
  if (!loaded.get(root).has(name)) loaded.get(root).set(name, new Set())
  loaded.get(root).get(name).add(version)
}
const server = loaded.get('server') ?? new Map()
console.log(`server process pid ${self.pid}: node ${self.node}, sqlite ${self.sqlite}`)
for (const [root, names] of loaded) console.log(`${root} packages loaded (${names.size}): ${[...names].map(([n, v]) => `${n}@${[...v].join('+')}`).sort().join(' ')}`)
for (const [name, want] of Object.entries(WANT)) {
  const got = [...(server.get(name) ?? [])].join('+') || 'not loaded'
  console.log(`server process loaded ${name} ${got}`)
  if (got !== want) fail(`the server process has ${name} ${got}, expected ${want}`)
}
if (server.has('tar')) fail('the server process loaded tar, which must not ship')
if (!/^3\.46\./.test(self.sqlite)) fail(`the server process has SQLite ${self.sqlite}, expected the system 3.46`)
console.log('server-versions ok')
process.exit(0)
