{{/* Names and labels */}}
{{- define "rc.name" -}}{{ .Release.Name }}{{- end -}}
{{- define "rc.labels" -}}
app.kubernetes.io/part-of: sunbird-rc
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
{{- end -}}
{{- define "rc.selector" -}}
app.kubernetes.io/instance: {{ .ctx.Release.Name }}
app.kubernetes.io/name: {{ .name }}
{{- end -}}

{{/* The Secret with passwords and tokens */}}
{{- define "rc.secretName" -}}
{{- default (printf "%s-secrets" .Release.Name) .Values.secrets.existingSecret -}}
{{- end -}}
{{- define "rc.secretEnv" -}}
- name: {{ .env }}
  valueFrom:
    secretKeyRef:
      name: {{ include "rc.secretName" .ctx }}
      key: {{ .key }}
{{- end -}}

{{/* Postgres: the release's own, or yours */}}
{{- define "rc.dbHost" -}}
{{- if .Values.postgresql.enabled -}}db{{- else -}}{{ required "database.external.host is required (or postgresql.enabled for a trial)" .Values.database.external.host }}{{- end -}}
{{- end -}}
{{- define "rc.dbPort" -}}{{ if .Values.postgresql.enabled }}5432{{ else }}{{ .Values.database.external.port }}{{ end }}{{- end -}}
{{- define "rc.dbUser" -}}{{ if .Values.postgresql.enabled }}postgres{{ else }}{{ .Values.database.external.user }}{{ end }}{{- end -}}
{{/* A Prisma DATABASE_URL for one Credentials service, in its own schema; DB_PASSWORD comes from the Secret */}}
{{- define "rc.prismaUrl" -}}
postgres://{{ include "rc.dbUser" .ctx }}:$(DB_PASSWORD)@{{ include "rc.dbHost" .ctx }}:{{ include "rc.dbPort" .ctx }}/{{ .ctx.Values.database.name }}?schema={{ .schema }}&connect_timeout=60{{ include "rc.sslParam" .ctx | replace "?" "&" }}
{{- end -}}

{{/* "?sslmode=..." for JDBC and Prisma URLs, when database.external.sslMode is set */}}
{{- define "rc.sslParam" -}}{{ with and (not .Values.postgresql.enabled) .Values.database.external.sslMode }}?sslmode={{ . }}{{ end }}{{- end -}}

{{- define "rc.publicUrl" -}}{{ .Values.publicScheme }}://{{ required "publicHost is required" .Values.publicHost }}{{- end -}}

{{/* An image: "repository:tag" from images.yaml ({ repository, tag }), or one "repository:tag" string */}}
{{- define "rc.image" -}}
{{- if kindIs "map" . -}}{{ required "an image needs a repository" .repository }}:{{ required "an image needs a tag" .tag }}
{{- else -}}{{ required "no image: add -f images.yaml (deploy/helm/images.yaml) to the helm command" . }}
{{- end -}}
{{- end -}}

{{/* Node placement, for every pod of the release */}}
{{- define "rc.placement" -}}
{{- with .Values.nodeSelector }}
nodeSelector: {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .Values.tolerations }}
tolerations: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/* Placement, plus the pod security context, for the Sunbird RC pods (not the trial's Postgres and Vault, whose
images need to start as root) */}}
{{- define "rc.podSpec" -}}
{{- include "rc.placement" . }}
{{- with .Values.podSecurityContext }}
securityContext: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/* A checksum of the passwords and tokens: of the chart's Secret, or of yours (read from the cluster) */}}
{{- define "rc.secretsChecksum" -}}
{{- if .Values.secrets.existingSecret -}}
{{- (lookup "v1" "Secret" .Release.Namespace .Values.secrets.existingSecret).data | toJson | sha256sum -}}
{{- else -}}
{{- include (print .Template.BasePath "/secrets.yaml") . | sha256sum -}}
{{- end -}}
{{- end -}}
{{- define "rc.vaultAddr" -}}{{ if .Values.vault.dev }}http://vault:8200{{ else }}{{ .Values.vault.address }}{{ end }}{{- end -}}

