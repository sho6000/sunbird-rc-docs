# Sunbird RC documentation

Source for the Sunbird RC docs, built with [VitePress](https://vitepress.dev) and published at
<https://mysticmind.github.io/sunbird-rc-docs/> (and at rc.sunbird.org once the repo moves to the Sunbird-RC
organisation; see "Publishing"). Every page is a Markdown file, and its path in this repo is its URL on the site:
`use/getting-started.md` is `<site>/use/getting-started`.

## Run it locally

You need Node.js 20 or later.

```bash
npm install
npm run dev        # live preview at http://localhost:5173
npm run build      # production build into .vitepress/dist
npm run preview    # serve the production build at http://localhost:4173
```

`npm run build` first runs four checks: the API docs, the versions, the capabilities (see "API reference",
"Releases" and "Capabilities") and the pages (`npm run check-pages`: no comments in shell blocks or in the shell
script regions they show, every script region a page shows exists, a wait for a background port-forward's port before
it's used, no Postman-style requests (`{{variable}}` placeholders, cURL and HTTPie tabs), repository links and images
and videos that exist); then it fails on broken internal links. Run it before opening a
pull request.

## Fix or add a page

1. Click **Edit this page on GitHub** at the bottom of any page, or find the file using the URL.
2. Make the change and open a pull request against `main`.
3. To add a page, create the Markdown file and add it to `.vitepress/sidebar.json` (this replaces GitBook's
   `SUMMARY.md`). The sidebar is grouped by task: Learn, Get started, Registry, Credentials, Reference and
   Community. Registry and Credentials are self-contained, because each can be used on its own.
4. Start each page with front matter. The `description` is shown in search results and in `llms.txt`:

   ```markdown
   ---
   title: "Registry with Docker Compose"
   description: "Run the full Sunbird RC stack on one machine with Docker Compose."
   ---
   ```

Images go in `public/images/` and are referenced as `/images/<name>.png`; demo recordings go in `public/media/`. Name
each file by what it shows, in lowercase with hyphens, grouped in a folder by where it's used (`adopters/divoc.png`,
`community/github-new-issue.png`, `education-1-wallet-setup.mp4`). Give every image alt text, and every demo video a
`label`.

## What goes where

