use serde::{Deserialize, Serialize};

pub const ENVELOPE_VERSION: u8 = 1;
pub const ALG_AES_256_GCM: &str = "AES-256-GCM";

/// At-rest representation of one encrypted payload, stored in place of the
/// plaintext (for example in a `jsonb` column or a JSON file). `nonce` and `ct`
/// are standard base64; `kid` names the key that sealed it.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct Envelope {
    pub v: u8,
    pub alg: String,
    pub kid: String,
    pub nonce: String,
    pub ct: String,
}
