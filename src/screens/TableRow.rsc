//! `TableRow` : une ligne d'un tableau, remplie cellule par cellule, de
//! gauche a droite (une cellule par colonne ; les colonnes en trop restent
//! vides, les cellules en trop sont ignorees).

use iced::Color;

import { TableCell, Contenu } from "./TableCell.rsc";

#[derive(Debug, Clone, Default)]
pub class TableRow {
    pub(crate) cellules: Vec<TableCell>,
    pub(crate) choisie: bool,

    fn pousser(&mut self, c: Contenu) -> &mut TableCell {
        self.cellules.push(TableCell::new(c));
        self.cellules.last_mut().unwrap()
    }

    /// Un texte, sur une ligne, coupe avec « … » s'il depasse la colonne.
    pub fn text(&mut self, t: impl Into<String>) -> &mut TableCell {
        self.pousser(Contenu::Texte(t.into()))
    }

    /// Une pastille ronde de couleur (`Color::from_rgb8(r, g, b)`).
    pub fn swatch(&mut self, color: impl Into<Color>) -> &mut TableCell {
        self.pousser(Contenu::Pastille(color.into()))
    }

    /// Une case cochee ou non, en lecture seule.
    pub fn check(&mut self, checked: bool) -> &mut TableCell {
        self.pousser(Contenu::Case(checked))
    }

    /// Une cellule vide.
    pub fn empty(&mut self) -> &mut TableCell {
        self.pousser(Contenu::Vide)
    }

    /// La ligne choisie : surlignee.
    pub fn selected(&mut self, selected: bool) -> &mut Self {
        self.choisie = selected;
        self
    }
}
