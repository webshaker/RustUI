//! Ce que coute une discussion : les jetons factures, et leur prix en
//! dollars quand celui du modele est connu (l'API facture en dollars).

/// Le prix d'un modele, en dollars par million de jetons. L'ecriture dans le
/// cache coute 1,25 fois l'entree.
#[cfg(feature = "ia")]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Price {
    pub input: f64,
    pub output: f64,
    /// La lecture du cache.
    pub cache_read: f64,
}

/// Un nombre de jetons lisible : 850, 12.3 k, 1.2 M.
#[cfg(feature = "ia")]
fn jetons(n: u64) -> String {
    match n {
        0..1000 => n.to_string(),
        1000..1_000_000 => format!("{:.1} k", n as f64 / 1e3),
        _ => format!("{:.1} M", n as f64 / 1e6),
    }
}

/// Un montant en dollars, converti et lisible : `dollars` x `rate`, deux
/// decimales (plus sous le centime), point decimal, symbole colle : 1.22€,
/// 0.0035$.
#[cfg(feature = "ia")]
pub fn format_cost(dollars: f64, currency: &str, rate: f64) -> String {
    let v = dollars * rate;
    if v > 0.0 && v < 0.01 { format!("{v:.4}{currency}") } else { format!("{v:.2}{currency}") }
}

#[cfg(feature = "ia")]
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub class Usage {
    /// L'entree hors cache.
    pub input_tokens: u64,
    pub output_tokens: u64,
    /// L'entree ecrite dans le cache (1,25 fois le prix d'entree).
    pub cache_creation_input_tokens: u64,
    /// L'entree lue dans le cache.
    pub cache_read_input_tokens: u64,
    /// Le cout en dollars ; `None` sans prix pour le modele.
    pub cost: Option<f64>,

    /// Toute l'entree : hors cache, ecrite et lue dans le cache.
    pub fn prompt_tokens(&self) -> u64 {
        self.input_tokens + self.cache_creation_input_tokens + self.cache_read_input_tokens
    }

    /// Aucun jeton.
    pub fn is_empty(&self) -> bool {
        self.prompt_tokens() + self.output_tokens == 0
    }

    /// Le meme compte, avec son cout au prix `price` (`None` : pas de cout).
    pub fn priced(mut self, price: Option<Price>) -> Self {
        self.cost = price.map(|p| {
            (self.input_tokens as f64 * p.input
                + self.cache_creation_input_tokens as f64 * p.input * 1.25
                + self.cache_read_input_tokens as f64 * p.cache_read
                + self.output_tokens as f64 * p.output)
                / 1e6
        });
        self
    }

    /// Ajoute `autre`. Le cout ne compte que ce qui a un prix.
    pub fn add(&mut self, autre: &Usage) {
        self.input_tokens += autre.input_tokens;
        self.output_tokens += autre.output_tokens;
        self.cache_creation_input_tokens += autre.cache_creation_input_tokens;
        self.cache_read_input_tokens += autre.cache_read_input_tokens;
        self.cost = match (self.cost, autre.cost) {
            (Some(a), Some(b)) => Some(a + b),
            (a, b) => a.or(b),
        };
    }

    /// « 12.3 k entrée · 1.8 k sortie · 0.09$ » (sans le prix s'il manque).
    pub fn label(&self) -> String {
        self.label_in("$", 1.0)
    }

    /// Comme `label`, le cout converti (1 $ = `rate` `currency`).
    pub fn label_in(&self, currency: &str, rate: f64) -> String {
        let mut t = format!("{} entrée · {} sortie", jetons(self.prompt_tokens()), jetons(self.output_tokens));
        if let Some(c) = self.cost {
            t.push_str(&format!(" · {}", format_cost(c, currency, rate)));
        }
        t
    }

    /// Comme `label_in`, avec la part du cache.
    pub fn detail_in(&self, currency: &str, rate: f64) -> String {
        let cache = self.cache_read_input_tokens + self.cache_creation_input_tokens;
        if cache == 0 {
            return self.label_in(currency, rate);
        }
        let mut t = format!(
            "{} entrée (dont {} lus et {} écrits dans le cache) · {} sortie",
            jetons(self.prompt_tokens()),
            jetons(self.cache_read_input_tokens),
            jetons(self.cache_creation_input_tokens),
            jetons(self.output_tokens)
        );
        if let Some(c) = self.cost {
            t.push_str(&format!(" · {}", format_cost(c, currency, rate)));
        }
        t
    }
}
