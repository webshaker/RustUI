//! Une vue 2D vectorielle (option `view2d`) : un plan infini en millimetres,
//! Y vers le haut, des formes (polygones a trous) et, par-dessus, des traits,
//! des arcs et des reperes que l'on redessine sans toucher aux formes. Ce ne
//! sont que des donnees : elles vivent dans le document de l'application,
//! `Panel::add_view2d` les affiche. L'API suit celle de la `View3d`.
//!
//! ```ignore
//! let mut vue = View2d::new();
//! vue.set_shapes(vec![Shape { id: 1, contours: vec![carre], fill: [0.3, 0.5, 0.8, 1.0], ..Default::default() }]);
//! vue.fit_all();
//! ```
//!
//! Couleurs : sRGB, de 0 a 1. Angles : radians, sens trigonometrique depuis +X.

#[cfg(feature = "view2d")]
use std::sync::Arc;
#[cfg(feature = "view2d")]
use std::sync::atomic::{AtomicU64, Ordering};

#[cfg(feature = "view2d")]
use super::Camera2d;

/// Ce qui est a l'interieur d'une forme a plusieurs contours.
#[cfg(feature = "view2d")]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum FillRule {
    /// Pair-impair : un contour dans un autre fait un trou, quel que soit son sens.
    #[default]
    EvenOdd,
    /// Non nul : un trou doit tourner dans l'autre sens.
    NonZero,
}

/// Une forme : des contours fermes (le dernier point rejoint le premier), un
/// remplissage et un contour.
#[cfg(feature = "view2d")]
#[derive(Debug, Clone, PartialEq)]
pub struct Shape {
    /// Rendu par `pick` (`Hit::shape`).
    pub id: u64,
    /// En millimetres.
    pub contours: Vec<Vec<[f64; 2]>>,
    pub rule: FillRule,
    /// RGBA ; alpha 0 : pas de remplissage.
    pub fill: [f32; 4],
    pub stroke: [f32; 4],
    /// Epaisseur du contour en pixels, a tout zoom ; 0 : pas de contour.
    pub stroke_width: f32,
    /// Peut etre designee a la souris.
    pub pickable: bool,
}

#[cfg(feature = "view2d")]
impl Default for Shape {
    fn default() -> Self {
        Shape {
            id: 0,
            contours: vec![],
            rule: FillRule::EvenOdd,
            fill: [0.55, 0.62, 0.72, 1.0],
            stroke: [0.9, 0.9, 0.9, 1.0],
            stroke_width: 1.0,
            pickable: true,
        }
    }
}

/// Le dessin d'un trait ou d'un arc par-dessus.
#[cfg(feature = "view2d")]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum OverlayStyle {
    #[default]
    Solid,
    Dashed,
}

/// Une ligne brisee par-dessus les formes (guide, cadre de selection, forme
/// en cours de trace), en millimetres.
#[cfg(feature = "view2d")]
#[derive(Debug, Clone, PartialEq)]
pub struct OverlayLine {
    pub points: Vec<[f64; 2]>,
    /// Le dernier point rejoint le premier.
    pub closed: bool,
    pub color: [f32; 4],
    /// En pixels.
    pub width: f32,
    pub style: OverlayStyle,
}

#[cfg(feature = "view2d")]
impl OverlayLine {
    /// Un segment plein d'un pixel.
    pub fn segment(a: [f64; 2], b: [f64; 2], color: [f32; 4]) -> Self {
        OverlayLine { points: vec![a, b], color, ..Default::default() }
    }
}

#[cfg(feature = "view2d")]
impl Default for OverlayLine {
    fn default() -> Self {
        OverlayLine { points: vec![], closed: false, color: [1.0, 1.0, 1.0, 1.0], width: 1.0, style: OverlayStyle::Solid }
    }
}

/// Un arc (ou un cercle) par-dessus, de rayon fixe a l'ecran : le rapporteur.
#[cfg(feature = "view2d")]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct OverlayArc {
    /// En millimetres.
    pub center: [f64; 2],
    pub radius_px: f32,
    /// Debut, en radians depuis +X, sens trigonometrique.
    pub start: f64,
    /// Ouverture, en radians (negative : sens horaire) ; 2 pi ou plus : un cercle.
    pub sweep: f64,
    pub color: [f32; 4],
    /// En pixels.
    pub width: f32,
    pub style: OverlayStyle,
}

