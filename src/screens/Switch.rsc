//! `Switch` : un interrupteur entre deux choix (`Panel::add_switch`), un
//! texte de chaque cote d'une pilule.
//!
//! ```ignore
//! p.add_row(|r| {
//!     r.add_text("Éléments :");
//!     r.add_switch("Séparés", "Groupés", doc.groupes, |d: &mut Document, a_droite| d.groupes = a_droite);
//! });
//! ```

use iced::widget::{container, mouse_area, row, text, toggler, tooltip};
use iced::{Color, Element, Padding, mouse};

use crate::colors::*;
import { Msg } from "./Panel.rsc";
import { bulle_style } from "./items.rsc";

/// L'ecart entre un texte et la pilule, en pixels ; il se clique avec le texte.
const ECART: f32 = 8.0;

/// Un interrupteur entre deux choix.
pub class Switch {
    pub(crate) left: String,
    pub(crate) right: String,
    /// Le choix de droite.
    pub(crate) on_right: bool,
    pub(crate) action: usize,
    pub(crate) size: u16,
    pub(crate) tooltip: Option<String>,
    pub(crate) actif: bool,

    pub(crate) fn new(left: String, right: String, on_right: bool, action: usize) -> Self {
        Switch { left, right, on_right, action, size: 13, tooltip: None, actif: true }
    }

    /// Taille des textes, en pixels ; la pilule suit.
    pub fn size(&mut self, size: u16) -> &mut Self {
        self.size = size;
        self
    }

    /// Une bulle au survol.
    pub fn tooltip(&mut self, t: impl Into<String>) -> &mut Self {
        self.tooltip = Some(t.into());
        self
    }

    /// Faux : grise, sans effet au clic.
    pub fn enabled(&mut self, enabled: bool) -> &mut Self {
        self.actif = enabled;
        self
    }

    /// Un texte de chaque cote : deux choix qui se valent. Sinon, un simple
    /// marche / arret.
    fn deux_choix(&self) -> bool {
        !self.left.is_empty() && !self.right.is_empty()
    }

    /// Ses textes, pour la description et la mesure des temps.
    pub(crate) fn libelle(&self) -> String {
        if self.deux_choix() { format!("{} / {}", self.left, self.right) } else { format!("{}{}", self.left, self.right) }
    }

    /// Le texte du cote choisi ; `None` pour un marche / arret.
    pub(crate) fn choisi(&self) -> Option<String> {
        self.deux_choix().then(|| if self.on_right { self.right.clone() } else { self.left.clone() })
    }

    /// Un texte ; un clic choisit son cote. Seul (marche / arret), il bascule.
    fn cote<'a>(&self, a_droite: bool) -> Option<Element<'a, Msg>> {
        let t = if a_droite { &self.right } else { &self.left };
        if t.is_empty() {
            return None;
        }
        let choisi = !self.deux_choix() || self.on_right == a_droite;
        let couleur = match (self.actif, choisi) {
            (true, true) => TEXT,
            (true, false) => TEXT_SECONDARY,
            (false, _) => TEXT_MUTED,
        };
        let marge = if a_droite { Padding { left: ECART, ..Padding::ZERO } } else { Padding { right: ECART, ..Padding::ZERO } };
        let e = container(text(t.clone()).size(u32::from(self.size)).color(couleur)).padding(marge);
        if !self.actif {
            return Some(e.into());
        }
        let vers = if self.deux_choix() { a_droite } else { !self.on_right };
        // Le cote deja choisi garde le clic, sans rien changer.
        let msg = if vers == self.on_right { Msg::Rien } else { Msg::Toggle(self.action, vers) };
        Some(mouse_area(e).on_press(msg).interaction(mouse::Interaction::Pointer).into())
    }

