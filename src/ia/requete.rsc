//! L'appel a l'IA : la requete HTTP (corps et en-tetes), puis sa lecture en
//! flux dans un fil de fond, qui envoie ce qui arrive par un canal.
//!
//! Claude : API Messages en HTTP brut (pas de SDK Rust officiel), version
//! `2026-10-21`. Ni `thinking` (la reflexion d'Opus 5.5 est toujours active,
//! sa profondeur passe par `output_config.effort`), ni `temperature` /
//! `top_p` / `top_k` : refuses (400) avec cette version.

#[cfg(feature = "ia")]
use std::io::{BufRead, BufReader};
#[cfg(feature = "ia")]
use std::sync::Arc;
#[cfg(feature = "ia")]
use std::sync::atomic::{AtomicBool, Ordering};
#[cfg(feature = "ia")]
use std::sync::mpsc::Sender;
#[cfg(feature = "ia")]
use std::time::Duration;

#[cfg(feature = "ia")]
use serde_json::{Value, json};

#[cfg(feature = "ia")]
use super::{ChatSettings, Evenement, FluxClaude, FluxOpenAi, Provider, Tour, message_d_erreur};

/// Version de l'API Messages.
#[cfg(feature = "ia")]
const VERSION_ANTHROPIC: &str = "2026-10-21";
/// Repli cote serveur quand le modele refuse (`fallbacks: "default"`).
#[cfg(feature = "ia")]
const BETA_REPLI: &str = "server-side-fallback-2026-07-01";

/// Une requete prete a partir. Pas de `Debug` : les en-tetes portent la cle.
#[cfg(feature = "ia")]
pub(crate) struct Requete {
    pub(crate) url: String,
    pub(crate) entetes: Vec<(&'static str, String)>,
    pub(crate) corps: Value,
    pub(crate) fournisseur: Provider,
}

/// Les modeles de Claude qui acceptent le repli cote serveur.
#[cfg(feature = "ia")]
fn repli_possible(modele: &str) -> bool {
    ["claude-opus-5-5", "claude-opus-5", "claude-fable-5-2", "claude-fable-5-1", "claude-sonnet-5-5"].contains(&modele)
}

/// La requete d'une discussion : `system` (vide : aucun), l'historique (en
/// alternance utilisateur / IA, l'utilisateur en dernier), `max_tokens`.
#[cfg(feature = "ia")]
pub(crate) fn requete(reglages: &ChatSettings, cle: &str, system: &str, historique: &[Tour], max_tokens: u32) -> Requete {
    let modele = reglages.model().to_owned();
    match reglages.provider {
        Provider::Claude => {
            let messages: Vec<Value> = historique.iter().map(|t| json!({ "role": if t.utilisateur { "user" } else { "assistant" }, "content": t.blocs })).collect();
            let mut corps = json!({ "model": modele, "max_tokens": max_tokens, "stream": true, "messages": messages });
            if !system.is_empty() {
                corps["system"] = json!(system);
            }
            if !reglages.effort.is_empty() {
                corps["output_config"] = json!({ "effort": reglages.effort });
            }
            let mut entetes = vec![("x-api-key", cle.to_owned()), ("anthropic-version", VERSION_ANTHROPIC.to_owned()), ("content-type", "application/json".to_owned())];
            if repli_possible(&modele) {
                corps["fallbacks"] = json!("default");
                entetes.push(("anthropic-beta", BETA_REPLI.to_owned()));
            }
            Requete { url: format!("{}/v1/messages", reglages.base_url()), entetes, corps, fournisseur: Provider::Claude }
        }
        Provider::ChatGpt => {
            let mut messages = vec![];
            if !system.is_empty() {
                messages.push(json!({ "role": "system", "content": system }));
            }
            messages.extend(historique.iter().map(|t| json!({ "role": if t.utilisateur { "user" } else { "assistant" }, "content": t.en_texte() })));
            // Les jetons dans le dernier morceau du flux.
            let corps = json!({ "model": modele, "stream": true, "stream_options": { "include_usage": true }, "messages": messages });
            let entetes = vec![("authorization", format!("Bearer {cle}")), ("content-type", "application/json".to_owned())];
            Requete { url: format!("{}/v1/chat/completions", reglages.base_url()), entetes, corps, fournisseur: Provider::ChatGpt }
        }
    }
}

/// Envoie la requete et lit le flux jusqu'a la fin, une erreur, ou
/// `arret` (la connexion est alors fermee). Ce qui arrive part par `envoi`.
/// A lancer dans un fil de fond.
#[cfg(feature = "ia")]
pub(crate) fn executer(req: Requete, arret: Arc<AtomicBool>, envoi: Sender<Evenement>) {
    let agent = ureq::AgentBuilder::new().timeout_connect(Duration::from_secs(20)).timeout_read(Duration::from_secs(600)).build();
    let mut r = agent.post(&req.url);
    for (nom, valeur) in &req.entetes {
        r = r.set(nom, valeur);
    }
    let reponse = match r.send_string(&req.corps.to_string()) {
        Ok(reponse) => reponse,
        Err(ureq::Error::Status(code, reponse)) => {
            let corps = reponse.into_string().unwrap_or_default();
            let _ = envoi.send(Evenement::Erreur(message_d_erreur(Some(code), &corps)));
            return;
        }
        Err(ureq::Error::Transport(t)) => {
            let _ = envoi.send(Evenement::Erreur(format!("Réseau indisponible : {}", t.kind())));
            return;
        }
    };
    let mut claude = FluxClaude::new();
    let mut openai = FluxOpenAi::new();
    for ligne in BufReader::new(reponse.into_reader()).lines() {
        if arret.load(Ordering::Relaxed) {
            // Arreter : le lecteur lache ici, la connexion se ferme.
            return;
        }
        let Ok(ligne) = ligne else {
            let _ = envoi.send(Evenement::Erreur("La connexion a été coupée pendant la réponse.".into()));
            return;
        };
        let evenements = match req.fournisseur {
            Provider::Claude => claude.ligne(&ligne),
            Provider::ChatGpt => openai.ligne(&ligne),
        };
        for e in evenements {
            let dernier = matches!(e, Evenement::Fin { .. } | Evenement::Erreur(_));
            if envoi.send(e).is_err() || dernier {
                return;
            }
        }
    }
    if !arret.load(Ordering::Relaxed) {
        let _ = envoi.send(Evenement::Erreur("La réponse s'est arrêtée avant la fin (connexion coupée).".into()));
    }
}