#[cfg(feature = "view2d")]
impl Default for OverlayArc {
    fn default() -> Self {
        OverlayArc { center: [0.0; 2], radius_px: 40.0, start: 0.0, sweep: std::f64::consts::TAU, color: [1.0, 1.0, 1.0, 1.0], width: 1.0, style: OverlayStyle::Solid }
    }
}

/// La forme d'un repere.
#[cfg(feature = "view2d")]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum MarkerShape {
    #[default]
    Square,
    Circle,
}

/// Un repere (une poignee) : un carre ou un rond plein de taille fixe a
/// l'ecran, avec un liseré sombre, devant tout. Designe avant les formes.
#[cfg(feature = "view2d")]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Marker {
    /// En millimetres.
    pub position: [f64; 2],
    /// Cote (ou diametre), en pixels.
    pub size_px: f32,
    pub color: [f32; 4],
    pub shape: MarkerShape,
    /// Rendu dans `Hit::marker`.
    pub tag: u64,
}

#[cfg(feature = "view2d")]
impl Default for Marker {
    fn default() -> Self {
        Marker { position: [0.0; 2], size_px: 8.0, color: [1.0, 1.0, 1.0, 1.0], shape: MarkerShape::Square, tag: 0 }
    }
}

/// Le curseur de la souris sur la vue, choisi par l'application pour son
/// outil (`View2d::set_cursor`). Le deplacement de la vue garde le sien.
#[cfg(feature = "view2d")]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum Cursor {
    /// La fleche.
    #[default]
    Default,
    Crosshair,
    /// La main ouverte.
    Hand,
    /// La main qui pointe (un lien).
    Pointer,
    /// Les quatre fleches.
    Move,
}

/// Les etapes d'un glisser (`View2dEvent::Drag`).
#[cfg(feature = "view2d")]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DragPhase {
    Start,
    Move,
    End,
    Cancel,
}

/// Ce qui est sous le curseur : un repere (designe avant tout) et/ou la
/// forme du dessus.
#[cfg(feature = "view2d")]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Hit {
    /// `Shape::id` de la forme du dessus sous le curseur.
    pub shape: Option<u64>,
    /// `Marker::tag` du repere le plus proche du curseur.
    pub marker: Option<u64>,
}

/// Ce qui arrive dans une vue affichee (`Panel::add_view2d`). `point` : sous
/// le curseur, en millimetres ; `x`, `y` : en pixels dans la vue.
#[cfg(feature = "view2d")]
#[derive(Debug, Clone, PartialEq)]
pub enum View2dEvent {
    /// Le bouton gauche s'enfonce. Hors `around_actions`.
    Pressed { hit: Option<Hit>, point: [f64; 2], x: f32, y: f32, modifiers: iced::keyboard::Modifiers },
    /// Un clic sans glisser (gauche, ou droit pour un menu contextuel). Passe
    /// par `Window::around_actions`, comme toute action.
    Picked { hit: Option<Hit>, point: [f64; 2], button: iced::mouse::Button, modifiers: iced::keyboard::Modifiers },
    /// Le second clic gauche d'un double clic, a la place de son `Picked`.
    /// Par `around_actions`.
    DoubleClicked { hit: Option<Hit>, point: [f64; 2], modifiers: iced::keyboard::Modifiers },
    /// Glisser a gauche : `Start` une fois le curseur parti de plus de 3
    /// pixels, puis `Move`, et `End` au lacher (seul a passer par
    /// `around_actions`) ou `Cancel` (Echap, puis rien au lacher).
    /// `start_hit`, `start` : a l'appui ; `point`, `x`, `y` : maintenant.
    Drag { phase: DragPhase, start_hit: Option<Hit>, start: [f64; 2], point: [f64; 2], x: f32, y: f32, modifiers: iced::keyboard::Modifiers },
    /// Le curseur bouge sur la vue sans glisser (`set_pointer_events`). Hors
    /// `around_actions`.
    Pointer { point: [f64; 2], x: f32, y: f32, hit: Option<Hit> },
    /// Ce qui est sous le curseur change (`set_hover_events`). Hors `around_actions`.
    Hovered(Option<Hit>),
    /// Fin d'un deplacement ou d'un zoom de la vue. Hors `around_actions`.
    CameraChanged(Camera2d),
    /// Une touche, curseur sur la vue (`set_key_events`). Hors `around_actions`.
    Key { key: iced::keyboard::Key, modifiers: iced::keyboard::Modifiers, pressed: bool },
    /// Ctrl, Maj, Alt ou Logo enfonce ou relache, curseur sur la vue
    /// (`set_key_events`), sans clic : l'etat complet des touches. Les
    /// raccourcis Alt+touche restent a la fenetre. Hors `around_actions`.
    ModifiersChanged(iced::keyboard::Modifiers),
}