{{/*
Service names match the Docker Compose setup (registry, keycloak, claim-ms, identity, ...), so the gateway uses the
same nginx routes: install one release per namespace.

A Deployment and its Service. Arguments (dict): ctx, name, image, replicas, port, probePath, resources,
env (YAML list as a string), volumes and volumeMounts (YAML strings), and optionally servicePort, serviceType,
waitForDb (wait for Postgres before starting), waitFor (URLs that must answer before starting) and extraInit (more
init containers, as a YAML string).
*/}}
{{- define "rc.service" -}}
{{- $v := .ctx.Values -}}
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ .name }}
  labels:
    {{- include "rc.labels" .ctx | nindent 4 }}
    app.kubernetes.io/name: {{ .name }}
spec:
  replicas: {{ .replicas | default 1 }}
  {{- with $v.progressDeadlineSeconds }}
  progressDeadlineSeconds: {{ . }}
  {{- end }}
  selector:
    matchLabels:
      {{- include "rc.selector" . | nindent 6 }}
  template:
    metadata:
      labels:
        {{- include "rc.labels" .ctx | nindent 8 }}
        app.kubernetes.io/name: {{ .name }}
      annotations:
        checksum/secrets: {{ include "rc.secretsChecksum" .ctx }}
        {{- with .checksum }}
        checksum/config: {{ . }}
        {{- end }}
    spec:
      {{- with include "rc.podSpec" .ctx | trim }}{{ . | nindent 6 }}{{ end }}
      {{- if or .waitForDb .waitFor .extraInit }}
      # Start once what this service needs is up, as depends_on does in Docker Compose
      initContainers:
        {{- if .waitForDb }}
        - name: wait-for-db
          image: {{ include "rc.image" $v.postgresql.image }}
          imagePullPolicy: {{ $v.imagePullPolicy }}
          command: [sh, -c, "until pg_isready -h {{ include "rc.dbHost" .ctx }} -p {{ include "rc.dbPort" .ctx }}; do sleep 2; done"]
          {{- with $v.securityContext }}
          securityContext: {{- toYaml . | nindent 12 }}
          {{- end }}
        {{- end }}
        {{- with .extraInit }}
        {{- . | nindent 8 }}
        {{- end }}
        {{- range $i, $url := .waitFor }}
        - name: wait-for-{{ $i }}
          image: {{ include "rc.image" $v.gateway.image }}
          imagePullPolicy: {{ $v.imagePullPolicy }}
          command: [sh, -c, "until curl -sf -o /dev/null {{ $url }}; do sleep 3; done"]
          {{- with $v.securityContext }}
          securityContext: {{- toYaml . | nindent 12 }}
          {{- end }}
        {{- end }}
      {{- end }}
      containers:
        - name: {{ .name }}
          image: {{ include "rc.image" .image }}
          imagePullPolicy: {{ $v.imagePullPolicy }}
          ports:
            - containerPort: {{ .port }}
          {{- with .env }}
          env: {{- . | nindent 12 }}
          {{- end }}
          {{- with .volumeMounts }}
          volumeMounts: {{- . | nindent 12 }}
          {{- end }}
          # Started and alive once the port answers; ready once the health check passes
          startupProbe:
            tcpSocket: { port: {{ .port }} }
            periodSeconds: 10
            failureThreshold: 60
          readinessProbe:
            httpGet: { path: {{ .probePath }}, port: {{ .port }} }
            periodSeconds: 10
            timeoutSeconds: 10
          livenessProbe:
            tcpSocket: { port: {{ .port }} }
            periodSeconds: 20
            failureThreshold: 6
          {{- with $v.securityContext }}
          securityContext: {{- toYaml . | nindent 12 }}
          {{- end }}
          {{- with .resources }}
          resources: {{- toYaml . | nindent 12 }}
          {{- end }}
      {{- with .volumes }}
      volumes: {{- . | nindent 8 }}
      {{- end }}
---
apiVersion: v1
kind: Service
metadata:
  name: {{ .name }}
  labels:
    {{- include "rc.labels" .ctx | nindent 4 }}
