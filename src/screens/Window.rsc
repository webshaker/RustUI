//! La fenetre d'une application decrite par ecrans.
//!
//! ```ignore
//! let mut window = Window::new("Mon application", 1600.0, 1000.0);
//! let home = window.add_screen("home");
//! home.add_menu(draw_menu);
//! let split = home.add_splitter(Direction::Horizontal, [1, 2, 1]);
//! split.add_panel(draw_left);
//! window.show("home");
//! window.run(Document::default())
//! ```
//!
//! Les donnees de l'application (`D`, par exemple une classe `Document`) ne
//! sont qu'a un endroit : les fonctions de remplissage les lisent, les actions
//! les modifient. Le moteur graphique (iced) reste cache ici.

use std::cell::RefCell;
use std::rc::Rc;

use iced::keyboard::{self, Key, Modifiers, key::Named};
use iced::widget::{column, stack};
use iced::{Element, Length, Subscription, Task, Theme};

use crate::colors::*;
import { Action, Actions, MenuBar, Msg, Panel, Payload, enregistrer } from "./Panel.rsc";
import { Choix, Effet, SuiteRang } from "./effects.rsc";
import { attendre_ouverture } from "./ouvrir_avec_liste.rsc";
import { Agir, commencer_description, decrire_panneau, finir_description, libelle_court, noeud, premier_texte, renumeroter } from "./decrire.rsc";
import { UiKind } from "./UiKind.rsc";
import { UiNode } from "./UiNode.rsc";
import { UiAction, UiRequest } from "./UiRequest.rsc";
import { UiReply } from "./UiReply.rsc";
import { ClicSimule, activer_reperes, demander_clic, reperer } from "./reperes.rsc";
import { Direction, Fill, Node, Screen, ScreenDef, SplitDef } from "./Screen.rsc";
import { Place, Poignees } from "./Poignees.rsc";
import { ContextMenu } from "./ContextMenu.rsc";
import { Pisteur } from "./Pisteur.rsc";
import { Mesure } from "./Mesure.rsc";
import { chrono_action, chrono_actif, chrono_debut_vue, chrono_etape, installer_chrono, nommer_cible, RappelChrono } from "./chrono.rsc";
import { Stage, Timing } from "./Timing.rsc";

/// Taille minimale d'une place quand on tire une bordure, sans `Panel::set_min_size`.
const TAILLE_MIN: f32 = 40.0;

/// Une touche de raccourci, lue depuis un texte comme « Ctrl+S » ou « F5 ».
#[derive(Debug, Clone, PartialEq)]
pub(crate) struct Raccourci {
    ctrl: bool,
    shift: bool,
    alt: bool,
    touche: Touche,
}

#[derive(Debug, Clone, PartialEq)]
enum Touche {
    Nommee(Named),
    Caractere(String),
}

impl Raccourci {
    /// « Ctrl+Shift+Z », « F5 », « Delete », « R »...
    pub(crate) fn lire(texte: &str) -> Option<Self> {
        let mut r = Raccourci { ctrl: false, shift: false, alt: false, touche: Touche::Caractere(String::new()) };
        for partie in texte.split('+').map(str::trim) {
            match partie.to_lowercase().as_str() {
                "ctrl" | "control" => r.ctrl = true,
                "shift" | "maj" => r.shift = true,
                "alt" => r.alt = true,
                p => {
                    r.touche = match p {
                        "escape" | "echap" | "esc" => Touche::Nommee(Named::Escape),
                        "delete" | "suppr" => Touche::Nommee(Named::Delete),
                        "enter" | "entree" => Touche::Nommee(Named::Enter),
                        "tab" => Touche::Nommee(Named::Tab),
                        "space" | "espace" => Touche::Nommee(Named::Space),
                        "home" | "origine" => Touche::Nommee(Named::Home),
                        "end" | "fin" => Touche::Nommee(Named::End),
                        "backspace" => Touche::Nommee(Named::Backspace),
                        "up" => Touche::Nommee(Named::ArrowUp),
                        "down" => Touche::Nommee(Named::ArrowDown),
                        "left" => Touche::Nommee(Named::ArrowLeft),
                        "right" => Touche::Nommee(Named::ArrowRight),
                        f if f.starts_with('f') && f.len() > 1 => match f[1..].parse::<u8>().ok()? {
                            1 => Touche::Nommee(Named::F1),
                            2 => Touche::Nommee(Named::F2),
                            3 => Touche::Nommee(Named::F3),
                            4 => Touche::Nommee(Named::F4),
                            5 => Touche::Nommee(Named::F5),
                            6 => Touche::Nommee(Named::F6),
                            7 => Touche::Nommee(Named::F7),
                            8 => Touche::Nommee(Named::F8),
                            9 => Touche::Nommee(Named::F9),
                            10 => Touche::Nommee(Named::F10),
                            11 => Touche::Nommee(Named::F11),
                            12 => Touche::Nommee(Named::F12),
                            _ => return None,
                        },
                        c if c.chars().count() == 1 => Touche::Caractere(c.to_string()),
                        _ => return None,
                    }
                }
            }
        }
        Some(r)
    }

    /// La touche et les modificateurs que ce raccourci attend (pour simuler un appui).
    #[cfg(feature = "testing")]
    pub(crate) fn touche(&self) -> (Key, Modifiers) {
        let mut m = Modifiers::empty();
        if self.ctrl {
            m |= Modifiers::CTRL;
        }
        if self.shift {
            m |= Modifiers::SHIFT;
        }
        if self.alt {
            m |= Modifiers::ALT;
        }
        let k = match &self.touche {
            Touche::Nommee(n) => Key::Named(*n),
            Touche::Caractere(c) => Key::Character(c.as_str().into()),
        };
        (k, m)
    }

    pub(crate) fn correspond(&self, touche: &Key, m: Modifiers) -> bool {
        if m.control() != self.ctrl || m.shift() != self.shift || m.alt() != self.alt {
            return false;
        }
        match (&self.touche, touche.as_ref()) {
            (Touche::Nommee(n), Key::Named(k)) => *n == k,
            (Touche::Caractere(c), Key::Character(k)) => k.to_lowercase() == *c,
            _ => false,
        }
    }
}

thread_local! {
    /// Les touches que la fenetre prend en ce moment, relevees a chaque
    /// affichage (`Moteur::vue`) : les raccourcis de l'ecran affiche et de la
    /// fenetre ; avec une modale, seulement Echap ; Echap aussi quand un menu
    /// ou un menu contextuel est ouvert (il le ferme).
    static TOUCHES_DE_LA_FENETRE: RefCell<Vec<Raccourci>> = const { RefCell::new(Vec::new()) };
}

/// Vrai si la fenetre prend cet appui (un raccourci declare, comme un
/// accelerateur de menu) : une vue qui garde les touches pour l'application
/// (`View3d::set_key_events`, `View2d`) le laisse passer sans le capturer,
/// et la fenetre execute le raccourci, une seule fois.
#[cfg_attr(not(any(feature = "view3d", feature = "view2d")), allow(dead_code))]
pub(crate) fn touche_de_la_fenetre(touche: &Key, m: Modifiers) -> bool {
    TOUCHES_DE_LA_FENETRE.with(|t| t.borrow().iter().any(|r| r.correspond(touche, m)))
}

/// Pour une vue qui prend les touches : vrai si cet appui (`appui`) ou ce
/// relache est a laisser a la fenetre. Un appui laisse est retenu dans
/// `laissees`, pour laisser aussi son relache (meme si les raccourcis ont
/// change entre-temps : une modale ouverte par le raccourci).
#[cfg_attr(not(any(feature = "view3d", feature = "view2d")), allow(dead_code))]
pub(crate) fn laisser_a_la_fenetre(laissees: &mut Vec<Key>, touche: &Key, m: Modifiers, appui: bool) -> bool {
    // Maj relachee avant la lettre : « A » puis « a ».
    let meme = |a: &Key| match (a.as_ref(), touche.as_ref()) {
        (Key::Character(a), Key::Character(b)) => a.to_lowercase() == b.to_lowercase(),
        _ => a == touche,
    };
    if appui {
        let prise = touche_de_la_fenetre(touche, m);
        if prise && !laissees.iter().any(meme) {
            laissees.push(touche.clone());
        }
        prise
    } else if let Some(k) = laissees.iter().position(meme) {
        laissees.remove(k);
        true
    } else {
        false
    }
}

/// Remplace les touches que la fenetre prend (a l'affichage, et pour les tests).
pub(crate) fn prendre_les_touches(touches: Vec<Raccourci>) {
    TOUCHES_DE_LA_FENETRE.with(|t| *t.borrow_mut() = touches);
}

type TitreSelon<D> = Box<dyn Fn(&D) -> String>;
pub(crate) type Raccourcis<D> = Vec<(Raccourci, Box<dyn Fn(&mut D)>)>;
type Condition<D> = Box<dyn Fn(&D) -> bool>;
type Rappel<D> = Box<dyn Fn(&mut D)>;
/// Recoit une taille (largeur, hauteur).
type SurTaille<D> = Rc<dyn Fn(&mut D, f32, f32)>;
/// Enveloppe de toutes les actions (historique d'annulation, recalculs...).
type Enveloppe<D> = Box<dyn Fn(&mut D, &mut dyn FnMut(&mut D))>;
type Modales<D> = Vec<(Condition<D>, Fill<D>, f32)>;
/// Les menus contextuels : quand, quoi y mettre, la fermeture.
type RemplirContexte<D> = Box<dyn for<'a> Fn(&mut ContextMenu<'a, D>, &'a D)>;
type MenusContextuels<D> = Vec<(Condition<D>, RemplirContexte<D>, Rappel<D>)>;
type Minuteries<D> = Vec<(u64, Condition<D>, Box<dyn Fn(&mut D)>)>;
/// Passerelle vers une interface a `Message` (le temps d'une migration).
type Passerelle<D> = Box<dyn Fn(&mut D, Payload) -> Task<Msg>>;
type AbonnementsAnciens<D> = Box<dyn Fn(&D) -> Subscription<Msg>>;
type EcranSelon<D> = Box<dyn Fn(&D) -> &'static str>;
/// `add_automation` : la demande en attente, et ou ranger la reponse.
type Automatisation<D> = (Rc<dyn Fn(&mut D) -> Option<UiRequest>>, Rc<dyn Fn(&mut D, UiReply)>);

/// La fenetre : ses ecrans, ses raccourcis, son titre.
pub class Window<D> {
    pub(crate) titre: String,
    pub(crate) titre_selon: Option<TitreSelon<D>>,
    pub(crate) largeur: f32,
    pub(crate) hauteur: f32,
    /// Les ecrans, par nom.
    pub(crate) ecrans: Vec<(&'static str, Rc<RefCell<ScreenDef<D>>>)>,
    pub(crate) affiche: usize,
    /// L'ecran affiche, choisi par les donnees (`screen_from`).
    pub(crate) ecran_selon: Option<EcranSelon<D>>,
    pub(crate) raccourcis: Raccourcis<D>,
    pub(crate) modales: Modales<D>,
    pub(crate) contextes: MenusContextuels<D>,
    pub(crate) minuteries: Minuteries<D>,
    pub(crate) sur_fermeture: Option<Rappel<D>>,
    /// Recoit la taille de la fenetre (`on_resize`).
    pub(crate) sur_taille: Option<SurTaille<D>>,
    pub(crate) passerelle: Option<Passerelle<D>>,
    pub(crate) abonnements_anciens: Option<AbonnementsAnciens<D>>,
    pub(crate) premiere_tache: Option<Task<Msg>>,
    pub(crate) enveloppe: Option<Enveloppe<D>>,
    pub(crate) icone: Option<iced::window::Icon>,
    /// Recoit les rapports de temps (`on_timing`).
    pub(crate) sur_chrono: Option<RappelChrono>,
    pub(crate) automatisation: Option<Automatisation<D>>,

    pub fn new(title: impl Into<String>, width: f32, height: f32) -> Self {
        Self {
            titre: title.into(), titre_selon: None, largeur: width, hauteur: height, ecrans: vec![], affiche: 0, ecran_selon: None, raccourcis: vec![],
            modales: vec![], contextes: vec![], minuteries: vec![], sur_fermeture: None, sur_taille: None, passerelle: None, abonnements_anciens: None, premiere_tache: None, enveloppe: None, icone: None, sur_chrono: None, automatisation: None,
        }
    }

    /// Toute action de l'interface (bouton, menu, raccourci, minuterie, suite
    /// d'un dialogue) passe par `around` : par exemple pour garder l'etat
    /// precedent des donnees (annuler) ou recalculer ce qui en depend.
    pub fn around_actions(&mut self, around: impl Fn(&mut D, &mut dyn FnMut(&mut D)) + 'static) {
        self.enveloppe = Some(Box::new(around));
    }

    /// Une fenetre modale, par-dessus l'ecran tant que `when` est vrai
    /// (par exemple « des modifications seront perdues »). Une action de la
    /// modale remet la condition a faux pour la fermer.
    pub fn add_modal(&mut self, when: impl Fn(&D) -> bool + 'static, width: f32, fill: impl for<'a> Fn(&str, &mut Panel<'a, D>, &'a D) + 'static) {
        self.modales.push((Box::new(when), Rc::new(fill), width));
    }

    /// Un menu contextuel, ouvert tant que `when` est vrai, la ou etait la
    /// souris quand `when` est devenu vrai (le clic droit qui a mis les
    /// donnees a jour), rabattu dans la fenetre. `fill` y met ses entrees
    /// (`item`, `checked`, `separator`, `disabled`). Cliquer une entree lance
    /// son action (par `around_actions`), puis `on_close` ; un clic hors du
    /// menu ou Escape appelle `on_close` seul (hors `around_actions`), qui
    /// remet `when` a faux.
    pub fn add_context_menu(&mut self, when: impl Fn(&D) -> bool + 'static, fill: impl for<'a> Fn(&mut ContextMenu<'a, D>, &'a D) + 'static, on_close: impl Fn(&mut D) + 'static) {
        self.contextes.push((Box::new(when), Box::new(fill), Box::new(on_close)));
    }

    /// La croix de la fenetre appelle `action` au lieu de fermer ; elle
    /// ferme avec `rust_ui::quit()` (par exemple apres confirmation).
    pub fn on_close(&mut self, action: impl Fn(&mut D) + 'static) {
        self.sur_fermeture = Some(Box::new(action));
    }

    /// Lire l'interface et agir dessus depuis le code de l'application
    /// (pilotage, tests, accessibilite). Apres chaque mise a jour, RustUI
    /// appelle `poll` ; tant qu'il rend une demande, RustUI la traite et
    /// passe la reponse a `reply`.
    ///
    /// - `UiRequest::Describe` : l'arbre de ce qui est affiche
    ///   (`UiReply::Tree`) : la fenetre, la barre de menus, l'ecran (barre
    ///   d'outils, panneaux, barre d'etat), puis les modales ouvertes, la
    ///   plus haute d'abord. Chaque element a un identifiant (`UiNode::id`).
    /// - `UiRequest::Act { id, action }` : clique, coche ou saisit, comme
    ///   l'utilisateur, par `around_actions`. Refuse un element grise
    ///   (`Disabled`) ou sous une modale (`Covered`).
    ///
    /// ```ignore
    /// w.add_automation(|d: &mut Doc| d.demande_ui.take(), |d, r| d.reponse_ui = Some(r));
    /// // Puis, dans une minuterie : d.demande_ui = Some(UiRequest::Describe), et a la reponse :
    /// // let id = arbre.buttons_named("Preparer")[0].id;
    /// // d.demande_ui = Some(UiRequest::Act { id, action: UiAction::Click });
    /// ```
    pub fn add_automation(&mut self, poll: impl Fn(&mut D) -> Option<UiRequest> + 'static, reply: impl Fn(&mut D, UiReply) + 'static) {
        self.automatisation = Some((Rc::new(poll), Rc::new(reply)));
    }

    /// `action` recoit la taille de la fenetre (pixels logiques : celle de
    /// son contenu), au premier affichage puis a chaque changement ; hors
    /// `around_actions`. La taille d'un panneau : `Panel::on_resize`.
    pub fn on_resize(&mut self, action: impl Fn(&mut D, f32, f32) + 'static) {
        self.sur_taille = Some(Rc::new(action));
    }

    /// Le temps de l'interface : `report` recoit un `Timing` par entree
    /// (clic, touche), par geste (glisser, suite de crans de molette : un
    /// seul rapport a la fin) et par image sans entree (redessin), une fois
    /// l'image prete : l'entree et sa cible (« bouton « Ouvrir » »), les
    /// temps de l'action, de la vue, de la mise en page, du dessin, de
    /// chaque View3d (preparation, encodage, triangles, style, preparations
    /// en cours), la latence de l'entree a l'image, les images (moyenne,
    /// pire) et l'etape qui domine. `Timing` s'affiche en une ligne de
    /// journal (`{}`) ; a l'application de filtrer (un seuil, par exemple).
    ///
    /// L'image est prete quand la derniere View3d dessinee est encodee
    /// (ou le dessin fini sans View3d) : le temps de la carte graphique et
    /// de la presentation n'est pas mesure a part (iced n'ouvre pas les
    /// requetes d'horodatage) ; pendant un geste, il se lit dans l'intervalle
    /// entre deux images (`worst_frame`, l'etape `Other`).
    ///
    /// `report` est appele pendant l'affichage, sans les donnees (les donner
    /// demanderait un message, donc une image de plus par rapport) : il
    /// ecrit dans un journal partage (`Rc<RefCell<..>>`, fichier, canal).
    /// Sans `on_timing`, la mesure ne coute qu'une lecture de booleen par
    /// etape.
    pub fn on_timing(&mut self, report: impl Fn(&Timing) + 'static) {
        self.sur_chrono = Some(Rc::new(report));
    }

    /// Appelle `action` toutes les `millis` ms tant que `when` est vrai
    /// (option `tokio`).
    #[cfg(feature = "tokio")]
    pub fn add_timer(&mut self, millis: u64, when: impl Fn(&D) -> bool + 'static, action: impl Fn(&mut D) + 'static) {
        self.minuteries.push((millis, Box::new(when), Box::new(action)));
    }

    /// Passerelle de migration : les elements a `Message` places par
    /// `Panel::add_legacy` sont traites par `handler`, comme avant.
    pub fn legacy<M: Clone + Send + Sync + 'static>(&mut self, handler: impl Fn(&mut D, M) -> Task<M> + 'static) {
        self.passerelle = Some(Box::new(move |d, ancien| match ancien.0.downcast_ref::<M>() {
            Some(m) => handler(d, m.clone()).map(|m| Msg::Ancien(Payload(std::sync::Arc::new(m)))),
            None => Task::none(),
        }));
    }