#[cfg(feature = "view2d")]
static PROCHAINE_VERSION: AtomicU64 = AtomicU64::new(1);

/// Le plan, ses formes, ce qui est dessine par-dessus, et sa camera.
#[cfg(feature = "view2d")]
#[derive(Debug, Clone)]
pub class View2d {
    pub(crate) formes: Arc<Vec<Shape>>,
    /// Change avec les formes : l'affichage les redessine.
    pub(crate) version: u64,
    pub(crate) lignes: Arc<Vec<OverlayLine>>,
    pub(crate) arcs: Arc<Vec<OverlayArc>>,
    pub(crate) reperes: Arc<Vec<Marker>>,
    pub(crate) camera: Camera2d,
    /// Une boite a cadrer des que la taille de la vue est connue.
    pub(crate) cadrage: Option<([f64; 2], [f64; 2])>,
    pub(crate) grille: bool,
    pub(crate) axes: bool,
    pub(crate) barre: bool,
    pub(crate) fond: [f32; 4],
    pub(crate) survol: bool,
    pub(crate) pointeur: bool,
    pub(crate) cles_navigation: bool,
    pub(crate) cles_application: bool,
    /// Augmente a chaque `claim_keys` : le widget reprend alors les touches.
    pub(crate) reprise_cles: u64,
    pub(crate) curseur: Cursor,
    pub(crate) tolerance: f32,

    pub fn new() -> Self {
        View2d {
            formes: Arc::new(vec![]),
            version: PROCHAINE_VERSION.fetch_add(1, Ordering::Relaxed),
            lignes: Arc::new(vec![]),
            arcs: Arc::new(vec![]),
            reperes: Arc::new(vec![]),
            camera: Camera2d::new(),
            cadrage: None,
            grille: true,
            axes: true,
            barre: true,
            fond: [0.12, 0.12, 0.13, 1.0],
            survol: true,
            pointeur: false,
            cles_navigation: true,
            cles_application: false,
            reprise_cles: 0,
            curseur: Cursor::Default,
            tolerance: 3.0,
        }
    }

    /// Les formes, dessinees dans l'ordre (la derniere par-dessus).
    pub fn set_shapes(&mut self, shapes: Vec<Shape>) {
        self.formes = Arc::new(shapes);
        self.version = PROCHAINE_VERSION.fetch_add(1, Ordering::Relaxed);
    }

    pub fn shapes(&self) -> &[Shape] {
        &self.formes
    }

    /// Les lignes par-dessus les formes, remplacant les precedentes.
    pub fn set_overlay_lines(&mut self, lines: Vec<OverlayLine>) {
        self.lignes = Arc::new(lines);
    }

    /// Les arcs par-dessus les formes, remplacant les precedents.
    pub fn set_overlay_arcs(&mut self, arcs: Vec<OverlayArc>) {
        self.arcs = Arc::new(arcs);
    }

    /// Les reperes (poignees), devant tout, remplacant les precedents.
    pub fn set_markers(&mut self, markers: Vec<Marker>) {
        self.reperes = Arc::new(markers);
    }

    pub fn markers(&self) -> &[Marker] {
        &self.reperes
    }

    /// La grille adaptative (pas de 1, 5 ou 10 a une puissance de 10 pres,
    /// selon le zoom ; lignes majeures tous les 10 pas). Oui par defaut.
    pub fn show_grid(&mut self, show: bool) {
        self.grille = show;
    }

    /// Les axes X (rouge) et Y (vert), infinis : fonces du cote positif,
    /// pales du cote negatif. Oui par defaut.
    pub fn show_axes(&mut self, show: bool) {
        self.axes = show;
    }

