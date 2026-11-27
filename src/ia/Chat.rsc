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
use super::{journal, Activite, ChatSettings, Engrenage, Marque, Evenement, Fin, KeyStore, Provider, Requete, SystemKeyStore, Tour, Usage, executer, requete};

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
    /// Les prix du modele, en dollars par million de jetons (saisie).
    PrixEntree(String),
    PrixSortie(String),
    /// La devise d'affichage et son taux (1 $ = taux devise).
    Devise(String),
    Taux(String),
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

/// Une note locale dans le fil (`Chat::add_note`) : jamais envoyee a l'IA.
#[cfg(feature = "ia")]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NoteKind {
    Info,
    /// En vert, avec une coche dessinee.
    Success,
    /// En rouge, avec une croix dessinee.
    Error,
}

/// Qui a ecrit une ligne du fil.
#[cfg(feature = "ia")]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Genre {
    Utilisateur,
    /// Un message envoye par l'application (`send_hidden`) : en petit, en gris.
    Application,
    Ia,
    Note(NoteKind),
}

/// Un message affiche.
#[cfg(feature = "ia")]
struct Bulle {
    genre: Genre,
    /// Le texte brut (historique, `messages`, journal).
    texte: String,
    /// Le texte affiche (passe par le filtre d'affichage pour l'IA).
    vu: String,
    /// Le texte affiche, selectionnable.
    contenu: Content,
    /// Une remarque sous le texte (erreur, refus, reponse tronquee) ; `true` : une erreur.
    note: Option<(String, bool)>,
}

/// Le filtre d'affichage du texte de l'IA (`with_display_filter`).
#[cfg(feature = "ia")]
type Filtre = Box<dyn Fn(&str) -> String>;

/// Le texte affiche d'une bulle suit son texte brut (filtre pour l'IA).
#[cfg(feature = "ia")]
fn montrer(filtre: &Option<Filtre>, b: &mut Bulle) {
    b.vu = match (filtre, b.genre) {
        (Some(f), Genre::Ia) => f(&b.texte),
        _ => b.texte.clone(),
    };
    b.contenu = Content::with_text(&b.vu);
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
    /// Les jetons de la reponse jusqu'ici, et le modele qui repond.
    usage: Usage,
    modele: String,
    /// Le moment de l'envoi (duree de la reponse, au journal).
    debut: std::time::Instant,
    /// Ce que fait l'IA, et l'image de l'animation deja montree.
    phase: Phase,
    image: u64,
}

/// Ce que fait l'IA pendant une reponse.
#[cfg(feature = "ia")]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Phase {
    /// Rien n'est encore arrive (ChatGPT reflechit sans le dire).
    Attente,
    /// Un bloc de reflexion (Claude).
    Reflexion,
    /// Un appel d'outil.
    Outil,
    /// Le texte arrive.
    Ecriture,
}

/// Les images de l'animation, par seconde (environ).
#[cfg(feature = "ia")]
const IMAGE_MS: u128 = 300;

/// Une duree lisible : « 12 s », « 1 min 05 s », « 1 h 02 min ».
#[cfg(feature = "ia")]
pub(crate) fn duree(secondes: u64) -> String {
    match secondes {
        0..60 => format!("{secondes} s"),
        60..3600 => format!("{} min {:02} s", secondes / 60, secondes % 60),
        _ => format!("{} h {:02} min", secondes / 3600, secondes / 60 % 60),
    }
}

/// Le texte de l'indicateur : ce que fait l'IA, et depuis combien de temps.
#[cfg(feature = "ia")]
pub(crate) fn indicateur(phase: Phase, secondes: u64) -> String {
    let quoi = match phase {
        Phase::Attente | Phase::Reflexion => "L'IA réfléchit…",
        Phase::Outil => "L'IA travaille…",
        Phase::Ecriture => "L'IA écrit…",
    };
    format!("{quoi} {}", duree(secondes))
}

/// Trois points qui s'allument l'un apres l'autre (dessines : pas de glyphe).
#[cfg(feature = "ia")]
fn points<'a>(image: u64) -> Element<'a, ChatMsg> {
    let point = |k: u64| {
        let allume = image % 3 == k;
        container(Space::new().width(6).height(6)).style(move |_| container::Style {
            background: Some(Background::Color(if allume { LINK } else { TEXT_MUTED })),
            border: Border { radius: 3.0.into(), ..Default::default() },
            ..Default::default()
        })
    };
    row![point(0), point(1), point(2)].spacing(4).align_y(Alignment::Center).into()
}