    pub(crate) fn view<'a>(self) -> Element<'a, Msg> {
        let (i, actif) = (self.action, self.actif);
        // Deux choix : la meme couleur des deux cotes, aucun n'est « eteint ».
        let allume = self.on_right || self.deux_choix();
        let pilule = toggler(self.on_right)
            .size(f32::from(self.size) + 5.0)
            .on_toggle_maybe(actif.then_some(move |v| Msg::Toggle(i, v)))
            .style(move |theme, status| {
                let survol = matches!(status, toggler::Status::Hovered { .. });
                let fond = match (actif, allume) {
                    (false, _) => Color::from_rgb(0.25, 0.25, 0.27),
                    (true, true) if survol => Color::from_rgb(0.25, 0.53, 0.86),
                    (true, true) => SELECTION,
                    (true, false) if survol => Color::from_rgb(0.42, 0.42, 0.45),
                    (true, false) => Color::from_rgb(0.35, 0.35, 0.38),
                };
                toggler::Style {
                    background: fond.into(),
                    background_border_width: 0.0,
                    foreground: if actif { Color::WHITE } else { TEXT_MUTED }.into(),
                    foreground_border_width: 0.0,
                    ..toggler::default(theme, status)
                }
            });
        let e = row([self.cote(false), Some(pilule.into()), self.cote(true)].into_iter().flatten()).align_y(iced::Alignment::Center);
        match self.tooltip {
            Some(t) => tooltip(e, bulle_style(t), tooltip::Position::Top).into(),
            None => e.into(),
        }
    }
}

#[cfg(all(test, feature = "testing"))]
mod tests {
    use super::*;
    use iced::advanced::widget::Tree;
    use iced::advanced::{Layout, Shell, clipboard, layout};
    use iced::{Event, Point, Rectangle, Size};

    fn essai(gauche: &str, droite: &str, a_droite: bool, actif: bool) -> Switch {
        let mut s = Switch::new(gauche.into(), droite.into(), a_droite, 7);
        s.enabled(actif);
        s
    }

    /// Ce que demande un clic sur l'enfant `k` de la rangee.
    fn clic(s: Switch, k: usize) -> Option<bool> {
        let renderer = crate::testing::capture::moteur();
        let vue = Rectangle::with_size(Size::new(400.0, 40.0));
        let mut e = s.view();
        let mut t = Tree::new(&e);
        let n = e.as_widget_mut().layout(&mut t, &renderer, &layout::Limits::new(Size::ZERO, vue.size()));
        let position: Point = n.children()[k].bounds().center();
        let mut messages = vec![];
        for ev in [mouse::Event::ButtonPressed(mouse::Button::Left), mouse::Event::ButtonReleased(mouse::Button::Left)] {
            let mut shell = Shell::new(&mut messages);
            e.as_widget_mut().update(&mut t, &Event::Mouse(ev), Layout::new(&n), mouse::Cursor::Available(position), &renderer, &mut clipboard::Null, &mut shell, &vue);
        }
        let mut bascules = messages.into_iter().filter_map(|m| if let Msg::Toggle(7, v) = m { Some(v) } else { None });
        let premier = bascules.next();
        assert!(bascules.next().is_none(), "une seule bascule par clic");
        premier
    }

    /// Un texte choisit son cote, la pilule bascule.
    #[test]
    fn un_texte_choisit_la_pilule_bascule() {
        for a_droite in [false, true] {
            assert_eq!(clic(essai("Séparés", "Groupés", a_droite, true), 0), a_droite.then_some(false), "texte de gauche");
            assert_eq!(clic(essai("Séparés", "Groupés", a_droite, true), 1), Some(!a_droite), "pilule");
            assert_eq!(clic(essai("Séparés", "Groupés", a_droite, true), 2), (!a_droite).then_some(true), "texte de droite");
            for k in 0..3 {
                assert_eq!(clic(essai("Séparés", "Groupés", a_droite, false), k), None, "grise");
            }
        }
    }

    /// Un cote vide n'est pas affiche ; l'autre texte bascule, comme une case.
    #[test]
    fn un_cote_vide_fait_un_marche_arret() {
        for a_droite in [false, true] {
            assert_eq!(clic(essai("", "Grille", a_droite, true), 0), Some(!a_droite), "pilule");
            assert_eq!(clic(essai("", "Grille", a_droite, true), 1), Some(!a_droite), "texte");
            assert_eq!(clic(essai("Grille", "", a_droite, true), 0), Some(!a_droite), "texte a gauche");
        }
        assert_eq!(essai("", "Grille", true, true).choisi(), None);
        assert_eq!(essai("", "Grille", true, true).libelle(), "Grille");
    }
}
