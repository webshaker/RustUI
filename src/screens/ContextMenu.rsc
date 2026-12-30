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
use std::path::{Path, PathBuf};

use iced::widget::{Space, button, container, row};
use iced::{Border, Color, Element, Length, Point, Size};

use crate::colors::*;
use crate::menu::{COTE_ICONE, icone_item};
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
    /// `icone` : une image dans la meme colonne que la case.
    Item { label: Cow<'static, str>, message: Option<Msg>, coche: Option<bool>, icone: Option<PathBuf> },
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
        self.entrees.push(Entree::Item { label, message: Some(Msg::ContextItem(self.menu, i)), coche, icone: None });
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
        self.entrees.push(Entree::Item { label: label.into(), message: None, coche: None, icone: None });
        self
    }

    /// Une image devant la derniere entree ajoutee, dans la colonne des cases,
    /// en carre de 16 pixels, estompee si l'entree est grisee. Sur une entree
    /// a case, l'image prend la place de la case et un cadre dit si elle est
    /// cochee (vert) ou non (gris). Option `image`.
    #[cfg(feature = "image")]
    pub fn icon(&mut self, path: impl Into<PathBuf>) -> &mut Self {
        if let Some(Entree::Item { icone, .. }) = self.entrees.last_mut() {
            *icone = Some(path.into());
        }
        self
    }

    /// Un trait entre deux groupes d'entrees.
    pub fn separator(&mut self) -> &mut Self {
        self.entrees.push(Entree::Separateur);
        self
    }

    /// Le calque du menu, pose en `position` dans une fenetre de `taille`.
    pub(crate) fn element(self, position: Point, taille: Size) -> Element<'a, Msg> {
        let colonne = colonne(&self.entrees);
        let largeur = largeur(&self.entrees, colonne);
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
                Entree::Item { label, message, coche, icone } => {
                    hauteur += HAUTEUR_ITEM;
                    ligne(label, message, coche, icone, colonne)
                }
            })
            .collect();
        crate::context_menu::poser(position, taille, lignes, hauteur, largeur, Msg::ContextClose(self.menu), Some(Msg::Rien))
    }
}

/// La largeur de la colonne de gauche, partagee par les cases et les icones :
/// 0 sans l'une ni l'autre, une case, ou une icone des qu'il y en a une.
fn colonne(entrees: &[Entree]) -> f32 {
    entrees.iter().fold(0.0, |l: f32, e| match e {
        Entree::Item { icone: Some(_), .. } => COTE_ICONE,
        Entree::Item { coche: Some(_), .. } => l.max(COTE),
        _ => l,
    })
}

/// La largeur de la boite : 250, ou plus pour loger une entree a raccourci
/// (libelle, tabulation, raccourci). Les autres ne l'elargissent pas, sauf
/// dans un menu a icones.
fn largeur(entrees: &[Entree], colonne: f32) -> f32 {
    let texte = entrees
        .iter()
        .filter_map(|e| match e {
            Entree::Item { label, .. } if colonne == COTE_ICONE || label.contains('\t') => Some(crate::menu::largeur_texte(label)),
            _ => None,
        })
        .fold(0.0, f32::max);
    // Padding des entrees (16 de chaque cote), et la colonne et son espacement.
    let marges = 32.0 + if colonne > 0.0 { colonne + 8.0 } else { 0.0 };
    crate::context_menu::largeur_boite(texte, marges)
}

