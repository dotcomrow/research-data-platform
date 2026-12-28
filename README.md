# Research Data Platform

GitOps-owned data foundation for Suncoast Signal and future research domains.
The first domain pack discovers software and application opportunities, while
the core data model remains reusable for market intelligence, customer voice,
competitor research, news analysis, and other evidence-driven workflows.

This repository owns durable data resources and their contracts. It does not
contain source collectors, the research API, or the research MFE.

## What this repository creates

- A `research` Kubernetes namespace and workload identities.
- A dedicated `research` database on the shared external Oracle PostgreSQL VM,
  reached only through the standard SSH tunnel.
- Separate database identities for schema ownership, application access,
  ingestion, and read-only analysis.
- Nineteen ordered, checksummed migrations that create 77 generic research tables,
  add authenticated workspace discovery, and grant the application read access
  to processing results
  plus an app-opportunity domain pack.
- Versioned deterministic and AI processing pipelines with reproducible
  processor, prompt, model, run, and output provenance.
- A concept graph with source backlinks, relationship evidence, rolling
  popularity metrics, and evidence-grounded question/answer records.
- Provider-neutral embeddings with exact cosine retrieval available now and
  explicit profiles for a later approximate vector index.
- Database-enforced workspace isolation for application, ingestion, and
  read-only identities.
- A versioned catalog for public-source connectors.
- Kafka topics, retention settings, and Vault declarations consumed by the
  central Kafka security reconciler.
- Runtime secrets synchronized from Vault with External Secrets.
- Redis logical-database allocation and cache-key conventions.
- A persistent staging volume for large artifacts before durable object-store
  upload.
- Network policies for the data-plane dependencies.

## Ownership boundaries

| Resource | Owner |
| --- | --- |
| Research schemas, roles, source catalog, event contracts, topic declarations | This repository |
| Oracle VM, PostgreSQL availability, and durable data volume | `suncoast-external-infrastructure` |
| Multi-database PostgreSQL backups | `k8s-cms` backup workflow |
| Kafka brokers and central SCRAM/ACL reconciliation | `k8s-kafka` |
| Redis cluster and password | `k8s-redis` |
| Directus platform metadata | `k8s-cms` |
| Collectors, analyzers, API services, and workers | Their application repositories |
| R2/GCS bucket provisioning | The selected provider's Terraform owner |

The research MFE must use shell-owned named HTTP or GraphQL services. Browser
code must never connect directly to PostgreSQL, Kafka, Redis, Vault, or object
storage.

## Apply order

The manifests use Argo CD sync waves and are intended to be applied as one
GitOps application:

```sh
kubectl apply -f manifests/
```

Important prerequisites:

- Vault is available at `vault.vault.svc.cluster.local:8200` and the
  `vault-root-token` Secret exists in the `vault` namespace, matching the
  established platform bootstrap pattern.
- The Oracle PostgreSQL VM and reserved IP have been provisioned by
  `suncoast-external-infrastructure`.
- The shared tunnel host and private key exist in Vault as
  `secret/directus_db_ssh_tunnel_host#value` and
  `secret/directus_db_ssh_private_key_b64#value`. The existing tunnel key is
  also authorized for the VM's `ubuntu` administrator so a fresh platform can
  reconcile roles and create the database without another secret.
- External Secrets and its `external-secrets.io/v1` CRDs are installed.
- The shared Kafka security reconciler is running and watches
  `secret/kafka-scram-user-*` declarations.
- The shared Redis password exists at `secret/redis#password`.
- The cluster provides the `longhorn` StorageClass used explicitly by the
  staging PVC.

## Reconciliation flow

1. `09-external-postgresql-bootstrap-script.yaml` and
   `10-vault-database-bootstrap.yaml` preserve or create the external database,
   roles, and durable Vault values. An existing database is never rebuilt.
2. `15-runtime-secrets.yaml` materializes only the credentials required by
   research workloads.
3. `30-database-migrate.yaml` applies each numbered SQL migration from
   `25-database-schema.yaml`, records its SHA-256 checksum, and refuses to run
   if an already-applied migration has changed.
4. The central Kafka reconciler creates the SCRAM identity and ACLs.
5. `35-kafka-topics.yaml` waits for that identity, then reconciles topics,
   partitions, replication, retention, and minimum ISR.

## Storage strategy

