//! With two rustls crypto providers compiled in, `ClientConfig::builder()`
//! panics; guardian-pg-tls calls it. The AWS SDK's default HTTPS client
//! brings aws-lc-rs, so this crate must keep it out.

#[test]
fn rustls_has_one_crypto_provider() {
    let config = rustls::ClientConfig::builder()
        .with_root_certificates(rustls::RootCertStore::empty())
        .with_no_client_auth();
    drop(config);
}
