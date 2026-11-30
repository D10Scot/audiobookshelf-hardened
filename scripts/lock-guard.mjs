// Usage: node lock-guard.mjs <upstream-lock> <regenerated-lock> <overrides.json>
// Fails unless the regenerated lockfile differs from upstream's only inside the dependency closure of the overlaid packages
// (in the production tree), every entry comes from registry.npmjs.org with a sha512 integrity, and every overlay pin is realised.
import { readFileSync } from 'node:fs'

const [oldPath, newPath, ovPath] = process.argv.slice(2)
const oldLock = JSON.parse(readFileSync(oldPath, 'utf8'))
const newLock = JSON.parse(readFileSync(newPath, 'utf8'))
const ov = JSON.parse(readFileSync(ovPath, 'utf8'))
const fail = []
const nameOf = (key) => key.slice(key.lastIndexOf('node_modules/') + 'node_modules/'.length)

if (oldLock.lockfileVersion !== 3 || newLock.lockfileVersion !== 3) fail.push('lockfileVersion must be 3')

for (const [key, e] of Object.entries(newLock.packages)) {
  if (key === '') continue
  if (e.link) { fail.push(`${key}: link entry`); continue }
  if (!e.resolved?.startsWith('https://registry.npmjs.org/')) fail.push(`${key}: resolved is not registry.npmjs.org (${e.resolved})`)
  if (!e.integrity?.startsWith('sha512-')) fail.push(`${key}: no sha512 integrity`)
}

const pins = { ...ov.dependencies, ...ov.overrides }
// closure of the overlaid names in the new lock (by package name, over dependencies and optionalDependencies)
const byName = new Map()
for (const [key, e] of Object.entries(newLock.packages)) {
  if (key === '') continue
  const n = nameOf(key)
  if (!byName.has(n)) byName.set(n, [])
  byName.get(n).push(e)
}
const allowed = new Set(Object.keys(pins))
const queue = [...allowed]
while (queue.length) {
  const n = queue.pop()
  for (const e of byName.get(n) ?? []) {
    for (const d of Object.keys({ ...e.dependencies, ...e.optionalDependencies })) {
      if (!allowed.has(d)) { allowed.add(d); queue.push(d) }
    }
  }
}

const changed = []
for (const [key, e] of Object.entries(newLock.packages)) {
  if (key === '' || e.dev) continue
  const o = oldLock.packages[key]
  if (!o || o.version !== e.version || o.integrity !== e.integrity) changed.push(key)
}
for (const key of changed) if (!allowed.has(nameOf(key))) fail.push(`${key}: production entry changed outside the overlay's dependency closure`)

for (const [name, version] of Object.entries(pins)) {
  const entries = byName.get(name) ?? []
  if (!entries.length) fail.push(`${name}: pinned but absent from the regenerated lockfile`)
  // dev-only copies (test and lint tooling, never shipped) may keep their own version
  for (const e of entries) if (!e.dev && e.version !== version) fail.push(`${name}: pinned ${version} but a production entry has ${e.version}`)
}

console.log(`production entries changed vs upstream: ${changed.length}`)
for (const k of changed.sort()) console.log(`  ${k}: ${oldLock.packages[k]?.version ?? '(new)'} -> ${newLock.packages[k].version}`)
if (fail.length) {
  console.error(`lock-guard FAILED:\n  ${fail.join('\n  ')}`)
  process.exit(1)
}
console.log('lock-guard ok')
