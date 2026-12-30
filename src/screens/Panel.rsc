//! Ce qu'une fonction de remplissage peut mettre dans un panneau, et dans la
//! barre de menus. Chaque bouton est relie directement a une action
//! `|doc| ...` qui modifie les donnees : RustUI se charge du reste.
//!
//! ```ignore
//! fn panneau(_ecran: &str, p: &mut Panel<Document>, doc: &Document) {
//!     p.add_section("Sélection");
//!     p.add_line("Valeur", doc.valeur.clone());
//!     p.add_row(|r| {
//!         r.add_button("Pause", Document::pause).small();
//!         r.add_text("EN PAUSE").color(rust_ui::ORANGE);
//!     });
//! }
//! ```

use std::cell::RefCell;
use std::sync::Arc;

use iced::widget::{Space, column, container, row, scrollable};
use iced::{Border, Color, Element, Length};

use crate::colors::*;
use crate::tree::{Expanded, Node};
import { Button, CheckBox, Input, Text } from "./items.rsc";
import { Mesure } from "./Mesure.rsc";
import { Switch } from "./Switch.rsc";
import { Tabs, TabsPosition } from "./Tabs.rsc";
import { TableColumn } from "./TableColumn.rsc";
import { Grid, GridClick, MARGE_PANNEAU } from "./Grid.rsc";
import { nommer_cible } from "./chrono.rsc";
import { decrire_elements, en_description } from "./decrire.rsc";
import { reperer } from "./reperes.rsc";
import { ClicGrille } from "./LigneGrille.rsc";
#[cfg(any(feature = "view3d", feature = "view2d"))]
import { VuePosee } from "./VuePosee.rsc";
#[cfg(any(feature = "view3d", feature = "view2d"))]
import { Corner } from "./Corner.rsc";

/// Ce qu'un element de l'ecran peut demander au moteur.
#[derive(Debug, Clone)]
pub enum Msg {
    Action(usize),
    Text(usize, String),
    Toggle(usize, bool),
    /// Un evenement d'un widget (`Panel::add_widget`), pour l'action `usize`.
    Event(usize, Payload),
    /// Comme `Event`, hors `Window::around_actions` : ce qui change la vue sans
    /// etre une action (la camera d'une vue 3D, le survol).
    Direct(usize, Payload),
    Show(&'static str),
    OpenMenu(usize),
    OpenSubmenu(usize),
    CloseMenus,
    Key(iced::keyboard::Key, iced::keyboard::Modifiers),
    /// Le fichier choisi pour la suite `u64` (rien si annule), et le rang
    /// choisi dans la liste de la fenetre (`open_file_with_choice`, sinon 0).
    Fichier(u64, Option<std::path::PathBuf>, usize),
    Timer(usize),
    /// Relever les sondes (`Action::Sonde`).
    #[cfg(feature = "ia")]
    Sondes,
    /// Une entree du menu contextuel `0` : l'action `1`, puis la fermeture.
    ContextItem(usize, usize),
    /// Clic hors du menu contextuel `0` : sa fermeture.
    ContextClose(usize),
    /// Une bordure de `Splitter` tiree : le decoupage (registre du moteur), et
    /// la nouvelle part de chaque place concernee (rang de la place, part).
    Resize(usize, Vec<(usize, u16)>),
    /// La bordure tiree est lachee.
    ResizeEnd(usize),
    Fermeture,
    Ancien(Payload),
    Rien,
    Quit,
}

/// Une valeur de type quelconque, portee par un `Msg` (evenement d'un widget,
/// `Message` d'une interface d'avant).
#[derive(Clone)]
pub struct Payload(pub(crate) Arc<dyn std::any::Any + Send + Sync>);

impl std::fmt::Debug for Payload {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("Payload")
    }
}

/// Une action enregistree pendant l'affichage, appelee au clic.
pub(crate) type SurTexte<D> = Box<dyn Fn(&mut D, String)>;
pub(crate) type SurCase<D> = Box<dyn Fn(&mut D, bool)>;
pub(crate) type SurEvenement<D> = Box<dyn Fn(&mut D, &Payload)>;

pub(crate) enum Action<D> {
    Simple(Box<dyn Fn(&mut D)>),
    /// Un `Box<dyn Fn(&mut D)>` donne a un element qui ne connait pas `D`
    /// (`Input::on_submit`) : le moteur le reconnait a l'appel.
    Brute(Box<dyn std::any::Any>),
    Text(SurTexte<D>),
    Toggle(SurCase<D>),
    Event(SurEvenement<D>),
    /// Hors `around_actions` (`Msg::Direct`).
    #[cfg_attr(not(any(feature = "view3d", feature = "view2d", feature = "ia")), allow(dead_code))]
    Direct(SurEvenement<D>),
    /// A relever regulierement (hors `around_actions`) tant que `actif` :
    /// une reponse d'IA qui arrive (`add_chat`).
    #[cfg(feature = "ia")]
    Sonde { relever: Box<dyn Fn(&mut D)>, actif: bool },
}

/// Les actions de l'affichage en cours (refaites a chaque affichage).
pub(crate) type Actions<D> = RefCell<Vec<Action<D>>>;

pub(crate) fn enregistrer<D>(actions: &Actions<D>, a: Action<D>) -> usize {
    let mut v = actions.borrow_mut();
    v.push(a);
    v.len() - 1
}

/// Un element du panneau, change en widget a la fin du remplissage.
pub(crate) enum Item<'a, D> {
    Text(Text),
    Line(String, Text),
    Button(Button),
    Input(Input),
    Check(CheckBox),
    Switch(Switch),
    Group(Group<'a, D>),
    Tabs(Tabs<'a>),
    Element(Element<'a, Msg>),
    /// Une vue 3D ou 2D, et ce que `add_overlay` y pose.
    #[cfg(any(feature = "view3d", feature = "view2d"))]
    Vue(Box<VuePosee<'a, D>>),
}

impl<'a, D> Item<'a, D> {
    fn view(self) -> Element<'a, Msg> {
        match self {
            Item::Text(t) => t.view(),
            Item::Line(libelle, valeur) => row![
                iced::widget::text(libelle).size(12).color(TEXT_SECONDARY).width(95),
                container(valeur.view()).width(Length::Fill),
            ]
            .spacing(6)
            .width(Length::Fill)
            .into(),
            Item::Button(b) => b.view(),
            Item::Input(i) => i.view(),
            Item::Check(c) => c.view(),
            Item::Switch(s) => s.view(),
            Item::Group(g) => g.view(),
            Item::Tabs(t) => t.view(),
            Item::Element(e) => e,
            #[cfg(any(feature = "view3d", feature = "view2d"))]
            Item::Vue(v) => v.view(),
        }
    }
}

/// La marge d'un contenu qui defile : la barre de defilement passe par-dessus
/// son bord droit, qui ne doit donc rien porter.
/// L'ecart entre deux lignes d'un panneau horizontal (`Panel::add_stacked_row`).
const ECART_LIGNES: u32 = 3;

/// Les lignes d'un panneau horizontal, l'une sous l'autre : chaque `add_stacked_row`,
/// et les elements de suite hors d'une ligne, en une rangee a leur place.
fn lignes<'a>(items: Vec<(bool, Element<'a, Msg>)>, espacement: u16) -> Element<'a, Msg> {
    let mut pile: Vec<Element<'a, Msg>> = vec![];
    let mut rangee: Vec<Element<'a, Msg>> = vec![];
    let ranger = |rangee: &mut Vec<Element<'a, Msg>>, pile: &mut Vec<Element<'a, Msg>>| {
        if !rangee.is_empty() {
            pile.push(row(std::mem::take(rangee)).spacing(u32::from(espacement)).align_y(iced::Alignment::Center).width(Length::Fill).into());
        }
    };
    for (ligne, e) in items {
        if ligne {
            ranger(&mut rangee, &mut pile);
            pile.push(e);
        } else {
            rangee.push(e);
        }
    }
    ranger(&mut rangee, &mut pile);
    column(pile).spacing(ECART_LIGNES).width(Length::Fill).into()
}

fn a_droite([vertical, horizontal]: [u16; 2]) -> iced::Padding {
    iced::Padding { top: vertical as f32, bottom: vertical as f32, left: horizontal as f32, right: horizontal as f32 + 10.0 }
}

/// Un clic d'arbre : deplier un noeud, ou l'action de sa ligne.
#[derive(Clone)]
enum Arbre<K> {
    Deplier(String),
    Clic(K),
    Coche(String),
}

