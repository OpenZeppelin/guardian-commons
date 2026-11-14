//! Application-layer encryption of sensitive storage payloads.
//!
//! A JSON payload is authenticated-encrypted (AES-256-GCM) into a
//! self-describing [`Envelope`] stored in place of the plaintext, and bound to
//! its record identity through additional authenticated data (AAD), so a
//! ciphertext moved to another record fails to decrypt. Each product builds
//! the AAD bytes from its own record kinds and wraps its own storage backend;
//! this crate holds the cipher, the key provider and the store-level
//! encryption marker with its startup guard.

mod cipher;
mod envelope;
mod key_provider;
mod marker;
mod source;

pub use cipher::{Aes256GcmCipher, CipherError, StorageCipher};
pub use envelope::{ALG_AES_256_GCM, ENVELOPE_VERSION, Envelope};
pub use key_provider::{InMemoryKeyProvider, KeyProviderError, StorageKeyProvider};
pub use marker::{EncryptionMarker, MarkerStore, apply_startup_guard};
pub use source::{KeySettings, KeySource};

/// Whether a storage read error describes a single record that cannot be
/// read on its own (a payload that is not an envelope, an unsupported
/// envelope, a bad nonce, a failed AEAD check, or a row sealed under a
/// key id this deployment no longer holds), as opposed to a systemic
/// failure (key store unavailable, malformed key material, I/O).
/// Matches the `Display` strings of [`CipherError`] and
/// [`KeyProviderError`]; the test below constructs every
/// variant so a reworded message cannot silently flip a classification.
/// Callers that aggregate across many records report one bad row as
/// explicit coverage while treating anything else as a reason to keep
/// their previous result (a walk in which *no* row decodes is escalated
/// to systemic by the caller regardless of this classification).
pub fn is_record_corruption(err: &str) -> bool {
    let lower = err.to_ascii_lowercase();
    lower.contains("not an encryption envelope")
        || lower.contains("unsupported envelope")
        || lower.contains("envelope nonce is malformed")
        || lower.contains("decryption failed")
        || (lower.contains("storage encryption key id") && lower.contains("is not available"))
}

#[cfg(test)]
mod classification_tests {
    use super::is_record_corruption;
    use crate::CipherError;
    use crate::KeyProviderError;

    #[test]
    fn every_cipher_error_variant_is_classified_by_construction() {
        let per_record = [
            CipherError::NotAnEnvelope,
            CipherError::UnsupportedVersion(7),
            CipherError::UnsupportedAlgorithm("ROT13".into()),
            CipherError::InvalidNonce,
            CipherError::DecryptionFailed,
            CipherError::KeyProvider(KeyProviderError::UnknownKeyId("retired-kid".into())),
        ];
        for err in per_record {
            assert!(
                is_record_corruption(&err.to_string()),
                "{err} should be per-record"
            );
        }
        let systemic = [
            CipherError::EncryptionFailed,
            CipherError::KeyProvider(KeyProviderError::KeyStoreUnavailable("kms timeout".into())),
            CipherError::KeyProvider(KeyProviderError::MultipleKeySources),
            CipherError::KeyProvider(KeyProviderError::InvalidKeyEncoding),
            CipherError::KeyProvider(KeyProviderError::InvalidKeyLength),
            CipherError::KeyProvider(KeyProviderError::MalformedSecret),
            CipherError::KeyProvider(KeyProviderError::KeyFileAccessible("/keys.json".into())),
            CipherError::KeyProvider(KeyProviderError::KeyIdWithoutKey),
            CipherError::KeyProvider(KeyProviderError::SecretStoreNotBuilt),
        ];
        for err in systemic {
            assert!(
                !is_record_corruption(&err.to_string()),
                "{err} should be systemic"
            );
        }
    }
}
