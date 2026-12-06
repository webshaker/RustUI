//! `TableCell` : une cellule d'une grille (`Panel::add_grid`), a regler
//! ensuite : son style (couleur, fond, gras, italique, souligne, barre,
//! taille), son alignement, les colonnes qu'elle couvre. Ce qui est regle sur
//! la cellule l'emporte sur sa ligne (`GridRow`) ; le reste vient de la ligne.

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
    pub(crate) fond: Option<Color>,
    pub(crate) gras: Option<bool>,
    pub(crate) italique: Option<bool>,
    pub(crate) souligne: Option<bool>,
    pub(crate) barre: Option<bool>,
    pub(crate) taille: Option<u16>,
    /// Le nombre de colonnes couvertes ; 0 : jusqu'a la derniere.
    pub(crate) colonnes: usize,
    /// L'alignement, sinon celui de la colonne (a gauche pour une cellule
    /// fusionnee).
    pub(crate) align: Option<Horizontal>,

    pub(crate) fn new(contenu: Contenu) -> Self {
        TableCell { contenu, couleur: None, fond: None, gras: None, italique: None, souligne: None, barre: None, taille: None, colonnes: 1, align: None }
    }

    /// Couleur du texte (`rust_ui::ORANGE` pour un avertissement).
    pub fn color(&mut self, color: Color) -> &mut Self {
        self.couleur = Some(color);
        self
    }

    /// Un fond a la cellule, par-dessus celui de sa ligne (meme choisie).
    pub fn background(&mut self, color: Color) -> &mut Self {
        self.fond = Some(color);
        self
    }

    /// Texte en gras.
    pub fn bold(&mut self) -> &mut Self {
        self.gras = Some(true);
        self
    }

    /// Texte en italique.
    pub fn italic(&mut self) -> &mut Self {
        self.italique = Some(true);
        self
    }

    /// Texte souligne.
    pub fn underline(&mut self) -> &mut Self {
        self.souligne = Some(true);
        self
    }

    /// Texte barre.
    pub fn strikethrough(&mut self) -> &mut Self {
        self.barre = Some(true);
        self
    }

    /// Texte droit, sans gras, italique, souligne ni barre, quoi que dise la
    /// ligne (une cellule ordinaire dans une ligne de total).
    pub fn regular(&mut self) -> &mut Self {
        self.gras = Some(false);
        self.italique = Some(false);
        self.souligne = Some(false);
        self.barre = Some(false);
        self
    }

    /// Taille du texte, en pixels (12 par defaut ; de 8 a 16 : une ligne fait
    /// 24 pixels).
    pub fn size(&mut self, pixels: u16) -> &mut Self {
        self.taille = Some(pixels.clamp(8, 16));
        self
    }

    /// La cellule couvre `n` colonnes (au moins 1, au plus jusqu'a la
    /// derniere), fusionnees.
    pub fn span(&mut self, n: usize) -> &mut Self {
        self.colonnes = n.max(1);
        self
    }

    /// La cellule couvre toutes les colonnes qui restent, jusqu'au bord droit.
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
}
