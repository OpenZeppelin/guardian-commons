//! Log output for Guardian servers.
//!
//! - `GUARDIAN_LOG_FORMAT` picks `text` or `json`; any other value is an error,
//!   so a typo cannot silently change what a log pipeline parses.
//! - Colour codes only on a terminal: CloudWatch and journald get plain text
//!   their filters can match.
//! - Events and spans of HTTP-client and AWS SDK internals are always dropped,
//!   whatever `RUST_LOG` says: at debug and trace they log URLs that carry API
//!   keys, secret ids, and (`aws_sigv4`) the canonical request being signed.
//! - An invalid `RUST_LOG` is an error instead of a silent fallback.

use std::fmt;
use std::str::FromStr;

use tracing_subscriber::filter::{EnvFilter, FilterExt, filter_fn};
use tracing_subscriber::fmt::MakeWriter;
use tracing_subscriber::fmt::format::FmtSpan;
use tracing_subscriber::layer::SubscriberExt;
use tracing_subscriber::registry::LookupSpan;
use tracing_subscriber::util::SubscriberInitExt;
use tracing_subscriber::{Layer, Registry};

/// The environment variable that selects the output format.
pub const LOG_FORMAT_ENV: &str = "GUARDIAN_LOG_FORMAT";

/// Crates whose events and spans are never logged. Matched on whole path
/// segments: `hyper` drops `hyper` and `hyper::proto`, not `hyperlocal`.
pub const SILENCED_TARGETS: &[&str] = &[
    "hyper",
    "hyper_util",
    "reqwest",
    "h2",
    "rustls",
    "aws_config",
    "aws_runtime",
    "aws_sigv4",
    "aws_sdk_secretsmanager",
    "aws_sdk_kms",
    "aws_sdk_sts",
    "aws_sdk_sso",
    "aws_sdk_ssooidc",
    "aws_smithy_runtime",
    "aws_smithy_runtime_api",
    "aws_smithy_http_client",
];

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LogFormat {
    /// Human-readable lines.
    Text,
    /// One JSON object per line: event fields flattened to the top level,
    /// plus the current span and the span list.
    Json,
}

impl LogFormat {
    pub fn as_str(self) -> &'static str {
        match self {
            LogFormat::Text => "text",
            LogFormat::Json => "json",
        }
    }

    /// Reads `GUARDIAN_LOG_FORMAT` through `lookup`; `default` when unset or
    /// blank (a deployment variable that expands to nothing).
    pub fn from_lookup(
        lookup: impl Fn(&str) -> Option<String>,
        default: LogFormat,
    ) -> Result<Self, LogSetupError> {
        match lookup(LOG_FORMAT_ENV) {
            Some(raw) if !raw.trim().is_empty() => raw.parse(),
            _ => Ok(default),
        }
    }
}

impl fmt::Display for LogFormat {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

impl FromStr for LogFormat {
    type Err = LogSetupError;