    /// Tache de l'interface a `Message` a lancer au demarrage (par exemple
    /// ouvrir le fichier passe en argument).
    pub fn legacy_first<M: Send + Sync + 'static>(&mut self, task: Task<M>) {
        self.premiere_tache = Some(task.map(|m| Msg::Ancien(Payload(std::sync::Arc::new(m)))));
    }

    /// Abonnements de l'interface a `Message` (clavier, minuterie...).
    pub fn legacy_subscription<M: Send + Sync + 'static>(&mut self, f: impl Fn(&D) -> Subscription<M> + 'static) {
        self.abonnements_anciens = Some(Box::new(move |d| f(d).map(|m| Msg::Ancien(Payload(std::sync::Arc::new(m))))));
    }

    /// L'indice de l'ecran `nom` ; un nom inconnu est une erreur de programmation.
    fn indice(&self, nom: &str) -> usize {
        self.ecrans.iter().position(|(n, _)| *n == nom).unwrap_or_else(|| {
            let connus: Vec<_> = self.ecrans.iter().map(|(n, _)| *n).collect();
            panic!("ecran inconnu : « {nom} » (ecrans declares : {connus:?})")
        })
    }

    /// Titre calcule depuis les donnees (par exemple le nom du fichier ouvert).
    pub fn title_from(&mut self, f: impl Fn(&D) -> String + 'static) {
        self.titre_selon = Some(Box::new(f));
    }

    /// Un nouvel ecran, a remplir.
    /// Son nom le designe partout (`show`, `screen_item`, `add_screen_button`)
    /// et arrive aux fonctions de remplissage.
    pub fn add_screen(&mut self, name: &'static str) -> Screen<D> {
        assert!(self.ecrans.iter().all(|(n, _)| *n != name), "ecran declare deux fois : « {name} »");
        let def = Rc::new(RefCell::new(ScreenDef { menu: None, toolbar: None, statusbar: None, content: vec![], raccourcis: vec![] }));
        self.ecrans.push((name, def.clone()));
        Screen { name, def }
    }

    /// L'ecran affiche au demarrage.
    pub fn show(&mut self, name: &str) {
        self.affiche = self.indice(name);
    }

    /// L'ecran affiche est choisi par les donnees : `f` rend son nom. Les
    /// actions changent alors d'ecran en changeant les donnees (un onglet
    /// courant dans le document, par exemple) ; `show_screen` et les boutons
    /// d'ecran sont sans effet.
    pub fn screen_from(&mut self, f: impl Fn(&D) -> &'static str + 'static) {
        self.ecran_selon = Some(Box::new(f));
    }

    /// Un raccourci clavier de toute la fenetre : « Ctrl+S », « F5 », « Delete »...
    /// Tant qu'une modale est ouverte, seul « Escape » est transmis.
    pub fn add_shortcut(&mut self, keys: &str, action: impl Fn(&mut D) + 'static) {
        let r = Raccourci::lire(keys).unwrap_or_else(|| panic!("raccourci illisible : {keys}"));
        self.raccourcis.push((r, Box::new(action)));
    }

    /// L'icone de la fenetre : `rgba`, 4 octets par pixel, `width` x `height`.
    pub fn set_icon(&mut self, rgba: Vec<u8>, width: u32, height: u32) {
        let icone = iced::window::icon::from_rgba(rgba, width, height).unwrap_or_else(|e| panic!("icone invalide : {e}"));
        self.icone = Some(icone);
    }

    /// L'icone de la fenetre, lue dans un fichier image (PNG...) ; option `image`.
    #[cfg(feature = "image")]
    pub fn set_icon_file(&mut self, path: impl AsRef<std::path::Path>) -> Result<(), String> {
        let chemin = path.as_ref();
        let icone = iced::window::icon::from_file(chemin).map_err(|e| format!("{} : {e}", chemin.display()))?;
        self.icone = Some(icone);
        Ok(())
    }

    /// Ouvre la fenetre avec ces donnees, et la fait vivre jusqu'a sa fermeture.
    pub fn run(mut self, data: D) -> crate::AppResult
    where
        D: 'static,
    {
        let premiere = self.premiere_tache.take().unwrap_or_else(Task::none);
        let reglages = iced::window::Settings {
            size: iced::Size::new(self.largeur, self.hauteur),
            exit_on_close_request: self.sur_fermeture.is_none(),
            icon: self.icone.take(),
            ..Default::default()
        };
        let moteur = Moteur::new(self, data);
        // iced 0.14 veut une fonction de demarrage `Fn` : elle n'est appelee qu'une fois.
        let depart = std::cell::RefCell::new(Some((moteur, premiere)));
        let demarrer = move || depart.borrow_mut().take().expect("demarrage appele une seule fois");
        iced::application(demarrer, Moteur::<D>::mise_a_jour, Moteur::<D>::vue)
            .title(Moteur::<D>::titre)
            .subscription(Moteur::<D>::abonnements)
            .theme(|_: &Moteur<D>| Theme::Dark)
            .antialiasing(true)
            .window(reglages)
            .run()
    }
}

/// Pour le chronometre : le rang de l'action d'un message (sa cible), et ce
/// qui l'a lance quand aucune entree ne l'a fait.
fn cause(m: &Msg) -> (Option<usize>, &'static str) {
    match m {
        Msg::Action(i) | Msg::ContextItem(_, i) | Msg::Text(i, _) | Msg::Toggle(i, _) | Msg::Event(i, _) | Msg::Direct(i, _) => (Some(*i), "message"),
        Msg::Timer(_) => (None, "minuterie"),
        Msg::Fichier(..) => (None, "fichier"),
        Msg::Fermeture => (None, "fermeture"),
        _ => (None, "message"),
    }
}

/// Une action, passee par l'enveloppe si la fenetre en a une.
fn executer<D>(enveloppe: &Option<Enveloppe<D>>, doc: &mut D, action: impl FnOnce(&mut D)) {
    match enveloppe {
        Some(e) => {
            let mut action = Some(action);
            e(doc, &mut |d| {
                if let Some(a) = action.take() {
                    a(d)
                }
            });
        }
        None => action(doc),
    }
}

/// Marque un element et tout ce qu'il contient comme recouvert par une modale.
fn recouvrir(n: &mut UiNode) {
    n.covered = true;
    n.children.iter_mut().for_each(recouvrir);
}

/// Ce qui tourne : la description de la fenetre, les donnees, l'etat de l'interface.
pub(crate) struct Moteur<D> {
    pub(crate) fenetre: Window<D>,
    pub(crate) doc: D,
    menu_ouvert: Option<usize>,
    sous_menu: Option<usize>,
    actions: Actions<D>,
    /// Les decoupages de l'affichage en cours (refaits a chaque affichage),
    /// designes par leur rang dans `Msg::Resize`.
    decoupages: RefCell<Vec<Rc<RefCell<SplitDef<D>>>>>,
    /// Suites des dialogues de fichier en cours (`Box<dyn Fn(&mut D, PathBuf)>`).
    suites: std::collections::HashMap<u64, Box<dyn std::any::Any>>,
    prochaine_suite: u64,
    /// Ou est la souris, et la taille de la fenetre (retenues par `Pisteur`).
    souris: Rc<std::cell::Cell<iced::Point>>,
    taille: Rc<std::cell::Cell<iced::Size>>,
    /// Ou s'est ouvert chaque menu contextuel (`None` : ferme).
    ouverts: RefCell<Vec<Option<iced::Point>>>,
}