/// Un identifiant de discussion pour le journal : l'heure, et de quoi
/// distinguer deux discussions ouvertes dans la meme seconde.
#[cfg(feature = "ia")]
fn nouvel_id() -> String {
    let (_, heure) = journal::maintenant();
    let n = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.subsec_nanos()).unwrap_or(0);
    format!("{}-{:05x}", heure[..19].replace(['-', ':'], ""), n % 0x10_0000)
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
fn bulle(genre: Genre, texte: &str) -> Bulle {
    Bulle { genre, texte: texte.to_owned(), vu: texte.to_owned(), contenu: Content::with_text(texte), note: None }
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

/// La hauteur de l'en-tete : celle d'un bouton image de 20 pixels (marges de 4).
#[cfg(feature = "ia")]
const ENTETE: f32 = 28.0;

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
    /// Le filtre d'affichage du texte de l'IA (`with_display_filter`).
    filtre: Option<Filtre>,
    /// Les jetons de chaque reponse (et le modele qui l'a donnee), sans prix :
    /// le cout se calcule a l'affichage, aux prix du moment (un prix saisi
    /// apres coup compte tout de suite). La discussion, et la session (toutes
    /// discussions confondues, tests des reglages compris).
    discussion: Vec<(String, Usage)>,
    session: Vec<(String, Usage)>,
    /// La devise et le taux en cours de saisie (reglages).
    devise_saisie: (String, String),
    /// Les prix d'entree et de sortie en cours de saisie (reglages).
    prix_saisie: (String, String),
    /// Le dossier du journal des echanges (`with_log_dir`) ; `None` : aucun.
    journal: Option<PathBuf>,
    /// L'identifiant de la discussion dans le journal (nouveau a chaque
    /// « Nouvelle discussion »).
    id_discussion: String,
    /// Fournisseur, modele et effort deja ecrits dans le journal.
    reglages_journalises: Option<(Provider, String, String)>,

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
            filtre: None,
            discussion: vec![],
            session: vec![],
            devise_saisie: (String::new(), String::new()),
            prix_saisie: (String::new(), String::new()),
            journal: None,
            id_discussion: nouvel_id(),
            reglages_journalises: None,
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

    /// Tient un journal de tous les echanges dans `dir` (desactive par
    /// defaut) : un fichier JSONL par jour, une ligne par evenement (`user`,
    /// `assistant`, `settings`), ecrite aussitot. Le `system` envoye y est en
    /// entier ; jamais la cle. Les tests des reglages n'y vont pas. Si
    /// l'ecriture echoue, la discussion continue.
    pub fn with_log_dir(mut self, dir: impl Into<PathBuf>) -> Self {
        self.journal = Some(dir.into());
        self
    }

    /// Ecrit une ligne au journal, s'il y en a un (une erreur est ignoree).
    fn journaliser(&self, mut ligne: serde_json::Value) {
        let Some(dossier) = &self.journal else { return };
        let (jour, heure) = journal::maintenant();
        ligne["time"] = heure.into();
        let _ = journal::ecrire(dossier, &jour, &ligne);
    }

    /// Le message envoye (avec le `system` en entier), precede des reglages
    /// s'ils ont change depuis le dernier envoi (ecrits a l'envoi, pas a
    /// chaque frappe du nom du modele).
    fn journal_envoi(&mut self, texte: &str, system: &str, genre: Genre) {
        if self.journal.is_none() {
            return;
        }
        let r = &self.reglages;
        let reglages = (r.provider, r.model().to_owned(), r.effort.clone());
        if self.reglages_journalises.as_ref() != Some(&reglages) {
            self.journaliser(serde_json::json!({ "type": "settings", "provider": r.provider.id(), "model": r.model(), "effort": r.effort }));
            self.reglages_journalises = Some(reglages);
        }
        let r = &self.reglages;
        self.journaliser(serde_json::json!({
            "type": "user", "conversation": self.id_discussion, "provider": r.provider.id(), "model": r.model(),
            "effort": r.effort, "text": texte, "system": system,
            "from": if genre == Genre::Application { "app" } else { "user" },
        }));
    }

    /// La fin d'une reponse : texte affiche, fin, erreur, jetons et cout, duree.
    fn journal_reponse(&self, c: &EnCours, fin: &str, erreur: Option<&str>) {
        if self.journal.is_none() {
            return;
        }
        let texte = self.fil.get(c.bulle).map(|b| b.texte.as_str()).unwrap_or("");
        let u = c.usage.priced(self.reglages.prices.get(&c.modele).copied());
        self.journaliser(serde_json::json!({
            "type": "assistant", "conversation": self.id_discussion, "provider": self.reglages.provider.id(), "model": c.modele,
            "text": texte, "end": fin, "error": erreur,
            "usage": {
                "input_tokens": u.input_tokens, "cache_creation_input_tokens": u.cache_creation_input_tokens,
                "cache_read_input_tokens": u.cache_read_input_tokens, "output_tokens": u.output_tokens, "cost_usd": u.cost,
            },
            "duration_ms": c.debut.elapsed().as_millis() as u64,
        }));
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

    /// Les messages, texte brut (non filtre) : (envoye a l'IA, texte). Les
    /// messages de l'application (`send_hidden`) comptent comme envoyes ;
    /// les notes locales n'y sont pas.
    pub fn messages(&self) -> Vec<(bool, &str)> {
        self.fil
            .iter()
            .filter(|b| !matches!(b.genre, Genre::Note(_)))
            .map(|b| (matches!(b.genre, Genre::Utilisateur | Genre::Application), b.texte.as_str()))
            .collect()
    }

    /// La remarque sous le dernier message (erreur, refus...), s'il y en a une.
    pub fn last_note(&self) -> Option<&str> {
        self.fil.iter().rev().find(|b| !matches!(b.genre, Genre::Note(_))).and_then(|b| b.note.as_ref()).map(|(n, _)| n.as_str())
    }

    /// Un filtre du texte de l'IA a l'affichage, pendant le flux comme a la
    /// fin (par exemple : retirer les blocs de code que l'application
    /// applique elle-meme). L'historique envoye a l'IA, `messages()` et le
    /// journal gardent le texte brut. Un texte filtre vide laisse voir
    /// l'indicateur pendant la reponse, puis plus rien.
    pub fn with_display_filter(mut self, filter: impl Fn(&str) -> String + 'static) -> Self {
        self.filtre = Some(Box::new(filter));
        for b in &mut self.fil {
            montrer(&self.filtre, b);
        }
        self
    }

    /// Une note locale apres le dernier message : une ligne en petit (en
    /// vert avec une coche pour `Success`, en rouge avec une croix pour
    /// `Error`). Jamais envoyee a l'IA, absente de `messages()`, ecrite au
    /// journal (`note`). Les glyphes ✓ et ✗ manquent dans la police : un ✓
    /// ou ✗ en tete du texte est remplace par la marque dessinee.
    pub fn add_note(&mut self, text: &str, kind: NoteKind) {
        let texte = text.trim_start_matches(['✓', '✗', '✔', '✘']).trim_start();
        self.fil.push(bulle(Genre::Note(kind), texte));
        let genre = match kind {
            NoteKind::Info => "info",
            NoteKind::Success => "success",
            NoteKind::Error => "error",
        };
        self.journaliser(serde_json::json!({ "type": "note", "conversation": self.id_discussion, "kind": genre, "text": texte }));
    }

    /// Envoie `texte` de la part de l'application (une correction
    /// automatique, par exemple) : il part a l'IA comme un message de
    /// l'utilisateur, mais s'affiche en petit et en gris.
    pub fn send_hidden(&mut self, texte: &str, system: &str) -> bool {
        self.envoyer(texte, system, Genre::Application)
    }

    /// Envoie `texte`, avec le `system` de l'application (vide : aucun).
    /// Rend `false` s'il n'est pas parti (une reponse arrive deja, pas de
    /// cle, pas de modele : dit dans le fil).
    pub fn send(&mut self, texte: &str, system: &str) -> bool {
        self.envoyer(texte, system, Genre::Utilisateur)
    }

    fn envoyer(&mut self, texte: &str, system: &str, genre: Genre) -> bool {
        if self.en_cours.is_some() || texte.trim().is_empty() {
            return false;
        }
        let fournisseur = self.reglages.provider;
        let cle = match self.coffre.get(fournisseur) {
            Ok(Some(k)) if !k.trim().is_empty() => k,
            Ok(_) => {
                self.refuser(texte, genre, format!("Aucune clé API pour {} : enregistrez-la dans les réglages (engrenage).", fournisseur.label()));
                self.ouvrir_reglages();
                return false;
            }
            Err(e) => {
                self.refuser(texte, genre, e);
                return false;
            }
        };
        if self.reglages.model().trim().is_empty() {
            self.refuser(texte, genre, format!("Indiquez le modèle de {} dans les réglages (engrenage).", fournisseur.label()));
            self.ouvrir_reglages();
            return false;
        }
        let tours = self.historique.len();
        self.historique.push(Tour::texte(true, texte));
        self.journal_envoi(texte, system, genre);
        let (recu, arret) = lancer(requete(&self.reglages, &cle, system, &self.historique, self.max_tokens));
        self.fil.push(bulle(genre, texte));
        self.fil.push(bulle(Genre::Ia, ""));
        self.en_cours = Some(EnCours { recu, arret, bulle: self.fil.len() - 1, tours, usage: Usage::default(), modele: self.reglages.model().to_owned(), debut: std::time::Instant::now(), phase: Phase::Attente, image: 0 });
        true
    }

    /// Le message n'est pas parti : il s'affiche, avec la raison.
    fn refuser(&mut self, texte: &str, genre: Genre, raison: String) {
        self.fil.push(bulle(genre, texte));
        let mut b = bulle(Genre::Ia, "");
        b.note = Some((raison, true));
        self.fil.push(b);
    }

    /// Arrete la reponse en cours (la connexion est coupee) ; ce qui est
    /// arrive reste affiche, mais ne part pas dans l'historique. Elle est
    /// comptee (elle est facturee) : sa sortie, que l'API n'a pas encore
    /// dite, est estimee a un jeton pour quatre caracteres recus.
    pub fn stop(&mut self) {
        if let Some(mut c) = self.en_cours.take() {
            c.arret.store(true, Ordering::Relaxed);
            self.historique.truncate(c.tours);
            if let Some(b) = self.fil.get_mut(c.bulle) {
                b.note = Some(("Arrêté.".into(), false));
                if c.usage.output_tokens <= 1 {
                    c.usage.output_tokens = c.usage.output_tokens.max(b.texte.chars().count() as u64 / 4);
                }
            }
            self.journal_reponse(&c, "stopped", None);
            self.compter(c.usage, c.modele, true);
        }
    }

    /// Une nouvelle discussion : le fil et l'historique sont vides, le
    /// compteur de la discussion revient a zero (pas celui de la session).
    pub fn clear(&mut self) {
        self.stop();
        self.fil.clear();
        self.historique.clear();
        self.discussion.clear();
        self.id_discussion = nouvel_id();
    }

    /// Des reponses comptees ensemble, chacune au prix de son modele.
    fn total(&self, reponses: &[(String, Usage)]) -> Usage {
        let mut total = Usage::default();
        for (modele, u) in reponses {
            total.add(&u.priced(self.reglages.prices.get(modele).copied()));
        }
        total
    }

    /// Ce que fait l'IA pendant une reponse, et depuis quand : « L'IA
    /// réfléchit… 12 s », « L'IA travaille… », « L'IA écrit… » ; `None`
    /// hors reponse.
    pub fn status(&self) -> Option<String> {
        self.en_cours.as_ref().map(|c| indicateur(c.phase, c.debut.elapsed().as_secs()))
    }

    /// Les jetons et le cout (en dollars) de la discussion en cours.
    pub fn usage(&self) -> Usage {
        self.total(&self.discussion)
    }

    /// Les jetons et le cout de la session, toutes discussions confondues
    /// (et les tests des reglages).
    pub fn session_usage(&self) -> Usage {
        self.total(&self.session)
    }

    /// Les jetons et le cout de la derniere reponse.
    pub fn last_usage(&self) -> Option<Usage> {
        self.discussion.last().map(|r| self.total(std::slice::from_ref(r)))
    }

    /// Le texte de l'en-tete : « ChatGPT · gpt-5 · 1.22€ » (le cout de la
    /// discussion dans la devise d'affichage), ou « · prix ? » sans prix
    /// pour le modele.
    pub fn header(&self) -> String {
        let modele = if self.reglages.model().is_empty() { "modèle à choisir" } else { self.reglages.model() };
        let cout = match self.reglages.price() {
            Some(_) => self.reglages.cost_label(self.usage().cost.unwrap_or(0.0)),
            None => "prix ?".into(),
        };
        format!("{} · {modele} · {cout}", self.reglages.provider.label())
    }

    /// La devise d'affichage des couts et son taux (1 $ = `rate` `currency`),
    /// si les reglages n'en ont pas deja une autre que le dollar.
    pub fn with_currency(mut self, currency: &str, rate: f64) -> Self {
        if self.reglages.currency == "$" && self.reglages.rate == 1.0 && rate > 0.0 {
            self.reglages.currency = currency.to_owned();
            self.reglages.rate = rate;
            self.sauver();
        }
        self
    }

    /// Ajoute une reponse aux compteurs (rien si elle n'a rien coute).
    fn compter(&mut self, usage: Usage, modele: String, discussion: bool) {
        if usage.is_empty() {
            return;
        }
        self.session.push((modele.clone(), usage));
        if discussion {
            self.discussion.push((modele, usage));
        }
    }

    /// Releve ce qui est arrive ; rend `true` si l'affichage change.
    pub fn poll(&mut self) -> bool {
        let mut change = false;
        if let Some(mut e) = self.essai.take() {
            let fin = loop {
                match e.recu.try_recv() {
                    Ok(Evenement::Usage(u)) => e.usage = u,
                    Ok(Evenement::Texte(_) | Evenement::Activite(_)) => {}
                    Ok(Evenement::Fin { .. }) => break Some(("OK : la clé et le modèle répondent.".to_owned(), false)),
                    Ok(Evenement::Erreur(m)) => break Some((m, true)),
                    Err(TryRecvError::Disconnected) => break Some(("La connexion a été coupée.".into(), true)),
                    Err(TryRecvError::Empty) => break None,
                }
            };
            match fin {
                None => self.essai = Some(e),
                Some(m) => {
                    self.message_reglages = Some(m);
                    self.compter(e.usage, e.modele, false);
                    change = true;
                }
            }
        }
        let Some(mut c) = self.en_cours.take() else { return change };
        let mut ajout = String::new();
        let fin = loop {
            match c.recu.try_recv() {
                Ok(Evenement::Texte(t)) => {
                    ajout.push_str(&t);
                    c.phase = Phase::Ecriture;
                }
                Ok(Evenement::Activite(a)) => {
                    c.phase = match a {
                        Activite::Reflexion => Phase::Reflexion,
                        Activite::Outil => Phase::Outil,
                    };
                    change = true;
                }
                Ok(Evenement::Usage(u)) => c.usage = u,
                Ok(Evenement::Fin { fin, blocs }) => break Some(Ok((fin, blocs))),
                Ok(Evenement::Erreur(m)) => break Some(Err(m)),
                Err(TryRecvError::Empty) => break None,
                Err(TryRecvError::Disconnected) => break Some(Err("La connexion a été coupée.".into())),
            }
        };
        // L'animation et le temps ecoule : redessiner quand l'image change.
        let image = (c.debut.elapsed().as_millis() / IMAGE_MS) as u64;
        if image != c.image {
            c.image = image;
            change = true;
        }
        let Some(b) = self.fil.get_mut(c.bulle) else { return change };
        if !ajout.is_empty() {
            b.texte.push_str(&ajout);
            montrer(&self.filtre, b);
            change = true;
        }
        // Comment la reponse finit, pour le journal : (fin, erreur).
        let issue = match fin {
            None => {
                self.en_cours = Some(c);
                return change;
            }
            Some(Ok((Fin::Refus, _))) => {
                // Une reponse refusee en cours de route ne compte pas.
                b.texte.clear();
                montrer(&self.filtre, b);
                b.note = Some(("L'IA a refusé de répondre.".into(), true));
                self.historique.truncate(c.tours);
                ("refusal", None)
            }
            Some(Ok((_, blocs))) if blocs.is_empty() => {
                b.note = Some(("Réponse vide.".into(), true));
                self.historique.truncate(c.tours);
                ("error", Some("Réponse vide.".to_owned()))
            }
            Some(Ok((fin, blocs))) => {
                if fin == Fin::Tronquee {
                    b.note = Some(("Réponse tronquée : la limite de longueur est atteinte.".into(), false));
                }
                self.historique.push(Tour { utilisateur: false, blocs });
                (if fin == Fin::Tronquee { "max_tokens" } else { "end_turn" }, None)
            }
            Some(Err(m)) => {
                b.note = Some((m.clone(), true));
                self.historique.truncate(c.tours);
                ("error", Some(m))
            }
        };
        self.journal_reponse(&c, issue.0, issue.1.as_deref());
        // Refusee, arretee par une erreur : facturee quand meme.
        self.compter(c.usage, c.modele, true);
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
        self.lire_prix();
    }

    /// Les champs de prix reprennent celui du modele choisi.
    fn lire_prix(&mut self) {
        let nombre = |x: f64| x.to_string();
        self.prix_saisie = match self.reglages.price() {
            Some(p) => (nombre(p.input), nombre(p.output)),
            None => (String::new(), String::new()),
        };
        self.devise_saisie = (self.reglages.currency.clone(), self.reglages.rate.to_string());
    }

    /// Un champ de prix change : les deux lus, le prix du modele suit (les
    /// deux vides : plus de prix ; l'un illisible : rien ne change).
    fn saisir_prix(&mut self) {
        let lire = |t: &str| t.trim().replace(',', ".").parse::<f64>().ok().filter(|x| *x >= 0.0);
        let (entree, sortie) = (&self.prix_saisie.0, &self.prix_saisie.1);
        if entree.trim().is_empty() && sortie.trim().is_empty() {
            self.reglages.set_price(None, None);
        } else if let (Some(e), Some(s)) = (lire(entree), lire(sortie)) {
            self.reglages.set_price(Some(e), Some(s));
        } else {
            return;
        }
        self.sauver();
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
        self.essai = Some(EnCours { recu, arret, bulle: 0, tours: 0, usage: Usage::default(), modele: reglages.model().to_owned(), debut: std::time::Instant::now(), phase: Phase::Attente, image: 0 });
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
                self.lire_prix();
            }
            ChatMsg::Effort(e) => {
                self.reglages.effort = e;
                self.sauver();
            }
            ChatMsg::PrixEntree(t) => {
                self.prix_saisie.0 = t;
                self.saisir_prix();
            }
            ChatMsg::Devise(d) => {
                self.devise_saisie.0 = d.clone();
                self.reglages.currency = d.trim().to_owned();
                self.sauver();
            }
            ChatMsg::Taux(t) => {
                if let Some(taux) = t.trim().replace(',', ".").parse::<f64>().ok().filter(|x| *x > 0.0) {
                    self.reglages.rate = taux;
                    self.sauver();
                }
                self.devise_saisie.1 = t;
            }
            ChatMsg::PrixSortie(t) => {
                self.prix_saisie.1 = t;
                self.saisir_prix();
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
        let prix = |indication: &str, valeur: &str, m: fn(String) -> ChatMsg| text_input(indication, valeur).size(12).padding(4).width(70).on_input(m);
        let ligne_prix = row![
            prix("entrée", &self.prix_saisie.0, ChatMsg::PrixEntree),
            prix("sortie", &self.prix_saisie.1, ChatMsg::PrixSortie),
            text("$ par million de jetons (entrée, sortie)").size(12).color(TEXT_MUTED),
        ]
        .spacing(6)
        .align_y(Alignment::Center);
        page = page.push(reglage("Prix", ligne_prix));
        // La devise d'affichage : les prix restent en dollars.
        let devise = text_input("€", &self.devise_saisie.0).size(12).padding(4).width(40).on_input(ChatMsg::Devise);
        let taux = text_input("taux", &self.devise_saisie.1).size(12).padding(4).width(70).on_input(ChatMsg::Taux);
        let symbole = if self.reglages.currency.is_empty() { "?" } else { self.reglages.currency.as_str() };
        let ligne_devise = row![text("afficher en").size(12).color(TEXT_MUTED), devise, text("1 $ =").size(12).color(TEXT_MUTED), taux, text(symbole.to_owned()).size(12).color(TEXT_MUTED)]
            .spacing(6)
            .align_y(Alignment::Center);
        page = page.push(reglage("", ligne_devise));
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

    /// Une bulle ; `activite` : celle qui recoit la reponse en cours (image
    /// de l'animation, texte de l'indicateur).
    fn vue_bulle<'a>(i: usize, b: &'a Bulle, activite: Option<(u64, String)>) -> Element<'a, ChatMsg> {
        match b.genre {
            // Une note locale : une ligne en petit, avec sa marque dessinee.
            Genre::Note(genre) => {
                let couleur = match genre {
                    NoteKind::Info => TEXT_SECONDARY,
                    NoteKind::Success => GREEN,
                    NoteKind::Error => RED,
                };
                let mut ligne = row![].spacing(6).align_y(Alignment::Center);
                if genre != NoteKind::Info {
                    ligne = ligne.push(iced::widget::canvas(Marque { coche: genre == NoteKind::Success, couleur }).width(10).height(10));
                }
                return ligne.push(text(b.vu.clone()).size(12).color(couleur)).into();
            }
            // Un message de l'application : en petit, en gris, a droite.
            Genre::Application => {
                return row![Space::new().width(Length::FillPortion(1)), container(text(b.vu.clone()).size(11).color(TEXT_MUTED)).width(Length::FillPortion(4)).align_x(iced::alignment::Horizontal::Right)].into();
            }
            Genre::Utilisateur | Genre::Ia => {}
        }
        let utilisateur = b.genre == Genre::Utilisateur;
        let fond = if utilisateur { Color::from_rgb(0.20, 0.30, 0.45) } else { MENU_BG };
        let mut contenu = column![].spacing(4);
        if !b.vu.is_empty() {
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
        }
        // La reponse en cours : avant le texte (affiche), l'animation et ce
        // que fait l'IA ; pendant l'ecriture, l'animation sous le texte.
        if let Some((image, etat)) = activite {
            if b.vu.is_empty() {
                contenu = contenu.push(row![points(image), text(etat).size(12).color(TEXT_SECONDARY)].spacing(8).align_y(Alignment::Center));
            } else {
                contenu = contenu.push(container(points(image)).padding([0, 10]));
            }
        }
        if let Some((note, erreur)) = &b.note {
            contenu = contenu.push(text(note.clone()).size(12).color(if *erreur { RED } else { ORANGE }));
        }
        let contenu = container(contenu).width(Length::FillPortion(4));
        let marge = Space::new().width(Length::FillPortion(1));
        if utilisateur { row![marge, contenu].into() } else { row![contenu, marge].into() }
    }

    #[cfg(test)]
    pub(crate) fn view(&self) -> Element<'_, ChatMsg> {
        self.view_with(None, |m| m)
    }

    /// La discussion, ses messages changes par `f` ; `boutons` : la zone de
    /// l'application dans l'en-tete, juste avant l'engrenage. L'en-tete garde
    /// sa hauteur (`ENTETE`) avec ou sans elle.
    pub(crate) fn view_with<'a, M: 'a>(&'a self, boutons: Option<Element<'a, M>>, f: impl Fn(ChatMsg) -> M + Clone + 'a) -> Element<'a, M> {
        let r = &self.reglages;
        let modele = if r.model().is_empty() { "modèle à choisir" } else { r.model() };
        let gris = |t: String| text(t).size(12).color(TEXT_SECONDARY);
        // Le cout de la discussion ; sans prix, « prix ? » ouvre les reglages.
        let cout: Element<'_, ChatMsg> = match r.price() {
            Some(_) => gris(r.cost_label(self.usage().cost.unwrap_or(0.0))).into(),
            None => button(text("prix ?").size(12).color(LINK)).padding(0).style(|_, _| button::Style::default()).on_press(ChatMsg::Reglages(true)).into(),
        };
        // Le detail (jetons, cache, derniere reponse, session) en info-bulle.
        let session = self.session_usage();
        let cout: Element<'_, ChatMsg> = if session.is_empty() {
            cout
        } else {
            let (devise, taux) = (r.currency.as_str(), r.rate);
            let mut detail = vec![];
            if let Some(d) = self.last_usage() {
                detail.push(format!("Dernière réponse : {}", d.detail_in(devise, taux)));
            }
            detail.push(format!("Discussion : {}", self.usage().detail_in(devise, taux)));
            detail.push(format!("Session : {}", session.detail_in(devise, taux)));
            if r.price().is_none() {
                detail.push("Sans prix pour ce modèle : indiquez-le dans les réglages.".into());
            }
            let bulle_info = container(text(detail.join("\n")).size(12).color(TEXT))
                .padding(8)
                .style(|_| container::Style { background: Some(POPUP_BG.into()), border: Border { color: BORDER, width: 1.0, radius: 4.0.into() }, ..Default::default() });
            iced::widget::tooltip(cout, bulle_info, iced::widget::tooltip::Position::Bottom).into()
        };
        let mut entete: Vec<Element<'a, M>> = vec![
            Element::from(row![gris(format!("{} · {modele} ·", r.provider.label())), cout].spacing(3).align_y(Alignment::Center)).map(f.clone()),
            Space::new().width(Length::Fill).into(),
            petit("Nouvelle discussion", (!self.fil.is_empty()).then_some(ChatMsg::Nouvelle)).map(f.clone()),
        ];
        entete.extend(boutons);
        entete.push(engrenage(self.ouverts).map(f.clone()));
        let entete = row(entete).spacing(6).height(ENTETE).align_y(Alignment::Center);
        let mut page = column![].spacing(8);
        if self.ouverts {
            page = page.push(self.vue_reglages());
        }
        let fil: Element<'_, ChatMsg> = if self.fil.is_empty() {
            container(text("Posez une question à l'IA. Entrée envoie, Maj+Entrée va à la ligne.").size(12).color(TEXT_MUTED)).center(Length::Fill).into()
        } else {
            let activite = self.en_cours.as_ref().map(|c| (c.bulle, (c.image, indicateur(c.phase, c.debut.elapsed().as_secs()))));
            let bulles: Vec<Element<'_, ChatMsg>> = self.fil.iter().enumerate().map(|(i, b)| Self::vue_bulle(i, b, activite.clone().filter(|(k, _)| *k == i).map(|(_, a)| a))).collect();
            scrollable(column(bulles).spacing(8).padding(Padding { right: 12.0, ..Padding::ZERO })).anchor_bottom().height(Length::Fill).into()
        };
        page = page.push(container(fil).height(Length::Fill));
        if self.en_cours.is_some() {
            let ecoule = self.en_cours.as_ref().map(|c| duree(c.debut.elapsed().as_secs())).unwrap_or_default();
            page = page.push(row![text(format!("L'IA répond… {ecoule}")).size(12).color(TEXT_SECONDARY), Space::new().width(Length::Fill), petit("Arrêter", Some(ChatMsg::Arreter))].align_y(Alignment::Center));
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
        column![entete, Element::from(page).map(f)].spacing(8).padding(8).into()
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
    use crate::ia::{FluxClaude, FluxOpenAi, Price, message_d_erreur, pour_l_historique};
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
data: {"type":"message_start","message":{"id":"msg_1","model":"claude-opus-5-5","usage":{"input_tokens":1200,"cache_creation_input_tokens":300,"cache_read_input_tokens":5000,"output_tokens":1}}}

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
data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":410}}
data: {"type":"message_stop"}
"#;

    #[test]
    fn flux_claude_texte_reflexion_signee_et_fin() {
        let mut f = FluxClaude::new();
        let e: Vec<_> = lignes(CLAUDE, |l| f.ligne(l)).into_iter().filter(|e| !matches!(e, Evenement::Usage(_) | Evenement::Activite(_))).collect();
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

    /// Des boutons de l'application dans l'en-tete, avant l'engrenage : le
    /// clic lance leur action (par `around_actions`) ; l'en-tete garde sa
    /// hauteur. RUSTUI_CAPTURE=dossier : la fenetre en PNG.
    #[cfg(feature = "testing")]
    #[test]
    fn boutons_de_l_application_dans_l_en_tete() {
        use crate::screens::{Moteur, Msg};
        use crate::{Panel, Window};
        use iced::advanced::{Shell, clipboard, layout, widget::Tree};
        use iced::{Event, Point, Rectangle, Size, mouse};
        #[derive(Default)]
        struct Doc {
            chat: Chat,
            externe: bool,
            actions: u32,
        }
        let fenetre = |boutons: bool| {
            let mut w = Window::new("Essai", 520.0, 300.0);
            w.add_screen("ia").add_panel(move |_, p: &mut Panel<Doc>, d: &Doc| {
                p.set_padding(0);
                p.add_chat_with(&d.chat, |d: &mut Doc| &mut d.chat, |_| String::new(), |h| {
                    if boutons {
                        // Un bouton image de 20 pixels (une icone dessinee pour l'essai).
                        #[cfg(feature = "image")]
                        {
                            let icone = std::env::temp_dir().join("rust_ui_ia_icone.png");
                            if !icone.exists() {
                                let mut p = tiny_skia::Pixmap::new(20, 20).unwrap();
                                p.fill(tiny_skia::Color::from_rgba8(217, 119, 87, 255));
                                p.save_png(&icone).unwrap();
                            }
                            h.add_image_button(icone, |_: &mut Doc| {}).size(20).tooltip("Claude Desktop");
                        }
                        h.add_button("Desktop", |d: &mut Doc| d.externe = !d.externe).small().tooltip("Passer à Claude Desktop");
                    }
                });
            });
            w.around_actions(|d: &mut Doc, f| {
                d.actions += 1;
                f(d)
            });
            Moteur::new(w, Doc { chat: Chat::new().with_key_store(Coffre::default()), ..Doc::default() })
        };
        // La mise en page : l'en-tete (premier enfant de la colonne du chat).
        fn entete(n: &layout::Node) -> Option<Rectangle> {
            if n.bounds().height == ENTETE && n.children().len() >= 4 {
                return Some(n.bounds());
            }
            n.children().iter().find_map(|e| entete(e).map(|b| b + iced::Vector::new(n.bounds().x, n.bounds().y)))
        }
        let taille = Size::new(520.0, 300.0);
        let (sans, mut m) = (fenetre(false), fenetre(true));
        let b_sans = entete(&crate::testing::layout_of(&mut sans.vue(), 520, 300)).expect("l'en-tete sans bouton");
        let b = entete(&crate::testing::layout_of(&mut m.vue(), 520, 300)).expect("l'en-tete avec le bouton");
        assert_eq!((b.y, b.height), (b_sans.y, b_sans.height), "meme hauteur avec ou sans bouton");
        if let Some(d) = std::env::var_os("RUSTUI_CAPTURE") {
            crate::testing::capture::rendre(&mut m.vue(), 520, 300).save_png(std::path::Path::new(&d).join("ia_entete.png")).unwrap();
        }
        // Le clic, juste a gauche de l'engrenage (26 de large, puis 6 d'ecart).
        let clic = Point::new(b.x + b.width - 26.0 - 6.0 - 10.0, b.center_y());
        let cliquer = |m: &Moteur<Doc>, clic: Point| {
            let renderer = crate::testing::capture::moteur();
            let mut vue = m.vue();
            let mut arbre = Tree::new(&vue);
            let racine = vue.as_widget_mut().layout(&mut arbre, &renderer, &layout::Limits::new(Size::ZERO, taille));
            let mut messages = vec![];
            for e in [mouse::Event::ButtonPressed(mouse::Button::Left), mouse::Event::ButtonReleased(mouse::Button::Left)] {
                let mut shell = Shell::new(&mut messages);
                vue.as_widget_mut().update(&mut arbre, &Event::Mouse(e), layout::Layout::new(&racine), mouse::Cursor::Available(clic), &renderer, &mut clipboard::Null, &mut shell, &Rectangle::with_size(taille));
            }
            messages
        };
        let s = cliquer(&m, clic);
        assert!(matches!(s.as_slice(), [Msg::Action(_)]), "{s:?}");
        for msg in s {
            let _ = m.mise_a_jour(msg);
        }
        assert!(m.doc.externe);
        assert_eq!(m.doc.actions, 1);
        // L'engrenage marche toujours, hors around_actions.
        let s = cliquer(&m, Point::new(b.x + b.width - 13.0, b.center_y()));
        assert!(matches!(s.as_slice(), [Msg::Direct(..)]), "{s:?}");
        for msg in s {
            let _ = m.mise_a_jour(msg);
        }
        assert!(m.doc.chat.ouverts);
        assert_eq!(m.doc.actions, 1);
    }

    /// RUSTUI_CAPTURE=dossier : la discussion en PNG, reglages fermes et ouverts.
    #[cfg(feature = "testing")]
    #[test]
    fn rendu_de_la_discussion() {
        let mut chat = Chat::new().with_key_store(Coffre::default());
        chat.fil.push(bulle(Genre::Utilisateur, "Peux-tu arrondir les arêtes du cube ?"));
        chat.fil.push(bulle(Genre::Ia, "Oui : remplace cube(10) par minkowski() { cube(9); sphere(0.5); }. Les arêtes auront un rayon de 0,5 mm, et le cube garde 10 mm de côté."));
        chat.fil.push(bulle(Genre::Utilisateur, "Et en plus rapide ?"));
        let mut b = bulle(Genre::Ia, "");
        b.note = Some(("Limite d'utilisation atteinte : réessayez dans un moment.".into(), true));
        chat.fil.push(b);
        let u = Usage { input_tokens: 12_300, output_tokens: 1800, ..Usage::default() };
        chat.discussion.push(("claude-opus-5-5".into(), u));
        chat.session.push(("claude-opus-5-5".into(), u));
        chat.lire_prix();
        for (nom, ouverts) in [("ia_discussion", false), ("ia_reglages", true)] {
            chat.ouverts = ouverts;
            chat.cle_presente = Some(Ok(ouverts));
            let image = crate::testing::capture::rendre(&mut chat.view(), 520, 640);
            if let Some(d) = std::env::var_os("RUSTUI_CAPTURE") {
                image.save_png(std::path::Path::new(&d).join(format!("{nom}.png"))).unwrap();
            }
        }
    }

    /// Le dernier compte de jetons d'un flux.
    fn dernier_usage(evenements: Vec<Evenement>) -> Usage {
        evenements.into_iter().filter_map(|e| if let Evenement::Usage(u) = e { Some(u) } else { None }).next_back().expect("des jetons")
    }

    #[test]
    fn jetons_des_flux_claude_et_openai() {
        // Claude : l'entree a message_start, la sortie cumulee a message_delta.
        let mut f = FluxClaude::new();
        let u = dernier_usage(lignes(CLAUDE, |l| f.ligne(l)));
        assert_eq!((u.input_tokens, u.cache_creation_input_tokens, u.cache_read_input_tokens, u.output_tokens), (1200, 300, 5000, 410));
        assert_eq!(u.prompt_tokens(), 6500);

        // OpenAI : le dernier morceau, `choices` vide ; le cache est compris dans prompt_tokens.
        let flux = r#"data: {"choices":[{"delta":{"content":"Bonjour"},"finish_reason":"stop"}],"usage":null}
data: {"choices":[],"usage":{"prompt_tokens":2000,"completion_tokens":150,"prompt_tokens_details":{"cached_tokens":1500}}}
data: [DONE]
"#;
        let mut f = FluxOpenAi::new();
        let e = lignes(flux, |l| f.ligne(l));
        assert!(matches!(e.last(), Some(Evenement::Fin { fin: Fin::Complete, .. })));
        let u = dernier_usage(e);
        assert_eq!((u.input_tokens, u.cache_read_input_tokens, u.output_tokens), (500, 1500, 150));

        // La requete de ChatGPT demande ces jetons.
        let mut s = ChatSettings::new();
        s.provider = Provider::ChatGpt;
        assert_eq!(requete(&s, "k", "", &[Tour::texte(true, "x")], 10).corps["stream_options"], json!({ "include_usage": true }));
    }

    #[test]
    fn cout_et_affichage() {
        let s = ChatSettings::new();
        let opus = s.price().expect("prix d'Opus 5.5 par defaut");
        assert_eq!((opus.input, opus.output, opus.cache_read), (4.0, 20.0, 0.20));
        // 1200 x 4 + 300 x 4 x 1,25 + 5000 x 0,20 + 410 x 20 = 15 500 dollars par million.
        let u = Usage { input_tokens: 1200, cache_creation_input_tokens: 300, cache_read_input_tokens: 5000, output_tokens: 410, cost: None }.priced(Some(opus));
        assert!((u.cost.unwrap() - 0.0155).abs() < 1e-12, "{:?}", u.cost);
        let u = Usage { input_tokens: 12_300, output_tokens: 1800, ..Usage::default() }.priced(Some(opus));
        assert_eq!(u.label(), "12.3 k entrée · 1.8 k sortie · 0.09$");
        assert_eq!(Usage { input_tokens: 850, output_tokens: 3, ..Usage::default() }.priced(Some(opus)).label(), "850 entrée · 3 sortie · 0.0035$");
        // Sans prix : les jetons seulement.
        assert_eq!(Usage { input_tokens: 2_500_000, output_tokens: 10, ..Usage::default() }.label(), "2.5 M entrée · 10 sortie");
        // La somme garde le cout de ce qui a un prix.
        let mut total = u;
        total.add(&Usage { input_tokens: 100, ..Usage::default() });
        assert_eq!((total.input_tokens, total.cost), (12_400, u.cost));

        // Les autres prix par defaut ; ChatGPT : aucun, a saisir.
        let prix = |m: &str| s.prices.get(m).map(|p| (p.input, p.output, p.cache_read));
        assert_eq!(prix("claude-sonnet-5-5"), Some((2.0, 10.0, 0.10)));
        assert_eq!(prix("claude-haiku-5-5"), Some((0.10, 0.50, 0.01)));
        assert_eq!(prix("claude-fable-5-2"), Some((8.0, 40.0, 0.20)));
        let mut s = ChatSettings::new();
        s.provider = Provider::ChatGpt;
        s.chatgpt_model = "un-modele".into();
        assert_eq!(s.price(), None);
        s.set_price(Some(1.0), Some(8.0));
        assert_eq!(s.price(), Some(Price { input: 1.0, output: 8.0, cache_read: 0.1 }));
    }

    #[test]
    fn compteurs_de_la_discussion_et_de_la_session() {
        let (a, _) = serveur("200 OK", CLAUDE, std::time::Duration::ZERO);
        let mut chat = discussion(&a);
        chat.send("Salut", "");
        attendre(&mut chat);
        let attendu = Usage { input_tokens: 1200, cache_creation_input_tokens: 300, cache_read_input_tokens: 5000, output_tokens: 410, cost: Some(0.0155) };
        let u = chat.usage();
        assert_eq!((u.prompt_tokens(), u.output_tokens), (6500, 410));
        assert!((u.cost.unwrap() - 0.0155).abs() < 1e-12);
        assert_eq!(chat.last_usage().map(|u| u.output_tokens), Some(attendu.output_tokens));

        // Une reponse refusee est facturee : elle compte.
        let (a, _) = serveur("200 OK", &CLAUDE.replace("end_turn", "refusal"), std::time::Duration::ZERO);
        adresse(&mut chat, a);
        chat.send("Et ça ?", "");
        attendre(&mut chat);
        assert_eq!(chat.usage().output_tokens, 820);
        // Une erreur avant le premier octet ne coute rien.
        adresse(&mut chat, "http://127.0.0.1:9".into());
        chat.send("Encore ?", "");
        attendre(&mut chat);
        assert_eq!(chat.usage().output_tokens, 820);

        // Nouvelle discussion : la discussion repart de zero, pas la session.
        chat.clear();
        assert!(chat.usage().is_empty() && chat.last_usage().is_none());
        assert_eq!(chat.session_usage().output_tokens, 820);
        assert!((chat.session_usage().cost.unwrap() - 0.031).abs() < 1e-9);

        // Arreter : l'entree est connue, la sortie estimee (un jeton pour quatre caracteres).
        let debut: String = CLAUDE.lines().take(12).map(|l| format!("{l}\n")).collect();
        let (a, _) = serveur("200 OK", &debut, std::time::Duration::from_secs(3));
        adresse(&mut chat, a);
        chat.send("Salut", "");
        let t = std::time::Instant::now();
        while chat.messages()[1].1 != "Bonjour" {
            chat.poll();
            assert!(t.elapsed().as_secs() < 5);
            std::thread::sleep(std::time::Duration::from_millis(10));
        }
        chat.stop();
        assert_eq!((chat.usage().prompt_tokens(), chat.usage().output_tokens), (6500, 1));
    }

    #[test]
    fn les_prix_vont_dans_le_fichier_de_reglages() {
        let dossier = std::env::temp_dir().join(format!("rust_ui_ia_prix_{}", std::process::id()));
        let fichier = dossier.join("ia.json");
        let mut chat = Chat::new().with_key_store(Coffre::default()).with_settings_file(&fichier);
        chat.update(ChatMsg::Reglages(true), None);
        assert_eq!(chat.prix_saisie, ("4".to_owned(), "20".to_owned()));
        chat.update(ChatMsg::PrixEntree("3,5".into()), None);
        assert_eq!(chat.settings().price().map(|p| (p.input, p.output)), Some((3.5, 20.0)));
        chat.update(ChatMsg::Fournisseur(Provider::ChatGpt), None);
        chat.update(ChatMsg::Modele("un-modele".into()), None);
        assert_eq!(chat.prix_saisie, (String::new(), String::new()));
        chat.update(ChatMsg::PrixEntree("1,25".into()), None);
        assert_eq!(chat.settings().price(), None, "un seul des deux prix : rien encore");
        chat.update(ChatMsg::PrixSortie("10".into()), None);
        let lu = ChatSettings::load(&fichier).unwrap();
        assert_eq!(lu.prices.get("un-modele").map(|p| (p.input, p.output)), Some((1.25, 10.0)));
        assert_eq!(lu.prices.get("claude-opus-5-5").map(|p| (p.input, p.cache_read)), Some((3.5, 0.35)));
        assert_eq!(lu.prices.get("claude-sonnet-5-5").map(|p| p.input), Some(2.0));
        let _ = std::fs::remove_dir_all(dossier);
    }

    #[test]
    fn en_tete_cout_de_la_discussion_dans_la_devise() {
        let mut chat = Chat::new().with_key_store(Coffre::default());
        // Avec un prix, meme sans reponse : 0.00.
        assert_eq!(chat.header(), "Claude · claude-opus-5-5 · 0.00$");
        // ChatGPT sans prix : « prix ? » ; un clic ouvre les reglages.
        let mut s = chat.settings().clone();
        s.provider = Provider::ChatGpt;
        s.chatgpt_model = "gpt-5".into();
        chat.set_settings(s);
        assert_eq!(chat.header(), "ChatGPT · gpt-5 · prix ?");
        chat.update(ChatMsg::Reglages(true), None);
        assert!(chat.ouverts);
        // Une reponse comptee sans prix, puis le prix saisi : le cout suit tout de suite.
        chat.compter(Usage { input_tokens: 100_000, output_tokens: 51_500, ..Usage::default() }, "gpt-5".into(), true);
        assert_eq!(chat.header(), "ChatGPT · gpt-5 · prix ?");
        chat.update(ChatMsg::PrixEntree("1.25".into()), None);
        chat.update(ChatMsg::PrixSortie("10".into()), None);
        // 100 000 x 1,25 + 51 500 x 10 = 640 000 / 1e6 = 0.64 $.
        assert_eq!(chat.header(), "ChatGPT · gpt-5 · 0.64$");
        // En euros, au taux saisi (aucun taux en dur).
        chat.update(ChatMsg::Devise("€".into()), None);
        chat.update(ChatMsg::Taux("1,9".into()), None);
        assert_eq!((chat.settings().currency.as_str(), chat.settings().rate), ("€", 1.9));
        assert_eq!(chat.header(), "ChatGPT · gpt-5 · 1.22€");
        // Un taux illisible ne change rien.
        chat.update(ChatMsg::Taux("abc".into()), None);
        assert_eq!(chat.settings().rate, 1.9);
        // Sous le centime : plus de chiffres.
        assert_eq!(chat.settings().cost_label(0.0018), "0.0034€");
        // Nouvelle discussion : 0.00€.
        chat.clear();
        assert_eq!(chat.header(), "ChatGPT · gpt-5 · 0.00€");
        assert_eq!(chat.session_usage().cost.map(|c| (c * 1000.0).round()), Some(640.0));
    }

    #[test]
    fn la_devise_va_dans_le_fichier_de_reglages() {
        let dossier = std::env::temp_dir().join(format!("rust_ui_ia_devise_{}", std::process::id()));
        let fichier = dossier.join("ia.json");
        // Sans reglage enregistre : la devise de l'application.
        let chat = Chat::new().with_key_store(Coffre::default()).with_settings_file(&fichier).with_currency("€", 0.92);
        assert_eq!((chat.settings().currency.as_str(), chat.settings().rate), ("€", 0.92));
        let lu = ChatSettings::load(&fichier).unwrap();
        assert_eq!((lu.currency.as_str(), lu.rate), ("€", 0.92));
        // Une devise deja reglee l'emporte sur celle de l'application.
        let mut chat = Chat::new().with_key_store(Coffre::default()).with_settings_file(&fichier);
        chat.update(ChatMsg::Devise("CHF".into()), None);
        chat.update(ChatMsg::Taux("0.8".into()), None);
        let chat = Chat::new().with_key_store(Coffre::default()).with_settings_file(&fichier).with_currency("€", 0.92);
        assert_eq!((chat.settings().currency.as_str(), chat.settings().rate), ("CHF", 0.8));
        // Les prix restent en dollars dans le fichier.
        assert_eq!(ChatSettings::load(&fichier).unwrap().prices.get("claude-opus-5-5").map(|p| p.input), Some(4.0));
        let _ = std::fs::remove_dir_all(dossier);
    }

    /// Les lignes du journal du jour.
    fn lignes_du_journal(dossier: &std::path::Path) -> Vec<serde_json::Value> {
        let (jour, _) = crate::ia::journal::maintenant();
        std::fs::read_to_string(dossier.join(format!("{jour}.jsonl"))).unwrap_or_default().lines().map(|l| serde_json::from_str(l).unwrap()).collect()
    }

    #[test]
    fn journal_des_echanges() {
        let dossier = std::env::temp_dir().join(format!("rust_ui_ia_journal_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dossier);
        let (a, _) = serveur("200 OK", CLAUDE, std::time::Duration::ZERO);
        let mut chat = discussion(&a).with_log_dir(&dossier);
        chat.send("Arrondis les arêtes", "Le code : cube(10);");
        attendre(&mut chat);

        let l = lignes_du_journal(&dossier);
        assert_eq!(l.iter().map(|l| l["type"].as_str().unwrap()).collect::<Vec<_>>(), ["settings", "user", "assistant"]);
        assert_eq!((l[0]["provider"].as_str(), l[0]["model"].as_str(), l[0]["effort"].as_str()), (Some("claude"), Some("claude-opus-5-5"), Some("medium")));
        let (u, r) = (&l[1], &l[2]);
        assert_eq!((u["text"].as_str(), u["system"].as_str()), (Some("Arrondis les arêtes"), Some("Le code : cube(10);")));
        assert_eq!(u["conversation"], r["conversation"]);
        assert_eq!((r["text"].as_str(), r["end"].as_str(), r["error"].is_null()), (Some("Bonjour"), Some("end_turn"), true));
        assert_eq!((r["usage"]["input_tokens"].as_u64(), r["usage"]["output_tokens"].as_u64()), (Some(1200), Some(410)));
        assert!((r["usage"]["cost_usd"].as_f64().unwrap() - 0.0155).abs() < 1e-9);
        assert!(r["duration_ms"].is_u64());
        // L'heure locale ISO, avec son decalage.
        let t = u["time"].as_str().unwrap();
        assert!(t.len() == 29 && &t[10..11] == "T" && (&t[23..24] == "+" || &t[23..24] == "-"), "{t}");

        // Erreur, arret, nouvelle discussion ; les reglages ne sont pas repetes.
        adresse(&mut chat, "http://127.0.0.1:9".into());
        chat.send("Encore ?", "");
        attendre(&mut chat);
        let debut: String = CLAUDE.lines().take(11).map(|l| format!("{l}\n")).collect();
        let (a, _) = serveur("200 OK", &debut, std::time::Duration::from_secs(3));
        adresse(&mut chat, a);
        chat.clear();
        chat.send("Salut", "");
        let t = std::time::Instant::now();
        while chat.messages()[1].1 != "Bon" {
            chat.poll();
            assert!(t.elapsed().as_secs() < 5);
            std::thread::sleep(std::time::Duration::from_millis(10));
        }
        chat.stop();
        // Un test des reglages : pas au journal.
        chat.update(ChatMsg::Tester, None);
        attendre(&mut chat);

        let l = lignes_du_journal(&dossier);
        let types: Vec<_> = l.iter().map(|l| l["type"].as_str().unwrap()).collect();
        assert_eq!(types, ["settings", "user", "assistant", "user", "assistant", "user", "assistant"]);
        assert_eq!((l[4]["end"].as_str(), l[4]["error"].as_str().map(|e| e.starts_with("Réseau indisponible"))), (Some("error"), Some(true)));
        assert_eq!((l[6]["end"].as_str(), l[6]["text"].as_str()), (Some("stopped"), Some("Bon")));
        assert_ne!(l[5]["conversation"], l[1]["conversation"], "nouvelle discussion, nouvel identifiant");

        // Jamais la cle.
        let (jour, _) = crate::ia::journal::maintenant();
        let brut = std::fs::read_to_string(dossier.join(format!("{jour}.jsonl"))).unwrap();
        assert!(!brut.contains("sk-test") && !brut.to_lowercase().contains("x-api-key"));
        let _ = std::fs::remove_dir_all(&dossier);
    }

    #[test]
    fn journal_un_fichier_par_jour_et_rien_ne_casse_s_il_ne_s_ecrit_pas() {
        let dossier = std::env::temp_dir().join(format!("rust_ui_ia_jours_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dossier);
        crate::ia::journal::ecrire(&dossier, "2026-11-19", &json!({ "type": "user", "text": "a" })).unwrap();
        crate::ia::journal::ecrire(&dossier, "2026-11-19", &json!({ "type": "user", "text": "b" })).unwrap();
        crate::ia::journal::ecrire(&dossier, "2026-11-20", &json!({ "type": "user", "text": "c" })).unwrap();
        let lire = |j: &str| std::fs::read_to_string(dossier.join(format!("{j}.jsonl"))).unwrap();
        assert_eq!(lire("2026-11-19").lines().count(), 2);
        assert_eq!(lire("2026-11-20").lines().count(), 1);
        let (jour, heure) = crate::ia::journal::maintenant();
        assert_eq!(&heure[..10], jour);

        // Le « dossier » du journal est un fichier : l'ecriture echoue, la discussion continue.
        let fichier = dossier.join("pas-un-dossier");
        std::fs::write(&fichier, "x").unwrap();
        let (a, _) = serveur("200 OK", CLAUDE, std::time::Duration::ZERO);
        let mut chat = discussion(&a).with_log_dir(&fichier);
        assert!(chat.send("Salut", ""));
        attendre(&mut chat);
        assert_eq!(chat.messages(), [(true, "Salut"), (false, "Bonjour")]);
        let _ = std::fs::remove_dir_all(&dossier);
    }

    #[test]
    fn indicateur_selon_ce_que_fait_l_ia() {
        assert_eq!([duree(0), duree(12), duree(65), duree(3720)], ["0 s", "12 s", "1 min 05 s", "1 h 02 min"]);
        assert_eq!(indicateur(Phase::Attente, 12), "L'IA réfléchit… 12 s");
        assert_eq!(indicateur(Phase::Reflexion, 3), "L'IA réfléchit… 3 s");
        assert_eq!(indicateur(Phase::Outil, 70), "L'IA travaille… 1 min 10 s");
        assert_eq!(indicateur(Phase::Ecriture, 5), "L'IA écrit… 5 s");

        // Une reponse simulee : rien, reflexion, texte, outil, fin.
        let mut chat = Chat::new().with_key_store(Coffre::default());
        let (envoi, recu) = mpsc::channel();
        chat.fil.push(bulle(Genre::Utilisateur, "Salut"));
        chat.fil.push(bulle(Genre::Ia, ""));
        chat.en_cours = Some(EnCours { recu, arret: Arc::new(AtomicBool::new(false)), bulle: 1, tours: 0, usage: Usage::default(), modele: "m".into(), debut: std::time::Instant::now(), phase: Phase::Attente, image: 0 });
        assert_eq!(chat.status().as_deref(), Some("L'IA réfléchit… 0 s"));
        envoi.send(Evenement::Activite(Activite::Reflexion)).unwrap();
        assert!(chat.poll(), "un changement d'etat se redessine");
        assert!(chat.status().unwrap().starts_with("L'IA réfléchit…"));
        envoi.send(Evenement::Texte("Bon".into())).unwrap();
        chat.poll();
        assert!(chat.status().unwrap().starts_with("L'IA écrit…"));
        envoi.send(Evenement::Activite(Activite::Outil)).unwrap();
        chat.poll();
        assert!(chat.status().unwrap().starts_with("L'IA travaille…"));
        // Sans rien de neuf, seule l'image de l'animation redessine (environ 3 par seconde).
        assert!(!chat.poll());
        std::thread::sleep(std::time::Duration::from_millis(IMAGE_MS as u64 + 20));
        assert!(chat.poll());
        assert!(!chat.poll());
        envoi.send(Evenement::Fin { fin: Fin::Complete, blocs: vec![json!({"type":"text","text":"Bon"})] }).unwrap();
        chat.poll();
        assert_eq!(chat.status(), None);

        // Claude : un bloc de reflexion s'annonce.
        let mut f = FluxClaude::new();
        assert!(lignes(CLAUDE, |l| f.ligne(l)).contains(&Evenement::Activite(Activite::Reflexion)));
    }

    /// RUSTUI_CAPTURE=dossier : la reponse en attente, puis en ecriture.
    #[cfg(feature = "testing")]
    #[test]
    fn rendu_de_l_attente() {
        let mut chat = Chat::new().with_key_store(Coffre::default());
        let (_envoi, recu) = mpsc::channel();
        chat.fil.push(bulle(Genre::Utilisateur, "Arrondis les arêtes du cube."));
        chat.fil.push(bulle(Genre::Ia, ""));
        chat.en_cours = Some(EnCours { recu, arret: Arc::new(AtomicBool::new(false)), bulle: 1, tours: 0, usage: Usage::default(), modele: "m".into(), debut: std::time::Instant::now(), phase: Phase::Attente, image: 1 });
        let ecrire = |chat: &Chat, nom: &str| {
            let image = crate::testing::capture::rendre(&mut chat.view(), 520, 360);
            if let Some(d) = std::env::var_os("RUSTUI_CAPTURE") {
                image.save_png(std::path::Path::new(&d).join(format!("{nom}.png"))).unwrap();
            }
        };
        ecrire(&chat, "ia_attente");
        chat.fil[1] = bulle(Genre::Ia, "Oui : remplace cube(10) par");
        if let Some(c) = chat.en_cours.as_mut() {
            c.phase = Phase::Ecriture;
            c.image = 2;
        }
        ecrire(&chat, "ia_ecriture");
    }

    /// Le filtre de Bool3D : retire chaque bloc ```bool3d ou ```bool3d-modifs
    /// jusqu'a sa fermeture, ou jusqu'au bout s'il est encore ouvert.
    fn sans_blocs(t: &str) -> String {
        let mut reste = t;
        let mut sortie = String::new();
        while let Some(i) = reste.find("```bool3d") {
            sortie.push_str(&reste[..i]);
            let apres = &reste[i + 3..];
            match apres.find("```") {
                Some(j) => reste = &apres[j + 3..],
                None => {
                    reste = "";
                    break;
                }
            }
        }
        sortie.push_str(reste);
        sortie.trim().to_owned()
    }

    /// Une reponse simulee dans la bulle 1.
    fn reponse_simulee(chat: &mut Chat) -> mpsc::Sender<Evenement> {
        let (envoi, recu) = mpsc::channel();
        chat.historique.push(Tour::texte(true, "Supprime l'objet transparent"));
        chat.fil.push(bulle(Genre::Utilisateur, "Supprime l'objet transparent"));
        chat.fil.push(bulle(Genre::Ia, ""));
        chat.en_cours = Some(EnCours { recu, arret: Arc::new(AtomicBool::new(false)), bulle: 1, tours: 0, usage: Usage::default(), modele: "m".into(), debut: std::time::Instant::now(), phase: Phase::Attente, image: 0 });
        envoi
    }

    #[test]
    fn filtre_d_affichage_pendant_le_flux_et_a_la_fin() {
        let mut chat = Chat::new().with_key_store(Coffre::default()).with_display_filter(sans_blocs);
        let envoi = reponse_simulee(&mut chat);
        let vu = |chat: &Chat| chat.fil[1].vu.clone();
        envoi.send(Evenement::Texte("L'objet transparent a été supprimé.\n".into())).unwrap();
        chat.poll();
        assert_eq!(vu(&chat), "L'objet transparent a été supprimé.");
        // Un bloc ouvert : retire jusqu'au bout du texte recu ; l'indicateur continue.
        envoi.send(Evenement::Texte("```bool3d-modifs\nAVANT: cube(".into())).unwrap();
        chat.poll();
        assert_eq!(vu(&chat), "L'objet transparent a été supprimé.");
        assert!(chat.status().unwrap().starts_with("L'IA écrit…"));
        envoi.send(Evenement::Texte("1);\nAPRES:\n```\n".into())).unwrap();
        chat.poll();
        assert_eq!(vu(&chat), "L'objet transparent a été supprimé.");
        assert_eq!(chat.fil[1].contenu.text().trim(), "L'objet transparent a été supprimé.");
        // A la fin : l'historique et messages() gardent le texte brut.
        let brut = "L'objet transparent a été supprimé.\n```bool3d-modifs\nAVANT: cube(1);\nAPRES:\n```\n";
        envoi.send(Evenement::Fin { fin: Fin::Complete, blocs: vec![json!({"type":"text","text": brut})] }).unwrap();
        chat.poll();
        assert_eq!(chat.messages()[1], (false, brut));
        assert_eq!(chat.historique[1].en_texte(), brut);
        assert_eq!(vu(&chat), "L'objet transparent a été supprimé.");

        // Tout le texte filtre : la bulle montre l'indicateur, puis rien.
        let mut chat = Chat::new().with_key_store(Coffre::default()).with_display_filter(sans_blocs);
        let envoi = reponse_simulee(&mut chat);
        envoi.send(Evenement::Texte("```bool3d\ncube(2);".into())).unwrap();
        chat.poll();
        assert!(vu(&chat).is_empty());
        assert!(chat.busy());
        // Les bulles de l'utilisateur ne passent pas par le filtre.
        assert_eq!(chat.fil[0].vu, "Supprime l'objet transparent");
    }

    #[test]
    fn notes_locales_et_messages_de_l_application() {
        let dossier = std::env::temp_dir().join(format!("rust_ui_ia_notes_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dossier);
        let (a, fil) = serveur("200 OK", CLAUDE, std::time::Duration::ZERO);
        let mut chat = discussion(&a).with_log_dir(&dossier);
        // Un message de l'application : envoye comme un message utilisateur.
        assert!(chat.send_hidden("[Bool3D] Le passage 2 n'est pas dans le code.", ""));
        attendre(&mut chat);
        assert_eq!(chat.messages(), [(true, "[Bool3D] Le passage 2 n'est pas dans le code."), (false, "Bonjour")]);
        assert_eq!(chat.fil[0].genre, Genre::Application);
        let requete = fil.join().unwrap();
        assert!(requete.contains(r#"{"content":[{"text":"[Bool3D] Le passage 2 n'est pas dans le code.","type":"text"}],"role":"user"}"#), "{requete}");
        // Les notes : ni dans l'historique, ni dans messages(), mais au journal.
        chat.add_note("✓ code modifié (Ctrl+Z pour annuler)", NoteKind::Success);
        chat.add_note("modifications non appliquées", NoteKind::Error);
        assert_eq!(chat.messages().len(), 2);
        assert_eq!(chat.historique.len(), 2);
        assert_eq!(chat.fil[2].vu, "code modifié (Ctrl+Z pour annuler)", "le ✓ est dessine, pas ecrit");
        assert_eq!(chat.last_note(), None);
        let l = lignes_du_journal(&dossier);
        let types: Vec<_> = l.iter().map(|l| l["type"].as_str().unwrap()).collect();
        assert_eq!(types, ["settings", "user", "assistant", "note", "note"]);
        assert_eq!(l[1]["from"], "app");
        assert_eq!((l[3]["kind"].as_str(), l[3]["text"].as_str()), (Some("success"), Some("code modifié (Ctrl+Z pour annuler)")));
        assert_eq!(l[4]["kind"], "error");
        let _ = std::fs::remove_dir_all(&dossier);
    }

    /// RUSTUI_CAPTURE=dossier : une reponse filtree, un message de
    /// l'application, des notes.
    #[cfg(feature = "testing")]
    #[test]
    fn rendu_des_notes_et_messages_de_l_application() {
        let mut chat = Chat::new().with_key_store(Coffre::default()).with_display_filter(sans_blocs);
        chat.fil.push(bulle(Genre::Utilisateur, "Supprime l'objet transparent."));
        chat.fil.push(bulle(Genre::Ia, "L'objet transparent a été supprimé.\n```bool3d-modifs\nAVANT: %cube(1);\nAPRES:\n```"));
        chat.fil.push(bulle(Genre::Note(NoteKind::Error), "modifications non appliquées : le passage 1 n'est pas dans le code"));
        chat.fil.push(bulle(Genre::Application, "[Bool3D] Le passage 1 n'est pas dans le code : renvoie le bloc corrigé."));
        chat.fil.push(bulle(Genre::Ia, "Voici la correction.\n```bool3d-modifs\n```"));
        chat.fil.push(bulle(Genre::Note(NoteKind::Success), "code modifié (Ctrl+Z pour annuler)"));
        chat.fil.push(bulle(Genre::Note(NoteKind::Info), "3 passages remplacés"));
        for b in &mut chat.fil {
            montrer(&chat.filtre, b);
        }
        assert_eq!(chat.fil[1].vu, "L'objet transparent a été supprimé.");
        let image = crate::testing::capture::rendre(&mut chat.view(), 520, 420);
        if let Some(d) = std::env::var_os("RUSTUI_CAPTURE") {
            image.save_png(std::path::Path::new(&d).join("ia_notes.png")).unwrap();
        }
    }
}