spec:
  selector:
    {{- include "rc.selector" . | nindent 4 }}
  {{- with .serviceType }}
  type: {{ . }}
  {{- end }}
  ports:
    - port: {{ .servicePort | default .port }}
      targetPort: {{ .port }}
{{- if and $v.podDisruptionBudget (gt (int (.replicas | default 1)) 1) }}
---
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: {{ .name }}
spec:
  minAvailable: 1
  selector:
    matchLabels:
      {{- include "rc.selector" . | nindent 6 }}
{{- end }}
{{- end -}}

{{- define "rc.keycloakEnv" -}}
- { name: DB_VENDOR, value: postgres }
- { name: DB_ADDR, value: {{ include "rc.dbHost" . | quote }} }
- { name: DB_PORT, value: {{ include "rc.dbPort" . | quote }} }
- { name: DB_DATABASE, value: {{ .Values.database.name | quote }} }
- { name: DB_USER, value: {{ include "rc.dbUser" . | quote }} }
{{- with include "rc.sslParam" . }}
- { name: JDBC_PARAMS, value: {{ trimPrefix "?" . | quote }} }
{{- end }}
{{ include "rc.secretEnv" (dict "ctx" . "env" "DB_PASSWORD" "key" "postgres-password") }}
- { name: KEYCLOAK_USER, value: {{ .Values.keycloak.adminUser | quote }} }
{{ include "rc.secretEnv" (dict "ctx" . "env" "KEYCLOAK_PASSWORD" "key" "keycloak-admin-password") }}
- { name: KEYCLOAK_IMPORT, value: /opt/jboss/keycloak/imports/realm-export.json }
- { name: PROXY_ADDRESS_FORWARDING, value: "true" }
# Bind to the pod's IP: by default this Keycloak binds to `hostname -i`, which fails when a pod has more than one
# address (IPv4 and IPv6), and its clustering layer (JGroups) refuses 0.0.0.0
- name: BIND
  valueFrom: { fieldRef: { fieldPath: status.podIP } }
# Clustering over TCP, finding the other pods through the headless Service, even with one pod: this Keycloak's
# default is UDP multicast, which many networks block, and without it the clustering services fail to start
- { name: JGROUPS_DISCOVERY_PROTOCOL, value: dns.DNS_PING }
- { name: JGROUPS_DISCOVERY_PROPERTIES, value: {{ printf "dns_query=keycloak-cluster.%s.svc.cluster.local" .Release.Namespace | quote }} }
- { name: JGROUPS_TRANSPORT_STACK, value: tcp }
{{- if gt (int .Values.keycloak.replicas) 1 }}
# Keep two copies of every session, so one pod can go down without signing anyone out
- { name: CACHE_OWNERS_COUNT, value: "2" }
- { name: CACHE_OWNERS_AUTH_SESSIONS_COUNT, value: "2" }
{{- end }}
# Every token's issuer is the public address, which the Registry checks
- { name: KEYCLOAK_FRONTEND_URL, value: {{ printf "%s/auth" (include "rc.publicUrl" .) | quote }} }
{{- range $k, $v := .Values.keycloak.extraEnv }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}

{{- define "rc.jdbcEnv" -}}
- { name: connectionInfo_uri, value: {{ printf "jdbc:postgresql://%s:%s/%s%s" (include "rc.dbHost" .) (include "rc.dbPort" .) .Values.database.name (include "rc.sslParam" .) | quote }} }
- { name: connectionInfo_username, value: {{ include "rc.dbUser" . | quote }} }
{{ include "rc.secretEnv" (dict "ctx" . "env" "connectionInfo_password" "key" "postgres-password") }}
{{- end -}}