fn noeud_d_arbre<K>(n: Node<K>) -> Node<Arbre<K>> {
    Node {
        on_check: n.check.map(|_| Arbre::Coche(n.key.clone())),
        key: n.key,
        label: n.label,
        detail: n.detail,
        on_click: n.on_click.map(Arbre::Clic),
        selected: n.selected,
        progress: n.progress,
        check: n.check,
        children: n.children.into_iter().map(noeud_d_arbre).collect(),
    }
}

/// Un panneau en cours de remplissage.
pub class Panel<'a, D> {
    pub(crate) items: Vec<Item<'a, D>>,
    pub(crate) actions: &'a Actions<D>,
    /// Barre d'outils, ligne : elements cote a cote.
    pub(crate) horizontal: bool,
    pub(crate) marge: Option<u16>,
    pub(crate) espacement: Option<u16>,
    pub(crate) largeur: Option<f32>,
    pub(crate) hauteur: Option<f32>,
    pub(crate) taille_min: Option<f32>,
    pub(crate) cache: bool,
    pub(crate) defile: bool,
    pub(crate) fond: Option<Color>,
    pub(crate) centre: bool,
    /// L'action qui recoit la taille du panneau (`on_resize`).
    pub(crate) mesure: Option<usize>,
    /// Pose sur une vue (`add_overlay`) : chaque element garde la souris pour
    /// lui, entre les elements elle est a la vue.
    pub(crate) pose: bool,
    /// Une colonne alignee a droite (un coin droit de la vue).
    pub(crate) a_droite: bool,
    /// La sorte des widgets du panneau (rang dans `items`, sorte), pour sa
    /// description (`Window::add_automation`) ; un element sans sorte
    /// (separateur, espace) n'y figure pas.
    pub(crate) genres: Vec<(usize, &'static str)>,
    /// Son chemin dans la fenetre, avec `add_automation` (vide sinon) : ses
    /// elements sont reperes par `{chemin}/{rang}` (voir `reperes.rsc`).
    pub(crate) chemin: String,

    pub(crate) fn new(actions: &'a Actions<D>, horizontal: bool) -> Self {
        Self { items: vec![], actions, horizontal, marge: None, espacement: None, largeur: None, hauteur: None, taille_min: None, cache: false, defile: false, fond: None, centre: false, mesure: None, pose: false, a_droite: false, genres: vec![], chemin: String::new() }
    }

    /// Le chemin de l'element de rang `k`, suivi de `suite` (vide sans
    /// `add_automation`).
    pub(crate) fn chemin_de(&self, k: usize, suite: &str) -> String {
        if self.chemin.is_empty() { String::new() } else { format!("{}/{k}{suite}", self.chemin) }
    }

    /// Donne au dernier element sa sorte, pour la description (remplace
    /// celle que `add_widget` venait de lui donner).
    fn nommer_dernier(&mut self, genre: &'static str) {
        let k = self.items.len().saturating_sub(1);
        match self.genres.last_mut() {
            Some((i, g)) if *i == k => *g = genre,
            _ => self.genres.push((k, genre)),
        }
    }

    fn texte(&mut self, t: Text) -> &mut Text {
        self.items.push(Item::Text(t));
        match self.items.last_mut() {
            Some(Item::Text(t)) => t,
            _ => unreachable!(),
        }
    }

    /// Un texte.
    pub fn add_text(&mut self, t: impl Into<String>) -> &mut Text {
        self.texte(Text::new(t.into(), 13, TEXT))
    }

    /// Un titre.
    pub fn add_title(&mut self, t: impl Into<String>) -> &mut Text {
        self.texte(Text::new(t.into(), 16, TEXT))
    }

    /// L'en-tete d'une section (petit, gris).
    pub fn add_section(&mut self, t: impl Into<String>) -> &mut Text {
        self.texte(Text::new(t.into(), 13, TEXT_SECONDARY))
    }

    /// Un texte discret (aide, remarque).
    pub fn add_note(&mut self, t: impl Into<String>) -> &mut Text {
        self.texte(Text::new(t.into(), 12, TEXT_SECONDARY))
    }

    /// Une ligne « libelle   valeur », les libelles alignes en colonne ;
    /// la valeur se regle ensuite (`.color(...)`).
    pub fn add_line(&mut self, label: impl Into<String>, value: impl Into<String>) -> &mut Text {
        self.items.push(Item::Line(label.into(), Text::new(value.into(), 12, TEXT)));
        match self.items.last_mut() {
            Some(Item::Line(_, t)) => t,
            _ => unreachable!(),
        }
    }

    fn bouton(&mut self, b: Button) -> &mut Button {
        self.items.push(Item::Button(b));
        match self.items.last_mut() {
            Some(Item::Button(b)) => b,
            _ => unreachable!(),
        }
    }

    /// Un bouton ; `action` modifie les donnees au clic.
    pub fn add_button(&mut self, label: impl Into<String>, action: impl Fn(&mut D) + 'static) -> &mut Button {
        let i = enregistrer(self.actions, Action::Simple(Box::new(action)));
        self.bouton(Button::new(label.into(), Some(Msg::Action(i))))
    }

    /// Un bouton grise quand `enabled` est faux.
    pub fn add_button_if(&mut self, label: impl Into<String>, enabled: bool, action: impl Fn(&mut D) + 'static) -> &mut Button {
        self.add_button(label, action).enabled(enabled)
    }

    /// Un bouton a image (32 pixels de cote, `.size(n)` pour changer), sans
    /// fond, en couleur quand il est `.selected(..)` (outil actif) ; option `image`.
    #[cfg(feature = "image")]
    pub fn add_image_button(&mut self, path: impl Into<std::path::PathBuf>, action: impl Fn(&mut D) + 'static) -> &mut Button {
        let b = self.add_button("", action).flat().padding(4, 4);
        b.image = Some(path.into());
        b
    }

    /// Un bouton a image (comme `add_image_button`) qui deroule sous lui un
    /// panneau d'entrees, en grille de `columns` colonnes, par-dessus la
    /// fenetre. Un clic sur le bouton ouvre ou ferme le panneau ; une entree
    /// lance son action puis le ferme ; un clic dehors ou Escape le ferme.
    /// `fill` ajoute les entrees (`ImageMenu::entry`). Option `image`.
    #[cfg(feature = "image")]
    pub fn add_image_menu(&mut self, icon: impl Into<std::path::PathBuf>, columns: usize, fill: impl FnOnce(&mut crate::ImageMenu<'_, D>)) -> &mut Button {
        let mut m = crate::ImageMenu::new(self.actions);
        fill(&mut m);
        let entrees = m.entrees;
        // `Msg::Rien` : le bouton a l'allure d'un bouton actif ; c'est le
        // deroulant qui prend le clic.
        let b = self.bouton(Button::new(String::new(), Some(Msg::Rien))).flat().padding(4, 4);
        b.image = Some(icon.into());
        b.menu = Some((columns.max(1), entrees));
        b
    }

    /// Un bouton qui affiche un autre ecran.
    pub fn add_screen_button(&mut self, label: impl Into<String>, screen: &'static str) -> &mut Button {
        self.bouton(Button::new(label.into(), Some(Msg::Show(screen))))
    }

    /// Un champ de saisie ; `on_change` recoit le texte a chaque frappe.
    pub fn add_input(&mut self, placeholder: &str, value: &str, on_change: impl Fn(&mut D, String) + 'static) -> &mut Input {
        let i = enregistrer(self.actions, Action::Text(Box::new(on_change)));
        nommer_cible(i, || format!("champ « {placeholder} »"));
        self.items.push(Item::Input(Input { placeholder: placeholder.into(), value: value.into(), action: i, width: None, size: 13, soumettre: None, sur_entree: None, nom: None, actif: true }));
        match self.items.last_mut() {
            Some(Item::Input(t)) => t,
            _ => unreachable!(),
        }
    }

    /// Une case a cocher ; `on_toggle` recoit le nouvel etat.
    pub fn add_checkbox(&mut self, label: impl Into<String>, checked: bool, on_toggle: impl Fn(&mut D, bool) + 'static) -> &mut CheckBox {
        let i = enregistrer(self.actions, Action::Toggle(Box::new(on_toggle)));
        let label: String = label.into();
        nommer_cible(i, || format!("case « {label} »"));
        self.items.push(Item::Check(CheckBox { label, checked, action: i, text_size: 13 }));
        match self.items.last_mut() {
            Some(Item::Check(c)) => c,
            _ => unreachable!(),
        }
    }

    /// Un interrupteur entre deux choix, un texte de chaque cote d'une pilule ;
    /// `on_right` : celui de droite est choisi. Cliquer un texte choisit son
    /// cote, cliquer la pilule bascule ; `on_change` recoit vrai pour la
    /// droite. Un texte vide n'est pas affiche : l'interrupteur devient un
    /// marche / arret (pilule grise a gauche), et son seul texte bascule.
    pub fn add_switch(&mut self, left: impl Into<String>, right: impl Into<String>, on_right: bool, on_change: impl Fn(&mut D, bool) + 'static) -> &mut Switch {
        let i = enregistrer(self.actions, Action::Toggle(Box::new(on_change)));
        let s = Switch::new(left.into(), right.into(), on_right, i);
        nommer_cible(i, || format!("interrupteur « {} »", s.libelle()));
        self.items.push(Item::Switch(s));
        match self.items.last_mut() {
            Some(Item::Switch(s)) => s,
            _ => unreachable!(),
        }
    }

    /// Un curseur sur `range` ; `on_change` recoit la nouvelle valeur.
    pub fn add_slider(&mut self, range: std::ops::RangeInclusive<f32>, value: f32, on_change: impl Fn(&mut D, f32) + 'static) {
        self.add_widget(iced::widget::slider(range, value, |v| v), on_change);
        self.nommer_dernier("curseur");
    }

    /// Un trait de separation.
    pub fn add_separator(&mut self) {
        self.items.push(Item::Element(if self.horizontal { crate::vertical_separator() } else { crate::horizontal_separator() }));
    }

    /// Un espace qui pousse la suite au bout (a droite, ou en bas).
    pub fn add_space(&mut self) {
        self.items.push(Item::Element(if self.horizontal { Space::new().width(Length::Fill).into() } else { Space::new().height(Length::Fill).into() }));
    }

    /// Un espace fixe, en pixels.
    pub fn add_gap(&mut self, pixels: f32) {
        self.items.push(Item::Element(if self.horizontal { Space::new().width(pixels).into() } else { Space::new().height(pixels).into() }));
    }

    /// Un petit carre de couleur (legende).
    pub fn add_swatch(&mut self, color: Color) {
        let carre = container(Space::new().width(10).height(10)).style(move |_| container::Style { background: Some(color.into()), ..Default::default() });
        self.items.push(Item::Element(carre.into()));
    }

    fn groupe(&mut self, horizontal: bool, defile: bool, fill: impl FnOnce(&mut Panel<'a, D>)) -> &mut Group<'a, D> {
        let mut p = Panel::new(self.actions, horizontal);
        p.pose = self.pose;
        p.chemin = self.chemin_de(self.items.len(), "");
        fill(&mut p);
        self.items.push(Item::Group(Group { panel: p, fond: None, bordure: None, marge: 0, defile, en_bas: false, ligne: false }));
        match self.items.last_mut() {
            Some(Item::Group(g)) => g,
            _ => unreachable!(),
        }
    }

    /// Des elements cote a cote ; `fill` les ajoute.
    pub fn add_row(&mut self, fill: impl FnOnce(&mut Panel<'a, D>)) -> &mut Group<'a, D> {
        self.groupe(true, false, fill)
    }

    /// Une ligne pleine largeur, ses elements cote a cote (`add_space` pousse
    /// la suite a droite). Dans un panneau horizontal (la barre d'etat, la
    /// barre d'outils), les lignes s'empilent l'une sous l'autre ; les
    /// elements ajoutes hors d'une ligne en forment une, a leur place. Sans
    /// `add_stacked_row`, rien ne change : tout sur une ligne. Le nombre de lignes
    /// peut changer d'un affichage a l'autre.
    ///
    /// ```ignore
    /// ecran.add_statusbar(|_, p, d| {
    ///     if let Some(info) = &d.travail_de_claude {
    ///         p.add_stacked_row(|l| { l.add_text(info.clone()).truncate(); });
    ///     }
    ///     p.add_stacked_row(|l| { l.add_text(d.chemin()); l.add_space(); l.add_text(d.volume()); });
    /// });
    /// ```
    pub fn add_stacked_row(&mut self, fill: impl FnOnce(&mut Panel<'a, D>)) -> &mut Group<'a, D> {
        let espacement = self.espacement;
        let g = self.groupe(true, false, |p| {
            p.espacement = espacement;
            fill(p)
        });
        g.ligne = true;
        g
    }

    /// Des elements l'un sous l'autre, regroupes (un cadre, un espacement a part).
    pub fn add_column(&mut self, fill: impl FnOnce(&mut Panel<'a, D>)) -> &mut Group<'a, D> {
        self.groupe(false, false, fill)
    }

    /// Une zone qui defile, dans la hauteur restante.
    pub fn add_scroll(&mut self, fill: impl FnOnce(&mut Panel<'a, D>)) -> &mut Group<'a, D> {
        self.groupe(false, true, fill)
    }

    /// Des onglets : une barre (`position` : en haut ou en bas) avec un
    /// onglet par titre, et sous elle (ou au-dessus) le contenu de l'onglet
    /// `active` (rang dans `titles`, lu dans les donnees) dans toute la
    /// hauteur restante : `fill` le remplit, avec ce rang (seul l'onglet actif
    /// est construit ; un `add_scroll` y defile dans la place qui reste). Un
    /// clic sur un autre onglet appelle `on_select` avec son rang (par
    /// `Window::around_actions`, comme un bouton) ; sur l'onglet actif, rien.
    /// Comme les intercalaires d'un classeur : le contenu sur une feuille
    /// encadree, plus claire que le panneau ; l'onglet actif de la couleur de
    /// la feuille, raccorde sans trait ; les autres plus sombres et plus
    /// courts, derriere le bord de la feuille, eclaircis au survol. Chaque
    /// onglet a la largeur de son titre, alignes a gauche. `.enabled(k, false)`
    /// grise l'onglet `k` (texte attenue) ; `.tooltip(k, texte)` lui donne une
    /// bulle ; `.modified(k, true)` le marque modifie. `.closable(on_close)`
    /// en fait des onglets de documents, facon navigateur (une croix par
    /// onglet, largeurs bornees qui retrecissent quand la barre est pleine :
    /// voir `Tabs::closable`).
    ///
    /// ```ignore
    /// p.add_tabs(TabsPosition::Bottom, &["Arbre", "Simulation"], doc.onglet, |d: &mut Doc, k| d.onglet = k, |p, k| match k {
    ///     0 => { p.add_scroll(|p| arbre(p, doc)); }
    ///     _ => { p.add_scroll(|p| axes(p, doc)); }
    /// })
    /// .enabled(1, !doc.axes.is_empty());
    ///
    /// // Des documents :
    /// let titres: Vec<&str> = doc.fichiers.iter().map(|f| f.nom.as_str()).collect();
    /// let t = p.add_tabs(TabsPosition::Top, &titres, doc.actif, |d: &mut Doc, k| d.actif = k, |p, k| vue(p, &doc.fichiers[k]));
    /// t.closable(|d: &mut Doc, k| d.fermer(k));
    /// for (k, f) in doc.fichiers.iter().enumerate() {
    ///     t.modified(k, f.modifie).tooltip(k, f.chemin.display().to_string());
    /// }
    /// ```
    pub fn add_tabs(
        &mut self,
        position: TabsPosition,
        titles: &[&str],
        active: usize,
        on_select: impl Fn(&mut D, usize) + 'static,
        fill: impl FnOnce(&mut Panel<'a, D>, usize),
    ) -> &mut Tabs<'a> {
        let on_select = std::rc::Rc::new(on_select);
        let onglets = titles
            .iter()
            .enumerate()
            .map(|(k, titre)| {
                let msg = if k == active {
                    Msg::Rien
                } else {
                    let f = on_select.clone();
                    let i = enregistrer(self.actions, Action::Simple(Box::new(move |d| f(d, k))));
                    nommer_cible(i, || format!("onglet « {titre} »"));
                    Msg::Action(i)
                };
                let mut b = Button::new((*titre).to_string(), Some(msg));
                b.tab().fill().selected(k == active);
                b
            })
            .collect();
        let mut p = Panel::new(self.actions, false);
        p.chemin = self.chemin_de(self.items.len(), "/t");
        fill(&mut p, active);
        let modifies = vec![false; titles.len()];
        // Le contenu devient un widget tout de suite : sa description, s'il
        // en faut une, se fait maintenant.
        let decrit = if en_description() { decrire_elements(&p) } else { vec![] };
        self.items.push(Item::Tabs(Tabs { position, onglets, contenu: p.contenu(true), fermer: None, fermetures: None, modifies, decrit }));
        match self.items.last_mut() {
            Some(Item::Tabs(t)) => t,
            _ => unreachable!(),
        }
    }

    /// Une grille en lecture, facon tableur, dans toute la place qui reste :
    /// `columns` le titre, la largeur et l'alignement de chaque colonne ;
    /// `fill` ajoute les lignes de haut en bas (`Grid::row`). Une seule sorte
    /// de ligne : un titre ou un total est une ligne avec un style
    /// (`RowStyle`) et des cellules fusionnees (`TableCell::span`,
    /// `span_rest`). Une ligne avec une cle (`GridRow::key`) est cliquable :
    /// un clic gauche ou droit appelle `on_click` avec un `GridClick` (la cle,
    /// la colonne, le bouton, double clic, les touches), par
    /// `Window::around_actions`. En-tete fixe, les lignes defilent dessous, le
    /// tout defile de cote quand les colonnes ne tiennent pas
    /// (`Grid::min_width`).
    ///
    /// ```ignore
    /// p.add_grid(&colonnes, |d: &mut Doc, c: GridClick<Cle>| match (c.key, c.button) {
    ///     (Cle::Piece(k), GridButton::Left) => d.choisir_piece(k, c.modifiers.control()),
    ///     (cle, GridButton::Right) => d.ouvrir_reglages(cle),
    ///     _ => {}
    /// }, |g| {
    ///     g.plain_rows();
    ///     g.row(|r| { r.style(RowStyle::Title).key(Cle::Matiere(0)); r.text("ASA Jaune — 2 plateaux").span_rest(); });
    ///     g.row(|r| { r.key(Cle::Piece(12)); r.text("1"); r.text("support"); r.swatch(jaune); });
    ///     g.row(|r| { r.style(RowStyle::Total).key(Cle::Plateau(0)); r.text("1"); r.text("plateau 1, buse 0,6 mm, ≈ 1,68 kg").span_rest(); });
    ///     g.select(Cle::Piece(12));
    /// });
    /// ```
    pub fn add_grid<K: Clone + PartialEq + 'static>(&mut self, columns: &[TableColumn], on_click: impl Fn(&mut D, GridClick<K>) + 'static, fill: impl FnOnce(&mut Grid<K>)) {
        let mut g = Grid::new();
        fill(&mut g);
        let cles = g.cles();
        let i = enregistrer(
            self.actions,
            Action::Event(Box::new(move |d, p: &Payload| {
                if let Some(&(ligne, column, button, double, modifiers)) = p.0.downcast_ref::<ClicGrille>()
                    && let Some(Some(key)) = cles.get(ligne)
                {
                    on_click(d, GridClick { key: key.clone(), column, button, double, modifiers });
                }
            })),
        );
        self.items.push(Item::Element(g.view(columns, i)));
        self.nommer_dernier("grille");
    }

    /// Un arbre repliable. `expanded` : les cles des noeuds ouverts ;
    /// `on_toggle` recoit la cle d'un noeud a ouvrir ou fermer, `on_click`
    /// la valeur donnee a `Node::on_click`.
    pub fn add_tree<K: Clone + Send + Sync + 'static>(
        &mut self,
        nodes: Vec<Node<K>>,
        expanded: &Expanded,
        on_toggle: impl Fn(&mut D, String) + 'static,
        on_click: impl Fn(&mut D, K) + 'static,
    ) {
        let noeuds = nodes.into_iter().map(noeud_d_arbre).collect();
        let arbre = crate::tree(noeuds, expanded, |cle| Arbre::Deplier(cle.to_string()));
        self.add_widget(arbre, move |d, a| match a {
            Arbre::Deplier(cle) => on_toggle(d, cle),
            Arbre::Clic(k) => on_click(d, k),
            Arbre::Coche(_) => {}
        });
        self.nommer_dernier("arbre");
    }

    /// Un arbre avec des cases a cocher (`Node::checked`, `Node::check`) :
    /// comme `add_tree`, et `on_check` recoit les cases qui changent, en
    /// (cle, cochee), a ranger dans le document.
    ///
    /// - `propagate` faux : chaque case est independante ; seule la case
    ///   cliquee change.
    /// - `propagate` vrai : cocher ou decocher une case fait de meme pour
    ///   toute sa descendance, et chaque parent affiche l'etat de ses enfants
    ///   (tous coches, aucun, ou `Check::Mixed`) — quel que soit l'etat que
    ///   l'application lui donne. Les parents qui changent sont dans la liste
    ///   (un parent mixte compte comme non coche) ; un clic sur une case
    ///   mixte la coche, avec ses enfants.
    ///
    /// ```ignore
    /// p.add_check_tree(noeuds, &doc.ouverts, true, |d, cle| d.basculer(cle), |d, k| d.voir(k),
    ///     |d, changes| for (cle, oui) in changes { d.coches.insert(cle, oui); });
    /// ```
    pub fn add_check_tree<K: Clone + Send + Sync + 'static>(
        &mut self,
        nodes: Vec<Node<K>>,
        expanded: &Expanded,
        propagate: bool,
        on_toggle: impl Fn(&mut D, String) + 'static,
        on_click: impl Fn(&mut D, K) + 'static,
        on_check: impl Fn(&mut D, Vec<(String, bool)>) + 'static,
    ) {
        let mut noeuds: Vec<Node<Arbre<K>>> = nodes.into_iter().map(noeud_d_arbre).collect();
        if propagate {
            noeuds.iter_mut().for_each(|n| {
                crate::widgets::tree::deriver_coches(n);
            });
        }
        // La forme de l'arbre et ses cases, sans les messages, pour le calcul au clic.
        fn forme<K>(n: &Node<Arbre<K>>) -> Node<()> {
            Node { key: n.key.clone(), label: String::new(), detail: None, on_click: None, selected: false, progress: None, check: n.check, on_check: None, children: n.children.iter().map(forme).collect() }
        }
        let cases: Vec<Node<()>> = noeuds.iter().map(forme).collect();
        let arbre = crate::tree(noeuds, expanded, |cle| Arbre::Deplier(cle.to_string()));
        self.add_widget(arbre, move |d, a| match a {
            Arbre::Deplier(cle) => on_toggle(d, cle),
            Arbre::Clic(k) => on_click(d, k),
            Arbre::Coche(cle) => {
                let changes = crate::widgets::tree::changements_coches(&cases, &cle, propagate);
                if !changes.is_empty() {
                    on_check(d, changes);
                }
            }
        });
        self.nommer_dernier("arbre a cases");
    }

    /// Comme `add_check_tree`, sur un arbre partage que l'application garde
    /// d'une image a l'autre : rien n'est recopie, seules les lignes ouvertes
    /// sont parcourues et construites (un sous-arbre replie ne coute rien).
    /// Avec `propagate`, l'etat affiche des parents est calcule en un
    /// parcours de l'arbre, sans le recopier ; le calcul des cases qui
    /// changent n'est fait qu'au clic d'une case.
    ///
    /// ```ignore
    /// // doc.arbre : Arc<Vec<Node<Cle>>>, refait seulement quand le modele change.
    /// p.add_check_tree_shared(&doc.arbre, &doc.ouverts, false, |d, cle| d.basculer(cle), |d, k| d.voir(k),
    ///     |d, changes| for (cle, oui) in changes { d.coches.insert(cle, oui); });
    /// ```
    pub fn add_check_tree_shared<K: Clone + Send + Sync + 'static>(
        &mut self,
        nodes: &Arc<Vec<Node<K>>>,
        expanded: &Expanded,
        propagate: bool,
        on_toggle: impl Fn(&mut D, String) + 'static,
        on_click: impl Fn(&mut D, K) + 'static,
        on_check: impl Fn(&mut D, Vec<(String, bool)>) + 'static,
    ) {
        let derivees = propagate.then(|| crate::widgets::tree::deriver_a_plat(nodes));
        let convertir = |n: &Node<K>, check: Option<crate::tree::Check>| Node {
            key: n.key.clone(),
            label: n.label.clone(),
            detail: n.detail.clone(),
            on_click: n.on_click.clone().map(Arbre::Clic),
            selected: n.selected,
            progress: n.progress,
            check,
            on_check: check.map(|_| Arbre::Coche(n.key.clone())),
            children: vec![],
        };
        let arbre = crate::widgets::tree::tree_emprunte(nodes, expanded, derivees.as_ref(), &convertir, |cle| Arbre::Deplier(cle.to_string()));
        let cases = Arc::clone(nodes);
        self.add_widget(arbre, move |d, a| match a {
            Arbre::Deplier(cle) => on_toggle(d, cle),
            Arbre::Clic(k) => on_click(d, k),
            Arbre::Coche(cle) => {
                let changes = crate::widgets::tree::changements_coches(&cases, &cle, propagate);
                if !changes.is_empty() {
                    on_check(d, changes);
                }
            }
        });
        self.nommer_dernier("arbre a cases");
    }

    /// Un widget qui produit ses propres evenements (`E`) : `on_event` les
    /// recoit. Pour un widget de RustUI qui n'a pas sa methode ici (l'editeur
    /// de code, une courbe...).
    pub fn add_widget<E: Clone + Send + Sync + 'static>(&mut self, element: impl Into<Element<'a, E>>, on_event: impl Fn(&mut D, E) + 'static) {
        let i = enregistrer(
            self.actions,
            Action::Event(Box::new(move |d, p: &Payload| {
                if let Some(e) = p.0.downcast_ref::<E>() {
                    on_event(d, e.clone());
                }
            })),
        );
        self.items.push(Item::Element(element.into().map(move |e| Msg::Event(i, Payload(Arc::new(e))))));
        self.nommer_dernier("widget");
    }

    /// Une vue 3D (option `view3d`) sur toute la place. `view` : la vue du
    /// document ; `lens` : ou la trouver pour y ranger la camera que les
    /// gestes deplacent (sans passer par `Window::around_actions` : bouger la
    /// camera n'est pas une action a annuler). `on_event` recoit `Picked`
    /// (par `around_actions`, comme un clic de bouton), `Hovered` et
    /// `CameraChanged` (hors `around_actions`) ; en navigation SketchUp, les
    /// glisser a gauche (`Drag` : seul `End` passe par `around_actions`).
    /// Un fond choisi a l'icone (`set_background_picker`) est range dans la
    /// vue par `lens`, puis `BackgroundChanged` arrive (hors `around_actions`) ;
    /// de meme pour un style de rendu (`set_render_style_picker`,
    /// `RenderStyleChanged`).
    ///
    /// ```ignore
    /// p.set_padding(0);
    /// p.add_view3d(&doc.vue, |d: &mut Doc| &mut d.vue, |d, ev| {
    ///     if let View3dEvent::Picked { hit, .. } = ev { d.selection = hit.map(|h| h.tag); }
    /// });
    /// ```
    #[cfg(feature = "view3d")]
    pub fn add_view3d(
        &mut self,
        view: &crate::view3d::View3d,
        lens: impl Fn(&mut D) -> &mut crate::view3d::View3d + 'static,
        on_event: impl Fn(&mut D, crate::view3d::View3dEvent) + 'static,
    ) {
        use crate::view3d::{DragPhase, Programme, Sortie, View3dEvent};
        let on_event = std::rc::Rc::new(on_event);
        let sur_evenement = on_event.clone();
        let direct = enregistrer(
            self.actions,
            Action::Direct(Box::new(move |d, p: &Payload| {
                // Plusieurs sorties d'un meme evenement (iced 0.14 n'en publie qu'une) : dans l'ordre.
                let sorties: Vec<&Sortie> = match p.0.downcast_ref::<Sortie>() {
                    Some(Sortie::Plusieurs(v)) => v.iter().collect(),
                    Some(s) => vec![s],
                    None => vec![],
                };
                for s in sorties {
                    match s {
                        Sortie::Camera(c) => lens(d).camera = *c,
                        Sortie::Event(e) => on_event(d, e.clone()),
                        Sortie::Outil(t) => lens(d).set_nav_tool(*t),
                        Sortie::Fond(f) => {
                            lens(d).set_background_preset(*f);
                            on_event(d, View3dEvent::BackgroundChanged(*f));
                        }
                        Sortie::Style(s) => {
                            lens(d).set_render_style(*s);
                            on_event(d, View3dEvent::RenderStyleChanged(*s));
                        }
                        Sortie::Plusieurs(_) => {}
                    }
                }
            })),
        );
        let action = enregistrer(
            self.actions,
            Action::Event(Box::new(move |d, p: &Payload| {
                if let Some(Sortie::Event(e)) = p.0.downcast_ref::<Sortie>() {
                    sur_evenement(d, e.clone());
                }
            })),
        );
        nommer_cible(direct, || "vue 3D".into());
        nommer_cible(action, || "vue 3D".into());
        let message = move |s| match s {
            // Un clic, la fin d'un glisser : des actions (historique). Le reste : direct.
            Sortie::Event(View3dEvent::Picked { .. } | View3dEvent::Drag { phase: DragPhase::End, .. }) => Msg::Event(action, Payload(Arc::new(s))),
            _ => Msg::Direct(direct, Payload(Arc::new(s))),
        };
        let (vue, icones) = Programme::couches(view);
        let posee = VuePosee::new(vue.map(message), icones.map(|e| e.map(message)), Programme::reserves(view));
        self.items.push(Item::Vue(Box::new(posee)));
    }

    /// Des elements ordinaires (boutons, textes, rangees...) poses par-dessus
    /// la vue 3D ou 2D ajoutee avant (`add_view3d`, `add_view2d`), dans un de
    /// ses coins, a 8 px des bords. `fill` remplit un panneau comme les
    /// autres : en colonne, `add_row` pour mettre cote a cote ; vide, rien ne
    /// s'affiche. `set_spacing`, `set_padding`, `set_background` et
    /// `set_width` le reglent. Un second appel pour le meme coin ajoute a la
    /// suite du premier.
    ///
    /// Un clic sur un de ces elements (meme un texte ou un bouton grise) ne va
    /// pas a la vue ; entre eux et autour, la vue recoit tout comme sans eux.
    /// Un geste commence dans la vue continue en passant par-dessus. Ce qui
    /// prend toute la largeur (un champ sans `width`, un curseur `add_slider`)
    /// la prend dans la vue : le borner par `set_width`.
    ///
    /// Les elements se decalent de ce que la vue montre deja dans ce coin :
    /// voir `Corner`.
    ///
    /// ```ignore
    /// p.add_view3d(&doc.vue, |d: &mut Doc| &mut d.vue, |d, ev| d.vue_3d(ev));
    /// p.add_overlay(Corner::BottomLeft, |p| {
    ///     if !doc.choisies.is_empty() {
    ///         p.add_row(|l| {
    ///             l.add_button("Impression selective", |d: &mut Doc| d.imprimer_le_choix()).primary();
    ///             l.add_button("Tout", |d: &mut Doc| d.choisies.clear());
    ///         });
    ///     }
    /// });
    /// ```
    ///
    /// # Panics
    /// Si aucune vue n'a ete ajoutee avant dans ce panneau.
    #[cfg(any(feature = "view3d", feature = "view2d"))]
    pub fn add_overlay(&mut self, corner: Corner, fill: impl FnOnce(&mut Panel<'a, D>)) {
        let actions = self.actions;
        let k = self.items.iter().rposition(|i| matches!(i, Item::Vue(_)));
        let k = k.expect("add_overlay : ajouter d'abord la vue (add_view3d ou add_view2d)");
        let chemin = self.chemin_de(k, &format!("/o{}", corner as usize));
        let Item::Vue(vue) = &mut self.items[k] else { unreachable!() };
        fill(vue.coin(corner, || {
            let mut p = Panel::new(actions, false);
            p.pose = true;
            p.chemin = chemin;
            p
        }));
    }

    /// Une vue 2D vectorielle (option `view2d`) sur toute la place, comme
    /// `add_view3d` : `lens` dit ou ranger la camera que la molette et les
    /// glisser a droite ou au milieu deplacent (hors `around_actions`) ;
    /// `on_event` recoit `Picked`, `DoubleClicked` et la fin d'un `Drag` par
    /// `around_actions`, le reste directement.
    ///
    /// ```ignore
    /// p.set_padding(0);
    /// p.add_view2d(&doc.plan, |d: &mut Doc| &mut d.plan, |d, ev| d.outil_2d(ev));
    /// ```
    #[cfg(feature = "view2d")]
    pub fn add_view2d(
        &mut self,
        view: &crate::view2d::View2d,
        lens: impl Fn(&mut D) -> &mut crate::view2d::View2d + 'static,
        on_event: impl Fn(&mut D, crate::view2d::View2dEvent) + 'static,
    ) {
        use crate::view2d::{DragPhase, Programme2d, Sortie2d, View2dEvent};
        let lens = std::rc::Rc::new(lens);
        let on_event = std::rc::Rc::new(on_event);
        let traiter = move |d: &mut D, p: &Payload| {
            if let Some(s) = p.0.downcast_ref::<Sortie2d>() {
                if let Some(c) = s.camera {
                    lens(d).set_camera(c);
                }
                if let Some(e) = &s.event {
                    on_event(d, e.clone());
                }
            }
        };
        let traiter = std::rc::Rc::new(traiter);
        let (t1, t2) = (traiter.clone(), traiter);
        let direct = enregistrer(self.actions, Action::Direct(Box::new(move |d, p| t1(d, p))));
        let action = enregistrer(self.actions, Action::Event(Box::new(move |d, p| t2(d, p))));
        nommer_cible(direct, || "vue 2D".into());
        nommer_cible(action, || "vue 2D".into());
        let vue = Programme2d::element(view).map(move |s: Sortie2d| match s.event {
            // Un clic, un double clic, la fin d'un glisser : des actions (historique).
            Some(View2dEvent::Picked { .. } | View2dEvent::DoubleClicked { .. } | View2dEvent::Drag { phase: DragPhase::End, .. }) => Msg::Event(action, Payload(Arc::new(s))),
            _ => Msg::Direct(direct, Payload(Arc::new(s))),
        });
        self.items.push(Item::Vue(Box::new(VuePosee::new(vue, None, Programme2d::reserves(view)))));
    }

    /// Une discussion avec une IA (option `ia`) sur toute la place : le fil
    /// des messages, la saisie (Entree envoie, Maj+Entree va a la ligne),
    /// l'engrenage des reglages (fournisseur, modele, effort, cle API dans le
    /// coffre de Windows, test). `chat` : la discussion du document ; `lens` :
    /// ou la trouver ; `system` : les instructions de l'application, lues a
    /// chaque envoi (par exemple le code courant). Rien ne passe par
    /// `around_actions` ; la reponse est relevee toute seule pendant qu'elle
    /// arrive.
    ///
    /// ```ignore
    /// p.set_padding(0);
    /// p.add_chat(&doc.chat, |d: &mut Doc| &mut d.chat, |d: &Doc| format!("Le code courant :\n{}", d.code));
    /// ```
    #[cfg(feature = "ia")]
    pub fn add_chat(
        &mut self,
        chat: &'a crate::ia::Chat,
        lens: impl Fn(&mut D) -> &mut crate::ia::Chat + 'static,
        system: impl Fn(&D) -> String + 'static,
    ) {
        self.add_chat_with(chat, lens, system, |_| {});
    }

    /// `add_chat`, avec des elements de l'application dans l'en-tete, en
    /// ligne juste avant l'engrenage : `header` les ajoute comme dans un
    /// panneau (boutons, boutons image...), leurs actions passent par
    /// `around_actions` comme ailleurs. L'en-tete a 28 pixels de haut, avec
    /// ou sans eux : la hauteur d'un bouton image de 20 pixels.
    ///
    /// ```ignore
    /// p.add_chat_with(&doc.chat, |d: &mut Doc| &mut d.chat, |d: &Doc| d.code.clone(), |h| {
    ///     h.add_image_button("icones/claude.png", |d: &mut Doc| d.ia_externe = true).size(20).tooltip("Passer à Claude Desktop");
    /// });
    /// ```
    #[cfg(feature = "ia")]
    pub fn add_chat_with(
        &mut self,
        chat: &'a crate::ia::Chat,
        lens: impl Fn(&mut D) -> &mut crate::ia::Chat + 'static,
        system: impl Fn(&D) -> String + 'static,
        header: impl FnOnce(&mut Panel<'a, D>),
    ) {
        use crate::ia::ChatMsg;
        let mut zone = Panel::new(self.actions, true);
        zone.espacement = Some(6);
        header(&mut zone);
        let boutons = (!zone.items.is_empty()).then(|| zone.contenu(false));
        let lens = std::rc::Rc::new(lens);
        let l = lens.clone();
        let direct = enregistrer(
            self.actions,
            Action::Direct(Box::new(move |d, p: &Payload| {
                if let Some(m) = p.0.downcast_ref::<ChatMsg>() {
                    let s = m.veut_system().then(|| system(d));
                    l(d).update(m.clone(), s);
                }
            })),
        );
        enregistrer(self.actions, Action::Sonde { relever: Box::new(move |d| { lens(d).poll(); }), actif: chat.busy() });
        self.items.push(Item::Element(chat.view_with(boutons, move |m| Msg::Direct(direct, Payload(Arc::new(m))))));
        self.nommer_dernier("discussion");
    }

    /// Un dessin (`canvas::Program`) qui occupe toute la place ; ses
    /// evenements (`E` : souris, clavier...) vont a `on_event`.
    #[cfg(feature = "canvas")]
    pub fn add_canvas<E: Clone + Send + Sync + 'static>(&mut self, program: impl iced::widget::canvas::Program<E> + 'a, on_event: impl Fn(&mut D, E) + 'static) {
        // Le calque rogne le dessin a sa place (un canvas iced deborde sinon).
        let dessin = crate::layer(iced::widget::canvas(program).width(Length::Fill).height(Length::Fill));
        self.add_widget(dessin, on_event);
        self.nommer_dernier("dessin");
    }

    /// Une courbe, sur `height` pixels de haut.
    #[cfg(feature = "canvas")]
    pub fn add_curve(&mut self, curve: crate::Curve, height: f32) {
        self.items.push(Item::Element(curve.view(height)));
        self.nommer_dernier("courbe");
    }

    /// Passerelle de migration : un element de l'interface a `Message`, dont les
    /// messages vont au gestionnaire declare par `Window::legacy`.
    pub fn add_legacy<M: Send + Sync + 'static>(&mut self, element: impl Into<Element<'a, M>>) {
        self.items.push(Item::Element(element.into().map(|m| Msg::Ancien(Payload(Arc::new(m))))));
        self.nommer_dernier("ancien");
    }

    /// Marge interieure du panneau, en pixels (0 : le contenu touche les bords).
    pub fn set_padding(&mut self, pixels: u16) {
        self.marge = Some(pixels);
    }

    /// Ecart entre les elements, en pixels.
    pub fn set_spacing(&mut self, pixels: u16) {
        self.espacement = Some(pixels);
    }

    /// Largeur fixe du panneau, en pixels (dans un `Splitter`, au lieu de sa part).
    pub fn set_width(&mut self, pixels: f32) {
        self.largeur = Some(pixels);
    }

    /// Hauteur fixe du panneau, en pixels.
    pub fn set_height(&mut self, pixels: f32) {
        self.hauteur = Some(pixels);
    }

    /// Taille minimale du panneau dans un `Splitter`, en pixels, quand on tire
    /// une bordure a la souris (40 par defaut) : sa largeur dans un decoupage
    /// horizontal, sa hauteur dans un decoupage vertical.
    pub fn set_min_size(&mut self, pixels: f32) {
        self.taille_min = Some(pixels);
    }

    /// Le panneau n'est pas affiche (sa place revient aux autres).
    pub fn hide(&mut self) {
        self.cache = true;
    }

    /// Tout le panneau defile.
    pub fn set_scroll(&mut self) {
        self.defile = true;
    }

    pub fn set_background(&mut self, color: Color) {
        self.fond = Some(color);
    }

    /// Le contenu au milieu du panneau.
    pub fn set_centered(&mut self) {
        self.centre = true;
    }

    /// `action` recoit la taille reelle du panneau (pixels logiques, apres la
    /// mise en page : barres et bordures deja otees), au premier affichage
    /// puis a chaque changement ; hors `Window::around_actions` (ce n'est
    /// pas une action de l'utilisateur). Par exemple pour regler les parts
    /// d'un `Splitter` selon la place.
    pub fn on_resize(&mut self, action: impl Fn(&mut D, f32, f32) + 'static) {
        let i = enregistrer(
            self.actions,
            Action::Direct(Box::new(move |d, p: &Payload| {
                if let Some(s) = p.0.downcast_ref::<iced::Size>() {
                    action(d, s.width, s.height);
                }
            })),
        );
        self.mesure = Some(i);
    }

    /// Les elements, en ligne ou en colonne ; une colonne `large` prend toute la largeur.
    pub(crate) fn contenu(mut self, large: bool) -> Element<'a, Msg> {
        let horizontal = self.horizontal;
        let espacement = self.espacement.unwrap_or(8);
        let centre = self.centre;
        let actions = self.actions;
        let (pose, a_droite) = (self.pose, self.a_droite);
        let chemin = std::mem::take(&mut self.chemin);
        let items: Vec<(bool, Element<'a, Msg>)> = self
            .items
            .into_iter()
            .enumerate()
            .map(|(k, item): (usize, Item<'a, D>)| {
                let ligne = matches!(&item, Item::Group(g) if g.ligne);
                // Pose sur une vue : l'element garde la souris pour lui. Un
                // groupe sans cadre laisse passer entre ses elements, qui
                // ont chacun la leur.
                let garde = pose && !matches!(&item, Item::Group(g) if !g.defile && g.fond.is_none() && g.bordure.is_none());
                let e = match item {
                Item::Input(mut t) => {
                    if let Some(f) = t.soumettre.take() {
                        t.sur_entree = Some(enregistrer(actions, Action::Brute(f)));
                    }
                    t.view()
                }
                Item::Tabs(mut t) => {
                    if let Some(f) = t.fermer.take() {
                        t.fermetures = Some(
                            (0..t.onglets.len())
                                .map(|k| {
                                    let i = enregistrer(actions, Action::Brute(f(k)));
                                    nommer_cible(i, || format!("croix de l'onglet « {} »", t.onglets[k].label));
                                    Some(Msg::Action(i))
                                })
                                .collect(),
                        );
                    }
                    t.view()
                }
                item => item.view(),
                };
                let e = if garde { iced::widget::opaque(e) } else { e };
                // Avec `add_automation` : son rectangle a l'ecran (`reperes.rsc`).
                (ligne, if chemin.is_empty() { e } else { reperer(e, || format!("{chemin}/{k}")) })
            })
            .collect();
        if horizontal {
            if items.iter().any(|(ligne, _)| *ligne) {
                return lignes(items, espacement);
            }
            let items: Vec<_> = items.into_iter().map(|(_, e)| e).collect();
            return row(items).spacing(u32::from(espacement)).align_y(iced::Alignment::Center).into();
        }
        let items: Vec<_> = items.into_iter().map(|(_, e)| e).collect();
        if centre {
            column(items).spacing(u32::from(espacement)).align_x(iced::Alignment::Center).into()
        } else if a_droite {
            column(items).spacing(u32::from(espacement)).align_x(iced::Alignment::End).into()
        } else if large {
            column(items).spacing(u32::from(espacement)).width(Length::Fill).into()
        } else {
            column(items).spacing(u32::from(espacement)).into()
        }
    }

    /// Pose sur une vue (`add_overlay`) : a la taille du contenu ; rien s'il est vide.
    #[cfg(any(feature = "view3d", feature = "view2d"))]
    pub(crate) fn into_pose(mut self, a_droite: bool) -> Option<Element<'a, Msg>> {
        if self.items.is_empty() || self.cache {
            return None;
        }
        self.a_droite = a_droite;
        let (marge, fond, largeur, hauteur) = (self.marge.unwrap_or(0), self.fond, self.largeur, self.hauteur);
        let mut boite = container(self.contenu(false)).padding(marge);
        if let Some(l) = largeur {
            boite = boite.width(l);
        }
        if let Some(h) = hauteur {
            boite = boite.height(h);
        }
        Some(match fond {
            // Un fond se voit : il garde la souris, marges comprises.
            Some(c) => iced::widget::opaque(boite.style(move |_| container::Style { background: Some(c.into()), border: Border { radius: 4.0.into(), ..Default::default() }, ..Default::default() })),
            None => boite.into(),
        })
    }

    /// Le contenu seul, sans fond ni marges (pour une modale).
    pub(crate) fn into_content(mut self) -> Element<'a, Msg> {
        self.espacement = Some(self.espacement.unwrap_or(12));
        self.contenu(true)
    }

    pub(crate) fn into_element(self, background: Color) -> Element<'a, Msg> {
        let horizontal = self.horizontal;
        let marge = match self.marge {
            Some(m) => [m, m],
            None if horizontal => [4, 8],
            None => [MARGE_PANNEAU, MARGE_PANNEAU],
        };
        let fond = self.fond.unwrap_or(background);
        let (defile, centre, largeur, hauteur, mesure) = (self.defile, self.centre, self.largeur, self.hauteur, self.mesure);
        let contenu = self.contenu(true);
        let mut boite = if defile {
            container(scrollable(container(contenu).padding(a_droite(marge)).width(Length::Fill)).height(Length::Fill).width(Length::Fill))
        } else {
            container(contenu).padding(marge)
        };
        boite = boite
            .width(largeur.map(Length::Fixed).unwrap_or(Length::Fill))
            .height(hauteur.map(Length::Fixed).unwrap_or(if horizontal { Length::Shrink } else { Length::Fill }))
            .style(move |_| container::Style { background: Some(fond.into()), ..Default::default() });
        if centre {
            boite = boite.center_x(Length::Fill).center_y(Length::Fill);
        }
        match mesure {
            Some(i) => Mesure::new(boite, move |s| Msg::Direct(i, Payload(Arc::new(s)))).into(),
            None => boite.into(),
        }
    }
}

/// Un groupe d'elements (ligne, colonne, zone qui defile), a regler ensuite.
pub class Group<'a, D> {
    pub(crate) panel: Panel<'a, D>,
    pub(crate) fond: Option<Color>,
    pub(crate) bordure: Option<Color>,
    pub(crate) marge: u16,
    pub(crate) defile: bool,
    pub(crate) en_bas: bool,
    /// Une ligne pleine largeur (`Panel::add_stacked_row`).
    pub(crate) ligne: bool,

    pub fn background(&mut self, color: Color) -> &mut Self {
        self.fond = Some(color);
        self
    }

    /// Un cadre de cette couleur.
    pub fn border(&mut self, color: Color) -> &mut Self {
        self.bordure = Some(color);
        self
    }

    /// Marge interieure, en pixels.
    pub fn padding(&mut self, pixels: u16) -> &mut Self {
        self.marge = pixels;
        self
    }

    /// Ecart entre les elements, en pixels.
    pub fn spacing(&mut self, pixels: u16) -> &mut Self {
        self.panel.espacement = Some(pixels);
        self
    }

    /// Une zone qui defile reste collee en bas (un journal qui s'allonge).
    pub fn from_bottom(&mut self) -> &mut Self {
        self.en_bas = true;
        self
    }

    pub(crate) fn view(self) -> Element<'a, Msg> {
        let (fond, bordure, marge, defile, en_bas) = (self.fond, self.bordure, self.marge, self.defile, self.en_bas);
        if self.ligne {
            let contenu = self.panel.contenu(false);
            return container(contenu).padding(marge).width(Length::Fill).into();
        }
        let horizontal = self.panel.horizontal;
        // Un groupe a la taille de son contenu, sauf encadre ou defilant : toute la largeur.
        let large = defile || fond.is_some() || bordure.is_some();
        let contenu = self.panel.contenu(large);
        let contenu: Element<'a, Msg> = if defile {
            let s = scrollable(container(contenu).padding(a_droite([0, 0]))).width(Length::Fill).height(Length::Fill);
            if en_bas { s.anchor_bottom().into() } else { s.into() }
        } else {
            contenu
        };
        let mut boite = container(contenu).padding(marge);
        if large && !horizontal || defile {
            boite = boite.width(Length::Fill);
        }
        if defile {
            boite = boite.height(Length::Fill);
        }
        if fond.is_some() || bordure.is_some() {
            boite = boite.style(move |_| container::Style {
                background: fond.map(Into::into),
                border: Border { color: bordure.unwrap_or(Color::TRANSPARENT), width: if bordure.is_some() { 1.0 } else { 0.0 }, radius: 4.0.into() },
                ..Default::default()
            });
        }
        boite.into()
    }
}

