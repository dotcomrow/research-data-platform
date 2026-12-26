#!/usr/bin/env ruby
# frozen_string_literal: true

require "open3"
require "pathname"
require "tempfile"
require "yaml"

root = Pathname.new(__dir__).join("..").expand_path
manifest_dir = root.join("manifests")
files = manifest_dir.children.select { |path| path.file? && %w[.yaml .yml].include?(path.extname) }.sort
abort "No Kubernetes manifests found" if files.empty?

identities = {}
documents = []

files.each do |file|
  parsed = YAML.load_stream(file.read)
  abort "#{file}: contains no YAML documents" if parsed.empty?

  parsed.each_with_index do |document, index|
    next if document.nil?
    abort "#{file}:#{index + 1}: document must be a mapping" unless document.is_a?(Hash)

    api_version = document["apiVersion"]
    kind = document["kind"]
    metadata = document["metadata"]
    name = metadata.is_a?(Hash) ? metadata["name"] : nil
    abort "#{file}:#{index + 1}: apiVersion, kind, and metadata.name are required" if [api_version, kind, name].any? { |value| value.to_s.empty? }

    namespace = metadata["namespace"] || "_cluster"
    identity = [api_version, kind, namespace, name]
    if identities.key?(identity)
      abort "Duplicate object #{identity.join('/')} in #{identities.fetch(identity)} and #{file}:#{index + 1}"
    end
    identities[identity] = "#{file}:#{index + 1}"

    wave = metadata.dig("annotations", "argocd.argoproj.io/sync-wave")
    abort "#{file}:#{index + 1}: invalid Argo sync wave #{wave.inspect}" if wave && wave.to_s !~ /\A-?\d+\z/

    documents << [file, index + 1, document]
  end
end

placeholders = ["REPLACE_WITH", "CHANGEME", "<path:"]
files.each do |file|
  placeholders.each do |placeholder|
    abort "#{file}: contains forbidden credential placeholder #{placeholder.inspect}" if file.read.include?(placeholder)
  end
end

documents.each do |file, index, document|
  next unless document["kind"] == "Job"

  containers = document.dig("spec", "template", "spec", "containers") || []
  containers.each do |container|
    command = Array(container["command"]).join(" ")
    scripts = Array(container["args"]).select { |arg| arg.is_a?(String) && arg.include?("\n") }
    next if scripts.empty?

    shell = command.include?("bash") ? "bash" : "sh"
    scripts.each do |script|
      Tempfile.create(["research-manifest-script", ".sh"]) do |tmp|
        tmp.write(script)
        tmp.flush
        stdout, stderr, status = Open3.capture3(shell, "-n", tmp.path)
        next if status.success?

        warn stdout unless stdout.empty?
        warn stderr unless stderr.empty?
        abort "#{file}:#{index}: embedded #{shell} script failed syntax validation"
      end
    end
  end
end

schema_manifest = documents.find do |_file, _index, document|
  document["kind"] == "ConfigMap" && document.dig("metadata", "name") == "research-database-schema"
end
abort "research-database-schema ConfigMap is missing" unless schema_manifest

schema_data = schema_manifest.last.fetch("data")
migrations = schema_data.select { |name, _body| name.match?(/\A\d{3}-.*\.sql\z/) }.sort.to_h
expected_migrations = %w[
  001-core.sql
  002-processing-pipelines.sql
  003-concept-graph.sql
  004-concept-metrics.sql
  005-retrieval-and-questions.sql
  006-workspace-isolation.sql
  007-workspace-discovery.sql
  008-application-processing-read.sql
  009-investigation-orchestration.sql
  010-continuous-research-programs.sql
  011-research-policy-audit.sql
  012-collection-scheduler-privileges.sql
  013-user-attribution-and-ai-history.sql
  014-postgresql-provider-normalization.sql
  015-project-policy-rules.sql
  016-flexible-public-api.sql
  017-flexible-media-and-ai-extraction.sql
  018-storage-governance.sql
  019-workspace-membership-check.sql
  020-result-actions.sql
  021-result-actions-channels.sql
  022-api-workflows.sql
  023-graphql-workflows.sql
  024-graphql-workflow-integrations.sql
  025-finding-workflows.sql
  026-dataset-workflows.sql
  027-dataset-ai-runs.sql
]
abort "Expected migrations #{expected_migrations.join(', ')}, found #{migrations.keys.join(', ')}" unless migrations.keys.sort == expected_migrations

