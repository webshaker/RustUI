//! Quelles vues existent encore. Une `View3d` se copie (l'application, le
//! widget, l'image en cours) ; ses copies partagent un jeton, et la vue est
//! detruite quand la derniere disparait. Le GPU ne garde qu'une reference
//! faible : a l'image suivante, il rend tout ce qui etait a une vue detruite,
//! sans toucher a une vue seulement cachee.

#[cfg(feature = "view3d")]
use std::collections::HashMap;
#[cfg(feature = "view3d")]
use std::sync::{Arc, Weak};

#[cfg(feature = "view3d")]
use super::View3d;

#[cfg(feature = "view3d")]
pub(crate) class Vies {
    /// Par vue (`View3d::id`) et cle de sa cible : le jeton de la vue.
    vues: HashMap<(u64, u64), Weak<()>>,

    pub(crate) fn new() -> Self {
        Vies { vues: HashMap::new() }
    }

    /// La vue `vue` se dessine dans la cible `cle`.
    pub(crate) fn noter(&mut self, vue: &View3d, cle: u64) {
        self.vues.entry((vue.id, cle)).or_insert_with(|| Arc::downgrade(&vue.vie));
    }

    /// Les vues detruites depuis le dernier appel (leur `id`, leur cle).
    pub(crate) fn mortes(&mut self) -> Vec<(u64, u64)> {
        let mortes: Vec<(u64, u64)> = self.vues.iter().filter(|(_, v)| v.strong_count() == 0).map(|(k, _)| *k).collect();
        for k in &mortes {
            self.vues.remove(k);
        }
        mortes
    }
}