/// La barre de menus en cours de remplissage.
pub class MenuBar<'a, D> {
    pub(crate) menus: Vec<crate::Menu<Msg>>,
    pub(crate) buttons: Vec<crate::BarButton<Msg>>,
    pub(crate) actions: &'a Actions<D>,

    pub(crate) fn new(actions: &'a Actions<D>) -> Self {
        Self { menus: vec![], buttons: vec![], actions }
    }

    /// Un menu de la barre ; on y ajoute ses entrees a la suite.
    pub fn menu(&mut self, label: impl Into<std::borrow::Cow<'static, str>>) -> MenuBuilder<'_, 'a, D> {
        self.menus.push(crate::Menu::new(label, vec![]));
        MenuBuilder { bar: self }
    }

    /// Un bouton-icone, apres le dernier menu (a la suite des autres boutons),
    /// de la hauteur des titres de menus ; grise quand `enabled` est faux.
    /// `.active(..)` le surligne, `.tooltip(..)` lui donne une infobulle.
    pub fn button(&mut self, icon: crate::MenuIcon, enabled: bool, action: impl Fn(&mut D) + 'static) -> MenuButton<'_, 'a, D> {
        let i = enregistrer(self.actions, Action::Simple(Box::new(action)));
        self.buttons.push(crate::BarButton::when(icon, enabled, Msg::Action(i)));
        MenuButton { bar: self }
    }
}