Small source responses may be stored inline in PostgreSQL. Large or binary
artifacts use `object_uri` plus a SHA-256 digest. The included PVC is staging
and replay space, not the long-term archive. R2 and GCS profiles are registered
but disabled until provider-owned buckets and Vault credentials exist.

No provider credential placeholders are committed to Git. Connector records
store only Vault credential references.

Public API tasks can call REST or GraphQL endpoints with response mapping,
bounded pagination, and optional authentication. Authenticated tasks reference
a flat Vault path named `secret/research-api-<name>` or
`secret/research-source-<name>`. Each such secret must
contain exactly one key named `value`; task records and Kubernetes manifests
never contain the credential itself. The user creates and retains these Vault
secrets before the task is run.

## Processing and retrieval

The platform also stores versioned investigation recipes and bounded parent/child
investigations. A recipe expands an entity, finding, observation, artifact, or
topic into traceable collection tasks while preserving the originating target,
depth limit, budget, steps, and collection lineage. The initial recipes cover a
generic public landscape and an application-product landscape.

Long-running research programs provide the always-on layer. Each program owns
its source configuration, interval tasks, crawl limits, seed terms and URLs,
and a durable discovery frontier. Frontier entries retain depth, parent URL,
attempt state, lease, revisit time, and the program/source that discovered them,
so collection can stop and resume without losing its place.

Tunable collection and processing policies can be evaluated by the external
`research-policy` Drools container. Workers execute the returned action plans
and persist both Drools and deterministic fallback results in the generic
`research.decisions` audit table. Decision rows are workspace-isolated, and the
research namespace has explicit egress to the KIE auth proxy in `drools`.

Each collection specification has a normalized schedule, concurrency and
jitter controls, source-terms review metadata, and an original-content policy.
Collected artifacts pass through versioned processing pipelines. A pipeline
can combine deterministic programs, local AI models, or remote services while
recording implementation hashes, prompt hashes, model references, inputs,
outputs, confidence, timing, and failures.

Extracted concepts are stored as generic entities. `entity_mentions` records
the concept's role, count, relevance, sentiment, context, and source artifact;
`entity_relationships` records evidence-backed links between concepts. Rolling
metric windows preserve popularity, source diversity, complaints, feature
requests, strengths, engagement, and trend velocity instead of overwriting a
single lifetime count.

Question answering records the question, hybrid keyword/vector/graph retrieval
run, ranked inputs, generated answer version, and evidence citations. The
enabled starter vector profile performs exact cosine search over PostgreSQL
`real[]` values. It is correct and portable for an initial corpus, but it is
not an approximate index: move to a PostgreSQL pgvector index or an
external vector profile before candidate scans become large. That backend
change does not alter the evidence or question model.

See [data-processing.md](docs/data-processing.md) for the end-to-end data flow
and extension points.

## Workspace isolation

Row-level security is enabled for workspace-owned data and its dependent
records. Every API or worker transaction using `research_app`,
`research_ingest`, or `research_readonly` must establish its workspace before
reading or writing scoped data:

```sql
BEGIN;
SET LOCAL research.workspace_id = 'workspace-uuid';
-- scoped work
COMMIT;
```

Without that transaction setting, scoped queries return no rows. The owner
identity is reserved for migrations and administration and must not be used by
application services.

The application role may call
`research.list_principal_workspaces(principal_subject_id)` to discover only the
active workspaces attached to the authenticated principal. The function is
security-definer and is not granted to ingestion, read-only, or public roles;
all subsequent access still requires the selected workspace transaction scope.

## Validation

```sh
./scripts/validate.sh
kubectl apply --dry-run=client -f manifests/
```

The first command performs offline YAML, embedded shell, ordered-migration,
source-catalog, SQL-contract, event-topic, ACL, and cross-manifest checks. The
Kubernetes dry-run additionally validates against the CRDs installed in the
current cluster.

## Initial source coverage

The catalog includes Apple App Store, Google Play, Reddit, Hacker News,
YouTube, Product Hunt, GitHub issues/discussions, Stack Overflow, G2,
Capterra, Trustpilot, public forums, RSS/Atom, public web pages/APIs, files,
and manual research notes. Finance/news-oriented connector types are reserved
but disabled so they can become a later domain pack without a schema rewrite.

## License

Original work in this repository is licensed under the
[GNU Affero General Public License, version 3 only](LICENSE) (`AGPL-3.0-only`).
Third-party materials and files with separate license notices retain their own terms.