/// Une entree : la case ou l'icone (si une entree du menu en a une), puis le libelle,
/// et son raccourci (apres une tabulation) aligne a droite.
fn ligne<'a>(label: Cow<'static, str>, message: Option<Msg>, coche: Option<bool>, icone: Option<PathBuf>, colonne: f32) -> Element<'a, Msg> {
    let actif = message.is_some();
    let couleur = if actif { Color::WHITE } else { TEXT_MUTED };
    let mut contenu = row![].spacing(8).align_y(iced::alignment::Vertical::Center);
    if colonne > 0.0 {
        let marque = match icone {
            Some(i) => icone_a_case(&i, coche, actif),
            None => case(coche),
        };
        contenu = contenu.push(container(marque).center_x(colonne));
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

/// L'icone d'une entree ; si l'entree a une case, plus petite dans un cadre,
/// vert quand elle est cochee.
fn icone_a_case<'a>(chemin: &Path, coche: Option<bool>, actif: bool) -> Element<'a, Msg> {
    let Some(coche) = coche else {
        return icone_item(Some(chemin), COTE_ICONE, actif);
    };
    let color = if coche { GREEN } else { TEXT_SECONDARY };
    container(icone_item(Some(chemin), COTE_ICONE - 4.0, actif))
        .padding(2)
        .style(move |_| container::Style { border: Border { color, width: 1.0, radius: 2.0.into() }, ..Default::default() })
        .into()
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
        Entree::Item { label: label.into(), message: None, coche, icone: None }
    }

    /// Un raccourci apres une tabulation elargit la boite s'il le faut (la
    /// case comprise) ; sans tabulation, elle garde ses 250.
    #[test]
    fn un_raccourci_elargit_le_menu_contextuel_s_il_le_faut() {
        let l = crate::context_menu::LARGEUR;
        assert_eq!(largeur(&[item("Supprimer la selection et ses enfants", None), Entree::Separateur], 0.0), l);
        assert_eq!(largeur(&[item("Supprimer\tSuppr", None)], 0.0), l);
        let long = [item("Exporter la selection en STL\tCtrl+Maj+E", None)];
        let sans_case = largeur(&long, 0.0);
        assert!(sans_case > l);
        assert!((largeur(&long, COTE) - sans_case - (COTE + 8.0)).abs() < 1e-3);
        let _ = ligne("Supprimer\tSuppr".into(), Some(Msg::Rien), Some(true), None, COTE);
    }

    /// Les cases et les icones partagent la colonne ; un menu a icones loge
    /// aussi ses entrees sans raccourci. Le rendu se lit dans la capture.
    #[cfg(all(feature = "testing", feature = "image"))]
    #[test]
    fn les_cases_et_les_icones_partagent_la_colonne() {
        let long = "Supprimer la selection et tous ses enfants";
        assert_eq!(colonne(&[item(long, None)]), 0.0);
        assert_eq!(colonne(&[item(long, Some(true)), item("A", None)]), COTE);
        let chemin = std::env::temp_dir().join(format!("rustui_icone_clic_{}.png", std::process::id()));
        let mut rouge = tiny_skia::Pixmap::new(32, 32).unwrap();
        rouge.fill(tiny_skia::Color::from_rgba8(255, 0, 0, 255));
        rouge.save_png(&chemin).unwrap();
        let actions: Actions<()> = Default::default();
        let mut m = ContextMenu::new(&actions, 0);
        m.item(long, |_| {}).icon(&chemin);
        m.checked("Lisser", true, |_| {});
        m.checked("Lisser", true, |_| {}).icon(&chemin);
        m.checked("Lisser", false, |_| {}).icon(&chemin);
        m.disabled("Exporter").icon(&chemin);
        m.item("Lisser", |_| {});
        assert_eq!(colonne(&m.entrees), COTE_ICONE);
        assert!(largeur(&m.entrees, COTE_ICONE) > crate::context_menu::LARGEUR);
        let mut vue = m.element(Point::ORIGIN, Size::new(400.0, 220.0));
        let image = crate::testing::capture::rendre(&mut vue, 400, 220);
        std::fs::remove_file(&chemin).ok();
        if let Some(d) = std::env::var_os("RUSTUI_CAPTURE") {
            image.save_png(std::path::Path::new(&d).join("menu_contextuel_icones.png")).unwrap();
        }
        // Au milieu de la colonne (boite 4, padding 16, la moitie de 16), entree par entree.
        let h = 14.0 + 13.0 * 1.3;
        let centre = |k: usize| {
            let p = image.pixel(28, (4.0 + (k as f32 + 0.5) * h) as u32).unwrap();
            (p.red() as i32, p.green() as i32)
        };
        for k in [0, 2, 3] {
            assert!(centre(k).0 > 240 && centre(k).1 < 20, "icone {k} : {:?}", centre(k));
        }
        assert!(centre(1).1 > centre(1).0, "la case cochee est verte : {:?}", centre(1));
        assert!(centre(4).0 < 150 && centre(4).0 > centre(4).1 + 30, "estompee : {:?}", centre(4));
        assert!((centre(5).0 - centre(5).1).abs() < 5, "une place vide : {:?}", centre(5));
    }
}
