use async_trait::async_trait;
use serde::{Deserialize, Serialize};

use crate::envelope::ENVELOPE_VERSION;
use crate::key_provider::StorageKeyProvider;

/// Written only when a store is encrypted; its presence means the store is
/// encrypted. `init_kid` records the key the store was initialized with.
/// Active-key rotation is unaffected: new writes stamp the active key id. But
/// `init_kid` must stay resolvable by the key provider or the server refuses to
/// start (see `apply_startup_guard`). The initial key therefore cannot be fully
/// retired from the provider even after every record has been re-encrypted to a
/// newer key; retiring it requires rewriting this marker.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct EncryptionMarker {
    pub scheme_version: u8,
    pub init_kid: String,
}

impl EncryptionMarker {
    pub fn new(init_kid: String) -> Self {
        Self {
            scheme_version: ENVELOPE_VERSION,
            init_kid,
        }
    }
}

/// Backend-specific persistence of the store-level encryption marker and the
/// emptiness probe the startup guard needs.
#[async_trait]
pub trait MarkerStore: Send + Sync {
    async fn read_encryption_marker(&self) -> Result<Option<EncryptionMarker>, String>;
    async fn write_encryption_marker(&self, marker: &EncryptionMarker) -> Result<(), String>;
    /// `true` when the store holds any encrypted-payload record (or a plaintext
    /// one written before encryption was enabled). The
    /// marker itself is never counted.
    async fn has_payload_records(&self) -> Result<bool, String>;
}

/// Enforce the consistent-state guard before any write. `provider` is `Some` in
/// encrypted mode and `None` in plaintext mode.
pub async fn apply_startup_guard(
    store: &dyn MarkerStore,
    provider: Option<&dyn StorageKeyProvider>,
) -> Result<(), String> {
    let marker = store.read_encryption_marker().await?;
    match (provider, marker) {
        (Some(provider), Some(marker)) => {
            if marker.scheme_version != ENVELOPE_VERSION {
                return Err(format!(
                    "storage encryption marker scheme version {} is not supported by this build (supports {ENVELOPE_VERSION})",
                    marker.scheme_version
                ));
            }
            provider.key(&marker.init_kid).map(|_| ()).map_err(|_| {
                format!(
                    "storage encryption key '{}' recorded in the store marker is not available",
                    marker.init_kid
                )
            })
        }
        (Some(provider), None) => {
            if store.has_payload_records().await? {
                return Err(
                    "refusing to enable storage encryption on a store that already holds \
                     plaintext records; an explicit re-encryption migration is required"
                        .to_string(),
                );
            }
            store
                .write_encryption_marker(&EncryptionMarker::new(
                    provider.active_key_id().to_string(),
                ))
                .await
        }
        (None, Some(_)) => Err(
            "storage is marked encrypted but no storage encryption key is configured".to_string(),
        ),
        (None, None) => Ok(()),
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Mutex;

    use base64::Engine as _;
    use base64::engine::general_purpose::STANDARD as BASE64;

    use super::*;
    use crate::key_provider::InMemoryKeyProvider;

    #[derive(Default)]
    struct MemoryStore {
        marker: Mutex<Option<EncryptionMarker>>,
        has_records: bool,
    }

    #[async_trait]
    impl MarkerStore for MemoryStore {
        async fn read_encryption_marker(&self) -> Result<Option<EncryptionMarker>, String> {
            Ok(self.marker.lock().unwrap().clone())
        }
        async fn write_encryption_marker(&self, marker: &EncryptionMarker) -> Result<(), String> {
            *self.marker.lock().unwrap() = Some(marker.clone());
            Ok(())
        }
        async fn has_payload_records(&self) -> Result<bool, String> {
            Ok(self.has_records)
        }
    }

    fn provider(kid: &str) -> InMemoryKeyProvider {
        InMemoryKeyProvider::from_dev_key(&BASE64.encode([1u8; 32]), kid).unwrap()
    }

    #[tokio::test]
    async fn first_encrypted_start_on_an_empty_store_writes_the_marker() {
        let store = MemoryStore::default();
        apply_startup_guard(&store, Some(&provider("k1")))
            .await
            .unwrap();
        assert_eq!(
            store.marker.lock().unwrap().clone(),
            Some(EncryptionMarker::new("k1".into()))
        );
    }

    #[tokio::test]
    async fn enabling_encryption_over_plaintext_records_is_refused() {
        let store = MemoryStore {
            has_records: true,
            ..Default::default()
        };
        let err = apply_startup_guard(&store, Some(&provider("k1")))
            .await
            .unwrap_err();
        assert!(err.contains("already holds plaintext records"), "{err}");
        assert!(store.marker.lock().unwrap().is_none());
    }

    #[tokio::test]
    async fn an_encrypted_store_without_a_key_is_refused() {
        let store = MemoryStore::default();
        *store.marker.lock().unwrap() = Some(EncryptionMarker::new("k1".into()));
        let err = apply_startup_guard(&store, None).await.unwrap_err();
        assert!(err.contains("no storage encryption key"), "{err}");
    }

    #[tokio::test]
    async fn the_initial_key_must_still_be_available() {
        let store = MemoryStore::default();
        *store.marker.lock().unwrap() = Some(EncryptionMarker::new("k1".into()));
        let err = apply_startup_guard(&store, Some(&provider("k2")))
            .await
            .unwrap_err();
        assert!(
            err.contains("'k1'") && err.contains("not available"),
            "{err}"
        );
        apply_startup_guard(&store, Some(&provider("k1")))
            .await
            .unwrap();
    }

    #[tokio::test]
    async fn an_unknown_scheme_version_is_refused() {
        let store = MemoryStore::default();
        *store.marker.lock().unwrap() = Some(EncryptionMarker {
            scheme_version: ENVELOPE_VERSION + 1,
            init_kid: "k1".into(),
        });
        let err = apply_startup_guard(&store, Some(&provider("k1")))
            .await
            .unwrap_err();
        assert!(err.contains("scheme version"), "{err}");
    }

    #[tokio::test]
    async fn plaintext_mode_on_a_plaintext_store_is_allowed() {
        let store = MemoryStore {
            has_records: true,
            ..Default::default()
        };
        apply_startup_guard(&store, None).await.unwrap();
        assert!(store.marker.lock().unwrap().is_none());
    }
}
