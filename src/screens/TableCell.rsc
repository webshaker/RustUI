//! `TableCell` : une cellule d'un tableau, a regler ensuite (`.color(c)`,
//! `.bold()`).

use iced::Color;

/// Ce que montre une cellule.
#[derive(Debug, Clone, PartialEq)]
pub(crate) enum Contenu {
    Texte(String),
    /// Une pastille ronde de cette couleur.
    Pastille(Color),
    /// Une case cochee ou non, en lecture seule.
    Case(bool),
    Vide,
}

#[derive(Debug, Clone, PartialEq)]
pub class TableCell {
    pub(crate) contenu: Contenu,
    pub(crate) couleur: Option<Color>,
    pub(crate) gras: bool,

    pub(crate) fn new(contenu: Contenu) -> Self {
        TableCell { contenu, couleur: None, gras: false }
    }

    /// Couleur du texte (`rust_ui::ORANGE` pour un avertissement).
    pub fn color(&mut self, color: Color) -> &mut Self {
        self.couleur = Some(color);
        self
    }

    /// Texte en gras.
    pub fn bold(&mut self) -> &mut Self {
        self.gras = true;
        self
    }
}
