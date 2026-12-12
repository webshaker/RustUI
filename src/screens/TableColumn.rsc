//! `TableColumn` : une colonne d'une grille (`Panel::add_grid`) : son
//! titre, sa largeur, l'alignement de ses cellules.

use iced::alignment::Horizontal;

/// La largeur d'une colonne.
#[derive(Debug, Clone, Copy, PartialEq)]
pub(crate) enum Largeur {
    /// En pixels.
    Fixe(f32),
    /// Une part de la place qui reste (`part`), jamais moins de `min` pixels.
    Part { part: u16, min: f32 },
}

/// Une colonne : par defaut, une part de la place qui reste, 60 px au moins,
/// alignee a gauche.
#[derive(Debug, Clone)]
pub class TableColumn {
    pub(crate) titre: String,
    pub(crate) largeur: Largeur,
    pub(crate) align: Horizontal,
    /// Le nombre de colonnes que le titre couvre, celle-ci comprise.
    pub(crate) titre_couvre: usize,
    /// L'alignement du titre, s'il n'est pas celui des cellules.
    pub(crate) titre_align: Option<Horizontal>,

    pub fn new(title: impl Into<String>) -> Self {
        TableColumn { titre: title.into(), largeur: Largeur::Part { part: 1, min: 60.0 }, align: Horizontal::Left, titre_couvre: 1, titre_align: None }
    }

    /// Largeur fixe, en pixels.
    pub fn width(mut self, pixels: f32) -> Self {
        self.largeur = Largeur::Fixe(pixels.max(0.0));
        self
    }

    /// Une part de la place qui reste (le defaut) : `fill()` vaut `portion(1)`.
    pub fn fill(self) -> Self {
        self.portion(1)
    }

    /// `n` parts de la place qui reste (2 : deux fois plus large qu'une colonne `fill`).
    pub fn portion(mut self, n: u16) -> Self {
        let min = match self.largeur {
            Largeur::Part { min, .. } => min,
            Largeur::Fixe(_) => 60.0,
        };
        self.largeur = Largeur::Part { part: n.max(1), min };
        self
    }

    /// Largeur minimale d'une colonne a parts, en pixels (60 par defaut) :
    /// en dessous, le tableau defile de cote.
    pub fn min_width(mut self, pixels: f32) -> Self {
        if let Largeur::Part { part, .. } = self.largeur {
            self.largeur = Largeur::Part { part, min: pixels.max(0.0) };
        }
        self
    }

    /// Cellules (et titre) alignees a droite : pour des nombres.
    pub fn right(mut self) -> Self {
        self.align = Horizontal::Right;
        self
    }

    /// Cellules (et titre) centrees.
    pub fn center(mut self) -> Self {
        self.align = Horizontal::Center;
        self
    }

    /// Le titre couvre `n` colonnes : celle-ci et les suivantes, dont le
    /// titre est ignore (au plus jusqu'a la derniere ; 1 par defaut). Les
    /// cellules, les largeurs et `GridClick::column` ne changent pas.
    ///
    /// ```ignore
    /// // « Plateau » au-dessus d'une case a cocher et d'un numero.
    /// let colonnes = [
    ///     TableColumn::new("Plateau").width(24.0).center().title_span(2).title_left(),
    ///     TableColumn::new("").width(32.0).right(),
    ///     TableColumn::new("Piece"),
    /// ];
    /// ```
    pub fn title_span(mut self, n: usize) -> Self {
        self.titre_couvre = n.max(1);
        self
    }

    /// Le titre a gauche, quel que soit l'alignement des cellules.
    pub fn title_left(mut self) -> Self {
        self.titre_align = Some(Horizontal::Left);
        self
    }

    /// Le titre centre, quel que soit l'alignement des cellules.
    pub fn title_center(mut self) -> Self {
        self.titre_align = Some(Horizontal::Center);
        self
    }

    /// Le titre a droite, quel que soit l'alignement des cellules.
    pub fn title_right(mut self) -> Self {
        self.titre_align = Some(Horizontal::Right);
        self
    }
}
