// Adds a new Registry or Credentials release to the docs: the mechanical part. Writing the release notes is left to a
// person, from the commit list this puts in them; the build fails until they are finished (see release-todo below).
//
//   npm run new-release -- credentials v2.1.0.2              a Credentials-only release
//   npm run new-release -- registry v2.1.1                   a Registry-only release
//   npm run new-release -- both v2.2.0                       a release of both
//   ... --registry v2.1.0         the Registry release a Credentials-only release runs with (default: the current one)
//   ... --core ../sunbird-rc-core use a local checkout of sunbird-rc-core instead of cloning it
//   ... --api-docs                also regenerate the API reference (npm run api-docs; needs Docker), and list the
//                                 fields and operations that are new, for x-since tags
//   ... --dry-run                 show what it would do and change nothing
//
// It needs the release tag in sunbird-rc-core and its images on GHCR (a release counts when its images are published,
// whether or not it has a GitHub release). It then:
//   1. records the release in .vitepress/versions.json: the version of each image (the new version where GHCR has it,
//      otherwise the previous one, reported), makes it current and adds it to the compatibility list
//   2. writes <product>/releases/<version>.md: header, the GitHub release or a compare link, the commits that touch
//      the product (for the writer), the images, and release-todo notes for the parts a person writes
//   3. adds it to the product's release list, the sidebar, the releases overview and "Upgrading"
//   4. with --api-docs, regenerates the API reference and lists what is new in it
// Every release-todo note fails the build (scripts/versions/check.mjs) until it is replaced with the real text.
import { execFileSync } from 'node:child_process'
import { existsSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import yaml from 'js-yaml'
import { VERSION } from '../../.vitepress/versions.js'
import { github, tags } from './ghcr.mjs'

const ROOT = resolve(new URL('../..', import.meta.url).pathname)
const args = process.argv.slice(2)
const opt = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined }
const flag = (name) => args.includes(name)
const positional = args.filter((a, i) => !a.startsWith('--') && !['--registry', '--core'].includes(args[i - 1]))
const [which, version] = positional
const DRY = flag('--dry-run')

const PRODUCTS = {
  registry: { label: 'Registry', dir: 'registry' },
  credentials: { label: 'Credentials', dir: 'credentials' },
}
// The Credentials services' source; every other change belongs to the Registry
const CREDENTIALS_PATHS = ['services/identity-service', 'services/credential-schema', 'services/credentials-service', 'services/oid4vc-service']

function fail(message) {
  console.error(`new-release: ${message}`)
  process.exit(1)
}
if (!['registry', 'credentials', 'both'].includes(which) || !VERSION.test(version ?? '')) {
  fail('usage: npm run new-release -- <registry|credentials|both> <vX.Y.Z or vX.Y.Z.N> [--registry vX.Y.Z] [--core <path>] [--api-docs] [--dry-run]')
}
const products = which === 'both' ? ['registry', 'credentials'] : [which]

const read = (f) => readFileSync(join(ROOT, f), 'utf8')
const changes = new Map() // file -> new text, written at the end (nothing is written with --dry-run)
const text = (f) => changes.get(f) ?? read(f)
const put = (f, t) => changes.set(f, t)
const todo = []

const versions = JSON.parse(read('.vitepress/versions.json'))
for (const p of products) {
  if (versions[p].releases?.[version]) fail(`${PRODUCTS[p].label} ${version} is already in .vitepress/versions.json`)
}
const previous = Object.fromEntries(products.map((p) => [p, versions[p].current]))
const runsWith = which === 'credentials' ? (opt('--registry') ?? versions.registry.current) : undefined

