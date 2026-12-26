// Usage: node lock-guard.mjs <upstream-lock> <regenerated-lock> <overrides.json>
// Fails unless the regenerated lockfile differs from upstream's only inside the dependency closure of the overlaid packages:
// - an entry with upstream's version and integrity is otherwise upstream's too (dev, optional and peer flags aside);
// - an entry may be added, changed (in any field) or removed only if its package name is in that closure;
// - every entry is the registry.npmjs.org tarball of its own name and version, with a sha512 integrity;
// - the root entry is upstream's with the overlay's direct re-pins, and nothing else;
// - every declared dependency still resolves, to a version inside its declared range unless the overlay pins that name;
// - no entry that production reaches is marked dev or optional, so `npm ci --omit=dev --omit=optional` cannot drop it;
// - every overlay pin is realised.
// It cannot check offline that a changed entry's `dependencies` are what the registry says for that version: that stays a
// review of the lock diff. Needs npm on PATH (for its bundled semver).
import { execFileSync } from 'node:child_process'
import { readFileSync, realpathSync } from 'node:fs'
import { createRequire } from 'node:module'
import { isDeepStrictEqual } from 'node:util'

const npmCli = realpathSync(execFileSync('sh', ['-c', 'command -v npm'], { encoding: 'utf8' }).trim())
const semver = createRequire(npmCli)('semver')

const [oldPath, newPath, ovPath] = process.argv.slice(2)
const oldLock = JSON.parse(readFileSync(oldPath, 'utf8'))
const newLock = JSON.parse(readFileSync(newPath, 'utf8'))
const ov = JSON.parse(readFileSync(ovPath, 'utf8'))
const fail = []
const bad = (gate, message) => fail.push(`GATE lock-guard-${gate}: ${message}`)
const nameOf = (key) => key.slice(key.lastIndexOf('node_modules/') + 'node_modules/'.length)

if (oldLock.lockfileVersion !== 3 || newLock.lockfileVersion !== 3) bad('format', 'lockfileVersion must be 3')

const oldPk = oldLock.packages
const newPk = newLock.packages
const keys = Object.keys(newPk).filter((k) => k !== '')
const pins = { ...ov.dependencies, ...ov.overrides }

for (const key of keys) {
  const e = newPk[key]
  if (e.link) { bad('source', `${key}: link entry`); continue }
  // An alias (`name` differing from the folder) is accepted only where upstream has the same one.
  if (e.name && e.name !== nameOf(key) && oldPk[key]?.name !== e.name) bad('source', `${key}: installs the package ${e.name} under another name`)
  const name = e.name ?? nameOf(key)
  const want = `https://registry.npmjs.org/${name}/-/${name.split('/').pop()}-${String(e.version).split('+')[0]}.tgz`
  if (e.resolved !== want) bad('source', `${key}: resolved is ${e.resolved}, not the registry tarball of ${name}@${e.version}`)
  if (!e.integrity?.startsWith('sha512-')) bad('source', `${key}: no sha512 integrity`)
}

const root = structuredClone(oldPk[''])
for (const [name, version] of Object.entries(ov.dependencies)) if (root.dependencies?.[name]) root.dependencies[name] = version
// npm copies `engines` from package.json into a lockfile it rewrites; it affects no install.
const { engines, ...newRoot } = newPk['']
if (!isDeepStrictEqual(newRoot, root)) bad('root', "the root entry is not upstream's with the overlay's direct re-pins")

// closure of the overlaid names, over the dependencies of both the upstream and the new entries (a removal is justified by
// what upstream's version depended on)
const allowed = new Set(Object.keys(pins))
const queue = [...allowed]
const all = [...Object.entries(oldPk), ...Object.entries(newPk)].filter(([k]) => k !== '')
while (queue.length) {
  const n = queue.pop()
  for (const [key, e] of all) {
    if (nameOf(key) !== n) continue
    for (const d of Object.keys({ ...e.dependencies, ...e.optionalDependencies, ...e.peerDependencies })) {
      if (!allowed.has(d)) { allowed.add(d); queue.push(d) }
    }
  }
}

