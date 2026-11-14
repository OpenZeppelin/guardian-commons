//! Reads secrets from AWS Secrets Manager.
//!
//! Every Guardian product reads some secrets this way (storage encryption key
//! documents, operator key lists, signing keys). The value comes back in a
//! [`guardian_secret::SecretString`], so it cannot be logged, serialized or
//! compared in variable time by accident. Errors name the secret id and the
//! AWS error, never the value.
//!
//! Calls are bounded: a connect timeout, an overall operation timeout and the
//! SDK's standard retries, so a startup that reads a secret fails instead of
//! hanging when Secrets Manager or the network is unreachable.

use std::fmt;
use std::time::Duration;

use aws_config::BehaviorVersion;
use aws_config::timeout::TimeoutConfig;
use aws_sdk_secretsmanager::error::DisplayErrorContext;
use aws_smithy_http_client::tls::{Provider, rustls_provider::CryptoMode};
use guardian_secret::SecretString;

/// Connect timeout for each attempt.
pub const CONNECT_TIMEOUT: Duration = Duration::from_secs(3);
/// Upper bound for one read, retries included.
pub const OPERATION_TIMEOUT: Duration = Duration::from_secs(20);

#[derive(Debug)]
pub enum SecretsError {
    /// Secrets Manager refused the read or could not be reached.
    Unavailable { secret_id: String, detail: String },
    /// The secret holds binary data; these readers expect a string.
    NotAString { secret_id: String },
    /// The secret's string value is empty or only whitespace.
    Empty { secret_id: String },
}

impl fmt::Display for SecretsError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            SecretsError::Unavailable { secret_id, detail } => {
                write!(f, "secret {secret_id} could not be read: {detail}")
            }
            SecretsError::NotAString { secret_id } => {
                write!(f, "secret {secret_id} has no string value")
            }
            SecretsError::Empty { secret_id } => write!(f, "secret {secret_id} is empty"),
        }
    }
}

impl std::error::Error for SecretsError {}

/// A Secrets Manager client. Build it once and reuse it.
#[derive(Clone, Debug)]
pub struct SecretsManager {
    client: aws_sdk_secretsmanager::Client,
}

impl SecretsManager {
    /// Uses the default AWS credential chain and region (environment, profile,
    /// ECS task role, instance metadata), with this crate's timeouts.
    pub async fn from_environment() -> Self {
        let config = aws_config::defaults(BehaviorVersion::latest())
            .http_client(https_client())
            .timeout_config(default_timeouts())
            .load()
            .await;
        Self::from_sdk_config(&config)
    }

    /// Uses a configuration the caller built (a custom endpoint, region or
    /// credentials). The caller's timeouts apply, and the caller sets the HTTP
    /// client, normally [`https_client`]: this crate enables no default one.
    pub fn from_sdk_config(config: &aws_config::SdkConfig) -> Self {
        Self {
            client: aws_sdk_secretsmanager::Client::new(config),
        }
    }

    /// Reads the current version (`AWSCURRENT`) of a secret's string value.
    pub async fn secret_string(&self, secret_id: &str) -> Result<SecretString, SecretsError> {
        let output = self
            .client
            .get_secret_value()
            .secret_id(secret_id)
            .send()
            .await
            .map_err(|error| SecretsError::Unavailable {
                secret_id: secret_id.to_owned(),
                detail: describe(error),
            })?;
        let Some(value) = output.secret_string() else {
            return Err(SecretsError::NotAString {
                secret_id: secret_id.to_owned(),
            });
        };
        if value.trim().is_empty() {
            return Err(SecretsError::Empty {
                secret_id: secret_id.to_owned(),
            });
        }
        Ok(SecretString::new(value.to_owned()))
    }
}

/// A service error as its code and message ("AccessDeniedException: ...");
/// anything else (timeouts, DNS, TLS) with its full cause chain.
fn describe(
    error: aws_sdk_secretsmanager::error::SdkError<
        aws_sdk_secretsmanager::operation::get_secret_value::GetSecretValueError,
    >,
) -> String {
    use aws_sdk_secretsmanager::error::ProvideErrorMetadata as _;
    match error.as_service_error() {
        Some(service) => format!(
            "{}: {}",
            service.code().unwrap_or("unknown error"),
            service.message().unwrap_or("no message")
        ),
        None => DisplayErrorContext(&error).to_string(),
    }
}

/// The HTTP client AWS calls go through: rustls with the ring provider, the
/// one the other Guardian crates use. Pass it to `aws_config::ConfigLoader::
/// http_client` when building your own configuration.
pub fn https_client() -> aws_sdk_secretsmanager::config::SharedHttpClient {
    aws_smithy_http_client::Builder::new()
        .tls_provider(Provider::Rustls(CryptoMode::Ring))
        .build_https()
}

/// This crate's bounds: [`CONNECT_TIMEOUT`] per attempt and
/// [`OPERATION_TIMEOUT`] for the whole read, retries included.
pub fn default_timeouts() -> TimeoutConfig {
    TimeoutConfig::builder()
        .connect_timeout(CONNECT_TIMEOUT)
        .operation_timeout(OPERATION_TIMEOUT)
        .build()
}
