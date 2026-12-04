//! `Tabs` : des onglets dans un panneau (`Panel::add_tabs`). Une barre
//! d'onglets en haut ou en bas, et le contenu de l'onglet actif dans toute la
//! hauteur restante. L'onglet actif est lu dans les donnees ; un clic sur un
//! autre onglet appelle l'action de l'application.

use iced::widget::{column, container, row};
use iced::{Element, Length};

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

    pub(crate) fn view(self) -> Element<'a, Msg> {
        let barre = row(self.onglets.into_iter().map(Button::view)).spacing(4).width(Length::Fill);
        let contenu = container(self.contenu).width(Length::Fill).height(Length::Fill);
        let tout = match self.position {
            TabsPosition::Top => column![barre, contenu],
            TabsPosition::Bottom => column![contenu, barre],
        };
        tout.spacing(6).width(Length::Fill).height(Length::Fill).into()
    }
}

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
            assert!((contenu.height + barre.height + 6.0 - 400.0).abs() < 0.5, "{position:?} : {contenu:?}");
            if position == TabsPosition::Bottom {
                assert_eq!(barre.y + barre.height, 400.0);
            } else {
                assert_eq!(barre.y, 0.0);
            }
            // Les deux onglets se partagent la largeur.
            let b: Vec<_> = onglets.children().nth(if position == TabsPosition::Bottom { 1 } else { 0 }).unwrap().children().map(|l| l.bounds().width).collect();
            assert!((b[0] - b[1]).abs() < 0.5 && b[0] > 140.0, "{b:?}");
        }
    }
}
