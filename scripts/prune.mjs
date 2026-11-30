// Usage: node prune.mjs <dir containing package.json and node_modules>
// Removes every installed package that is not reachable from the root's `dependencies`, treating sqlite3's install-only
// dependencies (prebuild-install, tar, node-addon-api) as absent. Also removes npm's hidden lockfile and .bin, which
// would otherwise still list the removed packages for scanners.
import { existsSync, readFileSync, readdirSync, rmSync, realpathSync, lstatSync } from 'node:fs'
import { dirname, join } from 'node:path'

const root = realpathSync(process.argv[2])
const SKIP = { sqlite3: new Set(['prebuild-install', 'tar', 'node-addon-api']) }
const readPkg = (dir) => JSON.parse(readFileSync(join(dir, 'package.json'), 'utf8'))

function resolve(fromDir, name) {
  for (let d = fromDir; ; d = dirname(d)) {
    const cand = join(d, 'node_modules', name)
    if (existsSync(join(cand, 'package.json'))) return cand
    if (d === root || d === dirname(d)) return null
  }
}

const keep = new Set()
const stack = [root]
while (stack.length) {
  const dir = stack.pop()
  const pkg = readPkg(dir)
  const skip = SKIP[pkg.name] ?? new Set()
  for (const name of Object.keys({ ...pkg.dependencies, ...(dir === root ? {} : pkg.optionalDependencies) })) {
    if (skip.has(name)) continue
    const found = resolve(dir, name)
    if (!found) { if (!pkg.optionalDependencies?.[name]) throw new Error(`${pkg.name}: dependency ${name} not installed`); continue }
    if (!keep.has(found)) { keep.add(found); stack.push(found) }
  }
}

const removed = []
function walk(nm) {
  for (const ent of readdirSync(nm)) {
    if (ent.startsWith('.')) continue
    const dirs = ent.startsWith('@') ? readdirSync(join(nm, ent)).map((s) => join(nm, ent, s)) : [join(nm, ent)]
    for (const d of dirs) {
      if (!lstatSync(d).isDirectory()) continue
      if (!keep.has(d)) { removed.push(d.slice(root.length + 1)); rmSync(d, { recursive: true, force: true }); continue }
      if (existsSync(join(d, 'node_modules'))) walk(join(d, 'node_modules'))
    }
    if (ent.startsWith('@') && existsSync(join(nm, ent)) && readdirSync(join(nm, ent)).length === 0) rmSync(join(nm, ent), { recursive: true })
  }
}
walk(join(root, 'node_modules'))
rmSync(join(root, 'node_modules', '.package-lock.json'), { force: true })
rmSync(join(root, 'node_modules', '.bin'), { recursive: true, force: true })
console.log(`kept ${keep.size} packages, removed ${removed.length}:`)
for (const r of removed.sort()) console.log('  - ' + r)
