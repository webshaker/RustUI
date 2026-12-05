//! `TableClicks` : ce que rend `Panel::add_table`, pour regler les clics
//! autres que le clic gauche (`on_right_click`).

use std::cell::Cell;
use std::rc::Rc;

use iced::keyboard::Modifiers;

import { Action, Actions, Payload, enregistrer } from "./Panel.rsc";

/// Les clics d'un tableau, a regler apres `Panel::add_table`.
pub class TableClicks<'a, D> {
    pub(crate) actions: &'a Actions<D>,
    /// L'action du clic droit (`Msg::Event` : rang et touches), une fois
    /// demandee : les lignes la lisent au moment du clic. Sans elle, elles ne
    /// prennent pas le clic droit (il reste au menu contextuel de la fenetre).
    pub(crate) droit: Rc<Cell<Option<usize>>>,

    /// Un clic droit sur une ligne de donnees appelle `action` avec son rang
    /// (compte sans groupes ni totaux, comme pour le clic gauche) et les
    /// touches tenues, par `Window::around_actions`. Sur un groupe, un total
    /// ou l'en-tete : rien. Sans cet appel, le tableau ne prend pas le clic
    /// droit.
    pub fn on_right_click(&self, action: impl Fn(&mut D, usize, Modifiers) + 'static) -> &Self {
        let i = enregistrer(
            self.actions,
            Action::Event(Box::new(move |d, p: &Payload| {
                if let Some((rang, touches)) = p.0.downcast_ref::<(usize, Modifiers)>() {
                    action(d, *rang, *touches);
                }
            })),
        );
        self.droit.set(Some(i));
        self
    }
}