{{- define "rc.registryEnv" -}}
{{- $r := .Values.registry -}}
{{- $signing := and $r.signing .Values.credentials.enabled -}}
{{ include "rc.jdbcEnv" . }}
- { name: authentication_enabled, value: "true" }
- { name: sunbird_sso_url, value: "http://keycloak:8080/auth" }
- { name: sunbird_sso_realm, value: sunbird-rc }
- { name: sunbird_sso_admin_client_id, value: admin-api }
{{ include "rc.secretEnv" (dict "ctx" . "env" "sunbird_sso_admin_client_secret" "key" "keycloak-client-secret") }}
- { name: sunbird_sso_client_id, value: registry-frontend }
# Tokens are checked against the public address of Keycloak, their issuer
- { name: OAUTH2_RESOURCES_0_URI, value: {{ printf "%s/auth/realms/sunbird-rc" (include "rc.publicUrl" .) | quote }} }
- { name: OAUTH2_RESOURCES_0_PROPERTIES_ROLES_PATH, value: realm_access.roles }
- { name: identity_provider, value: dev.sunbirdrc.auth.keycloak.KeycloakProviderImpl }
- { name: sunbird_keycloak_user_set_password, value: "true" }
{{ include "rc.secretEnv" (dict "ctx" . "env" "sunbird_keycloak_user_password" "key" "keycloak-user-password") }}
- { name: search_providerName, value: dev.sunbirdrc.registry.service.NativeSearchService }
- { name: claims_enabled, value: {{ $r.claims | quote }} }
- { name: claims_url, value: "http://claim-ms:8082" }
- { name: did_enabled, value: {{ $signing | quote }} }
- { name: signature_enabled, value: {{ $signing | quote }} }
- { name: signature_provider, value: dev.sunbirdrc.registry.service.impl.SignatureV2ServiceImpl }
- { name: did_health_check_url, value: "http://identity:3332/health" }
- { name: did_generate_url, value: "http://identity:3332/did/generate" }
- { name: did_resolve_url, value: "http://identity:3332/did/resolve/{id}" }
- { name: signature_v2_credential_did_method, value: rcw }
- { name: signature_v2_issuer_did_method, value: issuer }
- { name: signature_v2_schema_author, value: Registry }
- { name: signature_v2_schema_author_did_method, value: author }
- { name: signature_v2_health_check_url, value: "http://credential:3000/health" }
- { name: signature_v2_issue_url, value: "http://credential:3000/credentials/issue" }
- { name: signature_v2_get_url, value: "http://credential:3000/credentials/{id}" }
- { name: signature_v2_delete_url, value: "http://credential:3000/credentials/{id}" }
- { name: signature_v2_verify_url, value: "http://credential:3000/credentials/{id}/verify" }
- { name: signature_v2_verify_any_url, value: "http://credential:3000/credentials/verify" }
- { name: signature_v2_revocation_list_url, value: "http://credential:3000/credentials/revocation-list?issuerId={issuerDid}&page={page}&limit={limit}" }
- { name: signature_v2_schema_health_check_url, value: "http://credential-schema:3333/health" }
- { name: signature_v2_schema_create_url, value: "http://credential-schema:3333/credential-schema" }
- { name: signature_v2_schema_update_url, value: "http://credential-schema:3333/credential-schema/{id}/{version}" }
- { name: signature_v2_schema_get_by_id_and_version_url, value: "http://credential-schema:3333/credential-schema/{id}/{version}" }
- { name: signature_v2_schema_search_by_tags_url, value: "http://credential-schema:3333/credential-schema?tags={tags}" }
- { name: oid4vc_enabled, value: {{ and $r.oid4vcOffers .Values.oid4vc.enabled | quote }} }
- { name: oid4vc_offer_url, value: "http://oid4vc-service:3400/oid4vc/offer" }
- { name: registry_base_apis_enable, value: "false" }
# Required by the registry's configuration even when unused
- { name: elastic_search_password, value: "" }
- { name: sunbird_sso_publickey, value: "" }
{{- range $k, $v := $r.extraEnv }}
- { name: {{ $k }}, value: {{ $v | quote }} }
{{- end }}
{{- end -}}

{{- define "rc.claimEnv" -}}
{{ include "rc.jdbcEnv" . }}
- { name: sunbirdrc_url, value: "http://registry:8081" }
{{- end -}}

