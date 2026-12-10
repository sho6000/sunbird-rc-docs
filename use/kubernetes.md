---
title: "Kubernetes (Helm)"
description: "Run Sunbird RC on Kubernetes with Helm, for production at scale: Registry, Keycloak, Claims, the Credentials services and OID4VC."
---

# Kubernetes (Helm)

For production across several nodes, and at national scale. The `sunbird-rc` chart runs **Registry {{version:registry}}** and **Credentials {{version:credentials}}**, behind a gateway with `sunbird-rc-core`'s routes, plus a few of its own. For one server, Docker Compose is simpler: see [Registry with Docker Compose](/registry/install/docker-compose) or [Credentials with Docker Compose](/credentials/install/docker-compose).

Choose the mode with its values file:

| Mode | Values file | Runs |
| --- | --- | --- |
| **Registry only** | `values-registry.yaml` | The Registry, Keycloak and the Claims service, behind the gateway |
| **Credentials only** | `values-credentials.yaml` | Identity, Credential Schema and Credential Issuance, for issuing from your own system, and the OID4VC service for wallets behind the gateway |
| **Registry and Credentials** | `values-registry-credentials.yaml` | All of them: the Registry signs a credential for each record, and the OID4VC service serves wallets |

The chart is in [`deploy/helm/sunbird-rc`]({{repo-tree}}/deploy/helm/sunbird-rc) in this documentation's repository: [`values.yaml`]({{repo-url}}/deploy/helm/sunbird-rc/values.yaml) has every setting, with production defaults, and [`values-trial.yaml`]({{repo-url}}/deploy/helm/environments/dev/values-trial.yaml) the settings for a trial.

| Service | Replicas by default | Notes |
| --- | --- | --- |
| `gateway` | 2 | nginx with `sunbird-rc-core`'s routes for the mode (`/registry/`, `/auth/`, `/claim-ms/`, and the OID4VC paths), plus its own: the OID4VC keys at `/.well-known/jwks.json`, the documents wallets and verifiers fetch (render templates, contexts, type metadata), and refusals for the issuer calls. The one Service behind the Ingress |
| `registry` | 2 | Waits for Keycloak, and for the Credentials services when signing is on |
| `claim-ms` | 2 | |
| `keycloak` | 1 | Imports the `sunbird-rc` realm; a job sets the `admin-api` client secret from the Secret |
| `identity`, `credential-schema`, `credential` | 2 each | With `credentials.enabled` |
| `oid4vc-service` | 1 (2 with Redis) | With `oid4vc.enabled` |

## Before you start

