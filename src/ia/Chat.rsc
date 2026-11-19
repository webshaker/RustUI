//! Une discussion avec une IA (option `ia`) : le fil des messages, la
//! saisie, les reglages (engrenage). Elle vit dans les donnees de
//! l'application ; `Panel::add_chat` l'affiche et la fait avancer.
//!
//! L'appel part dans un fil de fond ; la reponse revient par un canal, que
//! le moteur releve tant qu'une reponse arrive (`poll`). Arreter coupe la
//! connexion. Les erreurs s'affichent dans le fil, en clair.

#[cfg(feature = "ia")]
use std::path::PathBuf;
#[cfg(feature = "ia")]
use std::sync::Arc;
#[cfg(feature = "ia")]
use std::sync::atomic::{AtomicBool, Ordering};
#[cfg(feature = "ia")]
use std::sync::mpsc::{self, Receiver, TryRecvError};

#[cfg(feature = "ia")]
use iced::keyboard::{Key, key::Named};
#[cfg(feature = "ia")]
use iced::widget::{Space, button, column, container, row, scrollable, text, text_input};
#[cfg(feature = "ia")]
use iced::{Alignment, Background, Border, Color, Element, Length, Padding};

#[cfg(feature = "ia")]
use crate::colors::*;
#[cfg(feature = "ia")]
use crate::editor::{Action, Binding, Content, KeyPress, Status, Style, TextEditor};
#[cfg(feature = "ia")]
use super::{ChatSettings, Engrenage, Evenement, Fin, KeyStore, Provider, Requete, SystemKeyStore, Tour, executer, requete};

/// Les niveaux d'effort de Claude proposes dans les reglages.
#[cfg(feature = "ia")]
const EFFORTS: [&str; 5] = ["low", "medium", "high", "xhigh", "max"];

/// Un message de l'interface de la discussion.
#[cfg(feature = "ia")]
#[derive(Debug, Clone)]
pub(crate) enum ChatMsg {
    Saisie(Action),
    /// Selection dans une bulle (lecture seule).
    Bulle(usize, Action),
    Envoyer,
    Arreter,
    Nouvelle,
    Reglages(bool),
    Fournisseur(Provider),
    Modele(String),
    Effort(String),
    Cle(String),
    EnregistrerCle,
    EffacerCle,
    Tester,
}

#[cfg(feature = "ia")]
impl ChatMsg {
    /// Il faut le `system` de l'application pour le traiter.
    pub(crate) fn veut_system(&self) -> bool {
        matches!(self, ChatMsg::Envoyer | ChatMsg::Tester)
    }
}

/// Un message affiche.
#[cfg(feature = "ia")]
struct Bulle {
    utilisateur: bool,
    texte: String,
    /// Le texte, selectionnable.
    contenu: Content,
    /// Une remarque sous le texte (erreur, refus, reponse tronquee) ; `true` : une erreur.
    note: Option<(String, bool)>,
}

/// Une reponse qui arrive.
#[cfg(feature = "ia")]
struct EnCours {
    recu: Receiver<Evenement>,
    arret: Arc<AtomicBool>,
    /// La bulle qui recoit le texte.
    bulle: usize,
    /// La longueur de l'historique avant le message envoye (pour l'en retirer
    /// si la reponse echoue : l'historique reste en alternance).
    tours: usize,
}

/// Lance la requete dans un fil de fond.
#[cfg(feature = "ia")]
fn lancer(req: Requete) -> (Receiver<Evenement>, Arc<AtomicBool>) {
    let (envoi, recu) = mpsc::channel();
    let arret = Arc::new(AtomicBool::new(false));
    let a = arret.clone();
    std::thread::spawn(move || executer(req, a, envoi));
    (recu, arret)
}

/// Une bulle, sans note.
#[cfg(feature = "ia")]
fn bulle(utilisateur: bool, texte: &str) -> Bulle {
    Bulle { utilisateur, texte: texte.to_owned(), contenu: Content::with_text(texte), note: None }
}

/// Un petit bouton plat.
#[cfg(feature = "ia")]
fn petit<'a>(libelle: &str, message: Option<ChatMsg>) -> Element<'a, ChatMsg> {
    let actif = message.is_some();
    button(text(libelle.to_owned()).size(12))
        .padding([3, 8])
        .style(move |_, statut| button::Style {
            background: Some(Background::Color(match statut {
                button::Status::Hovered if actif => MENU_BG_HOVER,
                _ => MENU_BG,
            })),
            text_color: if actif { TEXT } else { TEXT_MUTED },
            border: Border { color: BORDER, width: 1.0, radius: 4.0.into() },
            ..Default::default()
        })
        .on_press_maybe(message)
        .into()
}

/// Le bouton des reglages : un engrenage dessine, allume quand ils sont ouverts.
#[cfg(feature = "ia")]
fn engrenage<'a>(ouverts: bool) -> Element<'a, ChatMsg> {
    let icone = iced::widget::canvas(Engrenage { couleur: if ouverts { Color::WHITE } else { TEXT } }).width(14).height(14);
    button(icone)
        .padding([4, 6])
        .style(move |_, statut| button::Style {
            background: Some(Background::Color(if ouverts {
                SELECTION
            } else if statut == button::Status::Hovered {
                MENU_BG_HOVER
            } else {
                MENU_BG
            })),
            border: Border { color: BORDER, width: 1.0, radius: 4.0.into() },
            ..Default::default()
        })
        .on_press(ChatMsg::Reglages(!ouverts))
        .into()
}

