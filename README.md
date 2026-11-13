# guardian-commons

Security-critical Rust crates shared by the Guardian projects. See `AGENTS.md`
for what may be added here.

| Crate | Purpose |
|---|---|
| `guardian-secret` | Secret wrappers (`FixedKey`, `SecretBytes`, `SecretString`, `CredentialUrl`): redacted `Debug`, no `Display` or serde, zeroed on drop, constant-time equality; plus `ct_eq` and `session_digest` |
| `guardian-pg-tls` | Postgres TLS policy: `sslmode` parsing that refuses plaintext fallback and path-specific settings, URL rewriting for the libpq and tokio-postgres paths, rustls client config. No diesel types; each product keeps its own connector |
| `guardian-storage-encryption` | AES-256-GCM envelope encryption of JSON payloads bound to record identity through AAD bytes the caller builds; key provider with rotation (dev key, key document, owner-only key file); store-level encryption marker and startup guard. Fetching keys from AWS and wrapping a storage backend stay in each product |

Qualification: `packages/qualification` (`@openzeppelin/guardian-qualification`)
and `qualification/stack/lib` hold the shared qualification mechanism; see
[`qualification/README.md`](qualification/README.md).

## Using a crate

```toml
guardian-secret = { git = "https://github.com/OpenZeppelin/guardian-commons", tag = "secret-v0.1.0" }
```

To work on this repo and a consumer at once, add an uncommitted override to the
consumer's `Cargo.toml`:

```toml
[patch."https://github.com/OpenZeppelin/guardian-commons"]
guardian-secret = { path = "../guardian-commons/crates/secret" }
```

The repo is private, so a consumer's CI and image builds need read access
(see the consumer's workflow for how the token is passed).
