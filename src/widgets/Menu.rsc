//! Barre de menu et deroulants, **generiques** : la barre est dans la mise en
//! page, le deroulant est un calque du `stack!` avec une zone cliquable qui
//! ferme le menu.
//!
//! # L'usage, en entier
//!
//! ```ignore
//! let menus = vec![
//!     Menu::new("Fichier", vec![
//!         MenuItem::new("Ouvrir...", MonMessage::Ouvrir),
//!         MenuItem::when("Enregistrer", projet_ouvert, MonMessage::Enregistrer),
//!     ]),
//!     Menu::new("Aide", vec![MenuItem::new("A propos", MonMessage::APropos)]),
//! ];
//!
//! // dans la mise en page
//! menu_bar(&menus, ouvert, MonMessage::BasculerMenu)
//! // et en calque du stack!
//! menu_dropdown(&menus, ouvert, MonMessage::FermerMenus)
//! ```
//!
//! # Deux choix qui rendent l'usage simple
//!
//! **Le menu ouvert est un `Option<usize>`**, pas une enumeration. Une
//! enumeration serait propre a une application, donc le widget ne serait
//! partageable par aucune autre — et l'appelant devrait ecrire un `match` de
//! plus. Un indice se lit dans la liste qu'il a lui-meme declaree.
//!
//! **Les decalages se calculent**, ils ne se declarent plus. Ils etaient des
//! constantes a la main (`4.0`, `88.0`, `164.0`) qu'il fallait recalculer a
//! chaque libelle ajoute — et se tromper y decale un deroulant sans que rien
//! ne le signale.

use std::borrow::Cow;
use std::path::{Path, PathBuf};

use iced::widget::container::Style;
use iced::widget::{Space, button, column, container, mouse_area, row, text, tooltip};
use iced::{Alignment, Border, Color, Element, Length, Padding};
use crate::colors::*;
use crate::separator::horizontal_separator;

import { Chevron, LARGEUR_CHEVRON } from "./Chevron.rsc";
import { Icone, MenuIcon } from "./Icone.rsc";
#[cfg(feature = "image")]
import { icone } from "./Icone.rsc";

/// Hauteur de la barre : padding 4 + bouton (5 + texte 14 + 5) + 4 + separateur.
const HAUTEUR_BARRE: f32 = 36.0;

const LARGEUR_DEROULANT: f32 = 230.0;

/// Le padding horizontal d'un bouton de barre, des deux cotes.
const PADDING_BOUTON: f32 = 15.0;

/// Largeur moyenne d'un caractere a la taille 14. Approximatif, et suffisant :
/// un deroulant qui s'ouvre a quelques pixels pres ne gene personne.
const LARGEUR_CARACTERE: f32 = 7.3;

/// Une ligne de deroulant.
pub class MenuItem<Message> {
    pub label: Cow<'static, str>,
    /// `None` : l'item est grise, sans action.
    pub message: Option<Message>,
    /// Sous-menu : s'ouvre a droite au survol.
    pub children: Vec<MenuItem<Message>>,
    /// Image devant le libelle (`MenuItem::icon`).
    pub icon: Option<PathBuf>,

    pub fn new(label: impl Into<Cow<'static, str>>, message: Message) -> Self {
        Self { label: label.into(), message: Some(message), children: vec![], icon: None }
    }

    /// Un sous-menu ; grise s'il est vide.
    pub fn submenu(label: impl Into<Cow<'static, str>>, children: Vec<MenuItem<Message>>) -> Self {
        Self { label: label.into(), message: None, children, icon: None }
    }

    /// Actif seulement si la condition tient. Remplace les fermetures
    /// `si_projet(...)` que chaque appelant reecrivait.
    pub fn when(label: impl Into<Cow<'static, str>>, condition: bool, message: Message) -> Self {
        Self { label: label.into(), message: condition.then_some(message), children: vec![], icon: None }
    }

    /// Une image devant le libelle, en carre de 16 pixels, estompee si
    /// l'entree est grisee. Des qu'une entree du menu en a une, les libelles
    /// de toutes s'alignent apres la colonne des icones. Option `image`.
    #[cfg(feature = "image")]
    pub fn icon(mut self, path: impl Into<PathBuf>) -> Self {
        self.icon = Some(path.into());
        self
    }

    /// Un trait fin entre deux groupes d'entrees, sans action.
    pub fn separator() -> Self {
        Self { label: Cow::Borrowed(SEPARATEUR), message: None, children: vec![], icon: None }
    }

    /// Vrai pour un separateur (`MenuItem::separator`).
    pub fn is_separator(&self) -> bool {
        self.label == SEPARATEUR && self.message.is_none() && self.children.is_empty()
    }
}

/// Le libelle qui marque un separateur : aucun texte d'application ne
/// commence par un caractere nul.
const SEPARATEUR: &str = "\u{0}separateur";

/// Hauteur d'un separateur : le trait de 1 et 4 de marge dessus et dessous.
pub(crate) const HAUTEUR_SEPARATEUR: f32 = 9.0;