/// Le dernier bouton-icone ajoute a la barre de menus.
pub class MenuButton<'b, 'a, D> {
    pub(crate) bar: &'b mut MenuBar<'a, D>,

    fn dernier(&mut self) -> &mut crate::BarButton<Msg> {
        self.bar.buttons.last_mut().unwrap()
    }

    /// Surligne quand `active` est vrai (lecture en cours, par exemple).
    pub fn active(mut self, active: bool) -> Self {
        self.dernier().active = active;
        self
    }

    /// Une infobulle, sous le bouton.
    pub fn tooltip(mut self, text: impl Into<std::borrow::Cow<'static, str>>) -> Self {
        self.dernier().tooltip = Some(text.into());
        self
    }
}

/// Les entrees d'un menu.
pub class MenuBuilder<'b, 'a, D> {
    pub(crate) bar: &'b mut MenuBar<'a, D>,

    fn pousser(&mut self, item: crate::MenuItem<Msg>) {
        self.bar.menus.last_mut().unwrap().items.push(item);
    }

    /// Une entree ; `action` modifie les donnees.
    pub fn item(mut self, label: impl Into<std::borrow::Cow<'static, str>>, action: impl Fn(&mut D) + 'static) -> Self {
        let i = enregistrer(self.bar.actions, Action::Simple(Box::new(action)));
        let label = label.into();
        nommer_cible(i, || format!("menu « {label} »"));
        self.pousser(crate::MenuItem::new(label, Msg::Action(i)));
        self
    }