    fn from_str(raw: &str) -> Result<Self, Self::Err> {
        match raw.trim().to_ascii_lowercase().as_str() {
            "text" => Ok(LogFormat::Text),
            "json" => Ok(LogFormat::Json),
            _ => Err(LogSetupError::UnknownFormat(raw.chars().take(32).collect())),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum LogSetupError {
    /// `GUARDIAN_LOG_FORMAT` is neither `text` nor `json` (first 32 characters).
    UnknownFormat(String),
    /// `RUST_LOG` does not parse; the parser's message.
    InvalidFilter(String),
    /// A global subscriber was already installed.
    AlreadyInitialized,
}

impl fmt::Display for LogSetupError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            LogSetupError::UnknownFormat(raw) => {
                write!(f, "{LOG_FORMAT_ENV} must be text or json, not {raw:?}")
            }
            LogSetupError::InvalidFilter(message) => write!(f, "RUST_LOG is not valid: {message}"),
            LogSetupError::AlreadyInitialized => f.write_str("logging is already initialized"),
        }
    }
}

impl std::error::Error for LogSetupError {}

/// How a server logs.
#[derive(Debug, Clone)]
pub struct LogSettings {
    /// An `EnvFilter` directive (usually `RUST_LOG`); `info` when `None`.
    pub filter: Option<String>,
    pub format: LogFormat,
    /// Colour codes in text output. [`init`] turns them off when stdout is
    /// not a terminal, whatever this says; JSON never has them.
    pub ansi: bool,
    /// Also log one line when each span closes, with its fields and timings.
    pub span_close_events: bool,
    /// Product crates to silence in addition to [`SILENCED_TARGETS`].
    pub extra_silenced: Vec<String>,
}

impl LogSettings {
    /// `RUST_LOG` and `GUARDIAN_LOG_FORMAT` through `lookup`, colour on,
    /// no span-close lines, nothing extra silenced.
    pub fn from_lookup(
        lookup: impl Fn(&str) -> Option<String>,
        default_format: LogFormat,
    ) -> Result<Self, LogSetupError> {
        Ok(Self {
            filter: lookup("RUST_LOG").filter(|raw| !raw.trim().is_empty()),
            format: LogFormat::from_lookup(&lookup, default_format)?,
            ansi: true,
            span_close_events: false,
            extra_silenced: Vec::new(),
        })
    }
}

/// Whether events and spans from `target` are dropped.
pub fn is_silenced(target: &str, extra: &[String]) -> bool {
    let matches = |silenced: &str| {
        target == silenced
            || target
                .strip_prefix(silenced)
                .is_some_and(|rest| rest.starts_with("::"))
    };
    SILENCED_TARGETS.iter().any(|s| matches(s)) || extra.iter().any(|s| matches(s))
}

/// The formatting layer for `settings`, writing to `writer`. Exposed so
/// tests can capture exactly what [`init`] would print.
pub fn layer<S, W>(
    settings: &LogSettings,
    writer: W,
) -> Result<Box<dyn Layer<S> + Send + Sync>, LogSetupError>
where
    S: tracing::Subscriber + for<'a> LookupSpan<'a>,
    W: for<'w> MakeWriter<'w> + Send + Sync + 'static,
{
    let configured = match settings.filter.as_deref() {
        None => EnvFilter::new("info"),
        Some(raw) => {
            EnvFilter::try_new(raw).map_err(|e| LogSetupError::InvalidFilter(e.to_string()))?
        }
    };
    let extra = settings.extra_silenced.clone();
    let not_silenced = filter_fn(move |metadata| !is_silenced(metadata.target(), &extra));
    let filter = configured.and(not_silenced);
    let span_events = if settings.span_close_events {
        FmtSpan::CLOSE
    } else {
        FmtSpan::NONE
    };
    Ok(match settings.format {
        LogFormat::Text => tracing_subscriber::fmt::layer()
            .with_writer(writer)
            .with_ansi(settings.ansi)
            .with_span_events(span_events)
            .with_filter(filter)
            .boxed(),
        LogFormat::Json => tracing_subscriber::fmt::layer()
            .json()
            .flatten_event(true)
            .with_current_span(true)
            .with_span_list(true)
            .with_writer(writer)
            .with_ansi(false)
            .with_span_events(span_events)
            .with_filter(filter)
            .boxed(),
    })
}

/// Installs the global subscriber, writing to stdout. Records of the `log`
/// crate (reqwest and tokio-postgres log through it) are bridged into tracing,
/// so the same filter and silenced targets apply to them.
pub fn init(settings: &LogSettings) -> Result<(), LogSetupError> {
    let mut settings = settings.clone();
    settings.ansi = settings.ansi && std::io::IsTerminal::is_terminal(&std::io::stdout());
    let layer = layer::<Registry, _>(&settings, std::io::stdout)?;
    tracing_subscriber::registry()
        .with(layer)
        .try_init()
        .map_err(|_| LogSetupError::AlreadyInitialized)
}
