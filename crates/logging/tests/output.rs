use std::io::Write;
use std::sync::{Arc, Mutex};

use guardian_logging::{LogFormat, LogSettings, LogSetupError, is_silenced, layer};
use tracing_subscriber::Registry;
use tracing_subscriber::layer::SubscriberExt;

#[derive(Clone, Default)]
struct Captured(Arc<Mutex<Vec<u8>>>);

impl Write for Captured {
    fn write(&mut self, buf: &[u8]) -> std::io::Result<usize> {
        self.0.lock().unwrap().extend_from_slice(buf);
        Ok(buf.len())
    }
    fn flush(&mut self) -> std::io::Result<()> {
        Ok(())
    }
}

impl Captured {
    fn text(&self) -> String {
        String::from_utf8(self.0.lock().unwrap().clone()).unwrap()
    }
}

fn settings(format: LogFormat) -> LogSettings {
    LogSettings {
        filter: Some("trace".into()),
        format,
        ansi: false,
        span_close_events: false,
        extra_silenced: vec!["product_rpc".into()],
    }
}

fn capture(settings: &LogSettings, emit: impl FnOnce()) -> String {
    let out = Captured::default();
    let writer = out.clone();
    let layer = layer::<Registry, _>(settings, move || writer.clone()).unwrap();
    tracing::subscriber::with_default(tracing_subscriber::registry().with(layer), emit);
    out.text()
}

fn emit_everything() {
    tracing::info!(target: "server", account = "a1", "kept");
    tracing::debug!(target: "hyper::proto::h1", "GET https://rpc.example/key-123");
    tracing::trace!(target: "aws_sigv4::http_request", "canonical request");
    tracing::debug!(target: "aws_sdk_secretsmanager::client", secret = "prod/key", "sent");
    tracing::debug!(target: "product_rpc::client", "https://rpc.example/key-456");
    tracing::info!(target: "hyperlocal", "a different crate");
}

#[test]
fn json_lines_flatten_fields_and_drop_silenced_targets() {
    let out = capture(&settings(LogFormat::Json), emit_everything);
    let lines: Vec<serde_json::Value> = out
        .lines()
        .map(|l| serde_json::from_str(l).expect("every line is JSON"))
        .collect();
    assert_eq!(lines.len(), 2, "{out}");
    assert_eq!(lines[0]["message"], "kept");
    assert_eq!(lines[0]["account"], "a1");
    assert_eq!(lines[0]["level"], "INFO");
    assert_eq!(lines[1]["target"], "hyperlocal");
    for secret in ["key-123", "key-456", "canonical", "prod/key"] {
        assert!(!out.contains(secret), "{secret} leaked: {out}");
    }
}

#[test]
fn text_has_no_colour_codes_when_ansi_is_off() {
    let out = capture(&settings(LogFormat::Text), emit_everything);
    assert!(out.contains("kept"));
    assert!(!out.contains('\u{1b}'), "{out:?}");
    assert!(!out.contains("key-123"));
}

#[test]
fn json_never_has_colour_codes() {
    let mut s = settings(LogFormat::Json);
    s.ansi = true;
    let out = capture(&s, emit_everything);
    assert!(!out.contains('\u{1b}'), "{out:?}");
}

#[test]
fn a_filter_cannot_turn_silenced_targets_back_on() {
    let mut s = settings(LogFormat::Text);
    s.filter = Some("hyper=trace,aws_sigv4=trace,info".into());
    let out = capture(&s, emit_everything);
    assert!(
        !out.contains("key-123") && !out.contains("canonical"),
        "{out}"
    );
}

#[test]
fn span_close_lines_are_optional() {
    let mut s = settings(LogFormat::Json);
    let run = || {
        let span = tracing::info_span!(target: "server", "request", route = "/x");
        let _entered = span.enter();
    };
    assert!(capture(&s, run).is_empty());
    s.span_close_events = true;
    let out = capture(&s, run);
    assert!(out.contains("\"close\"") && out.contains("/x"), "{out}");
}

#[test]
fn silencing_matches_whole_path_segments() {
    assert!(is_silenced("hyper", &[]));
    assert!(is_silenced("hyper::client", &[]));
    assert!(!is_silenced("hyperlocal", &[]));
    assert!(!is_silenced("my_hyper", &[]));
    assert!(is_silenced("x::y", &["x".into()]));
}

#[test]
fn the_format_is_strict() {
    assert_eq!(" JSON ".parse::<LogFormat>(), Ok(LogFormat::Json));
    assert_eq!("text".parse::<LogFormat>(), Ok(LogFormat::Text));
    assert!(matches!(
        "jsno".parse::<LogFormat>(),
        Err(LogSetupError::UnknownFormat(raw)) if raw == "jsno"
    ));
    let unset = |_: &str| None;
    assert_eq!(
        LogFormat::from_lookup(unset, LogFormat::Json),
        Ok(LogFormat::Json)
    );
}

#[test]
fn an_invalid_filter_is_an_error() {
    let mut s = settings(LogFormat::Text);
    s.filter = Some("info,=[".into());
    assert!(matches!(
        layer::<Registry, _>(&s, std::io::sink),
        Err(LogSetupError::InvalidFilter(_))
    ));
}

#[test]
fn settings_read_the_environment() {
    let env = |name: &str| match name {
        "RUST_LOG" => Some("debug".to_string()),
        "GUARDIAN_LOG_FORMAT" => Some("json".to_string()),
        _ => None,
    };
    let s = LogSettings::from_lookup(env, LogFormat::Text).unwrap();
    assert_eq!(s.filter.as_deref(), Some("debug"));
    assert_eq!(s.format, LogFormat::Json);
    let blank = |name: &str| (name == "RUST_LOG").then(|| "  ".to_string());
    assert_eq!(
        LogSettings::from_lookup(blank, LogFormat::Text)
            .unwrap()
            .filter,
        None
    );
}