/// Le trait d'un separateur, comme celui du menu contextuel des ecrans.
pub(crate) fn trait_separateur<'a, Message: 'a>() -> Element<'a, Message> {
    container(container(Space::new().width(0).height(0)).width(Length::Fill).height(1).style(|_| Style { background: Some(BORDER.into()), ..Default::default() }))
        .padding([4, 8])
        .width(Length::Fill)
        .into()
}

/// Ecart minimal entre un libelle et son raccourci.
const ECART_RACCOURCI: f32 = 24.0;

/// Le libelle et son raccourci, separes par une tabulation (convention de
/// Windows) : `"Nouveau\tCtrl+N"` donne `("Nouveau", Some("Ctrl+N"))`.
pub(crate) fn libelle_et_raccourci(label: &str) -> (&str, Option<&str>) {
    match label.split_once('\t') {
        Some((gauche, droite)) => (gauche, Some(droite)),
        None => (label, None),
    }
}

/// Largeur du texte d'une entree, sans son padding : le libelle, et s'il y en
/// a un, l'ecart et le raccourci.
pub(crate) fn largeur_texte(label: &str) -> f32 {
    let n = |s: &str| s.chars().count() as f32 * LARGEUR_CARACTERE;
    match libelle_et_raccourci(label) {
        (gauche, Some(droite)) => n(gauche) + ECART_RACCOURCI + n(droite),
        (gauche, None) => n(gauche),
    }
}

/// Le texte d'une entree : le libelle a gauche, le raccourci (s'il y en a un)
/// aligne a droite, en gris. Sans tabulation, le texte seul, comme avant.
pub(crate) fn texte_item<'a, Message: 'a>(label: &str, actif: bool) -> Element<'a, Message> {
    match libelle_et_raccourci(label) {
        (gauche, Some(droite)) => row![
            text(gauche.to_string()).size(13).width(Length::Fill),
            text(droite.to_string()).size(13).color(if actif { TEXT_SECONDARY } else { TEXT_MUTED }),
        ]
        .spacing(ECART_RACCOURCI)
        .into(),
        (gauche, None) => text(gauche.to_string()).size(13).into(),
    }
}

/// Cote de l'icone d'une entree : une ligne de texte, l'entree garde sa hauteur.
pub(crate) const COTE_ICONE: f32 = 16.0;

/// Ecart entre l'icone et le libelle.
pub(crate) const ECART_ICONE: f32 = 8.0;

/// Vrai si une entree a une icone : la colonne est alors reservee pour toutes.
pub(super) fn colonne_icones<Message>(items: &[MenuItem<Message>]) -> bool {
    items.iter().any(|i| i.icon.is_some())
}

/// L'icone d'une entree en carre de `cote`, a 35 % si elle est grisee (comme
/// un bouton a image) ; sans icone, sa place vide.
pub(crate) fn icone_item<'a, Message: 'a>(chemin: Option<&Path>, cote: f32, actif: bool) -> Element<'a, Message> {
    #[cfg(feature = "image")]
    if let Some(c) = chemin {
        return icone(c.to_path_buf(), cote as u32, if actif { 1.0 } else { 0.35 });
    }
    let _ = (chemin, actif);
    Space::new().width(cote).height(cote).into()
}

/// Largeur du texte d'une entree et de sa fleche, si elle ouvre un sous-menu.
fn largeur_entree<Message>(item: &MenuItem<Message>) -> f32 {
    let fleche = if item.children.is_empty() { 0.0 } else { ECART_RACCOURCI + LARGEUR_CHEVRON };
    largeur_texte(&item.label) + fleche
}

/// Le bouton d'un item, pour un deroulant comme pour un menu contextuel.
///
/// Partage entre les deux parce qu'ils rendaient le **meme** bouton a un
/// padding pres, et qu'une divergence de style entre le menu et le clic droit
/// se serait vue sans qu'on sache pourquoi. `icones` : voir `colonne_icones`.
pub(super) fn item_button<'a, Message: Clone + 'a>(
    item: &MenuItem<Message>,
    icones: bool,
    padding: [u16; 2],
) -> Element<'a, Message> {
    bouton_entree(item, item.message.clone(), icones, padding)
}

