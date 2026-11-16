# Provenance of code copied from Guardian

Code copied from [Guardian](https://github.com/OpenZeppelin/guardian) stays under
Guardian's license, AGPL-3.0 (`LICENSE`, copied from Guardian at `c8621dc5`).
Each row records where a file came from and how it changed, so that security
fixes in Guardian can be checked against this copy.

| File here | Guardian source | Guardian commit | Change |
|---|---|---|---|
| `LICENSE` | `LICENSE` | `c8621dc5` | none |
| `crates/secret/src/{ct,digest,wrappers}.rs` | `crates/server/src/secret/{ct,digest,wrappers}.rs` | `c8621dc5` | `pub(crate)` made `pub`; `is_empty` added to `SecretBytes` and `SecretString`. Taken from guardian-coordinator `crates/network-api/src/secret/` |
| `crates/secret/src/lib.rs` | `crates/server/src/secret/mod.rs` | `c8621dc5` | re-exports made `pub`; doc wording |
| `crates/secret/src/tests.rs` | `crates/server/src/secret/tests.rs` | `c8621dc5` | DTO assertions left out (they name product types) |
| `crates/pg-tls/src/lib.rs` | `crates/server/src/storage/postgres.rs` (`TlsPlan`, `parse_tls_plan`, `rebuild_url`, `normalized_sync_url`, `sanitized_async_url`, `load_root_store`, `ChainOnlyVerifier`, `build_tls_client_config`) | `ef350b2d` | renamed to `libpq_url`, `async_url`, `client_config`; also refuses `sslcert`, `sslkey`, `sslcrl`, `sslnegotiation`, `hostaddr`, `host`/`port` parameters, hostless URLs and `PG*` variables that only libpq reads; `require` without a CA still accepts any certificate but checks handshake signatures; error messages name "the database URL" instead of an env var. Taken from guardian-coordinator `crates/core/src/storage/tls.rs`; the diesel connector stays in each product |
| `crates/storage-encryption/src/{envelope,cipher,key_provider,marker}.rs`, `lib.rs` | `crates/server/src/storage/encryption/{envelope,cipher,key_provider,marker,mod}.rs` | `33226e66` | made `pub`; the cipher takes AAD as `&[u8]` instead of Guardian's `RecordAad` enum (which stays in Guardian, so the bytes and the envelope format are unchanged); `GUARDIAN_STORAGE_ENCRYPTION_*` env names and `DEFAULT_KID` left out; `decorator.rs` left out (wraps Guardian's storage backend); doc wording; startup-guard tests added |
| `crates/aws-secrets/src/lib.rs` | `crates/server/src/builder/storage.rs` (`fetch_secret_document`) | `75435797` | a reusable client with connect and operation timeouts and typed errors; rustls with ring instead of the SDK default client; empty and binary secrets refused |
| `crates/storage-encryption/src/source.rs` | `crates/server/src/builder/storage.rs` (`StorageKeySource`) | `75435797` | env names left to the product (`KeySettings`); a key id without a direct key and a Secrets Manager source in a build without the `aws` feature are errors |
| `crates/logging/src/lib.rs` | `crates/server/src/builder/logging.rs` (`LogFormat`, `json_layer`) | `75435797` | JSON layer shape kept (flattened event, current span, span list); `compact` dropped and an unknown format is an error instead of a fallback to text; span-close lines optional; the silenced-target filter comes from guardian-coordinator (`crates/server/src/lib.rs`), extended with the AWS SDK crates |
| `observability/local/*` | `docs/guides/observability/{docker-compose.yml,prometheus/prometheus.yml,grafana/provisioning/*}` | `75435797` | no server service; scrape target, path, token and dashboards directory come from the environment (the Prometheus config is written at start); same datasource uid scheme (`guardian-prometheus`) |
| `terraform/modules/postgres` (`max_connections`) | none | n/a | RDS's default formula, set explicitly so products can check their connection budget |
| `terraform/` | `infra/*.tf`, `scripts/aws-deploy.sh` | `75435797` | rewritten as modules; remote S3 state with native locking, per-environment OIDC roles, Terraform-owned deploys, production-safe defaults; see `terraform/README.md` |
