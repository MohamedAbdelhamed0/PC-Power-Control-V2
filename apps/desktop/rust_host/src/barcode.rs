use crate::{desktop, protocol};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::collections::VecDeque;
use uuid::Uuid;

const MAX_TEXT_BYTES: usize = 4000;
const RECENT_REQUESTS: usize = 128;

#[derive(Clone, Copy, Debug, Deserialize, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Suffix {
    None,
    Enter,
    Tab,
}

#[derive(Clone, Copy, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Receiver {
    pub client_id: Uuid,
    pub suffix: Suffix,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Outcome {
    Typed,
    Disabled,
    InvalidText,
    NoFocus,
    InputBlocked,
    InputPartial,
}

impl Outcome {
    pub fn message(self, id: Uuid) -> Value {
        let code = match self {
            Self::Typed => None,
            Self::Disabled => Some("receiver_disabled"),
            Self::InvalidText => Some("invalid_text"),
            Self::NoFocus => Some("no_focus"),
            Self::InputBlocked => Some("input_blocked"),
            Self::InputPartial => Some("input_partial"),
        };
        match code {
            None => {
                json!({"v": protocol::VERSION, "type": "barcode_result", "id": id, "status": "typed"})
            }
            Some(code) => {
                json!({"v": protocol::VERSION, "type": "barcode_result", "id": id, "status": "rejected", "code": code})
            }
        }
    }
}

#[derive(Default)]
pub struct RecentScans(VecDeque<(Uuid, Outcome)>);

impl RecentScans {
    pub fn handle(
        &mut self,
        id: Uuid,
        input: &Value,
        receiver: Option<Receiver>,
        type_text: impl FnOnce(&str, Suffix) -> Outcome,
    ) -> Outcome {
        let Some(receiver) = receiver else {
            return Outcome::Disabled;
        };
        if let Some((_, previous)) = self.0.iter().find(|(known, _)| *known == id) {
            return *previous;
        }
        let outcome = match input.as_str() {
            Some(text) if valid_text(text) => type_text(text, receiver.suffix),
            _ => Outcome::InvalidText,
        };
        if self.0.len() == RECENT_REQUESTS {
            self.0.pop_front();
        }
        self.0.push_back((id, outcome));
        outcome
    }
}

fn valid_text(text: &str) -> bool {
    !text.is_empty() && text.len() <= MAX_TEXT_BYTES && !text.chars().any(char::is_control)
}

pub fn type_text(text: &str, suffix: Suffix) -> Outcome {
    let outcome = desktop::type_barcode(text, suffix);
    if outcome == Outcome::Typed {
        tokio::task::spawn_blocking(|| {
            use windows::Win32::System::Diagnostics::Debug::Beep;
            let _ = unsafe { Beep(880, 100) };
        });
    }
    outcome
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shared_barcode_fixture_preserves_text_and_rejects_controls() {
        let fixture: Value =
            serde_json::from_str(include_str!("../../../../docs/fixtures/protocol-v1.json"))
                .unwrap();
        let request = &fixture["barcodeScan"];
        let id = protocol::identifier(request, "id").unwrap();
        assert_eq!(protocol::kind(request).unwrap(), "barcode_scan");
        let receiver = Some(Receiver {
            client_id: Uuid::new_v4(),
            suffix: Suffix::Tab,
        });
        let mut recent = RecentScans::default();
        assert_eq!(
            recent
                .handle(id, &request["text"], receiver, |text, suffix| {
                    assert_eq!(text, "  00123 / café 🐈  ");
                    assert!(matches!(suffix, Suffix::Tab));
                    Outcome::Typed
                })
                .message(id),
            fixture["barcodeTyped"]
        );
        assert_eq!(
            recent.handle(id, &json!("other text"), receiver, |_, _| panic!(
                "duplicate typed"
            )),
            Outcome::Typed
        );
        assert_eq!(
            recent.handle(id, &request["text"], None, |_, _| panic!(
                "disabled receiver typed"
            )),
            Outcome::Disabled
        );
        let invalid = &fixture["barcodeWithControl"];
        let invalid_id = protocol::identifier(invalid, "id").unwrap();
        assert_eq!(
            recent
                .handle(invalid_id, &invalid["text"], receiver, |_, _| panic!(
                    "control typed"
                ))
                .message(invalid_id),
            fixture["barcodeRejected"]
        );
        assert!(valid_text(&"🦀".repeat(1000)));
        assert!(!valid_text(&"🦀".repeat(1001)));
        assert!(!valid_text(""));
    }
}
