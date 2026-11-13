//! La camera d'une `View2d` : le point du plan au centre de la vue et
//! l'echelle (pixels par millimetre). Y vers le haut. Ce ne sont que des
//! nombres (`Copy`) : l'application la garde dans son document.

/// Bornes de l'echelle, en pixels par millimetre.
#[cfg(feature = "view2d")]
const ECHELLE_MIN: f64 = 1e-6;
#[cfg(feature = "view2d")]
const ECHELLE_MAX: f64 = 1e6;

#[cfg(feature = "view2d")]
#[derive(Debug, Clone, Copy, PartialEq)]
pub class Camera2d {
    /// Le point du plan (mm) au centre de la vue.
    pub center: [f64; 2],
    /// Pixels par millimetre.
    pub scale: f64,

    pub fn new() -> Self {
        Camera2d { center: [0.0, 0.0], scale: 4.0 }
    }

    /// La taille d'un pixel, en millimetres.
    pub fn pixel_size(&self) -> f64 {
        1.0 / self.scale
    }

    /// Le point du plan sous le pixel (`x`, `y`) d'une vue `width` x `height`.
    pub fn to_world(&self, x: f32, y: f32, width: f32, height: f32) -> [f64; 2] {
        [
            self.center[0] + (x as f64 - width as f64 * 0.5) / self.scale,
            self.center[1] - (y as f64 - height as f64 * 0.5) / self.scale,
        ]
    }

    /// Le pixel d'un point du plan, dans une vue `width` x `height`.
    pub fn to_screen(&self, p: [f64; 2], width: f32, height: f32) -> [f64; 2] {
        [
            width as f64 * 0.5 + (p[0] - self.center[0]) * self.scale,
            height as f64 * 0.5 - (p[1] - self.center[1]) * self.scale,
        ]
    }

    /// Zoome d'un `facteur` (> 1 : on se rapproche), `vers` restant sous le meme pixel.
    pub fn zoomed(&self, vers: [f64; 2], facteur: f64) -> Camera2d {
        let scale = (self.scale * facteur).clamp(ECHELLE_MIN, ECHELLE_MAX);
        let f = self.scale / scale;
        Camera2d { center: [vers[0] + (self.center[0] - vers[0]) * f, vers[1] + (self.center[1] - vers[1]) * f], scale }
    }

    /// Fait glisser le plan de (`dx`, `dy`) pixels avec la souris.
    pub fn panned(&self, dx: f32, dy: f32) -> Camera2d {
        Camera2d { center: [self.center[0] - dx as f64 / self.scale, self.center[1] + dy as f64 / self.scale], scale: self.scale }
    }

    /// La camera qui montre la boite (`min`, `max`) entiere dans une vue
    /// `width` x `height`, avec une marge de 5 % de chaque cote.
    pub fn fitted(min: [f64; 2], max: [f64; 2], width: f32, height: f32) -> Camera2d {
        let (l, h) = ((max[0] - min[0]).abs().max(1e-9), (max[1] - min[1]).abs().max(1e-9));
        let scale = (width.max(1.0) as f64 / l).min(height.max(1.0) as f64 / h) * 0.9;
        Camera2d { center: [(min[0] + max[0]) * 0.5, (min[1] + max[1]) * 0.5], scale: scale.clamp(ECHELLE_MIN, ECHELLE_MAX) }
    }
}

#[cfg(feature = "view2d")]
impl Default for Camera2d {
    fn default() -> Self {
        Self::new()
    }
}
