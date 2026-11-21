//! La camera d'une `View3d` : orbitale, axe Z vers le haut (comme les fichiers
//! STL / 3MF). Elle n'est que des nombres (`Copy`) : l'application la garde
//! dans son document, l'enregistre et la remet comme elle veut.
//!
//! Les gestes (orbite autour du point sous le curseur, deplacement, zoom vers
//! le curseur) rendent une nouvelle camera calculee depuis celle du debut du
//! geste : rien ne derive au fil des evenements.

#[cfg(feature = "view3d")]
use glam::{Mat4, Quat, Vec3};

#[cfg(feature = "view3d")]
use super::StdView;

/// Degres de rotation par pixel de glisse.
#[cfg(feature = "view3d")]
const DEGRES_PAR_PIXEL: f32 = 0.4;

/// Camera orbitale ; angles en degres.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq)]
pub class Camera {
    /// Le point vise.
    pub target: [f32; 3],
    /// Distance de l'oeil au point vise (en orthographique, elle donne l'echelle).
    pub distance: f32,
    /// Ou est l'oeil, vu du point vise, autour de Z : 0 sur +X, -90 sur -Y (devant).
    pub yaw: f32,
    /// Hauteur de l'oeil : 0 a l'horizontale, 90 au-dessus, -90 en dessous.
    pub pitch: f32,
    /// Ouverture verticale, en degres.
    pub fov: f32,
    /// Projection orthographique (sans perspective).
    pub ortho: bool,

    pub fn new() -> Self {
        Self { target: [0.0; 3], distance: 10.0, yaw: -60.0, pitch: 25.0, fov: 35.0, ortho: false }
    }

    /// La position de l'oeil.
    pub fn eye(&self) -> [f32; 3] {
        self.oeil().into()
    }

    pub(crate) fn cible(&self) -> Vec3 {
        Vec3::from(self.target)
    }

    /// Du point vise vers l'oeil.
    pub(crate) fn dir(&self) -> Vec3 {
        let (y, p) = (self.yaw.to_radians(), self.pitch.to_radians());
        Vec3::new(p.cos() * y.cos(), p.cos() * y.sin(), p.sin())
    }

    pub(crate) fn oeil(&self) -> Vec3 {
        self.cible() + self.dir() * self.distance
    }

    /// Vers le soleil des rendus `Shadowed` et `RayTraced` : derriere l'epaule
    /// gauche de l'observateur, a 50 degres au-dessus de l'horizon (les ombres
    /// tombent en arriere, a droite).
    pub(crate) fn soleil(&self) -> Vec3 {
        let plat = |v: Vec3| Vec3::new(v.x, v.y, 0.0).normalize_or_zero();
        let mut horizontal = plat(-self.avant()) * 0.55 + plat(-self.droite()) * 0.85;
        if horizontal.length_squared() < 1e-6 {
            horizontal = plat(-self.haut()) * 0.55 + plat(-self.droite()) * 0.85;
        }
        let (e, ze) = (50f32.to_radians().cos(), 50f32.to_radians().sin());
        let horizontal = if horizontal.normalize_or_zero() == Vec3::ZERO { Vec3::X } else { horizontal.normalize() };
        (horizontal * e + Vec3::Z * ze).normalize()
    }

    /// La direction du regard.
    pub(crate) fn avant(&self) -> Vec3 {
        -self.dir()
    }

    /// Le haut de l'image (defini meme a la verticale : vue de dessus, de dessous).
    pub(crate) fn haut(&self) -> Vec3 {
        let (y, p) = (self.yaw.to_radians(), self.pitch.to_radians());
        Vec3::new(-p.sin() * y.cos(), -p.sin() * y.sin(), p.cos())
    }

    /// La droite de l'image.
    pub(crate) fn droite(&self) -> Vec3 {
        self.avant().cross(self.haut())
    }

    /// Demi-hauteur vue a la distance du point vise (l'echelle en orthographique).
    pub(crate) fn demi_hauteur(&self) -> f32 {
        self.distance * (self.fov.to_radians() * 0.5).tan()
    }

    pub(crate) fn vue(&self) -> Mat4 {
        Mat4::look_at_rh(self.oeil(), self.cible(), self.haut())
    }

    /// Projection pour une image de rapport `aspect` (largeur / hauteur), la
    /// scene tenant dans la sphere (`centre`, `rayon`). En Z inverse : le plan
    /// proche a la profondeur 1, le lointain 0 (avec une profondeur en flottants,
    /// la precision est presque la meme partout, meme de tres pres).
    pub(crate) fn projection(&self, aspect: f32, centre: Vec3, rayon: f32) -> Mat4 {
        let (pres, loin) = self.plans(centre, rayon);
        if self.ortho {
            let h = self.demi_hauteur();
            Mat4::orthographic_rh(-h * aspect, h * aspect, -h, h, loin, pres)
        } else {
            Mat4::perspective_rh(self.fov.to_radians(), aspect, loin, pres)
        }
    }

    /// Les plans proche et lointain (profondeurs le long du regard) de `projection`.
    pub(crate) fn plans(&self, centre: Vec3, rayon: f32) -> (f32, f32) {
        let dc = (self.oeil() - centre).length();
        let marge = self.distance * 0.01 + 1e-4;
        let loin = dc + 2.0 * rayon + marge;
        if self.ortho { (dc - 2.0 * rayon - marge, loin) } else { ((dc - 2.0 * rayon).max(loin * 1e-6).max(1e-7), loin) }
    }