/// Un bouton de choix (fournisseur, effort) : allume s'il est choisi.
#[cfg(feature = "ia")]
fn choix<'a>(libelle: &str, choisi: bool, message: ChatMsg) -> Element<'a, ChatMsg> {
    button(text(libelle.to_owned()).size(12))
        .padding([3, 10])
        .style(move |_, statut| button::Style {
            background: Some(Background::Color(if choisi {
                SELECTION
            } else if statut == button::Status::Hovered {
                MENU_BG_HOVER
            } else {
                MENU_BG
            })),
            text_color: if choisi { Color::WHITE } else { TEXT },
            border: Border { color: BORDER, width: 1.0, radius: 4.0.into() },
            ..Default::default()
        })
        .on_press(message)
        .into()
}

/// Une ligne de reglage : libelle a gauche, le reste a droite.
#[cfg(feature = "ia")]
fn reglage<'a>(libelle: &str, contenu: impl Into<Element<'a, ChatMsg>>) -> Element<'a, ChatMsg> {
    row![text(libelle.to_owned()).size(12).color(TEXT_SECONDARY).width(80), contenu.into()].spacing(8).align_y(Alignment::Center).into()
}

#[cfg(feature = "ia")]
pub class Chat {
    reglages: ChatSettings,
    fichier: Option<PathBuf>,
    coffre: Box<dyn KeyStore>,
    fil: Vec<Bulle>,
    historique: Vec<Tour>,
    saisie: Content,
    en_cours: Option<EnCours>,
    /// Le bouton « Tester » des reglages.
    essai: Option<EnCours>,
    ouverts: bool,
    cle_saisie: String,
    /// La cle du fournisseur choisi est dans le coffre (lu a l'ouverture des reglages).
    cle_presente: Option<Result<bool, String>>,
    /// Le resultat d'un test ou d'un enregistrement ; `true` : une erreur.
    message_reglages: Option<(String, bool)>,
    max_tokens: u32,

    /// Une discussion vide : Claude, `claude-opus-5-5`, effort `medium`,
    /// cle dans le coffre du systeme.
    pub fn new() -> Self {
        Chat {
            reglages: ChatSettings::new(),
            fichier: None,
            coffre: Box::new(SystemKeyStore::new()),
            fil: vec![],
            historique: vec![],
            saisie: Content::new(),
            en_cours: None,
            essai: None,
            ouverts: false,
            cle_saisie: String::new(),
            cle_presente: None,
            message_reglages: None,
            max_tokens: 64000,
        }
    }

    /// Lit les reglages de `path` (fournisseur, modele, effort, adresse ;
    /// jamais la cle) et les y ecrit a chaque changement.
    pub fn with_settings_file(mut self, path: impl Into<PathBuf>) -> Self {
        let path = path.into();
        if let Some(s) = ChatSettings::load(&path) {
            self.reglages = s;
        }
        self.fichier = Some(path);
        self
    }

    /// Un autre coffre de cles que celui du systeme.
    pub fn with_key_store(mut self, store: impl KeyStore + 'static) -> Self {
        self.coffre = Box::new(store);
        self.cle_presente = None;
        self
    }

    pub fn settings(&self) -> &ChatSettings {
        &self.reglages
    }

    pub fn set_settings(&mut self, settings: ChatSettings) {
        self.reglages = settings;
        self.cle_presente = None;
        self.sauver();
    }

    /// La longueur maximale d'une reponse, en jetons (64000 par defaut).
    pub fn set_max_tokens(&mut self, max_tokens: u32) {
        self.max_tokens = max_tokens;
    }

    /// Une reponse (ou un test) arrive.
    pub fn busy(&self) -> bool {
        self.en_cours.is_some() || self.essai.is_some()
    }

    /// Les messages affiches : (de l'utilisateur, texte).
    pub fn messages(&self) -> Vec<(bool, &str)> {
        self.fil.iter().map(|b| (b.utilisateur, b.texte.as_str())).collect()
    }

    /// La remarque sous le dernier message (erreur, refus...), s'il y en a une.
    pub fn last_note(&self) -> Option<&str> {
        self.fil.last().and_then(|b| b.note.as_ref()).map(|(n, _)| n.as_str())
    }

    /// Envoie `texte`, avec le `system` de l'application (vide : aucun).
    /// Rend `false` s'il n'est pas parti (une reponse arrive deja, pas de
    /// cle, pas de modele : dit dans le fil).
    pub fn send(&mut self, texte: &str, system: &str) -> bool {
        if self.en_cours.is_some() || texte.trim().is_empty() {
            return false;
        }
        let fournisseur = self.reglages.provider;
        let cle = match self.coffre.get(fournisseur) {
            Ok(Some(k)) if !k.trim().is_empty() => k,
            Ok(_) => {
                self.refuser(texte, format!("Aucune clé API pour {} : enregistrez-la dans les réglages (engrenage).", fournisseur.label()));
                self.ouvrir_reglages();
                return false;
            }
            Err(e) => {
                self.refuser(texte, e);
                return false;
            }
        };
        if self.reglages.model().trim().is_empty() {
            self.refuser(texte, format!("Indiquez le modèle de {} dans les réglages (engrenage).", fournisseur.label()));
            self.ouvrir_reglages();
            return false;
        }
        let tours = self.historique.len();
        self.historique.push(Tour::texte(true, texte));
        let (recu, arret) = lancer(requete(&self.reglages, &cle, system, &self.historique, self.max_tokens));
        self.fil.push(bulle(true, texte));
        self.fil.push(bulle(false, ""));
        self.en_cours = Some(EnCours { recu, arret, bulle: self.fil.len() - 1, tours });
        true
    }

