//! `Tabs` : des onglets dans un panneau (`Panel::add_tabs`). Une barre
//! d'onglets en haut ou en bas, et le contenu de l'onglet actif dans toute la
//! hauteur restante. L'onglet actif est lu dans les donnees ; un clic sur un
//! autre onglet appelle l'action de l'application.

use iced::border::Radius;
use iced::widget::{button, column, container, row, text, Space};
use iced::{Alignment, Border, Color, Element, Length, Padding};

use crate::colors::{TEXT, TEXT_MUTED, TEXT_SECONDARY};

import { Msg } from "./Panel.rsc";
import { Button } from "./items.rsc";

/// Ou se trouve la barre d'onglets.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TabsPosition {
    /// Au-dessus du contenu.
    Top,
    /// Sous le contenu.
    Bottom,
}

/// Des onglets, a regler ensuite (`enabled`).
pub class Tabs<'a> {
    pub(crate) position: TabsPosition,
    pub(crate) onglets: Vec<Button>,
    pub(crate) contenu: Element<'a, Msg>,

    /// Faux : l'onglet `tab` (rang dans les titres) est grise et ne se
    /// choisit pas. Un rang hors des titres ne change rien.
    pub fn enabled(&mut self, tab: usize, enabled: bool) -> &mut Self {
        if let Some(b) = self.onglets.get_mut(tab) {
            b.enabled(enabled);
        }
        self
    }

    /// Comme les intercalaires d'un classeur : le contenu sur une feuille
    /// encadree ; l'onglet actif a la couleur de la feuille et s'y raccorde
    /// sans trait ; les autres, plus sombres et plus courts, sont rangÃ©s
    /// derriere (le bord de la feuille passe devant eux). Les onglets ont la
    /// largeur de leur titre, alignes a gauche.
    pub(crate) fn view(self) -> Element<'a, Msg> {
        let haut = self.position == TabsPosition::Top;
        // Les coins arrondis : ceux du cote oppose a la barre pour la feuille,
        // ceux du cote de la barre pour les onglets.
        let coins = move |cote_barre: bool, r: f32| {
            let (barre, autre) = if cote_barre { (r, 0.0) } else { (0.0, r) };
            if haut {
                Radius { top_left: barre, top_right: barre, bottom_right: autre, bottom_left: autre }
            } else {
                Radius { top_left: autre, top_right: autre, bottom_right: barre, bottom_left: barre }
            }
        };
        // Un cadre de trois cotes : un fond de la couleur du trait, et le
        // contenu en retrait d'un pixel. Ouvert du cote ou feuille et onglets
        // se touchent : du cote de la barre pour la feuille (`onglet` faux), du
        // cote de la feuille pour un onglet.
        let cadre = move |interieur: Element<'a, Msg>, onglet: bool, rayon: Radius| -> Element<'a, Msg> {
            let ouvert_en_haut = haut != onglet;
            container(interieur)
                .padding(Padding { top: if ouvert_en_haut { 0.0 } else { 1.0 }, bottom: if ouvert_en_haut { 1.0 } else { 0.0 }, left: 1.0, right: 1.0 })
                .style(move |_| container::Style { background: Some(TRAIT.into()), border: Border { radius: rayon, ..Default::default() }, ..Default::default() })
                .into()
        };
        // Le bord de la feuille devant les onglets ranges derriere.
        let trait_ = |largeur: Length| -> Element<'a, Msg> {
            container(Space::new().width(largeur).height(1)).style(|_| container::Style { background: Some(TRAIT.into()), ..Default::default() }).into()
        };
        // La feuille, ouverte du cote de la barre (son bord y est fait des traits
        // entre les onglets).
        let interieur = container(self.contenu)
            .padding(6)
            .width(Length::Fill)
            .height(Length::Fill)
            .style(move |_| container::Style { background: Some(FEUILLE.into()), border: Border { radius: coins(false, 3.0), ..Default::default() }, ..Default::default() });
        let feuille = container(cadre(interieur.into(), false, coins(false, 4.0))).width(Length::Fill).height(Length::Fill);
        let mut barre = row![].width(Length::Fill).align_y(if haut { Alignment::End } else { Alignment::Start });
        let mut premier = true;
        for b in self.onglets {
            // Avant chaque onglet, un bout du bord de la feuille.
            barre = barre.push(trait_(Length::Fixed(if premier { 8.0 } else { 3.0 })));
            premier = false;
            if b.selected {
                let titre = container(text(b.label).size(13).line_height(HAUTEUR_TITRE).color(Color::WHITE))
                    .padding([6, 16])
                    .style(move |_| container::Style { background: Some(FEUILLE.into()), border: Border { radius: coins(true, 3.0), ..Default::default() }, ..Default::default() });
                barre = barre.push(cadre(titre.into(), true, coins(true, 4.0)));
                continue;
            }
            let actif = b.msg.is_some();
            let mut bouton = button(text(b.label).size(13).line_height(HAUTEUR_TITRE)).padding([4, 14]).style(move |_, statut| {
                let survol = actif && matches!(statut, button::Status::Hovered | button::Status::Pressed);
                button::Style {
                    background: Some(if survol { DOS_SURVOL } else { DOS }.into()),
                    text_color: if !actif { TEXT_MUTED } else if survol { TEXT } else { TEXT_SECONDARY },
                    border: Border { radius: coins(true, 3.0), ..Default::default() },
                    ..Default::default()
                }
            });
            if let Some(m) = b.msg {
                bouton = bouton.on_press(m);
            }
            let onglet = cadre(bouton.into(), true, coins(true, 4.0));
            barre = barre.push(if haut { column![onglet, trait_(Length::Fill)] } else { column![trait_(Length::Fill), onglet] }.width(Length::Shrink));
        }
        barre = barre.push(trait_(Length::Fill));
        let tout = match self.position {
            TabsPosition::Top => column![barre, feuille],
            TabsPosition::Bottom => column![feuille, barre],
        };
        tout.width(Length::Fill).height(Length::Fill).into()
    }
}

