//! Les rectangles a l'ecran des elements et les clics simules
//! (`Window::add_automation`).
//!
//! Avec `add_automation`, chaque element de panneau est enveloppe d'un
//! `Repere` portant son chemin (le meme que celui de sa description). A
//! chaque image, `Pisteur` releve leurs rectangles (`Arpenteur`) et joue les
//! clics demandes, par le meme chemin que la vraie souris.

use std::cell::{Cell, RefCell};
use std::collections::HashMap;

use iced::keyboard::Modifiers;
use iced::{Element, Point, Rectangle, mouse};

import { Msg } from "./Panel.rsc";
import { Repere } from "./Repere.rsc";

/// Un clic a jouer a la prochaine image.
#[derive(Debug, Clone, Copy, PartialEq)]
pub(crate) struct ClicSimule {
    pub(crate) position: Point,
    pub(crate) bouton: mouse::Button,
    pub(crate) double: bool,
    pub(crate) touches: Modifiers,
}

thread_local! {
    static ACTIFS: Cell<bool> = const { Cell::new(false) };
    static RECTS: RefCell<HashMap<String, Rectangle>> = RefCell::new(HashMap::new());
    static CLICS: RefCell<Vec<ClicSimule>> = const { RefCell::new(Vec::new()) };
}

/// Les reperes sont poses (la fenetre a `add_automation`).
pub(crate) fn reperes_actifs() -> bool {
    ACTIFS.with(Cell::get)
}

pub(crate) fn activer_reperes(oui: bool) {
    ACTIFS.with(|a| a.set(oui));
}

/// L'element, enveloppe d'un `Repere` de cle `cle` si les reperes sont poses.
pub(crate) fn reperer<'a>(e: Element<'a, Msg>, cle: impl FnOnce() -> String) -> Element<'a, Msg> {
    if reperes_actifs() { Repere::new(e, cle()).into() } else { e }
}

/// Range les rectangles de la derniere image.
pub(crate) fn ranger_rects(rects: HashMap<String, Rectangle>) {
    RECTS.with(|r| *r.borrow_mut() = rects);
}

/// Le rectangle de l'element `cle` a la derniere image.
pub(crate) fn rect_de(cle: &str) -> Option<Rectangle> {
    RECTS.with(|r| r.borrow().get(cle).copied())
}

/// Demande un clic pour la prochaine image.
pub(crate) fn demander_clic(c: ClicSimule) {
    CLICS.with(|l| l.borrow_mut().push(c));
}

/// Les clics a jouer.
pub(crate) fn prendre_clics() -> Vec<ClicSimule> {
    CLICS.with(|l| std::mem::take(&mut *l.borrow_mut()))
}

/// Les evenements d'un clic, comme la vraie souris : les touches, le
/// deplacement, l'appui, le relache (deux fois pour un double clic), puis
/// les touches relachees.
pub(crate) fn evenements_du_clic(c: &ClicSimule) -> Vec<iced::Event> {
    use iced::Event;
    use iced::keyboard::Event as Clavier;
    use iced::mouse::Event as Souris;
    let mut e = vec![];
    if !c.touches.is_empty() {
        e.push(Event::Keyboard(Clavier::ModifiersChanged(c.touches)));
    }
    e.push(Event::Mouse(Souris::CursorMoved { position: c.position }));
    for _ in 0..if c.double { 2 } else { 1 } {
        e.push(Event::Mouse(Souris::ButtonPressed(c.bouton)));
        e.push(Event::Mouse(Souris::ButtonReleased(c.bouton)));
    }
    if !c.touches.is_empty() {
        e.push(Event::Keyboard(Clavier::ModifiersChanged(Modifiers::empty())));
    }
    e
}