/// `item_button` avec un autre `message` que celui de l'entree (un sous-menu
/// s'ouvre). Une entree a sous-menu porte un chevron contre le bord droit.
fn bouton_entree<'a, Message: Clone + 'a>(
    item: &MenuItem<Message>,
    message: Option<Message>,
    icones: bool,
    padding: [u16; 2],
) -> Element<'a, Message> {
    let actif = message.is_some();
    let mut contenu = texte_item(&item.label, actif);
    if !item.children.is_empty() {
        contenu = row![container(contenu).width(Length::Fill), Chevron::new()].spacing(ECART_RACCOURCI).align_y(Alignment::Center).into();
    }
    if icones {
        let icone = icone_item(item.icon.as_deref(), COTE_ICONE, actif);
        contenu = row![icone, container(contenu).width(Length::Fill)].spacing(ECART_ICONE).align_y(Alignment::Center).into();
    }
    let mut b = button(contenu)
        .width(Length::Fill)
        .padding(padding)
        .style(move |_theme, statut| {
            let fond = match statut {
                button::Status::Hovered if actif => MENU_BG_HOVER,
                _ => MENU_BG,
            };
            button::Style {
                background: Some(fond.into()),
                text_color: if actif { Color::WHITE } else { TEXT_MUTED },
                border: Border::default(),
                ..Default::default()
            }
        });
    if let Some(message) = message {
        b = b.on_press(message);
    }
    b.into()
}

/// Un menu de la barre, et ce qu'il deroule.
pub class Menu<Message> {
    pub label: Cow<'static, str>,
    pub items: Vec<MenuItem<Message>>,

    pub fn new(label: impl Into<Cow<'static, str>>, items: Vec<MenuItem<Message>>) -> Self {
        Self { label: label.into(), items }
    }

    fn largeur(&self) -> f32 {
        2.0 * PADDING_BOUTON + self.label.chars().count() as f32 * LARGEUR_CARACTERE
    }
}

/// Un bouton-icone de la barre, apres le dernier menu (lecteur : arret,
/// lecture, pause).
pub class BarButton<Message> {
    pub icon: MenuIcon,
    /// `None` : le bouton est grise, sans action.
    pub message: Option<Message>,
    /// Surligne (lecture en cours, par exemple).
    pub active: bool,
    /// Infobulle, sous le bouton.
    pub tooltip: Option<Cow<'static, str>>,

    pub fn new(icon: MenuIcon, message: Message) -> Self {
        Self { icon, message: Some(message), active: false, tooltip: None }
    }

    /// Actif seulement si la condition tient, grise sinon.
    pub fn when(icon: MenuIcon, condition: bool, message: Message) -> Self {
        Self { icon, message: condition.then_some(message), active: false, tooltip: None }
    }

    /// Surligne quand `active` est vrai.
    pub fn active(mut self, active: bool) -> Self {
        self.active = active;
        self
    }

    /// Une infobulle.
    pub fn tooltip(mut self, texte: impl Into<Cow<'static, str>>) -> Self {
        self.tooltip = Some(texte.into());
        self
    }
}

/// Le disque de `MenuIcon::Record` pendant l'enregistrement (`BarButton::active`) : rouge vif.
const ROUGE_ENREGISTREMENT: Color = Color::from_rgb(1.0, 0.12, 0.12);

/// Le bouton d'un `BarButton` : meme hauteur que les titres de menus.
fn icon_button<'a, Message: Clone + 'a>(b: &BarButton<Message>) -> Element<'a, Message> {
    let (actif, allume, icone) = (b.message.is_some(), b.active, b.icon);
    let mut bouton = button(Icone::new(b.icon)).padding([5, 6]).style(move |_theme, statut| {
        let fond = match statut {
            _ if allume => MENU_BG_OPEN,
            button::Status::Hovered if actif => MENU_BG_HOVER,
            _ => Color::TRANSPARENT,
        };
        // Actif l'emporte sur grise : la lecture en cours reste visible meme
        // si relancer la lecture n'a pas de sens.
        let encre = match (actif, allume) {
            (_, true) => GREEN,
            (false, false) => TEXT_MUTED,
            (true, false) => Color::WHITE,
        };
        // Enregistrer : un disque rouge, rouge vif pendant l'enregistrement.
        let encre = match (icone, actif, allume) {
            (MenuIcon::Record, _, true) => ROUGE_ENREGISTREMENT,
            (MenuIcon::Record, true, false) => RED,
            _ => encre,
        };
        button::Style { background: Some(fond.into()), text_color: encre, border: Border { radius: 3.0.into(), ..Default::default() }, ..Default::default() }
    });
    if let Some(m) = b.message.clone() {
        bouton = bouton.on_press(m);
    }
    match &b.tooltip {
        Some(t) => {
            let bulle = container(text(t.to_string()).size(12))
                .padding(6)
                .style(|_| Style { background: Some(POPUP_BG.into()), border: Border { color: BORDER, width: 1.0, radius: 4.0.into() }, ..Default::default() });
            tooltip(bouton, bulle, tooltip::Position::Bottom).into()
        }
        None => bouton.into(),
    }
}

/// Le decalage horizontal du deroulant du menu `i`.
fn decalage<Message>(menus: &[Menu<Message>], i: usize) -> f32 {
    // 4 : le padding de la barre. 2 : l'espacement entre boutons.
    4.0 + menus[..i].iter().map(|m| m.largeur() + 2.0).sum::<f32>()
}

