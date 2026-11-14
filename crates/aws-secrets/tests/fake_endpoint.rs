//! Drives the client against a local HTTP endpoint that answers like Secrets
//! Manager, so the request shape and every error path are tested without AWS.

use std::time::Duration;

use aws_config::BehaviorVersion;
use aws_config::retry::RetryConfig;
use aws_config::timeout::TimeoutConfig;
use aws_sdk_secretsmanager::config::{Credentials, Region};
use guardian_aws_secrets::{SecretsError, SecretsManager};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;
use tokio::sync::oneshot;

struct Captured {
    target: String,
    body: serde_json::Value,
}

/// Serves one request with `status` and `body`; returns the endpoint URL and
/// what the client sent.
async fn serve_once(status: u16, body: String) -> (String, oneshot::Receiver<Captured>) {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}", listener.local_addr().unwrap());
    let (tx, rx) = oneshot::channel();
    tokio::spawn(async move {
        let (mut socket, _) = listener.accept().await.unwrap();
        let mut buf = Vec::new();
        let mut chunk = [0u8; 4096];
        let (head_end, length) = loop {
            let n = socket.read(&mut chunk).await.unwrap();
            buf.extend_from_slice(&chunk[..n]);
            if let Some(pos) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
                let head = String::from_utf8_lossy(&buf[..pos]).to_lowercase();
                let length = head
                    .lines()
                    .find_map(|l| l.strip_prefix("content-length:"))
                    .map(|v| v.trim().parse::<usize>().unwrap())
                    .unwrap_or(0);
                break (pos + 4, length);
            }
        };
        while buf.len() < head_end + length {
            let n = socket.read(&mut chunk).await.unwrap();
            buf.extend_from_slice(&chunk[..n]);
        }
        let head = String::from_utf8_lossy(&buf[..head_end]).to_string();
        let target = head
            .lines()
            .find_map(|l| {
                l.to_lowercase()
                    .strip_prefix("x-amz-target:")
                    .map(|v| v.trim().to_owned())
            })
            .unwrap_or_default();
        let body_json = serde_json::from_slice(&buf[head_end..head_end + length]).unwrap();
        let reason = if status == 200 { "OK" } else { "Bad Request" };
        let response = format!(
            "HTTP/1.1 {status} {reason}\r\ncontent-type: application/x-amz-json-1.1\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{body}",
            body.len()
        );
        socket.write_all(response.as_bytes()).await.unwrap();
        let _ = tx.send(Captured {
            target,
            body: body_json,
        });
    });
    (url, rx)
}

async fn client(url: &str) -> SecretsManager {
    let config = aws_config::defaults(BehaviorVersion::latest())
        .http_client(guardian_aws_secrets::https_client())
        .endpoint_url(url)
        .region(Region::new("us-east-1"))
        .credentials_provider(Credentials::new("AKIDTEST", "secret", None, None, "test"))
        .retry_config(RetryConfig::disabled())
        .timeout_config(
            TimeoutConfig::builder()
                .operation_timeout(Duration::from_secs(5))
                .build(),
        )
        .load()
        .await;
    SecretsManager::from_sdk_config(&config)
}

#[tokio::test]
async fn reads_the_string_value() {
    let body = serde_json::json!({
        "ARN": "arn:aws:secretsmanager:us-east-1:111122223333:secret:storage-key-AbCdEf",
        "Name": "storage-key",
        "SecretString": "{\"active\":\"k1\"}",
        "VersionId": "v1",
    });
    let (url, captured) = serve_once(200, body.to_string()).await;
    let secret = client(&url)
        .await
        .secret_string("storage-key")
        .await
        .unwrap();
    assert_eq!(secret.expose_secret(), "{\"active\":\"k1\"}");

    let captured = captured.await.unwrap();
    assert_eq!(captured.target, "secretsmanager.getsecretvalue");
    assert_eq!(captured.body["SecretId"], "storage-key");
    assert!(
        captured.body.get("VersionStage").is_none(),
        "reads AWSCURRENT"
    );
}

#[tokio::test]
async fn binary_secret_is_refused() {
    let body = serde_json::json!({ "Name": "bin", "SecretBinary": "AAEC" });
    let (url, _) = serve_once(200, body.to_string()).await;
    let error = client(&url).await.secret_string("bin").await.unwrap_err();
    assert!(matches!(error, SecretsError::NotAString { ref secret_id } if secret_id == "bin"));
}

#[tokio::test]
async fn empty_secret_is_refused() {
    let body = serde_json::json!({ "Name": "blank", "SecretString": "  \n" });
    let (url, _) = serve_once(200, body.to_string()).await;
    let error = client(&url).await.secret_string("blank").await.unwrap_err();
    assert!(matches!(error, SecretsError::Empty { .. }));
}

#[tokio::test]
async fn aws_error_names_the_secret_and_the_cause() {
    let body = serde_json::json!({
        "__type": "ResourceNotFoundException",
        "Message": "Secrets Manager can't find the specified secret.",
    });
    let (url, _) = serve_once(400, body.to_string()).await;
    let error = client(&url)
        .await
        .secret_string("missing")
        .await
        .unwrap_err();
    let text = error.to_string();
    assert!(matches!(error, SecretsError::Unavailable { .. }));
    assert!(text.contains("secret missing could not be read"), "{text}");
    assert_eq!(
        text,
        "secret missing could not be read: ResourceNotFoundException: Secrets Manager can't find the specified secret."
    );
}

#[tokio::test]
async fn refused_connection_fails_at_once() {
    // Bind and drop: nothing listens on the port any more.
    let port = TcpListener::bind("127.0.0.1:0")
        .await
        .unwrap()
        .local_addr()
        .unwrap()
        .port();
    let error = client(&format!("http://127.0.0.1:{port}"))
        .await
        .secret_string("any")
        .await
        .unwrap_err();
    assert!(matches!(error, SecretsError::Unavailable { .. }));
}

/// A server that accepts and never answers: only the crate's own timeouts
/// end the read. Built the way `from_environment` builds its client (default
/// retries, the crate's timeouts), with only the endpoint and credentials
/// replaced.
#[tokio::test]
async fn silent_endpoint_is_bounded_by_the_operation_timeout() {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}", listener.local_addr().unwrap());
    tokio::spawn(async move {
        let mut held = Vec::new();
        loop {
            let (socket, _) = listener.accept().await.unwrap();
            held.push(socket);
        }
    });
    let config = aws_config::defaults(BehaviorVersion::latest())
        .http_client(guardian_aws_secrets::https_client())
        .timeout_config(guardian_aws_secrets::default_timeouts())
        .endpoint_url(&url)
        .region(Region::new("us-east-1"))
        .credentials_provider(Credentials::new("AKIDTEST", "secret", None, None, "test"))
        .load()
        .await;
    let started = std::time::Instant::now();
    let error = SecretsManager::from_sdk_config(&config)
        .secret_string("any")
        .await
        .unwrap_err();
    let elapsed = started.elapsed();
    assert!(matches!(error, SecretsError::Unavailable { .. }), "{error}");
    assert!(
        elapsed >= guardian_aws_secrets::OPERATION_TIMEOUT - Duration::from_secs(1)
            && elapsed < guardian_aws_secrets::OPERATION_TIMEOUT + Duration::from_secs(5),
        "took {elapsed:?}"
    );
}
