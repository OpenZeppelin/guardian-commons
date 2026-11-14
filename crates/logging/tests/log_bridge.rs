//! `init` bridges `log` records into tracing. Its own binary, because the
//! global subscriber and the `log` logger can be installed once per process.

use guardian_logging::{LogFormat, LogSettings, init};

#[test]
fn log_records_are_bridged_and_a_second_init_is_refused() {
    let settings = LogSettings {
        filter: Some("info".into()),
        format: LogFormat::Json,
        ansi: false,
        span_close_events: false,
        extra_silenced: Vec::new(),
    };
    init(&settings).expect("first init");
    // With the bridge installed, `log`'s level follows tracing's filter
    // instead of staying off (no logger) or at its default.
    assert!(log::log_enabled!(target: "app", log::Level::Info));
    assert!(init(&settings).is_err(), "a second init is refused");
}