fn bar_button<'a, Message: Clone + 'a>(
    label: String,
    est_ouvert: bool,
    message: Message,
) -> Element<'a, Message> {
    button(text(label).size(14))
        .padding([5, PADDING_BOUTON as u16])
        .style(move |_theme, statut| {
            let fond = if est_ouvert {
                MENU_BG_OPEN
            } else {
                match statut {
                    button::Status::Hovered => MENU_BG_HOVER,
                    _ => Color::TRANSPARENT,
                }
            };
            button::Style {
                background: Some(fond.into()),
                text_color: Color::WHITE,
                border: Border::default(),
                ..Default::default()
            }
        })
        .on_press(message)
        .into()
}

/// La barre, a poser dans la mise en page.
///
/// `basculer` recoit l'indice du menu clique ; a l'appelant de refermer si
/// c'est celui qui etait deja ouvert.
pub fn menu_bar<'a, Message: Clone + 'a>(
    menus: &[Menu<Message>],
    ouvert: Option<usize>,
    basculer: impl Fn(usize) -> Message,
) -> Element<'a, Message> {
    menu_bar_with_buttons(menus, &[], ouvert, basculer)
}

/// Comme `menu_bar`, suivie de boutons-icones apres le dernier menu. Les
/// deroulants ne bougent pas : les boutons viennent apres les menus.
pub fn menu_bar_with_buttons<'a, Message: Clone + 'a>(
    menus: &[Menu<Message>],
    buttons: &[BarButton<Message>],
    ouvert: Option<usize>,
    basculer: impl Fn(usize) -> Message,
) -> Element<'a, Message> {
    let mut barre = row(menus
        .iter()
        .enumerate()
        .map(|(i, m)| bar_button(m.label.to_string(), ouvert == Some(i), basculer(i))))
    .spacing(2)
    .padding(4);
    if !buttons.is_empty() {
        barre = barre.push(Space::new().width(8));
        for b in buttons {
            barre = barre.push(icon_button(b));
        }
    }

    column![
        container(barre).width(Length::Fill).style(|_| Style {
            background: Some(MENU_BG.into()),
            ..Default::default()
        }),
        horizontal_separator(),
    ]
    .into()
}

/// Le calque deroulant, a empiler par-dessus l'application.
///
/// Rend un espace vide quand rien n'est ouvert : l'appelant l'empile
/// inconditionnellement et n'a aucun `if` a ecrire.
pub fn menu_dropdown<'a, Message: Clone + 'a>(
    menus: &[Menu<Message>],
    ouvert: Option<usize>,
    fermer: Message,
) -> Element<'a, Message> {
    let f = fermer.clone();
    menu_dropdown_sub(menus, ouvert, None, fermer, move |_| f.clone())
}

/// Hauteur d'une ligne de deroulant (padding 8 + texte 13).
const HAUTEUR_ITEM: f32 = 32.0;

