// Setup check: runs each deployment setup in deploy/ the way the docs' pages do, and runs its example scripts against
// it (try.py, and try-oid4vc.py for wallets). A regression check: it replaces repeating these steps by hand or in an
// audit. Each setup is started, checked and removed in turn, and is removed even when a step fails.
//
//   npm run check-setups                                   # the two Docker Compose setups
//   npm run check-setups -- compose-registry               # one setup
//   npm run check-setups -- helm-both --kube-context orbstack
//
// Setups:
//   compose-credentials  Credentials with the OID4VC service: try.py, then try-oid4vc.py
//   compose-registry     Registry with signing, the Credentials and OID4VC services: try.py (signed credentials,
//                        verify and revoke), then try-oid4vc.py with the admin-api token
//   helm-registry        The chart's Registry-only trial: try.py through the gateway port-forward
//   helm-credentials     The Credentials-only trial: try.py, then try-oid4vc.py, through port-forwards
//   helm-both            The Registry and Credentials trial: try.py with signing, then try-oid4vc.py with the token
//
// Needs Docker with Compose, Python 3.9 or later, and for Helm, helm, kubectl and a cluster (--kube-context). The
// Compose setups run from a temporary copy of their folder, with a fresh .env from .env.example, so a .env of your own
// is left alone. It refuses to start when a port a setup needs is in use, or when the sunbird-rc namespace exists.
import { spawn, spawnSync } from 'node:child_process'
import { cpSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import net from 'node:net'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'

const ROOT = resolve(new URL('../..', import.meta.url).pathname)
const args = process.argv.slice(2)
let context = null
const chosen = []
for (let i = 0; i < args.length; i++) {
  if (args[i] === '--kube-context') context = args[++i]
  else chosen.push(args[i])
}
const SETUPS = ['compose-credentials', 'compose-registry', 'helm-registry', 'helm-credentials', 'helm-both']
const toRun = chosen.length ? chosen : ['compose-credentials', 'compose-registry']
for (const s of toRun) if (!SETUPS.includes(s)) fail(`unknown setup "${s}": choose from ${SETUPS.join(', ')}`)
if (toRun.some((s) => s.startsWith('helm-')) && !context) fail('the Helm setups need --kube-context <context>')

const TRIAL = { secret: 'trial-client-secret', password: 'trial-owner' }
const TOKEN_PATH = '/auth/realms/sunbird-rc/protocol/openid-connect/token'

function fail(message) {
  console.error(`Setup check failed: ${message}`)
  process.exit(1)
}

// Run a shell command, showing its output; stop the check if it fails
function run(command, { cwd = ROOT, env = {} } = {}) {
  console.log(`\n$ ${command}`)
  const result = spawnSync('bash', ['-c', command], { cwd, env: { ...process.env, ...env }, stdio: 'inherit' })
  if (result.status !== 0) throw new Error(`exited with ${result.status}: ${command}`)
}

// Run a shell command and return what it prints
function output(command, { cwd = ROOT } = {}) {
  const result = spawnSync('bash', ['-c', command], { cwd, encoding: 'utf8' })
  if (result.status !== 0) throw new Error(`exited with ${result.status}: ${command}\n${result.stderr}`)
  return result.stdout.trim()
}

function portInUse(port) {
  return new Promise((done) => {
    const socket = net.connect({ port, host: '127.0.0.1' })
    socket.once('connect', () => { socket.destroy(); done(true) })
    socket.once('error', () => done(false))
  })
}

async function waitForPorts(ports) {
  for (const port of ports) {
    for (let i = 0; i < 60 && !(await portInUse(port)); i++) await new Promise((r) => setTimeout(r, 1000))
    if (!(await portInUse(port))) throw new Error(`port ${port} didn't open`)
  }
}

// A temporary copy of a Compose setup's folder, with a fresh .env (and changes to it)
const temporary = []
function composeCopy(name, envChanges = {}) {
  const parent = mkdtempSync(join(tmpdir(), 'rc-setups-'))
  temporary.push(parent)
  const dir = join(parent, name)
  cpSync(join(ROOT, 'deploy/compose', name), dir, { recursive: true })
  let env = readFileSync(join(dir, '.env.example'), 'utf8')
  for (const [key, value] of Object.entries(envChanges)) env = env.replace(new RegExp(`^${key}=.*$`, 'm'), `${key}=${value}`)
  writeFileSync(join(dir, '.env'), env)
  return dir
}

function envValue(dir, key) {
  return readFileSync(join(dir, '.env'), 'utf8').match(new RegExp(`^${key}=(.*)$`, 'm'))[1]
}

// The admin-api token, from Keycloak at the given address (Host keycloak:8080 when through the Compose port)
function adminToken(url, secret, hostHeader = '') {
  const host = hostHeader ? `-H 'Host: ${hostHeader}'` : ''
  return output(`curl -sS --fail-with-body ${host} ${url}${TOKEN_PATH} -d grant_type=client_credentials ` +
    `-d client_id=admin-api -d client_secret=${secret} | python3 -c 'import json,sys; print(json.load(sys.stdin)["access_token"])'`)
}

const setups = {
  'compose-credentials': {
    ports: [5432, 8200, 3332, 3333, 3000, 3400],
    async run(cleanups) {
      const dir = composeCopy('credentials')
      cleanups.push(() => run('docker compose --profile oid4vc down -v', { cwd: dir }))
      run('docker compose --profile oid4vc up -d --wait', { cwd: dir })
      run('python3 try.py', { cwd: dir })
      run('python3 try-oid4vc.py', { cwd: dir })
    },
  },
  'compose-registry': {
    ports: [5432, 8080, 8081, 8082, 3332, 3333, 3000, 3400],
    async run(cleanups) {
      const dir = composeCopy('registry', { DID_ENABLED: 'true', SIGNATURE_ENABLED: 'true' })
      const credentials = composeCopy('credentials')
      cleanups.push(() => run('docker compose --profile credentials --profile oid4vc down -v', { cwd: dir }))
      run('docker compose --profile credentials --profile oid4vc up -d --wait', { cwd: dir })
      run('python3 try.py', { cwd: dir })
      const token = adminToken('http://127.0.0.1:8080', envValue(dir, 'KEYCLOAK_SECRET'), 'keycloak:8080')
      run('python3 try-oid4vc.py', { cwd: credentials, env: { ISSUER_TOKEN: token } })
    },
  },
  'helm-registry': helmSetup('values-registry.yaml', { gateway: true, signing: false }),
  'helm-credentials': helmSetup('values-credentials.yaml', { services: true }),
  'helm-both': helmSetup('values-registry-credentials.yaml', { gateway: true, services: true, signing: true }),
}

function helmSetup(modeFile, { gateway = false, services = false, signing = false }) {
  const forwards = [...(gateway ? [['gateway', 8080, 80]] : []),
    ...(services ? [['identity', 3332], ['credential-schema', 3333], ['credential', 3000], ['oid4vc-service', 3400]] : [])]
  return {
    ports: forwards.map(([, port]) => port),
    async run(cleanups) {
      const kc = `--context ${context} -n sunbird-rc`
      if (spawnSync('bash', ['-c', `kubectl --context ${context} get namespace sunbird-rc`]).status === 0)
        throw new Error('the sunbird-rc namespace exists: remove it first')
      cleanups.push(() => {
        run(`helm --kube-context ${context} uninstall rc -n sunbird-rc --wait || true`)
        run(`kubectl --context ${context} delete namespace sunbird-rc --wait=true`)
      })
      run(`helm --kube-context ${context} install rc ./sunbird-rc -n sunbird-rc --create-namespace ` +
        `-f sunbird-rc/${modeFile} -f images.yaml -f environments/dev/values-trial.yaml --wait --timeout 20m`, { cwd: join(ROOT, 'deploy/helm') })
      for (const [service, port, target = port] of forwards) {
        const child = spawn('kubectl', [...kc.split(' '), 'port-forward', `svc/${service}`, `${port}:${target}`], { stdio: 'ignore' })
        cleanups.push(() => child.kill())
      }
      await waitForPorts(forwards.map(([, port]) => port))
      if (gateway) {
        run('python3 try.py', {
          cwd: join(ROOT, 'deploy/compose/registry'),
          env: {
            KEYCLOAK_SECRET: TRIAL.secret, KEYCLOAK_DEFAULT_USER_PASSWORD: TRIAL.password,
            SIGNATURE_ENABLED: String(signing), REGISTRY: 'http://localhost:8080/registry', AUTH: 'http://localhost:8080',
          },
        })
      }
      if (services) {
        if (!gateway) run('python3 try.py', { cwd: join(ROOT, 'deploy/compose/credentials') })
        const env = gateway ? { ISSUER_TOKEN: adminToken('http://localhost:8080', TRIAL.secret) } : {}
        run('python3 try-oid4vc.py', { cwd: join(ROOT, 'deploy/compose/credentials'), env })
      }
    },
  }
}

const passed = []
for (const name of toRun) {
  const setup = setups[name]
  const busy = []
  for (const port of setup.ports) if (await portInUse(port)) busy.push(port)
  if (busy.length) fail(`${name}: port ${busy.join(', ')} in use; stop what uses it first`)
  console.log(`\n=== ${name}`)
  const cleanups = []
  try {
    await setup.run(cleanups)
    passed.push(name)
  } catch (error) {
    console.error(`\n${name} failed: ${error.message}`)
    for (const cleanup of cleanups.reverse()) { try { cleanup() } catch {} }
    for (const dir of temporary) rmSync(dir, { recursive: true, force: true })
    fail(`${name} (passed before it: ${passed.join(', ') || 'none'})`)
  }
  for (const cleanup of cleanups.reverse()) cleanup()
}
for (const dir of temporary) rmSync(dir, { recursive: true, force: true })
console.log(`\nSetup check passed: ${passed.join(', ')}.`)
