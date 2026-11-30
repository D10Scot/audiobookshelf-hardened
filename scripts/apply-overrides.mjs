// Usage: node apply-overrides.mjs <package.json> <overrides.json>
// Re-pins direct dependencies and adds npm `overrides`. Fails closed if the overlay does not fit upstream's manifest.
import { readFileSync, writeFileSync } from 'node:fs'

const [pkgPath, ovPath] = process.argv.slice(2)
const pkg = JSON.parse(readFileSync(pkgPath, 'utf8'))
const ov = JSON.parse(readFileSync(ovPath, 'utf8'))

if (pkg.overrides) throw new Error('upstream package.json already has "overrides"; merge policy needed')
for (const [name, version] of Object.entries(ov.dependencies)) {
  if (!pkg.dependencies?.[name]) throw new Error(`overlay re-pins ${name}, which is not a direct dependency of upstream`)
  if (!/^\d+\.\d+\.\d+$/.test(version)) throw new Error(`overlay version for ${name} must be exact: ${version}`)
  console.log(`dependencies.${name}: ${pkg.dependencies[name]} -> ${version}`)
  pkg.dependencies[name] = version
}
for (const [name, version] of Object.entries(ov.overrides)) {
  if (pkg.dependencies?.[name] || pkg.devDependencies?.[name]) throw new Error(`${name} is a direct dependency; move it to "dependencies" in the overlay`)
  if (!/^\d+\.\d+\.\d+$/.test(version)) throw new Error(`overlay version for ${name} must be exact: ${version}`)
}
pkg.overrides = ov.overrides
writeFileSync(pkgPath, JSON.stringify(pkg, null, 2) + '\n')