    /// Le rayon qui passe par le pixel (`x`, `y`) d'une image `l` x `h` :
    /// (origine, direction unitaire). En orthographique, l'origine recule de
    /// `recul` pour voir aussi ce qui est derriere l'oeil.
    pub(crate) fn rayon(&self, x: f32, y: f32, l: f32, h: f32, recul: f32) -> (Vec3, Vec3) {
        let (nx, ny) = (2.0 * x / l.max(1.0) - 1.0, 1.0 - 2.0 * y / h.max(1.0));
        let aspect = l.max(1.0) / h.max(1.0);
        if self.ortho {
            let hh = self.demi_hauteur();
            let o = self.oeil() + self.droite() * nx * hh * aspect + self.haut() * ny * hh - self.avant() * recul;
            (o, self.avant())
        } else {
            let t = (self.fov.to_radians() * 0.5).tan();
            (self.oeil(), (self.avant() + self.droite() * nx * t * aspect + self.haut() * ny * t).normalize())
        }
    }

    /// Oriente vers une vue standard (sans cadrer).
    pub(crate) fn orienter(&mut self, v: StdView) {
        let (yaw, pitch) = match v {
            StdView::Iso => (-45.0, 35.264),
            StdView::Front => (-90.0, 0.0),
            StdView::Back => (90.0, 0.0),
            StdView::Left => (180.0, 0.0),
            StdView::Right => (0.0, 0.0),
            StdView::Top => (-90.0, 90.0),
            StdView::Bottom => (-90.0, -90.0),
        };
        self.yaw = yaw;
        self.pitch = pitch;
    }

    /// Vise le centre de la boite (`mn`, `mx`) et recule juste assez pour la
    /// voir entiere dans une image de rapport `aspect`.
    pub(crate) fn cadrer(&mut self, mn: Vec3, mx: Vec3, aspect: f32) {
        let centre = (mn + mx) * 0.5;
        self.target = centre.into();
        let aspect = aspect.max(1e-3);
        let tan = (self.fov.to_radians() * 0.5).tan();
        if self.ortho {
            // Au plus juste : la boite projetee sur le plan de l'image.
            let (droite, haut) = (self.droite(), self.haut());
            let (mut ex, mut ey) = (0.0f32, 0.0f32);
            for k in 0..8 {
                let c = Vec3::new(
                    if k & 1 == 0 { mn.x } else { mx.x },
                    if k & 2 == 0 { mn.y } else { mx.y },
                    if k & 4 == 0 { mn.z } else { mx.z },
                ) - centre;
                ex = ex.max(c.dot(droite).abs());
                ey = ey.max(c.dot(haut).abs());
            }
            let hh = ey.max(ex / aspect).max(1e-6) * 1.08;
            self.distance = hh / tan;
        } else {
            let r = ((mx - mn).length() * 0.5).max(1e-6);
            let demi_angle = tan.min(tan * aspect).atan();
            self.distance = r / demi_angle.sin() * 1.02;
        }
    }

    /// Tourne la camera de (`dx`, `dy`) pixels autour de `pivot`, qui reste en place.
    pub(crate) fn orbiter(&self, pivot: Vec3, dx: f32, dy: f32) -> Camera {
        let dyaw = -dx * DEGRES_PAR_PIXEL;
        let pitch = (self.pitch + dy * DEGRES_PAR_PIXEL).clamp(-90.0, 90.0);
        let dp = pitch - self.pitch;
        let y = self.yaw.to_radians();
        // Axe horizontal autour duquel tourner monte l'oeil.
        let axe = Vec3::new(y.sin(), -y.cos(), 0.0);
        let q = Quat::from_rotation_z(dyaw.to_radians()) * Quat::from_axis_angle(axe, dp.to_radians());
        let mut c = *self;
        c.target = (pivot + q * (self.cible() - pivot)).into();
        c.yaw = (self.yaw + dyaw + 180.0).rem_euclid(360.0) - 180.0;
        c.pitch = pitch;
        c
    }

    /// Fait glisser la scene de (`dx`, `dy`) pixels : `pivot` suit le curseur
    /// (`hauteur` : hauteur de l'image en pixels).
    pub(crate) fn deplacer(&self, pivot: Vec3, dx: f32, dy: f32, hauteur: f32) -> Camera {
        let echelle = if self.ortho {
            2.0 * self.demi_hauteur() / hauteur.max(1.0)
        } else {
            let profondeur = (pivot - self.oeil()).dot(self.avant()).max(self.distance * 0.01);
            2.0 * profondeur * (self.fov.to_radians() * 0.5).tan() / hauteur.max(1.0)
        };
        let mut c = *self;
        c.target = (self.cible() - self.droite() * dx * echelle + self.haut() * dy * echelle).into();
        c
    }

    /// Rapproche (`facteur` < 1) ou eloigne la camera, `vers` restant en place a l'ecran.
    pub(crate) fn zoomer(&self, vers: Vec3, facteur: f32) -> Camera {
        let mut c = *self;
        c.target = (vers + (self.cible() - vers) * facteur).into();
        c.distance = (self.distance * facteur).max(1e-5);
        c
    }

    /// Amene `p` au centre de l'image sans tourner ni changer l'echelle : il
    /// devient le point vise (l'oeil glisse dans son plan).
    pub(crate) fn recentrer(&self, p: Vec3) -> Camera {
        let mut c = *self;
        let avant = self.avant();
        let profondeur = (p - self.oeil()).dot(avant);
        if self.ortho || profondeur <= self.distance * 1e-3 {
            // Seulement le decalage dans le plan de l'image.
            let d = p - self.cible();
            c.target = (self.cible() + d - avant * d.dot(avant)).into();
        } else {
            c.target = p.into();
            c.distance = profondeur;
        }
        c
    }
}

#[cfg(feature = "view3d")]
impl Default for Camera {
    fn default() -> Self {
        Self::new()
    }
}
