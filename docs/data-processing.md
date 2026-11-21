# Research processing model

## End-to-end flow

1. A source connection identifies the connector type, authorization reference,
   rate limits, and collection policy.
2. A collection specification combines that connection with a query, a
   normalized schedule, cursor rules, concurrency, source-terms review, and an
   original-content policy.
3. A collection run creates immutable artifacts. Small text or JSON can remain
   inline; large or binary content uses an object URI and SHA-256 digest.
4. A versioned pipeline runs deterministic parsers and/or AI processors. Every
   step records the exact implementation, prompt, model, input hash, output
   hash, timing, confidence, and error state.
5. Analyses create evidence excerpts, concepts, concept mentions, generic
   relationships, observations, and embeddings. Each record retains a path to
   the artifact and processing run that produced it.
6. Metric workers aggregate time-windowed concept, relationship, and source
   metrics. Scoring models convert those metrics into domain-specific findings.
7. A question starts a keyword, exact-vector, graph, or hybrid retrieval run.
   Ranked results feed a versioned answer whose citations point to evidence.

## Processor versioning

`processor_definitions` describes a reusable job such as extraction,
summarization, classification, concept resolution, embedding, or scoring.
`processor_versions` pins a program image/hash, local model, prompt hash,
output schema, and configuration. `processing_pipelines` and `pipeline_steps`
compose those versions for a workspace or project.

Changing a prompt, model, parser, or output contract requires a new processor
version. Existing runs remain reproducible and can be compared with the new
version before promotion.

## Source content policy

The platform can retain normalized original content, retain only excerpts and
hash/provenance, or archive large originals in an enabled durable object-store
profile. The collector must enforce the source's terms, robots policy, deletion
requirements, and rate limits. Database records contain credential references,
never provider secrets.

R2 and GCS are registered but disabled. The Kubernetes PVC is staging and
replay space, not a durable archive. Enabling either durable profile requires a
provider-owned bucket, lifecycle policy, backup decision, and Vault credential.

## Vector scaling

The legacy-named `yugabyte-real-array-exact` profile is enabled for the initial
corpus. Its identifier is retained for compatibility after the PostgreSQL
migration; the implementation uses portable PostgreSQL `real[]` values. It
requires no provider-specific extension and gives deterministic cosine results.
It scans candidates, so workers should use project/model filters and enforce a
candidate ceiling. Before the corpus outgrows that boundary, enable one of:

- a PostgreSQL pgvector profile after its extension and index lifecycle are
  approved and tested, including upgrade/index-rebuild requirements; or
- `external-vector-service` after selecting an owner, service, credentials,
  backup policy, and consistency contract.

The canonical embedding metadata and content hashes stay in PostgreSQL in either
case, so the index can be rebuilt from durable evidence.

## Runtime isolation

Every runtime transaction must set the workspace scope before accessing data:

```sql
BEGIN;
SET LOCAL research.workspace_id = 'workspace-uuid';
-- read or write scoped records
COMMIT;
```

Connection pools must set this per transaction, not per connection. They must
also reset or discard failed transactions before returning a connection to the
pool. A missing scope is fail-closed and returns no workspace-owned rows.
