//! Le flux SSE de l'API Messages de Claude, ligne apres ligne : le texte au
//! fil de l'eau, et a la fin les blocs complets (reflexion signee, texte,
//! repli, outils) pour l'historique.

#[cfg(feature = "ia")]
use serde_json::Value;

#[cfg(feature = "ia")]
use super::{Activite, Evenement, Usage, donnees, fin_claude, lire_usage, message_d_erreur, pour_l_historique};

#[cfg(feature = "ia")]
pub(crate) class FluxClaude {
    /// Les blocs, par indice, tels que `content_block_start` les a ouverts.
    blocs: Vec<Value>,
    /// Le texte ajoute a chaque bloc par les `*_delta` (rassemble a la fin :
    /// le recopier dans le JSON a chaque morceau couterait le carre).
    textes: Vec<String>,
    stop: Option<String>,
    /// Les jetons : l'entree a `message_start`, la sortie (cumulee) a `message_delta`.
    usage: Usage,

    pub(crate) fn new() -> Self {
        FluxClaude { blocs: vec![], textes: vec![], stop: None, usage: Usage::default() }
    }

    fn place(&mut self, v: &Value) -> usize {
        let i = v["index"].as_u64().unwrap_or(0) as usize;
        if self.blocs.len() <= i {
            self.blocs.resize(i + 1, Value::Null);
            self.textes.resize(i + 1, String::new());
        }
        i
    }

    /// Une ligne du flux ; rend ce qu'elle apporte.
    pub(crate) fn ligne(&mut self, ligne: &str) -> Vec<Evenement> {
        let Some(v) = donnees(ligne).and_then(|d| serde_json::from_str::<Value>(d).ok()) else { return vec![] };
        match v["type"].as_str() {
            Some("message_start") => {
                lire_usage(&v["message"]["usage"], &mut self.usage);
                return vec![Evenement::Usage(self.usage)];
            }
            Some("content_block_start") => {
                let i = self.place(&v);
                self.blocs[i] = v["content_block"].clone();
                // L'IA reflechit, ou appelle un outil : rien a lire, mais elle travaille.
                match self.blocs[i]["type"].as_str() {
                    Some("thinking" | "redacted_thinking") => return vec![Evenement::Activite(Activite::Reflexion)],
                    Some("tool_use" | "server_tool_use") => return vec![Evenement::Activite(Activite::Outil)],
                    _ => {}
                }
            }
            Some("content_block_delta") => {
                let i = self.place(&v);
                let d = &v["delta"];
                match d["type"].as_str() {
                    Some("text_delta") => {
                        let t = d["text"].as_str().unwrap_or("");
                        self.textes[i].push_str(t);
                        if !t.is_empty() {
                            return vec![Evenement::Texte(t.to_owned())];
                        }
                    }
                    Some("thinking_delta") => self.textes[i].push_str(d["thinking"].as_str().unwrap_or("")),
                    Some("input_json_delta") => self.textes[i].push_str(d["partial_json"].as_str().unwrap_or("")),
                    Some("signature_delta") => self.blocs[i]["signature"] = d["signature"].clone(),
                    _ => {}
                }
            }
            Some("message_delta") => {
                if let Some(s) = v["delta"]["stop_reason"].as_str() {
                    self.stop = Some(s.to_owned());
                }
                // `output_tokens` est cumule : la derniere valeur compte.
                if v["usage"].is_object() {
                    lire_usage(&v["usage"], &mut self.usage);
                    return vec![Evenement::Usage(self.usage)];
                }
            }
            Some("message_stop") => {
                return vec![Evenement::Fin { fin: fin_claude(self.stop.as_deref()), blocs: pour_l_historique(self.blocs_complets()) }];
            }
            Some("error") => {
                return vec![Evenement::Erreur(message_d_erreur(None, &v.to_string()))];
            }
            _ => {}
        }
        vec![]
    }

    /// Les blocs, avec le texte recu ajoute a chacun.
    fn blocs_complets(&self) -> Vec<Value> {
        self.blocs
            .iter()
            .zip(&self.textes)
            .filter(|(b, _)| !b.is_null())
            .map(|(b, t)| {
                let mut b = b.clone();
                match b["type"].as_str() {
                    Some("text") => b["text"] = Value::String(format!("{}{t}", b["text"].as_str().unwrap_or(""))),
                    Some("thinking") => b["thinking"] = Value::String(format!("{}{t}", b["thinking"].as_str().unwrap_or(""))),
                    Some("tool_use" | "server_tool_use") if !t.is_empty() => b["input"] = serde_json::from_str(t).unwrap_or(Value::Null),
                    _ => {}
                }
                b
            })
            .collect()
    }
}