* Kubernetes 1.30 or later, `kubectl` and Helm 3.14 or later (Helm 4 works).
* **Production:** an ingress controller, and a host name for Sunbird RC whose DNS points at it. The trial needs neither. If the cluster has no controller, install a maintained one, such as [F5 NGINX Ingress Controller](https://github.com/nginx/kubernetes-ingress) or [Traefik](https://doc.traefik.io/traefik/providers/kubernetes-ingress/): the community `ingress-nginx` was [retired in March 2026](https://kubernetes.io/blog/2025/11/11/ingress-nginx-retirement/) and gets no security fixes. The examples below use the class `nginx`: use your controller's.
* **Production:** a PostgreSQL database, and (for signed credentials) a HashiCorp Vault. See [Production](#production).
* The images are published for `linux/amd64` only: run production on amd64 nodes. Elsewhere (an arm64 laptop's local cluster, for a trial) they run only under emulation, more slowly.

Get the chart:

```bash
git clone --depth 1 --filter=blob:none --sparse https://github.com/mysticmind/sunbird-rc-docs.git
cd sunbird-rc-docs && git sparse-checkout set deploy
cd deploy/helm
```

## Try it

On any cluster, with no ingress or DNS: add [`values-trial.yaml`]({{repo-url}}/deploy/helm/environments/dev/values-trial.yaml) after the mode's file. It runs Postgres inside the release (and a dev-mode Vault, with Credentials), one replica of each service, turns the Ingress and the PodDisruptionBudgets off, and sets `publicHost` to the gateway's in-cluster name, `gateway.sunbird-rc.svc.cluster.local`: tokens are issued for that address and the Registry checks them there, so pods must reach it. Install in another namespace and you must change it to match (`--set publicHost=gateway.<namespace>.svc.cluster.local`).

Install one release per namespace: the services keep their Docker Compose names (`registry`, `keycloak`, `identity`, ...), so the gateway uses the same routes. Then run the Docker Compose examples' scripts against it, through `kubectl port-forward`. The trial's secrets are in the values file: the `admin-api` client secret is `trial-client-secret`, the default user password `trial-owner`, and the Keycloak admin user `admin` with password `trial-admin`.

::: code-group

```bash [Registry only]
helm install rc ./sunbird-rc -n sunbird-rc --create-namespace \
  -f sunbird-rc/values-registry.yaml -f images.yaml -f environments/dev/values-trial.yaml --wait --timeout 20m

kubectl -n sunbird-rc port-forward svc/gateway 8080:80 &
for i in $(seq 30); do curl -s -o /dev/null http://localhost:8080 && break; sleep 1; done
cd ../compose/registry
KEYCLOAK_SECRET=trial-client-secret KEYCLOAK_DEFAULT_USER_PASSWORD=trial-owner SIGNATURE_ENABLED=false \
  REGISTRY=http://localhost:8080/registry AUTH=http://localhost:8080 python3 try.py
```

```bash [Credentials only]
helm install rc ./sunbird-rc -n sunbird-rc --create-namespace \
  -f sunbird-rc/values-credentials.yaml -f images.yaml -f environments/dev/values-trial.yaml --wait --timeout 20m

kubectl -n sunbird-rc port-forward svc/identity 3332:3332 &
kubectl -n sunbird-rc port-forward svc/credential-schema 3333:3333 &
kubectl -n sunbird-rc port-forward svc/credential 3000:3000 &
for p in 3332 3333 3000; do
  for i in $(seq 30); do curl -s -o /dev/null http://localhost:$p && break; sleep 1; done
done
cd ../compose/credentials && python3 try.py

kubectl -n sunbird-rc port-forward svc/gateway 8080:80 &
for i in $(seq 30); do curl -s -o /dev/null http://localhost:8080 && break; sleep 1; done
curl -fsS http://localhost:8080/.well-known/openid-credential-issuer
```

```bash [Registry and Credentials]
helm install rc ./sunbird-rc -n sunbird-rc --create-namespace \
  -f sunbird-rc/values-registry-credentials.yaml -f images.yaml -f environments/dev/values-trial.yaml --wait --timeout 20m

kubectl -n sunbird-rc port-forward svc/gateway 8080:80 &
for i in $(seq 30); do curl -s -o /dev/null http://localhost:8080 && break; sleep 1; done
cd ../compose/registry
KEYCLOAK_SECRET=trial-client-secret KEYCLOAK_DEFAULT_USER_PASSWORD=trial-owner SIGNATURE_ENABLED=true \
  REGISTRY=http://localhost:8080/registry AUTH=http://localhost:8080 python3 try.py
```

:::

A port-forward takes a moment to start listening, so each block waits until its ports answer (for up to 30 seconds) before using them. `try.py` reports each step and stops at the first failure. The settings on its command line win over a `.env` in that folder (left from trying Docker Compose, say). With Registry and Credentials, it also creates a record, fetches its signed credential, verifies it, revokes it and verifies again.

To follow the [OID4VC Service API](/credentials/api-reference/oid4vc-service-api) walkthrough against the trial, port-forward the services it calls, at the ports it uses:

```bash
for s in identity:3332 credential-schema:3333 credential:3000 oid4vc-service:3400; do
  kubectl -n sunbird-rc port-forward svc/${s%:*} ${s#*:}:${s#*:} &
done
kubectl -n sunbird-rc port-forward svc/gateway 8080:80 &
for p in 3332 3333 3000 3400 8080; do
  for i in $(seq 30); do curl -s -o /dev/null http://localhost:$p && break; sleep 1; done
done
```

Skip the lines for ports Try it already forwards: 8080, and with Credentials only also 3332, 3333 and 3000 (a second port-forward on a port prints `address already in use`, and does no harm). Credentials issued as `ldp_vc` or `jwt_vc_json` name the service's internal address for their contexts (`http://oid4vc-service:3400/contexts/...`), not the gateway: see the [limits](/credentials/wallets/wallet-integration).

Then run the walkthrough's script from the Credentials setup's folder, `deploy/compose/credentials` (after the Credentials-only Try it you're already there; from `deploy/helm`, `cd ../compose/credentials`). It reaches the offer, request and template addresses, which carry `publicHost`, through these port-forwards. With the Registry, creating offers needs the `admin-api` token:

```bash
ISSUER_TOKEN=$(curl -s http://localhost:8080/auth/realms/sunbird-rc/protocol/openid-connect/token \
  -d grant_type=client_credentials -d client_id=admin-api -d client_secret=trial-client-secret | jq -r .access_token) \
  python3 try-oid4vc.py
```

With Credentials only, leave the token out: `python3 try-oid4vc.py`.

[Verify](/registry/api-reference/other-apis#verify) and [revoke](/registry/api-reference/registry#revoke-a-credential) a signed credential with the Registry API at `http://localhost:8080/registry`.

A phone wallet can't use the trial: offers and metadata carry `publicHost`, the gateway's in-cluster name. For a real wallet, install with a `publicHost` it can reach (see [Production](#production)).

To remove the trial, stop the port-forwards, then the release:

```bash
pkill -f 'kubectl -n sunbird-rc port-forward'
helm uninstall rc -n sunbird-rc && kubectl delete namespace sunbird-rc
```

Not for production: Vault keeps keys in memory, and the trial secrets are in the file.

## Production

Start from the mode's values file, and put your settings in your own values file (`my-values.yaml` below). Each step is one part of the setup; the optional ones say when you need them.

To try an option on the trial first, add your values file after the trial's (`-f sunbird-rc/values-<mode>.yaml -f images.yaml -f environments/dev/values-trial.yaml -f my-values.yaml`). Leave `publicHost` and `publicScheme` out of it: the trial's in-cluster address is the one its pods can reach, and an example's `rc.example.org` isn't. To try your own secrets (the Secrets step), remove the trial and install fresh: its Postgres keeps the trial's password, and the Secrets step creates the namespace. The trial turns the Ingress and the PodDisruptionBudgets off: set `ingress.enabled: true` (and `podDisruptionBudget: true`) in yours to try those.

::::: steps
:::: step
### Postgres

Use a managed or replicated PostgreSQL (14 or later), with backups and failover. Create a database (`registry` by default) and a user that owns it, and give the chart its address:

```yaml
database:
  name: registry
  external:
    host: pg.internal.example.org
    port: 5432
    user: sunbird_rc
    sslMode: require      # TLS to the database; verify-full also checks its certificate
```

`sslMode` applies to every service: the Registry and Claims (JDBC), Keycloak and the Credentials services (Prisma). The Registry and Keycloak use the database's `public` schema; each Credentials service creates its own schema in it (`identity`, `credential_schema`, `credentials`).
::::

:::: step
### Vault (Credentials)

Skip this for Registry only. Run Vault in HA mode with [HashiCorp's chart](https://developer.hashicorp.com/vault/docs/platform/k8s/helm): three servers with Raft storage, each joining the others. Save this as `vault-values.yaml`:

```yaml [vault-values.yaml]
injector: { enabled: false }
server:
  image: { repository: hashicorp/vault, tag: "1.13.3" }
  ha:
    enabled: true
    replicas: 3
    raft:
      enabled: true
      config: |
        listener "tcp" {
          tls_disable = 1
          address = "[::]:8200"
          cluster_address = "[::]:8201"
        }
        storage "raft" {
          path = "/vault/data"
          retry_join { leader_api_addr = "http://vault-0.vault-internal:8200" }
          retry_join { leader_api_addr = "http://vault-1.vault-internal:8200" }
          retry_join { leader_api_addr = "http://vault-2.vault-internal:8200" }
        }
        service_registration "kubernetes" {}
```

```bash
helm repo add hashicorp https://helm.releases.hashicorp.com
helm install vault hashicorp/vault -n vault --create-namespace -f vault-values.yaml
kubectl -n vault exec vault-0 -- vault operator init
kubectl -n vault exec -it vault-0 -- vault operator unseal
```

`vault operator init` prints 5 unseal keys and a root token: keep them safe, and apart. Run the unseal command three times, with three different keys (it asks for each); then the same for `vault-1` and `vault-2`, which join `vault-0` as followers. On those two, the third key can still print `Sealed true`: they unseal a few seconds later, once they've joined.

Then, with the root token, enable the key store and create a token for the Identity service that can only use it:

```bash
kubectl -n vault exec -it vault-0 -- sh
export VAULT_TOKEN=<root token>
vault secrets enable -path=kv kv-v2
echo 'path "kv/*" { capabilities = ["create", "read", "update", "delete", "list"] }' | vault policy write sunbird-rc -
vault auth tune -max-lease-ttl=87600h token/
vault token create -policy=sunbird-rc -orphan -ttl=87600h -field=token
```

```yaml
vault:
  address: http://vault-active.vault:8200   # always the current leader
```

The `server.affinity` default puts each server on a different node; keep it. (On a one-node test cluster the second and third servers can't schedule: add `--set server.affinity=""` to the install.)

On the trial, `values-trial.yaml` runs its own dev-mode Vault: to try this Vault instead, also set `vault.dev: false` and the new token (`secrets.vaultToken`) in your values file, and upgrade with the files you installed with, yours last. Then restart the OID4VC service: it creates its signing DID through the Identity service when it starts, and may have started before Identity was ready with the new Vault (its token requests then fail with `Error signing JWT`):

```bash
helm upgrade rc ./sunbird-rc -n sunbird-rc -f sunbird-rc/values-credentials.yaml -f images.yaml -f environments/dev/values-trial.yaml \
  -f my-values.yaml --wait
kubectl -n sunbird-rc rollout restart deploy/oid4vc-service
kubectl -n sunbird-rc rollout status deploy/oid4vc-service
```

The upgrade replaces the pods, so start the Try it port-forwards again afterwards. In production, set `oid4vc.issuerDid` to a DID you create once with the Identity service (`POST /did/generate`): the service then signs with it instead of creating a temporary one at each start.

If the active server goes down, another takes over within seconds, once the followers have become voters (`vault operator raft list-peers` shows all three as voters, a minute or so after they join); but issuing can fail for up to half a minute while the Identity service reconnects; it then recovers by itself.

To remove it: `helm uninstall vault -n vault`, then delete its volumes (`kubectl -n vault delete pvc -l app.kubernetes.io/instance=vault`) and the namespace. The volumes hold the keys: delete them only when you mean to.

**Auto-unseal (recommended).** Without it, every server that restarts stays sealed until someone enters three unseal keys. With auto-unseal, Vault unseals itself through a key held elsewhere: add a `seal` stanza inside `server.ha.raft.config` in `vault-values.yaml` (after the `storage` stanza), then initialise with recovery keys instead of unseal keys. This is for a new Vault: one already initialised with unseal keys needs Vault's [seal migration](https://developer.hashicorp.com/vault/docs/concepts/seal#seal-migration) instead:

```bash
kubectl -n vault exec vault-0 -- vault operator init -recovery-shares=5 -recovery-threshold=3
```

All three servers then unseal on their own, now and after every restart. Keep the recovery keys safe: they're needed for some administrative operations, not for unsealing.

The `seal` stanza depends on where the key is held:

* **A cloud KMS** (AWS below): give the pods AWS credentials, through IAM roles for service accounts (IRSA), or `server.extraSecretEnvironmentVars` with `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY`.
* **Another Vault (Transit)**, on-premises or where no cloud KMS is allowed: a separate, small Vault holds the unseal key. On it, enable the `transit` engine, create a key (`autounseal`), and create a token whose policy allows only `update` on `transit/encrypt/autounseal` and `transit/decrypt/autounseal`, with `-period` so Vault renews it. These servers get the token as `VAULT_TOKEN`, from a Secret in the `vault` namespace. In production the unsealer is a long-running Vault of its own; to try it locally, see below.

::: code-group
```hcl [Cloud KMS (AWS)]
seal "awskms" {
  region     = "ap-south-1"
  kms_key_id = "<KMS key id or alias>"
}
```
```hcl [Another Vault (Transit)]
seal "transit" {
  address    = "https://unsealer.example.org:8200"
  key_name   = "autounseal"
  mount_path = "transit/"
}
```
:::

**To try Transit locally**, run the unsealer as a dev-mode release of the same chart (its root token is `root`), and set it up:

```bash
helm install unsealer hashicorp/vault -n vault-unsealer --create-namespace \
  --set server.dev.enabled=true --set injector.enabled=false --set server.image.tag=1.13.3
for i in $(seq 60); do kubectl -n vault-unsealer exec unsealer-vault-0 -- vault status >/dev/null 2>&1 && break; sleep 2; done
kubectl -n vault-unsealer exec -i unsealer-vault-0 -- sh -c '
  export VAULT_TOKEN=root
  vault secrets enable transit
  vault write -f transit/keys/autounseal
  printf "path \"transit/encrypt/autounseal\" { capabilities = [\"update\"] }\npath \"transit/decrypt/autounseal\" { capabilities = [\"update\"] }\n" | vault policy write autounseal -
  vault token create -policy=autounseal -period=24h -field=token'
```

Its address is `http://unsealer-vault.vault-unsealer:8200`. Put the printed token in the `vault-transit` Secret, in the `vault` namespace (created here, before Vault's install):

```bash
kubectl get namespace vault >/dev/null 2>&1 || kubectl create namespace vault
kubectl -n vault create secret generic vault-transit --from-literal=token=<the printed token>
```

Then replace `vault-values.yaml` with this version: the same file as above, plus the token (`extraSecretEnvironmentVars`) and the `seal` stanza. Install `vault` with it as above, and initialise it with recovery keys.

```yaml [vault-values.yaml]
injector: { enabled: false }
server:
  image: { repository: hashicorp/vault, tag: "1.13.3" }
  extraSecretEnvironmentVars:
    - { envName: VAULT_TOKEN, secretName: vault-transit, secretKey: token }
  ha:
    enabled: true
    replicas: 3
    raft:
      enabled: true
      config: |
        listener "tcp" {
          tls_disable = 1
          address = "[::]:8200"
          cluster_address = "[::]:8201"
        }
        storage "raft" {
          path = "/vault/data"
          retry_join { leader_api_addr = "http://vault-0.vault-internal:8200" }
          retry_join { leader_api_addr = "http://vault-1.vault-internal:8200" }
          retry_join { leader_api_addr = "http://vault-2.vault-internal:8200" }
        }
        service_registration "kubernetes" {}
        seal "transit" {
          address    = "http://unsealer-vault.vault-unsealer:8200"
          key_name   = "autounseal"
          mount_path = "transit/"
        }
```

Remove the unsealer afterwards with `helm uninstall unsealer -n vault-unsealer` and `kubectl delete namespace vault-unsealer`.

Google Cloud KMS (`gcpckms`) and Azure Key Vault (`azurekeyvault`) work the same way; see [Vault's seal configuration](https://developer.hashicorp.com/vault/docs/configuration/seal). Auto-unseal through an HSM (PKCS#11) needs Vault Enterprise.
::::

:::: step
### Secrets

Create the Secret yourself (or with your secret manager), in the namespace (created here if it isn't there yet), and name it:

```bash
kubectl get namespace sunbird-rc >/dev/null 2>&1 || kubectl create namespace sunbird-rc
kubectl -n sunbird-rc create secret generic sunbird-rc-secrets \
  --from-literal=postgres-password=... \
  --from-literal=keycloak-admin-password=... --from-literal=keycloak-client-secret=... \
  --from-literal=keycloak-user-password=... \
  --from-literal=vault-token=<the token from the Vault step; on the trial's dev-mode Vault, any value>
```

```yaml
secrets:
  existingSecret: sunbird-rc-secrets
```

The Keycloak keys are only needed with the Registry, and `vault-token` only with Credentials. Use a database password without URL-reserved characters (such as `@`, `/`, `:`), or URL-encode it: the Credentials services read it as part of a URL.
::::

:::: step
### Ingress and TLS

The chart creates one Ingress for `publicHost`, to the gateway; it works with any ingress controller. For the certificate, use [cert-manager](https://cert-manager.io/):

```bash
helm repo add jetstack https://charts.jetstack.io
helm install cert-manager jetstack/cert-manager -n cert-manager --create-namespace --set crds.enabled=true
```

Then a ClusterIssuer: Let's Encrypt for a public host name, or your organisation's certificate authority.

::: code-group
```yaml [Let's Encrypt]
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata: { name: letsencrypt }
spec:
  acme:
    server: https://acme-v02.api.letsencrypt.org/directory
    email: ops@example.org
    privateKeySecretRef: { name: letsencrypt-account }
    solvers: [{ http01: { ingress: { ingressClassName: nginx } } }]
```
```yaml [Your CA]
# Your CA's certificate and key; for a test, make one:
#   openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj "/CN=Test CA" -keyout ca.key -out ca.crt \
#     -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign,cRLSign
# kubectl -n cert-manager create secret tls org-ca --cert=ca.crt --key=ca.key
# then save this as org-ca.yaml and: kubectl apply -f org-ca.yaml
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata: { name: org-ca }
spec: { ca: { secretName: org-ca } }
```
:::

```yaml
publicHost: rc.example.org
publicScheme: https
ingress:
  className: nginx                 # your controller's class
  certManager:
    clusterIssuer: letsencrypt     # the chart adds the annotation; the certificate goes in <release>-tls
```

With Let's Encrypt (an HTTP-01 challenge), `publicHost`'s DNS must point at the ingress controller and port 80 must be reachable from the internet. Try Let's Encrypt's staging server first (`https://acme-staging-v02.api.letsencrypt.org/directory`, generous rate limits), then switch `server` to production. If port 80 can't be opened, use a [DNS-01 solver](https://cert-manager.io/docs/configuration/acme/dns01/) instead.

Keycloak issues tokens for `https://<publicHost>/auth` and the Registry checks them there, so pods must reach that address through the ingress too. If TLS ends at a load balancer before the ingress, leave `certManager` out.

To try this on the trial, your values file needs only `ingress` (`enabled: true`, your controller's class and the ClusterIssuer); keep the trial's `publicHost`. The certificate becomes Ready (`kubectl -n sunbird-rc get certificate`), though without an ingress controller the Ingress gets no address.

To remove cert-manager later (`helm uninstall` keeps its resource types, so delete those too):

```bash
kubectl delete clusterissuer --all
helm uninstall cert-manager -n cert-manager
kubectl get crd -o name | grep cert-manager.io | xargs kubectl delete
kubectl delete namespace cert-manager
kubectl -n kube-system delete lease cert-manager-controller cert-manager-cainjector-leader-election --ignore-not-found
```

The last line removes the two leader-election records cert-manager keeps in `kube-system`.
::::

:::: step
### Your own certificate authority (optional)

If `publicHost`'s certificate is from your organisation's or a national certificate authority rather than a public one, the Registry must trust it: it fetches Keycloak's keys from `https://<publicHost>`. Give it the CA certificate:

```bash
kubectl get namespace sunbird-rc >/dev/null 2>&1 || kubectl create namespace sunbird-rc
kubectl -n sunbird-rc create configmap trusted-ca --from-file=ca.crt=ca.crt
```

The first line creates the namespace if the Secrets step hasn't: the ConfigMap must exist before you install. `ca.crt` is the CA certificate, the same file the CA ClusterIssuer uses.

```yaml
trustedCA:
  existingConfigMap: trusted-ca
  key: ca.crt
```

At startup, the Registry adds it to a copy of Java's truststore and uses that. To confirm, look for "Certificate was added to keystore" in the log of the Registry pod's init container:

```bash
kubectl -n sunbird-rc logs deploy/registry -c trust-ca
```

The truststore is only used for HTTPS, so on the trial (plain HTTP) this is as far as it can be checked.
::::

:::: step
### Keycloak high availability (optional)

```yaml
keycloak:
  replicas: 2
```

With more than one replica, the chart turns on Keycloak's clustering: the pods find each other through a headless Service (`keycloak-cluster`, JGroups `DNS_PING` over TCP) and keep two copies of every session, so a pod can go down without signing anyone out. The chart also adds a PodDisruptionBudget. All replicas share the database. To confirm the pods formed one cluster, look for Infinispan's cluster view in a Keycloak pod's log; it lists every member:

```bash
kubectl -n sunbird-rc logs deploy/keycloak | grep ISPN000094
```
::::

:::: step
### Scale and exposure

```yaml
registry: { replicas: 3 }
oid4vc: { redisUrl: redis://redis.internal:6379 }   # with Redis it runs 2 replicas; redis://:<password>@host:6379, or rediss:// for TLS
gateway: { exposeClaims: false }                    # the Claims service has no authentication
```

The Credentials APIs have no authentication of their own, so the chart doesn't route them through the gateway: your systems call them inside the cluster (`http://credential.<namespace>.svc:3000` and so on). To reach them from outside, put them behind your own authenticated API gateway.

The gateway routes the OID4VC service's wallet-facing endpoints only: it refuses creating offers (`POST /oid4vc/offer`) and presentation requests (`POST /vp/request`), and reading their status (`/vp/status/`), so your issuer and verifier systems call `http://oid4vc-service.<namespace>.svc:3400` inside the cluster. Those calls also need a bearer token: with the Registry, the chart checks them against the release's Keycloak (any token from the `sunbird-rc` realm). Credentials only has no Keycloak, so set `oid4vc.auth.jwksUri` and `oid4vc.auth.issuer` to your own OpenID Connect provider's to turn it on; left empty, it stays off.

Every service has resource requests and limits (`resources`), and a PodDisruptionBudget when it runs more than one replica.
::::

:::: step
### Install and check

With your mode's values file (`values-registry.yaml`, `values-credentials.yaml` or `values-registry-credentials.yaml`, as here):

```bash
helm install rc ./sunbird-rc -n sunbird-rc -f sunbird-rc/values-registry-credentials.yaml -f images.yaml -f my-values.yaml \
  --wait --timeout 20m
kubectl -n sunbird-rc get pods
```

Then the Registry's example script, through the Ingress, with your client secret and default user password:

```bash
cd ../compose/registry
KEYCLOAK_SECRET=<admin-api client secret> KEYCLOAK_DEFAULT_USER_PASSWORD=<default user password> \
  REGISTRY=https://rc.example.org/registry AUTH=https://rc.example.org python3 try.py
```
::::
:::::

### What it doesn't do for you

* **Elasticsearch, Kafka, notifications, ID generation, encryption, metrics, file storage, DigiLocker.** Not in the chart; set their Registry settings with `registry.extraEnv` (see the [Environment Variable Reference](/registry/configure/environment-variables)).
* **Backups**: of your Postgres, and of Vault (and its unseal keys, kept apart).

## Schemas

The Registry reads its schemas from the chart's `files/schemas/` folder (the sample `Learner.json` is there), or from your own ConfigMap, one key per schema file (`schemas.existingConfigMap`). After adding or changing one, upgrade the release; the Registry restarts when its schemas change.

The commands below run from `deploy/helm` (after Try it, `cd ../../helm`), with a schema you wrote, such as the Student example in [Create your own schemas](/registry/schemas/creating-your-own-schemas), saved there as `Student.json`; for your own ConfigMap, put your schema files in a `schemas/` folder there instead. They're for the trial; in production, use your own files (`-f sunbird-rc/values-<mode>.yaml -f images.yaml -f my-values.yaml`), with `schemas: { existingConfigMap: my-schemas }` in yours for a ConfigMap. Always upgrade with the files you installed with, in the same order: another mode's file would remove that mode's services.

::: code-group
```bash [Chart folder]
cp Student.json sunbird-rc/files/schemas/
helm upgrade rc ./sunbird-rc -n sunbird-rc -f sunbird-rc/values-<mode>.yaml -f images.yaml -f environments/dev/values-trial.yaml --wait
```
```bash [Your ConfigMap]
kubectl -n sunbird-rc create configmap my-schemas --from-file=schemas/ --dry-run=client -o yaml | kubectl apply -f -
helm upgrade rc ./sunbird-rc -n sunbird-rc -f sunbird-rc/values-<mode>.yaml -f images.yaml -f environments/dev/values-trial.yaml \
  --set schemas.existingConfigMap=my-schemas --wait
```
:::

To check the new schema on the trial, create a record of it through the gateway's port-forward from Try it, with the `admin-api` token. Ask for the token at `http://localhost:8080/auth`: the trial's Keycloak issues tokens for its `publicHost`, which is what the Registry checks, whatever address you reach it at. For the Student example:

```bash
TOKEN=$(curl -s http://localhost:8080/auth/realms/sunbird-rc/protocol/openid-connect/token \
  -d grant_type=client_credentials -d client_id=admin-api -d client_secret=trial-client-secret | jq -r .access_token)
curl -sS -X POST http://localhost:8080/registry/api/v1/Student -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/json' -d '{"name": "Ravi", "phoneNumber": "9000000002", "email": "ravi@example.org", "school": "Example School"}'
```

The [Registry APIs](/registry/api-reference/registry/using-the-apis) work the same way, with `REGISTRY=http://localhost:8080/registry`.


## Upgrade

[`images.yaml`]({{repo-url}}/deploy/helm/images.yaml), beside the chart, has the image of every service at the current releases. Get the new chart, compare your values with its `values.yaml`, and upgrade:

```bash
helm upgrade rc ./sunbird-rc -n sunbird-rc -f sunbird-rc/values-<mode>.yaml -f images.yaml -f my-values.yaml --wait --timeout 20m
```

See [Upgrading](/use/upgrading) for what changed between releases.

## The older `devops` charts

The Helm charts in the `Sunbird-RC/devops` repository (`deploy-as-code/helm`) are deprecated: they were written for older releases and aren't maintained. Use this chart instead, with a fresh set of values. To keep an existing deployment's data, back up its database first ([Backup and restore](/registry/configure/backup-and-restore)) and point this chart at it ([Postgres](#postgres)); [Upgrading](/use/upgrading) lists what changes between releases.