impl<D: 'static> Moteur<D> {
    pub(crate) fn new(fenetre: Window<D>, doc: D) -> Self {
        let taille = Rc::new(std::cell::Cell::new(iced::Size::new(fenetre.largeur, fenetre.hauteur)));
        installer_chrono(fenetre.sur_chrono.clone());
        Moteur { fenetre, doc, menu_ouvert: None, sous_menu: None, actions: RefCell::new(vec![]), decoupages: RefCell::new(vec![]), suites: Default::default(), prochaine_suite: 0, souris: Default::default(), taille, ouverts: RefCell::new(vec![]) }
    }

    /// Ou est ouvert chaque menu contextuel : a la souris quand sa condition
    /// devient vraie, puis la, tant qu'elle le reste.
    fn contextes(&self) -> Vec<Option<iced::Point>> {
        let mut ouverts = self.ouverts.borrow_mut();
        ouverts.resize(self.fenetre.contextes.len(), None);
        for ((quand, _, _), ou) in self.fenetre.contextes.iter().zip(ouverts.iter_mut()) {
            *ou = quand(&self.doc).then(|| ou.unwrap_or_else(|| self.souris.get()));
        }
        ouverts.clone()
    }

    /// Ferme le menu contextuel `k` s'il est ouvert (`on_close`).
    fn fermer_contexte(&mut self, k: usize) {
        if let Some((quand, _, fermer)) = self.fenetre.contextes.get(k)
            && quand(&self.doc)
        {
            fermer(&mut self.doc);
        }
    }

    fn titre(&self) -> String {
        match &self.fenetre.titre_selon {
            Some(f) => f(&self.doc),
            None => self.fenetre.titre.clone(),
        }
    }

    /// L'indice de l'ecran affiche (choisi par les donnees, s'il y a lieu).
    pub(crate) fn ecran(&self) -> usize {
        match &self.fenetre.ecran_selon {
            Some(f) => self.fenetre.indice(f(&self.doc)),
            None => self.fenetre.affiche,
        }
    }

    /// Une modale est ouverte.
    fn modale(&self) -> bool {
        self.fenetre.modales.iter().any(|(quand, _, _)| quand(&self.doc))
    }

    /// Les touches que `Msg::Key` traiterait maintenant (voir
    /// `touche_de_la_fenetre`) : les raccourcis de l'ecran (`ecran`) et de la
    /// fenetre, Echap seul avec une modale, Echap pour fermer un menu.
    fn touches_prises(&self, ecran: &Raccourcis<D>) -> Vec<Raccourci> {
        let modale = self.modale();
        let echap = |r: &Raccourci| r.touche == Touche::Nommee(Named::Escape);
        let mut t: Vec<Raccourci> = ecran.iter().chain(&self.fenetre.raccourcis).map(|(r, _)| r).filter(|r| !modale || echap(r)).cloned().collect();
        if self.menu_ouvert.is_some() || self.fenetre.contextes.iter().any(|(quand, _, _)| quand(&self.doc)) {
            t.push(Raccourci { ctrl: false, shift: false, alt: false, touche: Touche::Nommee(Named::Escape) });
        }
        t
    }

    pub(crate) fn mise_a_jour(&mut self, m: Msg) -> Task<Msg> {
        let chrono = chrono_actif().then(|| (std::time::Instant::now(), cause(&m)));
        let tache = self.traiter(m);
        // Les demandes de l'application sur l'interface (`add_automation`).
        let tache = Task::batch([tache, self.automatiser()]);
        // Un menu contextuel qui vient de s'ouvrir retient la souris.
        self.contextes();
        // Ce que les actions ont demande en plus (fichier, ecran, quitter...).
        // Avec un arbre a l'ecran : le defilement suit sa ligne choisie, si
        // elle a change (apres la nouvelle mise en page).
        let suivre = if crate::widgets::suivi_selection::arbre_vu() {
            iced::advanced::widget::operate(crate::widgets::suivi_selection::Reveler::default())
        } else {
            Task::none()
        };
        let taches = Task::batch([tache, self.effets(), suivre]);
        if let Some((debut, (rang, cause))) = chrono {
            chrono_action(debut, rang, cause);
        }
        taches
    }

    /// Traite les demandes de `add_automation`, tant que `poll` en rend
    /// (16 au plus par mise a jour).
    fn automatiser(&mut self) -> Task<Msg> {
        let Some((poll, reply)) = self.fenetre.automatisation.clone() else { return Task::none() };
        let mut taches = vec![];
        for _ in 0..16 {
            let Some(demande) = poll(&mut self.doc) else { break };
            let (reponse, tache) = self.repondre(demande);
            taches.push(tache);
            reply(&mut self.doc, reponse);
        }
        Task::batch(taches)
    }

    /// Decrit l'interface, et fait l'action demandee sur l'element trouve.
    /// La description remplit les panneaux comme un affichage : leurs
    /// actions vont dans un registre a part, rendu ensuite a l'affichage en
    /// cours (dont les widgets designent les leurs par leur rang).
    fn repondre(&mut self, demande: UiRequest) -> (UiReply, Task<Msg>) {
        let affichees = self.actions.take();
        let decoupages = self.decoupages.take();
        commencer_description();
        let mut arbre = self.decrire();
        let agir = finir_description();
        let agir = renumeroter(&mut arbre, agir);
        let reponse = match demande {
            UiRequest::Describe => (UiReply::Tree(arbre), Task::none()),
            UiRequest::Click { x, y, button, double, modifiers } => {
                demander_clic(ClicSimule { position: iced::Point::new(x, y), bouton: button, double, touches: modifiers });
                (UiReply::Clicked(arbre.at(x, y).cloned()), Task::none())
            }
            UiRequest::Act { id, action } => match (arbre.get(id), agir.get(id)) {
                (None, _) | (_, None) => (UiReply::NotFound, Task::none()),
                (Some(n), _) if n.covered => (UiReply::Covered, Task::none()),
                (Some(n), _) if !n.enabled => (UiReply::Disabled, Task::none()),
                (Some(_), Some(a)) => match (a.clone(), action) {
                    (Some(Agir::Clic(m)), UiAction::Click) => (UiReply::Done, self.traiter(m)),
                    (Some(Agir::Coche(i)), UiAction::Check(v)) => (UiReply::Done, self.traiter(Msg::Toggle(i, v))),
                    // Une case se clique aussi : elle change d'etat.
                    (Some(Agir::Coche(i)), UiAction::Click) => {
                        let coche = arbre.get(id).is_some_and(|n| n.selected);
                        (UiReply::Done, self.traiter(Msg::Toggle(i, !coche)))
                    }
                    (Some(Agir::Texte(i)), UiAction::SetText(t)) => (UiReply::Done, self.traiter(Msg::Text(i, t))),
                    _ => (UiReply::WrongAction, Task::none()),
                },
            },
        };
        *self.actions.borrow_mut() = affichees;
        *self.decoupages.borrow_mut() = decoupages;
        reponse
    }

    /// Un panneau a remplir ; avec `add_automation`, il porte son chemin
    /// dans la fenetre (`chemin`), qui repere ses elements (`reperes.rsc`).
    fn panneau(&self, horizontal: bool, chemin: &str) -> Panel<'_, D> {
        let mut p = Panel::new(&self.actions, horizontal);
        if self.fenetre.automatisation.is_some() {
            p.chemin = chemin.to_string();
        }
        p
    }

    /// L'arbre de ce qui est affiche (pendant une description : voir `decrire.rsc`).
    fn decrire(&self) -> UiNode {
        let mut fenetre = noeud(UiKind::Window, self.titre(), None);
        fenetre.rect = Some(iced::Rectangle::with_size(self.taille.get()));
        let (id, ecran) = &self.fenetre.ecrans[self.ecran()];
        let (id, ecran): (&str, _) = (id, ecran.borrow());
        let modales: Vec<usize> = (0..self.fenetre.modales.len()).filter(|&k| (self.fenetre.modales[k].0)(&self.doc)).collect();
        let recouvert = !modales.is_empty();
        if let Some(f) = &ecran.menu {
            let mut barre = MenuBar::new(&self.actions);
            f(id, &mut barre, &self.doc);
            let mut n = noeud(UiKind::MenuBar, "", None);
            fn entree(e: &crate::MenuItem<Msg>) -> UiNode {
                let mut n = noeud(UiKind::MenuItem, e.label.to_string(), e.message.clone().map(Agir::Clic));
                n.enabled = e.message.is_some() || !e.children.is_empty();
                n.children = e.children.iter().map(entree).collect();
                n
            }
            for m in &barre.menus {
                let mut menu = noeud(UiKind::Menu, m.label.to_string(), None);
                menu.children = m.items.iter().map(entree).collect();
                n.children.push(menu);
            }
            for b in &barre.buttons {
                let mut bouton = noeud(UiKind::Button, b.tooltip.as_deref().map(libelle_court).unwrap_or_else(|| format!("{:?}", b.icon)), b.message.clone().map(Agir::Clic));
                bouton.enabled = b.message.is_some();
                bouton.selected = b.active;
                bouton.tooltip = b.tooltip.as_deref().map(str::to_string);
                n.children.push(bouton);
            }
            fenetre.children.push(n);
        }
        let mut page = noeud(UiKind::Screen, id, None);
        if let Some(f) = &ecran.toolbar {
            let mut p = self.panneau(true, "b");
            f(id, &mut p, &self.doc);
            page.children.push(decrire_panneau(&p, UiKind::Toolbar, ""));
        }
        page.children.extend(ecran.content.iter().enumerate().filter_map(|(i, n)| self.decrire_place(n, id, &format!("c{i}"))));
        if let Some(f) = &ecran.statusbar {
            let mut p = self.panneau(true, "s");
            f(id, &mut p, &self.doc);
            page.children.push(decrire_panneau(&p, UiKind::StatusBar, ""));
        }
        fenetre.children.push(page);
        if recouvert {
            for n in fenetre.children.iter_mut() {
                recouvrir(n);
            }
        }
        // Les modales, la plus haute (la derniere dessinee) d'abord.
        for (rang, &k) in modales.iter().rev().enumerate() {
            let mut p = self.panneau(false, &format!("m{k}"));
            (self.fenetre.modales[k].1)(id, &mut p, &self.doc);
            let mut m = decrire_panneau(&p, UiKind::Modal, "");
            m.label = premier_texte(&m);
            m.value = Some(k.to_string());
            if rang > 0 {
                recouvrir(&mut m);
            }
            fenetre.children.push(m);
        }
        fenetre
    }

    /// Une place de l'ecran, comme `place` : un panneau, ou un decoupage.
    fn decrire_place(&self, n: &Node<D>, id: &str, chemin: &str) -> Option<UiNode> {
        match n {
            Node::Panel(f) => {
                let mut p = self.panneau(false, chemin);
                f(id, &mut p, &self.doc);
                (!p.cache).then(|| decrire_panneau(&p, UiKind::Panel, ""))
            }
            Node::Split(rc) => {
                let s = rc.borrow();
                let mut n = noeud(UiKind::Split, "", None);
                n.children = s.children.iter().enumerate().filter_map(|(k, e)| self.decrire_place(e, id, &format!("{chemin}.{k}"))).collect();
                Some(n)
            }
        }
    }

    fn traiter(&mut self, m: Msg) -> Task<Msg> {
        match m {
            Msg::Direct(i, p) => {
                if let Some(Action::Direct(f)) = self.actions.borrow().get(i) {
                    f(&mut self.doc, &p);
                }
            }
            Msg::Action(i) => {
                match self.actions.borrow().get(i) {
                    Some(Action::Simple(f)) => executer(&self.fenetre.enveloppe, &mut self.doc, |d| f(d)),
                    Some(Action::Brute(f)) => match f.downcast_ref::<Box<dyn Fn(&mut D)>>() {
                        Some(f) => executer(&self.fenetre.enveloppe, &mut self.doc, |d| f(d)),
                        None => debug_assert!(false, "Input::on_submit : l'action ne prend pas le document de cette fenetre"),
                    },
                    _ => {}
                }
                self.menu_ouvert = None;
                self.sous_menu = None;
            }
            Msg::ContextItem(k, i) => {
                if let Some(Action::Simple(f)) = self.actions.borrow().get(i) {
                    executer(&self.fenetre.enveloppe, &mut self.doc, |d| f(d));
                }
                self.fermer_contexte(k);
            }
            Msg::ContextClose(k) => self.fermer_contexte(k),
            Msg::Text(i, t) => {
                if let Some(Action::Text(f)) = self.actions.borrow().get(i) {
                    executer(&self.fenetre.enveloppe, &mut self.doc, |d| f(d, t));
                }
            }
            Msg::Toggle(i, v) => {
                if let Some(Action::Toggle(f)) = self.actions.borrow().get(i) {
                    executer(&self.fenetre.enveloppe, &mut self.doc, |d| f(d, v));
                }
            }
            Msg::Event(i, p) => {
                if let Some(Action::Event(f)) = self.actions.borrow().get(i) {
                    executer(&self.fenetre.enveloppe, &mut self.doc, |d| f(d, &p));
                }
            }
            Msg::Show(nom) => {
                self.fenetre.affiche = self.fenetre.indice(nom);
                self.menu_ouvert = None;
            }
            Msg::OpenMenu(i) => {
                self.menu_ouvert = if self.menu_ouvert == Some(i) { None } else { Some(i) };
                self.sous_menu = None;
            }
            Msg::OpenSubmenu(k) => self.sous_menu = Some(k),
            Msg::CloseMenus => {
                self.menu_ouvert = None;
                self.sous_menu = None;
            }
            Msg::Key(touche, mods) => {
                let echap = touche == Key::Named(Named::Escape);
                let contexte = self.fenetre.contextes.iter().rposition(|(quand, _, _)| quand(&self.doc));
                if echap && self.menu_ouvert.is_some() {
                    self.menu_ouvert = None;
                } else if echap && let Some(k) = contexte {
                    self.fermer_contexte(k);
                } else if echap || !self.modale() {
                    // Les raccourcis de l'ecran, puis ceux de la fenetre.
                    let ecran = self.fenetre.ecrans[self.ecran()].1.clone();
                    let ecran = ecran.borrow();
                    let trouve = |l: &Raccourcis<D>| l.iter().position(|(r, _)| r.correspond(&touche, mods));
                    if let Some(k) = trouve(&ecran.raccourcis) {
                        executer(&self.fenetre.enveloppe, &mut self.doc, |d| (ecran.raccourcis[k].1)(d));
                    } else if let Some(k) = trouve(&self.fenetre.raccourcis) {
                        executer(&self.fenetre.enveloppe, &mut self.doc, |d| (self.fenetre.raccourcis[k].1)(d));
                    }
                }
            }
            Msg::Fichier(id, chemin, rang) => {
                if let (Some(suite), Some(chemin)) = (self.suites.remove(&id), chemin) {
                    if let Some(f) = suite.downcast_ref::<Box<dyn Fn(&mut D, std::path::PathBuf)>>() {
                        executer(&self.fenetre.enveloppe, &mut self.doc, |d| f(d, chemin));
                    } else if let Some(f) = suite.downcast_ref::<SuiteRang<D>>() {
                        executer(&self.fenetre.enveloppe, &mut self.doc, |d| f(d, chemin, rang));
                    }
                }
            }
            Msg::Timer(k) => {
                if let Some((_, _, f)) = self.fenetre.minuteries.get(k) {
                    executer(&self.fenetre.enveloppe, &mut self.doc, |d| f(d));
                }
            }
            #[cfg(feature = "ia")]
            Msg::Sondes => {
                for a in self.actions.borrow().iter() {
                    if let Action::Sonde { relever, actif: true } = a {
                        relever(&mut self.doc);
                    }
                }
            }
            Msg::Resize(k, parts) => {
                if let Some(s) = self.decoupages.borrow().get(k) {
                    let mut s = s.borrow_mut();
                    let n = s.children.len();
                    if s.weights.len() < n {
                        s.weights.resize(n, 1);
                    }
                    for (enfant, part) in parts {
                        if let Some(w) = s.weights.get_mut(enfant) {
                            *w = part;
                        }
                    }
                }
            }
            Msg::ResizeEnd(k) => {
                let s = self.decoupages.borrow().get(k).cloned();
                if let Some(s) = s {
                    let (f, parts) = {
                        let s = s.borrow();
                        (s.sur_redim.clone(), s.weights.clone())
                    };
                    if let Some(f) = f {
                        f(&mut self.doc, &parts);
                    }
                }
            }
            Msg::Fermeture => {
                if let Some(f) = &self.fenetre.sur_fermeture {
                    executer(&self.fenetre.enveloppe, &mut self.doc, |d| f(d));
                }
            }
            Msg::Ancien(a) => {
                if let Some(p) = &self.fenetre.passerelle {
                    return p(&mut self.doc, a);
                }
            }
            Msg::Rien => {}
            Msg::Quit => return iced::exit(),
        }
        Task::none()
    }

    /// Execute les effets demandes par les actions (voir `effects.rsc`).
    fn effets(&mut self) -> Task<Msg> {
        let mut taches = vec![];
        for e in super::effects::prendre() {
            match e {
                Effet::Ecran(nom) => self.fenetre.affiche = self.fenetre.indice(&nom),
                Effet::Copier(t) => taches.push(iced::clipboard::write(t)),
                Effet::Focus(nom) => {
                    // `focus` met aussi le curseur a la fin du texte.
                    taches.push(iced::widget::operation::focus(iced::widget::Id::from(nom)));
                }
                Effet::Quitter => taches.push(iced::exit()),
                Effet::Fichier { titre, filtres, choix, dossier, liste, suite } => {
                    let id = self.prochaine_suite;
                    self.prochaine_suite += 1;
                    self.suites.insert(id, suite);
                    if let Some(liste) = liste {
                        // Avec une liste de choix : la fenetre de `ouvrir_avec_liste.rsc`.
                        let rendu = move |r: Option<(std::path::PathBuf, usize)>| match r {
                            Some((chemin, rang)) => Msg::Fichier(id, Some(chemin), rang),
                            None => Msg::Fichier(id, None, 0),
                        };
                        taches.push(Task::perform(attendre_ouverture(titre, filtres, dossier, liste), rendu));
                        continue;
                    }
                    let mut d = rfd::AsyncFileDialog::new().set_title(&titre);
                    for (nom, ext) in &filtres {
                        d = d.add_filter(nom, ext);
                    }
                    if let Some(dossier) = dossier {
                        d = d.set_directory(dossier);
                    }
                    let rendu = move |h: Option<rfd::FileHandle>| Msg::Fichier(id, h.map(|h| h.path().to_path_buf()), 0);
                    taches.push(match choix {
                        Choix::Enregistrer(nom) => Task::perform(d.set_file_name(nom).save_file(), rendu),
                        Choix::Ouvrir => Task::perform(d.pick_file(), rendu),
                        Choix::Dossier => Task::perform(d.pick_folder(), rendu),
                    });
                }
            }
        }
        Task::batch(taches)
    }

    pub(crate) fn vue(&self) -> Element<'_, Msg> {
        let debut = chrono_actif().then(std::time::Instant::now);
        chrono_debut_vue();
        let vue = self.vue_sans_chrono();
        if let Some(d) = debut {
            chrono_etape(d, Stage::View);
        }
        vue
    }

    fn vue_sans_chrono(&self) -> Element<'_, Msg> {
        // Les actions de l'affichage precedent ne servent plus.
        self.actions.borrow_mut().clear();
        // Avec `add_automation`, chaque element est repere (son rectangle).
        activer_reperes(self.fenetre.automatisation.is_some());
        self.decoupages.borrow_mut().clear();
        let (id, ecran) = &self.fenetre.ecrans[self.ecran()];
        let (id, ecran): (&str, _) = (id, ecran.borrow());
        prendre_les_touches(self.touches_prises(&ecran.raccourcis));
        let (mut menus, mut boutons) = (vec![], vec![]);
        if let Some(f) = &ecran.menu {
            let mut barre = MenuBar::new(&self.actions);
            f(id, &mut barre, &self.doc);
            (menus, boutons) = (barre.menus, barre.buttons);
            for b in &boutons {
                if let Some(Msg::Action(i)) = &b.message {
                    nommer_cible(*i, || match &b.tooltip {
                        Some(t) => format!("bouton « {t} »"),
                        None => format!("bouton {:?}", b.icon),
                    });
                }
            }
        }
        let mut page = column![];
        if !menus.is_empty() || !boutons.is_empty() {
            page = page.push(crate::menu_bar_with_buttons(&menus, &boutons, self.menu_ouvert, Msg::OpenMenu));
        }
        if let Some(f) = &ecran.toolbar {
            let mut p = self.panneau(true, "b");
            f(id, &mut p, &self.doc);
            page = page.push(reperer(p.into_element(PANEL_BG), || "b".into())).push(crate::horizontal_separator());
        }
        let contenu: Vec<Element<'_, Msg>> = ecran.content.iter().enumerate().filter_map(|(i, n)| self.place(n, id, &format!("c{i}"))).map(|(e, ..)| e).collect();
        page = page.push(column(contenu).height(Length::Fill));
        if let Some(f) = &ecran.statusbar {
            let mut p = self.panneau(true, "s");
            p.espacement = Some(12);
            f(id, &mut p, &self.doc);
            page = page.push(crate::horizontal_separator()).push(reperer(p.into_element(MENU_BG), || "s".into()));
        }
        let deroulant = crate::menu_dropdown_sub(&menus, self.menu_ouvert, self.sous_menu, Msg::CloseMenus, Msg::OpenSubmenu);
        let mut couches = stack![page.width(Length::Fill).height(Length::Fill), deroulant];
        for (k, (quand, f, largeur)) in self.fenetre.modales.iter().enumerate() {
            if quand(&self.doc) {
                let mut p = self.panneau(false, &format!("m{k}"));
                f(id, &mut p, &self.doc);
                couches = couches.push(crate::modal(reperer(p.into_content(), || format!("m{k}")), *largeur, Msg::Rien));
            }
        }
        // Les menus contextuels, par-dessus tout.
        for (k, ou) in self.contextes().into_iter().enumerate() {
            if let Some(ou) = ou {
                let mut m = ContextMenu::new(&self.actions, k);
                (self.fenetre.contextes[k].1)(&mut m, &self.doc);
                couches = couches.push(m.element(ou, self.taille.get()));
            }
        }
        let tout: Element<'_, Msg> = Pisteur::new(couches, self.souris.clone(), self.taille.clone()).into();
        match &self.fenetre.sur_taille {
            Some(f) => {
                let f = f.clone();
                let i = enregistrer(&self.actions, Action::Direct(Box::new(move |d, p: &Payload| {
                    if let Some(s) = p.0.downcast_ref::<iced::Size>() {
                        f(d, s.width, s.height);
                    }
                })));
                Mesure::new(tout, move |s| Msg::Direct(i, Payload(std::sync::Arc::new(s)))).into()
            }
            None => tout,
        }
    }

    /// Une place de l'ecran : un panneau rempli, ou un decoupage ; avec la
    /// largeur et la hauteur fixes, et la taille minimale, demandees par le
    /// panneau. `None` : cache.
    #[allow(clippy::type_complexity)]
    fn place(&self, n: &Node<D>, id: &str, chemin: &str) -> Option<(Element<'_, Msg>, Option<f32>, Option<f32>, Option<f32>)> {
        match n {
            Node::Panel(f) => {
                let mut p = self.panneau(false, chemin);
                f(id, &mut p, &self.doc);
                if p.cache {
                    return None;
                }
                let (largeur, hauteur, min) = (p.largeur, p.hauteur, p.taille_min);
                Some((reperer(p.into_element(PANEL_BG), || chemin.to_string()), largeur, hauteur, min))
            }
            Node::Split(rc) => {
                let rang = {
                    let mut d = self.decoupages.borrow_mut();
                    d.push(rc.clone());
                    d.len() - 1
                };
                let s = rc.borrow();
                let mut parts: Vec<Element<'_, Msg>> = vec![];
                let mut places: Vec<Place> = vec![];
                for (k, enfant) in s.children.iter().enumerate() {
                    let Some((e, largeur, hauteur, min)) = self.place(enfant, id, &format!("{chemin}.{k}")) else { continue };
                    let fixe = match s.direction {
                        Direction::Horizontal => largeur.is_some(),
                        Direction::Vertical => hauteur.is_some(),
                    };
                    places.push(Place { enfant: k, part: !fixe, min: min.unwrap_or(TAILLE_MIN) });
                    if !parts.is_empty() {
                        parts.push(match s.direction {
                            Direction::Horizontal => crate::vertical_separator(),
                            Direction::Vertical => crate::horizontal_separator(),
                        });
                    }
                    let part = Length::FillPortion(s.weights.get(k).copied().unwrap_or(1));
                    parts.push(match s.direction {
                        Direction::Horizontal => iced::widget::container(e).width(largeur.map(Length::Fixed).unwrap_or(part)).height(Length::Fill).into(),
                        Direction::Vertical => iced::widget::container(e).height(hauteur.map(Length::Fixed).unwrap_or(part)).width(Length::Fill).into(),
                    });
                }
                if parts.is_empty() {
                    return None;
                }
                let e: Element<'_, Msg> = match s.direction {
                    Direction::Horizontal => iced::widget::row(parts).height(Length::Fill).into(),
                    Direction::Vertical => iced::widget::column(parts).width(Length::Fill).into(),
                };
                Some((Poignees::new(e, s.direction, places, rang).into(), None, None, None))
            }
        }
    }

    fn abonnements(&self) -> Subscription<Msg> {
        // Les touches qu'aucun widget n'a prises (comme `on_key_press` en 0.13).
        let mut a = vec![keyboard::listen().filter_map(|e| match e {
            keyboard::Event::KeyPressed { key, modifiers, .. } => Some(Msg::Key(key, modifiers)),
            _ => None,
        })];
        if self.fenetre.sur_fermeture.is_some() {
            a.push(iced::window::close_requests().map(|_| Msg::Fermeture));
        }
        #[cfg(feature = "tokio")]
        for (k, (ms, quand, _)) in self.fenetre.minuteries.iter().enumerate() {
            if quand(&self.doc) {
                // `with` : l'indice suit l'abonnement sans capture (exige par iced).
                a.push(iced::time::every(std::time::Duration::from_millis(*ms)).with(k).map(|(k, _)| Msg::Timer(k)));
            }
        }
        // Une reponse d'IA arrive : la relever souvent, et seulement alors.
        #[cfg(feature = "ia")]
        if self.actions.borrow().iter().any(|a| matches!(a, Action::Sonde { actif: true, .. })) {
            a.push(iced::time::every(std::time::Duration::from_millis(50)).map(|_| Msg::Sondes));
        }
        if let Some(f) = &self.fenetre.abonnements_anciens {
            a.push(f(&self.doc));
        }
        Subscription::batch(a)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn les_raccourcis_se_lisent_comme_on_les_ecrit() {
        let r = Raccourci::lire("Ctrl+S").unwrap();
        assert!(r.correspond(&Key::Character("s".into()), Modifiers::CTRL));
        assert!(!r.correspond(&Key::Character("s".into()), Modifiers::empty()));
        let f5 = Raccourci::lire("F5").unwrap();
        assert!(f5.correspond(&Key::Named(Named::F5), Modifiers::empty()));
        assert!(Raccourci::lire("Ctrl+Shift+Z").unwrap().correspond(&Key::Character("Z".into()), Modifiers::CTRL | Modifiers::SHIFT));
        assert!(Raccourci::lire("Truc").is_none());
    }

    #[derive(Default)]
    struct Doc {
        compteur: i32,
        titre: String,
    }

    /// Le moteur sans fenetre : on affiche, puis on envoie ce qu'un clic enverrait.
    fn moteur() -> Moteur<Doc> {
        let mut w = Window::new("Essai", 800.0, 600.0);
        let accueil = w.add_screen("accueil");
        let reglages = w.add_screen("reglages");
        accueil.add_menu(|_, m: &mut MenuBar<Doc>, _| {
            m.menu("Ecran").screen_item("Reglages", "reglages");
        });
        let s = accueil.add_splitter(Direction::Horizontal, [1, 2]);
        s.add_panel(|ecran, p: &mut Panel<Doc>, d| {
            assert_eq!(ecran, "accueil");
            p.add_text(format!("{}", d.compteur));
            p.add_button("+", |d: &mut Doc| d.compteur += 1);
        });
        s.add_panel(|_, p: &mut Panel<Doc>, _| { p.add_screen_button("Reglages", "reglages"); });
        reglages.add_panel(|_, p: &mut Panel<Doc>, d| { p.add_input("Titre", &d.titre, |d: &mut Doc, t| d.titre = t); });
        w.add_shortcut("Ctrl+R", |d: &mut Doc| d.compteur = 0);
        w.show("accueil");
        Moteur::new(w, Doc::default())
    }

    #[test]
    fn un_bouton_modifie_les_donnees_et_un_nom_change_d_ecran() {
        let mut m = moteur();
        let _ = m.vue();
        // Le bouton « + » est la seule action enregistree par l'accueil.
        let _ = m.mise_a_jour(Msg::Action(0));
        let _ = m.mise_a_jour(Msg::Action(0));
        assert_eq!(m.doc.compteur, 2);
        let _ = m.mise_a_jour(Msg::Key(Key::Character("r".into()), Modifiers::CTRL));
        assert_eq!(m.doc.compteur, 0);
        let _ = m.mise_a_jour(Msg::Show("reglages"));
        let _ = m.vue();
        let _ = m.mise_a_jour(Msg::Text(0, "Bonjour".into()));
        assert_eq!(m.doc.titre, "Bonjour");
    }

    /// `Input::on_submit` : Entree appelle l'action (`Msg::Action` de son
    /// rang) ; `focus_input` demande le focus du champ nomme par `Input::id`.
    #[test]
    fn entree_dans_un_champ_et_focus_demande() {
        let mut w = Window::new("Essai", 800.0, 600.0);
        let a = w.add_screen("a");
        a.add_panel(|_, p: &mut Panel<Doc>, d| {
            p.add_input("Chercher", &d.titre, |d: &mut Doc, t| d.titre = t)
                .id("recherche")
                .on_submit(|d: &mut Doc| d.compteur += 1);
            p.add_button("Ctrl+F", |_: &mut Doc| crate::focus_input("recherche"));
        });
        w.show("a");
        let mut m = Moteur::new(w, Doc::default());
        let _ = m.vue();
        // Rangs : 0 la saisie, 1 le bouton, 2 Entree (enregistree a l'affichage du panneau).
        let _ = m.mise_a_jour(Msg::Action(2));
        let _ = m.mise_a_jour(Msg::Action(2));
        assert_eq!(m.doc.compteur, 2);
        let _ = m.mise_a_jour(Msg::Text(0, "abc".into()));
        assert_eq!(m.doc.titre, "abc");
        // Le bouton demande le focus : l'effet est pris par le moteur.
        let _ = m.mise_a_jour(Msg::Action(1));
        assert!(super::super::effects::prendre().is_empty(), "l'effet Focus est execute par le moteur");
        crate::focus_input("recherche");
        assert!(matches!(&super::super::effects::prendre()[..], [Effet::Focus(n)] if n == "recherche"));
    }

    /// RUSTUI_CAPTURE=dossier : enregistre l'accueil en PNG pour le regarder.
    #[cfg(feature = "testing")]
    #[test]
    fn capture_de_l_accueil() {
        if let Some(d) = std::env::var_os("RUSTUI_CAPTURE") {
            let m = moteur();
            crate::testing::capture_png(&mut m.vue(), 900, 400, &std::path::PathBuf::from(d).join("accueil.png"));
        }
    }

    #[test]
    #[should_panic(expected = "ecran inconnu")]
    fn un_nom_d_ecran_inconnu_est_signale() {
        moteur().fenetre.show("ailleurs");
    }

    #[test]
    fn une_action_peut_changer_d_ecran_et_une_modale_s_affiche_selon_les_donnees() {
        let mut w = Window::new("Essai", 800.0, 600.0);
        let a = w.add_screen("a");
        w.add_screen("b");
        a.add_panel(|_, p: &mut Panel<Doc>, _| {
            p.add_button("aller", |d: &mut Doc| {
                d.compteur = 7;
                crate::show_screen("b");
            });
        });
        // Modale visible quand le compteur vaut 7 ; son bouton la referme.
        w.add_modal(|d: &Doc| d.compteur == 7, 300.0, |_, p: &mut Panel<Doc>, _| { p.add_button("ok", |d: &mut Doc| d.compteur = 0); });
        let mut m = Moteur::new(w, Doc::default());
        let _ = m.vue();
        let _ = m.mise_a_jour(Msg::Action(0));
        assert_eq!((m.doc.compteur, m.fenetre.affiche), (7, 1), "action executee, puis ecran « b »");
        let _ = m.vue();
        // L'ecran « b » est vide : la seule action est le bouton de la modale.
        let _ = m.mise_a_jour(Msg::Action(0));
        assert_eq!(m.doc.compteur, 0);
    }

    #[derive(Debug, Clone)]
    enum Ancien_ {
        Plus(i32),
    }

    #[test]
    fn la_passerelle_traite_les_messages_d_avant() {
        let mut w = Window::new("Essai", 800.0, 600.0);
        w.add_screen("a").add_panel(|_, p: &mut Panel<Doc>, _| p.add_legacy(iced::widget::button("+").on_press(Ancien_::Plus(2))));
        w.legacy(|d: &mut Doc, m: Ancien_| {
            let Ancien_::Plus(n) = m;
            d.compteur += n;
            Task::none()
        });
        let mut m = Moteur::new(w, Doc::default());
        let _ = m.vue();
        let _ = m.mise_a_jour(Msg::Ancien(Payload(std::sync::Arc::new(Ancien_::Plus(2)))));
        assert_eq!(m.doc.compteur, 2);
    }

    /// L'ecran suit les donnees ; les raccourcis de l'ecran passent avant ceux
    /// de la fenetre ; une modale ne laisse passer que « Escape ».
    #[test]
    fn ecran_choisi_par_les_donnees_raccourcis_d_ecran_et_modale() {
        let mut w = Window::new("Essai", 800.0, 600.0);
        let a = w.add_screen("a");
        w.add_screen("b");
        w.screen_from(|d: &Doc| if d.compteur >= 10 { "b" } else { "a" });
        a.add_shortcut("R", |d: &mut Doc| d.compteur += 10);
        w.add_shortcut("R", |d: &mut Doc| d.compteur += 1);
        w.add_shortcut("Escape", |d: &mut Doc| d.titre.clear());
        w.add_modal(|d: &Doc| !d.titre.is_empty(), 300.0, |_, _, _| {});
        let mut m = Moteur::new(w, Doc::default());
        let r = || Msg::Key(Key::Character("r".into()), Modifiers::empty());
        let _ = m.mise_a_jour(r());
        assert_eq!((m.doc.compteur, m.ecran()), (10, 1), "raccourci de « a », puis ecran « b »");
        let _ = m.mise_a_jour(r());
        assert_eq!(m.doc.compteur, 11, "sur « b », celui de la fenetre");
        m.doc.titre = "modale".into();
        let _ = m.mise_a_jour(r());
        assert_eq!(m.doc.compteur, 11, "la modale garde le clavier");
        let _ = m.mise_a_jour(Msg::Key(Key::Named(Named::Escape), Modifiers::empty()));
        assert!(m.doc.titre.is_empty(), "sauf Escape");
    }

    /// L'affichage publie les touches que la fenetre prend (pour les vues qui
    /// gardent les touches) : les raccourcis de l'ecran et de la fenetre ;
    /// avec une modale, Echap seul. Une vue laisse l'appui et son relache.
    #[test]
    fn les_touches_que_la_fenetre_prend() {
        let mut w = Window::new("Essai", 800.0, 600.0);
        let a = w.add_screen("a");
        a.add_shortcut("R", |d: &mut Doc| d.compteur += 10);
        w.add_shortcut("F1", |d: &mut Doc| d.compteur += 1);
        w.add_shortcut("Escape", |d: &mut Doc| d.titre.clear());
        w.add_modal(|d: &Doc| !d.titre.is_empty(), 300.0, |_, _, _| {});
        let mut m = Moteur::new(w, Doc::default());
        let rien = Modifiers::empty();
        let (f1, r, echap, l) = (Key::Named(Named::F1), Key::Character("r".into()), Key::Named(Named::Escape), Key::Character("m".into()));
        drop(m.vue());
        assert!(touche_de_la_fenetre(&f1, rien) && touche_de_la_fenetre(&r, rien) && touche_de_la_fenetre(&echap, rien));
        assert!(!touche_de_la_fenetre(&l, rien), "pas un raccourci");
        assert!(!touche_de_la_fenetre(&f1, Modifiers::SHIFT), "Maj+F1 n'est pas F1");
        m.doc.titre = "modale".into();
        drop(m.vue());
        assert!(!touche_de_la_fenetre(&f1, rien) && !touche_de_la_fenetre(&r, rien), "la modale garde le clavier");
        assert!(touche_de_la_fenetre(&echap, rien), "sauf Echap");

        // L'appui laisse, puis son relache ; « R » relache apres Maj : « r ».
        prendre_les_touches(vec![Raccourci::lire("Shift+R").unwrap()]);
        let mut laissees = vec![];
        assert!(laisser_a_la_fenetre(&mut laissees, &Key::Character("R".into()), Modifiers::SHIFT, true));
        assert!(!laisser_a_la_fenetre(&mut laissees, &l, rien, false), "une autre touche");
        prendre_les_touches(vec![]);
        assert!(laisser_a_la_fenetre(&mut laissees, &r, rien, false), "le relache, meme si les raccourcis ont change");
        assert!(!laisser_a_la_fenetre(&mut laissees, &r, rien, false), "une seule fois");
    }

    /// Un panneau cache laisse sa place ; un widget a evenements les rend a son action.
    #[test]
    fn panneau_cache_et_evenements_d_un_widget() {
        let mut w = Window::new("Essai", 800.0, 600.0);
        let s = w.add_screen("a").add_splitter(Direction::Horizontal, [1, 1]);
        s.add_panel(|_, p: &mut Panel<Doc>, _| {
            p.set_width(200.0);
            p.hide();
        });
        s.add_panel(|_, p: &mut Panel<Doc>, d| {
            p.add_widget(iced::widget::slider(0.0..=10.0, d.compteur as f32, |v| v), |d: &mut Doc, v: f32| d.compteur = v as i32);
        });
        let mut m = Moteur::new(w, Doc::default());
        let _ = m.vue();
        let _ = m.mise_a_jour(Msg::Event(0, Payload(std::sync::Arc::new(4.0_f32))));
        assert_eq!(m.doc.compteur, 4);
        let ecran = m.fenetre.ecrans[0].1.clone();
        let ecran = ecran.borrow();
        let (_, largeur, ..) = m.place(&ecran.content[0], "a", "c0").unwrap();
        assert_eq!(largeur, None, "seul le second panneau reste : pas de largeur fixe");
    }

    /// Icone de fenetre ; bouton a image d'une barre d'outils, avec bulle et etat enfonce.
    #[cfg(feature = "image")]
    #[test]
    fn icone_et_bouton_a_image() {
        let mut w = Window::new("Essai", 800.0, 600.0);
        w.set_icon(vec![255; 4 * 2 * 2], 2, 2);
        assert!(w.icone.is_some());
        assert!(w.set_icon_file("introuvable.png").is_err());
        w.add_screen("a").add_toolbar(|_, p: &mut Panel<Doc>, d| {
            p.add_image_button("images/outil.png", |d: &mut Doc| d.compteur += 1).tooltip("Outil").selected(d.compteur > 0);
        });
        let mut m = Moteur::new(w, Doc::default());
        let _ = m.vue();
        let _ = m.mise_a_jour(Msg::Action(0));
        assert_eq!(m.doc.compteur, 1);
    }

    /// Tire la bordure d'un decoupage a la souris : appuyer en `de`, aller en
    /// `a`, lacher ; rend les messages emis par l'interface.
    #[cfg(feature = "testing")]
    fn tirer(m: &Moteur<Doc>, de: iced::Point, a: iced::Point) -> Vec<Msg> {
        use iced::advanced::{Shell, clipboard, layout, widget::Tree};
        use iced::{Event, Rectangle, Size, mouse};
        let renderer = iced::Renderer::Secondary(iced_tiny_skia::Renderer::new(iced::Font::DEFAULT, iced::Pixels(16.0)));
        let mut vue = m.vue();
        let mut arbre = Tree::new(&vue);
        let taille = Size::new(800.0, 600.0);
        let racine = vue.as_widget_mut().layout(&mut arbre, &renderer, &layout::Limits::new(Size::ZERO, taille));
        let zone = Rectangle::with_size(taille);
        let mut messages = vec![];
        let evenements = [
            (de, mouse::Event::ButtonPressed(mouse::Button::Left)),
            (a, mouse::Event::CursorMoved { position: a }),
            (a, mouse::Event::ButtonReleased(mouse::Button::Left)),
        ];
        for (p, e) in evenements {
            let mut shell = Shell::new(&mut messages);
            vue.as_widget_mut().update(
                &mut arbre,
                &Event::Mouse(e),
                layout::Layout::new(&racine),
                mouse::Cursor::Available(p),
                &renderer,
                &mut clipboard::Null,
                &mut shell,
                &zone,
            );
        }
        messages
    }

    /// La mise en page a `taille`, puis un mouvement de souris : rend les
    /// messages emis par l'interface.
    #[cfg(feature = "testing")]
    fn afficher(m: &Moteur<Doc>, taille: iced::Size) -> Vec<Msg> {
        use iced::advanced::{Shell, clipboard, layout, widget::Tree};
        use iced::{Event, Point, Rectangle, mouse};
        let renderer = iced::Renderer::Secondary(iced_tiny_skia::Renderer::new(iced::Font::DEFAULT, iced::Pixels(16.0)));
        let mut vue = m.vue();
        let mut arbre = Tree::new(&vue);
        let racine = vue.as_widget_mut().layout(&mut arbre, &renderer, &layout::Limits::new(iced::Size::ZERO, taille));
        let mut messages = vec![];
        for _ in 0..2 {
            let mut shell = Shell::new(&mut messages);
            let p = Point::new(10.0, 10.0);
            vue.as_widget_mut().update(
                &mut arbre,
                &Event::Mouse(mouse::Event::CursorMoved { position: p }),
                layout::Layout::new(&racine),
                mouse::Cursor::Available(p),
                &renderer,
                &mut clipboard::Null,
                &mut shell,
                &Rectangle::with_size(taille),
            );
        }
        messages
    }

    /// `Window::on_resize` recoit la taille de la fenetre, `Panel::on_resize`
    /// celle d'un panneau apres la mise en page ; une fois par taille, hors
    /// `around_actions`.
    #[cfg(feature = "testing")]
    #[test]
    fn la_taille_de_la_fenetre_et_d_un_panneau() {
        let mut w = Window::new("Essai", 800.0, 600.0);
        w.around_actions(|d: &mut Doc, action| {
            d.compteur += 100;
            action(d);
        });
        w.on_resize(|d: &mut Doc, l, h| d.titre = format!("{d_titre} fenetre {l}x{h}", d_titre = d.titre));
        let s = w.add_screen("a").add_splitter(Direction::Horizontal, [1, 3]);
        s.add_panel(|_, _: &mut Panel<Doc>, _| {});
        s.add_panel(|_, p: &mut Panel<Doc>, _| p.on_resize(|d: &mut Doc, l, h| d.titre = format!("{d_titre} panneau {l}x{h}", d_titre = d.titre)));
        let mut m = Moteur::new(w, Doc::default());
        let messages = afficher(&m, iced::Size::new(800.0, 600.0));
        assert_eq!(messages.len(), 2, "une fois chacun, pas a chaque evenement : {messages:?}");
        for msg in messages {
            let _ = m.mise_a_jour(msg);
        }
        let titre = m.doc.titre.clone();
        assert!(titre.contains("fenetre 800x600"), "{titre}");
        // Le panneau de droite : les trois quarts, moins la moitie du separateur.
        let l: f32 = titre.split("panneau ").nth(1).unwrap().split('x').next().unwrap().parse().unwrap();
        assert!((595.0..=600.0).contains(&l), "{titre}");
        assert!(titre.ends_with("x600") || titre.contains("x600 "), "{titre}");
        assert_eq!(m.doc.compteur, 0, "hors around_actions");
        // Une autre taille : de nouveau.
        m.doc.titre.clear();
        for msg in afficher(&m, iced::Size::new(1000.0, 500.0)) {
            let _ = m.mise_a_jour(msg);
        }
        assert!(m.doc.titre.contains("fenetre 1000x500"), "{}", m.doc.titre);
    }

    /// La bordure entre deux panneaux se tire : seules les deux voisines
    /// changent, chacune garde sa taille minimale ; `on_resize` au lacher.
    #[cfg(feature = "testing")]
    #[test]
    fn la_bordure_d_un_splitter_se_tire() {
        use iced::Point;
        let mut w = Window::new("Essai", 800.0, 600.0);
        let s = w.add_screen("a").add_splitter(Direction::Horizontal, [1, 1, 2]);
        s.add_panel(|_, _: &mut Panel<Doc>, _| {});
        s.add_panel(|_, p: &mut Panel<Doc>, _| p.set_min_size(100.0));
        // La troisieme place est elle-meme decoupee (de haut en bas).
        let bas = s.add_splitter(Direction::Vertical, [1, 1]);
        bas.add_panel(|_, _: &mut Panel<Doc>, _| {});
        bas.add_panel(|_, _: &mut Panel<Doc>, _| {});
        s.on_resize(|d: &mut Doc, parts| d.titre = format!("{parts:?}"));
        let mut m = Moteur::new(w, Doc::default());

        // Places de 200, 200 et 400 px (moins les separateurs) : bordure vers x = 200.
        let messages = tirer(&m, Point::new(200.0, 300.0), Point::new(300.0, 300.0));
        assert!(matches!(messages.last(), Some(Msg::ResizeEnd(_))), "{messages:?}");
        for msg in messages {
            let _ = m.mise_a_jour(msg);
        }
        let parts = s.weights();
        assert!((299..=301).contains(&parts[0]), "{parts:?}");
        assert!((98..=100).contains(&parts[1]), "la voisine de droite perd ce que gagne la gauche : {parts:?}");
        assert!((397..=400).contains(&parts[2]), "la troisieme ne bouge pas : {parts:?}");
        assert_eq!(m.doc.titre, format!("{parts:?}"), "on_resize recoit les parts au lacher");

        // Trop loin : la place du milieu garde ses 100 px minimum.
        let messages = tirer(&m, Point::new(300.0, 300.0), Point::new(390.0, 300.0));
        for msg in messages {
            let _ = m.mise_a_jour(msg);
        }
        let parts = s.weights();
        assert!((98..=100).contains(&parts[1]), "taille minimale : {parts:?}");

        // Le decoupage imbrique se tire aussi (bordure vers y = 300, a droite).
        let messages = tirer(&m, Point::new(600.0, 300.0), Point::new(600.0, 150.0));
        for msg in messages {
            let _ = m.mise_a_jour(msg);
        }
        let parts = bas.weights();
        assert!((149..=151).contains(&parts[0]) && parts[1] > 440, "{parts:?}");

        // Loin d'une bordure, rien ne se tire.
        assert!(tirer(&m, Point::new(100.0, 300.0), Point::new(150.0, 300.0)).is_empty());
    }

    /// Vue 3D : la camera arrive dans le document sans passer par
    /// `around_actions` ; un clic (`Picked`) y passe, comme une action.
    #[cfg(feature = "view3d")]
    #[test]
    fn la_camera_d_une_vue_3d_n_est_pas_une_action() {
        use crate::view3d::{BackgroundPreset, Camera, RenderStyle, Sortie, View3d, View3dEvent};
        #[derive(Default)]
        struct Doc3 {
            vue: View3d,
            actions: u32,
            clics: u32,
            fond: Option<BackgroundPreset>,
            style: Option<RenderStyle>,
        }
        let mut w = Window::new("Essai", 800.0, 600.0);
        w.around_actions(|d: &mut Doc3, action| {
            d.actions += 1;
            action(d);
        });
        w.add_screen("a").add_panel(|_, p: &mut Panel<Doc3>, d| {
            p.add_view3d(&d.vue, |d: &mut Doc3| &mut d.vue, |d, ev| match ev {
                View3dEvent::Picked { .. } => d.clics += 1,
                View3dEvent::BackgroundChanged(f) => d.fond = Some(f),
                View3dEvent::RenderStyleChanged(s) => d.style = Some(s),
                _ => {}
            });
        });
        let mut m = Moteur::new(w, Doc3::default());
        let _ = m.vue();
        let camera = Camera { distance: 3.0, ..Camera::new() };
        let _ = m.mise_a_jour(Msg::Direct(0, Payload(std::sync::Arc::new(Sortie::Camera(camera)))));
        assert_eq!((m.doc.vue.camera(), m.doc.actions), (camera, 0));
        let clic = Sortie::Event(View3dEvent::Picked { hit: None, button: iced::mouse::Button::Left, modifiers: Modifiers::empty() });
        let _ = m.mise_a_jour(Msg::Event(1, Payload(std::sync::Arc::new(clic))));
        assert_eq!((m.doc.clics, m.doc.actions), (1, 1));
        // Un fond choisi a l'icone : range dans la vue, puis annonce ; pas une action.
        let fond = Sortie::Fond(BackgroundPreset::LightGrey);
        let _ = m.mise_a_jour(Msg::Direct(0, Payload(std::sync::Arc::new(fond))));
        assert_eq!(m.doc.vue.background_preset(), Some(BackgroundPreset::LightGrey));
        assert_eq!((m.doc.fond, m.doc.actions), (Some(BackgroundPreset::LightGrey), 1));
        // De meme pour le style de rendu.
        let _ = m.mise_a_jour(Msg::Direct(0, Payload(std::sync::Arc::new(Sortie::Style(RenderStyle::Sketch)))));
        assert_eq!((m.doc.vue.render_style(), m.doc.style, m.doc.actions), (RenderStyle::Sketch, Some(RenderStyle::Sketch), 1));
    }

    /// Une modale a editeur en lecture seule puis bouton « Fermer » (Bool3D) :
    /// le clic sur le bouton passe, l'editeur ait le focus ou non. Les
    /// clics balaient la colonne du milieu, de haut en bas.
    #[cfg(feature = "testing")]
    #[test]
    fn le_bouton_sous_un_editeur_dans_une_modale() {
        use crate::editor::{Action, Content, TextEditor};
        use iced::Point;
        use iced::mouse::{Button, Event as Souris};
        struct DocModale {
            texte: Content,
            ouverte: bool,
            editions: u32,
        }
        let fenetre = || {
        let mut w = Window::new("Essai", 800.0, 600.0);
        w.add_screen("a").add_panel(|_, p: &mut Panel<DocModale>, _| { p.add_text("fond"); });
        w.add_modal(|d: &DocModale| d.ouverte, 760.0, |_, p: &mut Panel<DocModale>, d| {
            p.add_title("Messages");
            p.add_line("Pieces", "3");
            p.add_button("Cube", |_: &mut DocModale| {}).flat().mono().size(12);
            let editeur = TextEditor::new(&d.texte).on_action(|a| a).font(iced::Font::MONOSPACE).size(12).height(iced::Length::Fixed(380.0)).line_numbers(false);
            p.add_widget(editeur, |d: &mut DocModale, a: Action| {
                if !a.is_edit() {
                    d.editions += 1;
                }
            });
            p.add_button("Fermer", |d: &mut DocModale| d.ouverte = false);
        });
        w
        };
        for focus in [false, true] {
            let mut m = Moteur::new(fenetre(), DocModale { texte: Content::with_text(&"une ligne du journal\n".repeat(40)), ouverte: true, editions: 0 });
            let _ = m.vue();
            if focus {
                // Un clic dans l'editeur (vers le milieu de la fenetre) lui donne le focus.
                let p = Point::new(400.0, 300.0);
                for msg in souris(&m, &[(p, Souris::CursorMoved { position: p }), (p, Souris::ButtonPressed(Button::Left)), (p, Souris::ButtonReleased(Button::Left))]) {
                    let _ = m.mise_a_jour(msg);
                }
                assert!(m.doc.editions > 0, "le clic est arrive a l'editeur");
            }
            // Les boutons sont a gauche dans la modale : la bande x de 30 a 70.
            let mut y = 0.0;
            while m.doc.ouverte && y < 600.0 {
                for x in [30.0, 50.0, 70.0] {
                    let p = Point::new(x, y);
                    for msg in souris(&m, &[(p, Souris::CursorMoved { position: p }), (p, Souris::ButtonPressed(Button::Left)), (p, Souris::ButtonReleased(Button::Left))]) {
                        let _ = m.mise_a_jour(msg);
                    }
                }
                y += 4.0;
            }
            assert!(!m.doc.ouverte, "focus {focus} : « Fermer » n'a jamais repondu");
        }
    }

    #[derive(Default)]
    struct DocMenu {
        ouvert: bool,
        lisse: bool,
        supprime: bool,
        echap: u32,
        fermetures: u32,
        actions: u32,
    }

    /// Un moteur a menu contextuel, et les messages qu'emettent les
    /// evenements souris envoyes a son affichage (800 x 600).
    #[cfg(feature = "testing")]
    fn souris<D: 'static>(m: &Moteur<D>, evenements: &[(iced::Point, iced::mouse::Event)]) -> Vec<Msg> {
        use iced::advanced::{Shell, clipboard, layout, widget::Tree};
        use iced::{Event, Rectangle, Size, mouse};
        let renderer = crate::testing::capture::moteur();
        let mut vue = m.vue();
        let mut arbre = Tree::new(&vue);
        let taille = Size::new(800.0, 600.0);
        let racine = vue.as_widget_mut().layout(&mut arbre, &renderer, &layout::Limits::new(Size::ZERO, taille));
        let mut messages = vec![];
        for (p, e) in evenements {
            let mut shell = Shell::new(&mut messages);
            vue.as_widget_mut().update(&mut arbre, &Event::Mouse(*e), layout::Layout::new(&racine), mouse::Cursor::Available(*p), &renderer, &mut clipboard::Null, &mut shell, &Rectangle::with_size(taille));
        }
        messages
    }

    /// Le menu s'ouvre la ou etait la souris, rabattu dans la fenetre ; une
    /// entree lance son action (par `around_actions`) puis ferme ; un clic
    /// dehors ou Escape ferme seulement.
    #[cfg(feature = "testing")]
    #[test]
    fn menu_contextuel_a_la_souris_avec_cases() {
        use iced::Point;
        use iced::mouse::{Button, Event as Souris};
        let mut w = Window::new("Essai", 800.0, 600.0);
        w.add_screen("accueil").add_panel(|_, p: &mut Panel<DocMenu>, _| { p.add_text("vide"); });
        w.add_shortcut("Escape", |d: &mut DocMenu| d.echap += 1);
        w.around_actions(|d: &mut DocMenu, f| {
            d.actions += 1;
            f(d)
        });
        w.add_context_menu(
            |d: &DocMenu| d.ouvert,
            |m: &mut ContextMenu<DocMenu>, d: &DocMenu| {
                m.checked("Lisser", d.lisse, |d: &mut DocMenu| d.lisse = !d.lisse).separator();
                m.item("Supprimer", |d: &mut DocMenu| d.supprime = true);
                m.disabled("Exporter");
            },
            |d: &mut DocMenu| {
                d.ouvert = false;
                d.fermetures += 1;
            },
        );
        let mut m = Moteur::new(w, DocMenu::default());
        let traiter = |m: &mut Moteur<DocMenu>, messages: Vec<Msg>| {
            for msg in messages {
                let _ = m.mise_a_jour(msg);
            }
        };
        let ouvrir = |m: &mut Moteur<DocMenu>, p: Point| {
            // La souris passe en `p`, puis l'application ouvre le menu (son clic droit).
            let s = souris(&*m, &[(p, Souris::CursorMoved { position: p })]);
            assert!(s.is_empty(), "{s:?}");
            m.doc.ouvert = true;
            let _ = m.mise_a_jour(Msg::Rien);
        };

        // Au coin bas-droit : rabattu (250 de large ; 3 entrees de 31 + un
        // separateur de 9 + les marges 8 : 110 de haut).
        ouvrir(&mut m, Point::new(790.0, 590.0));
        // RUSTUI_CAPTURE=dossier : le menu en PNG, pour le regarder.
        if let Some(d) = std::env::var_os("RUSTUI_CAPTURE") {
            crate::testing::capture::rendre(&mut m.vue(), 800, 600).save_png(std::path::Path::new(&d).join("menu_contextuel.png")).unwrap();
        }
        assert_eq!(m.ouverts.borrow()[0], Some(Point::new(790.0, 590.0)));
        let (x, y) = (800.0 - 250.0 - 4.0, 600.0 - 110.0 - 4.0);
        // La souris bouge : le menu reste ou il s'est ouvert.
        let s = souris(&m, &[(Point::new(100.0, 100.0), Souris::CursorMoved { position: Point::new(100.0, 100.0) })]);
        assert!(s.is_empty());
        assert_eq!(m.contextes()[0], Some(Point::new(790.0, 590.0)));

        // La premiere entree (cochable) : action par around_actions, puis fermeture.
        let premiere = Point::new(x + 60.0, y + 4.0 + 15.0);
        let s = souris(&m, &[(premiere, Souris::ButtonPressed(Button::Left)), (premiere, Souris::ButtonReleased(Button::Left))]);
        assert!(matches!(s.as_slice(), [Msg::ContextItem(0, _)]), "{s:?}");
        traiter(&mut m, s);
        assert!(m.doc.lisse && !m.doc.ouvert);
        assert_eq!((m.doc.actions, m.doc.fermetures), (1, 1));
        assert_eq!(m.contextes()[0], None);

        // Rouvert ailleurs : a la nouvelle place. L'entree grisee ne fait rien.
        ouvrir(&mut m, Point::new(100.0, 50.0));
        let grisee = Point::new(160.0, 50.0 + 4.0 + 31.0 + 9.0 + 31.0 + 15.0);
        // Le separateur non plus.
        let trait_ = Point::new(160.0, 50.0 + 4.0 + 31.0 + 4.0);
        let s = souris(&m, &[(trait_, Souris::ButtonPressed(Button::Left))]);
        assert!(matches!(s.as_slice(), [Msg::Rien]), "{s:?}");
        let s = souris(&m, &[(grisee, Souris::ButtonPressed(Button::Left)), (grisee, Souris::ButtonReleased(Button::Left))]);
        assert!(matches!(s.as_slice(), [Msg::Rien]), "ni action ni fermeture : {s:?}");
        let deuxieme = Point::new(160.0, 50.0 + 4.0 + 31.0 + 9.0 + 15.0);
        let s = souris(&m, &[(deuxieme, Souris::ButtonPressed(Button::Left)), (deuxieme, Souris::ButtonReleased(Button::Left))]);
        traiter(&mut m, s);
        assert!(m.doc.supprime && !m.doc.ouvert);
        assert_eq!((m.doc.actions, m.doc.fermetures), (2, 2));

        // Un clic dehors : la fermeture seule, hors around_actions.
        ouvrir(&mut m, Point::new(100.0, 50.0));
        let dehors = Point::new(600.0, 400.0);
        let s = souris(&m, &[(dehors, Souris::ButtonPressed(Button::Left))]);
        assert!(matches!(s.as_slice(), [Msg::ContextClose(0)]), "{s:?}");
        traiter(&mut m, s);
        assert_eq!((m.doc.ouvert, m.doc.actions, m.doc.fermetures), (false, 2, 3));

        // Escape ferme le menu, sans le raccourci Escape de la fenetre ; menu ferme : le raccourci.
        ouvrir(&mut m, Point::new(100.0, 50.0));
        let echap = || Msg::Key(Key::Named(Named::Escape), Modifiers::empty());
        let _ = m.mise_a_jour(echap());
        assert_eq!((m.doc.ouvert, m.doc.fermetures, m.doc.echap), (false, 4, 0));
        let _ = m.mise_a_jour(echap());
        assert_eq!(m.doc.echap, 1);
    }

    #[cfg(feature = "testing")]
    #[derive(Default)]
    struct DocLecteur {
        lecture: bool,
        arrets: u32,
        actions: u32,
    }


    /// Un sous-menu ouvert se ferme quand la souris passe sur une autre entree
    /// du meme menu (simple ou a sous-menu), comme les menus Windows ; il reste
    /// ouvert tant qu'on va de son entree a lui.
    #[cfg(feature = "testing")]
    #[test]
    fn un_sous_menu_se_ferme_au_survol_d_une_autre_entree() {
        use iced::Point;
        use iced::mouse::{Button, Event as Souris};
        let mut w = Window::new("Essai", 800.0, 600.0);
        let accueil = w.add_screen("accueil");
        accueil.add_panel(|_, p: &mut Panel<DocLecteur>, _| { p.add_text("vide"); });
        accueil.add_menu(|_, m: &mut MenuBar<DocLecteur>, _| {
            m.menu("Fichier")
                .item("Planche des 4 vues", |_| {})
                .submenu("Exporter la video", |s| s.item("MP4", |d: &mut DocLecteur| d.arrets += 1))
                .submenu("Importer", |s| s.item("STL", |_| {}))
                .item("Quitter", |_| {});
        });
        let mut m = Moteur::new(w, DocLecteur::default());
        // Le centre de l'entree k du deroulant, et celui de la premiere entree d'un sous-menu de l'entree k.
        let entree = |k: usize| Point::new(60.0, 36.0 + 32.0 * k as f32 + 16.0);
        let sous = |k: usize| Point::new(4.0 + 230.0 + 60.0, 36.0 + 32.0 * k as f32 + 16.0);
        let passer = |m: &mut Moteur<DocLecteur>, points: &[Point]| {
            let evenements: Vec<_> = points.iter().map(|p| (*p, Souris::CursorMoved { position: *p })).collect();
            for msg in souris(&*m, &evenements) {
                let _ = m.mise_a_jour(msg);
            }
        };
        let cliquer = |m: &mut Moteur<DocLecteur>, p: Point| {
            for msg in souris(&*m, &[(p, Souris::CursorMoved { position: p }), (p, Souris::ButtonPressed(Button::Left)), (p, Souris::ButtonReleased(Button::Left))]) {
                let _ = m.mise_a_jour(msg);
            }
        };
        let _ = m.mise_a_jour(Msg::OpenMenu(0));
        // De l'entree au sous-menu : il reste ouvert, son entree marche.
        passer(&mut m, &[entree(0), entree(1)]);
        cliquer(&mut m, sous(1));
        assert_eq!(m.doc.arrets, 1, "le sous-menu ouvert au survol de son entree");
        // Rouvert, puis la souris passe sur une entree simple : il se ferme ;
        // un clic a sa place ne lance plus rien.
        let _ = m.mise_a_jour(Msg::OpenMenu(0));
        for autre in [0, 3] {
            passer(&mut m, &[entree(1)]);
            passer(&mut m, &[entree(1), entree(autre)]);
            assert!(m.menu_ouvert.is_some());
            cliquer(&mut m, sous(1));
            assert_eq!(m.doc.arrets, 1, "survol de l'entree {autre} : le sous-menu s'est ferme");
            let _ = m.mise_a_jour(Msg::OpenMenu(0));
        }
        // Et sur une autre entree a sous-menu : c'est le sien qui s'ouvre.
        passer(&mut m, &[entree(1)]);
        passer(&mut m, &[entree(1), entree(2)]);
        cliquer(&mut m, sous(1));
        assert_eq!(m.doc.arrets, 1, "le sous-menu d'Exporter s'est ferme");
    }
    /// Les separateurs des menus de la barre (`MenuBuilder::separator`,
    /// `SubMenu::separator`) : un trait de 9 px, inerte ; les entrees qui
    /// suivent et le sous-menu restent en face de la souris.
    #[cfg(feature = "testing")]
    #[test]
    fn les_separateurs_des_menus() {
        use iced::Point;
        use iced::mouse::{Button, Event as Souris};
        let mut w = Window::new("Essai", 800.0, 600.0);
        let accueil = w.add_screen("accueil");
        accueil.add_panel(|_, p: &mut Panel<DocLecteur>, _| { p.add_text("vide"); });
        accueil.add_menu(|_, m: &mut MenuBar<DocLecteur>, _| {
            m.menu("Fichier")
                .item("Nouveau", |d: &mut DocLecteur| d.arrets += 1)
                .separator()
                .item("Ouvrir", |d: &mut DocLecteur| d.arrets += 10)
                .separator()
                .submenu("Exporter", |s| {
                    s.item("STL", |d: &mut DocLecteur| d.arrets += 100);
                    s.separator();
                    s.item("PNG", |d: &mut DocLecteur| d.arrets += 1000);
                });
        });
        let mut m = Moteur::new(w, DocLecteur::default());
        // Le deroulant commence a 36 ; entrees de 32, separateurs de 9 :
        // Nouveau 36-68, trait 68-77, Ouvrir 77-109, trait 109-118, Exporter 118-150.
        let cliquer = |m: &mut Moteur<DocLecteur>, chemin: &[Point]| {
            let p = *chemin.last().unwrap();
            let mut ev: Vec<_> = chemin.iter().map(|q| (*q, Souris::CursorMoved { position: *q })).collect();
            ev.extend([(p, Souris::ButtonPressed(Button::Left)), (p, Souris::ButtonReleased(Button::Left))]);
            for msg in souris(&*m, &ev) {
                let _ = m.mise_a_jour(msg);
            }
        };
        let _ = m.mise_a_jour(Msg::OpenMenu(0));
        cliquer(&mut m, &[Point::new(60.0, 72.5)]);
        assert_eq!(m.doc.arrets, 0, "le trait ne lance rien");
        let _ = m.mise_a_jour(Msg::OpenMenu(0));
        cliquer(&mut m, &[Point::new(60.0, 93.0)]);
        assert_eq!(m.doc.arrets, 10, "Ouvrir, sous le premier trait");
        // Le sous-menu en face d'Exporter (en haut a 118) : STL 118-150, trait, PNG 159-191.
        let exporter = Point::new(60.0, 134.0);
        let _ = m.mise_a_jour(Msg::OpenMenu(0));
        cliquer(&mut m, &[exporter]);
        cliquer(&mut m, &[exporter, Point::new(294.0, 134.0)]);
        assert_eq!(m.doc.arrets, 110, "STL, en face d'Exporter");
        let _ = m.mise_a_jour(Msg::OpenMenu(0));
        cliquer(&mut m, &[exporter]);
        cliquer(&mut m, &[exporter, Point::new(294.0, 134.0), Point::new(294.0, 175.0)]);
        assert_eq!(m.doc.arrets, 1110, "PNG, sous le trait du sous-menu");
        // Le type : un separateur se reconnait, une entree non.
        assert!(crate::MenuItem::<()>::separator().is_separator());
        assert!(!crate::MenuItem::when("", false, ()).is_separator());
    }

    /// Les boutons-icones apres le dernier menu : a la suite, de la hauteur
    /// des titres ; un clic lance l'action (par `around_actions`), un bouton
    /// grise ne fait rien.
    #[cfg(feature = "testing")]
    #[test]
    fn boutons_icones_apres_le_dernier_menu() {
        use crate::{BarButton, Menu, MenuIcon};
        use iced::Point;
        use iced::mouse::{Button, Event as Souris};
        let mut w = Window::new("Essai", 800.0, 600.0);
        let accueil = w.add_screen("accueil");
        accueil.add_panel(|_, p: &mut Panel<DocLecteur>, _| { p.add_text("vide"); });
        accueil.add_menu(|_, m: &mut MenuBar<DocLecteur>, d: &DocLecteur| {
            m.menu("Fichier").item("Ouvrir", |_| {});
            m.menu("Aide").item("A propos", |_| {});
            m.button(MenuIcon::Stop, d.lecture, |d: &mut DocLecteur| {
                d.lecture = false;
                d.arrets += 1;
            })
            .tooltip("Arreter");
            m.button(MenuIcon::Play, !d.lecture, |d: &mut DocLecteur| d.lecture = true).active(d.lecture).tooltip("Rejouer la construction");
            m.button(MenuIcon::Pause, d.lecture, |d: &mut DocLecteur| d.lecture = false).tooltip("Pause");
        });
        w.around_actions(|d: &mut DocLecteur, f| {
            d.actions += 1;
            f(d)
        });
        let mut m = Moteur::new(w, DocLecteur::default());

        // La meme barre seule : la place de chaque bouton.
        let menus = vec![Menu::new("Fichier", vec![]), Menu::new("Aide", vec![])];
        let boutons: Vec<BarButton<Msg>> = [MenuIcon::Stop, MenuIcon::Play, MenuIcon::Pause].into_iter().map(|i| BarButton::new(i, Msg::Rien)).collect();
        let mut barre = crate::menu_bar_with_buttons(&menus, &boutons, None, Msg::OpenMenu);
        let racine = crate::testing::capture::layout_of(&mut barre, 800, 100);
        let ligne = &racine.children()[0].children()[0];
        let cases: Vec<iced::Rectangle> = ligne.children().iter().map(|n| n.bounds()).collect();
        // Fichier, Aide, l'espace, trois boutons.
        assert_eq!(cases.len(), 6, "{cases:?}");
        let h = cases[0].height;
        for (k, c) in cases.iter().enumerate().filter(|(k, _)| *k != 2) {
            assert!((c.height - h).abs() < 0.01, "case {k} : {c:?}, titre {h}");
            assert!((c.y - cases[0].y).abs() < 0.01, "case {k} : {c:?}");
        }
        assert!(cases[3].x > cases[1].x + cases[1].width && cases[4].x > cases[3].x && cases[5].x > cases[4].x);
        let centre = |k: usize| Point::new(cases[k].x + cases[k].width / 2.0, cases[k].y + cases[k].height / 2.0);
        let cliquer = |m: &mut Moteur<DocLecteur>, k: usize| {
            let p = centre(k);
            let s = souris(&*m, &[(p, Souris::CursorMoved { position: p }), (p, Souris::ButtonPressed(Button::Left)), (p, Souris::ButtonReleased(Button::Left))]);
            for msg in s {
                let _ = m.mise_a_jour(msg);
            }
        };

        // A l'arret : Stop et Pause grises, sans effet.
        cliquer(&mut m, 3);
        cliquer(&mut m, 5);
        assert_eq!((m.doc.lecture, m.doc.arrets, m.doc.actions), (false, 0, 0));
        // Lecture.
        cliquer(&mut m, 4);
        assert_eq!((m.doc.lecture, m.doc.actions), (true, 1));
        // RUSTUI_CAPTURE=dossier : la barre en PNG (lecture en cours), pour la regarder.
        if let Some(d) = std::env::var_os("RUSTUI_CAPTURE") {
            crate::testing::capture::rendre(&mut m.vue(), 400, 120).save_png(std::path::Path::new(&d).join("barre_lecteur.png")).unwrap();
        }
        // Pendant la lecture, Lecture est grise.
        cliquer(&mut m, 4);
        assert_eq!(m.doc.actions, 1);
        cliquer(&mut m, 5);
        assert_eq!((m.doc.lecture, m.doc.actions), (false, 2));
        cliquer(&mut m, 4);
        cliquer(&mut m, 3);
        assert_eq!((m.doc.lecture, m.doc.arrets, m.doc.actions), (false, 1, 4));
    }

    #[cfg(all(feature = "testing", feature = "image"))]
    #[derive(Default)]
    struct DocQuincaillerie {
        outil: &'static str,
        actions: u32,
    }

    /// Les rectangles de `largeur` x `hauteur` de la mise en page, de gauche a droite.
    #[cfg(all(feature = "testing", feature = "image"))]
    fn chercher(l: iced::advanced::Layout<'_>, largeur: f32, hauteur: f32, trouves: &mut Vec<iced::Rectangle>) {
        let b = l.bounds();
        if b.width == largeur && b.height == hauteur {
            trouves.push(b);
        }
        for c in l.children() {
            chercher(c, largeur, hauteur, trouves);
        }
    }

    /// `add_image_menu` : un clic sur le bouton deroule le panneau sous lui
    /// (2 colonnes, entrees de 150 x 40) ; une entree lance son action (par
    /// `around_actions`) et ferme ; Escape ou un clic dehors ferme seulement.
    #[cfg(all(feature = "testing", feature = "image"))]
    #[test]
    fn bouton_a_image_deroulant() {
        use iced::advanced::layout::{self, Layout};
        use iced::advanced::widget::Tree;
        use iced::advanced::{Shell, clipboard};
        use iced::keyboard::{self, Key, Location, key::{Code, Named, Physical}};
        use iced::mouse::{Button, Cursor, Event as Souris};
        use iced::{Event, Point, Rectangle, Size, Vector, event};
        let mut w = Window::new("Essai", 800.0, 600.0);
        let accueil = w.add_screen("accueil");
        accueil.add_panel(|_, p: &mut Panel<DocQuincaillerie>, _| { p.add_text("vide"); });
        accueil.add_toolbar(|_, p: &mut Panel<DocQuincaillerie>, _| {
            p.add_image_button("images/prisme.png", |_| {});
            p.add_image_menu("images/boulon.png", 2, |m: &mut crate::ImageMenu<DocQuincaillerie>| {
                m.entry("images/vis.png", "Vis", |d: &mut DocQuincaillerie| d.outil = "vis");
                m.entry("images/boulon.png", "Boulon", |d: &mut DocQuincaillerie| d.outil = "boulon");
                m.entry("images/tige.png", "Tige filetée", |d: &mut DocQuincaillerie| d.outil = "tige");
                m.entry("images/ecrou.png", "Écrou", |d: &mut DocQuincaillerie| d.outil = "ecrou");
                m.entry("images/rondelle.png", "Rondelle", |d: &mut DocQuincaillerie| d.outil = "rondelle");
            })
            .tooltip("Quincaillerie");
        });
        w.around_actions(|d: &mut DocQuincaillerie, f| {
            d.actions += 1;
            f(d)
        });
        let mut m = Moteur::new(w, DocQuincaillerie::default());

        let renderer = crate::testing::capture::moteur();
        let taille = Size::new(800.0, 600.0);
        let mut vue = m.vue();
        let mut arbre = Tree::new(&vue);
        let racine = vue.as_widget_mut().layout(&mut arbre, &renderer, &layout::Limits::new(Size::ZERO, taille));
        // Les deux boutons a image de la barre d'outils (image de 32, marges de 4).
        let mut boutons = vec![];
        chercher(Layout::new(&racine), 40.0, 40.0, &mut boutons);
        boutons.sort_by(|a, b| a.x.total_cmp(&b.x));
        assert_eq!(boutons.len(), 2, "{boutons:?}");
        let boulon = boutons[1];

        let mut messages = vec![];
        let base = |vue: &mut Element<'_, Msg>, arbre: &mut Tree, p: Point, e: Event, messages: &mut Vec<Msg>| {
            let mut shell = Shell::new(messages);
            vue.as_widget_mut().update(arbre, &e, Layout::new(&racine), Cursor::Available(p), &renderer, &mut clipboard::Null, &mut shell, &Rectangle::with_size(taille));
            shell.event_status()
        };
        // Le panneau ouvert : passer un evenement a son calque (`None` : ferme).
        let calque = |vue: &mut Element<'_, Msg>, arbre: &mut Tree, p: Point, e: Event, messages: &mut Vec<Msg>| -> Option<event::Status> {
            let mut ov = vue.as_widget_mut().overlay(arbre, Layout::new(&racine), &renderer, &Rectangle::with_size(taille), Vector::ZERO)?;
            let noeud = ov.as_overlay_mut().layout(&renderer, taille);
            let mut shell = Shell::new(messages);
            ov.as_overlay_mut().update(&e, Layout::new(&noeud), Cursor::Available(p), &renderer, &mut clipboard::Null, &mut shell);
            Some(shell.event_status())
        };
        // Ouvert : le calque contient le panneau (310 x 132) ; ferme, il n'y a au plus que la bulle du bouton.
        let ouvert = |vue: &mut Element<'_, Msg>, arbre: &mut Tree| {
            let Some(mut ov) = vue.as_widget_mut().overlay(arbre, Layout::new(&racine), &renderer, &Rectangle::with_size(taille), Vector::ZERO) else { return false };
            let noeud = ov.as_overlay_mut().layout(&renderer, taille);
            let mut trouves = vec![];
            chercher(Layout::new(&noeud), 310.0, 132.0, &mut trouves);
            !trouves.is_empty()
        };
        let clic = Event::Mouse(Souris::ButtonPressed(Button::Left));
        let lache = Event::Mouse(Souris::ButtonReleased(Button::Left));

        // Ferme : pas de panneau. Un clic sur le bouton ouvre, sans message.
        assert!(!ouvert(&mut vue, &mut arbre));
        assert_eq!(base(&mut vue, &mut arbre, boulon.center(), clic.clone(), &mut messages), event::Status::Captured);
        let _ = base(&mut vue, &mut arbre, boulon.center(), lache.clone(), &mut messages);
        assert!(messages.is_empty());
        assert!(ouvert(&mut vue, &mut arbre));

        // Sous le bouton : 2 colonnes de 150, 3 lignes de 40, espacement 2, marges 4.
        let panneau = {
            let mut ov = vue.as_widget_mut().overlay(&mut arbre, Layout::new(&racine), &renderer, &Rectangle::with_size(taille), Vector::ZERO).expect("panneau ouvert");
            // Les calques sont groupes (racine en 0, 0) : le panneau est le noeud de sa taille.
            let noeud = ov.as_overlay_mut().layout(&renderer, taille);
            let mut trouves = vec![];
            chercher(Layout::new(&noeud), 310.0, 132.0, &mut trouves);
            trouves.first().copied().expect("panneau de 310 x 132")
        };
        assert_eq!((panneau.x, panneau.y), (boulon.x, boulon.y + boulon.height + 2.0));
        assert_eq!((panneau.width, panneau.height), (2.0 * 150.0 + 2.0 + 8.0, 3.0 * 40.0 + 2.0 * 2.0 + 8.0));
        let entree = |col: f32, ligne: f32| Point::new(panneau.x + 4.0 + col * 152.0 + 75.0, panneau.y + 4.0 + ligne * 42.0 + 20.0);

        // RUSTUI_CAPTURE=dossier : le panneau ouvert, « Écrou » survole.
        if let Some(d) = std::env::var_os("RUSTUI_CAPTURE") {
            crate::testing::capture::rendre_avec_calques(&mut vue, &mut arbre, &racine, Cursor::Available(entree(1.0, 1.0)))
                .save_png(std::path::Path::new(&d).join("menu_images.png"))
                .unwrap();
        }

        // « Écrou » (2e ligne, 2e colonne) : son message, puis le panneau se ferme.
        let _ = calque(&mut vue, &mut arbre, entree(1.0, 1.0), clic.clone(), &mut messages);
        assert_eq!(calque(&mut vue, &mut arbre, entree(1.0, 1.0), lache.clone(), &mut messages), Some(event::Status::Captured));
        assert_eq!(messages.len(), 1);
        assert!(!ouvert(&mut vue, &mut arbre), "ferme apres l'entree");
        drop(vue);
        for msg in std::mem::take(&mut messages) {
            let _ = m.mise_a_jour(msg);
        }
        assert_eq!((m.doc.outil, m.doc.actions), ("ecrou", 1));

        // Escape ferme, et l'evenement est pris (pas de raccourci).
        let mut vue = m.vue();
        arbre.diff(&vue);
        let _ = base(&mut vue, &mut arbre, boulon.center(), clic.clone(), &mut messages);
        assert!(ouvert(&mut vue, &mut arbre));
        let echap = Event::Keyboard(keyboard::Event::KeyPressed {
            key: Key::Named(Named::Escape),
            modified_key: Key::Named(Named::Escape),
            physical_key: Physical::Code(Code::Escape),
            location: Location::Standard, repeat: false,
            modifiers: keyboard::Modifiers::empty(),
            text: None,
        });
        assert_eq!(calque(&mut vue, &mut arbre, Point::ORIGIN, echap, &mut messages), Some(event::Status::Captured));
        assert!(!ouvert(&mut vue, &mut arbre));

        // Un clic dehors ferme seulement ; un clic sur le bouton du panneau ouvert le referme.
        let _ = base(&mut vue, &mut arbre, boulon.center(), clic.clone(), &mut messages);
        assert_eq!(calque(&mut vue, &mut arbre, Point::new(700.0, 500.0), clic.clone(), &mut messages), Some(event::Status::Captured));
        assert!(!ouvert(&mut vue, &mut arbre));
        let _ = base(&mut vue, &mut arbre, boulon.center(), clic.clone(), &mut messages);
        assert_eq!(calque(&mut vue, &mut arbre, boulon.center(), clic.clone(), &mut messages), Some(event::Status::Captured));
        assert!(!ouvert(&mut vue, &mut arbre));
        assert!(messages.is_empty());
        assert_eq!(m.doc.actions, 1);
    }

    /// `ImageMenu::section` : un titre sur toute la largeur, les entrees
    /// suivantes a une nouvelle ligne, un trait fin entre deux sections.
    #[cfg(all(feature = "testing", feature = "image"))]
    #[test]
    fn sections_du_menu_a_images() {
        use iced::advanced::layout::{self, Layout};
        use iced::advanced::widget::Tree;
        use iced::advanced::{Shell, clipboard};
        use iced::mouse::{Button, Cursor, Event as Souris};
        use iced::{Event, Rectangle, Size, Vector};
        let mut w = Window::new("Essai", 800.0, 600.0);
        let accueil = w.add_screen("accueil");
        accueil.add_panel(|_, p: &mut Panel<DocQuincaillerie>, _| { p.add_text("vide"); });
        accueil.add_toolbar(|_, p: &mut Panel<DocQuincaillerie>, _| {
            p.add_image_menu("images/boulon.png", 2, |m: &mut crate::ImageMenu<DocQuincaillerie>| {
                m.section("Métal (du commerce)");
                m.entry("images/vis.png", "Vis", |d: &mut DocQuincaillerie| d.outil = "vis");
                m.entry("images/boulon.png", "Boulon", |d: &mut DocQuincaillerie| d.outil = "boulon");
                m.entry("images/ecrou.png", "Écrou", |d: &mut DocQuincaillerie| d.outil = "ecrou");
                m.section("Impression 3D");
                m.entry("images/clip.png", "Clip", |d: &mut DocQuincaillerie| d.outil = "clip");
            });
        });
        let mut m = Moteur::new(w, DocQuincaillerie::default());
        let renderer = crate::testing::capture::moteur();
        let taille = Size::new(800.0, 600.0);
        let mut vue = m.vue();
        let mut arbre = Tree::new(&vue);
        let racine = vue.as_widget_mut().layout(&mut arbre, &renderer, &layout::Limits::new(Size::ZERO, taille));
        let mut boutons = vec![];
        chercher(Layout::new(&racine), 40.0, 40.0, &mut boutons);
        boutons.dedup();
        assert_eq!(boutons.len(), 1, "{boutons:?}");
        let mut messages = vec![];
        {
            let mut shell = Shell::new(&mut messages);
            vue.as_widget_mut().update(&mut arbre, &Event::Mouse(Souris::ButtonPressed(Button::Left)), Layout::new(&racine), Cursor::Available(boutons[0].center()), &renderer, &mut clipboard::Null, &mut shell, &Rectangle::with_size(taille));
        }
        // RUSTUI_CAPTURE=dossier : le panneau ouvert, avec ses deux sections.
        if let Some(d) = std::env::var_os("RUSTUI_CAPTURE") {
            crate::testing::capture::rendre_avec_calques(&mut vue, &mut arbre, &racine, Cursor::Available(boutons[0].center()))
                .save_png(std::path::Path::new(&d).join("menu_images_sections.png"))
                .unwrap();
        }
        let mut ov = vue.as_widget_mut().overlay(&mut arbre, Layout::new(&racine), &renderer, &Rectangle::with_size(taille), Vector::ZERO).expect("panneau ouvert");
        let noeud = ov.as_overlay_mut().layout(&renderer, taille);
        // Titre 24, deux lignes de 40, trait 1, titre 24, une ligne de 40 ;
        // 5 espacements de 2 et les marges de 4.
        let mut panneau = vec![];
        chercher(Layout::new(&noeud), 310.0, 24.0 + 40.0 + 40.0 + 1.0 + 24.0 + 40.0 + 10.0 + 8.0, &mut panneau);
        assert_eq!(panneau.len(), 1, "panneau introuvable");
        let p = panneau[0];
        // Les titres et le trait sur toute la largeur de la grille.
        let (mut titres, mut traits) = (vec![], vec![]);
        chercher(Layout::new(&noeud), 302.0, 24.0, &mut titres);
        chercher(Layout::new(&noeud), 302.0, 1.0, &mut traits);
        traits.dedup();
        assert_eq!(titres.iter().map(|r| r.y - p.y).collect::<Vec<_>>(), vec![4.0, 4.0 + 24.0 + 2.0 + 84.0 + 3.0]);
        assert_eq!(traits.iter().map(|r| r.y - p.y).collect::<Vec<_>>(), vec![4.0 + 24.0 + 2.0 + 84.0]);
        // « Clip » : seul sur sa ligne, a gauche, sous le second titre.
        let mut entrees = vec![];
        chercher(Layout::new(&noeud), 150.0, 40.0, &mut entrees);
        entrees.dedup();
        assert_eq!(entrees.len(), 4, "{entrees:?}");
        let clip = entrees[3];
        assert_eq!((clip.x, clip.y), (p.x + 4.0, titres[1].y + 26.0));
        for e in [Souris::ButtonPressed(Button::Left), Souris::ButtonReleased(Button::Left)] {
            let mut shell = Shell::new(&mut messages);
            ov.as_overlay_mut().update(&Event::Mouse(e), Layout::new(&noeud), Cursor::Available(clip.center()), &renderer, &mut clipboard::Null, &mut shell);
        }
        drop(ov);
        drop(vue);
        assert_eq!(messages.len(), 1);
        for msg in std::mem::take(&mut messages) {
            let _ = m.mise_a_jour(msg);
        }
        assert_eq!(m.doc.outil, "clip");
    }

    /// `on_timing` par le vrai moteur : un clic sur le bouton « + » (son
    /// infobulle le nomme), son action, la vue, la mise en page et le dessin
    /// font un rapport, a l'image ; sans `on_timing`, aucun.
    #[cfg(feature = "testing")]
    #[test]
    fn le_temps_d_un_clic_par_le_moteur() {
        use iced::{Event, Point, Rectangle, mouse};
        let recus: Rc<RefCell<Vec<crate::Timing>>> = Rc::default();
        let fenetre = |mesurer: bool| {
            let mut w = Window::new("Essai", 400.0, 300.0);
            let a = w.add_screen("a");
            a.add_panel(|_, p: &mut Panel<Doc>, d| {
                p.add_text(format!("{}", d.compteur));
                p.add_button("+", |d: &mut Doc| d.compteur += 1).tooltip("Ajouter");
            });
            w.show("a");
            if mesurer {
                let r = recus.clone();
                w.on_timing(move |t| r.borrow_mut().push(t.clone()));
            }
            Moteur::new(w, Doc::default())
        };
        // Un affichage : vue, mise en page, evenements, dessin (comme iced :
        // les actions des evenements avant l'image suivante).
        let afficher = |m: &Moteur<Doc>, evenements: &[mouse::Event], dessiner: bool| -> Vec<Msg> {
            let renderer = crate::testing::capture::moteur();
            let mut e = m.vue();
            let (mut arbre, racine) = crate::testing::capture::disposer(&mut e, &renderer, 400, 300);
            let mut messages = vec![];
            for ev in evenements {
                let mut shell = iced::advanced::Shell::new(&mut messages);
                let p = Point::new(10.0, 10.0);
                e.as_widget_mut().update(&mut arbre, &Event::Mouse(*ev), iced::advanced::Layout::new(&racine), mouse::Cursor::Available(p), &renderer, &mut iced::advanced::clipboard::Null, &mut shell, &Rectangle::with_size(racine.size()));
            }
            if dessiner {
                crate::testing::capture::rendre_arbre(&e, &arbre, &racine, renderer, mouse::Cursor::Unavailable);
            }
            messages
        };
        for mesurer in [true, false] {
            recus.borrow_mut().clear();
            let mut m = fenetre(mesurer);
            afficher(&m, &[mouse::Event::CursorMoved { position: Point::new(10.0, 10.0) }, mouse::Event::ButtonPressed(mouse::Button::Left), mouse::Event::ButtonReleased(mouse::Button::Left)], false);
            // Ce que le bouton enverrait (rang 0, la seule action du panneau).
            let _ = m.mise_a_jour(Msg::Action(0));
            afficher(&m, &[], true);
            assert_eq!(m.doc.compteur, 1);
            let r = recus.borrow();
            if !mesurer {
                assert!(r.is_empty());
                assert!(!chrono_actif());
                continue;
            }
            let clic: Vec<_> = r.iter().filter(|t| t.input == "clic gauche").collect();
            assert_eq!(clic.len(), 1, "{r:?}");
            let t = clic[0];
            assert_eq!(t.target.as_deref(), Some("bouton « Ajouter »"));
            assert!(t.frames >= 1 && !t.update.is_zero() && !t.view.is_zero() && !t.layout.is_zero() && !t.draw.is_zero(), "{t:?}");
            assert!(t.latency.is_some());
        }
    }

    /// `add_automation` : decrire l'interface, puis cliquer, cocher, saisir
    /// par identifiant, comme l'utilisateur (par `around_actions`).
    #[derive(Default)]
    struct DocAuto {
        demandes: Vec<UiRequest>,
        reponses: Vec<UiReply>,
        export: bool,
        confirmer: bool,
        prepare: u32,
        nom: String,
        fin: bool,
        groupes: bool,
        onglet: usize,
        actions: u32,
    }

    fn moteur_auto() -> Moteur<DocAuto> {
        let mut w = Window::new("Essai", 800.0, 600.0);
        let e = w.add_screen("atelier");
        e.add_menu(|_, m: &mut MenuBar<DocAuto>, _| {
            m.menu("Fichier").item("Exporter pour impression", |d: &mut DocAuto| d.export = true).item_if("Fermer", false, |_| {});
        });
        e.add_panel(|_, p: &mut Panel<DocAuto>, d| {
            p.add_title("Atelier");
            p.add_line("Pieces", "3");
            p.add_tabs(crate::TabsPosition::Top, &["Reglages", "Journal"], d.onglet, |d: &mut DocAuto, k| d.onglet = k, |p, k| {
                if k == 0 {
                    p.add_input("Nom", &d.nom, |d: &mut DocAuto, t| d.nom = t);
                    p.add_checkbox("Finition", d.fin, |d: &mut DocAuto, v| d.fin = v);
                    p.add_switch("Separes", "Groupes", d.groupes, |d: &mut DocAuto, v| d.groupes = v);
                    p.add_switch("", "Grille", false, |_, _| panic!("grise")).enabled(false);
                }
            });
        });
        w.add_modal(|d: &DocAuto| d.export, 400.0, |_, p: &mut Panel<DocAuto>, d| {
            p.add_title("Exporter pour impression");
            p.add_row(|r| {
                r.add_button("Annuler", |d: &mut DocAuto| d.export = false);
                r.add_button_if("Preparer...", !d.nom.is_empty(), |d: &mut DocAuto| d.prepare += 1).primary();
            });
        });
        w.add_modal(|d: &DocAuto| d.confirmer, 300.0, |_, p: &mut Panel<DocAuto>, _| {
            p.add_title("Confirmer");
            p.add_button("OK", |d: &mut DocAuto| d.confirmer = false);
        });
        w.around_actions(|d: &mut DocAuto, action| {
            d.actions += 1;
            action(d);
        });
        w.add_automation(|d: &mut DocAuto| (!d.demandes.is_empty()).then(|| d.demandes.remove(0)), |d, r| d.reponses.push(r));
        Moteur::new(w, DocAuto::default())
    }

    /// Demande `r` au moteur (apres un affichage, comme pour de vrai).
    fn demander_ui(m: &mut Moteur<DocAuto>, r: UiRequest) -> UiReply {
        let _ = m.vue();
        m.doc.demandes.push(r);
        let _ = m.mise_a_jour(Msg::Rien);
        m.doc.reponses.pop().expect("une reponse")
    }

    fn arbre(m: &mut Moteur<DocAuto>) -> UiNode {
        match demander_ui(m, UiRequest::Describe) {
            UiReply::Tree(a) => a,
            r => panic!("pas un arbre : {r:?}"),
        }
    }

    /// L'interrupteur : son etat dans l'arbre, le choisir, le basculer.
    #[test]
    fn automatisation_d_un_interrupteur() {
        let mut m = moteur_auto();
        let a = arbre(&mut m);
        let texte = a.to_text();
        assert!(texte.contains("interrupteur « Separes / Groupes » = « Separes »"), "{texte}");
        let id = |l: &str| a.find(&|n| n.kind == UiKind::Switch && n.label == l).expect("l'interrupteur").id;
        let (choix, grise) = (id("Separes / Groupes"), id("Grille"));
        assert_eq!(agir(&mut m, choix, UiAction::Check(true)), UiReply::Done);
        assert!(m.doc.groupes);
        let n = arbre(&mut m).get(choix).cloned().expect("le meme");
        assert_eq!((n.value.as_deref(), n.selected), (Some("Groupes"), true));
        assert_eq!(agir(&mut m, choix, UiAction::Click), UiReply::Done);
        assert!(!m.doc.groupes);
        assert_eq!(agir(&mut m, grise, UiAction::Click), UiReply::Disabled);
    }

    fn agir(m: &mut Moteur<DocAuto>, id: usize, action: UiAction) -> UiReply {
        demander_ui(m, UiRequest::Act { id, action })
    }

    #[test]
    fn automatisation_decrit_et_agit() {
        let mut m = moteur_auto();
        let a = arbre(&mut m);
        let texte = a.to_text();
        for attendu in ["fenetre « Essai »", "menu « Fichier »", "entree « Fermer » grise", "ecran « atelier »", "texte « Atelier »", "ligne « Pieces » = « 3 »", "onglet « Reglages » choisi", "champ « Nom » = «  »", "case « Finition »"] {
            assert!(texte.contains(attendu), "« {attendu} » manque :\n{texte}");
        }
        assert!(!texte.contains("modale"), "pas de modale ouverte :\n{texte}");
        // Le meme arbre d'une fois a l'autre.
        assert_eq!(arbre(&mut m), a);
        // Numerote dans l'ordre de lecture, le contenu de l'onglet compris.
        let ids: Vec<usize> = a.find_all(&|_| true).iter().map(|n| n.id).collect();
        assert_eq!(ids, (0..ids.len()).collect::<Vec<_>>());

        // Saisir, cocher, ouvrir la modale par le menu.
        let id = |a: &UiNode, k: UiKind, l: &str| a.find(&|n| n.kind == k && n.label == l).unwrap_or_else(|| panic!("{l}")).id;
        assert_eq!(agir(&mut m, id(&a, UiKind::Input, "Nom"), UiAction::SetText("robot".into())), UiReply::Done);
        assert_eq!(agir(&mut m, id(&a, UiKind::CheckBox, "Finition"), UiAction::Check(true)), UiReply::Done);
        assert_eq!(agir(&mut m, id(&a, UiKind::CheckBox, "Finition"), UiAction::SetText("x".into())), UiReply::WrongAction);
        assert_eq!(agir(&mut m, id(&a, UiKind::MenuItem, "Fermer"), UiAction::Click), UiReply::Disabled);
        assert_eq!(agir(&mut m, id(&a, UiKind::MenuItem, "Exporter pour impression"), UiAction::Click), UiReply::Done);
        assert_eq!((m.doc.nom.as_str(), m.doc.fin, m.doc.export, m.doc.actions), ("robot", true, true, 3), "trois actions par around_actions");

        // La modale : son bouton principal, actif puisque le nom est saisi ;
        // l'ecran dessous est recouvert.
        let a = arbre(&mut m);
        let modale = a.find(&|n| n.kind == UiKind::Modal).expect("la modale");
        assert_eq!((modale.label.as_str(), modale.value.as_deref(), modale.covered), ("Exporter pour impression", Some("0"), false));
        let preparer = a.buttons_named("preparer");
        assert_eq!(preparer.len(), 1);
        assert!(preparer[0].primary && preparer[0].enabled);
        assert_eq!(agir(&mut m, id(&a, UiKind::Input, "Nom"), UiAction::SetText("x".into())), UiReply::Covered);
        assert_eq!(agir(&mut m, preparer[0].id, UiAction::Click), UiReply::Done);
        assert_eq!(m.doc.prepare, 1);

        // Deux modales : la plus haute d'abord, l'autre recouverte.
        m.doc.confirmer = true;
        let a = arbre(&mut m);
        let modales = a.find_all(&|n| n.kind == UiKind::Modal);
        assert_eq!(modales.iter().map(|n| (n.label.as_str(), n.covered)).collect::<Vec<_>>(), [("Confirmer", false), ("Exporter pour impression", true)]);
        assert!(a.buttons_named("Preparer...").is_empty(), "recouvert");
        let ok = a.buttons_named("OK")[0].id;
        assert_eq!(agir(&mut m, id(&a, UiKind::Button, "Preparer..."), UiAction::Click), UiReply::Covered);
        assert_eq!(agir(&mut m, ok, UiAction::Click), UiReply::Done);
        assert!(!m.doc.confirmer);

        // Un bouton grise ; un identifiant inconnu ; l'onglet.
        m.doc.nom.clear();
        let a = arbre(&mut m);
        assert_eq!(agir(&mut m, a.buttons_named("Preparer...")[0].id, UiAction::Click), UiReply::Disabled);
        assert_eq!(agir(&mut m, 10_000, UiAction::Click), UiReply::NotFound);
        m.doc.export = false;
        let a = arbre(&mut m);
        assert_eq!(agir(&mut m, id(&a, UiKind::Tab, "Journal"), UiAction::Click), UiReply::Done);
        assert_eq!(m.doc.onglet, 1);
        assert!(arbre(&mut m).find(&|n| n.kind == UiKind::Input).is_none(), "l'onglet Journal n'a pas de champ");
    }

    /// Une description ne change pas les actions de l'affichage en cours :
    /// un vrai clic arrive ensuite avec le rang que son widget connait.
    #[test]
    fn automatisation_garde_les_actions_affichees() {
        let mut w = Window::new("Essai", 800.0, 600.0);
        w.add_screen("a").add_panel(|_, p: &mut Panel<DocAuto>, _| {
            p.add_button("plus", |d: &mut DocAuto| d.prepare += 1);
            p.add_button("moins", |d: &mut DocAuto| d.prepare -= 1);
        });
        w.add_automation(|d: &mut DocAuto| (!d.demandes.is_empty()).then(|| d.demandes.remove(0)), |d, r| d.reponses.push(r));
        let mut m = Moteur::new(w, DocAuto { prepare: 5, ..Default::default() });
        let _ = m.vue();
        m.doc.demandes = vec![UiRequest::Describe, UiRequest::Describe];
        let _ = m.mise_a_jour(Msg::Rien);
        assert_eq!(m.doc.reponses.len(), 2, "deux demandes en une mise a jour");
        let _ = m.mise_a_jour(Msg::Action(1));
        assert_eq!(m.doc.prepare, 4, "« moins », le rang 1 de l'affichage");
    }

    /// Une image de la fenetre (800 x 600) : la mise en page, puis l'evenement
    /// `RedrawRequested`, qui releve les rectangles et joue les clics
    /// demandes ; rend les messages produits.
    #[cfg(feature = "testing")]
    fn image<D: 'static>(m: &Moteur<D>) -> Vec<Msg> {
        use iced::advanced::{Shell, clipboard, layout, widget::Tree};
        use iced::{Event, Rectangle, Size, mouse};
        let renderer = crate::testing::capture::moteur();
        let mut vue = m.vue();
        let mut arbre = Tree::new(&vue);
        let taille = Size::new(800.0, 600.0);
        let racine = vue.as_widget_mut().layout(&mut arbre, &renderer, &layout::Limits::new(Size::ZERO, taille));
        let mut messages = vec![];
        let mut shell = Shell::new(&mut messages);
        let e = Event::Window(iced::window::Event::RedrawRequested(std::time::Instant::now()));
        vue.as_widget_mut().update(&mut arbre, &e, layout::Layout::new(&racine), mouse::Cursor::Unavailable, &renderer, &mut clipboard::Null, &mut shell, &Rectangle::with_size(taille));
        messages
    }

    /// Les rectangles a l'ecran, et le clic a une position, joue comme la
    /// vraie souris a l'image suivante.
    #[cfg(feature = "testing")]
    #[test]
    fn automatisation_rectangles_et_clic() {
        let mut m = moteur_auto();
        m.doc.nom = "robot".into();
        m.doc.export = true;
        let _ = image(&m);
        let a = arbre(&mut m);
        let modale = a.find(&|n| n.kind == UiKind::Modal).expect("la modale").clone();
        let preparer = a.buttons_named("Preparer...")[0].clone();
        let (rm, rb) = (modale.rect.expect("rectangle de la modale"), preparer.rect.expect("rectangle du bouton"));
        assert!(rb.width > 20.0 && rb.height > 10.0, "{rb:?}");
        assert!(rm.contains(rb.center()) && rm.width < 800.0, "le bouton dans la modale : {rm:?} {rb:?}");
        assert!(a.to_text().contains(&format!("bouton « Preparer... » primary @{},{}", rb.x.round(), rb.y.round())), "{}", a.to_text());
        // Le champ, sous la modale, a aussi son rectangle (dans l'onglet).
        assert!(a.find(&|n| n.kind == UiKind::Input).and_then(|n| n.rect).is_some());

        // Un clic au milieu du bouton : la reponse dit ce qui est dessous ;
        // l'image suivante le joue, et son message fait l'action.
        let c = rb.center();
        let clic = UiRequest::Click { x: c.x, y: c.y, button: iced::mouse::Button::Left, double: false, modifiers: iced::keyboard::Modifiers::empty() };
        match demander_ui(&mut m, clic.clone()) {
            UiReply::Clicked(Some(n)) => assert_eq!((n.kind, n.label.as_str()), (UiKind::Button, "Preparer...")),
            r => panic!("{r:?}"),
        }
        assert_eq!(m.doc.prepare, 0, "pas encore joue");
        let messages = image(&m);
        assert!(!messages.is_empty(), "le clic produit un message");
        for msg in messages {
            let _ = m.mise_a_jour(msg);
        }
        assert_eq!(m.doc.prepare, 1);
        assert!(image(&m).is_empty(), "joue une seule fois");

        // Hors de la modale : son fond prend le clic.
        let dehors = UiRequest::Click { x: 5.0, y: 595.0, button: iced::mouse::Button::Left, double: false, modifiers: iced::keyboard::Modifiers::empty() };
        assert_eq!(demander_ui(&mut m, dehors), UiReply::Clicked(None));
    }
}