    /// Une entree grisee quand `enabled` est faux.
    pub fn item_if(mut self, label: impl Into<std::borrow::Cow<'static, str>>, enabled: bool, action: impl Fn(&mut D) + 'static) -> Self {
        let i = enregistrer(self.bar.actions, Action::Simple(Box::new(action)));
        let label = label.into();
        nommer_cible(i, || format!("menu « {label} »"));
        self.pousser(crate::MenuItem::when(label, enabled, Msg::Action(i)));
        self
    }

    /// Une image devant la derniere entree ajoutee (sous-menu compris), en
    /// carre de 16 pixels, estompee si l'entree est grisee. Des qu'une entree
    /// du menu en a une, tous les libelles s'alignent. Option `image`.
    #[cfg(feature = "image")]
    pub fn icon(self, path: impl Into<std::path::PathBuf>) -> Self {
        if let Some(i) = self.bar.menus.last_mut().and_then(|m| m.items.last_mut()) {
            i.icon = Some(path.into());
        }
        self
    }

    /// Un sous-menu, ouvert a droite au survol ; `fill` y ajoute ses entrees.
    pub fn submenu(mut self, label: impl Into<std::borrow::Cow<'static, str>>, fill: impl FnOnce(&mut SubMenu<'a, D>)) -> Self {
        let mut s = SubMenu { items: vec![], actions: self.bar.actions };
        fill(&mut s);
        self.pousser(crate::MenuItem::submenu(label, s.items));
        self
    }

    /// Un trait fin entre deux groupes d'entrees (inerte).
    pub fn separator(mut self) -> Self {
        self.pousser(crate::MenuItem::separator());
        self
    }

    /// Une entree qui affiche un autre ecran.
    pub fn screen_item(mut self, label: impl Into<std::borrow::Cow<'static, str>>, screen: &'static str) -> Self {
        self.pousser(crate::MenuItem::new(label, Msg::Show(screen)));
        self
    }

    /// Une entree qui ferme l'application.
    pub fn quit_item(mut self, label: impl Into<std::borrow::Cow<'static, str>>) -> Self {
        self.pousser(crate::MenuItem::new(label, Msg::Quit));
        self
    }
}