    /// Le message n'est pas parti : il s'affiche, avec la raison.
    fn refuser(&mut self, texte: &str, raison: String) {
        self.fil.push(bulle(true, texte));
        let mut b = bulle(false, "");
        b.note = Some((raison, true));
        self.fil.push(b);
    }

    /// Arrete la reponse en cours (la connexion est coupee) ; ce qui est
    /// arrive reste affiche, mais ne part pas dans l'historique.
    pub fn stop(&mut self) {
        if let Some(c) = self.en_cours.take() {
            c.arret.store(true, Ordering::Relaxed);
            self.historique.truncate(c.tours);
            if let Some(b) = self.fil.get_mut(c.bulle) {
                b.note = Some(("Arrêté.".into(), false));
            }
        }
    }

    /// Une nouvelle discussion : le fil et l'historique sont vides.
    pub fn clear(&mut self) {
        self.stop();
        self.fil.clear();
        self.historique.clear();
    }

    /// Releve ce qui est arrive ; rend `true` si l'affichage change.
    pub fn poll(&mut self) -> bool {
        let mut change = false;
        if let Some(e) = self.essai.take() {
            match e.recu.try_recv() {
                Ok(Evenement::Fin { .. }) => self.message_reglages = Some(("OK : la clé et le modèle répondent.".into(), false)),
                Ok(Evenement::Erreur(m)) => self.message_reglages = Some((m, true)),
                Err(TryRecvError::Disconnected) => self.message_reglages = Some(("La connexion a été coupée.".into(), true)),
                Ok(Evenement::Texte(_)) | Err(TryRecvError::Empty) => self.essai = Some(e),
            }
            change |= self.essai.is_none();
        }
        let Some(c) = self.en_cours.take() else { return change };
        let mut ajout = String::new();
        let fin = loop {
            match c.recu.try_recv() {
                Ok(Evenement::Texte(t)) => ajout.push_str(&t),
                Ok(Evenement::Fin { fin, blocs }) => break Some(Ok((fin, blocs))),
                Ok(Evenement::Erreur(m)) => break Some(Err(m)),
                Err(TryRecvError::Empty) => break None,
                Err(TryRecvError::Disconnected) => break Some(Err("La connexion a été coupée.".into())),
            }
        };
        let Some(b) = self.fil.get_mut(c.bulle) else { return change };
        if !ajout.is_empty() {
            b.texte.push_str(&ajout);
            b.contenu = Content::with_text(&b.texte);
            change = true;
        }
        match fin {
            None => {
                self.en_cours = Some(c);
                return change;
            }
            Some(Ok((Fin::Refus, _))) => {
                // Une reponse refusee en cours de route ne compte pas.
                b.texte.clear();
                b.contenu = Content::new();
                b.note = Some(("L'IA a refusé de répondre.".into(), true));
                self.historique.truncate(c.tours);
            }
            Some(Ok((_, blocs))) if blocs.is_empty() => {
                b.note = Some(("Réponse vide.".into(), true));
                self.historique.truncate(c.tours);
            }
            Some(Ok((fin, blocs))) => {
                if fin == Fin::Tronquee {
                    b.note = Some(("Réponse tronquée : la limite de longueur est atteinte.".into(), false));
                }
                self.historique.push(Tour { utilisateur: false, blocs });
            }
            Some(Err(m)) => {
                b.note = Some((m, true));
                self.historique.truncate(c.tours);
            }
        }
        true
    }

    fn sauver(&self) {
        if let Some(f) = &self.fichier {
            let _ = self.reglages.save(f);
        }
    }

    fn ouvrir_reglages(&mut self) {
        self.ouverts = true;
        self.verifier_cle();
    }

    fn verifier_cle(&mut self) {
        self.cle_presente = Some(self.coffre.get(self.reglages.provider).map(|k| k.is_some_and(|k| !k.trim().is_empty())));
    }

    /// Une petite requete : la cle et le modele repondent-ils ?
    fn tester(&mut self, system: &str) {
        if self.essai.is_some() {
            return;
        }
        let cle = match self.coffre.get(self.reglages.provider) {
            Ok(Some(k)) if !k.trim().is_empty() => k,
            Ok(_) => {
                self.message_reglages = Some(("Aucune clé enregistrée.".into(), true));
                return;
            }
            Err(e) => {
                self.message_reglages = Some((e, true));
                return;
            }
        };
        let mut reglages = self.reglages.clone();
        if reglages.provider == Provider::Claude {
            reglages.effort = "low".into();
        }
        let tour = [Tour::texte(true, "Réponds seulement : OK.")];
        let (recu, arret) = lancer(requete(&reglages, &cle, system, &tour, 1024));
        self.essai = Some(EnCours { recu, arret, bulle: 0, tours: 0 });
        self.message_reglages = Some(("Test en cours…".into(), false));
    }