    /// L'echelle graphique, en bas a gauche (comme sur une carte) : une regle
    /// d'une longueur ronde (1, 2 ou 5 x 10^k mm, 80 a 200 pixels) et sa
    /// longueur ecrite au-dessus. Oui par defaut.
    pub fn show_scale_bar(&mut self, show: bool) {
        self.barre = show;
    }

    /// Le pas de la grille (mineur), en mm, au zoom courant.
    pub fn grid_step(&self) -> f64 {
        super::pas_de_grille(self.camera.scale).0
    }

    pub fn set_background(&mut self, color: [f32; 4]) {
        self.fond = color;
    }

    pub fn camera(&self) -> Camera2d {
        self.camera
    }

    /// Place la camera (annule un cadrage en attente).
    pub fn set_camera(&mut self, camera: Camera2d) {
        self.camera = camera;
        self.cadrage = None;
    }

    /// Cadre la boite (`min`, `max`, en mm) des que la vue connait sa taille
    /// (au prochain affichage ; la camera est rangee au premier geste).
    pub fn fit_box(&mut self, min: [f64; 2], max: [f64; 2]) {
        self.cadrage = Some((min, max));
    }

    /// Cadre toutes les formes (rien s'il n'y en a pas).
    pub fn fit_all(&mut self) {
        if let Some((a, b)) = self.bounds() {
            self.fit_box(a, b);
        }
    }

    /// Cadre la boite tout de suite, pour une vue de `width` x `height` pixels.
    pub fn fit_box_in(&mut self, min: [f64; 2], max: [f64; 2], width: f32, height: f32) {
        self.set_camera(Camera2d::fitted(min, max, width, height));
    }

    /// La boite (min, max) de toutes les formes.
    pub fn bounds(&self) -> Option<([f64; 2], [f64; 2])> {
        let mut points = self.formes.iter().flat_map(|f| f.contours.iter().flatten());
        let p = *points.next()?;
        Some(points.fold((p, p), |(a, b), q| ([a[0].min(q[0]), a[1].min(q[1])], [b[0].max(q[0]), b[1].max(q[1])])))
    }

    /// La taille d'un pixel en millimetres au zoom courant (pour les
    /// tolerances d'accroche).
    pub fn pixel_size(&self) -> f64 {
        self.camera.pixel_size()
    }

    /// `Hovered` quand ce qui est sous le curseur change. Oui par defaut.
    pub fn set_hover_events(&mut self, on: bool) {
        self.survol = on;
    }

    /// `Pointer` a chaque mouvement du curseur sur la vue. Non par defaut.
    pub fn set_pointer_events(&mut self, on: bool) {
        self.pointeur = on;
    }

    /// Les touches de la vue (Maj + Z : tout cadrer). Oui par defaut ; sans
    /// elles, Maj + Z va a l'application comme les autres touches.
    pub fn set_nav_keys(&mut self, on: bool) {
        self.cles_navigation = on;
    }

    /// `Key` pour les touches enfoncees et relachees, curseur sur la vue,
    /// sans Ctrl, Alt ni Logo (ceux-la restent aux raccourcis de la fenetre),
    /// tant qu'il n'y a pas eu de clic ailleurs depuis le dernier clic dans la
    /// vue. Elles sont capturees. Non par defaut.
    pub fn set_key_events(&mut self, on: bool) {
        self.cles_application = on;
    }

    /// Rend les touches a la vue sans clic dedans (un outil choisi par la
    /// barre d'outils ou un raccourci), jusqu'au prochain clic ailleurs.
    pub fn claim_keys(&mut self) {
        self.reprise_cles += 1;
    }

    /// Le curseur de la souris sur la vue.
    pub fn set_cursor(&mut self, cursor: Cursor) {
        self.curseur = cursor;
    }

    /// A combien de pixels du bord d'une forme ou d'un repere le curseur le
    /// designe encore. 3 par defaut.
    pub fn set_pick_tolerance(&mut self, pixels: f32) {
        self.tolerance = pixels.max(0.0);
    }

    /// La camera pour une vue de `width` x `height` : avec le cadrage en attente.
    pub(crate) fn camera_pour(&self, width: f32, height: f32) -> Camera2d {
        match self.cadrage {
            Some((a, b)) => Camera2d::fitted(a, b, width, height),
            None => self.camera,
        }
    }

