//! `Corner` : un coin d'une vue 3D ou 2D, ou poser des elements
//! (`Panel::add_overlay`).

/// Un coin d'une vue.
#[cfg(any(feature = "view3d", feature = "view2d"))]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Corner {
    /// Sous la legende de la vue 3D (`View3d::set_caption`), s'il y en a une.
    TopLeft,
    /// A gauche des icones de la vue 3D (fond, style de rendu), s'il y en a.
    TopRight,
    /// Au-dessus de l'echelle graphique de la vue 2D, si elle est montree.
    BottomLeft,
    /// Au-dessus du compteur du lancer de rayons, s'il est montre.
    BottomRight,
}
