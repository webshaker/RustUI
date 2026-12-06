//! `TableClicks` : ce que rend `Panel::add_table`, pour regler les clics
//! autres que le clic gauche sur une ligne de donnees : le clic droit
//! (`on_right_click`), les clics sur les totaux (`on_total_click`,
//! `on_total_right_click`) et sur les groupes (`on_group_click`,
//! `on_group_right_click`).

use iced::keyboard::Modifiers;

import { Action, Actions, Payload, enregistrer } from "./Panel.rsc";
import { ActionLue, ActionsDesLignes } from "./LigneTableau.rsc";

/// Les clics d'un tableau, a regler apres `Panel::add_table`.
pub class TableClicks<'a, D> {
    pub(crate) actions: &'a Actions<D>,
    /// Les actions des lignes, une fois demandees : les lignes les lisent au
    /// moment du clic. Sans action, une ligne ne prend pas ce clic (le clic
    /// droit reste au menu contextuel de la fenetre) ; un total sans action
    /// reste inerte, sans survol.
    pub(crate) lignes: ActionsDesLignes,

    /// Un clic droit sur une ligne de donnees appelle `action` avec son rang
    /// (compte sans groupes ni totaux, comme pour le clic gauche) et les
    /// touches tenues, par `Window::around_actions`. Sur un groupe, un total
    /// ou l'en-tete : rien. Sans cet appel, le tableau ne prend pas le clic
    /// droit.
    pub fn on_right_click(&self, action: impl Fn(&mut D, usize, Modifiers) + 'static) -> &Self {
        self.poser(&self.lignes.donnees[1], action)
    }

    /// Un clic gauche sur une ligne de total (`Table::total`) appelle
    /// `action` avec son rang parmi les totaux seuls (0 pour le premier) et
    /// les touches tenues, par `Window::around_actions`. Les totaux ont alors
    /// un survol, comme une ligne de donnees ; sans `on_total_click` ni
    /// `on_total_right_click`, ils restent inertes.
    pub fn on_total_click(&self, action: impl Fn(&mut D, usize, Modifiers) + 'static) -> &Self {
        self.poser(&self.lignes.totaux[0], action)
    }

    /// Un clic droit sur une ligne de total : comme `on_total_click`.
    pub fn on_total_right_click(&self, action: impl Fn(&mut D, usize, Modifiers) + 'static) -> &Self {
        self.poser(&self.lignes.totaux[1], action)
    }

    /// Un clic gauche sur une ligne de groupe (`Table::group`) appelle
    /// `action` avec son rang parmi les groupes seuls (0 pour le premier) et
    /// les touches tenues, par `Window::around_actions`. Les groupes ont alors
    /// un survol ; sans `on_group_click` ni `on_group_right_click`, ils
    /// restent inertes.
    pub fn on_group_click(&self, action: impl Fn(&mut D, usize, Modifiers) + 'static) -> &Self {
        self.poser(&self.lignes.groupes[0], action)
    }

    /// Un clic droit sur une ligne de groupe : comme `on_group_click`.
    pub fn on_group_right_click(&self, action: impl Fn(&mut D, usize, Modifiers) + 'static) -> &Self {
        self.poser(&self.lignes.groupes[1], action)
    }

    /// Enregistre `action` (rang et touches) et la donne a lire dans `case`.
    fn poser(&self, case: &ActionLue, action: impl Fn(&mut D, usize, Modifiers) + 'static) -> &Self {
        let i = enregistrer(
            self.actions,
            Action::Event(Box::new(move |d, p: &Payload| {
                if let Some((rang, touches)) = p.0.downcast_ref::<(usize, Modifiers)>() {
                    action(d, *rang, *touches);
                }
            })),
        );
        case.set(Some(i));
        self
    }
}
