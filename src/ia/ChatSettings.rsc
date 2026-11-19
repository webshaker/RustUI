//! Les reglages d'une discussion avec une IA : fournisseur, modele, effort,
//! adresse. Jamais la cle (elle est dans le coffre du systeme, `KeyStore`).

#[cfg(feature = "ia")]
use serde_json::{Value, json};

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

    /// Claude, `claude-opus-5-5`, effort `medium`.
    pub fn new() -> Self {
        ChatSettings { provider: Provider::Claude, claude_model: "claude-opus-5-5".into(), chatgpt_model: String::new(), effort: "medium".into(), base_url: None }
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
