// Usage: node check-client-lock.mjs <upstream client dir> <lock/client dir>
// Fails unless lock/client/pnpm-lock.yaml was generated from this upstream and differs from upstream's lockfile only as
// written out below (known-defects KD-016). The expected difference is kept here, not generated with the lock, so a change
// to it is reviewed as code.
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { join } from 'node:path'

const [upstream, lock] = process.argv.slice(2)
const problems = []
const read = (dir, file) => readFileSync(join(dir, file), 'utf8')

const pins = read(lock, 'BASE.txt').split('\n').filter((l) => l && !l.startsWith('#')).map((l) => l.split(/\s+/))
const names = pins.map((p) => p[1]).sort().join(' ')
if (names !== 'package.json pnpm-lock.yaml pnpm-workspace.yaml') problems.push(`BASE.txt must list package.json, pnpm-lock.yaml and pnpm-workspace.yaml, not: ${names}`)
for (const [want, file] of pins) {
  const have = createHash('sha256').update(readFileSync(join(upstream, file))).digest('hex')
  if (have !== want) problems.push(`upstream ${file} differs from lock/client/BASE.txt: run scripts/gen-client-lock.sh and commit lock/client/`)
}

// pnpm's lockfile: YAML documents, each opened by "---" (the second holds the dependency graph), unindented section names, entries indented by two spaces.
function parse(text) {
  const entries = new Map()
  let doc = 0
  let section = ''
  let key = ''
  for (const line of text.split('\n')) {
    if (line === '---') { doc++; section = ''; key = ''; continue }
    if (!line.trim()) continue
    if (!line.startsWith(' ')) { section = line.split(':')[0]; key = '' }
    else if (/^ {2}\S/.test(line)) key = line.trim().replace(/:( \{\})?$/, '').replace(/^'(.*)'$/, '$1')
    const id = `${doc}/${section}/${key}`
    if (!entries.has(id)) entries.set(id, [])
    else if (/^ {2}\S/.test(line)) problems.push(`entry ${id} appears twice`)
    entries.get(id).push(line)
  }
  return entries
}

const block = (...lines) => lines
const node20 = "    engines: {node: '>=20.19.0'}"
const ADDED = {
  '2/packages/dom-serializer@3.2.0': block('  dom-serializer@3.2.0:',
    '    resolution: {integrity: sha512-qSwy2wBIDAEcElArdIvo2TIarfWJuyKrtmNFPQ43l3ADeEdvXxTcmjFKb+Xw+1ryolATMQLCsecVnypTnFeHKg==}', node20),
  '2/packages/domutils@4.1.2': block('  domutils@4.1.2:',
    '    resolution: {integrity: sha512-oSgrKh9KaGyxAsJSThQksmgAExC1H+pns6jiR63KYshmOIO96L5mt77RwcjsVT9SyRH/AyjLOVqORK49HQ+XAg==}', node20),
  '2/packages/entities@9.0.0': block('  entities@9.0.0:',
    '    resolution: {integrity: sha512-oJFNDJg3kTPwAD1cNn2+WmUq4wFoo09npc3Ydf1D7ED4smRiWrsKnaLxykrTWgyGEcusc87P5dxlAleol9kpkg==}', node20),
  '2/snapshots/dom-serializer@3.2.0': block('  dom-serializer@3.2.0:', '    dependencies:',
    '      domelementtype: 3.0.0', '      domhandler: 6.0.1', '      entities: 9.0.0'),
  '2/snapshots/domutils@4.1.2': block('  domutils@4.1.2:', '    dependencies:',
    '      dom-serializer: 3.2.0', '      domelementtype: 3.0.0', '      domhandler: 6.0.1'),
  '2/snapshots/entities@9.0.0': block('  entities@9.0.0: {}'),
}
const REMOVED = ['2/packages/dom-serializer@3.1.1', '2/packages/domutils@4.0.2', '2/snapshots/dom-serializer@3.1.1', '2/snapshots/domutils@4.0.2']
// The one dependency edge that changes, on the one package that depends on domutils.
const EDITED = { '2/snapshots/htmlparser2@12.0.0': ['      domutils: 4.0.2', '      domutils: 4.1.2'] }

const before = parse(read(upstream, 'pnpm-lock.yaml'))
const after = parse(read(lock, 'pnpm-lock.yaml'))
if (before.size < 500) problems.push(`only ${before.size} entries read from upstream's lockfile`)
for (const [id, lines] of after) {
  if (!before.has(id)) {
    if (!ADDED[id]) problems.push(`${id} is added and is not an allowed addition`)
    else if (lines.join('\n') !== ADDED[id].join('\n')) problems.push(`${id} differs from the pinned block (version or integrity)`)
    continue
  }
  const [from, to] = EDITED[id] ?? []
  const want = before.get(id).map((l) => (l === from ? to : l))
  if (lines.join('\n') !== want.join('\n')) problems.push(`${id} differs from upstream in a way that is not allowed`)
}
for (const id of before.keys()) if (!after.has(id) && !REMOVED.includes(id)) problems.push(`${id} is removed and is not an allowed removal`)
for (const id of Object.keys(ADDED)) if (!after.has(id)) problems.push(`expected addition ${id} is missing`)
for (const id of REMOVED) if (after.has(id)) problems.push(`${id} should be gone`)

if (problems.length) {
  for (const p of problems.slice(0, 20)) console.error(`GATE client-lock: ${p}`)
  process.exit(1)
}
console.log('client-lock ok: domutils 4.1.2, dom-serializer 3.2.0, entities 9.0.0; nothing else differs from upstream')