    /// Le point du plan sous le pixel (`x`, `y`) d'une vue `width` x `height`.
    pub fn to_world(&self, x: f32, y: f32, width: f32, height: f32) -> [f64; 2] {
        self.camera_pour(width, height).to_world(x, y, width, height)
    }

    /// Le pixel d'un point du plan, dans une vue `width` x `height`.
    pub fn to_screen(&self, p: [f64; 2], width: f32, height: f32) -> [f32; 2] {
        let s = self.camera_pour(width, height).to_screen(p, width, height);
        [s[0] as f32, s[1] as f32]
    }

    /// Ce qui est sous le pixel (`x`, `y`) d'une vue `width` x `height` :
    /// le repere le plus proche (a sa taille plus la tolerance), et la forme
    /// du dessus (dedans si elle est remplie, ou pres de son contour).
    pub fn pick(&self, x: f32, y: f32, width: f32, height: f32) -> Option<Hit> {
        let camera = self.camera_pour(width, height);
        let tolerance = self.tolerance as f64;
        let mut marker = None;
        let mut meilleur = f64::INFINITY;
        for m in self.reperes.iter() {
            let s = camera.to_screen(m.position, width, height);
            let (dx, dy) = ((s[0] - x as f64).abs(), (s[1] - y as f64).abs());
            let ecart = if m.shape == MarkerShape::Circle { dx.hypot(dy) } else { dx.max(dy) };
            if ecart <= m.size_px as f64 * 0.5 + tolerance && ecart < meilleur {
                meilleur = ecart;
                marker = Some(m.tag);
            }
        }
        let p = camera.to_world(x, y, width, height);
        let shape = self.formes.iter().rev().find(|f| f.pickable && touche_forme(f, p, (f.stroke_width as f64 * 0.5 + tolerance) / camera.scale)).map(|f| f.id);
        (marker.is_some() || shape.is_some()).then_some(Hit { shape, marker })
    }
}

#[cfg(feature = "view2d")]
impl Default for View2d {
    fn default() -> Self {
        Self::new()
    }
}

/// `p` est dans la forme (si elle est remplie) ou a moins de `marge` (mm) d'un de ses bords.
#[cfg(feature = "view2d")]
pub(crate) fn touche_forme(f: &Shape, p: [f64; 2], marge: f64) -> bool {
    if f.fill[3] > 0.0 {
        let (enroulement, croisements) = f.contours.iter().fold((0i32, 0u32), |(e, c), contour| {
            let (de, dc) = enroulement(contour, p);
            (e + de, c + dc)
        });
        let dedans = match f.rule {
            FillRule::EvenOdd => croisements % 2 == 1,
            FillRule::NonZero => enroulement != 0,
        };
        if dedans {
            return true;
        }
    }
    f.contours.iter().any(|c| {
        let n = c.len();
        (0..n).any(|i| distance_segment(p, c[i], c[(i + 1) % n]) <= marge)
    })
}

/// Le nombre d'enroulements d'un contour ferme autour de `p`, et le nombre de
/// ses bords que croise la demi-droite partant de `p` vers +X.
#[cfg(feature = "view2d")]
fn enroulement(contour: &[[f64; 2]], p: [f64; 2]) -> (i32, u32) {
    let n = contour.len();
    let (mut e, mut c) = (0, 0);
    for i in 0..n {
        let (a, b) = (contour[i], contour[(i + 1) % n]);
        if (a[1] <= p[1]) != (b[1] <= p[1]) {
            let x = a[0] + (p[1] - a[1]) / (b[1] - a[1]) * (b[0] - a[0]);
            if x > p[0] {
                c += 1;
                e += if b[1] > a[1] { 1 } else { -1 };
            }
        }
    }
    (e, c)
}

#[cfg(feature = "view2d")]
fn distance_segment(p: [f64; 2], a: [f64; 2], b: [f64; 2]) -> f64 {
    let (dx, dy) = (b[0] - a[0], b[1] - a[1]);
    let l2 = dx * dx + dy * dy;
    let t = if l2 > 0.0 { (((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / l2).clamp(0.0, 1.0) } else { 0.0 };
    (p[0] - a[0] - t * dx).hypot(p[1] - a[1] - t * dy)
}
