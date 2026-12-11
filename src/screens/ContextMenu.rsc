//! Le menu du clic droit d'une fenetre decrite par ecrans
//! (`Window::add_context_menu`) : ses entrees, dont certaines cochees.
//!
//! ```ignore
//! window.add_context_menu(
//!     |d: &Doc| d.menu_objet,
//!     |m: &mut ContextMenu<Doc>, d: &Doc| {
//!         m.checked("Lisser", d.lisse, |d: &mut Doc| d.parametres = Some(Parametres::Lisser));
//!         m.separator();
//!         m.item("Supprimer", |d: &mut Doc| d.supprimer());
//!         m.disabled("Exporter");
//!     },
//!     |d: &mut Doc| d.menu_objet = false,
//! );
//! ```

use std::borrow::Cow;

use iced::widget::{Space, button, container, row};
use iced::{Border, Color, Element, Length, Point, Size};

use crate::colors::*;
import { Action, Actions, Msg, enregistrer } from "./Panel.rsc";
import { nommer_cible } from "./chrono.rsc";

/// Hauteur d'une entree : padding 7 + texte 13 + padding 7, plus l'espacement.
const HAUTEUR_ITEM: f32 = 31.0;
/// Hauteur d'un separateur : le trait et ses marges.
const HAUTEUR_SEPARATEUR: f32 = 9.0;
/// Cote de la case d'une entree cochable.
const COTE: f32 = 12.0;

/// Une ligne du menu.
pub(crate) enum Entree {
    /// `message` : `None` pour une entree grisee ; `coche` : `None` sans case.
    Item { label: Cow<'static, str>, message: Option<Msg>, coche: Option<bool> },
    Separateur,
}

/// Les entrees d'un menu contextuel, ajoutees dans l'ordre par la fonction
/// de remplissage de `Window::add_context_menu`. Cliquer une entree lance
/// son action (par `around_actions`), puis ferme le menu (`on_close`).
pub class ContextMenu<'a, D> {
    pub(crate) entrees: Vec<Entree>,
    pub(crate) actions: &'a Actions<D>,
    /// Le menu, dans la liste de la fenetre (`Msg::ContextItem`).
    pub(crate) menu: usize,

    pub(crate) fn new(actions: &'a Actions<D>, menu: usize) -> Self {
        ContextMenu { entrees: vec![], actions, menu }
    }

    fn ajouter(&mut self, label: impl Into<Cow<'static, str>>, coche: Option<bool>, action: impl Fn(&mut D) + 'static) -> &mut Self {
        let i = enregistrer(self.actions, Action::Simple(Box::new(action)));
        let label = label.into();
        nommer_cible(i, || format!("menu contextuel « {label} »"));
        self.entrees.push(Entree::Item { label, message: Some(Msg::ContextItem(self.menu, i)), coche });
        self
    }

    /// Une entree ; `action` modifie les donnees.
    pub fn item(&mut self, label: impl Into<Cow<'static, str>>, action: impl Fn(&mut D) + 'static) -> &mut Self {
        self.ajouter(label, None, action)
    }

    /// Une entree avec une case, cochee si `checked` (par exemple un
    /// traitement deja actif). Les entrees sans case s'alignent sur elle.
    pub fn checked(&mut self, label: impl Into<Cow<'static, str>>, checked: bool, action: impl Fn(&mut D) + 'static) -> &mut Self {
        self.ajouter(label, Some(checked), action)
    }

    /// Une entree grisee, sans action.
    pub fn disabled(&mut self, label: impl Into<Cow<'static, str>>) -> &mut Self {
        self.entrees.push(Entree::Item { label: label.into(), message: None, coche: None });
        self
    }

    /// Un trait entre deux groupes d'entrees.
    pub fn separator(&mut self) -> &mut Self {
        self.entrees.push(Entree::Separateur);
        self
    }

