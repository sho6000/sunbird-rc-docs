// Checks .vitepress/versions.json and the version placeholders on the pages.
//
//   node scripts/versions/check.mjs                         offline, before every build
//   node scripts/versions/check.mjs --online                also asks GHCR and GitHub (npm run check-versions)
//   node scripts/versions/check.mjs --online --fail-on-new  also fails on a newer tag (the weekly workflow)
//
// Offline, it fails when:
//   - versions.json is malformed: a version is not vX.Y.Z or vX.Y.Z.N, a product's current release has no images
//     listed, an image is listed under both products, or the compatibility list leaves out the current releases
//   - a page has a {{version:...}} placeholder that does not resolve
//   - a page still has a release-todo note from npm run new-release (unfinished release notes)
//   - a setup (any .yml or .yaml under deploy/) uses a Sunbird RC image tag other than the current
//     release's, or a variable; or the Helm chart's appVersion isn't the current Registry release
//   - a page outside the release notes types an image tag (ghcr.io/sunbird-rc/<image>:vX.Y.Z) instead of using a
//     placeholder. Release notes record what shipped, so they keep their versions as written.
//
// Online, it also fails when:
//   - an image version in versions.json does not exist on GHCR
//   - the upstream docker-compose.yml at the current Registry release uses a Sunbird RC image that versions.json
//     does not list
// and reports an image with a newer tag on GHCR than the one listed (a failure with --fail-on-new).
import { readFileSync, readdirSync } from 'node:fs'
import { join, relative, resolve } from 'node:path'
import { PLACEHOLDER, VERSION, components, isNewer as newer, resolveVersion } from '../../.vitepress/versions.js'
import { github, tags } from './ghcr.mjs'

const ROOT = resolve(new URL('../..', import.meta.url).pathname)
const ONLINE = process.argv.includes('--online')
const FAIL_ON_NEW = process.argv.includes('--fail-on-new')
const versions = JSON.parse(readFileSync(join(ROOT, '.vitepress/versions.json'), 'utf8'))
const errors = []
const notes = []

// versions.json itself
const owner = {}
for (const component of components(versions)) {
  const c = versions[component]
  if (!VERSION.test(c.current ?? '')) errors.push(`versions.json: ${component}.current "${c.current}" is not vX.Y.Z or vX.Y.Z.N`)
  if (!c.releases?.[c.current]) errors.push(`versions.json: ${component} has no images listed for its current release ${c.current}`)
  for (const [release, images] of Object.entries(c.releases ?? {})) {
    if (!VERSION.test(release)) errors.push(`versions.json: ${component} release "${release}" is not vX.Y.Z or vX.Y.Z.N`)
    for (const [image, version] of Object.entries(images)) {
      if (!VERSION.test(version)) errors.push(`versions.json: ${component} ${release} ${image} "${version}" is not vX.Y.Z or vX.Y.Z.N`)
      if (owner[image] && owner[image] !== component) errors.push(`versions.json: ${image} is listed under both ${owner[image]} and ${component}`)
      owner[image] = component
    }
  }
}
const compatibility = versions.compatibility ?? []
for (const row of compatibility) {
  for (const v of [row.registry, ...(row.credentials ?? [])]) {
    if (!VERSION.test(v ?? '')) errors.push(`versions.json: compatibility has "${v}", which is not vX.Y.Z or vX.Y.Z.N`)
  }
}
const currentRow = compatibility.find((row) => row.registry === versions.registry?.current)
if (!currentRow) errors.push(`versions.json: compatibility has no row for the current Registry release ${versions.registry?.current}`)
else if (!currentRow.credentials?.includes(versions.credentials?.current)) {
  errors.push(`versions.json: compatibility does not pair Registry ${versions.registry.current} with the current Credentials release ${versions.credentials?.current}`)
}

// The pages
const isReleaseNotes = (file) => file.split('/').includes('releases')
function pages(dir) {
  for (const e of readdirSync(dir, { withFileTypes: true })) {
    if (['node_modules', '.vitepress', '.git', 'public', 'openapi', 'scripts'].includes(e.name)) continue
    const p = join(dir, e.name)
    if (e.isDirectory()) { pages(p); continue }
    if (!e.name.endsWith('.md') || e.name === 'README.md') continue
    const file = relative(ROOT, p)
    readFileSync(p, 'utf8').split('\n').forEach((line, i) => {
      const where = `${file}:${i + 1}`
      if (line.includes('release-todo')) errors.push(`${where}: unfinished release notes; finish the text and remove the release-todo note`)
      for (const m of line.matchAll(PLACEHOLDER)) {
        const value = resolveVersion(versions, m[1], m[2])
        if (value instanceof Error) errors.push(`${where}: ${m[0]}: ${value.message}`)
      }
      if (isReleaseNotes(file)) return
      for (const m of line.matchAll(/ghcr\.io\/sunbird-rc\/([a-z0-9-]+):(v\d+\.\d+\.\d+(?:\.\d+)?)/g)) {
        const hint = owner[m[1]] ? `{{version:${owner[m[1]]}:${m[1]}}}` : `a placeholder, after adding ${m[1]} to versions.json`
        errors.push(`${where}: ${m[0]} is typed in; use ${hint}`)
      }
    })
  }
}
pages(ROOT)