/// Les entrees d'un sous-menu.
pub class SubMenu<'a, D> {
    pub(crate) items: Vec<crate::MenuItem<Msg>>,
    pub(crate) actions: &'a Actions<D>,

    /// Une entree ; `action` modifie les donnees.
    pub fn item(&mut self, label: impl Into<std::borrow::Cow<'static, str>>, action: impl Fn(&mut D) + 'static) {
        let i = enregistrer(self.actions, Action::Simple(Box::new(action)));
        let label = label.into();
        nommer_cible(i, || format!("menu « {label} »"));
        self.items.push(crate::MenuItem::new(label, Msg::Action(i)));
    }

    /// Une entree grisee quand `enabled` est faux.
    pub fn item_if(&mut self, label: impl Into<std::borrow::Cow<'static, str>>, enabled: bool, action: impl Fn(&mut D) + 'static) {
        let i = enregistrer(self.actions, Action::Simple(Box::new(action)));
        let label = label.into();
        nommer_cible(i, || format!("menu « {label} »"));
        self.items.push(crate::MenuItem::when(label, enabled, Msg::Action(i)));
    }

    /// Une image devant la derniere entree ajoutee : `s.item(..); s.icon(..);`
    /// (voir `MenuBuilder::icon`). Option `image`.
    #[cfg(feature = "image")]
    pub fn icon(&mut self, path: impl Into<std::path::PathBuf>) {
        if let Some(i) = self.items.last_mut() {
            i.icon = Some(path.into());
        }
    }

    /// Un trait fin entre deux groupes d'entrees (inerte).
    pub fn separator(&mut self) {
        self.items.push(crate::MenuItem::separator());
    }
}