    /// Le calque du menu, pose en `position` dans une fenetre de `taille`.
    pub(crate) fn element(self, position: Point, taille: Size) -> Element<'a, Msg> {
        let cases = self.entrees.iter().any(|e| matches!(e, Entree::Item { coche: Some(_), .. }));
        let largeur = largeur(&self.entrees, cases);
        let mut hauteur = 0.0;
        let lignes: Vec<Element<'a, Msg>> = self
            .entrees
            .into_iter()
            .map(|e| match e {
                Entree::Separateur => {
                    hauteur += HAUTEUR_SEPARATEUR;
                    container(container(Space::new().width(0).height(0)).width(Length::Fill).height(1).style(|_| container::Style { background: Some(BORDER.into()), ..Default::default() }))
                        .padding([4, 8])
                        .into()
                }
                Entree::Item { label, message, coche } => {
                    hauteur += HAUTEUR_ITEM;
                    ligne(label, message, coche, cases)
                }
            })
            .collect();
        crate::context_menu::poser(position, taille, lignes, hauteur, largeur, Msg::ContextClose(self.menu), Some(Msg::Rien))
    }
}

/// La largeur de la boite : 250, ou plus pour loger une entree a raccourci
/// (libelle, tabulation, raccourci). Les autres ne l'elargissent pas.
fn largeur(entrees: &[Entree], cases: bool) -> f32 {
    let texte = entrees
        .iter()
        .filter_map(|e| match e {
            Entree::Item { label, .. } if label.contains('\t') => Some(crate::menu::largeur_texte(label)),
            _ => None,
        })
        .fold(0.0, f32::max);
    // Padding des entrees (16 de chaque cote), et la case et son espacement.
    let marges = 32.0 + if cases { COTE + 8.0 } else { 0.0 };
    crate::context_menu::largeur_boite(texte, marges)
}

/// Une entree : la case (si une entree du menu en a une), puis le libelle,
/// et son raccourci (apres une tabulation) aligne a droite.
fn ligne<'a>(label: Cow<'static, str>, message: Option<Msg>, coche: Option<bool>, cases: bool) -> Element<'a, Msg> {
    let actif = message.is_some();
    let couleur = if actif { Color::WHITE } else { TEXT_MUTED };
    let mut contenu = row![].spacing(8).align_y(iced::alignment::Vertical::Center);
    if cases {
        contenu = contenu.push(case(coche));
    }
    // Le libelle prend la place restante : le raccourci tombe au bord droit.
    contenu = contenu.push(container(crate::menu::texte_item::<Msg>(&label, actif)).width(Length::Fill));
    let mut b = button(contenu).width(Length::Fill).padding([7, 16]).style(move |_theme, statut| button::Style {
        background: Some(match statut {
            button::Status::Hovered if actif => MENU_BG_HOVER,
            _ => MENU_BG,
        }
        .into()),
        text_color: couleur,
        border: Border::default(),
        ..Default::default()
    });
    if let Some(m) = message {
        b = b.on_press(m);
    }
    b.into()
}

/// La case : vide, pleine (cochee), ou rien qu'une place reservee.
fn case<'a>(coche: Option<bool>) -> Element<'a, Msg> {
    let Some(coche) = coche else {
        return Space::new().width(COTE).height(COTE).into();
    };
    let marque: Element<'a, Msg> = if coche {
        container(Space::new().width(COTE - 6.0).height(COTE - 6.0))
            .style(|_| container::Style { background: Some(GREEN.into()), border: Border { radius: 1.5.into(), ..Default::default() }, ..Default::default() })
            .into()
    } else {
        Space::new().width(0).height(0).into()
    };
    container(marque)
        .width(COTE)
        .height(COTE)
        .center_x(COTE)
        .center_y(COTE)
        .style(|_| container::Style { border: Border { color: TEXT_SECONDARY, width: 1.0, radius: 2.0.into() }, ..Default::default() })
        .into()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn item(label: &'static str, coche: Option<bool>) -> Entree {
        Entree::Item { label: label.into(), message: None, coche }
    }

    /// Un raccourci apres une tabulation elargit la boite s'il le faut (la
    /// case comprise) ; sans tabulation, elle garde ses 250.
    #[test]
    fn un_raccourci_elargit_le_menu_contextuel_s_il_le_faut() {
        let l = crate::context_menu::LARGEUR;
        assert_eq!(largeur(&[item("Supprimer la selection et ses enfants", None), Entree::Separateur], false), l);
        assert_eq!(largeur(&[item("Supprimer\tSuppr", None)], false), l);
        let long = [item("Exporter la selection en STL\tCtrl+Maj+E", None)];
        let sans_case = largeur(&long, false);
        assert!(sans_case > l);
        assert!((largeur(&long, true) - sans_case - (COTE + 8.0)).abs() < 1e-3);
        let _ = ligne("Supprimer\tSuppr".into(), Some(Msg::Rien), Some(true), true);
    }
}