/// La hauteur d'une ligne de titre, entiere : les traits de 1 px tombent
/// sur des pixels entiers (sinon ils sont flous, a cheval sur deux).
const HAUTEUR_TITRE: text::LineHeight = text::LineHeight::Absolute(iced::Pixels(17.0));
/// La feuille et l'onglet actif.
const FEUILLE: Color = Color::from_rgb(0.165, 0.165, 0.175);
/// Les onglets ranges derriere (et au survol).
const DOS: Color = Color::from_rgb(0.095, 0.095, 0.105);
const DOS_SURVOL: Color = Color::from_rgb(0.13, 0.13, 0.145);
/// Le bord de la feuille et des onglets.
const TRAIT: Color = Color::from_rgb(0.30, 0.30, 0.34);

#[cfg(all(test, feature = "testing"))]
mod tests {
    use super::*;
    use std::cell::RefCell;
    use iced::advanced::layout::Layout;
    import { Panel, Item, Action } from "./Panel.rsc";

    /// Les onglets d'un panneau : l'actif sans action, un autre qui appelle
    /// `on_select` avec son rang, un grise sans message ; seul le contenu de
    /// l'actif est construit.
    #[test]
    fn onglets_actif_autre_et_grise() {
        let actions = RefCell::new(vec![]);
        let mut p: Panel<'_, Vec<usize>> = Panel::new(&actions, false);
        let mut construits = vec![];
        p.add_tabs(TabsPosition::Bottom, &["Arbre", "Simulation", "Vide"], 1, |d: &mut Vec<usize>, k| d.push(k), |p, k| {
            construits.push(k);
            p.add_text("contenu");
        })
        .enabled(2, false)
        .enabled(9, false);
        assert_eq!(construits, [1]);
        let Some(Item::Tabs(t)) = p.items.first() else { panic!("des onglets") };
        assert!(matches!(t.onglets[0].msg, Some(Msg::Action(_))));
        assert!(matches!(t.onglets[1].msg, Some(Msg::Rien)), "l'actif ne fait rien");
        assert!(t.onglets[2].msg.is_none(), "grise");
        assert!(t.onglets[1].selected && !t.onglets[0].selected);
        let Some(Msg::Action(i)) = t.onglets[0].msg.clone() else { unreachable!() };
        let mut d = vec![];
        if let Action::Simple(f) = &actions.borrow()[i] {
            f(&mut d);
        }
        assert_eq!(d, [0]);
    }

    /// L'image des onglets en bas et en haut (avec `RUSTUI_CAPTURE=dossier`).
    #[test]
    fn capture_des_onglets() {
        let Some(dossier) = std::env::var_os("RUSTUI_CAPTURE") else { return };
        for (position, nom) in [(TabsPosition::Bottom, "onglets_bas.png"), (TabsPosition::Top, "onglets_haut.png")] {
            let actions = RefCell::new(vec![]);
            let mut p: Panel<'_, ()> = Panel::new(&actions, false);
            p.set_padding(8);
            p.add_tabs(position, &["Arbre", "Simulateur", "Grise"], 0, |_, _| {}, |p, _| {
                p.add_title("Arbre du modele");
                p.add_text("cube([20, 20, 10])");
            })
            .enabled(2, false);
            let mut e: Element<'_, Msg> =
                container(p.contenu(true)).style(|_| container::Style { background: Some(crate::colors::PANEL_BG.into()), ..Default::default() }).into();
            crate::testing::capture_png(&mut e, 320, 240, &std::path::PathBuf::from(&dossier).join(nom));
        }
    }