    pub(crate) fn update(&mut self, m: ChatMsg, system: Option<String>) {
        let system = system.unwrap_or_default();
        match m {
            ChatMsg::Saisie(a) => self.saisie.perform(a),
            ChatMsg::Bulle(i, a) => {
                // Lecture seule : selectionner, copier, pas modifier.
                if !a.is_edit()
                    && let Some(b) = self.fil.get_mut(i)
                {
                    b.contenu.perform(a);
                }
            }
            ChatMsg::Envoyer => {
                let texte = self.saisie.text().trim().to_owned();
                if self.send(&texte, &system) {
                    self.saisie = Content::new();
                }
            }
            ChatMsg::Arreter => self.stop(),
            ChatMsg::Nouvelle => self.clear(),
            ChatMsg::Reglages(ouverts) => {
                self.ouverts = ouverts;
                self.message_reglages = None;
                if ouverts {
                    self.verifier_cle();
                }
            }
            ChatMsg::Fournisseur(p) => {
                self.reglages.provider = p;
                self.message_reglages = None;
                self.sauver();
                self.verifier_cle();
            }
            ChatMsg::Modele(m) => {
                match self.reglages.provider {
                    Provider::Claude => self.reglages.claude_model = m,
                    Provider::ChatGpt => self.reglages.chatgpt_model = m,
                }
                self.sauver();
            }
            ChatMsg::Effort(e) => {
                self.reglages.effort = e;
                self.sauver();
            }
            ChatMsg::Cle(c) => self.cle_saisie = c,
            ChatMsg::EnregistrerCle => {
                let cle = self.cle_saisie.trim().to_owned();
                if !cle.is_empty() {
                    self.message_reglages = Some(match self.coffre.set(self.reglages.provider, &cle) {
                        Ok(()) => ("Clé enregistrée dans le coffre de Windows.".into(), false),
                        Err(e) => (e, true),
                    });
                    self.cle_saisie.clear();
                    self.verifier_cle();
                }
            }
            ChatMsg::EffacerCle => {
                self.message_reglages = Some(match self.coffre.delete(self.reglages.provider) {
                    Ok(()) => ("Clé effacée.".into(), false),
                    Err(e) => (e, true),
                });
                self.verifier_cle();
            }
            ChatMsg::Tester => self.tester(&system),
        }
    }

    fn vue_reglages(&self) -> Element<'_, ChatMsg> {
        let r = &self.reglages;
        let fournisseurs = row![
            choix("Claude", r.provider == Provider::Claude, ChatMsg::Fournisseur(Provider::Claude)),
            choix("ChatGPT", r.provider == Provider::ChatGpt, ChatMsg::Fournisseur(Provider::ChatGpt)),
        ]
        .spacing(4);
        let indication = match r.provider {
            Provider::Claude => "claude-opus-5-5",
            Provider::ChatGpt => "nom du modèle",
        };
        let modele = text_input(indication, r.model()).size(12).padding(4).on_input(ChatMsg::Modele);
        let mut page = column![reglage("Fournisseur", fournisseurs), reglage("Modèle", modele)].spacing(8);
        if r.provider == Provider::Claude {
            let efforts = row(EFFORTS.iter().map(|e| choix(e, r.effort == *e, ChatMsg::Effort((*e).to_owned())))).spacing(4);
            page = page.push(reglage("Effort", efforts));
        }
        let cle = text_input("coller la clé ici", &self.cle_saisie).size(12).padding(4).secure(true).on_input(ChatMsg::Cle).on_submit(ChatMsg::EnregistrerCle);
        let enregistrer = petit("Enregistrer", (!self.cle_saisie.trim().is_empty()).then_some(ChatMsg::EnregistrerCle));
        page = page.push(reglage("Clé API", row![cle, enregistrer].spacing(6).align_y(Alignment::Center)));
        let (etat, couleur, presente) = match &self.cle_presente {
            Some(Ok(true)) => ("enregistrée".to_owned(), GREEN, true),
            Some(Ok(false)) | None => ("absente".to_owned(), ORANGE, false),
            Some(Err(e)) => (e.clone(), RED, false),
        };
        let mut ligne = row![text(etat).size(12).color(couleur)].spacing(8).align_y(Alignment::Center);
        if presente {
            ligne = ligne.push(petit("Effacer", Some(ChatMsg::EffacerCle)));
        }
        ligne = ligne.push(petit("Tester", (presente && self.essai.is_none()).then_some(ChatMsg::Tester)));
        page = page.push(reglage("", ligne));
        if let Some((m, erreur)) = &self.message_reglages {
            page = page.push(text(m.clone()).size(12).color(if *erreur { RED } else { TEXT_SECONDARY }));
        }
        container(page)
            .padding(10)
            .width(Length::Fill)
            .style(|_| container::Style { background: Some(POPUP_BG.into()), border: Border { color: BORDER, width: 1.0, radius: 6.0.into() }, ..Default::default() })
            .into()
    }

    fn vue_bulle<'a>(i: usize, b: &'a Bulle) -> Element<'a, ChatMsg> {
        let fond = if b.utilisateur { Color::from_rgb(0.20, 0.30, 0.45) } else { MENU_BG };
        let mut contenu = column![].spacing(4);
        if !b.texte.is_empty() {
            let corps = TextEditor::new(&b.contenu)
                .line_numbers(false)
                .padding(Padding::from([6, 10]))
                .size(13)
                .on_action(move |a| ChatMsg::Bulle(i, a))
                .style(move |_, _| Style {
                    background: Background::Color(fond),
                    border: Border { radius: 8.0.into(), ..Default::default() },
                    icon: TEXT,
                    placeholder: TEXT_MUTED,
                    value: TEXT,
                    selection: SELECTION,
                });
            contenu = contenu.push(corps);
        } else if b.note.is_none() {
            contenu = contenu.push(text("…").size(13).color(TEXT_SECONDARY));
        }
        if let Some((note, erreur)) = &b.note {
            contenu = contenu.push(text(note.clone()).size(12).color(if *erreur { RED } else { ORANGE }));
        }
        let contenu = container(contenu).width(Length::FillPortion(4));
        let marge = Space::with_width(Length::FillPortion(1));
        if b.utilisateur { row![marge, contenu].into() } else { row![contenu, marge].into() }
    }

    pub(crate) fn view(&self) -> Element<'_, ChatMsg> {
        let modele = if self.reglages.model().is_empty() { "modèle à choisir" } else { self.reglages.model() };
        let entete = row![
            text(format!("{} · {modele}", self.reglages.provider.label())).size(12).color(TEXT_SECONDARY),
            Space::with_width(Length::Fill),
            petit("Nouvelle discussion", (!self.fil.is_empty()).then_some(ChatMsg::Nouvelle)),
            engrenage(self.ouverts),
        ]
        .spacing(6)
        .align_y(Alignment::Center);
        let mut page = column![entete].spacing(8).padding(8);
        if self.ouverts {
            page = page.push(self.vue_reglages());
        }
        let fil: Element<'_, ChatMsg> = if self.fil.is_empty() {
            container(text("Posez une question à l'IA. Entrée envoie, Maj+Entrée va à la ligne.").size(12).color(TEXT_MUTED)).center(Length::Fill).into()
        } else {
            let bulles: Vec<Element<'_, ChatMsg>> = self.fil.iter().enumerate().map(|(i, b)| Self::vue_bulle(i, b)).collect();
            scrollable(column(bulles).spacing(8).padding(Padding { right: 12.0, ..Padding::ZERO })).anchor_bottom().height(Length::Fill).into()
        };
        page = page.push(container(fil).height(Length::Fill));
        if self.en_cours.is_some() {
            page = page.push(row![text("L'IA répond…").size(12).color(TEXT_SECONDARY), Space::with_width(Length::Fill), petit("Arrêter", Some(ChatMsg::Arreter))].align_y(Alignment::Center));
        }
        let saisie = TextEditor::new(&self.saisie)
            .placeholder("Votre message…")
            .line_numbers(false)
            .padding(8)
            .height(80)
            .size(13)
            .on_action(ChatMsg::Saisie)
            .key_binding(|kp: KeyPress| {
                if kp.status == Status::Focused && kp.key == Key::Named(Named::Enter) && !kp.modifiers.shift() {
                    Some(Binding::Custom(ChatMsg::Envoyer))
                } else {
                    Binding::from_key_press(kp)
                }
            });
        let pret = self.en_cours.is_none() && !self.saisie.text().trim().is_empty();
        let envoyer = button(text("Envoyer").size(13)).padding([6, 12]).on_press_maybe(pret.then_some(ChatMsg::Envoyer));
        page = page.push(row![saisie, envoyer].spacing(6).align_y(Alignment::End));
        page.into()
    }
}

