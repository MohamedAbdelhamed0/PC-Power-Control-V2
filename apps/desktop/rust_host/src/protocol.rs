use anyhow::{Context, Result, ensure};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use uuid::Uuid;

pub const VERSION: u64 = 1;
pub const MAX_MESSAGE: usize = 8192;

pub fn message(kind: &str) -> Value {
    json!({ "v": VERSION, "type": kind })
}

pub fn error(code: &str) -> Value {
    json!({ "v": VERSION, "type": "error", "code": code })
}

pub fn kind(message: &Value) -> Result<&str> {
    ensure!(
        message["v"].as_u64() == Some(VERSION),
        "incompatible_version"
    );
    message["type"].as_str().context("invalid_message")
}

pub fn string<'a>(message: &'a Value, field: &str) -> Result<&'a str> {
    message[field].as_str().context("invalid_message")
}

pub fn identifier(message: &Value, field: &str) -> Result<Uuid> {
    let value = string(message, field)?;
    let id: Uuid = value.parse().context("invalid_message")?;
    ensure!(id.to_string() == value, "invalid_message");
    Ok(id)
}

pub fn digest(bytes: &[u8]) -> String {
    hex::encode(Sha256::digest(bytes))
}

pub struct Transcript<'a> {
    pub fingerprint: &'a str,
    pub host_id: Uuid,
    pub client_id: Uuid,
}

impl Transcript<'_> {
    fn hash(&self, role: &str, nonces: &[[u8; 32]]) -> [u8; 32] {
        let mut hash = Sha256::new();
        hash.update(format!(
            "pc-power-v1/{role}/{}/{}/{}/",
            self.fingerprint, self.host_id, self.client_id
        ));
        for nonce in nonces {
            hash.update(nonce);
        }
        hash.finalize().into()
    }

    pub fn commitment(&self, role: &str, nonce: [u8; 32]) -> String {
        hex::encode(self.hash(role, &[nonce]))
    }

    pub fn comparison_code(&self, phone_nonce: [u8; 32], host_nonce: [u8; 32]) -> String {
        let hash = self.hash("code", &[phone_nonce, host_nonce]);
        let number = u32::from_be_bytes([hash[0], hash[1], hash[2], hash[3]]);
        format!("{:08}", number % 100_000_000)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use base64::{Engine, engine::general_purpose::STANDARD};

    #[test]
    fn shared_pairing_vector_and_messages() {
        let fixture: Value =
            serde_json::from_str(include_str!("../../../../docs/fixtures/protocol-v1.json"))
                .unwrap();
        let transcript = Transcript {
            fingerprint: fixture["fingerprint"].as_str().unwrap(),
            host_id: identifier(&fixture, "hostId").unwrap(),
            client_id: identifier(&fixture, "clientId").unwrap(),
        };
        let nonce = |field: &str| -> [u8; 32] {
            STANDARD
                .decode(fixture[field].as_str().unwrap())
                .unwrap()
                .try_into()
                .unwrap()
        };
        let phone = nonce("phoneNonce");
        let host = nonce("hostNonce");
        assert_eq!(
            transcript.commitment("phone", phone),
            fixture["phoneCommitment"]
        );
        assert_eq!(
            transcript.commitment("host", host),
            fixture["hostCommitment"]
        );
        assert_eq!(transcript.comparison_code(phone, host), fixture["code"]);
        assert_eq!(kind(&fixture["ping"]).unwrap(), "ping");
        assert_eq!(kind(&fixture["pong"]).unwrap(), "pong");
        assert!(kind(&json!({"v": 2, "type": "ping"})).is_err());
        assert!(kind(&json!({"v": 1})).is_err());
    }
}
