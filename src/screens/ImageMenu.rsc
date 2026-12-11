//! Les entrees du panneau d'un bouton a image deroulant
//! (`Panel::add_image_menu`, option `image`) : une icone et un libelle
//! chacune, rangees en grille.
//!
//! ```ignore
//! p.add_image_menu("icones/boulon.png", 2, |m: &mut ImageMenu<Doc>| {
//!     m.section("Métal");
//!     m.entry("icones/vis.png", "Vis", |d: &mut Doc| d.outil = Outil::Vis);
//!     m.entry("icones/ecrou.png", "Écrou", |d: &mut Doc| d.outil = Outil::Ecrou);
//!     m.section("Impression 3D");
//!     m.entry("icones/clip.png", "Clip", |d: &mut Doc| d.outil = Outil::Clip);
//! })
//! .tooltip("Quincaillerie");
//! ```

use std::path::PathBuf;

import { Action, Actions, Msg, enregistrer } from "./Panel.rsc";
import { nommer_cible } from "./chrono.rsc";

/// Une entree : son icone, son libelle, son message.
#[cfg_attr(not(feature = "image"), allow(dead_code))]
pub(crate) struct EntreeImage {
    pub(crate) icone: PathBuf,
    pub(crate) libelle: String,
    pub(crate) message: Msg,
}

/// Un element du panneau : un titre de section, ou une entree.
#[cfg_attr(not(feature = "image"), allow(dead_code))]
pub(crate) enum ElementImage {
    Section(String),
    Entree(EntreeImage),
}

/// Les entrees, ajoutees dans l'ordre (ligne par ligne) par la fonction de
/// remplissage. Cliquer une entree lance son action (par `around_actions`),
/// puis ferme le panneau.
pub class ImageMenu<'a, D> {
    pub(crate) entrees: Vec<ElementImage>,
    actions: &'a Actions<D>,

    #[cfg_attr(not(feature = "image"), allow(dead_code))]
    pub(crate) fn new(actions: &'a Actions<D>) -> Self {
        ImageMenu { entrees: vec![], actions }
    }

    /// Une entree : `icon` a gauche, `label` a droite ; `action` modifie les donnees.
    pub fn entry(&mut self, icon: impl Into<PathBuf>, label: impl Into<String>, action: impl Fn(&mut D) + 'static) -> &mut Self {
        let i = enregistrer(self.actions, Action::Simple(Box::new(action)));
        let libelle: String = label.into();
        nommer_cible(i, || format!("menu « {libelle} »"));
        self.entrees.push(ElementImage::Entree(EntreeImage { icone: icon.into(), libelle, message: Msg::Action(i) }));
        self
    }

    /// Un titre de section, sur toute la largeur du panneau : les entrees qui
    /// suivent reprennent la grille a une nouvelle ligne. Un trait fin separe
    /// la section de ce qui la precede.
    pub fn section(&mut self, title: impl Into<String>) -> &mut Self {
        self.entrees.push(ElementImage::Section(title.into()));
        self
    }
}
