//! The Secrets Manager source end to end: KeySource::load reads the key
//! document from a local endpoint that answers like Secrets Manager, through
//! the same default AWS configuration a server uses (endpoint and credentials
//! come from the environment).
#![cfg(feature = "aws")]

use base64::Engine as _;
use base64::engine::general_purpose::STANDARD as BASE64;
use guardian_storage_encryption::{KeySettings, KeySource, StorageKeyProvider};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;

async fn serve(document: String) -> String {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}", listener.local_addr().unwrap());
    tokio::spawn(async move {
        loop {
            let (mut socket, _) = listener.accept().await.unwrap();
            let mut buf = vec![0u8; 16384];
            let _ = socket.read(&mut buf).await.unwrap();
            let body =
                serde_json::json!({ "Name": "storage-key", "SecretString": document }).to_string();
            let response = format!(
                "HTTP/1.1 200 OK\r\ncontent-type: application/x-amz-json-1.1\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{body}",
                body.len()
            );
            socket.write_all(response.as_bytes()).await.unwrap();
        }
    });
    url
}

// The only test in this binary, so setting the process environment races nothing.
#[tokio::test]
async fn loads_the_key_document_from_secrets_manager() {
    let document = format!(
        r#"{{"active":"k2","keys":{{"k1":"{}","k2":"{}"}}}}"#,
        BASE64.encode([1u8; 32]),
        BASE64.encode([2u8; 32])
    );
    let url = serve(document).await;
    // SAFETY: single-test binary; no other thread reads the environment yet.
    unsafe {
        std::env::set_var("AWS_ENDPOINT_URL", &url);
        std::env::set_var("AWS_REGION", "us-east-1");
        std::env::set_var("AWS_ACCESS_KEY_ID", "AKIDTEST");
        std::env::set_var("AWS_SECRET_ACCESS_KEY", "secret");
        std::env::set_var("AWS_EC2_METADATA_DISABLED", "true");
    }
    let source = KeySource::select(
        KeySettings {
            secret_id: Some("storage-key".into()),
            ..KeySettings::default()
        },
        "k1",
    )
    .unwrap()
    .unwrap();
    let provider = source.load().await.unwrap();
    assert_eq!(provider.active_key_id(), "k2");
    assert_eq!(provider.key("k1").unwrap().expose_secret(), &[1u8; 32]);
}
