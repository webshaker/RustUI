//! Les reglages d'une discussion avec une IA : fournisseur, modele, effort,
//! adresse. Jamais la cle (elle est dans le coffre du systeme, `KeyStore`).

#[cfg(feature = "ia")]
use std::collections::BTreeMap;

#[cfg(feature = "ia")]
use serde_json::{Value, json};

#[cfg(feature = "ia")]
use super::{Price, format_cost};

/// Les prix des modeles actuels de Claude (dollars par million de jetons :
/// entree, sortie, lecture du cache), au 2026-11. Haiku 5.5 : jusqu'a 100 k
/// jetons d'entree par requete (au-dela, 0,50 / 2,50) ; sa lecture du cache,
/// non publiee ici, vaut le dixieme de l'entree.
#[cfg(feature = "ia")]
fn prix_par_defaut() -> BTreeMap<String, Price> {
    [("claude-opus-5-5", 4.0, 20.0, 0.20), ("claude-sonnet-5-5", 2.0, 10.0, 0.10), ("claude-haiku-5-5", 0.10, 0.50, 0.01), ("claude-fable-5-2", 8.0, 40.0, 0.20)]
        .into_iter()
        .map(|(m, input, output, cache_read)| (m.to_owned(), Price { input, output, cache_read }))
        .collect()
}

/// A qui parler.
#[cfg(feature = "ia")]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum Provider {
    /// Anthropic, API Messages.
    #[default]
    Claude,
    /// OpenAI, API Chat Completions.
    ChatGpt,
}

#[cfg(feature = "ia")]
impl Provider {
    /// Le nom affiche.
    pub fn label(self) -> &'static str {
        match self {
            Provider::Claude => "Claude",
            Provider::ChatGpt => "ChatGPT",
        }
    }

    /// Le nom de l'entree du coffre, et du fichier de reglages.
    pub fn id(self) -> &'static str {
        match self {
            Provider::Claude => "claude",
            Provider::ChatGpt => "chatgpt",
        }
    }

    /// L'adresse du service, sans chemin.
    pub fn default_base_url(self) -> &'static str {
        match self {
            Provider::Claude => "https://api.anthropic.com",
            Provider::ChatGpt => "https://api.openai.com",
        }
    }
}

#[cfg(feature = "ia")]
#[derive(Debug, Clone, PartialEq)]
pub class ChatSettings {
    pub provider: Provider,
    /// Le modele de Claude (`claude-opus-5-5` par defaut).
    pub claude_model: String,
    /// Le modele de ChatGPT, a saisir.
    pub chatgpt_model: String,
    /// La profondeur de reflexion de Claude : `low`, `medium` (par defaut),
    /// `high`, `xhigh` ou `max` ; vide : celle du modele.
    pub effort: String,
    /// Une autre adresse que celle du fournisseur (un serveur de test, un
    /// relais) ; `None` : la sienne.
    pub base_url: Option<String>,
    /// Le prix de chaque modele, en dollars par million de jetons. Sans prix
    /// pour le modele, on ne compte que les jetons.
    pub prices: BTreeMap<String, Price>,
    /// La devise d'affichage des couts (`$` par defaut) et son taux :
    /// 1 $ = `rate` `currency`. Les prix restent en dollars (ceux que publient
    /// les fournisseurs) ; seul l'affichage est converti. Aucun taux en dur :
    /// a saisir.
    pub currency: String,
    pub rate: f64,

    /// Claude, `claude-opus-5-5`, effort `medium`, les prix des modeles
    /// actuels de Claude (rien pour ChatGPT : a saisir).
    pub fn new() -> Self {
        ChatSettings { provider: Provider::Claude, claude_model: "claude-opus-5-5".into(), chatgpt_model: String::new(), effort: "medium".into(), base_url: None, prices: prix_par_defaut(), currency: "$".into(), rate: 1.0 }
    }

    /// Un cout en dollars, dans la devise d'affichage : « 1.22€ ».
    pub fn cost_label(&self, dollars: f64) -> String {
        format_cost(dollars, &self.currency, self.rate)
    }

    /// Le prix du modele choisi, s'il est connu.
    pub fn price(&self) -> Option<Price> {
        self.prices.get(self.model()).copied()
    }

    /// Fixe le prix d'entree et de sortie du modele choisi (`None` : l'efface).
    /// Sans prix de lecture du cache connu, il vaut le dixieme de l'entree.
    pub fn set_price(&mut self, input: Option<f64>, output: Option<f64>) {
        let modele = self.model().to_owned();
        match (input, output) {
            (Some(input), Some(output)) => {
                let cache_read = self.prices.get(&modele).filter(|p| p.input == input).map_or(input / 10.0, |p| p.cache_read);
                self.prices.insert(modele, Price { input, output, cache_read });
            }
            _ => {
                self.prices.remove(&modele);
            }
        }
    }

    /// Le modele du fournisseur choisi.
    pub fn model(&self) -> &str {
        match self.provider {
            Provider::Claude => &self.claude_model,
            Provider::ChatGpt => &self.chatgpt_model,
        }
    }

    /// L'adresse du service choisi, sans `/` final.
    pub fn base_url(&self) -> String {
        self.base_url.clone().unwrap_or_else(|| self.provider.default_base_url().into()).trim_end_matches('/').to_owned()
    }

    /// Lit un fichier de reglages (`None` s'il manque ou ne se lit pas).
    pub fn load(path: &std::path::Path) -> Option<Self> {
        let v: Value = serde_json::from_str(&std::fs::read_to_string(path).ok()?).ok()?;
        let mut s = ChatSettings::new();
        if v["provider"] == "chatgpt" {
            s.provider = Provider::ChatGpt;
        }
        let texte = |cle: &str, defaut: &str| v[cle].as_str().unwrap_or(defaut).to_owned();
        s.claude_model = texte("claude_model", &s.claude_model);
        s.chatgpt_model = texte("chatgpt_model", "");
        s.effort = texte("effort", &s.effort);
        s.base_url = v["base_url"].as_str().map(str::to_owned);
        if let Some(c) = v["currency"].as_str() {
            s.currency = c.to_owned();
        }
        if let Some(t) = v["rate"].as_f64().filter(|t| *t > 0.0) {
            s.rate = t;
        }
        // Les prix du fichier, par-dessus ceux par defaut.
        if let Some(prix) = v["prices"].as_object() {
            for (modele, p) in prix {
                let n = |c: &str| p[c].as_f64();
                if let (Some(input), Some(output)) = (n("input"), n("output")) {
                    s.prices.insert(modele.clone(), Price { input, output, cache_read: n("cache_read").unwrap_or(input / 10.0) });
                }
            }
        }
        Some(s)
    }

    /// Ecrit le fichier de reglages (sans la cle).
    pub fn save(&self, path: &std::path::Path) -> std::io::Result<()> {
        let v = json!({
            "provider": self.provider.id(),
            "claude_model": self.claude_model,
            "chatgpt_model": self.chatgpt_model,
            "effort": self.effort,
            "base_url": self.base_url,
            "currency": self.currency,
            "rate": self.rate,
            "prices": self.prices.iter().map(|(m, p)| (m.clone(), json!({ "input": p.input, "output": p.output, "cache_read": p.cache_read }))).collect::<serde_json::Map<_, _>>(),
        });
        if let Some(dossier) = path.parent() {
            std::fs::create_dir_all(dossier)?;
        }
        std::fs::write(path, serde_json::to_string_pretty(&v).unwrap_or_default())
    }
}

#[cfg(feature = "ia")]
impl Default for ChatSettings {
    fn default() -> Self {
        ChatSettings::new()
    }
}