// dev, optional and peer flags follow from the whole tree, so they are judged by the reachability check below instead
const body = ({ dev, devOptional, optional, peer, ...rest }) => JSON.parse(JSON.stringify(rest))
const changed = []
for (const key of new Set([...Object.keys(oldPk), ...keys])) {
  if (key === '') continue
  const o = oldPk[key]
  const e = newPk[key]
  // npm fills in a `license` that upstream's lockfile lacks; it affects no install.
  if (o && e && isDeepStrictEqual(body(o), body(o.license === undefined ? { ...e, license: undefined } : e))) continue
  changed.push(key)
  // the same tarball cannot have different metadata, inside the closure or not
  if (o && e && o.version === e.version && o.integrity === e.integrity) bad('metadata', `${key}: same version and integrity as upstream, but other fields differ`)
  if (!allowed.has(nameOf(key))) bad('scope', `${key}: entry ${!e ? 'removed' : !o ? 'added' : 'changed'} outside the overlay's dependency closure`)
}

// Node's resolution over lockfile keys.
function resolve(from, name) {
  for (let base = from; ; ) {
    const key = base ? `${base}/node_modules/${name}` : `node_modules/${name}`
    if (newPk[key]) return key
    if (!base) return null
    const at = base.lastIndexOf('/node_modules/')
    base = at < 0 ? '' : base.slice(0, at)
  }
}
function edges(key) {
  const e = newPk[key]
  const meta = e.peerDependenciesMeta ?? {}
  const out = []
  for (const [n, range] of Object.entries(e.peerDependencies ?? {})) out.push([n, range, meta[n]?.optional === true])
  for (const [n, range] of Object.entries(e.dependencies ?? {})) out.push([n, range, false])
  if (key === '') for (const [n, range] of Object.entries(e.devDependencies ?? {})) out.push([n, range, false])
  for (const [n, range] of Object.entries(e.optionalDependencies ?? {})) out.push([n, range, true])
  return out
}
for (const key of ['', ...keys]) {
  for (const [name, range, optional] of edges(key)) {
    const to = resolve(key, name)
    if (!to) { if (!optional) bad('dependency', `${key || '(root)'} depends on ${name}, which no entry provides`); continue }
    const version = newPk[to].version
    const spec = range.startsWith('npm:') ? range.slice(range.lastIndexOf('@') + 1) : range
    if (!pins[name] && semver.validRange(spec) && !semver.satisfies(version, spec, { includePrerelease: true })) {
      bad('dependency', `${key || '(root)'} declares ${name} ${range}, but resolves ${version}`)
    }
  }
}

// Everything the root's production dependencies reach.
const prod = new Set()
const walk = Object.keys(newPk[''].dependencies ?? {}).map((n) => resolve('', n)).filter(Boolean)
while (walk.length) {
  const key = walk.pop()
  if (prod.has(key)) continue
  prod.add(key)
  // optional edges are left out: the production install omits them (`--omit=optional`)
  for (const [name, , optional] of edges(key)) { const to = optional ? null : resolve(key, name); if (to) walk.push(to) }
}
for (const key of prod) {
  const flag = ['dev', 'devOptional', 'optional'].find((f) => newPk[key][f])
  if (flag) bad('dev-flag', `${key} is reached by production dependencies but marked ${flag}`)
}

for (const [name, version] of Object.entries(pins)) {
  const entries = keys.filter((k) => nameOf(k) === name)
  if (!entries.length) bad('pin', `${name}: pinned but absent from the regenerated lockfile`)
  // dev-only copies (test and lint tooling, never shipped) may keep their own version
  for (const k of entries) if (!newPk[k].dev && newPk[k].version !== version) bad('pin', `${name}: pinned ${version} but a production entry has ${newPk[k].version}`)
}

console.log(`entries changed vs upstream: ${changed.length}`)
for (const k of changed.sort()) console.log(`  ${k}: ${oldPk[k]?.version ?? '(new)'} -> ${newPk[k]?.version ?? '(removed)'}`)
if (fail.length) {
  console.error(fail.join('\n'))
  process.exit(1)
}
console.log('lock-guard ok')