// The setups (deploy/) write every Sunbird RC image tag in full: each must be the version
// versions.json gives for the current release, and none may come from a variable
const currentImages = Object.fromEntries(components(versions).flatMap((c) => Object.entries(versions[c].releases?.[versions[c].current] ?? {}).map(([img, v]) => [img, { v, c }])))
// The Helm chart's appVersion is the current Registry release
for (const name of readdirSync(join(ROOT, 'deploy'), { recursive: true }).filter((n) => n.endsWith('Chart.yaml'))) {
  const m = readFileSync(join(ROOT, 'deploy', name), 'utf8').match(/^appVersion:\s*"?([^"\s]+)"?/m)
  if (m && m[1] !== versions.registry.current) errors.push(`deploy/${name}: appVersion ${m[1]}, but the current Registry release is ${versions.registry.current}`)
}
const exampleYaml = readdirSync(join(ROOT, 'deploy'), { recursive: true }).filter((n) => /\.ya?ml$/.test(n))
for (const name of exampleYaml) {
  const file = `deploy/${name}`
  readFileSync(join(ROOT, file), 'utf8').split('\n').forEach((line, i) => {
    for (const m of line.matchAll(/ghcr\.io\/sunbird-rc\/([a-z0-9-]+):(\S+)/g)) {
      const [, image, tag] = m
      const want = currentImages[image]
      if (!want) errors.push(`${file}:${i + 1}: ${image} isn't in the current release in versions.json`)
      else if (tag.includes('$')) errors.push(`${file}:${i + 1}: write ${image}'s version in full (${want.v}), not as a variable`)
      else if (tag !== want.v) errors.push(`${file}:${i + 1}: ${image}:${tag}, but ${want.c} ${versions[want.c].current} has ${want.v}`)
    }
  })
  // images.yaml's form: a repository line, then its tag
  const content = readFileSync(join(ROOT, file), 'utf8')
  for (const m of content.matchAll(/repository:\s*"?ghcr\.io\/sunbird-rc\/([a-z0-9-]+)"?\s*\n\s*tag:\s*"?([^"\s]+)/g)) {
    const [, image, tag] = m
    const line = content.slice(0, m.index).split('\n').length
    const want = currentImages[image]
    if (!want) errors.push(`${file}:${line}: ${image} isn't in the current release in versions.json`)
    else if (tag.includes('$')) errors.push(`${file}:${line + 1}: write ${image}'s version in full (${want.v}), not as a variable`)
    else if (tag !== want.v) errors.push(`${file}:${line + 1}: ${image} tag ${tag}, but ${want.c} ${versions[want.c].current} has ${want.v}`)
  }
}

// GHCR and upstream
if (ONLINE) {
  for (const component of components(versions)) {
    const c = versions[component]
    for (const [image, version] of Object.entries(c.releases?.[c.current] ?? {})) {
      const all = await tags(image)
      if (!all) { errors.push(`GHCR: no image ghcr.io/sunbird-rc/${image} (${component})`); continue }
      if (!all.includes(version)) errors.push(`GHCR: ghcr.io/sunbird-rc/${image} has no tag ${version} (${component} ${c.current})`)
      const latest = all.filter((t) => VERSION.test(t)).reduce((a, b) => (!a || newer(b, a) ? b : a), null)
      if (latest && newer(latest, version)) notes.push(`GHCR: ghcr.io/sunbird-rc/${image} has ${latest}, newer than ${version} (${component})`)
    }
  }
  // Every Sunbird RC image the release's compose file pulls should be listed
  const release = versions.registry.current
  const res = await github(`contents/docker-compose.yml?ref=${release}`, 'application/vnd.github.raw')
  if (!res.ok) errors.push(`upstream: could not fetch docker-compose.yml at ${release} (${res.status})`)
  else {
    const used = new Set([...(await res.text()).matchAll(/ghcr\.io\/sunbird-rc\/([a-z0-9-]+)/g)].map((m) => m[1]))
    for (const image of used) if (!owner[image]) errors.push(`upstream: docker-compose.yml at ${release} uses ghcr.io/sunbird-rc/${image}, which versions.json does not list`)
  }
}

if (FAIL_ON_NEW) errors.push(...notes)
else for (const n of notes) console.log(`note: ${n}`)
if (errors.length) {
  console.error(`Version check failed (${errors.length}):\n${errors.map((e) => `  - ${e}`).join('\n')}`)
  process.exit(1)
}
console.log(`Version check passed${ONLINE ? ' (with GHCR and upstream)' : ''}.`)
