//! Where the key material comes from. A product reads its own settings (env
//! names stay in the product) and hands them to [`KeySource::select`], which
//! enforces the rules every product shares:
//!
//! - at most one source; two configured sources is an error, never a choice;
//! - a key id belongs to a direct key only; set without one, it is an error
//!   instead of being silently ignored;
//! - a Secrets Manager source in a build without the `aws` feature is an error
//!   at startup, never a fall back to running unencrypted.
//!
//! Empty or whitespace-only settings count as unset.

use std::path::PathBuf;

use guardian_secret::SecretString;

use crate::{InMemoryKeyProvider, KeyProviderError};

/// The settings a product read, before selection. Every field is optional.
#[derive(Default)]
pub struct KeySettings {
    /// A base64 32-byte key (development and tests).
    pub key: Option<SecretString>,
    /// The id stamped on envelopes sealed with `key`.
    pub key_id: Option<String>,
    /// Path of an owner-only file holding the `{active, keys}` document.
    pub key_file: Option<String>,
    /// Secrets Manager id or ARN of a secret holding the `{active, keys}` document.
    pub secret_id: Option<String>,
}

/// The one configured source of key material.
pub enum KeySource {
    Direct { key: SecretString, key_id: String },
    DocumentFile(PathBuf),
    SecretsManager(String),
}

impl std::fmt::Debug for KeySource {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            KeySource::Direct { key_id, .. } => write!(f, "Direct {{ key_id: {key_id:?} }}"),
            KeySource::DocumentFile(path) => write!(f, "DocumentFile({path:?})"),
            KeySource::SecretsManager(id) => write!(f, "SecretsManager({id:?})"),
        }
    }
}

impl KeySource {
    /// Picks the configured source; `Ok(None)` when none is, which means
    /// storage encryption is off.
    pub fn select(
        settings: KeySettings,
        default_key_id: &str,
    ) -> Result<Option<Self>, KeyProviderError> {
        let key = settings
            .key
            .filter(|key| !key.expose_secret().trim().is_empty());
        let key_id = non_empty(settings.key_id);
        let key_file = non_empty(settings.key_file);
        let secret_id = non_empty(settings.secret_id);

        let configured = usize::from(key.is_some())
            + usize::from(key_file.is_some())
            + usize::from(secret_id.is_some());
        if configured > 1 {
            return Err(KeyProviderError::MultipleKeySources);
        }
        if key_id.is_some() && key.is_none() {
            return Err(KeyProviderError::KeyIdWithoutKey);
        }
        Ok(match (key, key_file, secret_id) {
            (Some(key), _, _) => Some(KeySource::Direct {
                key,
                key_id: key_id.unwrap_or_else(|| default_key_id.to_owned()),
            }),
            (_, Some(path), _) => Some(KeySource::DocumentFile(PathBuf::from(path))),
            (_, _, Some(id)) => Some(KeySource::SecretsManager(id)),
            _ => None,
        })
    }

    /// Loads the keys. Only a Secrets Manager source makes a network call.
    pub async fn load(self) -> Result<InMemoryKeyProvider, KeyProviderError> {
        match self {
            KeySource::Direct { key, key_id } => {
                InMemoryKeyProvider::from_dev_key(key.expose_secret(), &key_id)
            }
            KeySource::DocumentFile(path) => InMemoryKeyProvider::from_document_file(&path),
            KeySource::SecretsManager(secret_id) => load_from_secrets_manager(&secret_id).await,
        }
    }
}

#[cfg(feature = "aws")]
async fn load_from_secrets_manager(
    secret_id: &str,
) -> Result<InMemoryKeyProvider, KeyProviderError> {
    let client = guardian_aws_secrets::SecretsManager::from_environment().await;
    let document = client
        .secret_string(secret_id)
        .await
        .map_err(|error| KeyProviderError::KeyStoreUnavailable(error.to_string()))?;
    InMemoryKeyProvider::from_secret_json(document.expose_secret())
}

#[cfg(not(feature = "aws"))]
async fn load_from_secrets_manager(
    _secret_id: &str,
) -> Result<InMemoryKeyProvider, KeyProviderError> {
    Err(KeyProviderError::SecretStoreNotBuilt)
}

fn non_empty(value: Option<String>) -> Option<String> {
    value
        .map(|value| value.trim().to_owned())
        .filter(|value| !value.is_empty())
}

#[cfg(test)]
mod tests {
    use base64::Engine as _;
    use base64::engine::general_purpose::STANDARD as BASE64;

    use super::*;
    use crate::StorageKeyProvider;

    fn key() -> SecretString {
        SecretString::new(BASE64.encode([5u8; 32]))
    }

    fn select(settings: KeySettings) -> Result<Option<KeySource>, KeyProviderError> {
        KeySource::select(settings, "k1")
    }

    #[test]
    fn nothing_configured_means_encryption_off() {
        assert!(select(KeySettings::default()).unwrap().is_none());
        let blank = KeySettings {
            key: Some(SecretString::new("  ".into())),
            key_file: Some(String::new()),
            secret_id: Some(" \n".into()),
            ..KeySettings::default()
        };
        assert!(select(blank).unwrap().is_none());
    }

    #[test]
    fn two_sources_are_refused() {
        for settings in [
            KeySettings {
                key: Some(key()),
                key_file: Some("/keys.json".into()),
                ..KeySettings::default()
            },
            KeySettings {
                key: Some(key()),
                secret_id: Some("storage-key".into()),
                ..KeySettings::default()
            },
            KeySettings {
                key_file: Some("/keys.json".into()),
                secret_id: Some("storage-key".into()),
                ..KeySettings::default()
            },
        ] {
            assert!(matches!(
                select(settings),
                Err(KeyProviderError::MultipleKeySources)
            ));
        }
    }

    #[test]
    fn key_id_without_a_direct_key_is_refused() {
        let settings = KeySettings {
            key_id: Some("k7".into()),
            key_file: Some("/keys.json".into()),
            ..KeySettings::default()
        };
        assert!(matches!(
            select(settings),
            Err(KeyProviderError::KeyIdWithoutKey)
        ));
    }

    #[tokio::test]
    async fn direct_key_uses_the_default_or_given_id() {
        let source = select(KeySettings {
            key: Some(key()),
            ..KeySettings::default()
        })
        .unwrap()
        .unwrap();
        assert_eq!(source.load().await.unwrap().active_key_id(), "k1");

        let source = select(KeySettings {
            key: Some(key()),
            key_id: Some(" k2 ".into()),
            ..KeySettings::default()
        })
        .unwrap()
        .unwrap();
        assert_eq!(source.load().await.unwrap().active_key_id(), "k2");
    }

    #[test]
    fn debug_never_shows_the_key() {
        let source = select(KeySettings {
            key: Some(key()),
            ..KeySettings::default()
        })
        .unwrap()
        .unwrap();
        let shown = format!("{source:?}");
        assert!(!shown.contains(&BASE64.encode([5u8; 32])), "{shown}");
    }

    #[cfg(not(feature = "aws"))]
    #[tokio::test]
    async fn secret_id_without_the_aws_feature_fails_instead_of_running_unencrypted() {
        let source = select(KeySettings {
            secret_id: Some("storage-key".into()),
            ..KeySettings::default()
        })
        .unwrap()
        .unwrap();
        assert!(matches!(
            source.load().await,
            Err(KeyProviderError::SecretStoreNotBuilt)
        ));
    }
}
