//! Le flux SSE de l'API Chat Completions d'OpenAI (ChatGPT) : les
//! `choices[0].delta.content` jusqu'a `[DONE]`, et les jetons dans le dernier
//! morceau (`stream_options.include_usage`, `choices` vide).

#[cfg(feature = "ia")]
use serde_json::{Value, json};

#[cfg(feature = "ia")]
use super::{Evenement, Fin, Usage, donnees, message_d_erreur};

#[cfg(feature = "ia")]
pub(crate) class FluxOpenAi {
    texte: String,
    raison: Option<String>,

    pub(crate) fn new() -> Self {
        FluxOpenAi { texte: String::new(), raison: None }
    }

    pub(crate) fn ligne(&mut self, ligne: &str) -> Vec<Evenement> {
        let Some(d) = donnees(ligne) else { return vec![] };
        if d == "[DONE]" {
            let fin = match self.raison.as_deref() {
                Some("length") => Fin::Tronquee,
                Some("content_filter") => Fin::Refus,
                _ => Fin::Complete,
            };
            return vec![Evenement::Fin { fin, blocs: vec![json!({ "type": "text", "text": self.texte })] }];
        }
        let Ok(v) = serde_json::from_str::<Value>(d) else { return vec![] };
        if !v["error"].is_null() {
            return vec![Evenement::Erreur(message_d_erreur(None, d))];
        }
        // Les jetons : `cached_tokens` est compris dans `prompt_tokens`.
        if v["usage"].is_object() {
            let u = &v["usage"];
            let n = |x: &Value| x.as_u64().unwrap_or(0);
            let (entree, cache) = (n(&u["prompt_tokens"]), n(&u["prompt_tokens_details"]["cached_tokens"]));
            return vec![Evenement::Usage(Usage { input_tokens: entree.saturating_sub(cache), cache_read_input_tokens: cache, output_tokens: n(&u["completion_tokens"]), ..Usage::default() })];
        }
        let choix = &v["choices"][0];
        if let Some(r) = choix["finish_reason"].as_str() {
            self.raison = Some(r.to_owned());
        }
        match choix["delta"]["content"].as_str() {
            Some(t) if !t.is_empty() => {
                self.texte.push_str(t);
                vec![Evenement::Texte(t.to_owned())]
            }
            _ => vec![],
        }
    }
}
