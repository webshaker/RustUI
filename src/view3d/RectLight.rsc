//! Une lumiere rectangulaire des rendus traces (`RayTraced`, `RayTracedRt`) :
//! un bandeau de LED, un panneau. Elle se voit (dans l'image, les miroirs,
//! les reflets) et eclaire, avec des ombres douces. Rien dans les autres
//! styles.

/// Designe une lumiere d'une `View3d` (`View3d::add_light`).
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct LightId(pub u64);

/// Une lumiere rectangulaire, dans la scene. Elle eclaire et se voit du cote
/// de `half_u` x `half_v` (produit vectoriel, regle de la main droite) : pour
/// un plafonnier tourne vers le bas, `half_u` sur +Y et `half_v` sur +X.
/// L'autre cote est invisible (`two_sided` : les deux cotes eclairent). Elle
/// arrete le regard et les reflets, mais ne porte pas d'ombre sous le soleil,
/// et la coupe ne la coupe pas.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq)]
pub class RectLight {
    pub center: [f32; 3],
    /// Du centre au milieu d'un cote.
    pub half_u: [f32; 3],
    /// Du centre au milieu du cote voisin.
    pub half_v: [f32; 3],
    /// sRGB, de 0 a 1.
    pub color: [f32; 3],
    /// La luminosite de sa surface (a l'image, avant `set_exposure`) : une
    /// feuille blanche sous le soleil par defaut est a environ 0,9. Ce
    /// qu'elle eclaire croit aussi avec sa taille et sa proximite ; l'unite
    /// de la scene (mm ou m) n'y change rien.
    pub intensity: f32,
    pub two_sided: bool,
}

#[cfg(feature = "view3d")]
impl Default for RectLight {
    /// Un carre de cote 1 a l'origine, blanc, tourne vers le bas.
    fn default() -> Self {
        RectLight { center: [0.0; 3], half_u: [0.0, 0.5, 0.0], half_v: [0.5, 0.0, 0.0], color: [1.0; 3], intensity: 10.0, two_sided: false }
    }
}
