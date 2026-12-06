//! `TableCell` : une cellule d'un tableau, a regler ensuite (`.color(c)`,
//! `.bold()`).

use iced::Color;
use iced::alignment::Horizontal;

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
    /// Le nombre de colonnes couvertes (grille, `Panel::add_grid`) ; 0 :
    /// jusqu'a la derniere.
    pub(crate) colonnes: usize,
    /// L'alignement, sinon celui de la colonne (a gauche pour une cellule
    /// fusionnee).
    pub(crate) align: Option<Horizontal>,

    pub(crate) fn new(contenu: Contenu) -> Self {
        TableCell { contenu, couleur: None, gras: false, colonnes: 1, align: None }
    }

    /// Dans une grille (`Panel::add_grid`) : la cellule couvre `n` colonnes
    /// (au moins 1, au plus jusqu'a la derniere), fusionnees. Sans effet dans
    /// `add_table`.
    pub fn span(&mut self, n: usize) -> &mut Self {
        self.colonnes = n.max(1);
        self
    }

    /// Dans une grille : la cellule couvre toutes les colonnes qui restent,
    /// jusqu'au bord droit.
    pub fn span_rest(&mut self) -> &mut Self {
        self.colonnes = 0;
        self
    }

    /// Le contenu a gauche (au lieu de l'alignement de la colonne).
    pub fn left(&mut self) -> &mut Self {
        self.align = Some(Horizontal::Left);
        self
    }

    /// Le contenu a droite.
    pub fn right(&mut self) -> &mut Self {
        self.align = Some(Horizontal::Right);
        self
    }

    /// Le contenu au milieu.
    pub fn center(&mut self) -> &mut Self {
        self.align = Some(Horizontal::Center);
        self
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