/// Une colonne de boutons sur fond de menu, bordee de noir.
fn boite_menu<'a, Message: 'a>(boutons: Vec<Element<'a, Message>>, largeur: f32) -> Element<'a, Message> {
    let contenu = container(column(boutons)).width(Length::Fill).style(|_| Style {
        background: Some(MENU_BG.into()),
        ..Default::default()
    });
    // Bordure noire a gauche, en bas, a droite : un padding sur fond noir.
    container(contenu)
        .width(largeur)
        .padding(Padding { top: 0.0, left: 1.0, right: 1.0, bottom: 1.0 })
        .style(|_| Style {
            background: Some(Color::BLACK.into()),
            ..Default::default()
        })
        .into()
}

/// La hauteur d'une ligne de deroulant : entree ou separateur.
fn hauteur_entree<Message>(item: &MenuItem<Message>) -> f32 {
    if item.is_separator() { HAUTEUR_SEPARATEUR } else { HAUTEUR_ITEM }
}

/// Padding horizontal (20 de chaque cote) et bordure (1 de chaque cote) d'une
/// entree de deroulant.
const MARGES_ITEM: f32 = 42.0;

/// `MARGES_ITEM`, et la colonne des icones s'il y en a une.
fn marges_item(icones: bool) -> f32 {
    MARGES_ITEM + if icones { COTE_ICONE + ECART_ICONE } else { 0.0 }
}

/// Largeur du deroulant d'un menu : 230, ou plus pour loger une entree a
/// raccourci ou a sous-menu, et toutes dans un menu a icones. Sinon, les
/// autres ne l'elargissent pas (comme avant).
fn largeur_deroulant<Message>(items: &[MenuItem<Message>]) -> f32 {
    let icones = colonne_icones(items);
    items
        .iter()
        .filter(|c| (icones || c.label.contains('\t') || !c.children.is_empty()) && !c.is_separator())
        .map(|c| largeur_entree(c) + marges_item(icones))
        .fold(LARGEUR_DEROULANT, f32::max)
}

/// Largeur d'un sous-menu : 230, ou plus pour loger la plus longue entree.
fn largeur_sous_menu<Message>(items: &[MenuItem<Message>]) -> f32 {
    let marges = marges_item(colonne_icones(items));
    items.iter().filter(|c| !c.is_separator()).map(|c| largeur_entree(c) + marges).fold(LARGEUR_DEROULANT, f32::max)
}

/// Comme `menu_dropdown`, avec des sous-menus : survoler l'entree `k`, quelle
/// qu'elle soit, envoie `ouvrir_sous(k)` ; `sous` est la derniere entree
/// survolee, et seul le sous-menu d'une entree qui en a un s'affiche (passer
/// sur une autre entree ferme donc le sous-menu ouvert, comme sous Windows).
pub fn menu_dropdown_sub<'a, Message: Clone + 'a>(
    menus: &[Menu<Message>],
    ouvert: Option<usize>,
    sous: Option<usize>,
    fermer: Message,
    ouvrir_sous: impl Fn(usize) -> Message,
) -> Element<'a, Message> {
    let Some(i) = ouvert.filter(|i| *i < menus.len()) else {
        return Space::new().width(0).height(0).into();
    };

    let icones = colonne_icones(&menus[i].items);
    let boutons: Vec<Element<'a, Message>> = menus[i]
        .items
        .iter()
        .enumerate()
        .map(|(k, item)| {
            if item.is_separator() {
                // Inerte ; son survol ferme le sous-menu ouvert, comme une entree.
                return mouse_area(trait_separateur()).on_enter(ouvrir_sous(k)).into();
            }
            if item.children.is_empty() {
                // Son survol ferme le sous-menu ouvert : `ouvrir_sous(k)` pour
                // une entree sans sous-menu n'en montre aucun.
                return mouse_area(item_button(item, icones, [8, 20])).on_enter(ouvrir_sous(k)).into();
            }
            // Entree a sous-menu : active si une de ses entrees l'est, ouverte au survol.
            let actif = item.children.iter().any(|c| c.message.is_some());
            let tete = bouton_entree(item, actif.then(|| ouvrir_sous(k)), icones, [8, 20]);
            mouse_area(tete).on_enter(ouvrir_sous(k)).into()
        })
        .collect();
    let mut groupes = row![boite_menu(boutons, largeur_deroulant(&menus[i].items))];
    if let Some(k) = sous.filter(|k| menus[i].items.get(*k).is_some_and(|it| !it.children.is_empty())) {
        let enfants = &menus[i].items[k].children;
        let (largeur, icones) = (largeur_sous_menu(enfants), colonne_icones(enfants));
        let boutons = enfants.iter().map(|c| if c.is_separator() { trait_separateur() } else { item_button(c, icones, [8, 20]) }).collect();
        // Colle au deroulant, en face de son entree (les separateurs au-dessus
        // sont moins hauts) : le passage de la souris ne rencontre aucune zone de fermeture.
        let haut: f32 = menus[i].items[..k].iter().map(hauteur_entree).sum();
        groupes = groupes.push(column![Space::new().height(haut), boite_menu(boutons, largeur)]);
    }
    let boite: Element<'a, Message> = groupes.into();

    let positionne = container(boite)
        .width(Length::Fill)
        .align_x(Alignment::Start)
        .padding(Padding {
            top: 0.0,
            left: decalage(menus, i),
            right: 0.0,
            bottom: 0.0,
        });

    // Cliquer n'importe ou sous la barre ferme le menu.
    let zone =
        mouse_area(container(positionne).width(Length::Fill).height(Length::Fill)).on_press(fermer);

    column![Space::new().height(HAUTEUR_BARRE), zone].into()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[derive(Debug, Clone, PartialEq)]
    struct Essai(usize);

    fn menus() -> Vec<Menu<Essai>> {
        vec![
            Menu::new("Fichier", vec![MenuItem::new("Ouvrir", Essai(0))]),
            Menu::new("Projet", vec![MenuItem::when("Purger", false, Essai(1))]),
            Menu::new("SimPlants", vec![]),
            Menu::new("Aide", vec![]),
        ]
    }

    /// Les decalages se CALCULENT depuis les libelles. Avant, c'etaient des
    /// constantes a la main qu'il fallait reprendre a chaque ajout : inserer
    /// « SimPlants » demandait de recalculer celle d'« Aide », et se tromper
    /// aurait ouvert un deroulant sous le mauvais bouton.
    #[test]
    fn les_decalages_suivent_les_libelles_sans_etre_ecrits() {
        let m = menus();
        assert_eq!(decalage(&m, 0), 4.0, "le premier colle au bord");
        // Chaque decalage est celui du precedent plus sa largeur.
        for i in 1..m.len() {
            let attendu = decalage(&m, i - 1) + m[i - 1].largeur() + 2.0;
            assert!((decalage(&m, i) - attendu).abs() < 1e-6, "menu {i}");
        }
        // Et ils croissent strictement : deux deroulants ne se superposent pas.
        assert!(decalage(&m, 1) < decalage(&m, 2) && decalage(&m, 2) < decalage(&m, 3));
    }

    /// Un indice hors liste ne doit pas paniquer : l'etat de l'application
    /// peut survivre a un menu retire.
    #[test]
    fn un_indice_hors_liste_ne_deroule_rien_et_ne_panique_pas() {
        let m = menus();
        // On ne peut pas inspecter un `Element` ; ce qu'on verifie est qu'il
        // se construit, la ou une indexation nue aurait panique.
        let _ = menu_dropdown(&m, Some(99), Essai(1));
        let _ = menu_dropdown(&m, None, Essai(1));
    }

    /// Un raccourci apres une tabulation : la colonne de droite. Le deroulant
    /// s'elargit pour loger les deux colonnes et l'ecart ; sans tabulation,
    /// rien ne change (230 pour le menu).
    #[test]
    fn un_raccourci_apres_une_tabulation_va_a_droite() {
        assert_eq!(libelle_et_raccourci("Nouveau\tCtrl+N"), ("Nouveau", Some("Ctrl+N")));
        assert_eq!(libelle_et_raccourci("Nouveau"), ("Nouveau", None));
        let sans = vec![MenuItem::new("Enregistrer sous un autre nom de fichier", Essai(0))];
        assert_eq!(largeur_deroulant(&sans), LARGEUR_DEROULANT, "sans tabulation, la largeur d'avant");
        let court = vec![MenuItem::new("Nouveau\tCtrl+N", Essai(0))];
        assert_eq!(largeur_deroulant(&court), LARGEUR_DEROULANT, "deux colonnes courtes tiennent dans 230");
        let long = vec![MenuItem::new("Exporter la selection en STL\tCtrl+Maj+E", Essai(0))];
        let attendu = 28.0 * LARGEUR_CARACTERE + ECART_RACCOURCI + 10.0 * LARGEUR_CARACTERE + MARGES_ITEM;
        assert!((largeur_deroulant(&long) - attendu).abs() < 1e-3 && attendu > LARGEUR_DEROULANT);
        assert!((largeur_sous_menu(&long) - attendu).abs() < 1e-3);
        // Le rendu se construit, grise ou non.
        let _ = item_button(&MenuItem::when("Nouveau\tCtrl+N", false, Essai(0)), false, [8, 20]);
        let m = vec![Menu::new("Fichier", long)];
        let _ = menu_dropdown(&m, Some(0), Essai(1));
    }

    /// Une entree a sous-menu porte un chevron contre le bord droit, sur la
    /// colonne des raccourcis, centre en hauteur, gris si elle est grisee ;
    /// une entree sans enfant n'en a pas. Lu dans le menu rendu.
    #[cfg(feature = "testing")]
    #[test]
    fn la_fleche_d_un_sous_menu_est_a_droite() {
        let m = vec![Menu::new("Fichier", vec![
            MenuItem::new("Enregistrer\tCtrl+S", Essai(0)),
            MenuItem::submenu("Importer", vec![MenuItem::new("STL", Essai(1))]),
            MenuItem::submenu("Exporter", vec![MenuItem::when("STL", false, Essai(2))]),
            MenuItem::new("Quitter", Essai(3)),
        ])];
        let mut vue = menu_dropdown(&m, Some(0), Essai(9));
        let image = crate::testing::capture::rendre(&mut vue, 300, 200);
        if let Some(d) = std::env::var_os("RUSTUI_CAPTURE") {
            image.save_png(std::path::Path::new(&d).join("menu_fleches.png")).unwrap();
        }
        // Une entree : padding 8, une ligne de 13 (interligne 1,3), padding 8.
        let h = 16.0 + 13.0 * 1.3;
        // Le bord droit du contenu : decalage 4, largeur 230, bordure 1, padding 20.
        let droite = 4.0 + LARGEUR_DEROULANT - 1.0 - 20.0;
        let lum = |x: u32, y: u32| {
            let p = image.pixel(x, y).unwrap();
            p.red() as i32 + p.green() as i32 + p.blue() as i32
        };
        // Le rectangle dessine dans les 12 derniers pixels de l'entree `k`, et son point le plus clair.
        let fleche = |k: usize| {
            let haut = HAUTEUR_BARRE + k as f32 * h;
            let fond = lum(droite as u32 + 8, (haut + h / 2.0) as u32);
            let (mut x, mut y, mut clair) = ((u32::MAX, 0), (u32::MAX, 0), 0);
            for j in (haut + 2.0) as u32..(haut + h - 2.0) as u32 {
                for i in droite as u32 - 12..droite as u32 + 8 {
                    if lum(i, j) > fond + 60 {
                        (x, y) = ((x.0.min(i), x.1.max(i + 1)), (y.0.min(j), y.1.max(j + 1)));
                        clair = clair.max(lum(i, j));
                    }
                }
            }
            (x, y, clair, haut + h / 2.0)
        };
        let (active, grisee) = (fleche(1), fleche(2));
        for (x, y, _, milieu) in [active, grisee] {
            assert!((x.1 as f32 - droite).abs() <= 1.0, "contre le bord droit {droite} : {x:?}");
            assert!((7..=9).contains(&(x.1 - x.0)) && (12..=14).contains(&(y.1 - y.0)), "8 x 13 : {x:?} {y:?}");
            assert!(((y.0 + y.1) as f32 / 2.0 - milieu).abs() <= 1.0, "centre en hauteur {milieu} : {y:?}");
        }
        assert!(active.2 > 700 && grisee.2 < active.2 - 150, "blanche {} puis grise {}", active.2, grisee.2);
        let raccourci = fleche(0);
        assert!((raccourci.0.1 as f32 - droite).abs() <= 2.0, "la colonne des raccourcis : {:?}", raccourci.0);
        assert_eq!(fleche(3).2, 0, "pas de fleche sans sous-menu");
    }

    /// Des qu'une entree a une icone, la colonne est reservee pour toutes :
    /// icones centrees en hauteur, estompees si l'entree est grisee, libelles
    /// alignes ; un sous-menu sans icone garde son aspect. Lu dans le rendu.
    #[cfg(all(feature = "testing", feature = "image"))]
    #[test]
    fn la_colonne_des_icones() {
        // Un carre rouge plein, ecrit pour le test.
        let chemin = std::env::temp_dir().join(format!("rustui_icone_{}.png", std::process::id()));
        let mut rouge = tiny_skia::Pixmap::new(32, 32).unwrap();
        rouge.fill(tiny_skia::Color::from_rgba8(255, 0, 0, 255));
        rouge.save_png(&chemin).unwrap();
        let menu = |icones: bool| {
            let mettre = |i: MenuItem<Essai>| if icones { i.icon(&chemin) } else { i };
            vec![Menu::new("Fichier", vec![
                mettre(MenuItem::new("Lire\tCtrl+O", Essai(0))),
                MenuItem::new("Lire", Essai(1)),
                mettre(MenuItem::when("Lire", false, Essai(2))),
                mettre(MenuItem::submenu("Lire", vec![MenuItem::new("Lire", Essai(3)), MenuItem::new("Lire", Essai(4)).icon(&chemin)])),
            ])]
        };
        let dessiner = |icones: bool, nom: &str| {
            let m = menu(icones);
            let mut vue = menu_dropdown_sub(&m, Some(0), Some(3), Essai(9), Essai);
            let image = crate::testing::capture::rendre(&mut vue, 500, 220);
            if let Some(d) = std::env::var_os("RUSTUI_CAPTURE") {
                image.save_png(std::path::Path::new(&d).join(nom)).unwrap();
            }
            image
        };
        let (avec, sans) = (dessiner(true, "menu_icones.png"), dessiner(false, "menu_sans_icones.png"));
        std::fs::remove_file(&chemin).ok();
        let h = 16.0 + 13.0 * 1.3;
        let rvb = |image: &tiny_skia::Pixmap, x: u32, y: u32| {
            let p = image.pixel(x, y).unwrap();
            [p.red() as i32, p.green() as i32, p.blue() as i32]
        };
        // Colonne : decalage 4, bordure 1, padding 20.
        let gauche = 25;
        let lignes = |k: usize| (HAUTEUR_BARRE + k as f32 * h + 2.0) as u32..(HAUTEUR_BARRE + (k + 1) as f32 * h - 2.0) as u32;
        let rougeur = |k: usize| {
            let ys: Vec<u32> = lignes(k).filter(|&y| { let c = rvb(&avec, gauche + 8, y); c[0] - c[1] > 40 }).collect();
            let milieu = HAUTEUR_BARRE + (k as f32 + 0.5) * h;
            ys.first().map(|a| (ys.len(), (*a + ys[ys.len() - 1] + 1) as f32 / 2.0 - milieu, rvb(&avec, gauche + 8, milieu as u32)[0]))
        };
        for k in [0, 2, 3] {
            let (n, ecart, _) = rougeur(k).unwrap();
            assert!((15..=17).contains(&n) && ecart.abs() <= 1.0, "entree {k} : 16 px, centree ({n}, {ecart})");
        }
        assert!(rougeur(1).is_none(), "sans icone, la place reste vide");
        let (vive, grisee) = (rougeur(0).unwrap().2, rougeur(2).unwrap().2);
        assert!(vive > 240 && grisee < 150, "estompee : {vive} puis {grisee}");
        // Le premier point clair d'un libelle, apres la colonne.
        let debut = |image: &tiny_skia::Pixmap, k: usize, x0: u32| (x0..x0 + 150).find(|&x| lignes(k).any(|y| rvb(image, x, y)[1] > 90)).unwrap();
        for k in 0..4 {
            assert_eq!(debut(&avec, k, gauche + 17), debut(&sans, 0, gauche) + 24, "libelle {k} aligne");
        }
        // Le sous-menu du menu sans icones a la sienne : les colonnes sont independantes.
        assert_eq!(debut(&sans, 1, gauche), debut(&sans, 0, gauche));
        let sous = 4 + LARGEUR_DEROULANT as u32 + 21;
        assert_eq!(debut(&sans, 3, sous) - sous, debut(&sans, 0, gauche) - gauche + 24);
    }

    /// Un menu a icones loge toutes ses entrees, colonne comprise.
    #[cfg(feature = "image")]
    #[test]
    fn la_colonne_des_icones_compte_dans_la_largeur() {
        let items = vec![MenuItem::new("Enregistrer sous un autre nom de fichier", Essai(0)), MenuItem::new("Lire", Essai(1)).icon("lire.png")];
        let attendu = 40.0 * LARGEUR_CARACTERE + MARGES_ITEM + 24.0;
        assert!((largeur_deroulant(&items) - attendu).abs() < 1e-3 && (largeur_sous_menu(&items) - attendu).abs() < 1e-3);
    }

    /// Un long libelle a sous-menu elargit le deroulant : la fleche ne le recouvre pas.
    #[test]
    fn la_fleche_compte_dans_la_largeur() {
        let long = vec![MenuItem::submenu("Exporter la selection en maillage", vec![MenuItem::new("STL", Essai(0))])];
        let attendu = 33.0 * LARGEUR_CARACTERE + ECART_RACCOURCI + LARGEUR_CHEVRON + MARGES_ITEM;
        assert!(attendu > LARGEUR_DEROULANT);
        assert!((largeur_deroulant(&long) - attendu).abs() < 1e-3);
        assert!((largeur_sous_menu(&long) - attendu).abs() < 1e-3);
    }

    /// `MenuItem::when` remplace les fermetures que chaque appelant reecrivait.
    #[test]
    fn un_item_conditionnel_est_inerte_quand_la_condition_tombe() {
        assert!(MenuItem::when("Purger", false, Essai(0)).message.is_none());
        assert_eq!(MenuItem::when("Purger", true, Essai(0)).message, Some(Essai(0)));
    }

    /// `MenuIcon::Record` : un disque plein de la taille de Play ; gris s'il
    /// est grise, rouge s'il est actif, rouge vif pendant l'enregistrement
    /// (`active`). Lu au centre de chaque bouton de la barre rendue.
    #[cfg(feature = "testing")]
    #[test]
    fn le_bouton_d_enregistrement_est_un_disque_rouge() {
        let menus = vec![Menu::new("Fichier", vec![])];
        let boutons = vec![
            BarButton::new(MenuIcon::Play, Essai(0)),
            BarButton::when(MenuIcon::Record, false, Essai(1)),
            BarButton::new(MenuIcon::Record, Essai(2)),
            BarButton::new(MenuIcon::Record, Essai(3)).active(true),
        ];
        let mut barre = menu_bar_with_buttons(&menus, &boutons, None, Essai);
        let racine = crate::testing::capture::layout_of(&mut barre, 400, 60);
        let cases: Vec<iced::Rectangle> = racine.children()[0].children()[0].children().iter().map(|n| n.bounds()).collect();
        // Fichier, l'espace, quatre boutons, tous de la meme taille.
        assert_eq!(cases.len(), 6, "{cases:?}");
        for c in &cases[3..] {
            assert!((c.width - cases[2].width).abs() < 0.01 && (c.height - cases[2].height).abs() < 0.01, "{c:?} contre Play {:?}", cases[2]);
        }
        let image = crate::testing::capture::rendre(&mut barre, 400, 60);
        if let Some(d) = std::env::var_os("RUSTUI_CAPTURE") {
            image.save_png(std::path::Path::new(&d).join("barre_enregistrement.png")).unwrap();
        }
        let centre = |k: usize| {
            let c = cases[k];
            let p = image.pixel((c.x + c.width / 2.0) as u32, (c.y + c.height / 2.0) as u32).unwrap();
            [p.red() as i32, p.green() as i32, p.blue() as i32]
        };
        // Le disque couvre aussi un point a 4 px du centre, dans toutes les directions.
        let autour = |k: usize| {
            let c = cases[k];
            let (x, y) = (c.x + c.width / 2.0, c.y + c.height / 2.0);
            [(4.0, 0.0), (-4.0, 0.0), (0.0, 4.0), (0.0, -4.0)].map(|(dx, dy)| {
                let p = image.pixel((x + dx) as u32, (y + dy) as u32).unwrap();
                [p.red() as i32, p.green() as i32, p.blue() as i32]
            })
        };
        let [grise, rouge, vif] = [centre(3), centre(4), centre(5)];
        assert!((grise[0] - grise[1]).abs() < 12 && (grise[1] - grise[2]).abs() < 12, "grise : gris {grise:?}");
        assert!(rouge[0] > 200 && rouge[1] < 120 && rouge[2] < 120, "actif : rouge {rouge:?}");
        assert!(vif[0] > 200 && vif[1] < rouge[1] && vif[2] < rouge[2], "enregistrement : plus vif {vif:?} que {rouge:?}");
        for p in autour(4) {
            assert_eq!(p, rouge, "un disque plein");
        }
    }
}