{{/* The Credentials services: each keeps its tables in its own schema of the database */}}
{{- define "rc.prismaEnv" -}}
{{ include "rc.secretEnv" (dict "ctx" .ctx "env" "DB_PASSWORD" "key" "postgres-password") }}
- { name: DATABASE_URL, value: {{ include "rc.prismaUrl" . | quote }} }
- { name: ENABLE_AUTH, value: "false" }
- { name: JWKS_URI, value: "" }
{{- end -}}

{{- define "rc.identityEnv" -}}
{{ include "rc.prismaEnv" (dict "ctx" . "schema" "identity") }}
- { name: VAULT_ADDR, value: {{ include "rc.vaultAddr" . | quote }} }
- { name: VAULT_BASE_URL, value: {{ printf "%s/v1" (include "rc.vaultAddr" .) | quote }} }
- { name: VAULT_ROOT_PATH, value: {{ printf "%s/v1/kv" (include "rc.vaultAddr" .) | quote }} }
{{ include "rc.secretEnv" (dict "ctx" . "env" "VAULT_TOKEN" "key" "vault-token") }}
- { name: VAULT_TIMEOUT, value: "5000" }
- { name: VAULT_PROXY, value: "false" }
- { name: SIGNING_ALGORITHM, value: Ed25519Signature2020 }
- { name: WEB_DID_BASE_URL, value: {{ printf "%s/identity" (include "rc.publicUrl" .) | quote }} }
{{- end -}}

{{- define "rc.schemaEnv" -}}
{{ include "rc.prismaEnv" (dict "ctx" . "schema" "credential_schema") }}
- { name: IDENTITY_BASE_URL, value: "http://identity:3332" }
{{- end -}}

{{- define "rc.credentialEnv" -}}
{{ include "rc.prismaEnv" (dict "ctx" . "schema" "credentials") }}
- { name: IDENTITY_BASE_URL, value: "http://identity:3332" }
- { name: SCHEMA_BASE_URL, value: "http://credential-schema:3333" }
- { name: CREDENTIAL_SERVICE_BASE_URL, value: "http://credential:3000" }
- { name: STATUS_LIST_ENABLED, value: {{ .Values.credentials.statusList | quote }} }
- { name: QR_TYPE, value: "" }
{{- end -}}

{{- define "rc.oid4vcEnv" -}}
- { name: PORT, value: "3400" }
- { name: PUBLIC_URL, value: {{ include "rc.publicUrl" . | quote }} }
- { name: INTERNAL_URL, value: "http://oid4vc-service:3400" }
- { name: CREDENTIAL_SERVICE_BASE_URL, value: "http://credential:3000" }
- { name: IDENTITY_BASE_URL, value: "http://identity:3332" }
- { name: SCHEMA_BASE_URL, value: "http://credential-schema:3333" }
- { name: SESSION_STORE, value: {{ ternary "redis" "memory" (ne .Values.oid4vc.redisUrl "") | quote }} }
- { name: REDIS_URL, value: {{ .Values.oid4vc.redisUrl | quote }} }
- { name: OID4VP_ENABLED, value: "true" }
- { name: OID4VP_SIGN_REQUEST, value: "false" }
- { name: ISSUER_DID, value: {{ .Values.oid4vc.issuerDid | quote }} }
{{- /* Bearer auth on creating offers and presentation requests: the release's Keycloak when the Registry runs,
otherwise the provider in oid4vc.auth, otherwise off */}}
{{- $a := .Values.oid4vc.auth }}
{{- if .Values.registry.enabled }}
- { name: ENABLE_AUTH, value: "true" }
- { name: JWKS_URI, value: "http://keycloak:8080/auth/realms/sunbird-rc/protocol/openid-connect/certs" }
- { name: AUTH_ISSUER, value: {{ printf "%s/auth/realms/sunbird-rc" (include "rc.publicUrl" .) | quote }} }
{{- else if $a.jwksUri }}
- { name: ENABLE_AUTH, value: "true" }
- { name: JWKS_URI, value: {{ $a.jwksUri | quote }} }
- { name: AUTH_ISSUER, value: {{ $a.issuer | quote }} }
{{- else }}
- { name: ENABLE_AUTH, value: "false" }
- { name: JWKS_URI, value: "" }
{{- end }}
{{- end -}}