// The release's source: the tag, its date and the commits since the previous release
const core = opt('--core') ? resolve(opt('--core')) : mkdtempSync(join(tmpdir(), 'rc-core-'))
const git = (...a) => execFileSync('git', ['-C', core, ...a], { encoding: 'utf8', maxBuffer: 64 << 20 })
if (opt('--core')) git('fetch', '--tags', '--quiet')
else execFileSync('git', ['clone', '--quiet', '--filter=blob:none', '--no-checkout', 'https://github.com/Sunbird-RC/sunbird-rc-core.git', core])
try {
  git('rev-parse', '--verify', '--quiet', `refs/tags/${version}`)
} catch {
  fail(`sunbird-rc-core has no tag ${version}`)
}
const date = git('log', '-1', '--format=%cs', version).trim()
const longDate = new Date(`${date}T00:00:00Z`).toLocaleDateString('en-GB', { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' })
const commitsFor = (p) => {
  const paths = p === 'credentials' ? CREDENTIALS_PATHS : ['.', ...CREDENTIALS_PATHS.map((x) => `:!${x}`)]
  return git('log', '--no-merges', '--format=%s', `${previous[p]}..${version}`, '--', ...paths).trim().split('\n').filter(Boolean)
}
const composeAtTag = (() => { try { return git('show', `${version}:docker-compose.yml`) } catch { return '' } })()
if (!opt('--core')) rmSync(core, { recursive: true, force: true })

const ghRelease = await (async () => {
  const res = await github(`releases/tags/${version}`)
  return res.ok ? res.json() : null
})()

// 1. versions.json: each image at the new version where GHCR has it, otherwise kept at its previous version
const kept = {}
for (const p of products) {
  const before = versions[p].releases[previous[p]]
  const images = {}
  for (const [image, was] of Object.entries(before)) {
    const all = await tags(image)
    if (all?.includes(version)) images[image] = version
    else { images[image] = was; (kept[p] ??= []).push(`${image} (no ${version} image; kept ${was})`) }
  }
  if (!Object.values(images).includes(version)) fail(`GHCR has no ${version} image for any ${PRODUCTS[p].label} service; is it published yet?`)
  versions[p].releases = { [version]: images, ...versions[p].releases }
  versions[p].current = version
}
const listed = new Set(products.flatMap((p) => Object.keys(versions[p].releases[version])).concat(
  Object.keys(versions.registry.releases[versions.registry.current]), Object.keys(versions.credentials.releases[versions.credentials.current])))
const unlisted = [...new Set([...composeAtTag.matchAll(/ghcr\.io\/sunbird-rc\/([a-z0-9-]+)/g)].map((m) => m[1]))].filter((i) => !listed.has(i))
if (unlisted.length) todo.push(`docker-compose.yml at ${version} uses images versions.json does not list: ${unlisted.join(', ')}. Add them to the right product by hand.`)

const compat = versions.compatibility ?? (versions.compatibility = [])
if (which === 'credentials') {
  const row = compat.find((r) => r.registry === runsWith)
  if (row) row.credentials.unshift(version)
  else compat.unshift({ registry: runsWith, credentials: [version] })
} else {
  const creds = which === 'both' ? version : versions.credentials.current
  compat.unshift({ registry: version, credentials: [creds] })
  if (which === 'registry') todo.push(`Check that Registry ${version} works with Credentials ${creds}, as the compatibility list now says.`)
}
put('.vitepress/versions.json', JSON.stringify(versions, null, 2) + '\n')

// 2. The release notes page
const runsLine = which === 'credentials' ? `**Runs with:** Registry \`${runsWith}\`` : which === 'registry' ? `**Runs with:** Credentials \`${versions.credentials.current}\`` : ''
const compare = (p) => `https://github.com/Sunbird-RC/sunbird-rc-core/compare/${previous[p]}...${version}`
for (const p of products) {
  const { label, dir } = PRODUCTS[p]
  const file = `${dir}/releases/${version}.md`
  if (existsSync(join(ROOT, file))) fail(`${file} already exists`)
  const commits = commitsFor(p)
  const source = ghRelease
    ? `See also the [GitHub release](${ghRelease.html_url}).`
    : `::: info\nThere is no GitHub release for this tag. These notes are written from\n[the changes between \`${previous[p]}\` and \`${version}\`](${compare(p)}).\n:::`
  const images = Object.entries(versions[p].releases[version]).map(([i, v]) => `| \`ghcr.io/sunbird-rc/${i}:${v}\` | ${v === version ? 'New' : `Unchanged (no \`${version}\` image)`} |`)
  const notes = [
    '<!-- release-todo: write the changes from the commits and the GitHub release below, in the style of the other',
    `     release notes, then delete this note. Commits touching ${label} between ${previous[p]} and ${version}:`,
    ...commits.map((c) => `     - ${c.replace(/--/g, '-')}`),
    ...(ghRelease?.body ? ['', '     GitHub release notes:', ...ghRelease.body.replace(/--/g, '-').split('\n').map((l) => `     ${l}`)] : []),
    '-->',
  ]
  put(file, [
    '---',
    `title: "${version}"`,
    'description: "<!-- release-todo: one sentence on what this release changes -->"',
    '---',
    '',
    `# ${version}`,
    '',
    `**Tag:** \`${version}\`\\`,
    `**Released:** ${longDate}${runsLine ? '\\' : ''}`,
    ...(runsLine ? [runsLine] : []),
    '',
    '***',
    '',
    `<!-- release-todo: an introduction: what kind of release this is (${which === 'both' ? 'Registry and Credentials' : `${label} only`}) and what it is for -->`,
    '',
    source,
    '',
    '## Changes',
    '',
    ...notes,
    '',
    '## Images',
    '',
    '| Image | In this release |',
    '| --- | --- |',
    ...images,
    '',
    `## Upgrading from ${previous[p]}`,
    '',
    `<!-- release-todo: what someone on ${previous[p]} needs to do: images to pin, settings that changed, behaviour changes -->`,
    '',
  ].join('\n'))
}

// 3. Release lists, sidebar, overview and "Upgrading"
for (const p of products) {
  const { label, dir } = PRODUCTS[p]
  // The product's release list: drop the "latest" marks, add the new release first
  const list = `${dir}/releases.md`
  let s = text(list).replace(/: latest release\]/g, ']').replace(/^(## v[^\n]*?) \(latest\)$/m, '$1')
  const at = s.search(/^## v/m)
  if (at < 0) fail(`no "## v..." heading in ${list}`)
  const scope = which === 'both' ? 'Registry and Credentials' : which === 'credentials' ? `Credentials only, runs with Registry \`${runsWith}\`` : 'Registry only'
  s = s.slice(0, at) + [
    `<!-- release-todo: a title after the version ("## ${version}: ..."), the kind (fixes, features...) and a one-paragraph summary -->`,
    `## ${version}`,
    '',
    `*${date} · ${scope}*`,
    '',
    '::: card',
    `[${version}: latest release](/${dir}/releases/${version})`,
    ':::',
    '',
    '---',
    '',
    '',
  ].join('\n') + s.slice(at)
  put(list, s)

  // The sidebar: the new release first, marked latest
  const sidebar = JSON.parse(text('.vitepress/sidebar.json'))
  const find = (items) => { for (const i of items ?? []) { if (i.link === `/${dir}/releases`) return i; const f = find(i.items); if (f) return f } }
  const group = find(sidebar)
  if (!group) fail(`no "/${dir}/releases" entry in .vitepress/sidebar.json`)
  for (const i of group.items) i.text = i.text.replace(/ \(latest\)$/, '')
  group.items.unshift({ text: `${version} (latest)`, link: `/${dir}/releases/${version}` })
  put('.vitepress/sidebar.json', JSON.stringify(sidebar, null, 2) + '\n')

  // The overview's table: the release date
  const overview = text('use/releases.md').replace(new RegExp(`^(\\| ${label} \\| [^|]+ \\| )[^|]+( \\|)$`, 'm'), `$1${longDate}$2`)
  put('use/releases.md', overview)

  // "Upgrading": the release first in the product's list of versions
  const adopters = text('use/upgrading.md')
  const heading = `**${label}**\n\n`
  if (adopters.includes(heading)) put('use/upgrading.md', adopters.replace(heading, `${heading}* [${version}](/${dir}/releases/${version})\n`))
  else todo.push(`Add ${label} ${version} to "Previous versions" in use/upgrading.md.`)

  // The setups in deploy/: their Compose files and Helm values write each image tag in full, so move this product's
  // images on; the Helm chart's appVersion follows the Registry release
  if (p === 'registry') {
    for (const name of readdirSync(join(ROOT, 'deploy'), { recursive: true }).filter((n) => n.endsWith('Chart.yaml'))) {
      const file = `deploy/${name}`
      put(file, text(file).replace(/^appVersion:.*$/m, `appVersion: "${version}"`))
    }
  }
  const release = versions[p].releases[version]
  for (const name of readdirSync(join(ROOT, 'deploy'), { recursive: true }).filter((n) => /\.ya?ml$/.test(n))) {
    const file = `deploy/${name}`
    const before = text(file)
    const after = before
      .replace(/ghcr\.io\/sunbird-rc\/([a-z0-9-]+):(\S+)/g, (m, image) => (image in release ? `ghcr.io/sunbird-rc/${image}:${release[image]}` : m))
      .replace(/(repository:\s*"?ghcr\.io\/sunbird-rc\/([a-z0-9-]+)"?\s*\n\s*tag:\s*"?)([^"\s]+)/g, (m, head, image) => (image in release ? `${head}${release[image]}` : m))
    if (after !== before) {
      put(file, after)
      todo.push(`Run deploy/${name.split('/').slice(0, 2).join('/')} against ${PRODUCTS[p].label} ${version} (see its README) to check it still works.`)
    }
  }

}
{
  // The overview: a section for the release, before the newest one
  let s = text('use/releases.md')
  const at = s.search(/^## v/m)
  const scope = which === 'both' ? 'Registry and Credentials' : `${PRODUCTS[which].label} only`
  const cards = products.map((p) => `::: card\n[${PRODUCTS[p].label} ${version}](/${PRODUCTS[p].dir}/releases/${version})\n:::\n`)
  s = s.slice(0, at) + [
    `<!-- release-todo: a title after the version ("## ${version}: ...") and a short summary of the release -->`,
    `## ${version}`,
    '',
    `**Released ${longDate}** · Tagged \`${version}\` · ${scope}`,
    '',
    cards.join('\n'),
    '',
  ].join('\n') + s.slice(at)
  put('use/releases.md', s)
}

// Write, or show what would change
for (const [f, t] of changes) {
  if (DRY) console.log(`would write ${f}`)
  else writeFileSync(join(ROOT, f), t)
}
if (DRY) {
  console.log('\n--dry-run: nothing written. versions.json would become:\n' + changes.get('.vitepress/versions.json'))
  process.exit(0)
}
console.log(`Added ${products.map((p) => PRODUCTS[p].label).join(' and ')} ${version} (tagged ${date}${ghRelease ? ', with a GitHub release' : ', no GitHub release'}).`)
for (const [p, list] of Object.entries(kept)) console.log(`${PRODUCTS[p].label} images kept at their previous version:\n${list.map((l) => `  - ${l}`).join('\n')}`)

// 4. The API reference
if (flag('--api-docs')) {
  const specFiles = ['identity-api', 'schema-api', 'issue-api', 'oid4vc-api', 'registry-api', 'metrics-api', 'keycloak-api']
  const shape = (f) => {
    const spec = yaml.load(read(`openapi/${f}.yaml`))
    const fields = Object.entries(spec.components?.schemas ?? {}).flatMap(([s, d]) => Object.keys(d.properties ?? {}).map((k) => `field ${s}.${k}`))
    const ops = Object.entries(spec.paths ?? {}).flatMap(([path, item]) => Object.keys(item).map((m) => `operation ${m.toUpperCase()} ${path}`))
    return new Set([...fields, ...ops])
  }
  const before = Object.fromEntries(specFiles.map((f) => [f, shape(f)]))
  execFileSync('node', [join(ROOT, 'scripts/api-docs/generate.mjs')], { stdio: 'inherit' })
  for (const f of specFiles) {
    const added = [...shape(f)].filter((x) => !before[f].has(x))
    if (added.length) todo.push(`New in openapi/${f}.yaml (add x-since: ${version} in openapi/overlays/${f}.yaml where the release notes mention them):\n${added.map((a) => `      ${a}`).join('\n')}`)
  }
} else {
  todo.push('Regenerate the API reference: npm run api-docs (needs Docker). The build fails until the specs match versions.json.')
}

todo.unshift('Finish the release notes: search for release-todo (the build fails until none is left).')
todo.push(`Update .vitepress/capabilities.json for what this release adds or changes: new capabilities (with "since": "${version}"), and status changes (an Experimental capability now Released, one that is now Legacy). The matrix, badges and cards on learn/core-capabilities.md follow.`)
todo.push('Check the pages that describe the current release by hand: the pin file on registry/install/docker-compose.md and use/upgrading.md, "Before you upgrade" in use/upgrading.md, "What\'s new" in use/releases.md, and learn/roadmap.md.')
todo.push('Run npm run check-versions, then npm run build.')
console.log(`\nStill to do:\n${todo.map((t, i) => `  ${i + 1}. ${t}`).join('\n')}`)
