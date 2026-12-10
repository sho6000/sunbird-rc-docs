---
title: "Backup and restore"
---

# Backup and restore

What to back up, and how, for the [Docker Compose](/registry/install/docker-compose) and [Kubernetes (Helm)](/use/kubernetes) setups.

| What | Holds | When |
| --- | --- | --- |
| **PostgreSQL** | One database for the Registry, Keycloak, the Claims service, and the Credentials services' schemas (`identity`, `credential_schema`, `credentials`) | Always |
| **Vault** | The issuers' private keys: losing Vault loses them | With signed credentials, or Credentials |
| **Vault's unseal or recovery keys** | Needed to open Vault after a restore; keep them apart from its backups | With Vault |
| **Kafka, Elasticsearch, ClickHouse, file storage (MinIO or S3)** | Their own data | If you run them: use their own backup tools |

## Docker Compose

### PostgreSQL

Postgres runs in the `db` service (user `postgres`; database `registry`, or `credentials` in the Credentials-only setup: use that name in both commands). Back it up with a custom-format dump:

```bash
docker compose exec -T db pg_dump -U postgres -Fc registry > registry.dump
```

To restore, stop the other services, so nothing writes during the restore, then start everything again (add your
profiles, such as `--profile credentials`, to the last command):

```bash
docker compose stop $(docker compose ps --services | grep -v '^db$')
docker compose exec -T db pg_restore -U postgres -d registry --clean --if-exists < registry.dump
docker compose up -d --wait
```

### Vault

Production Vault keeps its data in files on the `vault-data` volume. Copy them with Vault stopped; it comes back
sealed, so unseal it as after any restart:

```bash
docker compose stop vault
docker compose run --rm --no-deps -v "$PWD:/backup" --entrypoint tar vault -czf /backup/vault-data.tgz -C /vault/file .
docker compose start vault
```

To restore, replace the volume's contents with Vault stopped, then start and unseal it:

```bash
docker compose stop vault
docker compose run --rm --no-deps -v "$PWD:/backup" --entrypoint sh vault -c 'rm -rf /vault/file/* && tar -xzf /backup/vault-data.tgz -C /vault/file'
docker compose start vault
```

## Kubernetes (Helm)

### PostgreSQL

In production, the chart uses your own PostgreSQL ([Postgres](/use/kubernetes#postgres)): rely on your provider's
backups and point-in-time recovery, and take a portable dump with `pg_dump -Fc` from any machine that can reach it.

On the trial, Postgres runs in the release (`db-0`). Dump it:

```bash
kubectl -n sunbird-rc exec db-0 -- pg_dump -U postgres -Fc registry > registry.dump
```

To restore, stop the services, restore, then bring them back by upgrading with the files you installed with:

```bash
kubectl -n sunbird-rc scale deploy --all --replicas=0
kubectl -n sunbird-rc exec -i db-0 -- pg_restore -U postgres -d registry --clean --if-exists < registry.dump
helm upgrade rc ./sunbird-rc -n sunbird-rc -f sunbird-rc/values-<mode>.yaml -f images.yaml -f environments/dev/values-trial.yaml --wait
```

### Vault

HashiCorp's chart stores Vault in Raft, which takes snapshots while it runs. Save one and copy it out, with the root
token:

```bash
kubectl -n vault exec vault-0 -- env VAULT_TOKEN=<root token> vault operator raft snapshot save /tmp/vault.snap
kubectl -n vault cp vault-0:/tmp/vault.snap vault.snap
```

To restore, copy it in and restore it on the active server:

```bash
kubectl -n vault cp vault.snap vault-0:/tmp/vault.snap
kubectl -n vault exec vault-0 -- env VAULT_TOKEN=<root token> vault operator raft snapshot restore /tmp/vault.snap
```

See Vault's [Raft snapshots](https://developer.hashicorp.com/vault/docs/commands/operator/raft#snapshot).

For file-system backups and continuous archiving of PostgreSQL, in either setup, see PostgreSQL's
[Backup and Restore](https://www.postgresql.org/docs/16/backup.html).

## Cassandra

::: warning Experimental
Cassandra support in the registry is experimental, and as shipped in v2.1.0 it is unlikely to start: it is configured for the JanusGraph `cql` backend, whose driver isn't in the build. Use PostgreSQL unless you build and test Cassandra support yourself. See [What databases can be used for Registry?](/help/faqs#what-databases-can-be-used-for-registry)
:::

SSTables live under the keyspace directory (default `/var/lib/cassandra/data/`), per the path in `cassandra.yaml`.

### Backup

::::: tabs
== Snapshot-based

Via `nodetool snapshot`, which flushes memtables and hard-links SSTables.

All keyspaces, one keyspace (with a name for the snapshot), or one table:

```bash
nodetool snapshot
```

```bash
nodetool snapshot -t 2026.12.04 registry_db
```

```bash
nodetool snapshot --table <table> registry_db
```

Transfer snapshots off-box (S3, GCS, Azure) afterward. `nodetool clearsnapshot` removes them locally.

::: warning
Snapshots don't back up the schema; do that separately.
:::

* *Advantages*: simple, easy to manage.
* *Disadvantages*: daily full-keyspace snapshots don't scale well for large datasets; transfer to cold storage can get expensive.

== Incremental

Set `incremental_backups: true` in `cassandra.yaml`. Cassandra then hard-links newly-flushed SSTables into a backup directory as they're written, on top of the last full snapshot.

* *Advantages*: lower disk usage, lower transfer cost.
* *Disadvantages*: Cassandra doesn't clean these up automatically (you need your own pruning script); produces many small files; can't selectively back up individual column families.
:::::

### Restore

:::: tabs
== nodetool refresh

Loads newly-placed SSTables without a restart.

1. Create the schema if missing
2. Truncate the table if needed
3. Copy the snapshot's SSTable directory into place
4. Run `nodetool refresh`

== sstableloader

Loads a set of SSTables into a running cluster. It works for external data, existing SSTables, or snapshot restores:

```bash
sstableloader -d <ip> /home/data
```

Create the schema and truncate the table first if needed.
::::
