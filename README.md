# guardian-commons

Security-critical Rust crates shared by the Guardian projects. See `AGENTS.md`
for what may be added here.

| Crate | Purpose |
|---|---|
| `guardian-secret` | Secret wrappers (`FixedKey`, `SecretBytes`, `SecretString`, `CredentialUrl`): redacted `Debug`, no `Display` or serde, zeroed on drop, constant-time equality; plus `ct_eq` and `session_digest` |
| `guardian-pg-tls` | Postgres TLS policy: `sslmode` parsing that refuses plaintext fallback and path-specific settings, URL rewriting for the libpq and tokio-postgres paths, rustls client config. No diesel types; each product keeps its own connector |
| `guardian-storage-encryption` | AES-256-GCM envelope encryption of JSON payloads bound to record identity through AAD bytes the caller builds; key provider with rotation (dev key, key document, owner-only key file, or AWS Secrets Manager with the `aws` feature); `KeySource` selection that refuses two sources or a stray key id; store-level encryption marker and startup guard. Wrapping a storage backend stays in each product |
| `guardian-aws-secrets` | Reads a Secrets Manager secret into a `SecretString`, with bounded timeouts and errors that never carry the value. Uses rustls with ring only: the SDK's default client adds aws-lc-rs, and two rustls providers make `ClientConfig::builder()` panic |
| `guardian-logging` | Log output for servers: `GUARDIAN_LOG_FORMAT` `text` or `json` (strict), colour codes only on a terminal, HTTP-client and AWS SDK internals never logged whatever `RUST_LOG` says, and an invalid `RUST_LOG` as an error |

Terraform: `terraform/` holds the AWS modules (state backend, network, Postgres,
ECS service, alerting, GitHub deploy roles) and the `bin/tf` wrapper; see
[`terraform/README.md`](terraform/README.md).

Qualification: `packages/qualification` (`@openzeppelin/guardian-qualification`)
and `qualification/stack/lib` hold the shared qualification mechanism; see
[`qualification/README.md`](qualification/README.md).

Local observability: `observability/local` runs Prometheus and Grafana for a
server's metrics endpoint, with the product's dashboards; see its README.

## Using a crate

```toml
guardian-secret = { git = "https://github.com/OpenZeppelin/guardian-commons", rev = "<commit sha>" }
```

Crates are not published to crates.io; pin a commit. Releases will be tags
`<crate>-vX.Y.Z` (for example `secret-v0.1.0`); none is cut yet.

To work on this repo and a consumer at once, add an uncommitted override to the
consumer's `Cargo.toml`:

```toml
[patch."https://github.com/OpenZeppelin/guardian-commons"]
guardian-secret = { path = "../guardian-commons/crates/secret" }
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for the checks a change needs and
[SECURITY.md](SECURITY.md) for reporting a vulnerability.