    /// L'onglet actif se raccorde a la feuille sans trait ; devant un onglet
    /// inactif, le bord de la feuille passe.
    #[test]
    fn l_actif_se_raccorde_a_la_feuille() {
        let renderer = crate::testing::capture::moteur();
        let gris = |c: Color| (c.r * 255.0).round() as i32;
        for position in [TabsPosition::Bottom, TabsPosition::Top] {
            let actions = RefCell::new(vec![]);
            let mut p: Panel<'_, ()> = Panel::new(&actions, false);
            p.add_tabs(position, &["Arbre", "Simulateur"], 0, |_, _| {}, |p, _| {
                p.add_text("contenu");
            });
            let mut e = p.contenu(true);
            let (_, racine) = crate::testing::capture::disposer(&mut e, &renderer, 320, 240);
            let onglets = Layout::new(&racine).children().next().unwrap();
            let b: Vec<_> = onglets.children().nth(if position == TabsPosition::Bottom { 1 } else { 0 }).unwrap().children().map(|l| l.bounds()).collect();
            let image = crate::testing::capture::rendre(&mut e, 320, 240);
            let r = |x: f32, y: f32| image.pixel(x as u32, y as u32).unwrap().red() as i32;
            // Les deux rangees de pixels de part et d'autre du raccord.
            let (actif, inactif) = (b[1], b[3]);
            let (cote_onglet, cote_feuille) = if position == TabsPosition::Bottom { (actif.y, actif.y - 1.0) } else { (actif.y + actif.height - 1.0, actif.y + actif.height) };
            for y in [cote_onglet, cote_feuille] {
                assert!((r(actif.center_x(), y) - gris(FEUILLE)).abs() <= 2, "{position:?} : un trait sous l'onglet actif a y = {y}");
            }
            // Devant l'inactif : le trait du bord de la feuille.
            let bord = if position == TabsPosition::Bottom { inactif.y } else { inactif.y + inactif.height - 1.0 };
            assert!((r(inactif.center_x(), bord) - gris(TRAIT)).abs() <= 2, "{position:?} : le bord devant l'inactif, {} a y = {bord}, {b:?}", r(inactif.center_x(), bord));
        }
    }

    /// La barre en bas (ou en haut), le contenu dans toute la hauteur restante.
    #[test]
    fn barre_en_bas_ou_en_haut() {
        let renderer = crate::testing::capture::moteur();
        for position in [TabsPosition::Bottom, TabsPosition::Top] {
            let actions = RefCell::new(vec![]);
            let mut p: Panel<'_, ()> = Panel::new(&actions, false);
            p.add_tabs(position, &["Arbre", "Simulation"], 0, |_, _| {}, |p, _| {
                p.add_scroll(|p| {
                    p.add_text("ligne");
                });
            });
            let mut e = p.contenu(true);
            let (_, racine) = crate::testing::capture::disposer(&mut e, &renderer, 300, 400);
            let onglets = Layout::new(&racine).children().next().unwrap();
            let parts: Vec<_> = onglets.children().map(|l| l.bounds()).collect();
            let (contenu, barre) = if position == TabsPosition::Bottom { (parts[0], parts[1]) } else { (parts[1], parts[0]) };
            assert_eq!(onglets.bounds().height, 400.0, "{position:?} : toute la hauteur");
            assert!(barre.height > 15.0 && barre.height < 40.0, "{position:?} : {barre:?}");
            assert_eq!(barre.width, 300.0);
            // La feuille touche la barre (l'onglet actif s'y raccorde).
            assert!((contenu.height + barre.height - 400.0).abs() < 0.5, "{position:?} : {contenu:?}");
            if position == TabsPosition::Bottom {
                assert_eq!(barre.y + barre.height, 400.0);
            } else {
                assert_eq!(barre.y, 0.0);
            }
            // Les onglets ont la largeur de leur titre, a gauche : un bout de
            // bord, l'onglet, un bout de bord, l'onglet, le reste du bord.
            let b: Vec<_> = onglets.children().nth(if position == TabsPosition::Bottom { 1 } else { 0 }).unwrap().children().map(|l| l.bounds()).collect();
            assert_eq!(b.len(), 5, "{b:?}");
            assert_eq!(b[0].x, 0.0);
            for onglet in [b[1], b[3]] {
                assert!(onglet.width > 40.0 && onglet.width < 150.0, "{position:?} : {b:?}");
            }
            // L'actif (le premier) depasse les autres : il touche la feuille, eux sont derriere.
            assert!(b[1].height > b[3].height, "{position:?} : {b:?}");
            assert!((b[4].x + b[4].width - 300.0).abs() < 0.5);
        }
    }
}