#[cfg(all(test, feature = "testing"))]
mod tests {
    use super::*;
    use iced::Rectangle;
    use iced::advanced::Layout;

    /// Les feuilles visibles de la mise en page (les textes), dans l'ordre.
    fn feuilles(l: Layout<'_>, v: &mut Vec<Rectangle>) {
        let mut enfants = l.children().peekable();
        if enfants.peek().is_none() {
            let b = l.bounds();
            if b.width > 0.0 && b.height > 0.0 {
                v.push(b);
            }
        }
        for e in enfants {
            feuilles(e, v);
        }
    }

    /// Une barre horizontale (comme la barre d'etat) de 600 px, remplie par `fill`.
    fn barre(fill: impl for<'a> FnOnce(&mut Panel<'a, ()>)) -> Vec<Rectangle> {
        let actions: Actions<()> = RefCell::new(vec![]);
        let mut p = Panel::new(&actions, true);
        p.espacement = Some(12);
        fill(&mut p);
        let mut e = p.into_element(MENU_BG);
        let racine = crate::testing::capture::layout_of(&mut e, 600, 200);
        let mut v = vec![];
        feuilles(Layout::new(&racine), &mut v);
        v
    }

    /// `add_stacked_row` empile ses lignes (et ce qui est hors ligne en fait
    /// une) ; `add_space` y pousse la suite a droite ; sans elle, deux
    /// `add_row` restent cote a cote, comme avant.
    #[test]
    fn lignes_empilees_de_la_barre() {
        let v = barre(|p| {
            p.add_stacked_row(|l| { l.add_text("Claude travaille"); });
            p.add_stacked_row(|l| {
                l.add_text("chemin");
                l.add_space();
                l.add_text("volume");
            });
        });
        assert_eq!(v.len(), 3, "{v:?}");
        let (claude, chemin, volume) = (v[0], v[1], v[2]);
        assert!(chemin.y >= claude.y + claude.height, "la deuxieme ligne sous la premiere : {v:?}");
        assert!((chemin.x - claude.x).abs() < 0.5, "alignees a gauche : {v:?}");
        assert!((volume.y - chemin.y).abs() < 0.5 && volume.x + volume.width > 580.0, "poussee a droite : {v:?}");

        // Une seule ligne (Claude absent) : une seule rangee.
        let une = barre(|p| { p.add_stacked_row(|l| { l.add_text("chemin"); l.add_space(); l.add_text("volume"); }); });
        assert_eq!(une.len(), 2);
        assert!((une[0].y - une[1].y).abs() < 0.5);

        // Hors ligne : une rangee a sa place (ici au-dessus).
        let mixte = barre(|p| {
            p.add_text("a");
            p.add_text("b");
            p.add_stacked_row(|l| { l.add_text("c"); });
        });
        assert!((mixte[0].y - mixte[1].y).abs() < 0.5 && mixte[1].x > mixte[0].x && mixte[2].y > mixte[0].y, "{mixte:?}");

        // Comme avant : deux add_row cote a cote.
        let avant = barre(|p| {
            p.add_row(|r| { r.add_text("a"); });
            p.add_row(|r| { r.add_text("b"); });
        });
        assert!((avant[0].y - avant[1].y).abs() < 0.5 && avant[1].x > avant[0].x, "{avant:?}");
    }
}
