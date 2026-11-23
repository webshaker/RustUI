//! Les entrees du panneau d'un bouton a image deroulant
//! (`Panel::add_image_menu`, option `image`) : une icone et un libelle
//! chacune, rangees en grille.
//!
//! ```ignore
//! p.add_image_menu("icones/boulon.png", 2, |m: &mut ImageMenu<Doc>| {
//!     m.entry("icones/vis.png", "Vis", |d: &mut Doc| d.outil = Outil::Vis);
//!     m.entry("icones/ecrou.png", "Écrou", |d: &mut Doc| d.outil = Outil::Ecrou);
//! })
//! .tooltip("Quincaillerie");
//! ```

use std::path::PathBuf;

import { Action, Actions, Msg, enregistrer } from "./Panel.rsc";

/// Une entree : son icone, son libelle, son message.
#[cfg_attr(not(feature = "image"), allow(dead_code))]
pub(crate) struct EntreeImage {
    pub(crate) icone: PathBuf,
    pub(crate) libelle: String,
    pub(crate) message: Msg,
}

/// Les entrees, ajoutees dans l'ordre (ligne par ligne) par la fonction de
/// remplissage. Cliquer une entree lance son action (par `around_actions`),
/// puis ferme le panneau.
pub class ImageMenu<'a, D> {
    pub(crate) entrees: Vec<EntreeImage>,
    actions: &'a Actions<D>,

    #[cfg_attr(not(feature = "image"), allow(dead_code))]
    pub(crate) fn new(actions: &'a Actions<D>) -> Self {
        ImageMenu { entrees: vec![], actions }
    }

    /// Une entree : `icon` a gauche, `label` a droite ; `action` modifie les donnees.
    pub fn entry(&mut self, icon: impl Into<PathBuf>, label: impl Into<String>, action: impl Fn(&mut D) + 'static) -> &mut Self {
        let i = enregistrer(self.actions, Action::Simple(Box::new(action)));
        self.entrees.push(EntreeImage { icone: icon.into(), libelle: label.into(), message: Msg::Action(i) });
        self
    }
}
