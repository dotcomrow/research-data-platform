# Research data architecture

## Generic intelligence vocabulary

The durable model uses these domain-neutral concepts:

`workspace -> project -> source connection -> collection specification ->
collection run -> artifact -> processing run -> evidence/concept mention ->
relationship/observation -> metric/cluster/signal -> finding -> decision ->
evaluation`

A domain pack contributes source types, entity types, observation types,
extractors, scoring models, and presentation labels. The initial
`app-opportunity` pack adds software products, marketplace listings, feedback,
and competitor relationships without changing the generic core.

## Data classes

- **Configuration:** projects, connectors, queries, collection specifications,
  normalized schedules, versioned processing pipelines, domain-pack settings,
  scoring models, watchlists, and alert rules.
- **Immutable evidence:** captured artifacts, canonical URLs, source IDs,
  hashes, timestamps, excerpts, and provenance.
- **Derived intelligence:** entities, observations, clusters, features,
  relationships, rolling metrics, signals, findings, and scores. Every derived
  record retains an evidence path and processor/model provenance.
- **Operational state:** collection runs, cursors, outbox events, failures, and
  idempotency keys.
- **Decision history:** decisions, reports, action plans, and evaluations.

## Required event envelope

Every Kafka event carries:

- `event_id`, `event_type`, `schema_version`, and `occurred_at`
- `workspace_id` and `project_id` when scoped
- `domain_pack_key` and `domain_pack_version`
- `correlation_id`, `causation_id`, and `idempotency_key`
- `producer` and a typed `payload`

Kafka transports events; it is not the system of record. The external Oracle
PostgreSQL database is the canonical metadata and intelligence store. Object storage holds large original
artifacts. Redis holds reconstructible cache, leases, and rate-limit state.

## Data-source rules

- Preserve the original source URL/identifier and capture time.
- Store collection policy, query, and connector version with every run.
- Deduplicate by source identity and content digest without discarding
  source-specific provenance.
- Treat provider terms, rate limits, robots rules, and deletion requirements
  as connector configuration—not collector implementation details.
- Never place API tokens in connector JSON, database records, Kafka messages,
  logs, reports, or the browser. Store only a Vault reference.
- Keep raw evidence immutable; corrections create a new artifact or derived
  record version.

## Concept popularity and backlinks

Concepts are generic entities, not a separate keyword-only store. A mention
connects an entity to the immutable artifact and optional evidence excerpt that
supports it. It also records its semantic role, count, sentiment, context,
confidence, and extraction run. This makes a concept such as "offline sync"
usable as a feature request in app research, a topic in news research, or a
market theme without changing the storage model.

Counts are materialized into time-windowed metrics. The same concept can have
daily, weekly, and monthly values for mention volume, independent source count,
complaints, requested features, sentiment, engagement, and velocity. Generic
entity relationships and relationship-evidence rows provide the graph needed
to connect products, problems, features, organizations, people, and topics.

## Retrieval boundary

PostgreSQL stores canonical metadata, evidence, derived concepts, and the
provider-neutral embedding records. The initial search function computes exact
cosine similarity over `real[]` values. Exact search is intentionally bounded
to the early corpus; the `vector_search_profiles` table makes the later choice
of PostgreSQL pgvector or an external vector service explicit rather than
embedding provider assumptions throughout the schema.

Each question creates a retrieval run containing query terms, optional query
embedding, method, filters, ranked results, and component scores. Answers are
versioned and cite concrete evidence rows, so a generated response can always
be drilled back to its source.

## Tenant boundary

Workspace-owned tables and their dependent join tables use row-level security.
Runtime services set `research.workspace_id` locally inside every transaction.
Security-invoker views preserve the same boundary. Global catalogs and domain
definitions remain readable across workspaces; runtime roles cannot mutate the
global processor catalog.

## Future trading boundary

Market data, filings, and news can reuse the research model. Brokerage orders,
positions, approvals, exposure, reconciliation, and kill switches must remain
in a separate trading-risk and execution service.