| Path | Contents |
| --- | --- |
| `index.md` | The home page: the DPG positioning, one card per audience (decision-makers, architects and implementation teams, developers), each linking to its reading path on `learn/where-to-start.md`, then what it enables, adopting at your own pace, and "See it in action" (sandbox, demos, reference implementations, adopters) |
| `learn/`, `use/`, `community/`, `help/` | Learn ("Where to start", then Understand: Overview, How it works and the two primers; See it in action: use cases and demos, adopters; and Evaluate: capabilities, standards, what you get, security and privacy, tested setups, Roadmap), Get started (`use/`: Get started, Requirements, Kubernetes with Helm, Upgrading, Troubleshooting, What's new), Community, and Reference (`help/`: FAQs, Glossary, attributions) |
| `registry/` | Everything for the Registry: `index.md` (the landing page: what it is, its capabilities, and links to set up, integrate and operate), `architecture/`, `install/` (Docker Compose), `schemas/` (with attestation policies and existing data stores), `configure/`, `identity/`, `develop/`, `api-reference/`, `releases/` |
| `credentials/` | Everything for Credentials: `index.md` (the landing page), `architecture/`, `install/` (Docker Compose), `guides/`, `wallets/`, `develop/`, `api-reference/`, `releases/` |
| `openapi/` | OpenAPI specs generated from the current release (see "API reference"), and `overlays/` with hand-written additions to them |
| `public/` | Served as-is: the site's logo (`logo.svg`), its icons (`favicon.svg`, `favicon-32.png`, and `apple-touch-icon.png`, the name iOS looks for), `CNAME` (the custom domain, for GitHub Pages), and `images/` and `media/` (see "Fix or add a page") |
| `deploy/` | The Docker Compose setups and the Helm chart that the setup pages use (see "Deployment files"); not part of the site |
| `.vitepress/config.mts` | Site settings (see "Site settings"), navigation and plugins |
| `.vitepress/sidebar.json` | The sidebar, shared by every page. Edit it directly; `npm run new-release` adds release entries. |
| `.vitepress/capabilities.json` | Each capability's status, the release it arrived in and the page that documents it (see "Capabilities") |
| `.vitepress/versions.json` | The current Registry and Credentials releases, the image versions that go with each, and which releases work together (see "Releases") |
| `.vitepress/theme/custom.css` | Brand colours and the site's styles (callouts, steps, tables, home page) |
| `.vitepress/theme/index.ts` | Registers the components below, and adds image zoom and the behaviour described under "Built in" |
| `.vitepress/theme/components/` | The components listed under "Writing syntax", the Mermaid renderer, the announcements, the newsletter box and the DPG badge |
| `testing/` | How the setups are tested: the scenarios, their checks and the brief for an independent run (not part of the site) |
| `scripts/` | API docs generation and check (`api-docs/`), the version check and `npm run new-release` (`versions/`), the capability check (`capabilities/`), and the pages' command check (`pages/`) |

## Writing syntax

Pages are plain Markdown, with no HTML: use Markdown tables, links, images and emphasis. Where Markdown has
no form for something (a video, a redrawn diagram), use a component. On top of standard Markdown:

| Use | Syntax |
| --- | --- |
| Callout | `::: info`, `::: tip`, `::: warning`, `::: danger`, closed with `:::`. They show as Note, Tip, Caution and Danger |
| Tabs | `::: tabs`, then `== Tab title` before each tab. `::: tabs key:language` keeps every group with that key on the same tab |
| Numbered steps | `:::: steps` wrapping one `::: step` per step |
| Two columns | `:::: columns` wrapping two `::: column` blocks |
| Link card | `::: card` around a single link |
| API operation | `<ApiOperation spec="issue-api" path="/credentials/issue" method="post" />`, from the spec in `openapi/`. It shows the parameters, body, responses and a curl example, with the base address and token as shell variables (`$REGISTRY`, `$TOKEN`). Add `variant="..."` for an endpoint documented more than once (see the spec's `x-variants`) |
| API version | `<ApiVersion spec="identity-api" />` under the title of every page with `<ApiOperation>`, naming the specs the page uses (`spec="registry-api,keycloak-api"` for several). It shows the release the page documents ("Documents Credentials v2.1.0.1"), linking to its release notes (see "API reference") |
| YouTube video | `<YouTube id="HsQK5uSUnDk" title="What is Sunbird RC?" />` |
| Demo recording (plays like a GIF) | `<DemoVideo src="/media/demo.mp4" label="What it shows" />` |
| Demo walkthrough, stepped by the reader | `<DemoSteps name="education-1-wallet-setup" :steps="3" label="Education demo, part 1" video="/media/education-1-wallet-setup.mp4" cues="0,4,12" />`, with screenshots in `public/media/steps/<name>-1.webp` onwards. "Watch as a video" plays the video in place; `cues` (the second each step starts at) keep the highlighted step following it. Put it beside (in columns) or just before language tabs with one bullet per step: the current step's bullet is highlighted, and clicking a bullet shows its step |
| Diagram | A ` ```mermaid ` code block. It is drawn in the site's colours, follows light and dark mode, and opens full size on click |
| Colour key under a diagram | `<DiagramKey keys="core: Core services, db: Data stores" />` (swatches: `ingress`, `core`, `aux`, `scale`, `db`) |
| A redrawn slide | `<CoreCapabilities />`, `<WorkflowDiagram />`, `<PossibilitiesDiagram />`, `<CoreVerbs />`, `<RegistryEvolution />`, `<VcBenefits />`, `<VcUseCases />`. Each is used on one page; edit its text in the component |
| Required API parameter | Comes from the code through the generated spec; correct it in the overlay |

Pages can also use placeholders that the build fills in, code blocks included:

| Placeholder | Becomes | See |
| --- | --- | --- |
| `{{version:registry}}`, `{{version:credentials}}`, `{{version:registry:<image>}}`, `{{version-compatibility}}` | The current releases, an image's version, the compatibility table | "Versions" |
| `{{capabilities}}`, `{{capability-statuses}}`, `{{status:<id>}}` | The capability matrix, the status labels, a status badge | "Capabilities" |
| `{{repo-url}}`, `{{repo-tree}}`, `{{repo-raw}}` | This repository's files and folders on GitHub, to view (or a file's raw contents) | "Deployment files" |

When blocks are nested, the outer block needs more colons than the inner one.
Components are used as tags in Markdown; Vue components need no import, as `.vitepress/theme/index.ts` registers them.
To show `{{ }}` (even in inline code), put the paragraph, list or table in a `::: v-pre` block, because
VitePress pages are Vue templates. Fenced code blocks need nothing.

### Built in

These need nothing in the page:

- Announcements below the header on the home page, and the Digital Public Good badge in the bottom-right corner of
  every page. Each is set in "Site settings" below.
- Click an image or a Mermaid diagram to see it full size.
- For visitors who ask for reduced motion, demo recordings start paused, with controls.
- The sidebar scrolls to the current page.
- Each page has a **Copy page** button, and every build publishes `llms.txt` (see "For AI agents").

## Site settings

The things most likely to change sit at the top of `.vitepress/config.mts`:

| Setting | What it does |
| --- | --- |
| `SHOW_RELEASES` | `true` shows the release announcement on the home page, built from the current releases in `.vitepress/versions.json` (see "Releases"); `false` hides it |
| `DPG_BADGE` | `true` shows the Digital Public Good badge in the bottom-right corner of every page (`CornerBadges.vue`); `false` hides it |
| `NEWSLETTER` | `true` shows the "Subscribe to the newsletter" box at the end of the home page (`NewsletterBox.vue`, placed by `<NewsletterBox />` in `index.md`); `false` hides it. It is off for now |
| `ANNOUNCEMENTS` | The announcements on the home page (see below) |
| `REPO` and `BRANCH` | Where **Edit this page on GitHub** points. Change `REPO` when the repo moves to the Sunbird-RC organisation |

`npm run dev` picks up a change to `config.mts` by itself.

### Announcements

The home page can show up to three announcements, each in its own full-width row just below the header: a new
release, an event, a call for feedback. They are always shown (there is nothing to close) and appear on the home page
only. Set them in `ANNOUNCEMENTS` at the top of `.vitepress/config.mts`:

```ts
const ANNOUNCEMENTS = [
  // ...the release announcement, built from versions.json
  { tag: 'Event', text: 'Community call on 15 December.', link: '/community/discussions', linkText: 'Join the discussion' },
]
```

- `tag`: a short label in the pill at the start of the row, such as "New" or "Event".
- `text`: one short sentence. On phones, text that does not fit ends in "...", while the link always shows in full.
- `link` and `linkText`: a page on this site (`/path`) or a full URL (which opens in a new tab), and the words to link.

Remove an entry when it is no longer news. An empty list (`[]`) shows nothing and leaves no gap.

The first announcement is the release announcement, one row built from the current releases in
`.vitepress/versions.json`: "Sunbird RC v2.2.0 is out." when Registry and Credentials have the same version, or
"Latest releases: Registry v2.1.0 · Credentials v2.1.0.1" when they differ. It links to the releases overview
(`use/releases.md`). For a new release, update `versions.json` (see "Releases") and the announcement follows.

## Releases

Registry and Credentials are two products released from one repository, `sunbird-rc-core`, on one version line. A
full release (`v2.1.0`) covers both. A patch release covers only the product it changes, and gets a fourth number
(Credentials `v2.1.0.1`, which runs with Registry `v2.1.0`). Upstream doesn't always publish a GitHub release for a
tag, or an image for every service at the release version, so the docs go by what has actually been published.

**A release counts as released when its images are on GHCR,** not when it has a GitHub release. Branches being
worked on upstream (such as `v2.1.1`) stay out of the docs until they are tagged and their images are published.

### Versions

`.vitepress/versions.json` records, separately for Registry and Credentials, the current release and the version of
every image that goes with it, plus which releases of the two work together:

```json
{
  "registry":    { "current": "v2.1.0",   "releases": { "v2.1.0":   { "sunbird-rc-core": "v2.1.0", "id-gen-service": "v2.0.3" } } },
  "credentials": { "current": "v2.1.0.1", "releases": { "v2.1.0.1": { "sunbird-rc-identity-service": "v2.1.0.1" } } },
  "compatibility": [ { "registry": "v2.1.0", "credentials": ["v2.1.0.1", "v2.1.0"] } ]
}
```

Pages use placeholders instead of typing versions in, and the build fills them in everywhere, code blocks included:

| Placeholder | Becomes |
| --- | --- |
| `{{version:registry}}` | The current Registry release, for example `v2.1.0` |
| `{{version:credentials}}` | The current Credentials release, for example `v2.1.0.1` |
| `{{version:registry:id-gen-service}}` | The version of that image for the current Registry release, for example `v2.0.3` |
| `{{version:credentials:sunbird-rc-identity-service}}` | The same, for a Credentials image |
| `{{version-compatibility}}` | A table of the Registry and Credentials releases that work together, with the current Credentials release marked "recommended" |

Release notes (pages under a `releases/` folder) keep their versions as written, since they record what shipped.

The current releases also drive the release announcement on the home page (see "Announcements").

### Checking versions

`node scripts/versions/check.mjs` runs before every build, offline. It fails when a placeholder doesn't resolve, when
a page outside the release notes types an image tag (`ghcr.io/sunbird-rc/<image>:vX.Y.Z`) instead of using a
placeholder, when a setup's Compose file or the Helm chart (`deploy/`) has a Sunbird RC image tag that isn't the
current release's or comes from a variable, or when `versions.json` is malformed: a version that isn't `vX.Y.Z` or
`vX.Y.Z.N`, no images for a current release, one image under both products, or a compatibility list that doesn't pair
the two current releases.

`npm run check-versions` runs the same check and also asks GHCR and GitHub. It fails when a listed version has no
image on GHCR, or when the Registry release's `docker-compose.yml` in `sunbird-rc-core` pulls a Sunbird RC image that
`versions.json` doesn't list. It also prints a note for each image with a newer tag on GHCR than the one listed,
which is how a new release shows up. Set `GITHUB_TOKEN` if GitHub's rate limit gets in the way.

**Every Monday** `.github/workflows/versions.yml` runs that check, with newer tags counted as failures. When it fails,
it opens an issue titled "Versions need updating" with the output, or comments on the open one. It can also be run
by hand from the repository's **Actions** tab.

### For a new release

When the weekly check reports a new tag (or you hear of a release), run one command for the product it covers:

```bash
npm run new-release -- credentials v2.1.0.2 --api-docs   # a Credentials-only release
npm run new-release -- registry v2.1.1 --api-docs        # a Registry-only release
npm run new-release -- both v2.2.0 --api-docs            # a release of both
npm run new-release -- credentials v2.1.0.2 --dry-run    # show what it would change, write nothing
```

It needs the tag in `sunbird-rc-core` and the release's images on GHCR. It then:

1. records the release in `.vitepress/versions.json`: each image at the new version where GHCR has one, otherwise
   at its previous version (it lists those), makes it current and adds it to the compatibility list. A
   Credentials-only release is paired with the current Registry release; pass `--registry v2.1.0` for another.
2. writes the release notes page, `<product>/releases/<version>.md`: the header, a link to the GitHub release or, when
   there is none, to the changes since the previous release, the images, and `release-todo` notes holding the
   commits that touch the product;
3. adds the release to the product's release list, the sidebar, the releases overview and "Upgrading";
4. moves the product's image tags in `deploy/` (the Compose files and the Helm chart) to the new release;
5. with `--api-docs`, regenerates the API reference (`npm run api-docs`, which needs Docker) and lists the fields and
   operations that are new, for `x-since` tags.

Then it prints what is left, which needs a person:

* **Write the release notes.** Replace every `release-todo` note with the real text, using the commit list it
  holds. The build fails while any is left, so an unfinished release can't be published.
* **Add `x-since` tags** for the new API fields the release notes mention.
* **Update `capabilities.json`** for what the release adds or changes (see "Capabilities").
* **Run the setups against the new release** (see "Deployment files"), since their image tags changed.
* **Test the setups once the site is deployed**: every scenario in [`testing/`](testing/README.md), following the
  published pages; then update [Tested setups](learn/tested-setups.md).
* **Check the pages that describe the current release:** "What's new", "Before you upgrade" on Upgrading, and the roadmap.
* **Run `npm run check-versions` and `npm run build`.**

## Capabilities

`.vitepress/capabilities.json` is the one place a capability's status is recorded. Each entry has an `id`, the
`product` (`registry`, `credentials` or `both`), a `name`, a `status`, the `page` that documents it, and optionally
the release it arrived in (`since`) and a short `note`:

```json
{ "id": "credentials-mdoc", "product": "credentials", "name": "Credential format mso_mdoc",
  "status": "experimental", "since": "v2.1.0", "note": "Self-signed issuer certificate, no trust chain",
  "page": "/learn/standards-and-interoperability#formats-and-proofs" }
```

The statuses are `released`, `opt-in` (released, but off until you turn it on), `experimental`, `legacy`,
`in-development` and `roadmap`; their labels and meanings are in `.vitepress/capabilities.js`. Decide a status from
the code, not from earlier pages: something present but untested or incomplete is Experimental.

Pages use placeholders, filled in by the build like the version ones:

| Placeholder | Becomes |
| --- | --- |
| `{{capabilities}}` | The capability matrix (on Core Capabilities) |
| `{{capabilities:credentials}}` | The matrix for one product: `registry`, `credentials` or `both` |
| `{{capability-statuses}}` | The table of status labels (on Core Capabilities and the Roadmap) |
| `{{status:credentials-mdoc}}` | A status badge for one capability, to put next to a heading |

The cards at the top of Core Capabilities (`CoreCapabilities.vue`) name capabilities by id and take their status
from the same file.

`scripts/capabilities/check.mjs` runs before every build. It fails on an unknown product or status, a duplicate
id, a `page` or heading that doesn't exist, a `since` without release notes (or newer than the current release), a
`since` on something unreleased, and a placeholder or card id that doesn't resolve.

## Deployment files

`deploy/` holds the supported, tested setups: Docker Compose files for each component and a Helm chart. The setup
pages take their code from them, so what a page shows is what was run.

Readers get the files by cloning just this folder (a shallow, sparse clone, the same three lines on every setup page),
so they always have a complete setup, and `git pull` updates it; git ignores their `.env` and certificates there.
`deploy/` isn't part of the site (`srcExclude`). Each setup has a README saying how to run it.

Pages link to the files on GitHub with three placeholders: `{{repo-url}}` to view a file
(`{{repo-url}}/deploy/compose/registry/<file>`), `{{repo-tree}}` to view a folder, and `{{repo-raw}}` for a file's raw
contents. All come from `REPO` and `BRANCH` in `.vitepress/config.mts`. Don't ask readers to download single files with
`{{repo-raw}}`: a setup needs its other files too.

A guide shows a file, or one region of it, with VitePress snippet imports:

```md
<<< @/deploy/compose/credentials/docker-compose.yml
<<< @/deploy/compose/credentials/try.py#issue{python}
```

A region is marked in the file with `# region issue` and `# endregion issue` (`// #region` in JavaScript).

The example scripts (`try.py` in each Compose setup, and `try-oid4vc.py` for wallets) are Python with only the
standard library (3.9 or later), so readers install nothing. Request bodies are dictionaries, written like the JSON
they send, and a few helpers at the top (`get`, `post`, ...) stop the script with a readable message when a request
fails. Each file lists its steps in a docstring and names the page that explains them. A page shows a region without
the rest of the file, so keep each one readable on its own, and explain the helpers it uses in the page's text.
Comments inside Python regions are fine; shell regions can't have them (zsh treats a pasted comment as arguments).

A setup's Compose file writes every Sunbird RC image tag in full, the versions of the current releases, so a
reader clones it and runs it with nothing to pin. The version check fails on a tag that isn't the one
`versions.json` gives for the current release, or that comes from a variable; `npm run new-release` updates the tags
and asks for the setup to be run again.

| Folder | What it runs | Pages |
| --- | --- | --- |
| `compose/registry/` | Postgres, Keycloak, the Registry and Claims; profiles `credentials` (Vault and the Credentials services, for signing) and `oid4vc`; `docker-compose.ca.yml` to trust your own certificate authority in production | Registry with Docker Compose, Upgrading, Work with the source code |
| `compose/credentials/` | Postgres, Vault and the Credentials services; profile `oid4vc` | Credentials with Docker Compose, Issue credentials from your own system |
| `helm/sunbird-rc/` | A Helm chart, with a values file per mode (`values-registry.yaml`, `values-credentials.yaml`, `values-registry-credentials.yaml`); `../environments/dev/values-trial.yaml` (the trial, or dev) adds Postgres and a dev-mode Vault | Kubernetes (Helm), at `use/kubernetes.md` |
| `helm/images.yaml` | Every image of the Helm chart (`repository` and `tag`), added to every install with `-f images.yaml` | |

**Production.** The two Compose setups each have a `docker-compose.prod.yml`, used on top of the same file
(`COMPOSE_FILE=docker-compose.yml:docker-compose.prod.yml`): nginx with `sunbird-rc-core`'s image and routes (plus a few of its own), at one
address, with HTTPS from your certificate (`nginx/`, `certs/`); Vault as a server that you initialise and unseal; the
Credentials and OID4VC services on a private address only (`BIND_ADDRESS`); restart policies. The Helm chart's
`values.yaml` defaults are production ones, with options for Keycloak high availability, cert-manager, your own
certificate authority, and TLS to Postgres. The setup pages' Production sections walk through each.

**The OID4VC service** checks bearer tokens against Keycloak wherever the Registry runs (`ENABLE_AUTH=true`); with
Credentials alone it's off unless you point it at your own provider. In every setup the public gateway refuses the
issuer-side calls (creating offers and presentation requests, and their status), which issuers make privately, and
serves the wallet-facing paths and the documents credentials link to (`/render-templates/`, `/contexts/`, `/vct/`).

### Testing the setups

Run them after changing them, and for every release. The images are `linux/amd64` only: on Apple silicon they run
under emulation, and a first start takes several minutes.

- **Setup check:** `npm run check-setups` starts each Docker Compose setup the way the pages do (the Registry with
  signing, and the OID4VC service in both), runs its example scripts (`try.py`, and `try-oid4vc.py` for wallets),
  and removes it, stopping at the first failure. Add `--kube-context <context>` and a Helm setup (`helm-registry`,
  `helm-credentials` or `helm-both`) to run the chart's trial the same way, through `kubectl port-forward`; name setups
  to run only those. It runs the Compose setups from a temporary copy, so your own `.env` is left alone, and refuses to
  start when a port it needs is in use. Run it after changing a setup, an example script or the chart, and for every
  release (it takes a few minutes a setup).
- **Full test:** the scenarios in [`testing/`](testing/README.md), which follow the published pages from scratch:
  every setup, production on one machine with your own certificate authority, Keycloak and Vault high availability
  (with Transit auto-unseal), schema changes and the OID4VC walkthrough, each with the checks that must hold.
  [Tested setups](learn/tested-setups.md) is the reader-facing summary.
- **Also tested once, for the production options:** an external Postgres with `sslMode`; Traefik as the ingress
  controller with a cert-manager certificate; Let's Encrypt's ClusterIssuer against Pebble, its test ACME server
  (a real HTTP-01 challenge through the Ingress; only `server` differs, plus `skipTLSVerify` for Pebble's own
  certificate); and Vault's `awskms` seal against LocalStack.

**Where they'll live.** They are here for now, so a page and the files it shows change, and are tested, together.
Once a release goes by without the chart needing changes, the plan is:

- **The Helm chart** moves to its own home, the `Sunbird-RC/devops` repo (replacing its deprecated charts) or a new
  chart repo, published as a versioned OCI chart on GHCR with its own release and CI. The docs then install it by
  version (`helm install ... oci://ghcr.io/...`), and the version check covers the chart's version.
- **The Docker Compose setups** are offered to `sunbird-rc-core`, next to its own Compose file. They are written so
  they can be sent as they are; each README lists how it differs from upstream and what testing found.
- **`try.py` and `testing/`** stay here, since they test the docs.

## API reference

Every API operation on the site is an `<ApiOperation>` tag, which shows the operation from a spec in `openapi/`:
its parameters, body, responses, and a curl example. The specs are generated from a sunbird-rc-core
release; never edit them by hand.

### Regenerating for a release

```bash
npm run api-docs                                              # the current releases in .vitepress/versions.json
npm run api-docs -- --registry v2.1.0 --credentials v2.1.0.1  # or name them
npm run api-docs -- v2.2.0                                    # one version for both
npm run api-docs -- --core ../sunbird-rc-core                 # use a local checkout instead of cloning
```

Registry and Credentials can be on different versions, so the generator takes one of each and defaults to the current
releases in `.vitepress/versions.json`, which `npm run new-release` updates for a new release (see "Releases"). It clones
`sunbird-rc-core` at the Registry version, starts the services with `scripts/api-docs/compose.yml` (a throwaway
database, a dev-mode Vault and Keycloak; the Registry image at the Registry version and the Credentials images at the
Credentials version), rewrites every spec, stops the services and runs the check below. This needs Docker and git,
and takes a few minutes (the images are amd64 only, so on Apple silicon they run under emulation).

| Spec | Generated from |
| --- | --- |
| `identity-api`, `schema-api`, `issue-api`, `oid4vc-api` | Each Credentials service's own spec, served at `/api-json`, at the Credentials version |
| `registry-api` | The Registry's Spring controllers at the Registry tag (every route and parameter), plus the running Registry's swagger for the built-in `Schema` entity |
| `metrics-api` | `services/metrics/interfaces/metrics-api.yaml` at the Registry tag, which the metrics server is generated from |
| `keycloak-api` | Keycloak's OIDC discovery document for the `sunbird-rc` realm |

### Overlays

The code doesn't say everything the pages need: most operations have no summary, many request bodies are untyped,
and some parameters are declared wrongly. `openapi/overlays/<spec>.yaml` holds those additions, keyed by the
generated paths, and `.vitepress/theme/openapi-merge.js` merges them in for both the pages and the check:

* Objects merge key by key, and the overlay wins.
* `parameters` merge by name and location; `x-remove: true` drops a parameter the code declares but ignores.
* An object with `x-remove: true` drops that key, for example a response code the code doesn't return
  (`'200': { x-remove: true }` with a `'201'` beside it).
* `x-contract-optional: [field, ...]` on a response lists fields its example shows that the service returns only
  sometimes (for example search's `nextPage` and `prevPage`), so the contract check doesn't require them.
* `x-variants` holds other requests to the same endpoint, shown with `<ApiOperation ... variant="name" />`.
* `x-instance-of: "PUT /api/v1/{entityName}/{entityId}/**"` shows a generated operation under a concrete path.
* `x-undocumented: <reason>` leaves a generated operation off the pages on purpose.
* `x-since: v2.1.0.1` on a field (under `components.schemas.<Schema>.properties.<field>`) or on a parameter shows
  a "since v2.1.0.1" tag beside it, for a field added after the release people may still run. Add one for each
  new field the release notes mention.

### Versions on the API pages

`npm run api-docs` stamps each spec with the release it was generated from, for example
`x-release: { product: credentials, version: v2.1.0.1 }`. The Credentials specs get the Credentials release; the
Registry, Metrics and Keycloak specs get the Registry release. `<ApiVersion>` under each API page's title shows that
release, so a page always says which version it documents.

### The check

`npm run check-api-docs` runs before every build (`npm run build`). It fails when:

* a page's `<ApiOperation>` names an operation or variant that doesn't exist
* an overlay describes an operation that's no longer generated (renamed or removed upstream)
* a generated operation is on no page and has no `x-undocumented` reason (a new route)
* an operation on a page has no summary
* a spec's `x-release` is not the current release of its product in `.vitepress/versions.json`, so after updating
  that file for a new release, the build fails until the specs are regenerated
* a page with `<ApiOperation>` has no `<ApiVersion>` naming the specs it uses
* an `x-since` isn't `vX.Y.Z` or `vX.Y.Z.N`, is newer than its spec, or marks a field the generated spec doesn't have

So after `npm run api-docs` for a new release, fix what the check reports: add new routes to a page or mark them
undocumented, move overlay entries to renamed routes, and give new operations a summary.


### The contract check

The generated specs say what the code declares; the contract check tests what the services actually do. While the
services are up, `npm run api-docs` also runs `scripts/api-docs/contract.mjs`: a realistic sequence of requests to
the Credentials services (DIDs, a schema, issuing, rendering, verifying, searching, revoking, and the OID4VC offer,
token, credential and presentation request). For each response it checks the status code is one the page documents,
and that the response has the fields of the documented example. When it fails, correct the overlay (or the page):
the services are what's true.

```bash
npm run check-api-contract                 # against services already running on the api-docs ports (npm run api-docs -- --keep)
npm run check-api-contract -- --compose    # against the Credentials Docker Compose setup, with the oid4vc profile
npm run check-api-contract -- --registry deploy/compose/registry   # against the Registry Docker Compose setup
```

The Registry checks run against the Registry's Docker Compose setup (its folder, for the `.env`), because they need
real sign-in and the Claims service, which the api-docs services don't run. They create their own schemas through the
Schema API, invite a teacher and a student, raise an attestation and grant it, read, update and search records, and,
with `SIGNATURE_ENABLED=true`, verify and revoke a signed credential. Set `CONTRACT_VERBOSE=1` to see the body of each
failed response.

On GitHub, the **API contract** workflow runs both from the **Actions** tab (choose Credentials, Registry or both), on
amd64 runners like the images, in about 10 to 15 minutes. It shows any change to the generated specs, and the services'
logs when a check fails.

A response passes when its status is one the operation documents (or `default` covers it) and it matches the
documented example for that status, the operation's or one of its `x-variants`': the example's fields (less any in
`x-contract-optional`), or for a list its first item's. An example written as JSON text is compared as JSON. Reads
of a record or a credential are compared by type only, since their fields come from the entity's schema.
## For AI agents

Each build publishes `/llms.txt` (index of every page; for example <https://mysticmind.github.io/sunbird-rc-docs/llms.txt>),
`/llms-full.txt` (the whole site in one file) and a `.md` version of every page, generated by
`vitepress-plugin-llms`.
Every page also has a **Copy page** button under its title, with a menu to view or download the page as
Markdown or open it in an AI assistant.

## Publishing (GitHub Pages)

The site is published to GitHub Pages at [rc.sunbird.org](https://rc.sunbird.org):

- **Every merge to `main`** builds the site and publishes it (`.github/workflows/deploy.yml`).
- **Every pull request** is built too (`.github/workflows/check.yml`). The build fails on broken links, and the
  built site can be downloaded from the run's **Artifacts** to check it locally.
- **Every Monday** the version check runs against GHCR and `sunbird-rc-core` (`.github/workflows/versions.yml`) and
  opens an issue when a new release or a missing image needs attention (see "Checking versions").
- **By hand**, from the **Actions** tab, **API contract** (`.github/workflows/api-contract.yml`) runs the contract checks
  against the running services (see "The contract check"): before a release, or after changing an overlay, an example
  or `versions.json`.
- `public/CNAME` tells GitHub Pages to serve the site at `rc.sunbird.org`.
- Outside the Sunbird-RC organisation (a personal demo or a fork), the same workflow publishes to
  `https://<owner>.github.io/<repo>/` and leaves `CNAME` out, so a copy never claims rc.sunbird.org. To build
  for a sub-path locally: `DOCS_BASE=/<repo>/ npm run build`.

One-time setup, once this repo is on GitHub:

1. **Settings > Pages > Build and deployment > Source:** choose **GitHub Actions**.
2. **DNS for sunbird.org:** point `rc` at `sunbird-rc.github.io` with a CNAME record. Today it points at GitBook,
   so remove rc.sunbird.org from GitBook's custom domain settings first.
3. **Settings > Pages:** once the certificate is issued, tick **Enforce HTTPS**.
4. **Organisation settings > Pages:** verify `sunbird.org`, so no other repo can claim the domain.
5. **Settings > Branches:** protect `main` and require the **Check docs** workflow to pass before merging.

## Where the content came from

The content was imported from the GitBook site on 26 November 2026, with a one-off script that converted GitBook's
blocks, images and animated GIFs and built the first sidebar. The site has been restructured and rewritten since,
so the script was removed; it's in git history (`scripts/migrate-from-gitbook.py`, last in commit `ca33254`).
The GitBook **Welcome Aboard!** page was merged into the home page.

### Pages not brought over

On the GitBook site, maintainers struck through the titles of these pages (`~Title~`) to mark them as
dead or placeholders. They contain only internal notes, so they weren't brought over. Each needs
new content before it comes back:

| Page | Live GitBook URL | Why it was left out |
| --- | --- | --- |
| G2P Connect | `/use/connectors/g2p-connect` | Empty; needs to be written by someone who knows the G2P Connect integration |
| Custom QR Code design | `/use/developer-guide/custom-qr-code-design` | Describes `certificate-api` and `ENABLE_CUSTOM_QR_CODE_CANVAS`, which no longer exist in `sunbird-rc-core` |