sql = migrations.values.join("\n")
required_sql = [
  "CREATE TABLE IF NOT EXISTS research.schema_migrations",
  "CREATE TABLE IF NOT EXISTS research.workspaces",
  "CREATE TABLE IF NOT EXISTS research.projects",
  "CREATE TABLE IF NOT EXISTS research.workspace_principals",
  "CREATE TABLE IF NOT EXISTS research.source_connections",
  "CREATE TABLE IF NOT EXISTS research.collection_runs",
  "CREATE TABLE IF NOT EXISTS research.artifacts",
  "CREATE TABLE IF NOT EXISTS research.evidence_items",
  "CREATE TABLE IF NOT EXISTS research.observations",
  "CREATE TABLE IF NOT EXISTS research.embeddings",
  "CREATE TABLE IF NOT EXISTS research.signals",
  "CREATE TABLE IF NOT EXISTS research.findings",
  "CREATE TABLE IF NOT EXISTS research.software_products",
  "CREATE TABLE IF NOT EXISTS research.outbox_events",
  "CREATE TABLE IF NOT EXISTS research.processor_definitions",
  "CREATE TABLE IF NOT EXISTS research.processing_pipelines",
  "CREATE TABLE IF NOT EXISTS research.entity_mentions",
  "CREATE TABLE IF NOT EXISTS research.entity_relationships",
  "CREATE TABLE IF NOT EXISTS research.entity_metric_windows",
  "CREATE TABLE IF NOT EXISTS research.research_questions",
  "CREATE TABLE IF NOT EXISTS research.retrieval_results",
  "CREATE TABLE IF NOT EXISTS research.investigation_recipes",
  "CREATE TABLE IF NOT EXISTS research.investigations",
  "CREATE TABLE IF NOT EXISTS research.investigation_steps",
  "CREATE TABLE IF NOT EXISTS research.research_programs",
  "CREATE TABLE IF NOT EXISTS research.discovery_frontier",
  "CREATE TABLE IF NOT EXISTS research.project_policy_rules",
  "CREATE TABLE IF NOT EXISTS research.project_policy_rule_versions",
  "CREATE TABLE IF NOT EXISTS research.workspace_storage_limits",
  "entitlement_role text",
  "quota_bytes bigint NOT NULL DEFAULT 0 CHECK (quota_bytes >= 0)",
  "CREATE TABLE IF NOT EXISTS research.storage_cleanup_rules",
  "research.workspace_storage_usage",
  "ALTER TABLE research.decisions ENABLE ROW LEVEL SECURITY",
  "research.cosine_similarity",
  "research.current_workspace_id",
  "research.list_ingestion_workspaces",
  "research.list_principal_workspaces",
  "ENABLE ROW LEVEL SECURITY",
  "enforce_artifact_immutability",
  "app-opportunity",
  "2026-11-10.1",
  "2026-11-14.1",
  "2026-11-14.2",
  "2026-11-14.3",
  "2026-11-14.4",
  "2026-11-15.1",
  "2026-11-15.2",
  "2026-11-27.1",
  "2026-12-06.1",
  "GRANT UPDATE (next_run_at) ON research.collection_specs TO research_ingest",
  "TO research_app, research_readonly"
]
missing_sql = required_sql.reject { |fragment| sql.include?(fragment) }
abort "Database schema is missing required contracts: #{missing_sql.join(', ')}" unless missing_sql.empty?