#[cfg(feature = "ia")]
impl Default for Chat {
    fn default() -> Self {
        Chat::new()
    }
}

#[cfg(all(test, feature = "ia"))]
mod tests {
    use super::*;
    use crate::ia::{FluxClaude, FluxOpenAi, message_d_erreur, pour_l_historique};
    use serde_json::json;
    use std::cell::RefCell;
    use std::collections::HashMap;
    use std::io::{Read, Write};

    /// Un coffre en memoire.
    #[derive(Default)]
    struct Coffre(RefCell<HashMap<&'static str, String>>);

    impl KeyStore for Coffre {
        fn get(&self, p: Provider) -> Result<Option<String>, String> {
            Ok(self.0.borrow().get(p.id()).cloned())
        }
        fn set(&self, p: Provider, k: &str) -> Result<(), String> {
            self.0.borrow_mut().insert(p.id(), k.to_owned());
            Ok(())
        }
        fn delete(&self, p: Provider) -> Result<(), String> {
            self.0.borrow_mut().remove(p.id());
            Ok(())
        }
    }

    fn lignes<F: FnMut(&str) -> Vec<Evenement>>(flux: &str, mut f: F) -> Vec<Evenement> {
        flux.lines().flat_map(&mut f).collect()
    }

    const CLAUDE: &str = r#"event: message_start
data: {"type":"message_start","message":{"id":"msg_1","model":"claude-opus-5-5"}}

event: content_block_start
data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}

data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":""}}
data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"SIG"}}
data: {"type":"content_block_stop","index":0}
data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}
data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Bon"}}
data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"jour"}}
data: {"type":"content_block_stop","index":1}
event: message_delta
data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":3}}
data: {"type":"message_stop"}
"#;

    #[test]
    fn flux_claude_texte_reflexion_signee_et_fin() {
        let mut f = FluxClaude::new();
        let e = lignes(CLAUDE, |l| f.ligne(l));
        assert_eq!(e[..2], [Evenement::Texte("Bon".into()), Evenement::Texte("jour".into())]);
        let Evenement::Fin { fin, blocs } = &e[2] else { panic!("{e:?}") };
        assert_eq!(*fin, Fin::Complete);
        assert_eq!(blocs, &vec![json!({"type":"thinking","thinking":"","signature":"SIG"}), json!({"type":"text","text":"Bonjour"})]);
        assert_eq!(e.len(), 3);

        // Refus, longueur, erreur dans le flux.
        let fin = |raison: &str| {
            let mut f = FluxClaude::new();
            let flux = CLAUDE.replace("end_turn", raison);
            match lignes(&flux, |l| f.ligne(l)).pop() {
                Some(Evenement::Fin { fin, .. }) => fin,
                e => panic!("{e:?}"),
            }
        };
        assert_eq!(fin("refusal"), Fin::Refus);
        assert_eq!(fin("max_tokens"), Fin::Tronquee);
        let mut f = FluxClaude::new();
        let e = f.ligne(r#"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#);
        assert_eq!(e, [Evenement::Erreur("Le service est surchargé : réessayez dans un moment.".into())]);
    }

    #[test]
    fn apres_un_repli_la_reflexion_d_avant_ne_repart_pas() {
        let blocs = vec![
            json!({"type":"thinking","thinking":"","signature":"A"}),
            json!({"type":"text","text":"Début "}),
            json!({"type":"fallback","from":{"model":"claude-opus-5-5"},"to":{"model":"claude-opus-4-8"}}),
            json!({"type":"thinking","thinking":"","signature":"B"}),
            json!({"type":"text","text":"suite"}),
            json!({"type":"text","text":""}),
        ];
        let h = pour_l_historique(blocs.clone());
        assert_eq!(h, vec![blocs[1].clone(), blocs[2].clone(), blocs[3].clone(), blocs[4].clone()]);
        // Sans repli : tout reste, sauf le texte vide.
        assert_eq!(pour_l_historique(vec![blocs[0].clone(), blocs[4].clone(), blocs[5].clone()]), vec![blocs[0].clone(), blocs[4].clone()]);
    }

    #[test]
    fn flux_openai() {
        let flux = r#"data: {"choices":[{"delta":{"role":"assistant","content":""},"finish_reason":null}]}

data: {"choices":[{"delta":{"content":"Bon"},"finish_reason":null}]}
data: {"choices":[{"delta":{"content":"jour"},"finish_reason":null}]}
data: {"choices":[{"delta":{},"finish_reason":"stop"}]}
data: [DONE]
"#;
        let mut f = FluxOpenAi::new();
        let e = lignes(flux, |l| f.ligne(l));
        assert_eq!(e[..2], [Evenement::Texte("Bon".into()), Evenement::Texte("jour".into())]);
        assert_eq!(e[2], Evenement::Fin { fin: Fin::Complete, blocs: vec![json!({"type":"text","text":"Bonjour"})] });
        let mut f = FluxOpenAi::new();
        let e = lignes(&flux.replace("\"stop\"", "\"length\""), |l| f.ligne(l));
        assert!(matches!(e.last(), Some(Evenement::Fin { fin: Fin::Tronquee, .. })));
    }

    #[test]
    fn requetes_claude_et_openai() {
        let historique = [Tour::texte(true, "Salut"), Tour { utilisateur: false, blocs: vec![json!({"type":"thinking","thinking":"","signature":"S"}), json!({"type":"text","text":"Bonjour"})] }, Tour::texte(true, "Et alors ?")];
        let r = requete(&ChatSettings::new(), "sk-1", "Tu aides.", &historique, 64000);
        assert_eq!(r.url, "https://api.anthropic.com/v1/messages");
        let entete = |nom: &str| r.entetes.iter().find(|(n, _)| *n == nom).map(|(_, v)| v.as_str());
        assert_eq!(entete("x-api-key"), Some("sk-1"));
        assert_eq!(entete("anthropic-version"), Some("2026-10-21"));
        assert_eq!(entete("anthropic-beta"), Some("server-side-fallback-2026-07-01"));
        let c = &r.corps;
        assert_eq!((c["model"].as_str(), c["max_tokens"].as_u64(), c["stream"].as_bool()), (Some("claude-opus-5-5"), Some(64000), Some(true)));
        assert_eq!((c["fallbacks"].as_str(), c["output_config"]["effort"].as_str(), c["system"].as_str()), (Some("default"), Some("medium"), Some("Tu aides.")));
        for absent in ["thinking", "temperature", "top_p", "top_k"] {
            assert!(c.get(absent).is_none(), "{absent} refuse par l'API");
        }
        let roles: Vec<_> = c["messages"].as_array().unwrap().iter().map(|m| m["role"].as_str().unwrap()).collect();
        assert_eq!(roles, ["user", "assistant", "user"]);
        assert_eq!(c["messages"][1]["content"][0]["signature"], "S", "la reflexion repart telle quelle");

        // Un modele sans repli cote serveur ; sans system ; sans effort.
        let mut s = ChatSettings::new();
        s.claude_model = "claude-haiku-5-5".into();
        s.effort.clear();
        let r = requete(&s, "sk-1", "", &historique, 100);
        assert!(r.corps.get("fallbacks").is_none() && r.corps.get("system").is_none() && r.corps.get("output_config").is_none());
        assert!(!r.entetes.iter().any(|(n, _)| *n == "anthropic-beta"));

        // ChatGPT : Bearer, system en premier message, du texte seulement.
        let mut s = ChatSettings::new();
        s.provider = Provider::ChatGpt;
        s.chatgpt_model = "un-modele".into();
        s.base_url = Some("http://127.0.0.1:9/".into());
        let r = requete(&s, "sk-2", "Tu aides.", &historique, 100);
        assert_eq!(r.url, "http://127.0.0.1:9/v1/chat/completions");
        assert!(r.entetes.contains(&("authorization", "Bearer sk-2".into())));
        assert_eq!(r.corps["messages"][0], json!({"role":"system","content":"Tu aides."}));
        assert_eq!(r.corps["messages"][2], json!({"role":"assistant","content":"Bonjour"}));
        assert_eq!(r.corps["model"], "un-modele");
    }

    #[test]
    fn erreurs_en_clair() {
        let corps = |t: &str, m: &str| json!({"type":"error","error":{"type":t,"message":m}}).to_string();
        assert!(message_d_erreur(Some(401), &corps("authentication_error", "invalid x-api-key")).starts_with("Clé API refusée"));
        assert!(message_d_erreur(Some(429), "").starts_with("Limite d'utilisation atteinte"));
        assert!(message_d_erreur(Some(529), "").starts_with("Le service est surchargé"));
        assert!(message_d_erreur(Some(503), "").contains("(503)"));
        assert_eq!(message_d_erreur(Some(400), &corps("invalid_request_error", "max_tokens: too large")), "Requête refusée par le service (max_tokens: too large)");
    }

    /// Un serveur HTTP local d'une seule reponse ; rend son adresse, et la
    /// requete recue (en-tetes et corps) a la fin.
    fn serveur(statut: &str, corps: &str, attente: std::time::Duration) -> (String, std::thread::JoinHandle<String>) {
        let ecoute = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let adresse = format!("http://{}", ecoute.local_addr().unwrap());
        let reponse = format!("HTTP/1.1 {statut}\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n{corps}");
        let fil = std::thread::spawn(move || {
            let (mut s, _) = ecoute.accept().unwrap();
            let mut recu = vec![];
            let mut tampon = [0u8; 4096];
            // Les en-tetes, puis le corps (Content-Length).
            loop {
                let n = s.read(&mut tampon).unwrap();
                recu.extend_from_slice(&tampon[..n]);
                let texte = String::from_utf8_lossy(&recu).to_string();
                if let Some(fin) = texte.find("\r\n\r\n") {
                    let longueur = texte.lines().find_map(|l| l.to_lowercase().strip_prefix("content-length:").map(|v| v.trim().parse::<usize>().unwrap_or(0))).unwrap_or(0);
                    if recu.len() >= fin + 4 + longueur {
                        break;
                    }
                }
            }
            s.write_all(reponse.as_bytes()).unwrap();
            s.flush().unwrap();
            std::thread::sleep(attente);
            String::from_utf8_lossy(&recu).to_string()
        });
        (adresse, fil)
    }

    fn discussion(adresse: &str) -> Chat {
        let coffre = Coffre::default();
        coffre.set(Provider::Claude, "sk-test").unwrap();
        let mut chat = Chat::new().with_key_store(coffre);
        let mut s = ChatSettings::new();
        s.base_url = Some(adresse.to_owned());
        chat.set_settings(s);
        chat
    }

    fn attendre(chat: &mut Chat) {
        let debut = std::time::Instant::now();
        while chat.busy() {
            chat.poll();
            assert!(debut.elapsed().as_secs() < 10, "pas de fin");
            std::thread::sleep(std::time::Duration::from_millis(10));
        }
    }

    fn adresse(chat: &mut Chat, a: String) {
        let mut s = chat.settings().clone();
        s.base_url = Some(a);
        chat.set_settings(s);
    }

    #[test]
    fn une_discussion_par_un_serveur_local() {
        let (a, fil) = serveur("200 OK", CLAUDE, std::time::Duration::ZERO);
        let mut chat = discussion(&a);
        assert!(chat.send("Salut", "Tu es un test."));
        assert!(chat.busy());
        attendre(&mut chat);
        assert_eq!(chat.messages(), [(true, "Salut"), (false, "Bonjour")]);
        assert_eq!(chat.last_note(), None);
        assert_eq!(chat.historique.len(), 2);
        assert_eq!(chat.historique[1].blocs[0]["signature"], "SIG");
        let requete = fil.join().unwrap();
        assert!(requete.starts_with("POST /v1/messages "), "{requete}");
        let minuscules = requete.to_lowercase();
        assert!(minuscules.contains("x-api-key: sk-test") && minuscules.contains("anthropic-version: 2026-10-21"), "{requete}");
        assert!(requete.contains(r#""system":"Tu es un test.""#), "{requete}");

        // Cle refusee : dit dans le fil, l'historique ne bouge pas.
        let erreur = json!({"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}).to_string();
        let (a, _) = serveur("401 Unauthorized", &erreur, std::time::Duration::ZERO);
        adresse(&mut chat, a);
        assert!(chat.send("Encore ?", ""));
        attendre(&mut chat);
        assert!(chat.last_note().unwrap().starts_with("Clé API refusée"), "{:?}", chat.last_note());
        assert_eq!(chat.historique.len(), 2);

        // Refus en cours de reponse : le texte recu s'efface, rien dans l'historique.
        let (a, _) = serveur("200 OK", &CLAUDE.replace("end_turn", "refusal"), std::time::Duration::ZERO);
        adresse(&mut chat, a);
        chat.send("Et ça ?", "");
        attendre(&mut chat);
        assert_eq!(chat.messages().last(), Some(&(false, "")));
        assert_eq!(chat.last_note(), Some("L'IA a refusé de répondre."));
        assert_eq!(chat.historique.len(), 2);

        // Reseau absent.
        adresse(&mut chat, "http://127.0.0.1:9".into());
        chat.send("Il y a quelqu'un ?", "");
        attendre(&mut chat);
        assert!(chat.last_note().unwrap().starts_with("Réseau indisponible"), "{:?}", chat.last_note());

        // Nouvelle discussion.
        chat.clear();
        assert!(chat.messages().is_empty() && chat.historique.is_empty());
    }

    #[test]
    fn arreter_coupe_la_reponse_et_sans_cle_on_le_dit() {
        // Le debut d'une reponse, puis le serveur se tait.
        let debut: String = CLAUDE.lines().take(11).map(|l| format!("{l}\n")).collect();
        let (a, _) = serveur("200 OK", &debut, std::time::Duration::from_secs(3));
        let mut chat = discussion(&a);
        chat.send("Salut", "");
        let t = std::time::Instant::now();
        while chat.messages()[1].1 != "Bon" {
            chat.poll();
            assert!(t.elapsed().as_secs() < 5);
            std::thread::sleep(std::time::Duration::from_millis(10));
        }
        chat.stop();
        assert!(!chat.busy());
        assert_eq!(chat.last_note(), Some("Arrêté."));
        assert!(chat.historique.is_empty());

        // Sans cle : le message reste affiche, les reglages s'ouvrent.
        let mut chat = Chat::new().with_key_store(Coffre::default());
        assert!(!chat.send("Salut", ""));
        assert!(chat.last_note().unwrap().starts_with("Aucune clé API pour Claude"));
        assert!(chat.ouverts && !chat.busy());
        // Enregistrer la cle par les reglages.
        chat.update(ChatMsg::Cle("sk-nouvelle".into()), None);
        chat.update(ChatMsg::EnregistrerCle, None);
        assert_eq!(chat.coffre.get(Provider::Claude), Ok(Some("sk-nouvelle".into())));
        assert_eq!(chat.cle_presente, Some(Ok(true)));
        assert!(chat.cle_saisie.is_empty(), "la cle ne reste pas dans l'interface");
    }

    #[test]
    fn reglages_dans_un_fichier_sans_la_cle() {
        let dossier = std::env::temp_dir().join(format!("rust_ui_ia_{}", std::process::id()));
        let fichier = dossier.join("ia.json");
        let mut chat = Chat::new().with_key_store(Coffre::default()).with_settings_file(&fichier);
        chat.update(ChatMsg::Fournisseur(Provider::ChatGpt), None);
        chat.update(ChatMsg::Modele("un-modele".into()), None);
        chat.update(ChatMsg::Cle("sk-secret".into()), None);
        chat.update(ChatMsg::EnregistrerCle, None);
        let lu = Chat::new().with_key_store(Coffre::default()).with_settings_file(&fichier);
        assert_eq!((lu.settings().provider, lu.settings().model()), (Provider::ChatGpt, "un-modele"));
        assert!(!std::fs::read_to_string(&fichier).unwrap().contains("sk-secret"));
        let _ = std::fs::remove_dir_all(dossier);
    }

    /// Par la fenetre : Entree envoie (avec le `system` de l'application),
    /// la sonde releve la reponse, rien ne passe par `around_actions`.
    #[test]
    fn par_la_fenetre() {
        use crate::screens::{Moteur, Msg, Payload};
        use crate::{Panel, Window};
        struct Doc {
            chat: Chat,
            code: String,
            actions: u32,
        }
        let (a, fil) = serveur("200 OK", CLAUDE, std::time::Duration::ZERO);
        let mut w = Window::new("Essai", 600.0, 500.0);
        w.add_screen("ia").add_panel(|_, p: &mut Panel<Doc>, d: &Doc| p.add_chat(&d.chat, |d: &mut Doc| &mut d.chat, |d: &Doc| format!("Le code : {}", d.code)));
        w.around_actions(|d: &mut Doc, f| {
            d.actions += 1;
            f(d)
        });
        let mut m = Moteur::new(w, Doc { chat: discussion(&a), code: "cube(1);".into(), actions: 0 });
        let msg = |c: ChatMsg| Msg::Direct(0, Payload(std::sync::Arc::new(c)));
        let _ = m.vue();
        let _ = m.mise_a_jour(msg(ChatMsg::Saisie(Action::Edit(crate::editor::Edit::Paste(std::sync::Arc::new("Salut".into()))))));
        let _ = m.vue();
        let _ = m.mise_a_jour(msg(ChatMsg::Envoyer));
        assert!(m.doc.chat.busy());
        assert!(m.doc.chat.saisie.text().trim().is_empty(), "la saisie se vide");
        let t = std::time::Instant::now();
        while m.doc.chat.busy() {
            let _ = m.vue();
            let _ = m.mise_a_jour(Msg::Sondes);
            assert!(t.elapsed().as_secs() < 10);
            std::thread::sleep(std::time::Duration::from_millis(10));
        }
        assert_eq!(m.doc.chat.messages(), [(true, "Salut"), (false, "Bonjour")]);
        assert_eq!(m.doc.actions, 0);
        assert!(fil.join().unwrap().contains(r#""system":"Le code : cube(1);""#));
    }

    /// RUSTUI_CAPTURE=dossier : la discussion en PNG, reglages fermes et ouverts.
    #[cfg(feature = "testing")]
    #[test]
    fn rendu_de_la_discussion() {
        let mut chat = Chat::new().with_key_store(Coffre::default());
        chat.fil.push(bulle(true, "Peux-tu arrondir les arêtes du cube ?"));
        chat.fil.push(bulle(false, "Oui : remplace cube(10) par minkowski() { cube(9); sphere(0.5); }. Les arêtes auront un rayon de 0,5 mm, et le cube garde 10 mm de côté."));
        chat.fil.push(bulle(true, "Et en plus rapide ?"));
        let mut b = bulle(false, "");
        b.note = Some(("Limite d'utilisation atteinte : réessayez dans un moment.".into(), true));
        chat.fil.push(b);
        for (nom, ouverts) in [("ia_discussion", false), ("ia_reglages", true)] {
            chat.ouverts = ouverts;
            chat.cle_presente = Some(Ok(ouverts));
            let image = crate::testing::capture::rendre(&chat.view(), 520, 640);
            if let Some(d) = std::env::var_os("RUSTUI_CAPTURE") {
                image.save_png(std::path::Path::new(&d).join(format!("{nom}.png"))).unwrap();
            }
        }
    }
}
