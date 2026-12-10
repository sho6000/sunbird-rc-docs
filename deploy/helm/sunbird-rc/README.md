# sunbird-rc Helm chart

Runs Sunbird RC on Kubernetes: the Registry with Keycloak and the Claims service, the Credentials services (Identity,
Credential Schema, Credential Issuance), and the optional OID4VC service for wallets, behind one gateway (nginx with
`sunbird-rc-core`'s routes, plus a few of its own). The images are Registry v2.1.0 and Credentials v2.1.0.1.

The docs page that explains it step by step is [Kubernetes (Helm)](../../../use/kubernetes.md).

## Modes

Choose what runs with a values file, then add your own (`my-values.yaml`) after it:

| Mode | Values file | Runs |
| --- | --- | --- |
| Registry only | `values-registry.yaml` | The Registry, Keycloak and the Claims service |
| Credentials only | `values-credentials.yaml` | Identity, Credential Schema and Credential Issuance, and the OID4VC service |
| Registry and Credentials | `values-registry-credentials.yaml` | All of them: the Registry signs a credential for each record |

## Try it

`environments/dev/values-trial.yaml`, added after the mode's file, runs Postgres and a dev-mode Vault inside the release, one replica of
each service, with no Ingress, and with known secrets. Use it with `kubectl port-forward`, on any cluster:

```bash
helm install rc ./sunbird-rc -n sunbird-rc --create-namespace \
  -f sunbird-rc/values-registry.yaml -f images.yaml -f environments/dev/values-trial.yaml --wait --timeout 20m
```

Not for production. To try it, reach the gateway with `kubectl port-forward` and run the Docker Compose setups'
example scripts against it (Python 3.9 or later; nothing to install). For Registry only:

```bash
kubectl -n sunbird-rc port-forward svc/gateway 8080:80 &
for i in $(seq 30); do curl -s -o /dev/null http://localhost:8080 && break; sleep 1; done
cd ../compose/registry
KEYCLOAK_SECRET=trial-client-secret KEYCLOAK_DEFAULT_USER_PASSWORD=trial-owner SIGNATURE_ENABLED=false \
  REGISTRY=http://localhost:8080/registry AUTH=http://localhost:8080 python3 try.py
```

The trial's secrets are in `environments/dev/values-trial.yaml`. The docs page has the commands for the other modes (Credentials
`try.py`, signed credentials with `SIGNATURE_ENABLED=true`) and for the wallet walkthrough, `try-oid4vc.py`, which
needs the Credentials services port-forwarded at their own ports.

## Production

`values.yaml` has production defaults: an external Postgres and Vault, two replicas of each service with resource
limits, health checks and PodDisruptionBudgets, ordered start-up, and one Ingress to the gateway. Set at least:

