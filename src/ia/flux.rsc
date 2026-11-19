//! Ce que le flux d'une IA apporte, et l'historique d'une discussion (option
//! `ia`). Les blocs de contenu sont gardes tels que l'API les rend (JSON) :
//! la reflexion signee de Claude doit lui revenir inchangee, et la place est
//! prete pour les outils (`tool_use` / `tool_result`).

#[cfg(feature = "ia")]
use serde_json::Value;
#[cfg(feature = "ia")]
use super::Usage;

/// Comment une reponse s'est terminee.
#[cfg(feature = "ia")]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Fin {
    /// Jusqu'au bout.
    Complete,
    /// Coupee par la limite de longueur (`max_tokens`, contexte plein).
    Tronquee,
    /// L'IA (ou son filtre) a refuse de repondre.
    Refus,
}

/// Ce que le flux apporte, ligne apres ligne.
#[cfg(feature = "ia")]
#[derive(Debug, Clone, PartialEq)]
pub(crate) enum Evenement {
    /// Du texte de la reponse, a ajouter a la suite.
    Texte(String),
    /// La fin, et les blocs de contenu de la reponse (pour l'historique).
    Fin { fin: Fin, blocs: Vec<Value> },
    /// Ce que fait l'IA avant d'ecrire (un bloc de reflexion, un outil).
    Activite(Activite),
    /// Les jetons de la reponse jusqu'ici (cumules : le dernier compte).
    Usage(Usage),
    /// Une erreur, en clair.
    Erreur(String),
}

/// Les blocs d'une reponse de Claude tels qu'ils repartent dans l'historique.
/// Apres un repli en cours de reponse (bloc `fallback`), la reflexion et les
/// appels d'outils d'avant le dernier `fallback` sont omis, le `fallback`
/// reste a sa place (exige par l'API). Un bloc de texte vide est refuse par
/// l'API : omis aussi.
#[cfg(feature = "ia")]
pub(crate) fn pour_l_historique(blocs: Vec<Value>) -> Vec<Value> {
    let bord = blocs.iter().rposition(|b| b["type"] == "fallback");
    blocs
        .into_iter()
        .enumerate()
        .filter(|(i, b)| {
            let avant = bord.is_some_and(|k| *i < k);
            let interne = matches!(b["type"].as_str(), Some("thinking" | "redacted_thinking" | "tool_use" | "server_tool_use"));
            let vide = b["type"] == "text" && b["text"].as_str().is_none_or(str::is_empty);
            !(vide || avant && interne)
        })
        .map(|(_, b)| b)
        .collect()
}

/// Le message d'une erreur de l'API, en francais. `code` : le statut HTTP
/// (`None` pour une erreur arrivee dans le flux) ; `corps` : la reponse.
#[cfg(feature = "ia")]
pub(crate) fn message_d_erreur(code: Option<u16>, corps: &str) -> String {
    let json: Value = serde_json::from_str(corps).unwrap_or(Value::Null);
    let detail = json["error"]["message"].as_str().map(str::to_owned).unwrap_or_default();
    let genre = json["error"]["type"].as_str().unwrap_or("");
    let avec = |s: &str| if detail.is_empty() { s.to_owned() } else { format!("{s} ({detail})") };
    match (code, genre) {
        (Some(401), _) | (_, "authentication_error") => "Clé API refusée : vérifiez-la dans les réglages (engrenage).".into(),
        (Some(403), _) | (_, "permission_error") => avec("Accès refusé pour cette clé"),
        (Some(404), _) | (_, "not_found_error") => avec("Modèle ou adresse introuvable : vérifiez le nom du modèle"),
        (Some(429), _) | (_, "rate_limit_error") => "Limite d'utilisation atteinte : réessayez dans un moment.".into(),
        (Some(529), _) | (_, "overloaded_error") => "Le service est surchargé : réessayez dans un moment.".into(),
        (Some(c), _) if c >= 500 => format!("Le service a une panne passagère ({c}) : réessayez dans un moment."),
        (Some(400), _) | (_, "invalid_request_error") => avec("Requête refusée par le service"),
        (Some(c), _) => avec(&format!("Erreur du service ({c})")),
        (None, _) => avec("Erreur du service"),
    }
}

/// La fin d'une reponse de Claude selon son `stop_reason`.
#[cfg(feature = "ia")]
pub(crate) fn fin_claude(stop_reason: Option<&str>) -> Fin {
    match stop_reason {
        Some("refusal") => Fin::Refus,
        Some("max_tokens" | "model_context_window_exceeded") => Fin::Tronquee,
        _ => Fin::Complete,
    }
}

/// Les donnees d'une ligne SSE (`data: ...`), sans le prefixe.
#[cfg(feature = "ia")]
pub(crate) fn donnees(ligne: &str) -> Option<&str> {
    ligne.strip_prefix("data:").map(str::trim)
}

/// Les champs de jetons presents dans `u` (l'objet `usage` de Claude),
/// ecrits dans `compte` ; les absents ne changent pas.
#[cfg(feature = "ia")]
pub(crate) fn lire_usage(u: &Value, compte: &mut Usage) {
    let champs: [(&str, &mut u64); 4] = [
        ("input_tokens", &mut compte.input_tokens),
        ("output_tokens", &mut compte.output_tokens),
        ("cache_creation_input_tokens", &mut compte.cache_creation_input_tokens),
        ("cache_read_input_tokens", &mut compte.cache_read_input_tokens),
    ];
    for (nom, valeur) in champs {
        if let Some(n) = u[nom].as_u64() {
            *valeur = n;
        }
    }
}

/// Ce que fait l'IA sans ecrire : un bloc de reflexion (Claude), un appel
/// d'outil (plus tard).
#[cfg(feature = "ia")]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Activite {
    Reflexion,
    Outil,
}