migration_job = documents.find do |_file, _index, document|
  document["kind"] == "Job" && document.dig("metadata", "name") == "research-database-migrate"
end
abort "research-database-migrate Job is missing" unless migration_job
migration_script = Array(migration_job.last.dig("spec", "template", "spec", "containers", 0, "args")).join("\n")
%w[schema_migrations checksum_sha256 sha256sum].each do |fragment|
  abort "Migration runner is missing #{fragment}" unless migration_script.include?(fragment)
end

source_catalog_manifest = documents.find do |_file, _index, document|
  document["kind"] == "ConfigMap" && document.dig("metadata", "name") == "research-source-catalog"
end
abort "research-source-catalog ConfigMap is missing" unless source_catalog_manifest
source_catalog = YAML.safe_load(source_catalog_manifest.last.dig("data", "catalog.yaml"), aliases: false)
catalog_source_keys = source_catalog.fetch("sources").map { |source| source.fetch("key") }.sort
source_type_inserts = sql.scan(/INSERT INTO research\.source_types\b.*?;/m)
abort "Could not locate source_types migrations" if source_type_inserts.empty?
database_source_keys = source_type_inserts.flat_map { |statement| statement.scan(/^\s*\('([^']+)'/).flatten }.uniq.sort
abort "Source catalog and final migrated database differ" unless catalog_source_keys == database_source_keys

event_manifest = documents.find do |_file, _index, document|
  document["kind"] == "ConfigMap" && document.dig("metadata", "name") == "research-event-contracts"
end
abort "research-event-contracts ConfigMap is missing" unless event_manifest

event_schema = event_manifest.last.dig("data", "envelope.schema.json").to_s
%w[workspace_id project_id domain_pack_key domain_pack_version correlation_id causation_id idempotency_key schema_version].each do |field|
  abort "Event envelope is missing #{field}" unless event_schema.include?(%Q{"#{field}"})
end

event_topics = YAML.safe_load(event_manifest.last.dig("data", "topics.yaml"), aliases: false).fetch("topics").keys.sort
kafka_manifest = documents.find do |_file, _index, document|
  document["kind"] == "ConfigMap" && document.dig("metadata", "name") == "research-kafka-topics"
end
abort "research-kafka-topics ConfigMap is missing" unless kafka_manifest
kafka_topics = kafka_manifest.last.dig("data", "topics.tsv").lines.each_with_object([]) do |line, topics|
  topics << line.split("\t", 2).first unless line.strip.empty?
end.sort
abort "Event-contract topics and Kafka topic declarations differ" unless event_topics == kafka_topics

kafka_job = documents.find do |_file, _index, document|
  document["kind"] == "Job" && document.dig("metadata", "name") == "research-kafka-topic-setup"
end
abort "research-kafka-topic-setup Job is missing" unless kafka_job
kafka_script = Array(kafka_job.last.dig("spec", "template", "spec", "containers", 0, "args")).join("\n")
%w[kafka_cli_retry TopicExistsException].each do |fragment|
  abort "Kafka topic reconciler is missing #{fragment}" unless kafka_script.include?(fragment)
end

vault_manifests = files.select do |file|
  ["09-external-postgresql-bootstrap-script.yaml", "10-vault-database-bootstrap.yaml"].include?(file.basename.to_s)
end.map(&:read).join("\n")
missing_acl_topics = event_topics.reject { |topic| vault_manifests.include?(topic) }
abort "Kafka ACL declaration is missing topics: #{missing_acl_topics.join(', ')}" unless missing_acl_topics.empty?

puts "Validated #{documents.length} Kubernetes objects across #{files.length} manifest files."
puts "Validated #{migrations.length} ordered migrations and #{event_topics.length} Kafka topic contracts."
puts "Embedded Job scripts, GitOps identities, source catalog, schema contracts, and event envelope are consistent."