| Setting | What it is |
| --- | --- |
| `publicHost`, `publicScheme` | The address readers and wallets use; Keycloak issues tokens for it |
| `secrets.existingSecret` | A Secret with `postgres-password`, `keycloak-admin-password`, `keycloak-client-secret`, `keycloak-user-password` and `vault-token`. Or set each of them under `secrets`, and the chart creates the Secret |
| `database.external` | Your Postgres, with `sslMode` for TLS |
| `vault.address` | Your Vault (HashiCorp's chart in HA mode, with auto-unseal, is on the docs page) |
| `ingress` | The class, and `certManager.clusterIssuer` for a certificate from cert-manager |

Options: `trustedCA` (the Registry trusts your own certificate authority), `keycloak.replicas` above 1 (clustered
Keycloak), `keycloak.extraEnv` (for example `VALIDATE_NONCE: "false"` for DigiLocker sign-in), `oid4vc.redisUrl` (OID4VC with two replicas), `oid4vc.issuerDid` (the DID that signs wallets' access tokens; set one in production), `oid4vc.auth` (bearer auth on the OID4VC issuer calls with
Credentials only; with the Registry it uses the release's Keycloak), `schemas.existingConfigMap` (your own schemas),
`gateway.exposeClaims`, `progressDeadlineSeconds`, `nodeSelector` and `tolerations` (where the pods run), and for
locked-down clusters `podSecurityContext` and `securityContext`. Each setting is explained in `values.yaml`.

## Deployment files

`deploy/helm` keeps your inputs beside the chart, and an installer that runs everything in one command:

```
deploy/helm/
├── install.sh                           ./install.sh <dev|prod> <registry|credentials|registry_credentials>
├── sunbird-rc/                          the chart; values.yaml holds its defaults, resources included
├── images.yaml                          image versions (repository and tag), the same in every environment
└── environments/
    ├── dev/values-trial.yaml            dev: Postgres and a dev-mode Vault in the release, test passwords, port-forward
    └── prod/global-values.yaml          prod: address, Secret, Postgres, Vault, ingress; two replicas, PDBs
```

```bash
cd deploy/helm

# dev: nothing to prepare
./install.sh dev registry_credentials             # or: dev registry, dev credentials; then tests it by itself

# prod: replace the <REQUIRED ...> values in environments/prod/global-values.yaml, then
export POSTGRES_PASSWORD='...' KEYCLOAK_ADMIN_PASSWORD='...' KEYCLOAK_CLIENT_SECRET='...' \
       KEYCLOAK_USER_PASSWORD='...' VAULT_TOKEN='...'
./install.sh prod registry_credentials            # or: prod registry, prod credentials

./install.sh test dev registry_credentials        # run the example scripts against it (see below)
./install.sh status                               # pods, the Keycloak setup Job, the Ingress
./install.sh template prod registry_credentials   # lint and render only (rendered.yaml)
./install.sh uninstall dev                        # removes the release and its namespace, test database included
./install.sh uninstall prod                       # removes the release only: your Secret and data are kept
```

The script checks the tools, the cluster (reachable, amd64 nodes, permissions), and the `<REQUIRED ...>` values;
for prod it stores the passwords in the Secret named in `secrets.existingSecret` (or uses that Secret if it already
exists); then it installs, waits for every pod and the Keycloak setup, and prints how to reach it. Run the same
command again to upgrade.

A dev install tests itself once every pod is ready (`SKIP_TEST=yes` to skip); `./install.sh test` runs the same
tests again any time. They are the Docker Compose setups' example scripts, run against the release, through port-forwards
(local ports 8080, 3332, 3333, 3000 and 3400), with the passwords read from the release's Secret: `registry` runs
`../compose/registry/try.py`, `credentials` runs `../compose/credentials/try.py` and `try-oid4vc.py`, and
`registry_credentials` all three. It needs Python 3.9 or later. On prod it creates sample records, so it asks first
(or `CONFIRM=yes`).

Without the script, the same install is:

```bash
helm upgrade --install rc ./sunbird-rc -n sunbird-rc --create-namespace \
  -f sunbird-rc/values-registry-credentials.yaml -f images.yaml -f environments/prod/global-values.yaml
```

## Size

The production defaults (two replicas of each service) request about:

| Mode | CPU | Memory |
| --- | --- | --- |
| Registry only | 2.2 | 4.1 GiB |
| Credentials only | 2.0 | 3.6 GiB |
| Registry and Credentials | 4.0 | 7.6 GiB |

Plus your Postgres and Vault. With the default rolling update, a Registry restart (after a schema change) also needs
room for one more Registry pod (0.5 CPU, 1 GiB) while it runs beside the old ones.

## Notes

* Install one release per namespace: the services keep their Docker Compose names (`registry`, `keycloak`, ...).
* Upgrade with the same values files you installed with, in the same order: another mode's file removes that mode's
  services. The Registry restarts by itself when its schemas change.
* The images are published for `linux/amd64` only: by default `nodeSelector` keeps the pods on amd64 nodes, so in a
  cluster with other nodes they don't land where they can't run.
* Helm 4's `--wait` stops when a Deployment passes `progressDeadlineSeconds` (600, Kubernetes' default; 1800 in the
  trial), whatever its `--timeout`, and marks the release failed although the pods go on starting. On a slow cluster,
  raise it; if a release is marked failed anyway, run the same `helm upgrade` once the pods are ready.
* The `keycloak-init` Job sets the `admin-api` client's secret in Keycloak from the Secret. It's an ordinary Job, so it
  runs even when the install times out, and again whenever the secrets change.
* Keycloak always clusters over TCP (JGroups `DNS_PING` through the `keycloak-cluster` headless Service), never UDP
  multicast.
* This chart replaces the deprecated charts in the `Sunbird-RC/devops` repository.
