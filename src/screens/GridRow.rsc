//! `GridRow` : une ligne d'une grille (`Panel::add_grid`) : ses cellules, de
//! gauche a droite (une cellule peut couvrir plusieurs colonnes :
//! `TableCell::span`, `span_rest`), sa cle (une ligne avec une cle est
//! cliquable), son style, son fond, son encre.

use iced::Color;

import { TableCell, Contenu } from "./TableCell.rsc";
import { RowStyle } from "./Grid.rsc";

#[derive(Debug, Clone)]
pub class GridRow<K> {
    pub(crate) cellules: Vec<TableCell>,
    pub(crate) cle: Option<K>,
    pub(crate) style: RowStyle,
    pub(crate) fond: Option<Color>,
    pub(crate) gras: bool,
    pub(crate) encre: Option<Color>,
    pub(crate) choisie: bool,

    pub(crate) fn new() -> Self {
        GridRow { cellules: vec![], cle: None, style: RowStyle::Normal, fond: None, gras: false, encre: None, choisie: false }
    }

    fn pousser(&mut self, c: Contenu) -> &mut TableCell {
        self.cellules.push(TableCell::new(c));
        self.cellules.last_mut().unwrap()
    }

    /// Un texte, sur une ligne, coupe avec « … » s'il depasse sa place.
    pub fn text(&mut self, t: impl Into<String>) -> &mut TableCell {
        self.pousser(Contenu::Texte(t.into()))
    }

    /// Une pastille ronde de couleur.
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

    /// La cle de la ligne, rendue par le clic (`GridClick::key`). Sans cle,
    /// la ligne n'est pas cliquable (pas de survol).
    pub fn key(&mut self, key: K) -> &mut Self {
        self.cle = Some(key);
        self
    }

    /// Le style de la ligne : `Normal` (par defaut), `Title` (un titre de
    /// groupe : gras, fond plus clair), `Total` (gras, fond plus clair encore).
    pub fn style(&mut self, style: RowStyle) -> &mut Self {
        self.style = style;
        self
    }

    /// Un fond a soi (au lieu de celui du style). La ligne choisie reste
    /// surlignee.
    pub fn background(&mut self, color: Color) -> &mut Self {
        self.fond = Some(color);
        self
    }

    /// Toute la ligne en gras.
    pub fn bold(&mut self) -> &mut Self {
        self.gras = true;
        self
    }

    /// La couleur du texte de la ligne (une cellule garde la sienne : `TableCell::color`).
    pub fn color(&mut self, color: Color) -> &mut Self {
        self.encre = Some(color);
        self
    }

    /// La ligne choisie : surlignee (aussi par `Grid::select` avec sa cle).
    pub fn selected(&mut self, selected: bool) -> &mut Self {
        self.choisie = selected;
        self
    }
}
