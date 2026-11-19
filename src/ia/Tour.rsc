//! Un tour de la discussion envoye a l'IA : de l'utilisateur, ou de l'IA.
//! Des blocs de contenu, pas seulement du texte (reflexion, outils).

#[cfg(feature = "ia")]
use serde_json::{Value, json};

#[cfg(feature = "ia")]
#[derive(Debug, Clone, PartialEq)]
pub(crate) class Tour {
    pub(crate) utilisateur: bool,
    pub(crate) blocs: Vec<Value>,

    pub(crate) fn texte(utilisateur: bool, texte: &str) -> Self {
        Tour { utilisateur, blocs: vec![json!({ "type": "text", "text": texte })] }
    }

    /// Le texte des blocs `text` (pour une IA qui ne prend que du texte).
    pub(crate) fn en_texte(&self) -> String {
        self.blocs.iter().filter(|b| b["type"] == "text").filter_map(|b| b["text"].as_str()).collect::<Vec<_>>().join("")
    }
}
