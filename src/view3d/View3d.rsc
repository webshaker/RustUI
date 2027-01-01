//! Une vue 3D (option `view3d`) : des maillages places dans une scene, une
//! camera, une coupe. Ce ne sont que des donnees : elles vivent dans le
//! document de l'application (aucune poignee GPU ici), `Panel::add_view3d`
//! les affiche, `render` / `render_sheet` les dessinent hors fenetre.
//!
//! ```ignore
//! let mut vue = View3d::new();
//! let piece = vue.add_mesh(MeshData { positions, indices, ..Default::default() });
//! vue.set_instance(piece, Instance { color: [0.8, 0.5, 0.2, 1.0], ..Default::default() });
//! vue.set_view(StdView::Iso);                     // oriente et cadre
//! vue.render_sheet(1024)?.save_png("vues.png")?;  // Iso, Front, Top, Right
//! ```
//!
//! Repere : Z vers le haut. Couleurs : sRGB, de 0 a 1.

#[cfg(feature = "view3d")]
use std::collections::BTreeMap;
#[cfg(feature = "view3d")]
use std::sync::{Arc, OnceLock};
#[cfg(feature = "view3d")]
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering};

#[cfg(feature = "view3d")]
use glam::{Mat3, Mat4, Vec3};

#[cfg(feature = "view3d")]
use super::{Camera, Gpu, Image, Lens, LightId, RectLight};
#[cfg(feature = "view3d")]
import { ArbreRayons } from "./ArbreRayons.rsc";
#[cfg(feature = "view3d")]
import { confier } from "./Atelier.rsc";
#[cfg(feature = "view3d")]
import { sur_perte } from "./perte.rsc";
#[cfg(feature = "view3d")]
import { Ensemble, Surbrillance } from "./surbrillance.rsc";

/// Designe un maillage d'une `View3d`.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct MeshId(pub u64);

/// Un maillage de triangles. `indices` : trois par triangle, dans `positions`.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Default)]
pub struct MeshData {
    pub positions: Vec<[f32; 3]>,
    pub indices: Vec<u32>,
    /// Une par sommet ; sans elles, chaque triangle est plat.
    pub normals: Option<Vec<[f32; 3]>>,
    /// RGBA par sommet ; un triangle dont un sommet n'est pas opaque est translucide.
    pub colors: Option<Vec<[f32; 4]>>,
}

/// Comment un maillage est dessine.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Style {
    Solid,
    /// Translucide, d'opacite donnee (0 a 1), sans ecrire la profondeur.
    Ghost(f32),
    /// Toutes les aretes, sans les faces.
    Wire,
    Hidden,
}

/// La place et l'aspect d'un maillage.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Instance {
    /// Matrice 4x4 par colonnes (`glam::Mat4::to_cols_array_2d`).
    pub transform: [[f32; 4]; 4],
    /// Teinte : multiplie les couleurs par sommet (blanc par defaut quand il y en a).
    pub color: [f32; 4],
    pub style: Style,
    /// Les aretes vives (angle de plus de 30 degres, ou bord) en trait fin.
    pub edges: bool,
    /// En surbrillance (orange).
    pub highlight: bool,
    /// Peut etre designe a la souris (`Picked`, `Hovered`, `pick`).
    pub pickable: bool,
    /// La coupe ne s'applique pas a ce maillage (reperes, annotations).
    pub ignore_section: bool,
    /// Compte dans l'etendue de la grille (`show_grid`), vrai par defaut ;
    /// faux pour un maillage pose devant la camera (vignettes, reperes) qui
    /// ne doit pas l'agrandir. Le cadrage et la profondeur le comptent toujours.
    pub in_grid: bool,
}

#[cfg(feature = "view3d")]
impl Default for Instance {
    fn default() -> Self {
        Instance {
            transform: Mat4::IDENTITY.to_cols_array_2d(),
            color: [0.72, 0.74, 0.78, 1.0],
            style: Style::Solid,
            edges: true,
            highlight: false,
            pickable: true,
            ignore_section: false,
            in_grid: true,
        }
    }
}

/// Des triangles a surligner par identifiants (`View3d::set_id_highlight`),
/// et leur aspect.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, PartialEq)]
pub struct IdHighlight {
    /// Les maillages ou les chercher.
    pub meshes: Vec<MeshId>,
    /// Les identifiants choisis (`View3d::set_triangle_ids`).
    pub ids: Vec<u32>,
    /// Comme `Instance::color`.
    pub color: [f32; 4],
    /// `Ghost(0.55)` par defaut ; `Solid`, `Wire` aussi (`Hidden` : rien).
    pub style: Style,
    /// Les aretes vives de la partie choisie et son contour (vrai par defaut).
    pub edges: bool,
    /// Comme `Instance::highlight` (vrai par defaut).
    pub highlight: bool,
}

#[cfg(feature = "view3d")]
impl Default for IdHighlight {
    fn default() -> Self {
        IdHighlight { meshes: vec![], ids: vec![], color: [1.0, 0.3, 0.3, 1.0], style: Style::Ghost(0.55), edges: true, highlight: true }
    }
}

/// Un segment de la couche de traits libres.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Line {
    pub a: [f32; 3],
    pub b: [f32; 3],
    pub color: [f32; 4],
}

/// Le dessin d'un trait par-dessus (`View3d::set_overlay_lines`).
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum OverlayStyle {
    /// Plein, devant tout.
    #[default]
    Solid,
    /// En pointille, devant tout.
    Dashed,
    /// Plein la ou il se voit, en pointille la ou le modele le cache.
    HiddenDashed,
    /// Plein la ou il se voit, rien la ou le modele le cache (z-buffer).
    Visible,
}

/// Un trait par-dessus le modele : cadre de la selection, rapporteur, guide
/// d'axe. Hors coupe.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct OverlayLine {
    pub a: [f32; 3],
    pub b: [f32; 3],
    pub color: [f32; 4],
    pub style: OverlayStyle,
    /// Epaisseur en pixels, constante a l'ecran quel que soit le zoom (1 par
    /// defaut). Au-dela de 1, le trait est un ruban de deux triangles, qui
    /// deborde d'une demi-epaisseur a chaque bout (les traits qui se suivent
    /// se rejoignent aux coins).
    pub width: f32,
}

#[cfg(feature = "view3d")]
impl Default for OverlayLine {
    fn default() -> Self {
        OverlayLine { a: [0.0; 3], b: [0.0; 3], color: [1.0, 1.0, 1.0, 1.0], style: OverlayStyle::Solid, width: 1.0 }
    }
}

/// Une etiquette de texte ancree en 3D (`View3d::set_overlay_labels`) : une
/// cote, un nom. Centree sur la projection de `position`, devant tout (pas de
/// test de profondeur), a taille fixe a l'ecran ; cachee si `position` est
/// derriere la camera. Hors coupe, non designable ; dans tous les styles de
/// rendu, et dans `render`.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, PartialEq)]
pub struct OverlayLabel {
    pub position: [f32; 3],
    /// Le texte (une ou plusieurs lignes).
    pub text: String,
    /// La couleur du texte (blanc par defaut).
    pub color: [f32; 4],
    /// Un fond arrondi derriere le texte (noir a 60 % par defaut) ; `None` : sans fond.
    pub background: Option<[f32; 4]>,
    /// La taille du texte en pixels (13 par defaut), quel que soit le zoom.
    pub size_px: f32,
}

#[cfg(feature = "view3d")]
impl Default for OverlayLabel {
    fn default() -> Self {
        OverlayLabel { position: [0.0; 3], text: String::new(), color: [1.0, 1.0, 1.0, 1.0], background: Some([0.0, 0.0, 0.0, 0.6]), size_px: 13.0 }
    }
}

/// Plan de coupe : ce qui est du cote de `normal` disparait. La matiere coupee
/// se voit pleine : l'interieur (faces arriere) est peint en `cap_color`, ou
/// dans la couleur du maillage assombrie si `None`. Suppose des maillages
/// fermes, aux triangles tournes vers l'exterieur (sens trigonometrique).
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Plane {
    pub point: [f32; 3],
    pub normal: [f32; 3],
    pub cap_color: Option<[f32; 4]>,
}

/// Vues standard, Z en haut. Front regarde vers +Y (X a droite), Right vers -X
/// (Y a droite), Top vers -Z (X a droite, Y en haut).
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StdView {
    Iso,
    Front,
    Back,
    Left,
    Right,
    Top,
    Bottom,
}


/// Le dessin des axes (`View3d::set_axes_style`).
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum AxesStyle {
    /// Trois segments a l'origine, un peu plus longs que la scene.
    #[default]
    Gizmo,
    /// Comme SketchUp : des droites infinies qui traversent toute la vue, a
    /// tout zoom ; partie positive pleine et saturee, partie negative plus
    /// sombre, translucide et en pointille. Cachees par le modele, hors coupe.
    SketchUp,
}

/// Comment la souris mene la camera (`View3d::set_navigation`).
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum Navigation {
    /// Glisser a gauche tourne, au milieu (ou Maj + gauche) deplace.
    #[default]
    Default,
    /// Comme SketchUp : le bouton du milieu tourne (Maj : deplace ; glisser a
    /// droite deplace aussi, un clic droit reste un `Picked`), un double
    /// clic du milieu recentre sur le point vise ; le bouton gauche reste a
    /// l'outil de l'application (sauf outils Orbit, Pan, Zoom : touches O, H,
    /// Z ; Maj + Z cadre tout ; Echap revient a Select).
    SketchUp,
}

/// L'outil du bouton gauche en navigation `SketchUp`.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum NavTool {
    /// Le bouton gauche est a l'application : un clic donne `Picked`.
    #[default]
    Select,
    Orbit,
    Pan,
    /// Glisser vers le haut rapproche.
    Zoom,
}

/// Le curseur de la souris sur la vue, choisi par l'application pour son
/// outil (`View3d::set_cursor`). Les outils de navigation et les gestes de
/// camera gardent le leur.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum Cursor {
    #[default]
    Default,
    /// Les quatre fleches.
    Move,
    /// La main (le systeme n'a pas de curseur de rotation).
    Rotate,
    /// La double fleche en diagonale.
    Scale,
    Crosshair,
}

/// Le style de rendu de la vue (`View3d::set_render_style`), a l'ecran comme
/// dans `render` et `render_sheet`. D'autres viendront : un `match` dessus
/// garde un bras `_`.
#[cfg(feature = "view3d")]
#[non_exhaustive]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum RenderStyle {
    /// Faces eclairees, le rendu habituel (« Lissée », sans ombre portee).
    #[default]
    Shaded,
    /// `Shaded` plus des ombres portees en temps reel (« Ombrée ») : le
    /// soleil de `RayTraced`, ombres entre les pieces et sur le sol a z = 0
    /// (`set_ground_shadows`), bords adoucis ; fluide pendant les gestes.
    /// Les pieces pleines et opaques portent ombre ; fantomes et fils de fer non.
    Shadowed,
    /// Dessin au crayon sur papier blanc : silhouettes, aretes vives et plis
    /// (a partir d'environ 15 degres : pas les facettes d'un cylindre) en
    /// traits noirs fins (environ un pixel), d'epaisseur constante a l'ecran,
    /// a peine tremblés (tremblement attache a la scene : il ne grouille pas
    /// quand la camera bouge) ; hachures bleues fines et serrees, en cinq
    /// paliers selon l'eclairage (un jeu, deux croises, trois, puis les memes
    /// resserres), attachees a l'objet ; densite reglable
    /// (`set_sketch_density`) ; papier legerement texture (a la place du fond) ; grille en
    /// bleu clair ; couleurs en lavis (`set_sketch_wash`). Un fantome
    /// (`Ghost(a)`, ou une teinte translucide) reste un croquis, attenue par
    /// son opacite : on voit au travers, `Ghost(0.99)` est presque la piece
    /// pleine (un fondu ne saute pas) ; un trait devant lui reste net.
    /// Surbrillance, traits par-dessus et reperes : comme en `Shaded`.
    Sketch,
    /// Fil de fer (« Fil de fer », en tete de la liste) : chaque piece
    /// dessinee par les cotes de ses polygones, sans faces, dans sa couleur
    /// (teinte et couleurs par sommet), en traits d'un pixel. Polygonal :
    /// des triangles voisins du meme plan forment un polygone, dont seul le
    /// contour se dessine (pas les diagonales de la triangulation) ; bords,
    /// plis et cotes entre facettes d'une surface courbe restent. Faces
    /// cachees : seules les aretes vues de la camera se dessinent, celles
    /// qui passent derriere une face d'une piece pleine et opaque (de
    /// n'importe quelle piece, coupe comprise) sont cachees, comme les traits
    /// derriere elle. Un fantome (`Ghost(a)`, une teinte ou des couleurs
    /// translucides, le verre) ne cache rien et reste attenue par son
    /// opacite ; on voit au travers. `Style::Wire` y est dessine pareil, sans
    /// rien cacher. Surbrillance, coupe, traits par-dessus, reperes, grille
    /// et axes : comme en `Shaded`. Les segments sont lus dans les tampons
    /// des faces (rien de plus a charger que leurs indices), prepares hors
    /// du fil de l'interface.
    Wireframe,
    /// Lancer de rayons progressif sur la carte graphique : ciel en degrade,
    /// soleil etendu (ombres douces), deux rebonds, matiere par piece
    /// (`set_instance_material`), sol a z = 0 qui ne recoit que les ombres
    /// (`set_ground_shadows`). Pendant un geste, la vue reste en `Shaded`
    /// (fluide ; sauf avec `set_raytrace_during_gestures` : tracee a chaque
    /// image, debruitee) ; a l'arret, l'image s'affine jusqu'a `set_raytrace_samples`
    /// echantillons par pixel, puis le calcul s'arrete (compteur en bas a
    /// droite). Les pieces pleines et opaques sont tracees ; fantomes,
    /// surbrillance, traits par-dessus, reperes, grille et axes : comme en
    /// `Shaded`, par-dessus. Le parcours de la scene est fait par le shader
    /// (« PathTracing » ; la liste n'en propose qu'un, voir `offerts`).
    RayTraced,
    /// Comme `RayTraced`, meme image (memes matieres, memes tirages), mais la
    /// scene est parcourue par les coeurs RT de la carte (ray query de wgpu,
    /// experimental, Vulkan) : « PathTracing » aussi. Le calcul se fait sur un
    /// device Vulkan a part (celui de la fenetre ne peut pas l'activer) et
    /// l'image est recopiee dans la vue a chaque image. Sans ray query sur la
    /// machine (`View3d::rt_cores_available`), il se rabat sur `RayTraced`.
    RayTracedRt,
}

#[cfg(feature = "view3d")]
impl RenderStyle {
    /// Dans l'ordre de l'icone.
    pub const ALL: &'static [RenderStyle] = &[Self::Wireframe, Self::Shaded, Self::Shadowed, Self::Sketch, Self::RayTraced, Self::RayTracedRt];

    /// Le nom dans la liste de l'icone.
    pub(crate) fn nom(self) -> &'static str {
        match self {
            Self::Shaded => "Lissée",
            Self::Shadowed => "Ombrée",
            Self::Sketch => "Croquis",
            Self::Wireframe => "Fil de fer",
            Self::RayTraced | Self::RayTracedRt => "PathTracing",
        }
    }

    /// Le nom montre par l'icone du coin (« Lissée », « PathTracing »...),
    /// pour qu'une application l'affiche pareil. Les deux path tracing ont le
    /// meme : un seul est propose (`offerts`).
    pub fn label(self) -> &'static str {
        self.nom()
    }

    /// Les styles que propose la liste de l'icone, dans l'ordre de `ALL`, avec
    /// un seul path tracing : `RayTracedRt` si la machine a les coeurs RT
    /// (`View3d::rt_cores_available`), sinon `RayTraced`. Calcule une fois.
    /// `set_render_style` accepte toujours les deux.
    pub fn offerts() -> Vec<RenderStyle> {
        static OFFERTS: std::sync::OnceLock<Vec<RenderStyle>> = std::sync::OnceLock::new();
        OFFERTS.get_or_init(|| Self::offerts_selon(View3d::rt_cores_available())).clone()
    }

    pub(crate) fn offerts_selon(rt: bool) -> Vec<RenderStyle> {
        let ecarte = if rt { Self::RayTraced } else { Self::RayTracedRt };
        Self::ALL.iter().copied().filter(|s| *s != ecarte).collect()
    }

    /// Un des deux path tracing (`RayTraced`, `RayTracedRt`).
    pub(crate) fn trace(self) -> bool {
        matches!(self, Self::RayTraced | Self::RayTracedRt)
    }
}

/// Ou en est le path tracing a l'ecran (`View3d::raytrace_stats`) : pour
/// comparer `RayTraced` et `RayTracedRt`.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct RaytraceStats {
    /// Echantillons par pixel accumules depuis le dernier changement.
    pub samples: u32,
    /// Ceux qu'on vise (`set_raytrace_samples`).
    pub target: u32,
    /// Depuis le debut de l'accumulation, ou le temps qu'il a fallu pour
    /// atteindre `target` une fois atteint.
    pub elapsed: std::time::Duration,
    /// `samples` / `elapsed` (echantillons par pixel et par seconde).
    pub samples_per_second: f64,
    /// `target` atteint.
    pub finished: bool,
    /// Le parcours se fait par les coeurs RT (`RayTracedRt` disponible).
    pub rt_cores: bool,
}

/// Le chronometre partage du path tracing (`RaytraceStats`) : le debut de
/// l'accumulation, sa duree une fois finie, et les coeurs RT.
#[cfg(feature = "view3d")]
#[derive(Debug, Default)]
pub(crate) struct ChronoRt {
    pub(crate) debut: Option<std::time::Instant>,
    pub(crate) duree: Option<std::time::Duration>,
    pub(crate) coeurs: bool,
}

#[cfg(feature = "view3d")]
impl ChronoRt {
    /// L'accumulation repart de zero.
    pub(crate) fn repartir(&mut self, coeurs: bool) {
        *self = ChronoRt { debut: Some(std::time::Instant::now()), duree: None, coeurs };
    }

    /// `n` echantillons faits sur `vise` : la duree se fige quand c'est atteint.
    pub(crate) fn avancer(&mut self, n: u32, vise: u32) {
        if n >= vise
            && self.duree.is_none()
            && let Some(d) = self.debut
        {
            self.duree = Some(d.elapsed());
        }
    }
}

/// La matiere d'une piece pour `RenderStyle::RayTraced` (`View3d::set_instance_material`) :
/// un plastique. `roughness` : 0 poli (reflets nets) a 1 mat ; `specular` :
/// la force du reflet, 0 (aucun) a 1 (0,5 : un plastique ordinaire). Par
/// exemple TPU mat `{ roughness: 0.85, specular: 0.3 }`, ASA satine
/// `{ 0.45, 0.5 }`, PETG brillant `{ 0.12, 0.7 }`. L'albedo reste la couleur
/// (par sommet, sinon celle de l'instance).
///
/// `metallic` : 0 (plastique, par defaut) a 1 (metal : le reflet prend la
/// couleur de la piece, sans diffus ; `specular` n'y compte plus). Un miroir :
/// `{ roughness: 0.02, metallic: 1.0, .. }` et une couleur claire (au-dessous
/// de 0,1 de rugosite, un metal plein reflete la scene nettement, de miroir
/// en miroir) ; du chrome ou de l'aluminium : rugosite 0,15 a 0,35. En
/// `Shaded` / `Shadowed`, un metal reflete un ciel et un sol en degrade ; en
/// `Sketch`, il est gris clair.
///
/// `transmission` : 0 (opaque, par defaut) a 1 (verre : la lumiere le
/// traverse, refractee selon `ior`, l'indice de refraction, 1,5 par defaut).
/// La couleur est la teinte acquise a la traversee d'une piece (blanc :
/// verre clair), quelle que soit son epaisseur. Une vitre : une plaque fermee
/// de quelques mm, `{ roughness: 0.02, transmission: 1.0, ior: 1.5, .. }` ;
/// elle laisse passer le soleil (son ombre est claire) ; sous 0,1 de
/// rugosite, on voit nettement au travers. En `Shaded` / `Shadowed`, un
/// fantome leger avec le reflet du ciel aux bords rasants, sans ombre ; en
/// `Sketch`, ses contours et un lavis tres pale.
///
/// `tint` : ce que la couleur de la piece fait a la lumiere transmise (rendus
/// traces). 1 (par defaut) : le verre teinte, multiplie par elle ; 0 : la
/// lumiere garde sa couleur, quelle que soit celle de la piece. Un simple
/// voile, pour voir un mecanisme a travers un capot :
/// `{ transmission: 0.7, ior: 1.0, tint: 0.0, .. }`. Avec `ior` 1 et `tint`
/// sous 1, on voit tout droit au travers (les pieces, le sol, le fond), sans
/// reflet sur la part transmise. Chaque face traversee laisse passer
/// `transmission` : une paroi en a deux (0,7 : il en passe 0,49).
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Material {
    pub roughness: f32,
    pub specular: f32,
    pub metallic: f32,
    pub transmission: f32,
    pub ior: f32,
    pub tint: f32,
}

#[cfg(feature = "view3d")]
impl Default for Material {
    fn default() -> Self {
        Material { roughness: 0.5, specular: 0.5, metallic: 0.0, transmission: 0.0, ior: 1.5, tint: 1.0 }
    }
}

/// La couleur du papier du rendu `Sketch` (sRGB).
#[cfg(feature = "view3d")]
pub(crate) const PAPIER: [f32; 4] = [0.965, 0.955, 0.925, 1.0];

/// Les fonds proposes par l'icone du coin de la vue (`View3d::set_background_picker`),
/// ou fixes par l'application (`View3d::set_background_preset`). La grille et
/// les noms des axes prennent un gris lisible sur chacun.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum BackgroundPreset {
    /// Presque noir : le fond par defaut.
    #[default]
    Black,
    /// Gris anthracite.
    Charcoal,
    Grey,
    LightGrey,
    White,
    /// Bleu nuit.
    Navy,
}

#[cfg(feature = "view3d")]
impl BackgroundPreset {
    /// Dans l'ordre de l'icone.
    pub const ALL: [BackgroundPreset; 6] = [Self::Black, Self::Charcoal, Self::Grey, Self::LightGrey, Self::White, Self::Navy];

    /// La couleur (sRGB, opaque).
    pub fn color(self) -> [f32; 4] {
        match self {
            Self::Black => [0.08, 0.08, 0.08, 1.0],
            Self::Charcoal => [0.18, 0.19, 0.21, 1.0],
            Self::Grey => [0.42, 0.43, 0.45, 1.0],
            Self::LightGrey => [0.80, 0.81, 0.83, 1.0],
            Self::White => [1.0, 1.0, 1.0, 1.0],
            Self::Navy => [0.06, 0.09, 0.19, 1.0],
        }
    }
}

/// Un rayon dans la scene : du pixel vers l'avant (`dir` unitaire). En
/// orthographique, `origin` recule derriere l'oeil (tout est devant).
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Ray {
    pub origin: [f32; 3],
    pub dir: [f32; 3],
}

/// Les etapes d'un glisser (`View3dEvent::Drag`).
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DragPhase {
    Start,
    Move,
    End,
    Cancel,
}

/// La forme d'un repere.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum MarkerShape {
    #[default]
    Square,
    Circle,
}

/// Un repere (une poignee) : un carre ou un rond plein, de taille fixe a
/// l'ecran a tout zoom, avec un liseré sombre. Designe avant les maillages
/// (`Hit::marker`), a quelques pixels pres.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Marker {
    pub position: [f32; 3],
    /// Cote (ou diametre), en pixels.
    pub size_px: f32,
    pub color: [f32; 4],
    pub shape: MarkerShape,
    /// Rendu dans `Hit::marker`.
    pub tag: u64,
    /// Devant tout ; sinon cache par le modele (et pas designe la ou il est cache).
    pub on_top: bool,
}

#[cfg(feature = "view3d")]
impl Default for Marker {
    fn default() -> Self {
        Marker { position: [0.0; 3], size_px: 8.0, color: [1.0, 1.0, 1.0, 1.0], shape: MarkerShape::Square, tag: 0, on_top: false }
    }
}

/// Ce que designe un rayon.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Hit {
    pub mesh: MeshId,
    /// L'etiquette du maillage (`set_tag`).
    pub tag: u64,
    /// Le rang du triangle dans `MeshData::indices` (indices `3 * triangle ..`).
    pub triangle: usize,
    pub point: [f32; 3],
    /// Normale du triangle, dans la scene.
    pub normal: [f32; 3],
    /// Distance le long du rayon.
    pub distance: f32,
    /// L'etiquette du repere designe (`set_markers`), designe avant les
    /// maillages : `point` est alors le repere ; `mesh`, `tag`, `triangle`,
    /// `normal` : le maillage sous le curseur s'il y en a un, sinon
    /// `MeshId(0)` (qui ne designe aucun maillage), 0, `usize::MAX`, vers l'oeil.
    pub marker: Option<u64>,
}

/// Ce qui arrive dans une vue affichee (`Panel::add_view3d`).
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, PartialEq)]
pub enum View3dEvent {
    /// Un clic sans glisser ; `hit` : `None` dans le vide. Passe par
    /// `Window::around_actions`, comme toute action.
    Picked { hit: Option<Hit>, button: iced::mouse::Button, modifiers: iced::keyboard::Modifiers },
    /// Le maillage (ou le triangle) sous le curseur change. Hors `around_actions`.
    Hovered(Option<Hit>),
    /// Fin d'un geste de camera (orbite, deplacement, zoom), pour qui veut
    /// l'enregistrer. Hors `around_actions`.
    CameraChanged(Camera),
    /// Glisser a gauche, en navigation `SketchUp` avec l'outil `Select` (un
    /// outil de l'application : deplacer, tourner...). `Start` une fois le
    /// curseur parti de plus de 3 pixels (sans bouger : `Picked`), puis `Move`
    /// a chaque mouvement, `End` au lacher (seul a passer par
    /// `around_actions`), ou `Cancel` (Echap pendant le geste, puis rien au
    /// lacher). `start_hit` : ce qui etait sous le curseur a l'appui ; `ray`,
    /// `x`, `y` : sous le curseur maintenant (pixels dans la vue).
    Drag { phase: DragPhase, start_hit: Option<Hit>, ray: Ray, x: f32, y: f32, modifiers: iced::keyboard::Modifiers },
    /// Le curseur bouge sur la vue sans bouton (`set_pointer_events`). Hors
    /// `around_actions`.
    Pointer { ray: Ray, x: f32, y: f32, hit: Option<Hit> },
    /// Une touche, curseur sur la vue (`set_key_events`) : enfoncee
    /// (`pressed`) ou relachee. Hors `around_actions`.
    /// `location` : d'ou vient la touche (`Numpad` : le pave numerique).
    Key { key: iced::keyboard::Key, modifiers: iced::keyboard::Modifiers, pressed: bool, location: iced::keyboard::Location },
    /// Ctrl + molette (`set_wheel_events`), Maj + molette
    /// (`set_shift_wheel_events`) ou Alt + molette (`set_alt_wheel_events`) sur
    /// la vue, a la place du zoom ; `modifiers` les distingue. `delta` : en crans, positif vers le haut (une molette de
    /// pave tactile donne des fractions ; avec Maj, une molette que Windows
    /// change en defilement horizontal donne le meme signe) ; `ray`, `x`, `y` :
    /// sous le curseur. Hors `around_actions`.
    Wheel { delta: f32, modifiers: iced::keyboard::Modifiers, ray: Ray, x: f32, y: f32 },
    /// Ctrl, Maj, Alt ou Logo enfonce ou relache, curseur sur la vue
    /// (`set_key_events`), sans clic : l'etat complet des touches. Les
    /// raccourcis Alt+touche restent a la fenetre. Hors `around_actions`.
    ModifiersChanged(iced::keyboard::Modifiers),
    /// L'utilisateur a choisi un fond par l'icone du coin
    /// (`set_background_picker`) ; `Panel::add_view3d` l'a deja range dans
    /// la vue du document. Pour le retenir d'une session a l'autre. Hors
    /// `around_actions`.
    BackgroundChanged(BackgroundPreset),
    /// L'utilisateur a choisi un style de rendu par l'icone du coin
    /// (`set_render_style_picker`) ; deja range dans la vue du document,
    /// comme `BackgroundChanged`. Hors `around_actions`.
    RenderStyleChanged(RenderStyle),
}

/// Couleurs par sommet, partagees avec l'affichage.
#[cfg(feature = "view3d")]
pub(crate) type Couleurs = Arc<Vec<[f32; 4]>>;

/// La geometrie d'un maillage, partagee (sans copie) avec l'affichage.
#[cfg(feature = "view3d")]
#[derive(Debug)]
pub(crate) struct Geometrie {
    pub(crate) positions: Vec<[f32; 3]>,
    pub(crate) indices: Vec<u32>,
    pub(crate) normales: Option<Vec<[f32; 3]>>,
    pub(crate) min: Vec3,
    pub(crate) max: Vec3,
    /// Pour les rayons du processeur : construit hors du fil de l'interface
    /// au premier rayon (`demande`), partage par toutes les copies.
    arbre: OnceLock<ArbreRayons>,
    demande: AtomicBool,
}

/// En dessous, un maillage n'a pas d'arbre : tous ses triangles se testent en
/// quelques microsecondes.
#[cfg(feature = "view3d")]
const TRIANGLES_SANS_ARBRE: usize = 1000;

#[cfg(feature = "view3d")]
impl Geometrie {
    /// Le triangle le plus proche le long du rayon (coordonnees du maillage),
    /// a moins de `borne`, et que `garder` retient ; a egalite, le premier.
    /// Tant que l'arbre n'est pas pret, tous les triangles : meme resultat.
    fn plus_proche(self: &Arc<Self>, o: Vec3, d: Vec3, borne: f32, garder: impl Fn(f32) -> bool) -> Option<(usize, f32)> {
        if let Some(arbre) = self.arbre.get() {
            return arbre.plus_proche(self, o, d, borne, garder);
        }
        if self.indices.len() / 3 >= TRIANGLES_SANS_ARBRE && !self.demande.swap(true, Ordering::Relaxed) {
            // Une geometrie remplacee avant son tour n'est plus a preparer.
            let g = Arc::downgrade(self);
            confier(Box::new(move || {
                if let Some(g) = g.upgrade() {
                    let _ = g.arbre.set(ArbreRayons::construire(&g));
                }
            }));
        }
        self.parcourir(o, d, borne, garder)
    }

    /// `plus_proche` sans arbre.
    fn parcourir(&self, o: Vec3, d: Vec3, borne: f32, garder: impl Fn(f32) -> bool) -> Option<(usize, f32)> {
        let mut meilleur: Option<(usize, f32)> = None;
        for (t, tri) in self.indices.chunks_exact(3).enumerate() {
            let [a, b, c] = [tri[0], tri[1], tri[2]].map(|i| Vec3::from(self.positions[i as usize]));
            let Some(s) = View3d::touche_triangle(o, d, a, b, c) else { continue };
            if s < meilleur.map_or(borne, |(_, r)| r) && garder(s) {
                meilleur = Some((t, s));
            }
        }
        meilleur
    }
}

#[cfg(feature = "view3d")]
#[derive(Debug, Clone)]
pub(crate) struct Maillage {
    pub(crate) geometrie: Arc<Geometrie>,
    pub(crate) couleurs: Option<Couleurs>,
    /// Change quand la geometrie change (le GPU la recharge).
    pub(crate) version: u64,
    /// Change quand seules les couleurs changent.
    pub(crate) version_couleurs: u64,
    pub(crate) instance: Instance,
    pub(crate) materiau: Material,
    pub(crate) etiquette: u64,
    /// Preparee meme cachee (`set_preload`).
    pub(crate) precharger: bool,
    /// Un identifiant par triangle (`set_triangle_ids`).
    pub(crate) ids_triangles: Option<Arc<Vec<u32>>>,
    pub(crate) version_ids: u64,
}

#[cfg(feature = "view3d")]
static PROCHAINE_VUE: AtomicU64 = AtomicU64::new(1);
#[cfg(feature = "view3d")]
static PROCHAINE_VERSION: AtomicU64 = AtomicU64::new(1);

#[cfg(feature = "view3d")]
fn version() -> u64 {
    PROCHAINE_VERSION.fetch_add(1, Ordering::Relaxed)
}

/// La luminance (approchee, sur les valeurs sRGB) d'une couleur, de 0 a 1.
#[cfg(feature = "view3d")]
pub(crate) fn luminance(c: [f32; 4]) -> f32 {
    0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
}

/// La scene, sa camera, sa coupe.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone)]
pub class View3d {
    /// Designe la vue pour le GPU (ses maillages charges).
    pub(crate) id: u64,
    pub(crate) maillages: BTreeMap<MeshId, Maillage>,
    prochain: u64,
    pub(crate) lignes: Arc<Vec<Line>>,
    pub(crate) reperes: Arc<Vec<Marker>>,
    pub(crate) dessus: Arc<Vec<OverlayLine>>,
    pub(crate) etiquettes: Arc<Vec<OverlayLabel>>,
    pub(crate) axes: bool,
    pub(crate) style_axes: AxesStyle,
    pub(crate) lettres_axes: bool,
    pub(crate) grille: Option<f32>,
    pub(crate) coupe: Option<Plane>,
    /// La couleur du plan de coupe dessine (`set_section_visible`).
    pub(crate) coupe_visible: Option<[f32; 4]>,
    /// L'opacite de la face de coupe pleine (`set_section_cap_opacity`).
    pub(crate) opacite_coupe: f32,
    pub(crate) camera: Camera,
    pub(crate) fond: [f32; 4],
    pub(crate) selecteur_fond: bool,
    pub(crate) style_rendu: RenderStyle,
    pub(crate) selecteur_style: bool,
    pub(crate) lavis: f32,
    /// Croquis : la densite (`set_sketch_density`).
    pub(crate) densite_croquis: f32,
    /// Rendu : echantillons par pixel vises, sol qui recoit les ombres.
    pub(crate) rt_max: u32,
    pub(crate) sol: bool,
    /// La hauteur du sol (`set_ground_height`).
    pub(crate) hauteur_sol: f32,
    /// L'opacite du sol et de la grille (`set_ground_opacity`).
    pub(crate) opacite_sol: f32,
    /// Rendu : la graine du hasard (`set_raytrace_seed`).
    pub(crate) graine: u32,
    /// Rendu : les lumieres (`add_light`).
    pub(crate) lumieres: BTreeMap<LightId, RectLight>,
    prochaine_lumiere: u64,
    /// Rendu : le soleil (force, direction fixe), le ciel, l'exposition.
    pub(crate) soleil_force: f32,
    pub(crate) soleil_dir: Option<Vec3>,
    pub(crate) ciel_force: f32,
    pub(crate) exposition: f32,
    /// Rendu : la profondeur de champ (`set_lens`).
    pub(crate) lentille: Option<Lens>,
    /// Rendu : debruiter tant que les echantillons sont peu nombreux.
    pub(crate) debruiteur: bool,
    /// Rendu : tracer aussi pendant les gestes (sinon `Shaded`).
    pub(crate) rt_gestes: bool,
    /// Le texte en haut a gauche (`set_caption`).
    pub(crate) legende: Option<String>,
    /// Le texte centre en haut (`set_banner`).
    pub(crate) banniere: Option<String>,
    /// Le haut de la banniere en part de la hauteur de la vue (`set_banner_top`).
    pub(crate) banniere_haut: Option<f32>,
    /// La largeur ou la banniere passe a la ligne, en part de la vue (`set_banner_max_width`).
    pub(crate) banniere_largeur: Option<f32>,
    /// Rendu : les echantillons deja accumules a l'ecran (partage entre les
    /// copies de la vue ; `u32::MAX` : rendu impossible sur cette carte).
    pub(crate) rt_compteur: Arc<AtomicU32>,
    /// Rendu : le chronometre de l'accumulation a l'ecran (`raytrace_stats`).
    pub(crate) rt_chrono: Arc<std::sync::Mutex<ChronoRt>>,
    /// Les preparations de pieces en cours hors du fil de l'interface (la
    /// vue se redessine jusqu'a ce qu'elles soient pretes ; partage entre les copies).
    pub(crate) preparations: Arc<AtomicU32>,
    /// Le jeton de la vue, partage entre ses copies : la derniere disparue,
    /// le GPU rend ce qui etait a elle (`Vies`).
    pub(crate) vie: Arc<()>,
    pub(crate) survol: bool,
    pub(crate) pointeur: bool,
    pub(crate) cles_navigation: bool,
    pub(crate) cles_application: bool,
    pub(crate) molette: bool,
    pub(crate) molette_maj: bool,
    pub(crate) molette_alt: bool,
    /// Augmente a chaque `claim_keys` : le widget reprend alors les touches.
    pub(crate) reprise_cles: u64,
    pub(crate) curseur: Cursor,
    pub(crate) navigation: Navigation,
    pub(crate) outil: NavTool,
    /// Les triangles surlignes par identifiants (`set_id_highlight`).
    pub(crate) surbrillance_ids: Option<Arc<Surbrillance>>,

    pub fn new() -> Self {
        View3d {
            id: PROCHAINE_VUE.fetch_add(1, Ordering::Relaxed),
            surbrillance_ids: None,
            maillages: BTreeMap::new(),
            prochain: 1,
            lignes: Arc::new(vec![]),
            reperes: Arc::new(vec![]),
            dessus: Arc::new(vec![]),
            etiquettes: Arc::new(vec![]),
            axes: false,
            style_axes: AxesStyle::Gizmo,
            lettres_axes: true,
            grille: None,
            coupe: None,
            coupe_visible: None,
            opacite_coupe: 0.0,
            camera: Camera::new(),
            fond: BackgroundPreset::Black.color(),
            selecteur_fond: false,
            style_rendu: RenderStyle::Shaded,
            selecteur_style: false,
            lavis: 0.3,
            densite_croquis: 1.0,
            rt_max: 256,
            sol: true,
            hauteur_sol: 0.0,
            opacite_sol: 1.0,
            graine: 0,
            lumieres: BTreeMap::new(),
            prochaine_lumiere: 1,
            soleil_force: 1.0,
            soleil_dir: None,
            ciel_force: 1.0,
            exposition: 1.0,
            lentille: None,
            debruiteur: true,
            rt_gestes: false,
            legende: None,
            banniere: None,
            banniere_haut: None,
            banniere_largeur: None,
            rt_compteur: Arc::new(AtomicU32::new(0)),
            rt_chrono: Arc::new(std::sync::Mutex::new(ChronoRt::default())),
            preparations: Arc::new(AtomicU32::new(0)),
            vie: Arc::new(()),
            survol: true,
            pointeur: false,
            cles_navigation: true,
            cles_application: false,
            molette: false,
            molette_maj: false,
            molette_alt: false,
            reprise_cles: 0,
            curseur: Cursor::Default,
            navigation: Navigation::Default,
            outil: NavTool::Select,
        }
    }

    /// Ajoute un maillage, dessine avec `Instance::default()` (teinte blanche
    /// s'il a des couleurs par sommet).
    pub fn add_mesh(&mut self, data: MeshData) -> MeshId {
        let id = MeshId(self.prochain);
        self.prochain += 1;
        let mut instance = Instance::default();
        if data.colors.is_some() {
            instance.color = [1.0; 4];
        }
        let (geometrie, couleurs) = Self::verifier(data);
        self.maillages.insert(id, Maillage { geometrie, couleurs, version: version(), version_couleurs: version(), instance, materiau: Material::default(), etiquette: 0, precharger: false, ids_triangles: None, version_ids: 0 });
        id
    }

    /// Remplace la geometrie (et les couleurs) d'un maillage ; garde son
    /// instance. Ses identifiants de triangles (`set_triangle_ids`) sont
    /// oublies : a redonner avec la nouvelle geometrie.
    pub fn update_mesh(&mut self, id: MeshId, data: MeshData) {
        let (geometrie, couleurs) = Self::verifier(data);
        if let Some(m) = self.maillages.get_mut(&id) {
            m.geometrie = geometrie;
            m.couleurs = couleurs;
            m.version = version();
            m.version_couleurs = version();
            m.ids_triangles = None;
            m.version_ids = version();
        }
    }

    /// Un identifiant par triangle du maillage (`None` : aucun), pour
    /// `set_id_highlight` : l'objet de l'application qui l'a fait, par
    /// exemple. Gardes avec le maillage, envoyes une fois ; `update_mesh` les
    /// oublie. Panique si leur nombre n'est pas celui des triangles.
    pub fn set_triangle_ids(&mut self, id: MeshId, ids: Option<Vec<u32>>) {
        if let Some(m) = self.maillages.get_mut(&id) {
            if let Some(v) = &ids {
                assert_eq!(v.len(), m.geometrie.indices.len() / 3, "set_triangle_ids : un identifiant par triangle");
            }
            m.ids_triangles = ids.map(Arc::new);
            m.version_ids = version();
        }
    }

    /// Les identifiants des triangles du maillage (`set_triangle_ids`).
    pub fn triangle_ids(&self, id: MeshId) -> Option<&[u32]> {
        self.maillages.get(&id).and_then(|m| m.ids_triangles.as_deref()).map(|v| v.as_slice())
    }

    /// Surligne les triangles des maillages `h.meshes` dont l'identifiant
    /// (`set_triangle_ids`) est dans `h.ids` : dessines une seconde fois, a
    /// la place de chaque maillage (sa matrice, sa coupe), dans l'aspect de
    /// `h`, comme une copie de ces seuls triangles avec cette instance
    /// (aretes vives et contour de la partie compris) ; dans tous les styles
    /// de rendu, a l'ecran et dans `render`. Changer le choix n'envoie que
    /// la liste des triangles choisis. Non designable, hors de `bounds` et
    /// de la grille ; rien pour un maillage cache (`Style::Hidden`) ou sans
    /// identifiants. `None` : plus rien.
    pub fn set_id_highlight(&mut self, h: Option<IdHighlight>) {
        self.surbrillance_ids = h.map(|h| {
            Arc::new(Surbrillance {
                maillages: h.meshes.into_iter().collect(),
                ensemble: Ensemble::de(&h.ids),
                couleur: h.color,
                style: h.style,
                aretes: h.edges,
                surbrillance: h.highlight,
                version: version(),
            })
        });
    }

    /// Y a-t-il une surbrillance par identifiants (`set_id_highlight`) ?
    pub fn has_id_highlight(&self) -> bool {
        self.surbrillance_ids.is_some()
    }

    /// Change seulement les couleurs par sommet (positions et indices ne sont
    /// pas recharges) : une carte de temperature, par exemple.
    pub fn update_mesh_colors(&mut self, id: MeshId, colors: Vec<[f32; 4]>) {
        if let Some(m) = self.maillages.get_mut(&id) {
            assert_eq!(colors.len(), m.geometrie.positions.len(), "une couleur par sommet");
            m.couleurs = Some(Arc::new(colors));
            m.version_couleurs = version();
        }
    }

    pub fn remove_mesh(&mut self, id: MeshId) {
        self.maillages.remove(&id);
    }

    /// Retire tous les maillages.
    pub fn clear(&mut self) {
        self.maillages.clear();
    }

    pub fn meshes(&self) -> Vec<MeshId> {
        self.maillages.keys().copied().collect()
    }

    pub fn set_instance(&mut self, id: MeshId, instance: Instance) {
        if let Some(m) = self.maillages.get_mut(&id) {
            m.instance = instance;
        }
    }

    pub fn instance(&self, id: MeshId) -> Option<Instance> {
        self.maillages.get(&id).map(|m| m.instance)
    }

    /// Une etiquette libre (l'identifiant d'un objet de l'application), rendue dans `Hit`.
    pub fn set_tag(&mut self, id: MeshId, tag: u64) {
        if let Some(m) = self.maillages.get_mut(&id) {
            m.etiquette = tag;
        }
    }

    pub fn tag(&self, id: MeshId) -> Option<u64> {
        self.maillages.get(&id).map(|m| m.etiquette)
    }

    /// La couche de traits libres (boites, constructions...).
    pub fn set_lines(&mut self, lines: Vec<Line>) {
        self.lignes = Arc::new(lines);
    }

    /// Des traits par-dessus le modele (sans test de profondeur, ou en
    /// pointille la ou il les cache : `OverlayStyle`), remplacant les precedents.
    pub fn set_overlay_lines(&mut self, lines: Vec<OverlayLine>) {
        self.dessus = Arc::new(lines);
    }

    /// Des etiquettes de texte ancrees en 3D (`OverlayLabel`), remplacant les precedentes.
    pub fn set_overlay_labels(&mut self, labels: Vec<OverlayLabel>) {
        self.etiquettes = Arc::new(labels);
    }

    pub fn overlay_labels(&self) -> &[OverlayLabel] {
        &self.etiquettes
    }

    /// Les reperes (poignees) a dessiner, remplacant les precedents.
    pub fn set_markers(&mut self, markers: Vec<Marker>) {
        self.reperes = Arc::new(markers);
    }

    pub fn markers(&self) -> &[Marker] {
        &self.reperes
    }

    /// Les axes X (rouge), Y (vert), Z (bleu) a l'origine (voir `set_axes_style`).
    pub fn show_axes(&mut self, show: bool) {
        self.axes = show;
    }

    /// Segments a l'origine (`Gizmo`, par defaut) ou droites infinies (`SketchUp`).
    pub fn set_axes_style(&mut self, style: AxesStyle) {
        self.style_axes = style;
    }

    /// Avec les axes `SketchUp` : les lettres X, Y, Z (15 pixels, sans fond, gris fonce sur un fond clair, gris clair sur un fond sombre)
    /// la ou chaque demi-axe positif sort de la vue, juste en deca du bord ;
    /// pres du point de fuite s'il est dans la vue ; aucune pour un axe vu de
    /// bout. Oui par defaut ; aussi dans `render` et `render_sheet`.
    pub fn set_axis_labels(&mut self, on: bool) {
        self.lettres_axes = on;
    }

    /// Une grille dans le plan Z = 0, de ce pas ; `None` : pas de grille.
    pub fn show_grid(&mut self, step: Option<f32>) {
        self.grille = step.filter(|s| *s > 0.0);
    }

    pub fn set_section(&mut self, plane: Option<Plane>) {
        self.coupe = plane;
    }

    pub fn section(&self) -> Option<Plane> {
        self.coupe
    }

    /// L'opacite de la face de coupe pleine, de 0 (par defaut) a 1. La
    /// matiere coupee se voit aujourd'hui par l'envers du fond des pieces ;
    /// au-dessus de 0, elle se melange a la vraie face sur le plan : le point
    /// ou le rayon de vue traverse le plan, eclaire comme une surface de
    /// normale celle du plan (tournee vers la camera), ombres recues en
    /// Ombree et en PathTracing, dans la couleur de la piece non assombrie
    /// (ou `Plane::cap_color`). 0,8 : la face presque pleine, le fond a peine
    /// visible au travers. Dans tous les styles ; rien a recalculer (une
    /// valeur de l'uniforme ; en PathTracing, l'image repart de zero). Le
    /// clic sur la matiere coupee rend toujours le triangle du fond.
    pub fn set_section_cap_opacity(&mut self, opacity: f32) {
        self.opacite_coupe = if opacity.is_finite() { opacity.clamp(0.0, 1.0) } else { 0.0 };
    }

    /// L'opacite de la face de coupe pleine (`set_section_cap_opacity`).
    pub fn section_cap_opacity(&self) -> f32 {
        self.opacite_coupe
    }

    /// Dessiner le plan de coupe (`set_section`) dans cette couleur, `None`
    /// (par defaut) : invisible. Le plan est limite a la boite des maillages
    /// que la coupe touche (le polygone ou il la traverse, un peu elargi), en
    /// aplat de cette couleur (son alpha : translucide) cerne d'un trait plein
    /// de la meme couleur, opaque. Il n'est pas coupe lui-meme, ne se designe
    /// pas, ne compte ni dans `bounds` ni dans la grille ; ce qui est devant
    /// lui le cache. Dans tous les styles de rendu, a l'ecran comme dans
    /// `render`. Rien sans coupe, ou si le plan passe a cote de la boite.
    pub fn set_section_visible(&mut self, color: Option<[f32; 4]>) {
        self.coupe_visible = color;
    }

    pub fn section_visible(&self) -> Option<[f32; 4]> {
        self.coupe_visible
    }

    /// Le polygone du plan de coupe dessine : ou le plan traverse la boite
    /// des maillages coupes, elargie de 2 % de sa diagonale (le trait ne
    /// colle pas aux faces), sommets dans l'ordre autour du centre. `None`
    /// sans coupe, sans boite ou si le plan passe a cote.
    pub(crate) fn polygone_de_coupe(&self) -> Option<Vec<Vec3>> {
        let plan = self.coupe?;
        let n = Vec3::from(plan.normal).normalize_or_zero();
        if n == Vec3::ZERO {
            return None;
        }
        let (a, b) = self.boite_de(|i| !i.ignore_section)?;
        let marge = Vec3::splat((b - a).length().max(1e-3) * 0.02);
        let (a, b) = (a - marge, b + marge);
        let coin = |k: usize| Vec3::new(if k & 1 == 0 { a.x } else { b.x }, if k & 2 == 0 { a.y } else { b.y }, if k & 4 == 0 { a.z } else { b.z });
        let o = Vec3::from(plan.point);
        let mut points: Vec<Vec3> = vec![];
        // Les 12 aretes : les paires de coins qui different d'un seul axe.
        for i in 0..8usize {
            for axe in [1usize, 2, 4] {
                let j = i | axe;
                if j == i {
                    continue;
                }
                let (p, q) = (coin(i), coin(j));
                let (dp, dq) = ((p - o).dot(n), (q - o).dot(n));
                if (dp <= 0.0) != (dq <= 0.0) {
                    points.push(p + (q - p) * (dp / (dp - dq)));
                }
            }
        }
        if points.len() < 3 {
            return None;
        }
        let centre = points.iter().copied().sum::<Vec3>() / points.len() as f32;
        let u = n.any_orthonormal_vector();
        let v = n.cross(u);
        points.sort_by(|p, q| {
            let angle = |r: &Vec3| (*r - centre).dot(v).atan2((*r - centre).dot(u));
            angle(p).total_cmp(&angle(q))
        });
        points.dedup_by(|p, q| p.distance(*q) < 1e-6);
        (points.len() >= 3).then_some(points)
    }

    pub fn camera(&self) -> Camera {
        self.camera
    }

    pub fn set_camera(&mut self, camera: Camera) {
        self.camera = camera;
    }

    /// Oriente vers une vue standard et cadre toute la scene.
    pub fn set_view(&mut self, view: StdView) {
        self.camera.orienter(view);
        self.fit_all();
    }

    /// Cadre toute la scene (pour une image au moins aussi large que haute).
    pub fn fit_all(&mut self) {
        self.cadrer(1.0);
    }

    /// Cadre toute la scene dans une image de rapport `aspect` (largeur / hauteur).
    pub fn fit_all_aspect(&mut self, aspect: f32) {
        self.cadrer(aspect);
    }

    /// Couleur du fond (sRGB).
    pub fn set_background(&mut self, color: [f32; 4]) {
        self.fond = color;
    }

    /// Un des fonds proposes (meme effet que `set_background(preset.color())`).
    pub fn set_background_preset(&mut self, preset: BackgroundPreset) {
        self.fond = preset.color();
    }

    /// La couleur du fond (sRGB).
    pub fn background(&self) -> [f32; 4] {
        self.fond
    }

    /// Le fond propose qui a cette couleur ; `None` pour une autre couleur
    /// (`set_background`).
    pub fn background_preset(&self) -> Option<BackgroundPreset> {
        BackgroundPreset::ALL.into_iter().find(|p| p.color() == self.fond)
    }

    /// Une petite icone dans le coin haut droit de la vue (non par defaut) :
    /// un clic ouvre une colonne de pastilles, une par `BackgroundPreset` ;
    /// en choisir une change le fond (`View3dEvent::BackgroundChanged`).
    pub fn set_background_picker(&mut self, on: bool) {
        self.selecteur_fond = on;
    }

    /// Le style de rendu (`Shaded` par defaut), aussi pour `render` et `render_sheet`.
    pub fn set_render_style(&mut self, style: RenderStyle) {
        self.style_rendu = style;
    }

    pub fn render_style(&self) -> RenderStyle {
        self.style_rendu
    }

    /// Une icone dans le coin haut droit (non par defaut), a gauche de celle
    /// du fond s'il y en a une : un clic ouvre la liste des styles ; en
    /// choisir un change le style (`View3dEvent::RenderStyleChanged`).
    pub fn set_render_style_picker(&mut self, on: bool) {
        self.selecteur_style = on;
    }

    /// Rendu `Sketch` : la part de la couleur des pieces (instance, couleurs
    /// par sommet) dans le papier, de 0 (noir et blanc) a 1 ; 0,3 par defaut.
    pub fn set_sketch_wash(&mut self, wash: f32) {
        self.lavis = wash.clamp(0.0, 1.0);
    }

    /// Rendu `Sketch` : la densite du dessin, de 0,25 (leger) a 2 (dense) ;
    /// 1 par defaut. Elle regle ensemble l'ecart des hachures (environ
    /// 4,5 pixels / densite) et la finesse des traits (hachures d'environ
    /// 0,6 pixel / densite, contours d'environ 1 pixel / densite, au moins un
    /// pixel physique). 0,5 donne le croquis d'avant : hachures a 9 pixels,
    /// contours de 2 pixels ; vers 2, les hachures se fondent en un grise.
    pub fn set_sketch_density(&mut self, density: f32) {
        self.densite_croquis = if density.is_finite() { density.clamp(0.25, 2.0) } else { 1.0 };
    }

    pub fn sketch_density(&self) -> f32 {
        self.densite_croquis
    }

    /// Rendu `RayTraced` : la matiere d'une piece (`Material::default()` sinon).
    pub fn set_instance_material(&mut self, id: MeshId, material: Material) {
        if let Some(m) = self.maillages.get_mut(&id) {
            m.materiau = material;
        }
    }

    pub fn instance_material(&self, id: MeshId) -> Option<Material> {
        self.maillages.get(&id).map(|m| m.materiau)
    }

    /// Prepare la piece `id` meme cachee (`Style::Hidden`) : ses sommets, ses
    /// aretes (si son instance en montre), son arbre du rendu `RayTraced`
    /// (si c'est le style de la vue) se calculent en tache de fond, apres
    /// ceux des pieces visibles, et sont envoyes au GPU ; la montrer ensuite
    /// ne la fait pas manquer une image. Pour les pieces qu'on montrera au fil
    /// du temps (animation, resultat d'une operation). Non par defaut : une
    /// piece cachee ne coute rien.
    pub fn set_preload(&mut self, id: MeshId, on: bool) {
        if let Some(m) = self.maillages.get_mut(&id) {
            m.precharger = on;
        }
    }

    pub fn preload(&self, id: MeshId) -> bool {
        self.maillages.get(&id).is_some_and(|m| m.precharger)
    }

    /// Rendu `RayTraced` : les echantillons par pixel ou l'image s'arrete de
    /// s'affiner a l'ecran, et ceux de `render` et `render_sheet` (256 par
    /// defaut, au moins 1).
    pub fn set_raytrace_samples(&mut self, samples: u32) {
        self.rt_max = samples.max(1);
    }

    /// Rendu `RayTraced` : la graine du hasard (0 par defaut). La meme graine
    /// donne la meme image, grain compris ; une autre, la meme image avec un
    /// autre grain. Pour une video, en changer a chaque image (son numero) :
    /// sinon le grain reste colle a l'ecran. En changer relance
    /// l'accumulation : dans une fenetre, la laisser fixe.
    pub fn set_raytrace_seed(&mut self, seed: u32) {
        self.graine = seed;
    }

    pub fn raytrace_seed(&self) -> u32 {
        self.graine
    }

    /// Rendus traces (`RayTraced`, `RayTracedRt`) : ajoute une lumiere
    /// rectangulaire ; elle se voit et eclaire, avec des ombres douces. Une
    /// seule est tiree par impact : le temps de rendu depend peu de leur
    /// nombre. Au plus `MAX_LIGHTS` allumees (les premieres ajoutees). Une
    /// lumiere eteinte ou sans surface ne compte pas. Les autres styles les
    /// ignorent, le cadrage (`fit_all`, `bounds`) aussi.
    pub fn add_light(&mut self, light: RectLight) -> LightId {
        let id = LightId(self.prochaine_lumiere);
        self.prochaine_lumiere += 1;
        self.lumieres.insert(id, light);
        id
    }

    /// Change une lumiere (rien si elle a ete retiree).
    pub fn set_light(&mut self, id: LightId, light: RectLight) {
        if let Some(l) = self.lumieres.get_mut(&id) {
            *l = light;
        }
    }

    pub fn light(&self, id: LightId) -> Option<RectLight> {
        self.lumieres.get(&id).copied()
    }

    pub fn lights(&self) -> Vec<LightId> {
        self.lumieres.keys().copied().collect()
    }

    pub fn remove_light(&mut self, id: LightId) {
        self.lumieres.remove(&id);
    }

    /// Les lumieres allumees que les rendus traces prennent, au plus.
    pub const MAX_LIGHTS: usize = super::LAMPES;

    /// Rendus traces : la force du soleil (1 par defaut ; 0 : eteint).
    /// Negative ou non finie : 0 et 1.
    pub fn set_sun_intensity(&mut self, k: f32) {
        self.soleil_force = Self::force(k);
    }

    pub fn sun_intensity(&self) -> f32 {
        self.soleil_force
    }

    /// Rendus traces : la direction vers le soleil, fixe dans la scene.
    /// `None` (par defaut), nulle ou non finie : derriere l'epaule gauche de
    /// l'observateur, il tourne avec la camera (comme en `Shadowed`, que ce
    /// reglage ne change pas).
    pub fn set_sun_direction(&mut self, toward_sun: Option<[f32; 3]>) {
        self.soleil_dir = toward_sun.and_then(|d| Vec3::from(d).try_normalize());
    }

    /// Unitaire.
    pub fn sun_direction(&self) -> Option<[f32; 3]> {
        self.soleil_dir.map(Into::into)
    }

    /// Rendus traces : la force du ciel, la lumiere qui vient de partout
    /// (1 par defaut ; 0 : eteint). Il ne change pas le fond (`set_background`).
    pub fn set_sky_intensity(&mut self, k: f32) {
        self.ciel_force = Self::force(k);
    }

    pub fn sky_intensity(&self) -> f32 {
        self.ciel_force
    }

    /// Rendus traces : l'exposition, un facteur sur toute la lumiere (soleil,
    /// ciel, lumieres) avant la courbe ACES ; 1 par defaut, 2 : un cran de
    /// plus. Le fond et la couleur du sol, qui ne sont pas eclaires, n'en
    /// changent pas.
    pub fn set_exposure(&mut self, k: f32) {
        self.exposition = Self::force(k);
    }

    pub fn exposure(&self) -> f32 {
        self.exposition
    }

    fn force(k: f32) -> f32 {
        if k.is_finite() { k.max(0.0) } else { 1.0 }
    }

    /// Rendus traces : la profondeur de champ (`None` par defaut : tout est
    /// net). Les traits, reperes et etiquettes, dessines par-dessus, restent
    /// nets. Un rayon nul ou une distance hors de portee (nulle, negative,
    /// non finie) : comme `None`.
    pub fn set_lens(&mut self, lens: Option<Lens>) {
        self.lentille = lens.filter(|l| l.radius.is_finite() && l.radius > 0.0 && l.focus_distance.is_finite() && l.focus_distance > 0.0);
    }

    pub fn lens(&self) -> Option<Lens> {
        self.lentille
    }

    /// Rendus `Shadowed` et `RayTraced` : le sol (a z = 0, ou `set_ground_height`), qui ne montre que les ombres des
    /// pieces (oui par defaut ; vu d'en dessous, il n'y est pas).
    pub fn set_ground_shadows(&mut self, on: bool) {
        self.sol = on;
    }

    /// Rendus `Shadowed` et `RayTraced` : la hauteur du sol (`set_ground_shadows`),
    /// le plan Z = `z` (0 par defaut). Les ombres s'y portent et il cache ce
    /// qui passe dessous ; une piece qui descend sous z = 0 (centree sur
    /// l'origine) s'y pose entiere si `z` est le bas de la scene. La grille
    /// et les axes restent a z = 0.
    pub fn set_ground_height(&mut self, z: f32) {
        self.hauteur_sol = if z.is_finite() { z } else { 0.0 };
    }

    pub fn ground_height(&self) -> f32 {
        self.hauteur_sol
    }

    /// L'opacite du sol (`set_ground_shadows`), de 0 a 1 (1 par defaut), pour
    /// le faire apparaitre ou disparaitre en fondu. `Shadowed` : son ombre
    /// est d'autant plus legere ; `RayTraced` : l'image est le melange, a ce
    /// facteur, de la scene avec le sol et sans lui (ce qui passe dessous
    /// apparait). La grille (`show_grid`), dans tous les rendus, s'efface
    /// avec lui. 0 : comme sans sol et sans grille ; 1 : rien ne change.
    /// Ramenee dans 0..1 ; non finie : 1.
    pub fn set_ground_opacity(&mut self, a: f32) {
        self.opacite_sol = if a.is_finite() { a.clamp(0.0, 1.0) } else { 1.0 };
    }

    pub fn ground_opacity(&self) -> f32 {
        self.opacite_sol
    }

    /// Rendu `RayTraced` : debruiter l'image tant que les echantillons sont
    /// peu nombreux (filtre qui respecte les aretes, guide par la normale, la
    /// distance et la couleur des pieces), puis passer en douceur a l'image
    /// accumulee brute a l'approche de `set_raytrace_samples` (oui par defaut).
    pub fn set_raytrace_denoise(&mut self, on: bool) {
        self.debruiteur = on;
    }

    pub fn raytrace_denoise(&self) -> bool {
        self.debruiteur
    }

    /// Rendu `RayTraced` : tracer aussi pendant les gestes (non par defaut :
    /// la vue passe alors en `Shaded`). Chaque image du geste repart de zero,
    /// avec autant d'echantillons que le budget de l'image en permet, debruitee
    /// avec l'historique des images precedentes, reprojete (pour moitie au plus)
    /// ; a l'arret, l'accumulation continue.
    pub fn set_raytrace_during_gestures(&mut self, on: bool) {
        self.rt_gestes = on;
    }

    pub fn raytrace_during_gestures(&self) -> bool {
        self.rt_gestes
    }

    /// Un texte en haut a gauche de la vue (`None` par defaut) : une ou
    /// plusieurs lignes (separees par `\n`), police de l'interface en 14 px,
    /// sur un fond translucide clair ou sombre selon le fond de la vue. Sans
    /// evenement ni curseur (les clics passent au travers). Aussi dans
    /// `render` et `render_sheet` (dans la case Iso, sous son nom).
    pub fn set_caption(&mut self, text: Option<String>) {
        self.legende = text.filter(|t| !t.is_empty());
    }

    pub fn caption(&self) -> Option<&str> {
        self.legende.as_deref()
    }

    /// Un texte centre en haut de la vue (annotation, sous-titre en haut),
    /// `None` ou vide : rien. Police de l'interface a 4 % du plus petit cote de la
    /// vue (18 px au moins ; 43 px en 1080 x 1920 comme en 1920 x 1080), a autant du haut ; a la ligne aux
    /// mots au-dela de 80 % de la largeur, `\n` force une ligne ; lignes
    /// centrees, sur un fond translucide arrondi clair ou sombre selon le
    /// fond de la vue (comme `set_caption`, qui reste a part). Sans evenement
    /// ni curseur (les clics passent au travers). Dans tous les styles, et
    /// dans `render` et `render_with_samples` (tailles selon l'image).
    pub fn set_banner(&mut self, text: Option<String>) {
        self.banniere = text.filter(|t| !t.trim().is_empty());
    }

    pub fn banner(&self) -> Option<&str> {
        self.banniere.as_deref()
    }

    /// Ou poser la banniere : `None` (par defaut), en haut, a 4 % du plus
    /// petit cote ; `Some(f)`, le haut de son cadre a `f` fois la hauteur de
    /// la vue depuis le haut (0 a 1 ; 0,1 : sous une barre qui couvre le
    /// dixieme du haut). Meme police, meme fond, toujours centree en largeur ;
    /// a l'ecran comme dans `render`. Hors de 0..1, ramene dedans ; non fini : `None`.
    pub fn set_banner_top(&mut self, top: Option<f32>) {
        self.banniere_haut = top.filter(|f| f.is_finite()).map(|f| f.clamp(0.0, 1.0));
    }

    pub fn banner_top(&self) -> Option<f32> {
        self.banniere_haut
    }

    /// La largeur au-dela de laquelle la banniere passe a la ligne, en part
    /// de la largeur de la vue : `None` (par defaut), 80 % ; `Some(0.7)`
    /// laisse 15 % libres de chaque cote (la banniere reste centree). Entre
    /// 0,05 et 1 ; non fini : `None`. A l'ecran comme dans `render`.
    pub fn set_banner_max_width(&mut self, width: Option<f32>) {
        self.banniere_largeur = width.filter(|f| f.is_finite()).map(|f| f.clamp(0.05, 1.0));
    }

    pub fn banner_max_width(&self) -> Option<f32> {
        self.banniere_largeur
    }

    /// Les tailles de la banniere dans une vue (ou une image) de `l` x `h`.
    pub(crate) fn place_banniere(&self, l: f32, h: f32) -> super::PlaceBanniere {
        super::place_banniere(l, h, self.banniere_haut, self.banniere_largeur)
    }

    /// Rendu `RayTraced` : les echantillons par pixel deja accumules a l'ecran
    /// (0 pendant un geste, sauf avec `set_raytrace_during_gestures`).
    pub fn raytrace_progress(&self) -> u32 {
        match self.rt_compteur.load(Ordering::Relaxed) {
            u32::MAX => 0,
            n => n,
        }
    }

    /// Path tracing a l'ecran (`RayTraced` ou `RayTracedRt`) : echantillons
    /// accumules et vises, depuis combien de temps, combien par seconde (le
    /// temps pour atteindre le nombre vise, une fois fini).
    pub fn raytrace_stats(&self) -> RaytraceStats {
        let samples = self.raytrace_progress().min(self.rt_max);
        let chrono = self.rt_chrono.lock().map(|c| (c.debut, c.duree, c.coeurs)).unwrap_or((None, None, false));
        let elapsed = chrono.1.or(chrono.0.map(|d| d.elapsed())).unwrap_or_default();
        let s = elapsed.as_secs_f64();
        RaytraceStats {
            samples,
            target: self.rt_max,
            elapsed,
            samples_per_second: if s > 0.0 { samples as f64 / s } else { 0.0 },
            finished: samples >= self.rt_max,
            rt_cores: chrono.2,
        }
    }

    /// La machine a-t-elle un device Vulkan avec ray query (`RayTracedRt`
    /// trace alors avec les coeurs RT, sinon il se rabat sur `RayTraced`) ?
    /// Le premier appel ouvre ce device (une fois pour tout le programme).
    pub fn rt_cores_available() -> bool {
        super::PontRt::materiel().is_ok()
    }

    /// Appelle `f` si un device graphique de la vue 3D est perdu (celui de la
    /// fenetre, celui des coeurs RT, celui du rendu hors fenetre), avec le
    /// device, la raison et le message de wgpu, par exemple
    /// « view3d : device fenetre perdu : Out of memory ». Pour toutes les vues
    /// du programme (remplace le rappel precedent) ; peut etre donne avant ou
    /// apres l'ouverture des devices. `f` peut etre appele depuis un autre
    /// fil. Sans rappel, le texte va sur la sortie d'erreur.
    pub fn on_device_lost(f: impl Fn(&str) + Send + Sync + 'static) {
        sur_perte(Arc::new(f));
    }

    /// Comme `render`, avec `samples` echantillons par pixel en `RayTraced`
    /// (plus il y en a, moins il reste de bruit ; le debruiteur, s'il est actif,
    /// s'efface a l'approche de `set_raytrace_samples`, pas de `samples`).
    pub fn render_with_samples(&self, width: u32, height: u32, view: Option<StdView>, samples: u32) -> Result<Image, String> {
        self.rendre(width, height, view, samples)
    }

    /// Option `testing` : un geste rejoue sans fenetre, par le meme chemin
    /// que le widget a l'ecran (preparation, rendu progressif, debruiteur des
    /// gestes, `RayTracedRt` compris), la camera de l'image `i` etant
    /// `cameras[i]` (repeter la derniere pour l'arret). Rend, par image, les
    /// echantillons accumules, sa duree (ms, attente du GPU comprise) et
    /// l'image elle-meme si `read(i)` (lue apres la mesure). Pour chercher un
    /// defaut qui ne se voit que pendant un geste.
    ///
    /// ```ignore
    /// let mut cameras = vec![vue.camera(); 40];
    /// for (i, c) in cameras.iter_mut().enumerate().take(32) { c.yaw += i as f32; }
    /// for (i, (n, ms, image)) in vue.record_gesture(1600, 1000, &cameras, &|_| true)?.into_iter().enumerate() {
    ///     if let Some(image) = image { image.save_png(format!("geste_{i}.png"))?; }
    /// }
    /// ```
    #[cfg(feature = "testing")]
    pub fn record_gesture(&self, width: u32, height: u32, cameras: &[Camera], read: &dyn Fn(usize) -> bool) -> Result<Vec<(u32, f64, Option<Image>)>, String> {
        super::gpu::mesurer_un_geste(self, width, height, cameras, read)
    }

    /// Ce qui change le rendu `RayTraced` (l'accumulation repart de zero) :
    /// camera, fond, coupe, sol, et pour chaque piece sa geometrie, ses
    /// couleurs, son instance et sa matiere.
    pub(crate) fn signature_rt(&self) -> u64 {
        use std::hash::{Hash, Hasher};
        let mut h = std::collections::hash_map::DefaultHasher::new();
        (format!("{:?}", self.camera), self.signature_scene_rt()).hash(&mut h);
        h.finish()
    }

    /// `signature_rt` sans la camera : quand elle seule change, c'est une
    /// navigation (le traceur y prend un budget reduit).
    pub(crate) fn signature_scene_rt(&self) -> u64 {
        use std::hash::{Hash, Hasher};
        let mut h = std::collections::hash_map::DefaultHasher::new();
        format!("{:?}{:?}{}{}{}{}", self.fond, self.coupe, self.sol, self.hauteur_sol, self.opacite_sol, self.opacite_coupe).hash(&mut h);
        self.graine.hash(&mut h);
        format!("{:?}{:?}{}{}{}{:?}", self.lumieres, self.soleil_dir, self.soleil_force, self.ciel_force, self.exposition, self.lentille).hash(&mut h);
        for (id, m) in &self.maillages {
            (id.0, m.version, m.version_couleurs).hash(&mut h);
            format!("{:?}{:?}", m.instance, m.materiau).hash(&mut h);
        }
        h.finish()
    }

    /// Ce qui fait preparer quelque chose hors du fil de l'interface : les
    /// pieces (geometrie, couleurs, avance), le style (l'arbre du rendu en
    /// `RayTraced`). Le widget redemande une image quand elle change.
    pub(crate) fn signature_preparation(&self) -> u64 {
        use std::hash::{Hash, Hasher};
        let mut h = std::collections::hash_map::DefaultHasher::new();
        std::mem::discriminant(&self.style_rendu).hash(&mut h);
        self.maillages.len().hash(&mut h);
        for (id, m) in &self.maillages {
            (id.0, m.version, m.version_couleurs, m.precharger).hash(&mut h);
        }
        h.finish()
    }

    /// Le fond tel qu'on le voit : le papier en `Sketch`.
    pub(crate) fn fond_effectif(&self) -> [f32; 4] {
        if self.style_rendu == RenderStyle::Sketch { PAPIER } else { self.fond }
    }

    /// Le fond (tel qu'on le voit) est-il clair (luminance au-dessus de
    /// 0,5) ? La grille, les noms des axes passent alors en gris fonce.
    pub(crate) fn fond_clair(&self) -> bool {
        luminance(self.fond_effectif()) > 0.5
    }

    /// Envoyer `View3dEvent::Hovered` (oui par defaut ; chaque mouvement de
    /// souris lance alors un rayon : a couper pour des millions de triangles).
    pub fn set_hover_events(&mut self, on: bool) {
        self.survol = on;
    }

    /// Envoyer `View3dEvent::Pointer` a chaque mouvement sans bouton (non par
    /// defaut) : pour l'apercu d'un outil au survol.
    pub fn set_pointer_events(&mut self, on: bool) {
        self.pointeur = on;
    }

    /// Les touches de la navigation SketchUp (O, H, Z, Echap ; oui par
    /// defaut). Sans elles, Maj + Z (tout cadrer) reste.
    pub fn set_nav_keys(&mut self, on: bool) {
        self.cles_navigation = on;
    }

    /// Envoyer les touches a l'application (`View3dEvent::Key`, non par
    /// defaut) : celles que la vue ne prend pas, sans Ctrl, Alt ni Logo, quand
    /// le curseur est sur la vue et que le dernier clic n'a pas eu lieu
    /// ailleurs. Elles sont alors capturees, sauf un raccourci declare
    /// (`Window::add_shortcut`, celui de l'ecran affiche ; Echap seul sous une
    /// modale) : comme un accelerateur de menu, il passe avant, la fenetre
    /// l'execute une fois et la vue ne publie rien pour son appui ni son
    /// relache. Les touches de navigation SketchUp passent encore avant lui.
    /// (Un autre widget qui a le focus, l'editeur, les recoit
    /// quand meme : c'est pourquoi un clic ailleurs les rend.)
    pub fn set_key_events(&mut self, on: bool) {
        self.cles_application = on;
    }

    /// Ctrl + molette pour l'application (`View3dEvent::Wheel`, non par
    /// defaut) au lieu du zoom : la taille d'un pinceau... La molette seule
    /// zoome toujours ; Maj + molette aussi, sauf `set_shift_wheel_events`.
    pub fn set_wheel_events(&mut self, on: bool) {
        self.molette = on;
    }

    /// Maj + molette pour l'application (`View3dEvent::Wheel`, non par
    /// defaut) au lieu du zoom : avancer ou reculer un plan de coupe...
    /// Independant de `set_wheel_events` (Ctrl + molette) ; `modifiers` dit
    /// lesquelles sont tenues (Ctrl + Maj + molette va a l'application si
    /// l'une des deux options est mise). Quand le pilote change Maj + molette
    /// en defilement horizontal (Windows, selon la souris), le cran est lu en
    /// x, de meme signe que la molette verticale.
    pub fn set_shift_wheel_events(&mut self, on: bool) {
        self.molette_maj = on;
    }

    /// Alt + molette pour l'application (`View3dEvent::Wheel`, non par
    /// defaut) au lieu du zoom : un reglage fin... Independant de Ctrl et de
    /// Maj ; plusieurs touches tenues : a l'application si l'une a son option.
    /// (Sous Windows, Alt relache ne reveille pas de menu : les fenetres n'ont
    /// pas de menu natif.)
    pub fn set_alt_wheel_events(&mut self, on: bool) {
        self.molette_alt = on;
    }

    /// Rend les touches a la vue sans clic dedans, comme si on venait d'y
    /// cliquer : elle les reprend quand le curseur est dessus, jusqu'au
    /// prochain clic ailleurs. A appeler quand un outil est choisi par la barre
    /// d'outils ou un raccourci (un clic sur un bouton n'est pas un clic dans
    /// l'editeur : celui-ci n'a plus le focus).
    pub fn claim_keys(&mut self) {
        self.reprise_cles += 1;
    }

    /// Le curseur sur la vue (celui de l'outil de l'application).
    pub fn set_cursor(&mut self, cursor: Cursor) {
        self.curseur = cursor;
    }

    /// Le rayon sous le pixel (`x`, `y`) d'une vue `width` x `height`.
    pub fn ray(&self, x: f32, y: f32, width: f32, height: f32) -> Ray {
        let (o, d) = self.rayon(x, y, width, height);
        Ray { origin: o.into(), dir: d.into() }
    }

    /// La facon de naviguer a la souris (`Navigation::Default` sinon).
    pub fn set_navigation(&mut self, navigation: Navigation) {
        self.navigation = navigation;
        self.outil = NavTool::Select;
    }

    pub fn navigation(&self) -> Navigation {
        self.navigation
    }

    /// L'outil du bouton gauche (navigation `SketchUp`) ; les touches O, H, Z
    /// et Echap le changent aussi, dans le document.
    pub fn set_nav_tool(&mut self, tool: NavTool) {
        self.outil = tool;
    }

    pub fn nav_tool(&self) -> NavTool {
        self.outil
    }

    /// La boite (min, max) des maillages visibles, dans la scene.
    pub fn bounds(&self) -> Option<([f32; 3], [f32; 3])> {
        self.boite().map(|(a, b)| (a.into(), b.into()))
    }

    /// Ce qui est sous le pixel (`x`, `y`) d'une image `width` x `height`
    /// vue par la camera (le meme calcul que la souris).
    pub fn pick(&self, x: f32, y: f32, width: f32, height: f32) -> Option<Hit> {
        let (o, d) = self.rayon(x, y, width, height);
        let maillage = self.lancer(o, d);
        let Some(repere) = self.repere_sous(x, y, width, height, o, d, maillage.map(|h| h.distance)) else { return maillage };
        let distance = (Vec3::from(repere.position) - o).dot(d);
        Some(match maillage {
            Some(h) => Hit { point: repere.position, distance, marker: Some(repere.tag), ..h },
            None => Hit {
                mesh: MeshId(0),
                tag: 0,
                triangle: usize::MAX,
                point: repere.position,
                normal: (-d).into(),
                distance,
                marker: Some(repere.tag),
            },
        })
    }

    /// Le repere sous le pixel (`x`, `y`), a `TOLERANCE` pixels pres : le plus
    /// proche du curseur. Un repere qui n'est pas « devant tout » ne compte pas
    /// la ou le maillage touche (a la distance `devant`) le cache.
    #[allow(clippy::too_many_arguments)]
    fn repere_sous(&self, x: f32, y: f32, l: f32, h: f32, o: Vec3, d: Vec3, devant: Option<f32>) -> Option<Marker> {
        const TOLERANCE: f32 = 3.0;
        if self.reperes.is_empty() {
            return None;
        }
        let (centre, rayon) = self.sphere();
        let vue_proj = self.camera.projection(l.max(1.0) / h.max(1.0), centre, rayon) * self.camera.vue();
        let mut meilleur: Option<(f32, Marker)> = None;
        for m in self.reperes.iter() {
            let p = Vec3::from(m.position);
            let c = vue_proj * p.extend(1.0);
            if c.w <= 0.0 {
                continue;
            }
            let (sx, sy) = ((c.x / c.w + 1.0) * 0.5 * l, (1.0 - c.y / c.w) * 0.5 * h);
            let (dx, dy) = ((sx - x).abs(), (sy - y).abs());
            let demi = m.size_px * 0.5 + TOLERANCE;
            let ecart = if m.shape == MarkerShape::Circle { (dx * dx + dy * dy).sqrt() } else { dx.max(dy) };
            if ecart > demi {
                continue;
            }
            if !m.on_top
                && let Some(t) = devant
            {
                let t_repere = (p - o).dot(d);
                if t < t_repere - (0.01 * t_repere.abs() + 1e-4 * rayon) {
                    continue;
                }
            }
            if meilleur.is_none_or(|(e, _)| ecart < e) {
                meilleur = Some((ecart, *m));
            }
        }
        meilleur.map(|(_, m)| m)
    }

    /// Dessine la scene hors fenetre, `width` x `height` pixels. `view` :
    /// oriente et cadre sur cette vue standard (sur une copie de la camera) ;
    /// `None` : la camera actuelle. Coupe, styles, surbrillance et traits compris ;
    /// en `RayTraced`, `set_raytrace_samples` echantillons par pixel.
    pub fn render(&self, width: u32, height: u32, view: Option<StdView>) -> Result<Image, String> {
        self.rendre(width, height, view, self.rt_max)
    }

    /// `render` avec `echantillons` par pixel en `RayTraced` ; le debruiteur
    /// s'efface toujours a l'approche de `rt_max`.
    fn rendre(&self, width: u32, height: u32, view: Option<StdView>, echantillons: u32) -> Result<Image, String> {
        let mut v = self.clone();
        if let Some(s) = view {
            v.camera.orienter(s);
            v.cadrer(width as f32 / height.max(1) as f32);
        }
        let mut image = Gpu::hors_ecran(&v, width.max(1), height.max(1), echantillons.max(1))?;
        v.ecrire_lettres(&mut image, 0.0);
        for (k, [x, y]) in super::places_des_etiquettes(&v, [image.width as f32, image.height as f32]) {
            image.etiquette(&v.etiquettes[k], x, y, 1.0);
        }
        if let Some(t) = &v.legende {
            image.legende(t, super::LEGENDE_COIN, super::LEGENDE_COIN, 1.0, v.fond_clair());
        }
        if let Some(t) = &v.banniere {
            image.banniere(t, &v.place_banniere(image.width as f32, image.height as f32), v.fond_clair());
        }
        Ok(image)
    }

    /// Les noms des axes infinis (`set_axis_labels`) sur une image rendue
    /// hors fenetre, comme a l'ecran : police de l'interface, 15 pixels,
    /// sans fond, gris fonce sur un fond clair et gris clair sur un fond
    /// sombre ; rien en haut et en bas sur `bandeaux` pixels.
    fn ecrire_lettres(&self, image: &mut Image, bandeaux: f32) {
        let haut = super::LETTRE_AXES;
        let [r, g, b] = super::encre_des_lettres(self.fond_clair());
        let color = [r as f32 / 255.0, g as f32 / 255.0, b as f32 / 255.0, 1.0];
        for (k, [x, y]) in super::places_des_lettres(self, [image.width as f32, image.height as f32], haut, bandeaux) {
            let lettre = OverlayLabel { text: ["X", "Y", "Z"][k].to_string(), color, background: None, size_px: haut, ..Default::default() };
            image.etiquette(&lettre, x, y, 1.0);
        }
    }

    /// Planche de quatre vues, `size` x `size` pixels : Iso (perspective) ;
    /// Front, Top, Right (orthographiques : les proportions se lisent). Chaque
    /// case porte son nom, son orientation, et les dimensions de la scene.
    pub fn render_sheet(&self, size: u32) -> Result<Image, String> {
        let t = (size / 2).max(16);
        let fond = Image::octets(self.fond_effectif());
        let mut planche = Image::new(2 * t, 2 * t, fond);
        let cases = [
            (StdView::Iso, false, "ISO"),
            (StdView::Front, true, "FRONT  X+ RIGHT  Z+ UP"),
            (StdView::Top, true, "TOP  X+ RIGHT  Y+ UP"),
            (StdView::Right, true, "RIGHT  Y+ RIGHT  Z+ UP"),
        ];
        let echelle = if t >= 400 { 2 } else { 1 };
        let dimensions = self.boite().map(|(a, b)| {
            let d = b - a;
            format!("X {:.1}  Y {:.1}  Z {:.1}", d.x, d.y, d.z)
        });
        for (k, (vue, ortho, nom)) in cases.into_iter().enumerate() {
            let mut v = self.clone();
            v.camera.ortho = ortho;
            v.camera.orienter(vue);
            v.cadrer(1.0);
            let mut image = Gpu::hors_ecran(&v, t, t, self.rt_max)?;
            v.ecrire_lettres(&mut image, (8 + 7 * echelle) as f32);
            image.texte(6, 6, nom, echelle, [255, 255, 255, 255]);
            if k == 0
                && let Some(t) = &self.legende
            {
                image.legende(t, 6.0, (6 + 10 * echelle + 4) as f32, echelle as f32, v.fond_clair());
            }
            if let Some(d) = &dimensions {
                image.texte(6, t.saturating_sub(6 + 7 * echelle), d, echelle, [255, 255, 255, 255]);
            }
            // Les etiquettes en dernier : par-dessus le nom de la case et les dimensions.
            for (e, [x, y]) in super::places_des_etiquettes(&v, [t as f32, t as f32]) {
                image.etiquette(&v.etiquettes[e], x, y, echelle as f32);
            }
            planche.coller(&image, (k as u32 % 2) * t, (k as u32 / 2) * t);
        }
        let trait_ = [90, 90, 90, 255];
        planche.rectangle(t, 0, 1, 2 * t, trait_);
        planche.rectangle(0, t, 2 * t, 1, trait_);
        Ok(planche)
    }

    // --- interne ---------------------------------------------------------

    fn verifier(data: MeshData) -> (Arc<Geometrie>, Option<Couleurs>) {
        let n = data.positions.len();
        assert!(data.indices.len().is_multiple_of(3), "MeshData : trois indices par triangle");
        assert!(data.indices.iter().all(|&i| (i as usize) < n), "MeshData : un indice depasse les positions");
        if let Some(v) = &data.normals {
            assert_eq!(v.len(), n, "MeshData : une normale par sommet");
        }
        if let Some(v) = &data.colors {
            assert_eq!(v.len(), n, "MeshData : une couleur par sommet");
        }
        let (mut min, mut max) = (Vec3::splat(f32::MAX), Vec3::splat(f32::MIN));
        for p in &data.positions {
            min = min.min(Vec3::from(*p));
            max = max.max(Vec3::from(*p));
        }
        if n == 0 {
            (min, max) = (Vec3::ZERO, Vec3::ZERO);
        }
        let g = Geometrie { positions: data.positions, indices: data.indices, normales: data.normals, min, max, arbre: OnceLock::new(), demande: AtomicBool::new(false) };
        (Arc::new(g), data.colors.map(Arc::new))
    }

    pub(crate) fn cadrer(&mut self, aspect: f32) {
        if let Some((a, b)) = self.boite() {
            self.camera.cadrer(a, b, aspect);
        }
    }

    /// La boite des maillages visibles.
    pub(crate) fn boite(&self) -> Option<(Vec3, Vec3)> {
        self.boite_de(|_| true)
    }

    /// La boite des maillages visibles qui comptent pour la grille (`Instance::in_grid`).
    pub(crate) fn boite_grille(&self) -> Option<(Vec3, Vec3)> {
        self.boite_de(|i| i.in_grid)
    }

    fn boite_de(&self, garder: impl Fn(&Instance) -> bool) -> Option<(Vec3, Vec3)> {
        let mut b: Option<(Vec3, Vec3)> = None;
        for m in self.maillages.values() {
            if m.instance.style == Style::Hidden || m.geometrie.positions.is_empty() || !garder(&m.instance) {
                continue;
            }
            let t = Mat4::from_cols_array_2d(&m.instance.transform);
            let (mn, mx) = (m.geometrie.min, m.geometrie.max);
            for k in 0..8 {
                let c = t.transform_point3(Vec3::new(
                    if k & 1 == 0 { mn.x } else { mx.x },
                    if k & 2 == 0 { mn.y } else { mx.y },
                    if k & 4 == 0 { mn.z } else { mx.z },
                ));
                b = Some(match b {
                    Some((a, z)) => (a.min(c), z.max(c)),
                    None => (c, c),
                });
            }
        }
        b
    }

    /// La sphere qui contient la scene (maillages, traits, grille) : pour la
    /// profondeur (la grille n'est pas coupee par les plans de la camera).
    pub(crate) fn sphere(&self) -> (Vec3, f32) {
        let boite = self.boite();
        let mut b = boite;
        let grille = self.grille_xy().map(|(_, x, y)| [Vec3::new(x[0], y[0], 0.0), Vec3::new(x[1], y[1], 0.0)]);
        let traits = self.lignes.iter().flat_map(|l| [Vec3::from(l.a), Vec3::from(l.b)]);
        for p in traits.chain(grille.into_iter().flatten()) {
            b = Some(match b {
                Some((a, z)) => (a.min(p), z.max(p)),
                None => (p, p),
            });
        }
        match b {
            Some((a, z)) => ((a + z) * 0.5, ((z - a).length() * 0.5).max(1e-3)),
            None => (Vec3::ZERO, 1.0),
        }
    }

    /// Les traits a dessiner : la couche libre, les axes, la grille.
    pub(crate) fn tous_les_traits(&self) -> Vec<Line> {
        let mut traits: Vec<Line> = self.lignes.iter().copied().collect();
        let boite = self.boite();
        if self.axes && self.style_axes == AxesStyle::Gizmo {
            let (_, r) = self.sphere();
            let l = if boite.is_some() { r * 1.2 } else { 1.0 };
            for (k, c) in [[0.9, 0.25, 0.25, 1.0], [0.3, 0.8, 0.3, 1.0], [0.3, 0.45, 0.95, 1.0]].into_iter().enumerate() {
                let mut b = [0.0; 3];
                b[k] = l;
                traits.push(Line { a: [0.0; 3], b, color: c });
            }
        }
        // Vue exactement par la tranche, la grille n'est qu'un trait, sur l'axe X : non.
        let (oeil, avant) = (self.camera.oeil(), self.camera.avant());
        let tranche = avant.z.abs() < 1e-3 && (self.camera.ortho || oeil.z.abs() < 1e-3 * self.camera.distance.max(1e-6));
        if let Some((pas, [x0, x1], [y0, y1])) = self.grille_xy().filter(|_| !tranche && self.opacite_sol > 0.0) {
            // Les axes infinis passent sur les lignes x = 0 et y = 0 : elles les cacheraient.
            let sur_un_axe = |v: f32| self.axes && self.style_axes == AxesStyle::SketchUp && v.abs() < pas * 0.5;
            // Un gris lisible sur le fond : moyen sur un fond sombre, clair sur
            // un gris moyen, fonce sur un fond clair.
            let mut c = match luminance(self.fond_effectif()) {
                // Le croquis : des traits de construction bleu clair.
                _ if self.style_rendu == RenderStyle::Sketch => [0.38, 0.58, 0.9, 0.55],
                l if l < 0.15 => [0.4, 0.4, 0.45, 0.5],
                l if l < 0.3 => [0.56, 0.56, 0.6, 0.5],
                l if l < 0.6 => [0.78, 0.78, 0.82, 0.55],
                _ => [0.25, 0.25, 0.3, 0.5],
            };
            // Elle s'efface avec le sol (`set_ground_opacity`).
            c[3] *= self.opacite_sol;
            let mut x = x0;
            while x <= x1 + pas * 0.5 {
                if !sur_un_axe(x) {
                    traits.push(Line { a: [x, y0, 0.0], b: [x, y1, 0.0], color: c });
                }
                x += pas;
            }
            let mut y = y0;
            while y <= y1 + pas * 0.5 {
                if !sur_un_axe(y) {
                    traits.push(Line { a: [x0, y, 0.0], b: [x1, y, 0.0], color: c });
                }
                y += pas;
            }
        }
        traits
    }

    /// La grille (dans le plan z = 0) : son pas et ses bornes en x et en y.
    /// Au moins 5 pas autour de l'origine, etendue a la boite des maillages
    /// `in_grid` ; pas plus de 200 traits par sens (le pas grandit au besoin).
    pub(crate) fn grille_xy(&self) -> Option<(f32, [f32; 2], [f32; 2])> {
        let mut pas = self.grille?;
        let boite = self.boite_grille();
        let m = Vec3::new(5.0 * pas, 5.0 * pas, 0.0);
        let (a, z) = match boite {
            Some((a, z)) => (a.min(-m), z.max(m)),
            None => (-m, m),
        };
        while ((z.x - a.x).max(z.y - a.y) + 2.0 * pas) / pas > 200.0 {
            pas *= 2.0;
        }
        let x = [((a.x / pas).floor() - 1.0) * pas, ((z.x / pas).ceil() + 1.0) * pas];
        let y = [((a.y / pas).floor() - 1.0) * pas, ((z.y / pas).ceil() + 1.0) * pas];
        Some((pas, x, y))
    }

    pub(crate) fn rayon(&self, x: f32, y: f32, l: f32, h: f32) -> (Vec3, Vec3) {
        let (c, r) = self.sphere();
        let recul = (self.camera.oeil() - c).length() + 4.0 * r;
        self.camera.rayon(x, y, l, h, recul)
    }

    /// Le point sous le pixel : ce que touche le rayon, sinon le plan qui
    /// passe par le point vise, face a la camera.
    pub(crate) fn point_sous(&self, x: f32, y: f32, l: f32, h: f32) -> Vec3 {
        let (o, d) = self.rayon(x, y, l, h);
        if let Some(hit) = self.lancer(o, d) {
            return Vec3::from(hit.point);
        }
        let avant = self.camera.avant();
        let denominateur = d.dot(avant);
        if denominateur.abs() < 1e-6 {
            return self.camera.cible();
        }
        o + d * ((self.camera.cible() - o).dot(avant) / denominateur)
    }

    /// Le triangle le plus proche le long du rayon (`d` unitaire), du cote
    /// garde par la coupe.
    pub(crate) fn lancer(&self, o: Vec3, d: Vec3) -> Option<Hit> {
        self.lancer_parmi(o, d, |i| i.pickable)
    }

    /// Le point le plus proche le long du rayon sur une piece qui cache ce
    /// qui est derriere : pleine et opaque (ni fantome, ni fil de fer, ni
    /// translucide ; designable ou non).
    pub(crate) fn lancer_opaque(&self, o: Vec3, d: Vec3) -> Option<Hit> {
        self.lancer_parmi(o, d, |i| i.style == Style::Solid && i.color[3] >= 0.999)
    }

    /// `lancer`, sur les maillages visibles que `garder` retient.
    fn lancer_parmi(&self, o: Vec3, d: Vec3, garder: impl Fn(&Instance) -> bool) -> Option<Hit> {
        let coupe = self.coupe.map(|s| (Vec3::from(s.normal).normalize_or_zero(), Vec3::from(s.point)));
        let mut meilleur: Option<Hit> = None;
        for (id, m) in &self.maillages {
            let inst = &m.instance;
            if inst.style == Style::Hidden || !garder(inst) {
                continue;
            }
            let modele = Mat4::from_cols_array_2d(&inst.transform);
            let inverse = modele.inverse();
            let (lo, ld) = (inverse.transform_point3(o), inverse.transform_vector3(d));
            let g = &m.geometrie;
            if !Self::touche_boite(lo, ld, g.min, g.max) {
                continue;
            }
            // Le cote retire par la coupe ne se touche pas.
            let garder = |s: f32| coupe.is_none_or(|(n, q)| inst.ignore_section || n.dot(o + d * s - q) <= 0.0);
            let borne = meilleur.as_ref().map_or(f32::INFINITY, |h| h.distance);
            let Some((t, s)) = g.plus_proche(lo, ld, borne, garder) else { continue };
            let [a, b, c] = ArbreRayons::triangle(g, t);
            let normale = (Mat3::from_mat4(inverse).transpose() * (b - a).cross(c - a)).normalize_or_zero();
            meilleur = Some(Hit { mesh: *id, tag: m.etiquette, triangle: t, point: (o + d * s).into(), normal: normale.into(), distance: s, marker: None });
        }
        meilleur
    }

    fn touche_boite(o: Vec3, d: Vec3, mn: Vec3, mx: Vec3) -> bool {
        let marge = (mx - mn).max_element() * 1e-4 + 1e-6;
        let (mn, mx) = (mn - Vec3::splat(marge), mx + Vec3::splat(marge));
        let (mut t0, mut t1) = (f32::MIN, f32::MAX);
        for k in 0..3 {
            if d[k].abs() < 1e-12 {
                if o[k] < mn[k] || o[k] > mx[k] {
                    return false;
                }
            } else {
                let (a, b) = ((mn[k] - o[k]) / d[k], (mx[k] - o[k]) / d[k]);
                t0 = t0.max(a.min(b));
                t1 = t1.min(a.max(b));
            }
        }
        t1 >= t0.max(0.0)
    }

    /// Moller-Trumbore, des deux cotes ; la distance le long du rayon.
    pub(crate) fn touche_triangle(o: Vec3, d: Vec3, a: Vec3, b: Vec3, c: Vec3) -> Option<f32> {
        let (e1, e2) = (b - a, c - a);
        let p = d.cross(e2);
        let det = e1.dot(p);
        if det.abs() < 1e-12 {
            return None;
        }
        let inv = 1.0 / det;
        let s = o - a;
        let u = s.dot(p) * inv;
        if !(0.0..=1.0).contains(&u) {
            return None;
        }
        let q = s.cross(e1);
        let v = d.dot(q) * inv;
        if v < 0.0 || u + v > 1.0 {
            return None;
        }
        let t = e2.dot(q) * inv;
        (t > 1e-7).then_some(t)
    }
}

#[cfg(feature = "view3d")]
impl Default for View3d {
    fn default() -> Self {
        Self::new()
    }
}

#[cfg(all(test, feature = "view3d"))]
mod tests {
    use super::*;
    use crate::view3d::{Camera, StdView};

    /// Cube de cote 2 centre a l'origine, triangles tournes vers l'exterieur.
    fn cube() -> MeshData {
        let positions: Vec<[f32; 3]> = (0..8).map(|i| [if i & 1 == 0 { -1.0 } else { 1.0 }, if i & 2 == 0 { -1.0 } else { 1.0 }, if i & 4 == 0 { -1.0 } else { 1.0 }]).collect();
        let quads = [[0, 1, 3, 2], [4, 5, 7, 6], [0, 1, 5, 4], [2, 3, 7, 6], [0, 2, 6, 4], [1, 3, 7, 5]];
        let mut indices = vec![];
        for q in quads {
            for tri in [[q[0], q[1], q[2]], [q[0], q[2], q[3]]] {
                let [a, b, c] = tri.map(|i: u32| Vec3::from(positions[i as usize]));
                // Exterieur : la normale s'eloigne du centre.
                if (b - a).cross(c - a).dot((a + b + c) / 3.0) > 0.0 {
                    indices.extend(tri);
                } else {
                    indices.extend([tri[0], tri[2], tri[1]]);
                }
            }
        }
        MeshData { positions, indices, ..Default::default() }
    }

    fn ecran(c: &Camera, p: Vec3) -> Vec3 {
        let m = c.projection(1.0, Vec3::ZERO, 2.0) * c.vue();
        m.project_point3(p)
    }

    #[test]
    fn les_vues_standard_ont_leur_repere() {
        let mut c = Camera::new();
        let proche = |a: Vec3, b: Vec3| (a - b).length() < 1e-5;
        c.orienter(StdView::Front);
        assert!(proche(c.droite(), Vec3::X) && proche(c.haut(), Vec3::Z) && proche(c.avant(), Vec3::Y));
        c.orienter(StdView::Top);
        assert!(proche(c.droite(), Vec3::X) && proche(c.haut(), Vec3::Y) && proche(c.avant(), -Vec3::Z));
        c.orienter(StdView::Right);
        assert!(proche(c.droite(), Vec3::Y) && proche(c.haut(), Vec3::Z) && proche(c.avant(), -Vec3::X));
    }

    #[test]
    fn les_gestes_gardent_le_point_sous_le_curseur() {
        let c = Camera { target: [0.3, 0.1, 0.2], distance: 8.0, ..Camera::new() };
        let pivot = Vec3::new(0.8, -0.5, 0.4);
        let avant = ecran(&c, pivot);
        let apres = ecran(&c.orbiter(pivot, 37.0, -21.0), pivot);
        assert!((avant.truncate() - apres.truncate()).length() < 1e-4, "orbite : {avant} -> {apres}");
        let z = c.zoomer(pivot, 0.5);
        assert!((ecran(&z, pivot).truncate() - avant.truncate()).length() < 1e-4, "zoom vers le curseur");
        assert!((z.distance - 4.0).abs() < 1e-5);
        // Deplacement : 100 px a droite sur 600 px de haut ; le pivot suit.
        let d = c.deplacer(pivot, 100.0, 0.0, 600.0);
        let decale = ecran(&d, pivot).x - avant.x;
        assert!((decale - 2.0 * 100.0 / 600.0).abs() < 1e-3, "{decale}");
    }

    #[test]
    fn designer_un_triangle_et_traverser_la_coupe() {
        let mut v = View3d::new();
        let id = v.add_mesh(cube());
        v.set_tag(id, 42);
        v.camera.ortho = true;
        v.set_view(StdView::Front);
        let hit = v.pick(50.0, 50.0, 100.0, 100.0).expect("le cube au centre");
        assert_eq!((hit.mesh, hit.tag), (id, 42));
        assert!((hit.point[1] + 1.0).abs() < 1e-4, "face avant (y = -1) : {:?}", hit.point);
        let tri = &cube().indices[3 * hit.triangle..3 * hit.triangle + 3];
        assert!(tri.iter().all(|&i| cube().positions[i as usize][1] == -1.0), "le rang du triangle est celui de MeshData");
        // La moitie avant coupee : le rayon touche l'interieur de la face arriere.
        v.set_section(Some(Plane { point: [0.0; 3], normal: [0.0, -1.0, 0.0], cap_color: None }));
        let hit = v.pick(50.0, 50.0, 100.0, 100.0).expect("la face arriere");
        assert!((hit.point[1] - 1.0).abs() < 1e-4, "{:?}", hit.point);
        assert!(v.pick(2.0, 2.0, 100.0, 100.0).is_none() || v.pick(0.0, 0.0, 100.0, 100.0).is_none(), "le vide autour");
    }

    /// Le rendu hors fenetre, sur le vrai GPU de la machine (le test passe,
    /// en le disant, s'il n'y en a pas). Images dans target/view3d-tests.
    #[test]
    fn rendu_hors_fenetre_coupe_et_planche() {
        let mut v = View3d::new();
        let id = v.add_mesh(cube());
        v.set_instance(id, Instance { color: [0.2, 0.5, 0.9, 1.0], ..Default::default() });
        v.set_background([0.0, 0.0, 0.0, 1.0]);
        v.camera.ortho = true;
        let image = match v.render(64, 64, Some(StdView::Front)) {
            Ok(i) => i,
            Err(e) if e.contains("adaptateur") => {
                eprintln!("pas de GPU, test du rendu saute : {e}");
                return;
            }
            Err(e) => panic!("{e}"),
        };
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        image.save_png(dossier.join("face.png")).unwrap();
        let [r, g, b, a] = image.pixel(32, 32);
        assert!(b > 150 && r < 120 && a == 255, "le cube, bleu, au centre : {:?}", [r, g, b, a]);
        assert_eq!(image.pixel(1, 1), [0, 0, 0, 255], "le fond dans le coin (cadrage avec marge)");

        // Coupe : la matiere coupee, en aplat rouge, au centre.
        v.set_section(Some(Plane { point: [0.0; 3], normal: [0.0, -1.0, 0.0], cap_color: Some([1.0, 0.0, 0.0, 1.0]) }));
        let image = v.render(64, 64, Some(StdView::Front)).unwrap();
        image.save_png(dossier.join("coupe.png")).unwrap();
        assert_eq!(image.pixel(32, 32), [255, 0, 0, 255], "aplat de coupe");

        // Planche : quatre cases et leurs legendes.
        v.set_section(None);
        v.show_axes(true);
        let planche = v.render_sheet(512).unwrap();
        planche.save_png(dossier.join("planche.png")).unwrap();
        assert_eq!((planche.width, planche.height), (512, 512));
        assert_eq!(planche.pixel(256, 10), [90, 90, 90, 255], "le trait entre les cases");
        let centre_case = |x: u32, y: u32| planche.pixel(x + 128, y + 128);
        for (x, y) in [(0, 0), (256, 0), (0, 256), (256, 256)] {
            assert_ne!(centre_case(x, y), [0, 0, 0, 255], "case ({x}, {y}) vide");
        }
    }

    /// Une boite creuse coupee en deux : les parois se lisent pleines (aplat),
    /// la cavite reste visible. Image : target/view3d-tests/creuse.png.
    #[test]
    fn coupe_d_une_boite_creuse() {
        let exterieur = cube();
        let mut interieur = cube();
        for p in &mut interieur.positions {
            *p = p.map(|v| v * 0.5);
        }
        // La cavite : triangles tournes vers l'interieur.
        for tri in interieur.indices.chunks_exact_mut(3) {
            tri.swap(1, 2);
        }
        let n = exterieur.positions.len() as u32;
        let mut boite = exterieur;
        boite.indices.extend(interieur.indices.iter().map(|i| i + n));
        boite.positions.extend(interieur.positions);
        let mut v = View3d::new();
        v.add_mesh(boite);
        v.set_background([0.0, 0.0, 0.0, 1.0]);
        v.set_section(Some(Plane { point: [0.0; 3], normal: [0.0, -1.0, 0.0], cap_color: Some([1.0, 0.0, 0.0, 1.0]) }));
        v.camera.ortho = true;
        let image = match v.render(100, 100, Some(StdView::Front)) {
            Ok(i) => i,
            Err(e) if e.contains("adaptateur") => return,
            Err(e) => panic!("{e}"),
        };
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        image.save_png(dossier.join("creuse.png")).unwrap();
        v.render_sheet(512).unwrap().save_png(dossier.join("creuse_planche.png")).unwrap();
        // La paroi coupee (entre 0.5 et 1 du centre) en rouge, la cavite non.
        let [r, g, b, _] = image.pixel(50, 50);
        assert!(!(r == 255 && g == 0 && b == 0), "le centre est la cavite, pas un aplat");
        let paroi = image.pixel(50, 50 - 35);
        assert_eq!(paroi, [255, 0, 0, 255], "la paroi coupee est pleine");
    }

    #[test]
    fn axes_infinis_a_la_sketchup() {
        let mut v = View3d::new();
        let id = v.add_mesh(cube());
        v.set_instance(id, Instance { color: [0.5, 0.5, 0.5, 1.0], edges: false, ..Default::default() });
        v.set_background([0.0, 0.0, 0.0, 1.0]);
        v.show_axes(true);
        let boite = v.bounds();
        // Le bord de l'image : y a-t-il un axe (rouge, vert, bleu sature) ?
        let au_bord = |i: &Image, k: usize| {
            let (l, h) = (i.width, i.height);
            let bord = (0..l).flat_map(|x| [(x, 0), (x, h - 1)]).chain((0..h).flat_map(|y| [(0, y), (l - 1, y)]));
            bord.filter(|&(x, y)| {
                let p = i.pixel(x, y);
                p[k] > 100 && (0..3).all(|j| j == k || (p[j] as f32) < p[k] as f32 * 0.6)
            })
            .count()
        };
        let image = match v.render(160, 120, Some(StdView::Iso)) {
            Ok(i) => i,
            Err(e) if e.contains("adaptateur") => {
                eprintln!("pas de GPU, test du rendu saute : {e}");
                return;
            }
            Err(e) => panic!("{e}"),
        };
        image.save_png(std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests/axes_gizmo.png")).unwrap();
        let gizmo = [0, 1, 2].map(|k| au_bord(&image, k));
        assert!(gizmo.iter().sum::<usize>() <= 2, "gizmo : les axes ne traversent pas la vue : {gizmo:?}");

        v.set_axes_style(AxesStyle::SketchUp);
        assert_eq!(v.bounds(), boite, "les axes ne comptent pas dans la boite");
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        for (nom, ortho, zoom) in [("axes_iso", false, 1.0), ("axes_iso_loin", false, 40.0), ("axes_ortho", true, 1.0), ("axes_pres", false, 0.15)] {
            v.camera.ortho = ortho;
            v.set_view(StdView::Iso);
            v.camera.distance *= zoom;
            let image = v.render(160, 120, None).unwrap();
            image.save_png(dossier.join(format!("{nom}.png"))).unwrap();
            for k in 0..3 {
                assert!(au_bord(&image, k) >= 1, "{nom} : l'axe {k} traverse la vue jusqu'au bord");
            }
            if zoom == 1.0 {
                // Le centre (l'origine, dans le cube) : les axes y sont caches.
                let [r, g, b, _] = image.pixel(80, 60);
                assert!(r == g && g == b, "{nom} : l'origine est cachee par le cube : {:?}", [r, g, b]);
            }
        }
    }

    /// Pour chaque demi-axe (+X, -X, +Y, -Y, +Z, -Z) : la part des points
    /// de l'axe dans l'image (au-dela de 10 pixels de l'origine) ou l'on voit
    /// sa couleur, a 4 pixels pres (le pointille).
    fn demi_axes_vus(v: &View3d, image: &Image) -> [f32; 6] {
        demi_axes_vus_pres(v, image, f32::INFINITY)
    }

    /// Pareil, jusqu'a `max` pixels de l'origine.
    fn demi_axes_vus_pres(v: &View3d, image: &Image, max: f32) -> [f32; 6] {
        let (l, h) = (image.width as f32, image.height as f32);
        let (c, r) = v.sphere();
        let vp = v.camera.projection(l / h, c, r) * v.camera.vue();
        let ecran = |p: Vec3| {
            let q = vp * p.extend(1.0);
            (q.w > 0.0).then(|| glam::Vec2::new((q.x / q.w + 1.0) * 0.5 * l, (1.0 - q.y / q.w) * 0.5 * h))
        };
        let o = ecran(Vec3::ZERO).unwrap();
        let mut vus = [0.0; 6];
        for k in 0..3 {
            for (s, signe) in [1.0f32, -1.0].into_iter().enumerate() {
                let mut d = Vec3::ZERO;
                d[k] = signe;
                let (mut n, mut ok) = (0, 0);
                let mut t = 1e-3;
                while t < 1e7 {
                    t *= 1.05;
                    let Some(p) = ecran(d * t) else { continue };
                    if p.x < 4.0 || p.y < 4.0 || p.x > l - 5.0 || p.y > h - 5.0 || p.distance(o) < 10.0 || p.distance(o) > max {
                        continue;
                    }
                    // Sous une piece (gris) : cache, a juste titre.
                    let [r, g, b, _] = image.pixel(p.x as u32, p.y as u32);
                    if r > 40 && r.abs_diff(g) < 8 && g.abs_diff(b) < 8 {
                        continue;
                    }
                    n += 1;
                    let pres = (-4..=4).flat_map(|i| (-4..=4).map(move |j| (i, j))).any(|(i, j)| {
                        let q = image.pixel((p.x as i32 + i) as u32, (p.y as i32 + j) as u32);
                        q[k] > 80 && (0..3).all(|m| m == k || (q[m] as f32) < q[k] as f32 * 0.6)
                    });
                    if pres {
                        ok += 1;
                    }
                }
                vus[2 * k + s] = if n == 0 { 1.0 } else { ok as f32 / n as f32 };
            }
        }
        vus
    }

    /// Les 6 demi-axes, jusqu'au bord ou jusqu'au point de fuite, dans une
    /// scene vide avec une grille (comme Bool3D au demarrage), de pres et de
    /// loin, en perspective et en orthographique.
    #[test]
    fn six_demi_axes_dans_une_scene_vide() {
        let mut v = View3d::new();
        v.set_background([0.0, 0.0, 0.0, 1.0]);
        v.show_axes(true);
        v.set_axes_style(AxesStyle::SketchUp);
        v.show_grid(Some(10.0));
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        for (nom, ortho, zoom) in [("axes_vide", false, 1.0), ("axes_vide_loin", false, 30.0), ("axes_vide_pres", false, 0.2), ("axes_vide_ortho", true, 1.0)] {
            v.camera.ortho = ortho;
            v.set_view(StdView::Iso);
            v.camera.distance *= zoom;
            let image = match v.render(240, 180, None) {
                Ok(i) => i,
                Err(e) if e.contains("adaptateur") => {
                    eprintln!("pas de GPU, test du rendu saute : {e}");
                    return;
                }
                Err(e) => panic!("{e}"),
            };
            image.save_png(dossier.join(format!("{nom}.png"))).unwrap();
            let vus = demi_axes_vus(&v, &image);
            assert!(vus.iter().all(|&f| f > 0.6), "{nom} : +X -X +Y -Y +Z -Z vus a {vus:?}");
        }
        // Comme dans Bool3D : une grande vue (800 x 840), la camera loin, en
        // hauteur, du cote -Y ou -X ; les 50 premiers pixels depuis l'origine.
        for (nom, yaw, zoom) in [("axes_vide_grand", -100.0f32, 8.0), ("axes_vide_grand_x", -170.0, 20.0)] {
            v.camera.ortho = false;
            v.set_view(StdView::Iso);
            v.camera.yaw = yaw;
            v.camera.pitch = 35.0;
            v.camera.distance *= zoom;
            let image = v.render(800, 840, None).unwrap();
            image.save_png(dossier.join(format!("{nom}.png"))).unwrap();
            let vus = demi_axes_vus_pres(&v, &image, 50.0);
            assert!(vus.iter().all(|&f| f > 0.6), "{nom} : +X -X +Y -Y +Z -Z vus a {vus:?} (50 premiers pixels)");
        }
        // Une piece au centre : les axes caches seulement par elle.
        let id = v.add_mesh(cube());
        v.set_instance(id, Instance { color: [0.5, 0.5, 0.5, 1.0], edges: false, ..Default::default() });
        for (nom, zoom) in [("axes_piece", 1.0), ("axes_piece_loin", 4.0)] {
            v.camera.ortho = false;
            v.set_view(StdView::Iso);
            v.camera.distance *= zoom;
            let image = v.render(240, 180, None).unwrap();
            image.save_png(dossier.join(format!("{nom}.png"))).unwrap();
            let vus = demi_axes_vus(&v, &image);
            assert!(vus.iter().all(|&f| f > 0.6), "{nom} : +X -X +Y -Y +Z -Z vus a {vus:?}");
        }
    }

    /// Les lettres X, Y, Z des axes infinis : les pixels qui changent avec
    /// elles, en groupes (une lettre par groupe), gris clair, dans la vue ;
    /// trois en iso, deux de face (Y vu de bout), aussi en orthographique et
    /// dans la planche des 4 vues.
    #[test]
    fn lettres_des_axes_infinis() {
        let mut v = View3d::new();
        v.set_background([0.0, 0.0, 0.0, 1.0]);
        v.show_axes(true);
        v.set_axes_style(AxesStyle::SketchUp);
        v.show_grid(Some(10.0));
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        // Les groupes de pixels qui different (a 24 pixels pres), et leurs centres.
        let lettres = |v: &mut View3d, l: u32, h: u32, nom: &str| -> Option<Vec<(f32, f32)>> {
            v.set_axis_labels(false);
            let sans = match v.render(l, h, None) {
                Ok(i) => i,
                Err(e) if e.contains("adaptateur") => return None,
                Err(e) => panic!("{e}"),
            };
            v.set_axis_labels(true);
            let avec = v.render(l, h, None).unwrap();
            avec.save_png(dossier.join(format!("{nom}.png"))).unwrap();
            let mut groupes: Vec<(f32, f32, f32)> = vec![];
            for y in 0..h {
                for x in 0..l {
                    let (p, q) = (avec.pixel(x, y), sans.pixel(x, y));
                    if p == q {
                        continue;
                    }
                    assert!(p[0].abs_diff(p[1]) < 16 && p[1].abs_diff(p[2]) < 16, "{nom} : une lettre est grise : {p:?}");
                    let (fx, fy) = (x as f32, y as f32);
                    match groupes.iter_mut().find(|g| (g.0 / g.2 - fx).abs() < 24.0 && (g.1 / g.2 - fy).abs() < 24.0) {
                        Some(g) => *g = (g.0 + fx, g.1 + fy, g.2 + 1.0),
                        None => groupes.push((fx, fy, 1.0)),
                    }
                }
            }
            Some(groupes.into_iter().filter(|g| g.2 >= 8.0).map(|g| (g.0 / g.2, g.1 / g.2)).collect())
        };
        v.camera.ortho = false;
        v.set_view(StdView::Iso);
        let Some(iso) = lettres(&mut v, 480, 360, "lettres_iso") else {
            eprintln!("pas de GPU, test du rendu saute");
            return;
        };
        assert_eq!(iso.len(), 3, "iso : X, Y, Z : {iso:?}");
        for (x, y) in &iso {
            assert!(*x > 6.0 && *x < 474.0 && *y > 6.0 && *y < 354.0, "dans la vue : {iso:?}");
        }
        v.camera.ortho = true;
        v.set_view(StdView::Iso);
        assert_eq!(lettres(&mut v, 480, 360, "lettres_iso_ortho").unwrap().len(), 3);
        v.set_view(StdView::Front);
        assert_eq!(lettres(&mut v, 480, 360, "lettres_face").unwrap().len(), 2, "de face, Y est vu de bout");
        v.camera.ortho = false;
        // La planche des 4 vues : des lettres dans chacune.
        v.set_axis_labels(true);
        let planche = v.render_sheet(400).unwrap();
        planche.save_png(dossier.join("lettres_planche.png")).unwrap();
    }

    /// `render` ecrit les noms des axes comme l'ecran : sans pave noir, plus
    /// sombres que le fond clair, plus clairs que le fond sombre.
    #[test]
    fn lettres_des_axes_hors_fenetre_comme_a_l_ecran() {
        let mut v = View3d::new();
        v.show_axes(true);
        v.set_axes_style(AxesStyle::SketchUp);
        v.set_view(StdView::Iso);
        let (l, h) = (480u32, 360u32);
        if v.render(64, 48, None).is_err() {
            eprintln!("pas de GPU, test du rendu saute");
            return;
        }
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        let gris = |p: [u8; 4]| (p[0] as u32 + p[1] as u32 + p[2] as u32) / 3;
        for preset in [BackgroundPreset::LightGrey, BackgroundPreset::White, BackgroundPreset::Charcoal, BackgroundPreset::Black] {
            v.set_background_preset(preset);
            let clair = v.fond_clair();
            v.set_axis_labels(false);
            let sans = v.render(l, h, None).unwrap();
            v.set_axis_labels(true);
            let avec = v.render(l, h, None).unwrap();
            avec.save_png(dossier.join(format!("lettres_hors_fenetre_{preset:?}.png"))).unwrap();
            let places = super::super::places_des_lettres(&v, [l as f32, h as f32], super::super::LETTRE_AXES, 0.0);
            assert_eq!(places.len(), 3, "{preset:?}");
            for (k, [cx, cy]) in places {
                // Autour de la lettre (une boite de 24 x 24) : les pixels qui changent.
                let (mut encre, mut noirs) = (0, 0);
                for y in (cy - 12.0).max(0.0) as u32..((cy + 12.0) as u32).min(h) {
                    for x in (cx - 12.0).max(0.0) as u32..((cx + 12.0) as u32).min(l) {
                        let (p, q) = (avec.pixel(x, y), sans.pixel(x, y));
                        if p == q {
                            continue;
                        }
                        if clair {
                            assert!(gris(p) < gris(q), "{preset:?}, lettre {k} : plus sombre que le fond ({p:?} sur {q:?})");
                            if gris(p) < 30 {
                                noirs += 1;
                            }
                        } else {
                            assert!(gris(p) > gris(q), "{preset:?}, lettre {k} : plus claire que le fond ({p:?} sur {q:?})");
                        }
                        if gris(p).abs_diff(gris(q)) > 60 {
                            encre += 1;
                        }
                    }
                }
                assert!(encre > 12 && encre < 150, "{preset:?}, lettre {k} : {encre} pixels d'encre");
                assert_eq!(noirs, 0, "{preset:?}, lettre {k} : pas de pave noir");
            }
        }
    }

    /// Une lettre suit la profondeur : cachee quand une piece pleine passe
    /// devant son point sur l'axe ; visible sans la piece, ou a travers un
    /// fantome. Comme dans Bool3D : un bloc 20 x 20 x 10 a l'origine, vu
    /// presque de face, +X qui s'eloigne (point de fuite derriere le bloc).
    #[test]
    fn lettre_cachee_par_une_piece() {
        let mut v = View3d::new();
        v.set_background([0.0, 0.0, 0.0, 1.0]);
        v.show_axes(true);
        v.set_axes_style(AxesStyle::SketchUp);
        v.show_grid(Some(10.0));
        let id = v.add_mesh(cube());
        // cube() : de -1 a 1 ; le bloc de 0 a 20, 0 a 20, 0 a 10.
        let bloc = Mat4::from_translation(Vec3::new(10.0, 10.0, 5.0)) * Mat4::from_scale(Vec3::new(10.0, 10.0, 5.0));
        let plein = Instance { color: [0.88, 0.76, 0.42, 1.0], transform: bloc.to_cols_array_2d(), edges: false, ..Default::default() };
        v.set_instance(id, plein);
        v.camera.ortho = false;
        v.set_view(StdView::Front);
        // Le regard presque le long de +X, un peu d'en haut.
        let yaw = (-180..180).map(|y| y as f32).find(|&y| {
            let mut c = v.camera;
            c.yaw = y;
            c.avant().x > 0.97
        });
        v.camera.yaw = yaw.expect("un regard le long de +X") + 0.0;
        v.camera.pitch = 3.0;
        v.fit_all();
        let (l, h) = (480.0, 360.0);
        let x = |v: &View3d| super::super::places_des_lettres(v, [l, h], 15.0, 0.0).iter().any(|(k, _)| *k == 0);
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        if let Ok(i) = v.render(480, 360, None) {
            i.save_png(dossier.join("lettre_cachee.png")).unwrap();
        }
        assert!(!x(&v), "le X, derriere le bloc, ne s'ecrit pas");
        v.set_instance(id, Instance { style: Style::Ghost(0.4), ..plein });
        assert!(x(&v), "a travers un fantome, il s'ecrit");
        v.set_instance(id, Instance { style: Style::Hidden, ..plein });
        assert!(x(&v), "sans le bloc, il s'ecrit");
        if let Ok(i) = v.render(480, 360, None) {
            i.save_png(dossier.join("lettre_visible.png")).unwrap();
        }
    }

    /// Dans le widget : le calque de texte par-dessus la vue (police de
    /// l'interface, droit), trois lettres en iso. RUSTUI_CAPTURE=dossier : en PNG.
    #[cfg(feature = "testing")]
    #[test]
    fn lettres_des_axes_dans_le_widget() {
        let mut v = View3d::new();
        v.show_axes(true);
        v.set_axes_style(AxesStyle::SketchUp);
        v.set_view(StdView::Iso);
        let mut calque: iced::Element<'_, ()> = iced::Element::new(super::super::Lettres { vue: v.clone() });
        let image = crate::testing::capture::rendre(&mut calque, 480, 360);
        if let Some(d) = std::env::var_os("RUSTUI_CAPTURE") {
            image.save_png(std::path::Path::new(&d).join("lettres_widget.png")).unwrap();
        }
        // Les pixels clairs, en groupes : une lettre par groupe, la ou les places le disent.
        let places = super::super::places_des_lettres(&v, [480.0, 360.0], 15.0, 0.0);
        assert_eq!(places.len(), 3);
        for (k, [x, y]) in places {
            let clairs = (-10..=10)
                .flat_map(|i| (-10..=10).map(move |j| (i, j)))
                .filter(|&(i, j)| image.pixel(((x as i32 + i).clamp(0, 479)) as u32, ((y as i32 + j).clamp(0, 359)) as u32).is_some_and(|p| p.red() > 120))
                .count();
            assert!(clairs > 10, "la lettre {k} est ecrite en ({x}, {y}) : {clairs} pixels");
        }
        v.set_axis_labels(false);
        assert!(super::super::places_des_lettres(&v, [480.0, 360.0], 15.0, 0.0).is_empty());
    }

    /// La grille : au moins 5 pas autour de l'origine (scene vide comprise),
    /// etendue a la boite ; pas de ligne sur les axes infinis ; comptee dans
    /// la profondeur.
    #[test]
    fn grille_minimale_autour_de_l_origine() {
        let mut v = View3d::new();
        v.show_grid(Some(10.0));
        assert_eq!(v.grille_xy(), Some((10.0, [-60.0, 60.0], [-60.0, 60.0])), "scene vide : un carre");
        let (_, r) = v.sphere();
        assert!(r >= 60.0 * std::f32::consts::SQRT_2, "la grille dans la sphere : {r}");
        let id = v.add_mesh(cube());
        v.set_instance(id, Instance { transform: Mat4::from_translation(Vec3::new(100.0, 0.0, 0.0)).to_cols_array_2d(), ..Default::default() });
        assert_eq!(v.grille_xy(), Some((10.0, [-60.0, 120.0], [-60.0, 60.0])), "etendue a la piece");
        // Un maillage hors grille (une vignette loin de l'origine) ne l'etend
        // pas ; il compte toujours pour le cadrage et la profondeur.
        let (_, r_avant) = v.sphere();
        let vignette = v.add_mesh(cube());
        v.set_instance(vignette, Instance { transform: Mat4::from_translation(Vec3::new(-400.0, 300.0, 50.0)).to_cols_array_2d(), in_grid: false, ..Default::default() });
        assert!(Instance::default().in_grid);
        assert_eq!(v.grille_xy(), Some((10.0, [-60.0, 120.0], [-60.0, 60.0])), "pas etendue a la vignette");
        assert!(v.boite().is_some_and(|(a, z)| a.x < -390.0 && z.y > 290.0), "la boite la compte : {:?}", v.boite());
        assert!(v.sphere().1 > r_avant * 2.0, "la profondeur la compte");
        v.set_instance(vignette, Instance { transform: Mat4::from_translation(Vec3::new(-400.0, 300.0, 50.0)).to_cols_array_2d(), ..Default::default() });
        assert_eq!(v.grille_xy(), Some((10.0, [-420.0, 120.0], [-60.0, 320.0])), "in_grid vrai : etendue");
        v.remove_mesh(vignette);
        // Les lignes x = 0 et y = 0 : avec les axes gizmo, pas avec les axes infinis.
        let sur_un_axe = |v: &View3d| v.tous_les_traits().iter().filter(|l| (l.a[0] == 0.0 && l.b[0] == 0.0) || (l.a[1] == 0.0 && l.b[1] == 0.0)).count();
        v.show_axes(true);
        assert_eq!(sur_un_axe(&v), 3 + 2, "gizmo : ses trois axes, et les deux lignes de la grille");
        v.set_axes_style(AxesStyle::SketchUp);
        assert_eq!(sur_un_axe(&v), 0);
    }

    #[test]
    fn reperes_de_taille_fixe_caches_ou_devant_tout() {
        let mut v = View3d::new();
        let id = v.add_mesh(cube());
        v.set_instance(id, Instance { color: [0.5, 0.5, 0.5, 1.0], edges: false, ..Default::default() });
        v.set_background([0.0, 0.0, 0.0, 1.0]);
        v.set_view(StdView::Iso);
        let (l, h) = (160u32, 120u32);
        let ecran = |v: &View3d, p: [f32; 3]| {
            let (c, r) = v.sphere();
            let q = (v.camera.projection(l as f32 / h as f32, c, r) * v.camera.vue()).project_point3(Vec3::from(p));
            (((q.x + 1.0) * 0.5 * l as f32) as u32, ((1.0 - q.y) * 0.5 * h as f32) as u32)
        };
        let rouge = [1.0, 0.0, 0.0, 1.0];
        let visible = Marker { position: [1.0, 1.0, 1.0], size_px: 10.0, color: rouge, tag: 1, ..Default::default() };
        // Le coin du fond, derriere le cube.
        let cache = Marker { position: [-1.0, 1.0, -1.0], size_px: 10.0, color: rouge, tag: 2, shape: MarkerShape::Circle, ..Default::default() };
        v.set_markers(vec![visible, cache]);
        let image = match v.render(l, h, None) {
            Ok(i) => i,
            Err(e) if e.contains("adaptateur") => {
                eprintln!("pas de GPU, test du rendu saute : {e}");
                return;
            }
            Err(e) => panic!("{e}"),
        };
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        image.save_png(dossier.join("reperes.png")).unwrap();
        let rougeur = |i: &Image| (0..i.height).flat_map(|y| (0..i.width).map(move |x| (x, y))).filter(|&(x, y)| i.pixel(x, y)[0] > 200 && i.pixel(x, y)[1] < 60).count();
        let (x, y) = ecran(&v, visible.position);
        assert_eq!(image.pixel(x, y)[0], 255, "le repere visible est dessine");
        let (cx, cy) = ecran(&v, cache.position);
        assert!(image.pixel(cx, cy)[0] < 200, "le repere cache ne se voit pas");
        let surface = rougeur(&image);
        assert!((40..=100).contains(&surface), "10 x 10 pixels, dont le liseré sombre : {surface}");
        // La designation : le repere d'abord, a quelques pixels pres ; pas celui qui est cache.
        let hit = v.pick(x as f32 + 0.5 + 6.0, y as f32 + 0.5, l as f32, h as f32).expect("repere");
        assert_eq!((hit.marker, hit.point), (Some(1), visible.position));
        assert_eq!(v.pick(cx as f32 + 0.5, cy as f32 + 0.5, l as f32, h as f32).and_then(|h| h.marker), None);

        // Devant tout : il se voit et se designe a travers le cube.
        v.set_markers(vec![Marker { on_top: true, ..cache }]);
        let image = v.render(l, h, None).unwrap();
        assert!(image.pixel(cx, cy)[0] > 200, "devant tout");
        assert_eq!(v.pick(cx as f32 + 0.5, cy as f32 + 0.5, l as f32, h as f32).and_then(|h| h.marker), Some(2));
        // De plus loin, la meme taille a l'ecran.
        v.set_markers(vec![visible]);
        v.camera.distance *= 3.0;
        let image = v.render(l, h, None).unwrap();
        let loin = rougeur(&image);
        assert!(loin.abs_diff(surface) <= 10, "taille fixe a tout zoom : {loin} et {surface}");
        // Sans maillage dessous.
        v.clear();
        let hit = v.pick(ecran(&v, visible.position).0 as f32 + 0.5, ecran(&v, visible.position).1 as f32 + 0.5, l as f32, h as f32).expect("repere seul");
        assert_eq!((hit.mesh, hit.marker), (MeshId(0), Some(1)));
    }

    #[test]
    fn traits_par_dessus_pleins_ou_pointilles_la_ou_ils_sont_caches() {
        let mut v = View3d::new();
        let id = v.add_mesh(cube());
        v.set_instance(id, Instance { color: [0.5, 0.5, 0.5, 1.0], edges: false, ..Default::default() });
        v.set_background([0.0, 0.0, 0.0, 1.0]);
        v.camera.ortho = true;
        v.set_view(StdView::Front);
        let (l, h) = (192u32, 96u32);
        // Front regarde vers +Y : y = 2, derriere le cube ; y = -2, devant.
        let trait_a = |y: f32, z: f32, style| OverlayLine { a: [-3.0, y, z], b: [3.0, y, z], color: [0.0, 1.0, 0.0, 1.0], style, ..Default::default() };
        let ligne = |v: &View3d, z: f32| {
            let (c, r) = v.sphere();
            let q = (v.camera.projection(l as f32 / h as f32, c, r) * v.camera.vue()).project_point3(Vec3::new(0.0, 0.0, z));
            ((1.0 - q.y) * 0.5 * h as f32) as u32
        };
        v.set_overlay_lines(vec![trait_a(2.0, 0.0, OverlayStyle::Solid), trait_a(2.0, 0.5, OverlayStyle::HiddenDashed), trait_a(-2.0, -0.5, OverlayStyle::HiddenDashed)]);
        let image = match v.render(l, h, None) {
            Ok(i) => i,
            Err(e) if e.contains("adaptateur") => {
                eprintln!("pas de GPU, test du rendu saute : {e}");
                return;
            }
            Err(e) => panic!("{e}"),
        };
        image.save_png(std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests/traits_dessus.png")).unwrap();
        // Ligne par ligne : les pixels verts, au milieu (devant le cube) et au bord (sur le fond).
        let vert = |y: u32, xs: std::ops::Range<u32>| (y - 1..=y + 1).map(|y| xs.clone().filter(|&x| image.pixel(x, y)[1] > 150 && image.pixel(x, y)[0] < 100).count()).max().unwrap_or(0);
        let milieu = (l / 2 - 10)..(l / 2 + 10);
        let (plein, cache, devant) = (ligne(&v, 0.0), ligne(&v, 0.5), ligne(&v, -0.5));
        assert_eq!(vert(plein, milieu.clone()), 20, "Solid : devant tout, meme derriere le cube");
        let n = vert(cache, milieu.clone());
        assert!((6..=14).contains(&n), "HiddenDashed derriere le cube : en pointille ({n} sur 20)");
        assert_eq!(vert(cache, 0..8), 8, "HiddenDashed sur le fond : plein");
        assert_eq!(vert(devant, milieu), 20, "HiddenDashed devant le cube : plein");
    }

    #[test]
    fn traits_par_dessus_epais_d_epaisseur_constante_a_l_ecran() {
        let mut v = View3d::new();
        let id = v.add_mesh(cube());
        v.set_instance(id, Instance { color: [0.5, 0.5, 0.5, 1.0], edges: false, ..Default::default() });
        v.set_background([0.0, 0.0, 0.0, 1.0]);
        v.camera.ortho = true;
        v.set_view(StdView::Front);
        let (l, h) = (192u32, 96u32);
        let vert = [0.0, 1.0, 0.0, 1.0];
        let rendre = |v: &View3d, nom: &str| match v.render(l, h, None) {
            Ok(i) => {
                i.save_png(std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join(format!("target/view3d-tests/{nom}.png"))).unwrap();
                Some(i)
            }
            Err(e) if e.contains("adaptateur") => {
                eprintln!("pas de GPU, test du rendu saute : {e}");
                None
            }
            Err(e) => panic!("{e}"),
        };
        let ecran = |v: &View3d, p: [f32; 3]| {
            let (c, r) = v.sphere();
            let q = (v.camera.projection(l as f32 / h as f32, c, r) * v.camera.vue()).project_point3(Vec3::from(p));
            (((q.x + 1.0) * 0.5 * l as f32) as u32, ((1.0 - q.y) * 0.5 * h as f32) as u32)
        };
        let est_vert = |i: &Image, x: u32, y: u32| i.pixel(x, y)[1] > 150 && i.pixel(x, y)[0] < 100;
        // Epaisseur : les pixels verts d'une colonne, ou d'une ligne, autour d'un point.
        let colonne = |i: &Image, x: u32, y: u32| (y.saturating_sub(10)..(y + 10).min(h)).filter(|&y| est_vert(i, x, y)).count();
        let rangee = |i: &Image, x: u32, y: u32| (x.saturating_sub(10)..(x + 10).min(l)).filter(|&x| est_vert(i, x, y)).count();

        // Y = 2 : derriere le cube. Un trait horizontal de 5 px et un vertical de 3 px.
        let horizontal = OverlayLine { a: [-3.0, 2.0, 0.0], b: [3.0, 2.0, 0.0], color: vert, width: 5.0, ..Default::default() };
        let vertical = OverlayLine { a: [1.6, 2.0, -0.8], b: [1.6, 2.0, 0.8], color: vert, width: 3.0, ..Default::default() };
        v.set_overlay_lines(vec![horizontal, vertical]);
        let Some(i) = rendre(&v, "traits_epais") else { return };
        let (cx, cy) = ecran(&v, [0.0, 2.0, 0.0]);
        let n = colonne(&i, cx, cy);
        assert!((4..=6).contains(&n), "Solid de 5 px, devant le cube : {n}");
        let (vx, vy) = ecran(&v, [1.6, 2.0, 0.5]);
        let n = rangee(&i, vx, vy);
        assert!((2..=4).contains(&n), "trait vertical de 3 px : {n}");
        // Le bout deborde d'une demi-epaisseur : le trait vertical va plus haut que son bout.
        let (_, haut) = ecran(&v, [1.6, 2.0, 0.8]);
        assert!(est_vert(&i, vx, haut - 1), "bout prolonge");

        // Plus loin : la meme epaisseur a l'ecran.
        let mut loin = v.clone();
        loin.camera.distance *= 3.0;
        let Some(i) = rendre(&loin, "traits_epais_loin") else { return };
        let (cx, cy) = ecran(&loin, [0.0, 2.0, 0.0]);
        let n = colonne(&i, cx, cy);
        assert!((4..=6).contains(&n), "5 px a tout zoom : {n}");

        // Visible : rien derriere le cube, plein sur le fond ; HiddenDashed devant : plein.
        let visible = OverlayLine { a: [-3.0, 2.0, 0.5], b: [3.0, 2.0, 0.5], color: vert, width: 4.0, style: OverlayStyle::Visible };
        let devant = OverlayLine { a: [-3.0, -2.0, -0.5], b: [3.0, -2.0, -0.5], color: vert, width: 4.0, style: OverlayStyle::HiddenDashed };
        v.set_overlay_lines(vec![visible, devant]);
        let Some(i) = rendre(&v, "traits_epais_visibles") else { return };
        let (cx, cy) = ecran(&v, [0.0, 2.0, 0.5]);
        assert_eq!(colonne(&i, cx, cy), 0, "Visible derriere le cube : cache");
        let (bx, by) = ecran(&v, [-2.8, 2.0, 0.5]);
        let n = colonne(&i, bx, by);
        assert!((3..=5).contains(&n), "Visible sur le fond : {n}");
        let (dx, dy) = ecran(&v, [0.0, -2.0, -0.5]);
        let n = colonne(&i, dx, dy);
        assert!((3..=5).contains(&n), "HiddenDashed devant le cube : {n}");
    }

    /// Une boite de `mn` a `mx` (le cube de test mis a l'echelle).
    fn boite_de(mn: [f32; 3], mx: [f32; 3]) -> MeshData {
        let mut m = cube();
        for p in &mut m.positions {
            *p = [0, 1, 2].map(|k| mn[k] + (p[k] + 1.0) * 0.5 * (mx[k] - mn[k]));
        }
        m
    }

    /// Un pixel d'arete : sombre et gris (les aretes sont presque noires ; les
    /// faces de ces tests sont rouges, meme a l'ombre, et le fond bleu).
    fn pixel_d_arete(p: [u8; 4]) -> bool {
        let (mx, mn) = (p[0].max(p[1]).max(p[2]), p[0].min(p[1]).min(p[2]));
        mx < 90 && mx - mn < 25
    }

    /// Les faces reculent selon leur pente au lieu que les traits avancent :
    /// une arete 1 mm sous une face vue de face, camera a 2 m, est cachee (en
    /// perspective et en ortho, rendus Shaded et Shadowed), et une arete 2 mm
    /// devant se voit. Images : target/view3d-tests/arete_sous_face_*.png.
    #[test]
    fn arete_un_millimetre_sous_une_face_cachee() {
        let rouge = [0.85, 0.12, 0.1, 1.0];
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        let (l, h) = (200u32, 200u32);
        // Front regarde vers +Y : la plaque, face avant a y = 0 ; la nervure derriere.
        for (nom, nervure_y, cachee) in [("derriere", [1.0, 5.0], true), ("devant", [-2.0, 3.0], false)] {
            for ortho in [false, true] {
                for style in [RenderStyle::Shaded, RenderStyle::Shadowed] {
                    let mut v = View3d::new();
                    let plaque = v.add_mesh(boite_de([-500.0, 0.0, -500.0], [500.0, 10.0, 500.0]));
                    v.set_instance(plaque, Instance { color: rouge, edges: false, ..Default::default() });
                    let nervure = v.add_mesh(boite_de([-200.0, nervure_y[0], -200.0], [200.0, nervure_y[1], 200.0]));
                    v.set_instance(nervure, Instance { color: rouge, edges: true, ..Default::default() });
                    v.set_background([0.25, 0.45, 0.85, 1.0]);
                    v.set_render_style(style);
                    v.camera = Camera { target: [0.0; 3], distance: 2000.0, yaw: -90.0, pitch: 0.0, ortho, ..Camera::new() };
                    let image = match v.render(l, h, None) {
                        Ok(i) => i,
                        Err(e) if e.contains("adaptateur") => {
                            eprintln!("pas de GPU, test du rendu saute : {e}");
                            return;
                        }
                        Err(e) => panic!("{e}"),
                    };
                    let fichier = format!("arete_sous_face_{nom}_{}_{style:?}.png", if ortho { "ortho" } else { "perspective" });
                    image.save_png(dossier.join(&fichier)).unwrap();
                    // Le carre de la plaque (x et z de -400 a 400), ou passent les aretes de la nervure (a +-200).
                    let (c, r) = v.sphere();
                    let m = v.camera.projection(l as f32 / h as f32, c, r) * v.camera.vue();
                    let px = |p: Vec3| {
                        let q = m.project_point3(p);
                        (((q.x + 1.0) * 0.5 * l as f32) as u32, ((1.0 - q.y) * 0.5 * h as f32) as u32)
                    };
                    let (x0, y0) = px(Vec3::new(-400.0, 0.0, 400.0));
                    let (x1, y1) = px(Vec3::new(400.0, 0.0, -400.0));
                    let aretes = (y0..y1).flat_map(|y| (x0..x1).map(move |x| (x, y))).filter(|&(x, y)| pixel_d_arete(image.pixel(x, y))).count();
                    if cachee {
                        assert_eq!(aretes, 0, "{fichier} : les aretes 1 mm sous la face se voient ({aretes} pixels)");
                    } else {
                        assert!(aretes > 100, "{fichier} : les aretes 2 mm devant la face ne se voient pas ({aretes} pixels)");
                    }
                }
            }
        }
    }

    /// Les aretes d'un cube restent continues vues de face, de biais et
    /// presque en rasant (une face a 2 degres), en perspective et en ortho :
    /// chaque arete d'une face tournee vers l'oeil est dessinee en entier.
    /// Images : target/view3d-tests/aretes_continues_*.png.
    #[test]
    fn aretes_continues_de_face_de_biais_et_en_rasant() {
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        let (l, h) = (240u32, 200u32);
        let mut v = View3d::new();
        let id = v.add_mesh(boite_de([-50.0; 3], [50.0; 3]));
        v.set_instance(id, Instance { color: [0.85, 0.12, 0.1, 1.0], edges: true, ..Default::default() });
        v.set_background([0.25, 0.45, 0.85, 1.0]);
        for ortho in [false, true] {
            for (yaw, pitch) in [(-90.0, 20.0), (-60.0, 25.0), (-88.0, 2.0), (-30.0, 88.0)] {
                v.camera = Camera { target: [0.0; 3], distance: 420.0, yaw, pitch, ortho, ..Camera::new() };
                let image = match v.render(l, h, None) {
                    Ok(i) => i,
                    Err(e) if e.contains("adaptateur") => {
                        eprintln!("pas de GPU, test du rendu saute : {e}");
                        return;
                    }
                    Err(e) => panic!("{e}"),
                };
                let fichier = format!("aretes_continues_{}_{yaw}_{pitch}.png", if ortho { "ortho" } else { "perspective" });
                image.save_png(dossier.join(&fichier)).unwrap();
                let (c, r) = v.sphere();
                let m = v.camera.projection(l as f32 / h as f32, c, r) * v.camera.vue();
                let px = |p: Vec3| {
                    let q = m.project_point3(p);
                    Vec3::new((q.x + 1.0) * 0.5 * l as f32, (1.0 - q.y) * 0.5 * h as f32, 0.0)
                };
                let oeil = v.camera.oeil();
                // Une face (normale n, de centre 50 n) tournee vers l'oeil.
                let vers_l_oeil = |n: Vec3| if ortho { n.dot(-v.camera.avant()) > 0.0 } else { n.dot(oeil - n * 50.0) > 0.0 };
                let mut trous = vec![];
                for axe in 0..3 {
                    // Les quatre aretes paralleles a `axe` ; leurs deux faces, normales aux deux autres axes.
                    let (u, w) = ((axe + 1) % 3, (axe + 2) % 3);
                    for (su, sw) in [(-1.0f32, -1.0f32), (-1.0, 1.0), (1.0, -1.0), (1.0, 1.0)] {
                        let mut nu = Vec3::ZERO;
                        nu[u] = su;
                        let mut nw = Vec3::ZERO;
                        nw[w] = sw;
                        if !vers_l_oeil(nu) && !vers_l_oeil(nw) {
                            continue;
                        }
                        let (mut a, mut b) = ((nu + nw) * 50.0, (nu + nw) * 50.0);
                        a[axe] = -50.0;
                        b[axe] = 50.0;
                        let (pa, pb) = (px(a), px(b));
                        let n = ((pb - pa).length() as usize).max(2);
                        for k in 0..=n {
                            let t = 0.08 + 0.84 * k as f32 / n as f32;
                            let p = pa + (pb - pa) * t;
                            let (x, y) = (p.x as i32, p.y as i32);
                            let trouve = (-1..=1).any(|dy| (-1..=1).any(|dx| pixel_d_arete(image.pixel((x + dx).clamp(0, l as i32 - 1) as u32, (y + dy).clamp(0, h as i32 - 1) as u32))));
                            if !trouve {
                                trous.push((axe, su, sw, x, y));
                            }
                        }
                    }
                }
                assert!(trous.is_empty(), "{fichier} : aretes interrompues en {trous:?}");
            }
        }
    }

    #[test]
    fn un_fantome_pose_sur_un_solide_ne_se_bat_pas_avec_lui() {
        let mut v = View3d::new();
        let solide = v.add_mesh(cube());
        v.set_instance(solide, Instance { color: [0.5, 0.5, 0.5, 1.0], edges: false, ..Default::default() });
        let fantome = v.add_mesh(cube());
        v.set_instance(fantome, Instance { color: [1.0, 0.1, 0.1, 1.0], style: Style::Ghost(0.55), edges: false, ..Default::default() });
        v.set_background([0.0, 0.0, 0.0, 1.0]);
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        // Iso, de tres pres (l'oeil a un rayon du cube), et rasant.
        for (nom, distance, pitch) in [("fantome_iso", 1.0, None), ("fantome_pres", 0.25, None), ("fantome_rasant", 1.0, Some(3.0))] {
            v.set_view(StdView::Iso);
            if let Some(p) = pitch {
                v.camera.pitch = p;
            }
            v.camera.distance *= distance;
            let image = match v.render(200, 150, None) {
                Ok(i) => i,
                Err(e) if e.contains("adaptateur") => {
                    eprintln!("pas de GPU, test du rendu saute : {e}");
                    return;
                }
                Err(e) => panic!("{e}"),
            };
            image.save_png(dossier.join(format!("{nom}.png"))).unwrap();
            // Tout pixel du cube est teinte de rouge : pas une tache grise.
            let mut cube = 0;
            for y in 0..image.height {
                for x in 0..image.width {
                    let [r, g, b, _] = image.pixel(x, y);
                    if (r, g, b) == (0, 0, 0) {
                        continue;
                    }
                    cube += 1;
                    assert!(r as i32 > g as i32 + 15, "{nom} : pixel ({x}, {y}) sans le fantome : {:?}", [r, g, b]);
                }
            }
            assert!(cube > 1000, "{nom} : le cube se voit");
        }
    }

    /// Un tube (cylindre a 48 facettes, normales lissees) : une surface courbe,
    /// sans arete vive entre ses facettes.
    /// La surbrillance par identifiants donne l'image de ce que faisait
    /// Bool3D : une copie des triangles choisis, en fantome surligne, a la
    /// place de la piece ; dans chaque style, la piece deplacee et coupee.
    #[test]
    fn surbrillance_par_identifiants_comme_une_copie() {
        let place = (Mat4::from_translation(Vec3::new(0.3, -0.2, 0.1)) * Mat4::from_rotation_z(0.4)).to_cols_array_2d();
        let piece = Instance { color: [0.75, 0.7, 0.6, 1.0], transform: place, ..Default::default() };
        let rouge = [1.0, 0.3, 0.3, 1.0];
        let donnees = tube();
        let ids: Vec<u32> = (0..donnees.indices.len() as u32 / 3).map(|t| (t / 4) % 5).collect();
        let choisis = [1u32, 3];
        // La copie : les triangles choisis, sommets renumerotes.
        let mut table: std::collections::HashMap<u32, u32> = std::collections::HashMap::new();
        let mut copie = MeshData { normals: Some(vec![]), ..Default::default() };
        for (t, tri) in donnees.indices.chunks_exact(3).enumerate().filter(|(t, _)| choisis.contains(&ids[*t])) {
            let _ = t;
            for &i in tri {
                let n = *table.entry(i).or_insert_with(|| {
                    copie.positions.push(donnees.positions[i as usize]);
                    copie.normals.as_mut().unwrap().push(donnees.normals.as_ref().unwrap()[i as usize]);
                    copie.positions.len() as u32 - 1
                });
                copie.indices.push(n);
            }
        }
        let coupe = Plane { point: [0.0, 0.0, 0.2], normal: [0.3, 0.2, 1.0], cap_color: None };
        let scene = |par_ids: bool, surligne: bool| {
            let mut v = View3d::new();
            let t = v.add_mesh(donnees.clone());
            v.set_instance(t, piece);
            v.set_triangle_ids(t, Some(ids.clone()));
            if surligne && par_ids {
                v.set_id_highlight(Some(IdHighlight { meshes: vec![t], ids: choisis.to_vec(), color: rouge, ..Default::default() }));
            } else if surligne {
                let c = v.add_mesh(copie.clone());
                v.set_instance(c, Instance { color: rouge, style: Style::Ghost(0.55), highlight: true, pickable: false, transform: place, ..Default::default() });
            }
            v.set_section(Some(coupe));
            v.set_view(StdView::Iso);
            v.set_raytrace_samples(4);
            v
        };
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        for style in [RenderStyle::Shaded, RenderStyle::Sketch, RenderStyle::Wireframe, RenderStyle::RayTraced, RenderStyle::RayTracedRt, RenderStyle::Shadowed] {
            let rendre = |par_ids: bool, surligne: bool| {
                let mut v = scene(par_ids, surligne);
                v.set_render_style(style);
                v.render(320, 240, None)
            };
            let attendu = match rendre(false, true) {
                Ok(i) => i,
                Err(e) if e.contains("adaptateur") => {
                    eprintln!("pas de GPU, test du rendu saute : {e}");
                    return;
                }
                Err(e) => panic!("{e}"),
            };
            let obtenu = rendre(true, true).unwrap();
            let sans = rendre(true, false).unwrap();
            obtenu.save_png(dossier.join(format!("surbrillance_ids_{style:?}.png"))).unwrap();
            attendu.save_png(dossier.join(format!("surbrillance_copie_{style:?}.png"))).unwrap();
            let ecarts = |a: &Image, b: &Image| (0..a.height).flat_map(|y| (0..a.width).map(move |x| (x, y))).filter(|&(x, y)| a.pixel(x, y).iter().zip(b.pixel(x, y)).any(|(p, q)| p.abs_diff(q) > 24)).count();
            let (differents, surlignes) = (ecarts(&obtenu, &attendu), ecarts(&obtenu, &sans));
            eprintln!("{style:?} : {differents} pixels differents de la copie, {surlignes} surlignes");
            assert!(surlignes > 1000, "{style:?} : la surbrillance se voit ({surlignes} pixels)");
            // En fil de fer, la copie ne se voyait pas (ses traits perdaient
            // contre ceux de la piece, a la meme profondeur) : la surbrillance
            // doit seulement s'y voir.
            if style != RenderStyle::Wireframe {
                assert!(differents * 100 < surlignes, "{style:?} : comme la copie ({differents} pixels differents sur {surlignes})");
            }
        }
    }

    /// La face de coupe pleine (`set_section_cap_opacity`) : un cube jaune
    /// coupe, vu de dessus. A 1, un aplat jaune clair (la face sur le plan,
    /// eclairee) ; a 0, le rendu d'avant (plus sombre) ; a 0,8, entre les
    /// deux, plus pres du plein. Dans chaque style.
    #[test]
    fn face_de_coupe_pleine() {
        let mut v = View3d::new();
        let c = v.add_mesh(cube());
        // Pose sur le sol (z = 0), coupe au-dessus.
        v.set_instance(c, Instance { color: [0.95, 0.8, 0.1, 1.0], edges: false, transform: Mat4::from_translation(Vec3::new(0.0, 0.0, 1.0)).to_cols_array_2d(), ..Default::default() });
        v.set_section(Some(Plane { point: [0.0, 0.0, 1.3], normal: [0.0, 0.0, 1.0], cap_color: None }));
        v.set_view(StdView::Top);
        v.set_raytrace_samples(64);
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        let lum = |p: [u8; 4]| p[0] as f32 + p[1] as f32 + p[2] as f32;
        for style in [RenderStyle::Shaded, RenderStyle::Shadowed, RenderStyle::Sketch, RenderStyle::RayTraced, RenderStyle::RayTracedRt] {
            v.set_render_style(style);
            let mut centre = vec![];
            for op in [0.0, 0.8, 1.0] {
                v.set_section_cap_opacity(op);
                let image = match v.render(160, 160, None) {
                    Ok(i) => i,
                    Err(e) if e.contains("adaptateur") => {
                        eprintln!("pas de GPU, test du rendu saute : {e}");
                        return;
                    }
                    Err(e) => panic!("{e}"),
                };
                image.save_png(dossier.join(format!("coupe_pleine_{style:?}_{op}.png"))).unwrap();
                // La moyenne d'un carre au milieu (le bruit du rendu s'y efface).
                let mut s = [0.0f32; 3];
                for y in 70..90 {
                    for x in 70..90 {
                        let p = image.pixel(x, y);
                        (0..3).for_each(|k| s[k] += p[k] as f32 / 400.0);
                    }
                }
                centre.push(s);
            }
            eprintln!("{style:?} : face de coupe a 0 / 0,8 / 1 : {centre:?}");
            let l: Vec<f32> = centre.iter().map(|s| lum([s[0] as u8, s[1] as u8, s[2] as u8, 255])).collect();
            let plein = centre[2];
            // En croquis, lavee sur le papier, comme les faces : jaune pale.
            let ecart = if style == RenderStyle::Sketch { 25.0 } else { 60.0 };
            assert!(plein[0] > plein[2] + ecart && plein[1] > plein[2] + ecart * 0.6, "{style:?} : la face pleine est jaune : {plein:?}");
            assert!((l[2] - l[0]).abs() > 30.0, "{style:?} : la face pleine change l'image : {l:?}");
            assert!((l[1] - l[2]).abs() < (l[1] - l[0]).abs(), "{style:?} : a 0,8, plus pres du plein : {l:?}");
        }
        v.set_section_cap_opacity(f32::NAN);
        assert_eq!(v.section_cap_opacity(), 0.0);
        v.set_section_cap_opacity(3.0);
        assert_eq!(v.section_cap_opacity(), 1.0);
    }

    /// Banc : changer de choix sur une piece de 1,5 million de triangles
    /// (le bras du robot de Bool3D) ; `render` mesure, a part l'image elle-meme.
    /// `cargo crust test --release --features "view3d testing" banc_surbrillance -- --ignored --nocapture`
    #[test]
    #[ignore]
    fn banc_surbrillance_par_identifiants() {
        let cote = 866u32;
        let mut m = MeshData::default();
        for y in 0..=cote {
            for x in 0..=cote {
                let (u, w) = (x as f32 / cote as f32, y as f32 / cote as f32);
                m.positions.push([u * 10.0, w * 10.0, (u * 7.0).sin() * (w * 5.0).cos()]);
            }
        }
        for y in 0..cote {
            for x in 0..cote {
                let a = y * (cote + 1) + x;
                m.indices.extend([a, a + 1, a + cote + 2, a, a + cote + 2, a + cote + 1]);
            }
        }
        let n = m.indices.len() / 3;
        let mut v = View3d::new();
        let t = v.add_mesh(m);
        v.set_triangle_ids(t, Some((0..n as u32).map(|t| t / 8).collect()));
        v.set_view(StdView::Iso);
        let mesurer = |v: &View3d| {
            let debut = std::time::Instant::now();
            v.render(64, 64, None).unwrap();
            debut.elapsed().as_secs_f64() * 1e3
        };
        mesurer(&v);
        let fond = (0..3).map(|_| mesurer(&v)).fold(f64::MAX, f64::min);
        let tout: Vec<u32> = (0..n as u32 / 8).collect();
        for (nom, ids) in [("tout", tout.clone()), ("moitie", tout[..tout.len() / 2].to_vec()), ("tout encore", tout.clone())] {
            v.set_id_highlight(Some(IdHighlight { meshes: vec![t], ids, ..Default::default() }));
            let premier = mesurer(&v);
            eprintln!("{n} triangles, choix {nom} : {:.1} ms de plus que l'image seule ({fond:.1} ms)", premier - fond);
        }
    }

    fn tube() -> MeshData {
        let n = 48;
        let mut positions = vec![];
        let mut normals = vec![];
        for k in 0..n {
            let a = k as f32 / n as f32 * std::f32::consts::TAU;
            for z in [-1.0, 1.0] {
                positions.push([a.cos(), a.sin(), z]);
                normals.push([a.cos(), a.sin(), 0.0]);
            }
        }
        let mut indices = vec![];
        for k in 0..n as u32 {
            let (a, b) = (2 * k, 2 * ((k + 1) % n as u32));
            indices.extend([a, b, b + 1, a, b + 1, a + 1]);
        }
        MeshData { positions, indices, normals: Some(normals), ..Default::default() }
    }

    /// Croquis : papier, traits noirs aux silhouettes et aux aretes vives (pas
    /// entre les facettes d'un tube), hachures bleues sur les faces sombres ;
    /// fantome et repere par-dessus comme en `Shaded` ; la meme image deux
    /// fois (le tremblement ne change pas tout seul).
    #[test]
    fn rendu_croquis() {
        let mut v = View3d::new();
        let bloc = v.add_mesh(cube());
        v.set_instance(bloc, Instance { color: [0.9, 0.35, 0.2, 1.0], edges: true, transform: Mat4::from_translation(Vec3::new(-1.6, 0.0, 0.0)).to_cols_array_2d(), ..Default::default() });
        let t = v.add_mesh(tube());
        v.set_instance(t, Instance { color: [0.75, 0.7, 0.6, 1.0], transform: Mat4::from_translation(Vec3::new(1.6, 0.0, 0.0)).to_cols_array_2d(), ..Default::default() });
        v.set_render_style(RenderStyle::Sketch);
        v.show_grid(Some(1.0));
        v.set_view(StdView::Iso);
        let image = match v.render(480, 360, None) {
            Ok(i) => i,
            Err(e) if e.contains("adaptateur") => {
                eprintln!("pas de GPU, test du rendu saute : {e}");
                return;
            }
            Err(e) => panic!("{e}"),
        };
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        image.save_png(dossier.join("croquis.png")).unwrap();
        assert_eq!(v.render(480, 360, None).unwrap().rgba, image.rgba, "la meme image deux fois");
        let compter = |image: &Image, f: &dyn Fn([u8; 4]) -> bool| (0..image.height).flat_map(|y| (0..image.width).map(move |x| (x, y))).filter(|&(x, y)| f(image.pixel(x, y))).count();
        let encre = |p: [u8; 4]| p[0] < 90 && p[1] < 90 && p[2] < 100;
        // Hachures fines et claires (un grise) : plus sombre que le papier,
        // plus bleu que rouge (le papier est chaud), pas de l'encre.
        let hachure = |p: [u8; 4]| p[2] > p[0] && (120..215).contains(&p[0]);
        // Le papier (presque blanc, chaud) dans le coin, sans grille la.
        let [r, g, b, _] = image.pixel(2, 357);
        assert!(r > 220 && b > 200 && r >= b, "le papier : {:?}", [r, g, b]);
        // Les traits et les hachures, en noir et blanc (lavis nul) : pas de bleu
        // venu de la couleur du tube.
        v.set_sketch_wash(0.0);
        let nb = v.render(480, 360, None).unwrap();
        nb.save_png(dossier.join("croquis_nb.png")).unwrap();
        let (traits, hachures) = (compter(&nb, &encre), compter(&nb, &hachure));
        eprintln!("croquis : {traits} pixels de traits, {hachures} de hachures");
        assert!(traits > 300, "silhouettes et aretes vives : {traits} pixels");
        assert!(hachures > 1500, "hachures : {hachures} pixels");
        // La densite : 0,5 (leger) a des contours deux fois plus epais et
        // des hachures deux fois plus ecartees (moins de droites, comptees en
        // passages papier / hachure le long des lignes) ; en 2 (dense), elles
        // se fondent presque en un grise.
        assert_eq!(v.sketch_density(), 1.0);
        v.set_sketch_density(0.5);
        let leger = v.render(480, 360, None).unwrap();
        leger.save_png(dossier.join("croquis_leger.png")).unwrap();
        v.set_sketch_density(2.0);
        let dense = v.render(480, 360, None).unwrap();
        dense.save_png(dossier.join("croquis_dense.png")).unwrap();
        let passages = |image: &Image| (0..image.height).map(|y| (1..image.width).filter(|&x| hachure(image.pixel(x, y)) != hachure(image.pixel(x - 1, y))).count()).sum::<usize>();
        let (traits_leger, hachures_leger, hachures, hachures_dense) = (compter(&leger, &encre), passages(&leger), passages(&nb), passages(&dense));
        eprintln!("leger : {traits_leger} traits, {hachures_leger} hachures ; dense : {hachures_dense} hachures");
        assert!(traits_leger as f32 > traits as f32 * 1.5, "contours plus epais en leger : {traits_leger} au lieu de {traits}");
        assert!(hachures_leger * 10 < hachures * 9 && hachures_leger * 10 < hachures_dense * 9, "moins de hachures en leger : {hachures_leger}, {hachures} par defaut, {hachures_dense} en dense");
        v.set_sketch_density(f32::NAN);
        assert_eq!(v.sketch_density(), 1.0);
        v.set_sketch_density(10.0);
        assert_eq!(v.sketch_density(), 2.0);
        v.set_sketch_density(1.0);
        // Rien de cela en Shaded (sans la grille, bleue elle aussi).
        v.show_grid(None);
        let croquis_seul = passages(&v.render(480, 360, None).unwrap());
        v.set_render_style(RenderStyle::Shaded);
        v.set_background_preset(BackgroundPreset::White);
        let ombre = passages(&v.render(480, 360, None).unwrap());
        assert!(ombre * 10 < croquis_seul, "pas de hachures en Shaded : {ombre} passages, {croquis_seul} en croquis");
        v.show_grid(Some(1.0));
        v.set_render_style(RenderStyle::Sketch);
        v.set_sketch_wash(0.3);

        // Un repere, la surbrillance et un fantome restent dessines comme en Shaded.
        let haut = Vec3::new(-1.6, 0.0, 1.0);
        let (centre, rayon) = v.sphere();
        let vp = v.camera.projection(480.0 / 360.0, centre, rayon) * v.camera.vue();
        let c = vp * haut.extend(1.0);
        let (px, py) = (((c.x / c.w + 1.0) * 240.0) as u32, ((1.0 - c.y / c.w) * 180.0) as u32);
        let avant = image.pixel(px, py);
        v.set_markers(vec![Marker { position: haut.into(), size_px: 12.0, color: [0.0, 1.0, 0.0, 1.0], ..Default::default() }]);
        let p = v.render(480, 360, None).unwrap().pixel(px, py);
        assert!(p[1] > 200 && p[0] < 80, "le repere vert sur le dessus du bloc : {p:?}");
        v.set_markers(vec![]);
        let mut i = v.instance(bloc).unwrap();
        i.highlight = true;
        v.set_instance(bloc, i);
        let p = v.render(480, 360, None).unwrap().pixel(px, py);
        assert!(p[0] as i32 - p[2] as i32 > avant[0] as i32 - avant[2] as i32 + 20, "surbrillance : {p:?} au lieu de {avant:?}");
        i.highlight = false;
        i.style = Style::Ghost(0.5);
        v.set_instance(bloc, i);
        let fantome = v.render(480, 360, None).unwrap();
        fantome.save_png(dossier.join("croquis_fantome.png")).unwrap();
        // Un croquis attenue : entre la piece pleine et le papier.
        let p = fantome.pixel(px, py);
        assert!(p != avant && p[0] >= avant[0].min(p[0]) && p[1] > avant[1], "le fantome, plus pale que la piece : {p:?} au lieu de {avant:?}");

        let planche = v.render_sheet(512).unwrap();
        planche.save_png(dossier.join("croquis_planche.png")).unwrap();
        assert!(compter(&planche, &encre) > 400, "la planche aussi en croquis");
    }

    /// Fil de fer : les cotes des triangles dans la couleur de la piece (ses
    /// couleurs par sommet aussi), sans faces : on voit au travers ; la
    /// surbrillance ; un fantome attenue ; Ghost(0) : rien.
    #[test]
    fn rendu_fil_de_fer() {
        let mut v = View3d::new();
        let bloc = v.add_mesh(cube());
        let centre = Vec3::new(-1.6, 0.0, 0.0);
        let bleu = [0.2, 0.45, 1.0, 1.0];
        v.set_instance(bloc, Instance { color: bleu, edges: true, transform: Mat4::from_translation(centre).to_cols_array_2d(), ..Default::default() });
        // Un tube aux couleurs par sommet : rouge en bas, vert en haut.
        let mut t = tube();
        t.colors = Some(t.positions.iter().map(|p| if p[2] < 0.0 { [1.0, 0.1, 0.1, 1.0] } else { [0.1, 1.0, 0.1, 1.0] }).collect());
        let tube = v.add_mesh(t);
        v.set_instance(tube, Instance { transform: Mat4::from_translation(Vec3::new(1.6, 0.0, 0.0)).to_cols_array_2d(), ..Default::default() });
        v.set_view(StdView::Iso);
        // Un trait jaune derriere le bloc.
        let vers_oeil = (v.camera.oeil() - centre).normalize();
        let travers = vers_oeil.cross(Vec3::Z).normalize() * 0.5;
        let derriere = centre - vers_oeil * 2.2;
        v.set_lines(vec![Line { a: (derriere - travers).into(), b: (derriere + travers).into(), color: [1.0, 1.0, 0.0, 1.0] }]);
        let rendre = |v: &View3d| match v.render(480, 360, None) {
            Ok(i) => Some(i),
            Err(e) if e.contains("adaptateur") => None,
            Err(e) => panic!("{e}"),
        };
        let Some(plein) = rendre(&v) else {
            eprintln!("pas de GPU, test du rendu saute");
            return;
        };
        v.set_render_style(RenderStyle::Wireframe);
        let fil = rendre(&v).unwrap();
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        fil.save_png(dossier.join("fil_de_fer.png")).unwrap();
        let compter = |image: &Image, f: &dyn Fn([u8; 4]) -> bool| (0..image.height).flat_map(|y| (0..image.width).map(move |x| (x, y))).filter(|&(x, y)| f(image.pixel(x, y))).count();
        let bleus = |p: [u8; 4]| p[2] > 150 && p[2] as i32 > p[0] as i32 + 80;
        let jaunes = |p: [u8; 4]| p[0] > 200 && p[1] > 200 && p[2] < 80;
        let rouges = |p: [u8; 4]| p[0] > 180 && p[1] < 90 && p[2] < 90;
        let verts = |p: [u8; 4]| p[1] > 180 && p[0] < 90 && p[2] < 90;
        let (b_plein, b_fil) = (compter(&plein, &bleus), compter(&fil, &bleus));
        assert!(b_fil > 300 && b_fil * 4 < b_plein, "le bloc en traits bleus : {b_fil} pixels, {b_plein} en faces");
        assert!(compter(&plein, &jaunes) < 5 && compter(&fil, &jaunes) < 5, "le trait de derriere : cache par les faces, aussi en fil de fer");
        assert!(compter(&fil, &rouges) > 100 && compter(&fil, &verts) > 100, "les couleurs par sommet du tube");
        // Le centre de la face avant du bloc : le fond (pas de faces).
        let (c, r) = v.sphere();
        let vp = v.camera.projection(480.0 / 360.0, c, r) * v.camera.vue();
        let q = vp * (centre + vers_oeil * 0.2).extend(1.0);
        let (px, py) = (((q.x / q.w + 1.0) * 240.0) as u32, ((1.0 - q.y / q.w) * 180.0) as u32);
        assert!(bleus(plein.pixel(px, py)) || plein.pixel(px, py) != fil.pixel(px, py), "une face en Shaded");
        // Faces cachees : le milieu d'une arete de derriere (le coin le plus
        // loin de l'oeil, et un de ses voisins) ne se voit pas ; il se voit
        // a travers un fantome.
        let loin = centre - Vec3::new(vers_oeil.x.signum(), vers_oeil.y.signum(), vers_oeil.z.signum());
        let milieu = loin + Vec3::new(0.0, 0.0, 1.0) * vers_oeil.z.signum();
        let q = vp * milieu.extend(1.0);
        let (mx, my) = (((q.x / q.w + 1.0) * 240.0) as i32, ((1.0 - q.y / q.w) * 180.0) as i32);
        let autour = |image: &Image, f: &dyn Fn([u8; 4]) -> bool| (-3..=3).flat_map(|dy| (-3..=3).map(move |dx| (mx + dx, my + dy))).filter(|&(x, y)| f(image.pixel(x as u32, y as u32))).count();
        let teinte_bleue = |p: [u8; 4]| p[2] as i32 > p[0] as i32 + 30;
        assert_eq!(autour(&fil, &teinte_bleue), 0, "l'arete de derriere est cachee");
        // Surbrillance : en orange.
        let mut i = v.instance(bloc).unwrap();
        i.highlight = true;
        v.set_instance(bloc, i);
        let orange = |p: [u8; 4]| p[0] > 200 && p[1] > 100 && p[1] < 200 && p[2] < 90;
        let surbrille = rendre(&v).unwrap();
        assert!(compter(&surbrille, &orange) > 300 && compter(&surbrille, &bleus) < 20, "la surbrillance");
        i.highlight = false;
        // Un fantome : plus pale ; Ghost(0) : rien.
        i.style = Style::Ghost(0.4);
        v.set_instance(bloc, i);
        let fantome = rendre(&v).unwrap();
        fantome.save_png(dossier.join("fil_de_fer_fantome.png")).unwrap();
        // Le bleu des traits du bloc plein, et du fantome aux memes pixels.
        let traits_bloc: Vec<(u32, u32)> = (0..360).flat_map(|y| (0..480).map(move |x| (x, y))).filter(|&(x, y)| bleus(fil.pixel(x, y))).collect();
        let bleu_moyen = |image: &Image| traits_bloc.iter().map(|&(x, y)| image.pixel(x, y)[2] as f64).sum::<f64>() / traits_bloc.len() as f64;
        let (plein_b, fantome_b) = (bleu_moyen(&fil), bleu_moyen(&fantome));
        assert!(fantome_b < plein_b * 0.8 && fantome_b > 60.0, "le fantome attenue : bleu {fantome_b:.0} au lieu de {plein_b:.0}");
        assert!(autour(&fantome, &teinte_bleue) > 0, "a travers un fantome, l'arete de derriere se voit");
        i.style = Style::Ghost(0.0);
        v.set_instance(bloc, i);
        assert!(compter(&rendre(&v).unwrap(), &|p| p[2] as i32 > p[0] as i32 + 30) < 5, "Ghost(0) : rien");
        // La planche aussi.
        i.style = Style::Solid;
        v.set_instance(bloc, i);
        let planche = v.render_sheet(512).unwrap();
        assert!(compter(&planche, &bleus) > 300, "la planche en fil de fer");
    }

    /// Mesure (a la main, en release) : une scene de 8,4 millions de
    /// triangles (comme le robot de Bool3D) en `Shaded` puis en `Wireframe`,
    /// en 1600 x 1000 : preparation des segments, ms par image.
    /// `cargo test --release --features "view3d testing" --lib mesure_du_fil_de_fer -- --ignored --nocapture`
    #[test]
    #[ignore]
    fn mesure_du_fil_de_fer() {
        let mut v = View3d::new();
        // 16 pieces de 2 x 512 x 512 triangles (un plateau ondule).
        let n = 512usize;
        for k in 0..16 {
            let positions = (0..=n).flat_map(|j| (0..=n).map(move |i| {
                let (x, y) = (i as f32 / n as f32, j as f32 / n as f32);
                [x, y, 0.05 * (x * 40.0).sin() * (y * 30.0).cos()]
            })).collect();
            let id = v.add_mesh(MeshData { positions, indices: grille(n, n), normals: None, colors: None });
            let (x, y) = ((k % 4) as f32 * 1.2, (k / 4) as f32 * 1.2);
            v.set_instance(id, Instance { color: [0.8, 0.6, 0.3, 1.0], transform: Mat4::from_translation(Vec3::new(x, y, 0.0)).to_cols_array_2d(), ..Default::default() });
        }
        let triangles: usize = v.maillages.values().map(|m| m.geometrie.indices.len() / 3).sum();
        v.set_view(StdView::Iso);
        for style in [RenderStyle::Shaded, RenderStyle::Wireframe] {
            v.set_render_style(style);
            let (preparation, images) = super::super::gpu::mesurer_des_images(&v, 1600, 1000, 60).unwrap();
            let mut triees = images[5..].to_vec();
            triees.sort_by(f64::total_cmp);
            println!("{style:?} : {triangles} triangles, preparation {preparation:.0} ms, image mediane {:.1} ms, pire {:.1} ms", triees[triees.len() / 2], triees[triees.len() - 1]);
        }
    }

    /// Une navigation (budget reduit du trace) : la camera seule change.
    /// Coupe, sol, fond, couleur ou position d'une piece : la scene change.
    #[test]
    fn la_camera_seule_est_une_navigation() {
        let mut v = View3d::new();
        let id = v.add_mesh(cube());
        v.set_instance(id, Instance::default());
        let (rt, scene) = (v.signature_rt(), v.signature_scene_rt());
        v.camera.yaw += 1.0;
        v.camera.distance *= 0.9;
        assert_ne!(v.signature_rt(), rt, "la camera relance l'accumulation");
        assert_eq!(v.signature_scene_rt(), scene, "la camera seule : une navigation");
        let changements: [fn(&mut View3d, MeshId); 12] = [
            |v, id| v.set_instance(id, Instance { color: [0.1, 0.9, 0.1, 1.0], ..Default::default() }),
            |v, id| v.set_instance(id, Instance { transform: Mat4::from_translation(Vec3::X).to_cols_array_2d(), ..Default::default() }),
            |v, _| v.set_section(Some(Plane { point: [0.0; 3], normal: [1.0, 0.0, 0.0], cap_color: None })),
            |v, _| v.set_background([0.5, 0.5, 0.5, 1.0]),
            |v, _| v.set_raytrace_seed(7),
            |v, _| _ = v.add_light(RectLight::default()),
            |v, _| v.set_sun_intensity(0.5),
            |v, _| v.set_sun_direction(Some([1.0, 0.0, 1.0])),
            |v, _| v.set_sky_intensity(0.0),
            |v, _| v.set_exposure(2.0),
            |v, _| v.set_lens(Some(Lens { radius: 0.1, focus_distance: 3.0 })),
            |v, id| v.set_instance_material(id, Material { tint: 0.0, ..Default::default() }),
        ];
        for (k, changer) in changements.iter().enumerate() {
            let scene = v.signature_scene_rt();
            changer(&mut v, id);
            assert_ne!(v.signature_scene_rt(), scene, "changement {k} : la scene change, pas une navigation");
        }
    }

    /// Mesure (a la main, en release) : 3,1 millions de triangles en
    /// `RayTraced`, 1600 x 1000, la camera tourne d'un degre par image sur 32
    /// images puis s'arrete ; puis la couleur d'une piece change a chaque
    /// image (budget plein). Duree mediane des images en mouvement,
    /// echantillons par image, temps jusqu'a 256 echantillons apres l'arret.
    /// `cargo test --release --features "view3d testing" --lib mesure_du_trace_en_navigation -- --ignored --nocapture`
    #[test]
    #[ignore]
    fn mesure_du_trace_en_navigation() {
        let mut v = View3d::new();
        let n = 512usize;
        let mut ids = vec![];
        for k in 0..6 {
            let positions = (0..=n).flat_map(|j| (0..=n).map(move |i| {
                let (x, y) = (i as f32 / n as f32, j as f32 / n as f32);
                [x, y, 0.05 * (x * 40.0).sin() * (y * 30.0).cos()]
            })).collect();
            let id = v.add_mesh(MeshData { positions, indices: grille(n, n), normals: None, colors: None });
            let (x, y) = ((k % 3) as f32 * 1.2, (k / 3) as f32 * 1.2);
            v.set_instance(id, Instance { color: [0.8, 0.6, 0.3, 1.0], transform: Mat4::from_translation(Vec3::new(x, y, 0.0)).to_cols_array_2d(), ..Default::default() });
            ids.push(id);
        }
        let triangles: usize = v.maillages.values().map(|m| m.geometrie.indices.len() / 3).sum();
        v.set_view(StdView::Iso);
        v.set_render_style(RenderStyle::RayTraced);
        v.set_raytrace_during_gestures(true);
        let premier = ids[0];
        type Bouger = Box<dyn Fn(&mut View3d, usize)>;
        let gestes: [(&str, Bouger); 2] = [
            ("camera (navigation)", Box::new(|v: &mut View3d, _| v.camera.yaw += 1.0)),
            ("couleur d'une piece", Box::new(move |v: &mut View3d, i| v.set_instance(premier, Instance { color: [0.8, 0.6, 0.3 + 0.01 * (i % 2) as f32, 1.0], ..v.maillages[&premier].instance }))),
        ];
        for (nom, bouger) in &gestes {
            let images = super::super::gpu::mesurer_des_changements(&v, 1600, 1000, 32, bouger).unwrap();
            let mut ms: Vec<f64> = images[3..32].iter().map(|x| x.0).collect();
            ms.sort_by(f64::total_cmp);
            let mut ech: Vec<u32> = images[3..32].iter().map(|x| x.1).collect();
            ech.sort();
            let lents = images[3..32].iter().filter(|x| x.0 > 16.67).count();
            let retour: f64 = images[32..].iter().map(|x| x.0).sum();
            let (_, fin) = images.last().copied().unwrap();
            println!(
                "{nom} : {triangles} triangles, image mediane {:.2} ms, {lents}/29 au-dela de 16,67 ms, {} echantillons par image (mediane), {fin} echantillons {retour:.0} ms apres l'arret ({} images)",
                ms[ms.len() / 2],
                ech[ech.len() / 2],
                images.len() - 32
            );
        }
    }

    /// Croquis : un fantome reste un croquis (contours, hachures, lavis),
    /// attenue par son opacite. Ghost(0.5) : moitie piece pleine, moitie ce
    /// qui est derriere ; Ghost(0.99) : presque la piece pleine (un fondu ne
    /// saute pas) ; Ghost(0) : rien. Un trait devant le fantome reste net, un
    /// trait derriere s'attenue.
    #[test]
    fn croquis_des_fantomes() {
        let mut v = View3d::new();
        let bloc = v.add_mesh(cube());
        let centre = Vec3::new(-1.6, 0.0, 0.0);
        v.set_instance(bloc, Instance { color: [0.9, 0.35, 0.2, 1.0], edges: true, transform: Mat4::from_translation(centre).to_cols_array_2d(), ..Default::default() });
        let t = v.add_mesh(tube());
        v.set_instance(t, Instance { color: [0.75, 0.7, 0.6, 1.0], transform: Mat4::from_translation(Vec3::new(1.6, 0.0, 0.0)).to_cols_array_2d(), ..Default::default() });
        v.set_render_style(RenderStyle::Sketch);
        v.show_grid(Some(1.0));
        v.set_view(StdView::Iso);
        // Deux traits verts : l'un devant le bloc (vers l'oeil), l'autre derriere.
        let vers_oeil = (v.camera.oeil() - centre).normalize();
        let travers = vers_oeil.cross(Vec3::Z).normalize() * 0.7;
        let haut = travers.cross(vers_oeil).normalize() * 0.45;
        let devant = centre + vers_oeil * 2.2 + haut;
        let derriere = centre - vers_oeil * 2.2 - haut;
        let vert = [0.0, 1.0, 0.0, 1.0];
        v.set_lines(vec![
            Line { a: (devant - travers).into(), b: (devant + travers).into(), color: vert },
            Line { a: (derriere - travers).into(), b: (derriere + travers).into(), color: vert },
        ]);
        let style = |v: &mut View3d, s: Style| {
            let mut i = v.instance(bloc).unwrap();
            i.style = s;
            v.set_instance(bloc, i);
            match v.render(480, 360, None) {
                Ok(i) => Some(i),
                Err(e) if e.contains("adaptateur") => None,
                Err(e) => panic!("{e}"),
            }
        };
        let Some(plein) = style(&mut v, Style::Solid) else {
            eprintln!("pas de GPU, test du rendu saute");
            return;
        };
        // Ghost(0) : rien (Hidden ne convient pas : la piece cachee sort du cadrage).
        let cache = style(&mut v, Style::Ghost(0.0)).unwrap();
        let moitie = style(&mut v, Style::Ghost(0.5)).unwrap();
        let presque = style(&mut v, Style::Ghost(0.99)).unwrap();
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        moitie.save_png(dossier.join("croquis_fantome_50.png")).unwrap();
        presque.save_png(dossier.join("croquis_fantome_99.png")).unwrap();
        plein.save_png(dossier.join("croquis_fantome_plein.png")).unwrap();
        cache.save_png(dossier.join("croquis_fantome_0.png")).unwrap();

        // Les pixels du bloc : ceux ou la piece pleine change l'image.
        let pixels: Vec<(u32, u32)> = (0..360).flat_map(|y| (0..480).map(move |x| (x, y))).collect();
        let ecart = |a: [u8; 4], b: [u8; 4]| (0..3).map(|k| (a[k] as i32 - b[k] as i32).abs()).max().unwrap();
        let bloc_px: Vec<(u32, u32)> = pixels.iter().copied().filter(|&(x, y)| ecart(plein.pixel(x, y), cache.pixel(x, y)) > 30).collect();
        assert!(bloc_px.len() > 5000, "le bloc : {} pixels", bloc_px.len());
        let encre = |image: &Image| bloc_px.iter().filter(|&&(x, y)| image.pixel(x, y)[..3].iter().all(|&c| c < 90)).count();
        assert!(encre(&cache) * 200 < bloc_px.len() && encre(&plein) > 200, "Ghost(0) : pas un trait ({} pixels d'encre, {} en plein)", encre(&cache), encre(&plein));
        // Ghost(0.5) : le melange, a l'arrondi pres (traits et contours tremblent un peu).
        let moyenne = |f: &dyn Fn(u32, u32) -> f64| bloc_px.iter().map(|&(x, y)| f(x, y)).sum::<f64>() / bloc_px.len() as f64;
        let melange = moyenne(&|x, y| {
            let (m, p, c) = (moitie.pixel(x, y), plein.pixel(x, y), cache.pixel(x, y));
            (0..3).map(|k| (m[k] as f64 - (p[k] as f64 + c[k] as f64) / 2.0).abs()).sum::<f64>() / 3.0
        });
        assert!(melange < 8.0, "Ghost(0.5) : moitie piece, moitie fond : ecart moyen {melange:.1}");
        // Ghost(0.99) : la piece pleine, presque.
        let proche = moyenne(&|x, y| ecart(presque.pixel(x, y), plein.pixel(x, y)) as f64);
        let loin = bloc_px.iter().filter(|&&(x, y)| ecart(presque.pixel(x, y), plein.pixel(x, y)) > 40).count();
        assert!(proche < 3.0 && loin * 100 < bloc_px.len(), "Ghost(0.99) comme Solid : ecart moyen {proche:.2}, {loin} pixels loin");
        // Les traits verts : devant, net sur le fantome ; derriere, attenue
        // (cache par la piece pleine, presque cache par Ghost(0.99)).
        let verts = |image: &Image| pixels.iter().filter(|&&(x, y)| {
            let p = image.pixel(x, y);
            p[1] > 200 && p[0] < 90 && p[2] < 90
        }).count();
        let (v_plein, v_cache, v_moitie, v_presque) = (verts(&plein), verts(&cache), verts(&moitie), verts(&presque));
        assert!(v_cache > v_plein + 20, "le bloc plein cache le trait de derriere : {v_plein} contre {v_cache}");
        assert!(v_moitie.abs_diff(v_plein) <= 6 && v_presque.abs_diff(v_plein) <= 6, "seul le trait de devant est net : {v_moitie}, {v_presque} pour {v_plein}");
    }

    /// Rendu : le ciel et le soleil eclairent, le sol montre l'ombre ; la
    /// meme image a chaque fois (hasard fixe) ; plus d'echantillons, moins de bruit.
    #[test]
    fn rendu_lancer_de_rayons() {
        let mut v = View3d::new();
        let bloc = v.add_mesh(cube());
        v.set_instance(bloc, Instance { color: [0.9, 0.35, 0.2, 1.0], edges: true, transform: Mat4::from_translation(Vec3::new(-1.6, 0.0, 1.0)).to_cols_array_2d(), ..Default::default() });
        v.set_instance_material(bloc, Material { roughness: 0.15, specular: 0.8, metallic: 0.0, transmission: 0.0, ior: 1.5, tint: 1.0 });
        let t = v.add_mesh(tube());
        v.set_instance(t, Instance { color: [0.3, 0.6, 0.9, 1.0], transform: Mat4::from_translation(Vec3::new(1.6, 0.0, 1.0)).to_cols_array_2d(), ..Default::default() });
        v.set_instance_material(t, Material { roughness: 0.9, specular: 0.2, metallic: 0.0, transmission: 0.0, ior: 1.5, tint: 1.0 });
        v.set_background_preset(BackgroundPreset::LightGrey);
        v.set_render_style(RenderStyle::RayTraced);
        v.set_view(StdView::Iso);
        let image = match v.render_with_samples(480, 360, None, 64) {
            Ok(i) => i,
            Err(e) if e.contains("adaptateur") => {
                eprintln!("pas de GPU, test du rendu saute : {e}");
                return;
            }
            Err(e) => panic!("{e}"),
        };
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        image.save_png(dossier.join("rendu.png")).unwrap();
        let rendre = |v: &View3d, spp: u32| v.render_with_samples(480, 360, None, spp).unwrap();
        let ecart = |a: &Image, b: &Image| a.rgba.iter().zip(&b.rgba).map(|(x, y)| (*x as i32 - *y as i32).unsigned_abs() as u64).sum::<u64>() as f64 / a.rgba.len() as f64;
        let differents = |a: &Image, b: &Image| a.rgba.chunks(4).zip(b.rgba.chunks(4)).filter(|(x, y)| x.iter().zip(y.iter()).any(|(p, q)| (*p as i32 - *q as i32).abs() > 20)).count();
        let pixel = |v: &View3d, p: Vec3| {
            let (centre, rayon) = v.sphere();
            let c = v.camera.projection(480.0 / 360.0, centre, rayon) * v.camera.vue() * p.extend(1.0);
            (((c.x / c.w + 1.0) * 240.0) as u32, ((1.0 - c.y / c.w) * 180.0) as u32)
        };
        // Le meme hasard a chaque fois (a l'arrondi pres : hors fenetre, le
        // decoupage des envois suit le temps mesure, et l'ordre des sommes avec).
        let presque = |a: &Image, b: &Image| a.rgba.iter().zip(&b.rgba).all(|(x, y)| (*x as i32 - *y as i32).abs() <= 2);
        assert!(presque(&rendre(&v, 64), &image), "la meme image deux fois");
        // Plus d'echantillons, moins de bruit (par rapport a 256).
        let reference = rendre(&v, 256);
        let (e4, e64) = (ecart(&rendre(&v, 4), &reference), ecart(&image, &reference));
        assert!(e64 < e4 * 0.5, "bruit a 4 : {e4}, a 64 : {e64}");
        // Le debruiteur : bien moins de bruit a 8 ; rien a l'arrivee (256, l'image brute).
        assert!(v.raytrace_denoise(), "oui par defaut");
        let d8 = ecart(&rendre(&v, 8), &reference);
        v.set_raytrace_denoise(false);
        let b8 = ecart(&rendre(&v, 8), &reference);
        assert!(presque(&rendre(&v, 256), &reference), "a 256 : l'image brute");
        v.set_raytrace_denoise(true);
        assert!(d8 < b8 * 0.7, "a 8 : debruite {d8}, brut {b8}");
        // Le fond la ou il n'y a rien ; le sol porte l'ombre (et rien sans lui).
        let [r, g, b, _] = image.pixel(3, 3);
        assert!((r as i32 - 204).abs() <= 3 && (b as i32 - 212).abs() <= 3, "le fond gris clair : {:?}", [r, g, b]);
        v.set_ground_shadows(false);
        let sans_sol = rendre(&v, 64);
        let ombre = differents(&image, &sans_sol);
        assert!(ombre > 3000, "l'ombre au sol : {ombre} pixels");
        v.set_ground_shadows(true);
        // La matiere change l'image du bloc.
        v.set_instance_material(bloc, Material { roughness: 1.0, specular: 0.0, metallic: 0.0, transmission: 0.0, ior: 1.5, tint: 1.0 });
        let mat = rendre(&v, 64);
        assert!(differents(&image, &mat) > 300, "brillant ou mat : {} pixels", differents(&image, &mat));
        v.set_instance_material(bloc, Material { roughness: 0.15, specular: 0.8, metallic: 0.0, transmission: 0.0, ior: 1.5, tint: 1.0 });
        // Par-dessus : un repere ; un fantome (pas trace : son ombre disparait).
        let dessus = pixel(&v, Vec3::new(-1.6, 0.0, 2.0));
        v.set_markers(vec![Marker { position: [-1.6, 0.0, 2.0], size_px: 12.0, color: [0.0, 1.0, 0.0, 1.0], ..Default::default() }]);
        let p = rendre(&v, 4).pixel(dessus.0, dessus.1);
        assert!(p[1] > 200 && p[0] < 80, "le repere vert : {p:?}");
        v.set_markers(vec![]);
        let mut i = v.instance(t).unwrap();
        i.style = Style::Ghost(0.4);
        v.set_instance(t, i);
        let fantome = rendre(&v, 64);
        fantome.save_png(dossier.join("rendu_fantome.png")).unwrap();
        let (x, y) = pixel(&v, Vec3::new(1.6, 0.0, 1.0));
        assert_ne!(fantome.pixel(x, y), image.pixel(x, y), "le tube en fantome");
        i.style = Style::Solid;
        v.set_instance(t, i);
        // La coupe : la matiere coupee, en aplat rouge (eclaire), au milieu du bloc.
        v.set_section(Some(Plane { point: [0.0; 3], normal: [0.0, -1.0, 0.0], cap_color: Some([1.0, 0.0, 0.0, 1.0]) }));
        let mut face = v.clone();
        face.camera.orienter(StdView::Front);
        face.cadrer(480.0 / 360.0);
        let (x, y) = pixel(&face, Vec3::new(-1.6, 0.0, 1.0));
        let p = rendre(&face, 16).pixel(x, y);
        assert!(p[0] > 120 && p[1] < 60 && p[2] < 60, "la coupe en rouge : {p:?}");
        v.set_section(None);
        v.render_sheet(512).unwrap().save_png(dossier.join("rendu_planche.png")).unwrap();
    }

    /// `set_raytrace_seed` : la meme graine, la meme image ; deux graines
    /// (meme voisines, meme 0), la meme image avec un grain sans rapport,
    /// dans les deux traces.
    #[test]
    fn graine_du_trace() {
        let mut v = scene_miroir();
        v.set_background_preset(BackgroundPreset::LightGrey);
        v.set_view(StdView::Iso);
        v.set_raytrace_denoise(false);
        for style in [RenderStyle::RayTraced, RenderStyle::RayTracedRt] {
            v.set_render_style(style);
            let mut rendre = |graine: u32, spp: u32| {
                v.set_raytrace_seed(graine);
                v.render_with_samples(480, 360, None, spp)
            };
            let reference = match rendre(0, 512) {
                Ok(i) => i,
                Err(e) if e.contains("adaptateur") => return eprintln!("pas de GPU, test saute : {e}"),
                Err(e) => panic!("{e}"),
            };
            // Quatre echantillons : un seul envoi, la meme image au bit pres.
            let images: Vec<Image> = [0, 1, 2, 2].iter().map(|&g| rendre(g, 4).unwrap()).collect();
            assert!(images[2].rgba == images[3].rgba, "{style:?} : la meme graine, la meme image");
            // Le grain : l'ecart a la reference, la ou elle n'est pas saturee.
            let grain = |i: &Image| -> Vec<f64> { i.rgba.iter().zip(&reference.rgba).map(|(a, r)| if (30..225).contains(r) { *a as f64 - *r as f64 } else { 0.0 }).collect() };
            let moyenne = |i: &Image| i.rgba.iter().map(|c| *c as f64).sum::<f64>() / i.rgba.len() as f64;
            for (a, b) in [(0, 1), (1, 2), (0, 2)] {
                let (ga, gb) = (grain(&images[a]), grain(&images[b]));
                let p = |x: &[f64], y: &[f64]| x.iter().zip(y).map(|(a, b)| a * b).sum::<f64>();
                let correlation = p(&ga, &gb) / (p(&ga, &ga) * p(&gb, &gb)).sqrt();
                eprintln!("{style:?}, graines {a} et {b} : correlation du grain {correlation:.3}");
                // Pas 0 tout a fait : ACES decale un peu la moyenne d'un pixel bruite.
                assert!(correlation.abs() < 0.15, "{style:?}, graines {a} et {b} : correlation {correlation:.3}");
                assert!((moyenne(&images[a]) - moyenne(&images[b])).abs() < 0.5, "la meme image au grain pres");
            }
        }
    }

    /// Un plafonnier tourne vers le bas, de demi-cotes `x` et `y`.
    fn plafonnier(c: [f32; 3], x: f32, y: f32, intensity: f32) -> RectLight {
        RectLight { center: c, half_u: [0.0, y, 0.0], half_v: [x, 0.0, 0.0], intensity, ..Default::default() }
    }

    /// La luminance lineaire moyenne d'un carre de 5 x 5 pixels : l'inverse
    /// de ce que fait l'affichage (ACES, puis sRGB).
    fn radiance(i: &Image, x: u32, y: u32) -> f32 {
        let mut s = 0.0;
        for k in 0..25 {
            let c = i.pixel(x + k % 5 - 2, y + k / 5 - 2)[1] as f32 / 255.0;
            let c = if c <= 0.04045 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) };
            let (a, b) = (2.43 * c - 2.51, 0.59 * c - 0.03);
            s += (-b - (b * b - 4.0 * a * 0.14 * c).sqrt()) / (2.0 * a);
        }
        s / 25.0
    }

    /// Sans soleil, ni ciel, ni sol, brut, sur fond noir.
    fn dans_le_noir(v: &mut View3d) {
        v.set_sun_intensity(0.0);
        v.set_sky_intensity(0.0);
        v.set_ground_shadows(false);
        v.set_raytrace_denoise(false);
        v.set_background([0.0, 0.0, 0.0, 1.0]);
    }

    fn sans_carte() -> bool {
        match View3d::new().render(16, 16, None) {
            Err(e) if e.contains("adaptateur") => {
                eprintln!("pas de GPU, test saute : {e}");
                true
            }
            _ => false,
        }
    }

    const TRACES: [RenderStyle; 2] = [RenderStyle::RayTraced, RenderStyle::RayTracedRt];

    /// `RectLight` : l'eclairement d'un plan mat est celui de la formule
    /// exacte (facteur de forme d'un rectangle parallele), que la lumiere soit
    /// large, fine, tres proche, d'un bloc ou en quatre morceaux ; et un metal
    /// blanc sous une lumiere immense lui renvoie sa radiance (la lumiere
    /// tiree et celle trouvee par le rebond comptent pour une, pas deux).
    #[test]
    fn lumiere_juste() {
        if sans_carte() {
            return;
        }
        // Vu de dessus, au travers du dos de la lumiere (invisible).
        let plan = |matiere: Material, couleur: f32| {
            let mut v = View3d::new();
            poser_cube(&mut v, [0.0, 0.0, -0.1], [4.0, 4.0, 0.1], [couleur, couleur, couleur, 1.0], matiere);
            dans_le_noir(&mut v);
            v.set_view(StdView::Top);
            let mut c = v.camera();
            c.ortho = true;
            v.set_camera(c);
            v
        };
        let forme = |x: f32, y: f32| {
            let (p, q) = ((1.0 + x * x).sqrt(), (1.0 + y * y).sqrt());
            4.0 / std::f32::consts::TAU * (x / p * (y / p).atan() + y / q * (x / q).atan())
        };
        for style in TRACES {
            for (x, y, h, l) in [(0.5, 0.5, 1.0, 2.0), (2.0, 2.0, 0.5, 0.6), (0.02, 1.5, 1.0, 30.0), (0.5, 0.5, 0.05, 0.6)] {
                let attendu = 0.8f32.powf(2.2) * l * forme(x / h, y / h);
                let mut un = plan(MAT, 0.8);
                un.set_render_style(style);
                let mut quatre = un.clone();
                un.add_light(plafonnier([0.0, 0.0, h], x, y, l));
                for (i, j) in [(-0.5, -0.5), (0.5, -0.5), (-0.5, 0.5), (0.5, 0.5)] {
                    quatre.add_light(plafonnier([i * x, j * y, h], x * 0.5, y * 0.5, l));
                }
                for (nom, v) in [("une", un), ("quatre", quatre)] {
                    let vu = radiance(&v.render_with_samples(200, 200, None, 256).unwrap(), 100, 100);
                    eprintln!("{style:?} {nom:6} {x} x {y} a {h} : {vu:.4} pour {attendu:.4}");
                    assert!((vu / attendu - 1.0).abs() < 0.03, "{style:?}, {nom}, {x} x {y} a {h} : {vu} pour {attendu}");
                }
            }
            for rugosite in [0.12, 0.3, 0.5] {
                let mut v = plan(Material { roughness: rugosite, metallic: 1.0, ..Default::default() }, 1.0);
                v.set_render_style(style);
                v.add_light(plafonnier([0.0, 0.0, 1.0], 200.0, 200.0, 0.4));
                let vu = radiance(&v.render_with_samples(200, 200, None, 256).unwrap(), 100, 100);
                eprintln!("{style:?} metal {rugosite} : {vu:.4} pour 0.4");
                // Un peu moins que tout : les microfacettes se cachent entre elles.
                assert!(vu < 0.41 && vu > 0.4 * (0.98 - 0.12 * rugosite), "{style:?}, metal de rugosite {rugosite} : {vu}");
            }
        }
    }

    /// Une boite fermee, vue de l'interieur, sans soleil ni ciel : noire sans
    /// lumiere ; un bandeau au plafond l'eclaire, et l'ombre d'une plaque a
    /// un bord d'autant plus doux que la plaque est loin du fond. L'exposition
    /// dose l'ensemble. Les deux traces donnent la meme image.
    #[test]
    fn lumiere_dans_une_boite_fermee() {
        if sans_carte() {
            return;
        }
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        std::fs::create_dir_all(&dossier).unwrap();
        let boite = |hauteur: f32| {
            let mut v = View3d::new();
            poser_cube(&mut v, [0.0, 0.0, 2.0], [3.0, 3.0, 2.0], [0.8, 0.8, 0.8, 1.0], MAT);
            poser_cube(&mut v, [-1.0, 0.0, hauteur], [1.0, 1.2, 0.02], ROUGE, MAT);
            dans_le_noir(&mut v);
            v.set_camera(Camera { target: [0.0, 0.0, 0.0], distance: 3.8, yaw: -90.0, pitch: 89.0, fov: 70.0, ortho: false });
            v
        };
        // La largeur du bord de l'ombre, a droite de la plaque (pixels) :
        // de 20 a 80 % entre l'ombre et la lumiere, sur des colonnes moyennees.
        let bord = |i: &Image| {
            let colonne = |x: u32| (0..61).map(|k| i.pixel(x, i.height / 2 - 30 + k)[1] as f32).sum::<f32>() / 61.0;
            let c: Vec<f32> = (i.width / 2 + 1..i.width / 2 + 60).map(colonne).collect();
            let (bas, haut) = (c.iter().copied().fold(f32::MAX, f32::min), c.iter().copied().fold(0.0, f32::max));
            c.iter().filter(|x| **x > bas + 0.2 * (haut - bas) && **x < bas + 0.8 * (haut - bas)).count()
        };
        let mut rendus = vec![];
        for style in TRACES {
            let mut v = boite(0.1);
            v.set_render_style(style);
            let noire = v.render_with_samples(480, 360, None, 16).unwrap();
            assert!(noire.rgba.chunks(4).all(|p| p[..3] == [0, 0, 0]), "{style:?} : sans lumiere, tout est noir");
            let mut bords = vec![];
            for (nom, h) in [("pres", 0.1), ("loin", 0.8)] {
                let mut v = boite(h);
                v.set_render_style(style);
                v.add_light(plafonnier([-1.6, 0.0, 3.99], 0.3, 1.5, 6.0));
                let i = v.render_with_samples(480, 360, None, 512).unwrap();
                i.save_png(dossier.join(format!("lumiere_{nom}_{style:?}.png"))).unwrap();
                assert!(i.pixel(400, 180)[1] > 60, "{style:?} : le fond est eclaire, {:?}", i.pixel(400, 180));
                bords.push(bord(&i));
                if h < 0.5 {
                    v.set_exposure(0.25);
                    let sombre = v.render_with_samples(480, 360, None, 512).unwrap();
                    let k = radiance(&i, 400, 180) / radiance(&sombre, 400, 180);
                    assert!((k - 4.0).abs() < 0.25, "{style:?} : quatre fois moins expose, {k}");
                }
                rendus.push(i);
            }
            eprintln!("{style:?} : bord de l'ombre, plaque pres du fond {} pixels, loin {}", bords[0], bords[1]);
            assert!(bords[1] >= bords[0] * 2 && bords[1] >= 4, "{style:?} : le bord s'adoucit avec la hauteur, {bords:?}");
        }
        for k in 0..2 {
            let d = rendus[k].rgba.iter().zip(&rendus[k + 2].rgba).map(|(a, b)| (*a as f64 - *b as f64).abs()).sum::<f64>() / rendus[k].rgba.len() as f64;
            assert!(d < 0.5, "la meme image avec et sans coeurs RT : ecart moyen {d}");
        }
    }

    /// Un cylindre d'acier sous un bandeau : un reflet clair et allonge, sans
    /// points isoles ; le bandeau lui-meme se voit, blanc.
    #[test]
    fn reflet_d_un_bandeau_sur_l_acier() {
        if sans_carte() {
            return;
        }
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        std::fs::create_dir_all(&dossier).unwrap();
        for style in TRACES {
            let mut v = View3d::new();
            poser_cube(&mut v, [0.0, 0.0, 2.0], [3.0, 3.0, 2.0], [0.8, 0.8, 0.8, 1.0], MAT);
            // Couche sur X : le cote du cylindre vers le bandeau.
            let c = v.add_mesh(cylindre_lisse(96));
            v.set_instance(c, Instance { color: [0.75, 0.76, 0.78, 1.0], transform: (Mat4::from_translation(Vec3::new(0.0, 0.0, 1.0)) * Mat4::from_rotation_y(std::f32::consts::FRAC_PI_2) * Mat4::from_scale(Vec3::new(0.5, 0.5, 1.5))).to_cols_array_2d(), ..Default::default() });
            v.set_instance_material(c, Material { roughness: 0.2, metallic: 1.0, ..Default::default() });
            dans_le_noir(&mut v);
            v.set_render_style(style);
            v.add_light(plafonnier([0.0, 0.0, 3.9], 1.5, 0.04, 40.0));
            v.set_camera(Camera { target: [0.0, 0.0, 1.9], distance: 2.9, yaw: -90.0, pitch: 0.0, fov: 75.0, ortho: false });
            let i = v.render_with_samples(480, 360, None, 384).unwrap();
            i.save_png(dossier.join(format!("lumiere_acier_{style:?}.png"))).unwrap();
            // Le bandeau (vu de biais, fin) et la ligne la plus claire du cylindre.
            let clair = |lignes: std::ops::Range<u32>| lignes.map(|y| (0..61).map(|k| i.pixel(210 + k, y)[1] as f32).sum::<f32>() / 61.0).fold(0.0, f32::max);
            let bandeau_y = pixel_de(&v, 480.0, 360.0, Vec3::new(0.0, 0.0, 3.9)).1;
            let blanc = clair(bandeau_y.saturating_sub(4)..bandeau_y + 5);
            assert!(blanc > 240.0, "{style:?} : le bandeau se voit, {blanc}");
            let (haut, bas) = (pixel_de(&v, 480.0, 360.0, Vec3::new(0.0, -0.3, 1.45)).1, pixel_de(&v, 480.0, 360.0, Vec3::new(0.0, -0.45, 0.8)).1);
            let (reflet, corps) = (clair(haut.saturating_sub(12)..haut + 12), clair(bas..bas + 1));
            eprintln!("{style:?} : bandeau {blanc:.0}, reflet {reflet:.0}, corps {corps:.0}");
            assert!(reflet > corps + 40.0, "{style:?} : un reflet clair, {reflet} contre {corps}");
            let y = |x: u32, z: u32| i.pixel(x, z)[..3].iter().map(|c| *c as i32).sum::<i32>() / 3;
            let isoles = (1..359).flat_map(|z| (1..479).map(move |x| (x, z))).filter(|&(x, z)| y(x, z) > (0..9).filter(|k| *k != 4).map(|k| y(x + k % 3 - 1, z + k / 3 - 1)).max().unwrap() + 40).count();
            assert_eq!(isoles, 0, "{style:?} : des points isoles");
        }
    }

    /// Ou tombe le point `p` dans une image de `l` x `h`.
    fn pixel_de(v: &View3d, l: f32, h: f32, p: Vec3) -> (u32, u32) {
        let (centre, rayon) = v.sphere();
        let c = v.camera.projection(l / h, centre, rayon) * v.camera.vue() * p.extend(1.0);
        (((c.x / c.w + 1.0) * 0.5 * l) as u32, ((1.0 - c.y / c.w) * 0.5 * h) as u32)
    }

    /// Le cote d'un cylindre de rayon 1, de z = -1 a 1, et ses bouts ;
    /// normales lisses sur le cote.
    fn cylindre_lisse(n: u32) -> MeshData {
        let (mut positions, mut normals, mut indices) = (vec![], vec![], vec![]);
        for k in 0..=n {
            let (s, c) = (k as f32 / n as f32 * std::f32::consts::TAU).sin_cos();
            for (z, normale) in [(-1.0, [c, s, 0.0]), (1.0, [c, s, 0.0]), (-1.0, [0.0, 0.0, -1.0]), (1.0, [0.0, 0.0, 1.0])] {
                positions.push([c, s, z]);
                normals.push(normale);
            }
        }
        for k in 0..n {
            let (a, b) = (4 * k, 4 * (k + 1));
            indices.extend([a, b, a + 1, a + 1, b, b + 1]);
            if k > 0 {
                indices.extend([2, b + 2, a + 2, 3, a + 3, b + 3]);
            }
        }
        MeshData { positions, indices, normals: Some(normals), colors: None }
    }

    /// `set_lens` : des trois plaques, celle a la distance de mise au point
    /// est nette, les autres floues, en perspective et en orthographique ;
    /// une lentille minuscule ne change presque rien ; une lentille au rayon
    /// nul est refusee.
    #[test]
    fn profondeur_de_champ() {
        if sans_carte() {
            return;
        }
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        std::fs::create_dir_all(&dossier).unwrap();
        for style in TRACES {
            for ortho in [false, true] {
                let mut v = View3d::new();
                // A 6, 10 et 16 de l'oeil (en y = -10), cote a cote a l'image.
                let distances = [6.0f32, 10.0, 16.0];
                for (k, d) in distances.iter().enumerate() {
                    let e = if ortho { 1.0 } else { d / 10.0 };
                    poser_cube(&mut v, [(k as f32 - 1.0) * 2.2 * e, d - 10.0 + 0.01, 0.0], [0.7 * e, 0.01, 0.7 * e], [0.9, 0.9, 0.9, 1.0], MAT);
                }
                v.set_background([0.0, 0.0, 0.0, 1.0]);
                v.set_ground_shadows(false);
                v.set_raytrace_denoise(false);
                v.set_sun_direction(Some([0.0, -1.0, 0.3]));
                v.set_render_style(style);
                v.set_camera(Camera { target: [0.0; 3], distance: 10.0, yaw: -90.0, pitch: 0.0, fov: 30.0, ortho });
                // Les pixels ni noirs ni pleins le long du bord gauche de chaque plaque.
                let flous = |v: &View3d| {
                    let i = v.render_with_samples(720, 480, None, 256).unwrap();
                    [0.0f32, 1.0, 2.0].map(|k| {
                        let x = pixel_de(v, 720.0, 480.0, Vec3::new((k - 1.0) * 2.2 - 0.7, 0.0, 0.0)).0;
                        let plein = i.pixel(x + 47, 240)[1] as f32;
                        (x - 40..x + 40).filter(|&x| (0.1 * plein..0.9 * plein).contains(&(i.pixel(x, 240)[1] as f32))).count()
                    })
                };
                let net = flous(&v);
                assert!(net.iter().all(|n| *n <= 2), "{style:?} : sans lentille, tout est net : {net:?}");
                for (k, d) in distances.iter().enumerate() {
                    v.set_lens(Some(Lens { radius: 0.25, focus_distance: *d }));
                    let f = flous(&v);
                    eprintln!("{style:?}, ortho {ortho}, net a {d} : {f:?}");
                    assert!((0..3).all(|j| if j == k { f[j] <= 2 } else { f[j] >= 5 }), "{style:?}, ortho {ortho}, net a {d} : {f:?}");
                }
                v.set_lens(Some(Lens { radius: 0.25, focus_distance: 10.0 }));
                v.render_with_samples(720, 480, None, 256).unwrap().save_png(dossier.join(format!("lentille_{style:?}_{ortho}.png"))).unwrap();
            }
        }
        let mut v = View3d::new();
        v.set_lens(Some(Lens { radius: 0.0, focus_distance: 1.0 }));
        assert_eq!(v.lens(), None);
        v.set_lens(Some(Lens { radius: 1.0, focus_distance: f32::NAN }));
        assert_eq!(v.lens(), None);
    }

    /// Une lumiere au travers d'une vitre : attenuee, comptee une seule fois.
    /// Et seule au-dessus du sol : il garde la couleur du fond la ou rien ne
    /// la cache, et porte l'ombre d'un cube.
    #[test]
    fn lumiere_au_travers_du_verre_et_sur_le_sol() {
        if sans_carte() {
            return;
        }
        for style in TRACES {
            let mut v = View3d::new();
            poser_cube(&mut v, [0.0, 0.0, -0.1], [4.0, 4.0, 0.1], [0.8, 0.8, 0.8, 1.0], MAT);
            dans_le_noir(&mut v);
            v.set_render_style(style);
            v.set_view(StdView::Top);
            v.add_light(plafonnier([0.0, 0.0, 1.0], 0.5, 0.5, 2.0));
            // A cote : au centre, on verrait le reflet de la lumiere dans la vitre.
            let (x, y) = pixel_de(&v, 200.0, 200.0, Vec3::new(1.6, 0.0, 0.0));
            let sans = radiance(&v.render_with_samples(200, 200, None, 512).unwrap(), x, y);
            poser_cube(&mut v, [0.0, 0.0, 0.5], [3.9, 3.9, 0.02], [1.0; 4], VITRE);
            let avec = radiance(&v.render_with_samples(200, 200, None, 512).unwrap(), x, y);
            eprintln!("{style:?} : au travers de la vitre (aller et retour) {:.3}", avec / sans);
            // Quatre faces a 4 % ou un peu plus, moins ce qui revient par reflets.
            assert!((0.75..0.95).contains(&(avec / sans)), "{style:?} : {avec} contre {sans}");

            let mut v = View3d::new();
            poser_cube(&mut v, [0.0, 0.0, 0.5], [0.5; 3], ROUGE, MAT);
            v.set_background_preset(BackgroundPreset::LightGrey);
            v.set_sun_intensity(0.0);
            v.set_sky_intensity(0.0);
            v.set_raytrace_denoise(false);
            v.set_render_style(style);
            v.add_light(plafonnier([-2.0, 0.0, 3.0], 0.3, 0.3, 10.0));
            v.set_camera(Camera { target: [0.0; 3], distance: 10.0, yaw: -90.0, pitch: 89.0, fov: 35.0, ortho: false });
            let i = v.render_with_samples(480, 360, None, 256).unwrap();
            let (libre, ombre) = (pixel_de(&v, 480.0, 360.0, Vec3::new(0.0, 2.0, 0.0)), pixel_de(&v, 480.0, 360.0, Vec3::new(0.7, 0.0, 0.0)));
            let (libre, ombre) = (i.pixel(libre.0, libre.1), i.pixel(ombre.0, ombre.1));
            assert!((libre[0] as i32 - 204).abs() <= 3 && (libre[2] as i32 - 212).abs() <= 3, "{style:?} : le sol eclaire a la couleur du fond, {libre:?}");
            assert!(ombre[0] < 130, "{style:?} : l'ombre du cube, {ombre:?}");
        }
    }

    /// Mesure (a la main, en release) : le temps d'une image de 64
    /// echantillons (1280 x 720, 250 000 triangles dans une boite fermee)
    /// selon le nombre de lumieres. Au mieux de cinq, a tour de role (une
    /// autre charge de la carte touche tous les cas pareil).
    /// `cargo test --release --features "view3d testing" --lib mesure_des_lumieres -- --ignored --nocapture`
    #[test]
    #[ignore]
    fn mesure_des_lumieres() {
        let mut v = View3d::new();
        v.add_mesh(sphere_250k());
        let (a, b) = v.bounds().unwrap();
        let r = (b[0] - a[0]) * 0.5;
        poser_cube(&mut v, [0.0, 0.0, 0.0], [4.0 * r, 4.0 * r, 2.0 * r], [0.8, 0.8, 0.8, 1.0], MAT);
        v.set_ground_shadows(false);
        v.set_camera(Camera { target: [0.0; 3], distance: 3.5 * r, yaw: -80.0, pitch: 10.0, fov: 50.0, ortho: false });
        for style in TRACES {
            v.set_render_style(style);
            let nombres = [0usize, 1, 4, 8, 32];
            let vues: Vec<View3d> = nombres
                .iter()
                .map(|&n| {
                    let mut v = v.clone();
                    v.set_sun_intensity(if n == 0 { 1.0 } else { 0.0 });
                    for k in 0..n {
                        v.add_light(plafonnier([(k as f32 + 0.5) / n as f32 * 6.0 * r - 3.0 * r, 0.0, 1.98 * r], 0.05 * r, 2.0 * r, 10.0));
                    }
                    v
                })
                .collect();
            let mut temps = [f64::MAX; 5];
            for _ in 0..5 {
                for (v, t) in vues.iter().zip(&mut temps) {
                    let debut = std::time::Instant::now();
                    v.render_with_samples(1280, 720, None, 64).unwrap();
                    *t = t.min(debut.elapsed().as_secs_f64() * 1000.0);
                }
            }
            for (n, t) in nombres.iter().zip(temps) {
                eprintln!("{style:?}, {n:2} lumieres{} : {t:.0} ms", if *n == 0 { " (soleil)" } else { "" });
            }
        }
    }

    /// Mesure (a lancer a la main, en release) : le temps jusqu'a une image
    /// propre en `RayTraced`, a l'ecran, sur une sphere de 250 000 triangles
    /// en 1600 x 1000. A 60 images par seconde, une image coute au moins
    /// 16,7 ms : le temps estime est la somme des max(16,7, duree).
    /// `cargo test --release --features "view3d testing" --lib mesure_du_rendu -- --ignored --nocapture`
    #[test]
    #[ignore]
    fn mesure_du_rendu() {
        let mut v = View3d::new();
        let s = v.add_mesh(sphere_250k());
        v.set_instance(s, Instance { color: [0.8, 0.8, 0.8, 1.0], ..Default::default() });
        v.set_view(StdView::Iso);
        v.set_render_style(RenderStyle::RayTraced);
        v.set_raytrace_samples(256);
        mesurer_jusqu_a_propre(&v);
    }

    /// Mesure (a la main, en release) : une rotation de la camera en
    /// `RayTraced` (1,5 degre par image, 120 images, puis 60 a l'arret), sur
    /// la sphere de 250 000 triangles et un bloc brillant, en 1600 x 1000 :
    /// ms par image, echantillons par image, et l'ecart quadratique a une
    /// image de 2048 echantillons de quelques images (geste_*.png dans
    /// target/view3d-tests).
    /// `cargo test --release --features "view3d testing" --lib mesure_d_un_geste -- --ignored --nocapture`
    #[test]
    #[ignore]
    fn mesure_d_un_geste() {
        let mut v = View3d::new();
        let s = v.add_mesh(sphere_250k());
        v.set_instance(s, Instance { color: [0.8, 0.8, 0.8, 1.0], ..Default::default() });
        let bloc = v.add_mesh(cube());
        v.set_instance(bloc, Instance { color: [0.9, 0.35, 0.2, 1.0], transform: Mat4::from_translation(Vec3::new(3.5, 0.0, 1.0)).to_cols_array_2d(), ..Default::default() });
        v.set_instance_material(bloc, Material { roughness: 0.15, specular: 0.8, metallic: 0.0, transmission: 0.0, ior: 1.5, tint: 1.0 });
        v.set_background_preset(BackgroundPreset::LightGrey);
        v.set_view(StdView::Iso);
        v.set_render_style(RenderStyle::RayTraced);
        v.set_raytrace_samples(256);
        let (l, h) = (1600, 1000);
        let depart = v.camera;
        let (tour, arret) = (120usize, 60usize);
        let cameras: Vec<Camera> = (0..tour + arret)
            .map(|i| {
                let mut c = depart;
                c.yaw += 1.5 * i.min(tour - 1) as f32;
                c
            })
            .collect();
        let lues = [30usize, 60, 61, 90, tour - 1, tour + 2, tour + 10];
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        // Les references : 2048 echantillons bruts.
        let mut references = std::collections::HashMap::new();
        for &i in &lues {
            let mut r = v.clone();
            r.camera = cameras[i];
            r.set_raytrace_denoise(false);
            references.entry(cameras[i].yaw.to_bits()).or_insert_with(|| r.render_with_samples(l, h, None, 2048).unwrap());
        }
        let rmse = |a: &Image, b: &Image| (a.rgba.iter().zip(&b.rgba).map(|(x, y)| (*x as f64 - *y as f64).powi(2)).sum::<f64>() / a.rgba.len() as f64).sqrt();
        for gestes in [false, true] {
            v.set_raytrace_during_gestures(gestes);
            let images = super::super::gpu::mesurer_un_geste(&v, l, h, &cameras, &|i| lues.contains(&i)).unwrap();
            let pendant: Vec<f64> = images[2..tour].iter().map(|i| i.1).collect();
            let mut tri = pendant.clone();
            tri.sort_by(|a, b| a.total_cmp(b));
            let moyenne = pendant.iter().sum::<f64>() / pendant.len() as f64;
            let spp = images[2..tour].iter().map(|i| i.0 as f64).sum::<f64>() / (tour - 2) as f64;
            eprintln!(
                "pendant les gestes {gestes} : {moyenne:.1} ms par image en moyenne (mediane {:.1}, 95 % {:.1}, pire {:.1}), {spp:.1} echantillons par image",
                tri[tri.len() / 2],
                tri[tri.len() * 95 / 100],
                tri[tri.len() - 1]
            );
            if !gestes {
                continue;
            }
            for (i, (n, ms, image)) in images.iter().enumerate() {
                if let Some(image) = image {
                    let e = rmse(image, &references[&cameras[i].yaw.to_bits()]);
                    eprintln!("  image {i:3} ({}) : {n:3} echantillons, {ms:5.1} ms, ecart {e:5.2}", if i < tour { "geste" } else { "arret" });
                    image.save_png(dossier.join(format!("geste_{i}.png"))).unwrap();
                }
            }
            // Le scintillement : ce qui change d une image a la suivante, moins
            // ce qui change entre les references.
            let (a, b) = (images[60].2.as_ref().unwrap(), images[61].2.as_ref().unwrap());
            let (ra, rb) = (&references[&cameras[60].yaw.to_bits()], &references[&cameras[61].yaw.to_bits()]);
            let s = (0..a.rgba.len()).map(|k| ((b.rgba[k] as f64 - a.rgba[k] as f64) - (rb.rgba[k] as f64 - ra.rgba[k] as f64)).powi(2)).sum::<f64>() / a.rgba.len() as f64;
            eprintln!("  scintillement (images 60 a 61) : {:.2}", s.sqrt());
        }
    }

    /// `set_raytrace_during_gestures` : sans, l'image d'un geste est en
    /// `Shaded` (rien d'accumule) ; avec, elle est tracee (et differente).
    #[test]
    fn rendu_pendant_les_gestes() {
        let mut v = View3d::new();
        let bloc = v.add_mesh(cube());
        v.set_instance(bloc, Instance { color: [0.9, 0.35, 0.2, 1.0], ..Default::default() });
        v.set_view(StdView::Iso);
        v.set_render_style(RenderStyle::RayTraced);
        assert!(!v.raytrace_during_gestures(), "non par defaut");
        let mut cameras = vec![v.camera; 3];
        cameras[1].yaw += 10.0;
        cameras[2].yaw += 20.0;
        let mut images = vec![];
        for gestes in [false, true] {
            v.set_raytrace_during_gestures(gestes);
            match super::super::gpu::mesurer_un_geste(&v, 200, 150, &cameras, &|i| i == 2) {
                Ok(i) => images.push(i),
                Err(e) if e.contains("adaptateur") => {
                    eprintln!("pas de GPU, test du rendu saute");
                    return;
                }
                Err(e) => panic!("{e}"),
            }
        }
        assert_eq!(images[0][2].0, 0, "sans : Shaded pendant le geste");
        assert!(images[1][2].0 > 0, "avec : des echantillons pendant le geste");
        assert_ne!(images[0][2].2.as_ref().unwrap().rgba, images[1][2].2.as_ref().unwrap().rgba);

        // Option mise avant le premier affichage, rien a tracer (scene vide,
        // puis un seul fantome), puis une piece : pas d'erreur de la carte.
        let mut v = View3d::new();
        v.set_render_style(RenderStyle::RayTraced);
        v.set_raytrace_during_gestures(true);
        super::super::gpu::mesurer_un_geste(&v, 200, 150, &cameras, &|_| false).unwrap();
        let f = v.add_mesh(cube());
        v.set_instance(f, Instance { style: Style::Ghost(0.3), ..Default::default() });
        super::super::gpu::mesurer_un_geste(&v, 200, 150, &cameras, &|_| false).unwrap();
        v.set_instance(f, Instance::default());
        let i = super::super::gpu::mesurer_un_geste(&v, 200, 150, &cameras, &|_| false).unwrap();
        assert!(i[2].0 > 0);
    }

    /// `set_caption` : un texte en haut a gauche de `render` (et de la case
    /// Iso de `render_sheet`), lisible sur fond sombre et clair ; le reste de
    /// l'image ne change pas.
    #[test]
    fn legende_en_haut_a_gauche() {
        let mut v = View3d::new();
        let bloc = v.add_mesh(cube());
        v.set_instance(bloc, Instance { color: [0.9, 0.35, 0.2, 1.0], ..Default::default() });
        v.set_view(StdView::Iso);
        assert_eq!(v.caption(), None);
        let Ok(sans) = v.render(480, 360, None) else {
            eprintln!("pas de GPU, test du rendu saute");
            return;
        };
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        v.set_caption(Some("modele › chassis › garde_boue\nétape 3".to_string()));
        assert_eq!(v.caption(), Some("modele › chassis › garde_boue\nétape 3"));
        for preset in [BackgroundPreset::Charcoal, BackgroundPreset::White] {
            v.set_background_preset(preset);
            v.set_caption(None);
            let sans = v.render(480, 360, None).unwrap();
            v.set_caption(Some("modele › chassis › garde_boue\nétape 3".to_string()));
            let avec = v.render(480, 360, None).unwrap();
            avec.save_png(dossier.join(format!("legende_{preset:?}.png"))).unwrap();
            let (_, encre) = super::super::couleurs_legende(v.fond_clair());
            // L'encre la ou est le texte (deux lignes : plus de 25 px de haut).
            let proche = |p: [u8; 4]| (0..3).all(|i| (p[i] as i32 - encre[i] as i32).abs() < 40);
            let (mut n, mut bas) = (0, 0);
            for y in 0..60 {
                for x in 0..300 {
                    if proche(avec.pixel(x, y)) && !proche(sans.pixel(x, y)) {
                        n += 1;
                        bas = bas.max(y);
                    }
                }
            }
            assert!(n > 200 && bas > 30, "{preset:?} : {n} pixels d'encre, jusqu'a y = {bas}");
            // Ailleurs, rien ne change.
            let ailleurs = (0..avec.height).flat_map(|y| (0..avec.width).map(move |x| (x, y))).filter(|&(x, y)| (x > 320 || y > 70) && avec.pixel(x, y) != sans.pixel(x, y)).count();
            assert_eq!(ailleurs, 0, "{preset:?}");
        }
        assert_ne!(v.render(480, 360, None).unwrap().rgba, sans.rgba);
        v.render_sheet(512).unwrap().save_png(dossier.join("legende_planche.png")).unwrap();
        v.set_caption(Some(String::new()));
        assert_eq!(v.caption(), None, "un texte vide : pas de legende");
    }


    /// `render_sheet` : dans chacune des quatre cases, les traits par-dessus
    /// (pleins et pointilles, epais) et les etiquettes, projetes avec la
    /// camera de la case.
    #[test]
    fn planche_avec_traits_et_etiquettes() {
        let mut v = View3d::new();
        let bloc = v.add_mesh(cube());
        v.set_instance(bloc, Instance { color: [0.55, 0.6, 0.7, 1.0], ..Default::default() });
        let Ok(sans) = v.render_sheet(512) else {
            eprintln!("pas de GPU, test du rendu saute");
            return;
        };
        let jaune = [1.0, 0.85, 0.0, 1.0];
        v.set_overlay_lines(vec![
            OverlayLine { a: [-1.0, -1.0, 1.0], b: [1.0, 1.0, 1.0], color: jaune, width: 3.0, ..Default::default() },
            OverlayLine { a: [-1.0, 1.0, -1.0], b: [1.0, -1.0, 1.0], color: jaune, width: 2.0, style: OverlayStyle::Dashed },
        ]);
        let ancre = [0.6, -0.6, 1.0];
        v.set_overlay_labels(vec![OverlayLabel { position: ancre, text: "d1 = 15.2 mm".to_string(), ..Default::default() }]);
        let avec = v.render_sheet(512).unwrap();
        avec.save_png(std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests/planche_cotes.png")).unwrap();
        let t = 256u32;
        for case in 0..4u32 {
            let (x0, y0) = ((case % 2) * t, (case / 2) * t);
            let pixels = (y0..y0 + t).flat_map(|y| (x0..x0 + t).map(move |x| (x, y)));
            let jaunes = pixels.clone().filter(|&(x, y)| {
                let p = avec.pixel(x, y);
                p[0] > 200 && p[1] > 170 && p[2] < 80
            });
            let jaunes = jaunes.count();
            // L'etiquette : un fond sombre la ou il n'y en avait pas, et du texte clair dessus.
            let fond = pixels.clone().filter(|&(x, y)| {
                let (a, s) = (avec.pixel(x, y), sans.pixel(x, y));
                let g = |p: [u8; 4]| (p[0] as u32 + p[1] as u32 + p[2] as u32) / 3;
                g(a) + 30 < g(s)
            });
            let fond = fond.count();
            assert!(jaunes > 40 && fond > 300, "case {case} : {jaunes} pixels jaunes, {fond} pixels du fond de l'etiquette");
        }
    }

    /// `set_ground_height` : en `Shadowed` et `RayTraced`, le sol au bas de
    /// la scene. Un cube centre sur l'origine, coupe a mi-hauteur par le sol
    /// a z = 0, s'y pose entier quand le sol est a z = -1 ; son ombre y est.
    #[test]
    fn hauteur_du_sol() {
        let mut v = View3d::new();
        let bloc = v.add_mesh(cube());
        v.set_instance(bloc, Instance { color: [0.85, 0.15, 0.1, 1.0], ..Default::default() });
        v.show_axes(false);
        v.show_grid(None);
        v.set_background_preset(BackgroundPreset::LightGrey);
        v.set_view(StdView::Iso);
        assert_eq!(v.ground_height(), 0.0);
        if v.render(64, 48, None).is_err() {
            eprintln!("pas de GPU, test du rendu saute");
            return;
        }
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        let (l, h) = (320u32, 240u32);
        let rouges = |i: &Image| (0..h).flat_map(|y| (0..l).map(move |x| (x, y))).filter(|&(x, y)| {
            let p = i.pixel(x, y);
            p[0] as i32 > p[1] as i32 + 60 && p[0] as i32 > p[2] as i32 + 60
        }).count();
        for style in [RenderStyle::Shadowed, RenderStyle::RayTraced] {
            v.set_render_style(style);
            v.set_ground_height(0.0);
            let coupe = v.render_with_samples(l, h, None, 16).unwrap();
            v.set_ground_height(-1.0);
            assert_eq!(v.ground_height(), -1.0);
            let pose = v.render_with_samples(l, h, None, 16).unwrap();
            pose.save_png(dossier.join(format!("sol_{style:?}.png"))).unwrap();
            let (a, b) = (rouges(&coupe), rouges(&pose));
            if style == RenderStyle::RayTraced {
                // Le sol a z = 0 cachait la moitie basse.
                assert!(b as f32 > a as f32 * 1.25, "{style:?} : le cube entier ({b} pixels rouges) contre coupe ({a})");
            } else {
                // Le sol n'y cache rien, mais l'ombre partait de mi-hauteur : elle descend.
                assert_eq!(a, b, "{style:?} : le cube entier dans les deux cas");
                let bouge = (0..h).flat_map(|y| (0..l).map(move |x| (x, y))).filter(|&(x, y)| coupe.pixel(x, y) != pose.pixel(x, y)).count();
                assert!(bouge > 500, "{style:?} : l'ombre descend au bas du cube ({bouge} pixels changent)");
            }
            // L'ombre sur le sol abaisse : des pixels plus sombres que sans sol.
            v.set_ground_shadows(false);
            let sans = v.render_with_samples(l, h, None, 16).unwrap();
            v.set_ground_shadows(true);
            let ombre = (0..h).flat_map(|y| (0..l).map(move |x| (x, y))).filter(|&(x, y)| {
                let (p, q) = (pose.pixel(x, y), sans.pixel(x, y));
                (q[0] as i32 + q[1] as i32 + q[2] as i32) - (p[0] as i32 + p[1] as i32 + p[2] as i32) > 45
            }).count();
            assert!(ombre > 500, "{style:?} : l'ombre sur le sol abaisse : {ombre} pixels");
        }
        v.set_ground_height(f32::NAN);
        assert_eq!(v.ground_height(), 0.0);
    }

    /// `set_ground_opacity` : 1 ne change rien, 0 est l'image sans sol (et
    /// sans grille), entre les deux le melange, en `Shadowed` et `RayTraced`
    /// (le sol a z = 0 y cache le bas du cube : il reapparait en fondu). La
    /// grille s'efface avec le sol, dans tous les rendus.
    #[test]
    fn opacite_du_sol() {
        let mut v = View3d::new();
        assert_eq!(v.ground_opacity(), 1.0);
        v.set_ground_opacity(2.0);
        assert_eq!(v.ground_opacity(), 1.0);
        v.set_ground_opacity(-1.0);
        assert_eq!(v.ground_opacity(), 0.0);
        v.set_ground_opacity(f32::NAN);
        assert_eq!(v.ground_opacity(), 1.0);
        let bloc = v.add_mesh(cube());
        v.set_instance(bloc, Instance { color: [0.85, 0.15, 0.1, 1.0], ..Default::default() });
        v.show_axes(false);
        v.show_grid(None);
        v.set_background_preset(BackgroundPreset::LightGrey);
        v.set_view(StdView::Iso);
        if v.render(64, 48, None).is_err() {
            eprintln!("pas de GPU, test du rendu saute");
            return;
        }
        let (l, h) = (320u32, 240u32);
        // En lumiere lineaire (sur 3000 par canal) : le melange s'y fait.
        let lin = |c: u8| ((c as f32 / 255.0).powf(2.2) * 3000.0) as i32;
        let pixels = |i: &Image| (0..h).flat_map(|y| (0..l).map(move |x| (x, y))).map(|(x, y)| { let p = i.pixel(x, y); lin(p[0]) + lin(p[1]) + lin(p[2]) }).collect::<Vec<i32>>();
        // La part du chemin de « sans sol » a « avec » : l'ecart signe,
        // projete sur celui du sol plein (le bruit du trace s'y annule).
        let part = |sans: &[i32], plein: &[i32], milieu: &[i32]| {
            let (mut num, mut den) = (0i64, 0i64);
            for k in 0..sans.len() {
                let e = (plein[k] - sans[k]) as i64;
                num += (milieu[k] - sans[k]) as i64 * e.signum();
                den += e.abs();
            }
            num as f64 / den.max(1) as f64
        };
        for (style, n) in [(RenderStyle::Shadowed, 16), (RenderStyle::RayTraced, 128)] {
            v.set_render_style(style);
            v.set_ground_opacity(1.0);
            let plein = v.render_with_samples(l, h, None, n).unwrap();
            v.set_ground_shadows(false);
            let sans = v.render_with_samples(l, h, None, n).unwrap();
            v.set_ground_shadows(true);
            v.set_ground_opacity(0.0);
            let zero = v.render_with_samples(l, h, None, n).unwrap();
            assert!(zero.rgba == sans.rgba, "{style:?} : opacite 0 = sans sol");
            v.set_ground_opacity(0.5);
            let demi = v.render_with_samples(l, h, None, n).unwrap();
            v.set_ground_opacity(1.0);
            let encore = v.render_with_samples(l, h, None, n).unwrap();
            assert!(encore.rgba == plein.rgba, "{style:?} : opacite 1 = comme avant");
            let (s, p, d) = (pixels(&sans), pixels(&plein), pixels(&demi));
            let ecart: i64 = s.iter().zip(&p).map(|(a, b)| (a - b).abs() as i64).sum();
            assert!(ecart > 100_000, "{style:?} : le sol se voit ({ecart})");
            let k = part(&s, &p, &d);
            assert!((0.35..=0.65).contains(&k), "{style:?} : opacite 0,5 a mi-chemin : {k:.3}");
        }

        // La grille s'efface avec le sol (ici en Shaded, sans sol).
        v.set_render_style(RenderStyle::Shaded);
        v.set_ground_opacity(1.0);
        let sans_grille = v.render(l, h, None).unwrap();
        v.show_grid(Some(0.25));
        let grille = v.render(l, h, None).unwrap();
        v.set_ground_opacity(0.0);
        let effacee = v.render(l, h, None).unwrap();
        v.set_ground_opacity(0.5);
        let demi = v.render(l, h, None).unwrap();
        assert!(grille.rgba != sans_grille.rgba, "la grille se voit");
        assert!(effacee.rgba == sans_grille.rgba, "opacite 0 : plus de grille");
        let k = part(&pixels(&sans_grille), &pixels(&grille), &pixels(&demi));
        assert!((0.3..=0.7).contains(&k), "grille a mi-chemin : {k:.3}");
    }

    /// `set_banner` dans `render` : centree en haut (4 % du plus petit cote), a la
    /// ligne au-dela de 80 % de la largeur, la taille suit l'image (portrait
    /// 1080 x 1920 compris) ; encre claire sur fond sombre, sombre sur fond
    /// clair ; le reste de l'image ne change pas ; la legende reste a part.
    #[test]
    fn banniere_centree_en_haut() {
        let mut v = View3d::new();
        let bloc = v.add_mesh(cube());
        v.set_instance(bloc, Instance { color: [0.5, 0.55, 0.6, 1.0], ..Default::default() });
        v.set_view(StdView::Iso);
        if v.render(64, 48, None).is_err() {
            eprintln!("pas de GPU, test du rendu saute");
            return;
        }
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        let texte = "Volume des crampons : carcasse grossie de 7,5 mm, limitee a la bande de roulement du pneu avant";
        assert_eq!(v.banner(), None);
        v.set_banner(Some(texte.to_string()));
        assert_eq!(v.banner(), Some(texte));
        assert_eq!(v.caption(), None, "la legende reste a part");
        let gris = |p: [u8; 4]| (p[0] as i32 + p[1] as i32 + p[2] as i32) / 3;
        for (preset, l, h, style) in [
            (BackgroundPreset::Charcoal, 640u32, 360u32, RenderStyle::Shaded),
            (BackgroundPreset::White, 640, 360, RenderStyle::Sketch),
            (BackgroundPreset::LightGrey, 360, 640, RenderStyle::RayTraced),
            (BackgroundPreset::Charcoal, 1080, 1920, RenderStyle::Shadowed),
        ] {
            v.set_background_preset(preset);
            v.set_render_style(style);
            v.set_banner(None);
            let sans = v.render_with_samples(l, h, None, 4).unwrap();
            v.set_banner(Some(texte.to_string()));
            let avec = v.render_with_samples(l, h, None, 4).unwrap();
            avec.save_png(dossier.join(format!("banniere_{l}x{h}_{style:?}.png"))).unwrap();
            // La boite des pixels qui changent.
            let (mut x0, mut x1, mut y0, mut y1) = (u32::MAX, 0, u32::MAX, 0);
            let (mut encre, mut sens) = (0, 0i64);
            for y in 0..h {
                for x in 0..l {
                    let (p, q) = (avec.pixel(x, y), sans.pixel(x, y));
                    if p == q {
                        continue;
                    }
                    (x0, x1, y0, y1) = (x0.min(x), x1.max(x), y0.min(y), y1.max(y));
                    let d = gris(p) - gris(q);
                    if d.abs() > 80 {
                        encre += 1;
                        sens += d.signum() as i64;
                    }
                }
            }
            let p = v.place_banniere(l as f32, h as f32);
            let nom = format!("{l}x{h} {style:?}");
            assert!((y0 as f32 - p.haut).abs() <= 2.0, "{nom} : en haut a {y0}, attendu {}", p.haut);
            let milieu = (x0 + x1) as f32 * 0.5;
            assert!((milieu - l as f32 * 0.5).abs() <= 2.0, "{nom} : centree ({x0} a {x1})");
            assert!((x1 - x0) as f32 <= 0.8 * l as f32 + 2.0 * p.marge_x + 2.0, "{nom} : a la ligne au-dela de 80 % ({x0} a {x1})");
            // Deux lignes au moins : plus haute que deux interlignes.
            assert!((y1 - y0) as f32 > 2.0 * p.ligne, "{nom} : {} pixels de haut pour une ligne de {}", y1 - y0, p.ligne);
            assert!(y1 < h / 3, "{nom} : seulement en haut ({y1})");
            // L'encre : claire sur fond sombre, sombre sur fond clair.
            let clair = v.fond_clair();
            assert!(encre > 200 && (sens < 0) == clair, "{nom} : {encre} pixels d'encre, sens {sens}, fond clair {clair}");
        }
        // Le plus petit cote : 43 px en portrait 1080 x 1920 comme en paysage.
        assert!((super::super::place_banniere(1080.0, 1920.0, None, None).taille - 43.2).abs() < 0.01 && (super::super::place_banniere(1920.0, 1080.0, None, None).taille - 43.2).abs() < 0.01);
        assert_eq!(super::super::place_banniere(1080.0, 1920.0, None, None).haut, super::super::place_banniere(1080.0, 1920.0, None, None).taille);
        assert_eq!(super::super::place_banniere(400.0, 200.0, None, None).taille, 18.0, "18 px au moins");
        v.set_banner(Some("  ".to_string()));
        assert_eq!(v.banner(), None);
    }

    /// Dans le widget : la banniere centree en haut, chaque ligne centree.
    #[cfg(feature = "testing")]
    #[test]
    fn banniere_dans_le_widget() {
        let mut v = View3d::new();
        let rendre = |v: &View3d| {
            let mut calque: iced::Element<'_, ()> = iced::Element::new(super::super::Banniere { vue: v.clone() });
            crate::testing::capture::rendre(&mut calque, 640, 400)
        };
        let sans = rendre(&v);
        v.set_banner(Some("Etape 3\nperçage des fixations du garde-boue arriere".to_string()));
        let image = rendre(&v);
        if let Some(d) = std::env::var_os("RUSTUI_CAPTURE") {
            image.save_png(std::path::Path::new(&d).join("banniere_widget.png")).unwrap();
        }
        let p = super::super::place_banniere(640.0, 400.0, None, None);
        let change = |x: u32, y: u32| image.pixel(x, y) != sans.pixel(x, y);
        let (mut x0, mut x1, mut y0, mut y1) = (u32::MAX, 0, u32::MAX, 0);
        for y in 0..400 {
            for x in 0..640 {
                if change(x, y) {
                    (x0, x1, y0, y1) = (x0.min(x), x1.max(x), y0.min(y), y1.max(y));
                }
            }
        }
        assert!((y0 as f32 - p.haut).abs() <= 1.5, "en haut : {y0}");
        assert!(((x0 + x1) as f32 * 0.5 - 320.0).abs() <= 2.0, "centree : {x0} a {x1}");
        assert!((y1 - y0) as f32 > 2.0 * p.ligne && y1 < 200, "deux lignes : {y0} a {y1}");
        // La premiere ligne, courte, centree elle aussi : son encre claire.
        let haut = (p.haut + p.marge_y) as u32;
        let encre: Vec<u32> = (haut..haut + p.ligne as u32).flat_map(|y| (0..640).map(move |x| (x, y))).filter(|&(x, y)| image.pixel(x, y).unwrap().red() > 150).map(|(x, _)| x).collect();
        let (a, b) = (*encre.iter().min().unwrap(), *encre.iter().max().unwrap());
        assert!(((a + b) as f32 * 0.5 - 320.0).abs() <= 3.0 && b - a < 120, "« Etape 3 » centree : {a} a {b}");
    }

    /// La boite des pixels qui different entre deux images (x0, x1, y0, y1).
    #[cfg(feature = "testing")]
    fn boite_des_changements(a: &tiny_skia::Pixmap, b: &tiny_skia::Pixmap) -> (u32, u32, u32, u32) {
        let (mut x0, mut x1, mut y0, mut y1) = (u32::MAX, 0, u32::MAX, 0);
        for y in 0..a.height() {
            for x in 0..a.width() {
                if a.pixel(x, y) != b.pixel(x, y) {
                    (x0, x1, y0, y1) = (x0.min(x), x1.max(x), y0.min(y), y1.max(y));
                }
            }
        }
        (x0, x1, y0, y1)
    }

    /// `set_banner_top` et `set_banner_max_width` : la banniere plus bas
    /// (le haut de son cadre a la part demandee de la hauteur), coupee plus
    /// etroit, toujours centree, meme police ; dans le widget (portrait
    /// 360 x 640) comme dans `render` (1080 x 1920) ; les valeurs ramenees.
    #[cfg(feature = "testing")]
    #[test]
    fn banniere_placee_plus_bas_et_plus_etroite() {
        let texte = "Volume des crampons : carcasse grossie de 7,5 mm, limitee a la bande de roulement du pneu avant";
        let mut v = View3d::new();
        assert_eq!((v.banner_top(), v.banner_max_width()), (None, None));
        v.set_banner(Some(texte.to_string()));
        let par_defaut = v.place_banniere(360.0, 640.0);
        v.set_banner_top(Some(0.15));
        v.set_banner_max_width(Some(0.6));
        assert_eq!((v.banner_top(), v.banner_max_width()), (Some(0.15), Some(0.6)));
        let p = v.place_banniere(360.0, 640.0);
        assert_eq!((p.taille, p.haut, p.largeur_max), (par_defaut.taille, 0.15 * 640.0, 0.6 * 360.0), "meme police");

        // A l'ecran.
        let rendre = |v: &View3d| {
            let mut calque: iced::Element<'_, ()> = iced::Element::new(super::super::Banniere { vue: v.clone() });
            crate::testing::capture::rendre(&mut calque, 360, 640)
        };
        let mut vide = v.clone();
        vide.set_banner(None);
        let (x0, x1, y0, _) = boite_des_changements(&rendre(&v), &rendre(&vide));
        assert!((y0 as f32 - 96.0).abs() <= 1.5, "a 15 % du haut : {y0}");
        assert!(((x0 + x1) as f32 * 0.5 - 180.0).abs() <= 2.0, "centree : {x0} a {x1}");
        assert!((x1 - x0) as f32 <= 0.6 * 360.0 + 2.0 * p.marge_x + 2.0, "coupee a 60 % : {x0} a {x1}");

        // Dans render, en portrait 1080 x 1920.
        let bloc = v.add_mesh(cube());
        v.set_instance(bloc, Instance { color: [0.5, 0.55, 0.6, 1.0], ..Default::default() });
        v.set_view(StdView::Iso);
        v.set_background_preset(BackgroundPreset::Charcoal);
        let Ok(avec) = v.render(1080, 1920, None) else {
            eprintln!("pas de GPU, rendu saute");
            return;
        };
        let mut sans = v.clone();
        sans.set_banner(None);
        let sans = sans.render(1080, 1920, None).unwrap();
        let mut boite = (u32::MAX, 0, u32::MAX, 0);
        for y in 0..1920 {
            for x in 0..1080 {
                if avec.pixel(x, y) != sans.pixel(x, y) {
                    boite = (boite.0.min(x), boite.1.max(x), boite.2.min(y), boite.3.max(y));
                }
            }
        }
        let (x0, x1, y0, _) = boite;
        let p = v.place_banniere(1080.0, 1920.0);
        assert!((y0 as f32 - 288.0).abs() <= 2.0, "render : a 15 % du haut : {y0}");
        assert!(((x0 + x1) as f32 * 0.5 - 540.0).abs() <= 2.0, "render : centree : {x0} a {x1}");
        assert!((x1 - x0) as f32 <= 0.6 * 1080.0 + 2.0 * p.marge_x + 2.0, "render : coupee a 60 % : {x0} a {x1}");

        // Les valeurs ramenees ; None : comme avant.
        v.set_banner_top(Some(1.5));
        v.set_banner_max_width(Some(0.0));
        assert_eq!((v.banner_top(), v.banner_max_width()), (Some(1.0), Some(0.05)));
        v.set_banner_top(Some(f32::NAN));
        v.set_banner_max_width(Some(f32::INFINITY));
        assert_eq!((v.banner_top(), v.banner_max_width()), (None, None));
        let p = v.place_banniere(360.0, 640.0);
        assert_eq!((p.haut, p.largeur_max), (par_defaut.haut, par_defaut.largeur_max));
    }
    /// `set_overlay_labels` : une cote centree sur la projection de sa
    /// position, texte clair sur fond sombre arrondi, devant le modele, dans
    /// tous les styles de rendu ; rien pour une position derriere la camera ;
    /// le reste de l'image ne change pas.
    #[test]
    fn etiquettes_ancrees_en_3d() {
        let mut v = View3d::new();
        let bloc = v.add_mesh(cube());
        v.set_instance(bloc, Instance { color: [0.9, 0.35, 0.2, 1.0], ..Default::default() });
        v.set_background_preset(BackgroundPreset::White);
        v.set_view(StdView::Iso);
        let Ok(_) = v.render(64, 48, None) else {
            eprintln!("pas de GPU, test du rendu saute");
            return;
        };
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        let (l, h) = (480u32, 360u32);
        // Sur le coin du cube le plus proche (devant la piece), et une derriere l'oeil.
        let derriere = v.camera.oeil() - v.camera.avant() * 5.0;
        let cote = OverlayLabel { position: [0.0, 0.0, 0.0], text: "d1 = 15.2 mm".to_string(), ..Default::default() };
        let cachee = OverlayLabel { position: derriere.into(), text: "derriere".to_string(), ..Default::default() };
        v.set_overlay_labels(vec![cote.clone(), cachee]);
        assert_eq!(v.overlay_labels().len(), 2);
        let places = super::super::places_des_etiquettes(&v, [l as f32, h as f32]);
        assert_eq!(places.len(), 1, "celle de derriere la camera n'est pas posee");
        let [cx, cy] = places[0].1;
        let (bl, bh) = super::super::taille_etiquette(&cote.text, cote.size_px);
        assert!(bl > 60.0 && bl < 140.0 && bh > 15.0 && bh < 26.0, "boite {bl} x {bh}");
        for style in [RenderStyle::Shaded, RenderStyle::Shadowed, RenderStyle::Sketch, RenderStyle::RayTraced] {
            v.set_render_style(style);
            v.set_overlay_labels(vec![]);
            let sans = v.render_with_samples(l, h, None, 8).unwrap();
            v.set_overlay_labels(vec![cote.clone()]);
            let avec = v.render_with_samples(l, h, None, 8).unwrap();
            avec.save_png(dossier.join(format!("etiquette_{style:?}.png"))).unwrap();
            // Dans la boite : du fond sombre et du texte clair.
            let (mut sombre, mut clair) = (0, 0);
            for y in (cy - bh * 0.5 + 1.0) as u32..(cy + bh * 0.5 - 1.0) as u32 {
                for x in (cx - bl * 0.5 + 1.0) as u32..(cx + bl * 0.5 - 1.0) as u32 {
                    let p = avec.pixel(x, y);
                    let g = (p[0] as u32 + p[1] as u32 + p[2] as u32) / 3;
                    if g < 110 {
                        sombre += 1;
                    } else if g > 200 {
                        clair += 1;
                    }
                }
            }
            let aire = (bl - 2.0) * (bh - 2.0);
            assert!(sombre as f32 > 0.5 * aire && clair > 60, "{style:?} : {sombre} pixels sombres, {clair} clairs sur {aire}");
            // Hors de la boite (un pixel de bord pour l'adoucissement), rien ne change.
            let dehors = |x: u32, y: u32| (x as f32 - cx).abs() > bl * 0.5 + 1.0 || (y as f32 - cy).abs() > bh * 0.5 + 1.0;
            let ailleurs = (0..h).flat_map(|y| (0..l).map(move |x| (x, y))).filter(|&(x, y)| dehors(x, y) && avec.pixel(x, y) != sans.pixel(x, y));
            let ailleurs: Vec<_> = ailleurs.filter(|&(x, y)| (0..3).any(|i| (avec.pixel(x, y)[i] as i32 - sans.pixel(x, y)[i] as i32).abs() > 1)).collect();
            assert!(ailleurs.is_empty(), "{style:?} : {} pixels changent hors de l'etiquette", ailleurs.len());
        }
        // Sans fond : le texte seul.
        v.set_render_style(RenderStyle::Shaded);
        v.set_overlay_labels(vec![OverlayLabel { background: None, color: [0.0, 0.0, 1.0, 1.0], ..cote }]);
        let image = v.render(l, h, None).unwrap();
        let bleus = (0..h).flat_map(|y| (0..l).map(move |x| (x, y))).filter(|&(x, y)| {
            let p = image.pixel(x, y);
            p[2] > 180 && p[0] < 90 && p[1] < 90
        });
        assert!(bleus.count() > 40);
    }

    /// La sphere de 250 000 triangles des mesures (rayon 2, posee sur z = 0).
    fn sphere_250k() -> MeshData {
        let (nu, nv) = (500usize, 250usize);
        let mut positions = vec![];
        for j in 0..=nv {
            for i in 0..=nu {
                let (t, p) = (i as f32 / nu as f32 * std::f32::consts::TAU, j as f32 / nv as f32 * std::f32::consts::PI);
                positions.push([p.sin() * t.cos() * 2.0, p.sin() * t.sin() * 2.0, p.cos() * 2.0 + 2.0]);
            }
        }
        let mut indices = vec![];
        let ligne = nu as u32 + 1;
        for j in 0..nv as u32 {
            for i in 0..nu as u32 {
                let (a, b) = (j * ligne + i, (j + 1) * ligne + i);
                indices.extend([a, b, a + 1, a + 1, b, b + 1]);
            }
        }
        let normals = Some(positions.iter().map(|p: &[f32; 3]| Vec3::new(p[0], p[1], p[2] - 2.0).normalize().into()).collect());
        MeshData { positions, indices, normals, colors: None }
    }

    /// Le temps jusqu'a une image propre (`mesure_du_rendu`), deux fois.
    fn mesurer_jusqu_a_propre(v: &View3d) {
        for _ in 0..2 {
            let images = super::super::gpu::mesurer_a_l_ecran(v, 1600, 1000).unwrap();
            // Synchronise a 60 Hz : une image trop longue en coute deux (ou plus).
            let periode = 1000.0 / 60.0;
            let affichee = |ms: f64| (ms / periode).ceil().max(1.0) * periode;
            let total: f64 = images.iter().skip(1).map(|(_, ms)| affichee(*ms)).sum();
            let gpu: f64 = images.iter().skip(1).map(|(_, ms)| ms).sum();
            let n = images.last().map(|i| i.0).unwrap_or(0);
            let pire = images.iter().skip(1).map(|i| i.1).fold(0.0, f64::max);
            let longues = images.iter().skip(1).filter(|i| i.1 > periode).count();
            eprintln!("{n} echantillons en {} images : {total:.0} ms a 60 Hz ({gpu:.0} ms de calcul, pire image {pire:.1} ms, {longues} images de plus de 16,7 ms)", images.len() - 1);
            for k in [8u32, 16, 64] {
                let mut t = 0.0;
                for (c, ms) in images.iter().skip(1) {
                    t += affichee(*ms);
                    if *c >= k {
                        eprintln!("  {k} echantillons apres {t:.0} ms");
                        break;
                    }
                }
            }
        }
    }

    /// L'arbre des rayons de ce maillage, une fois pret.
    fn attendre_l_arbre(v: &View3d, id: MeshId) {
        let g = &v.maillages[&id].geometrie;
        for _ in 0..20_000 {
            if g.arbre.get().is_some() {
                return;
            }
            std::thread::sleep(std::time::Duration::from_millis(1));
        }
        panic!("arbre jamais pret");
    }

    /// Des nombres de -1 a 1, toujours les memes.
    fn hasard() -> impl FnMut() -> f32 {
        let mut x = 0x9e37_79b9u32;
        move || {
            x ^= x << 13;
            x ^= x >> 17;
            x ^= x << 5;
            x as f32 / u32::MAX as f32 * 2.0 - 1.0
        }
    }

    /// Avec l'arbre, exactement le meme resultat (triangle, distance, point,
    /// normale) qu'en testant tous les triangles : surfaces regulieres,
    /// triangles en vrac (dont des eclats, des doublons, des NaN), pieces
    /// deplacees, tournees, mises a l'echelle, posees l'une sur l'autre ;
    /// sans coupe, avec, et `ignore_section`.
    #[test]
    fn l_arbre_des_rayons_rend_le_meme_resultat() {
        let mut h = hasard();
        let mut vrac = MeshData::default();
        for k in 0..3000u32 {
            let p = Vec3::new(h(), h(), h()) * 3.0;
            let cote = if k % 3 == 0 { 2.0 } else { 0.2 };
            let (e, f) = (Vec3::new(h(), h(), h()) * cote, Vec3::new(h(), h(), h()) * if k % 5 == 0 { 0.01 } else { cote });
            vrac.positions.extend([p, p + e, p + f].map(<[f32; 3]>::from));
            vrac.indices.extend([3 * k, 3 * k + 1, 3 * k + 2]);
        }
        vrac.indices.extend_from_within(0..3000); // doublons : le premier gagne
        vrac.positions[300] = [f32::NAN; 3];
        let mut v = View3d::new();
        let pose = |m: Mat4| Instance { transform: m.to_cols_array_2d(), ..Default::default() };
        let tourne = Mat4::from_translation(Vec3::new(1.0, -2.0, 0.5)) * Mat4::from_rotation_y(0.7) * Mat4::from_scale(Vec3::new(1.5, 0.5, 2.0));
        let mut ids = vec![];
        for (m, p) in [(vrac, Mat4::IDENTITY), (tore(60, 30), tourne), (tore(60, 30), tourne), (plaque(40), Mat4::from_scale(Vec3::splat(1.3))), (cube(), Mat4::from_translation(Vec3::new(-3.0, 2.0, 0.0)))] {
            let id = v.add_mesh(m);
            v.set_instance(id, pose(p));
            ids.push(id);
        }
        v.set_instance(ids[3], Instance { ignore_section: true, ..v.instance(ids[3]).unwrap() });
        let mut rayons = vec![];
        for k in 0..3000 {
            let o = Vec3::new(h(), h(), h()) * if k % 4 == 0 { 2.0 } else { 30.0 };
            let d = if k % 7 == 0 { [Vec3::X, Vec3::NEG_Y, Vec3::Z][k % 3] } else { (Vec3::new(h(), h(), h()) * 3.0 - o).normalize() };
            rayons.push((if k % 7 == 0 { Vec3::new(h(), h(), h()) * 3.0 - d * 20.0 } else { o }, d));
        }
        let coupe = Plane { normal: [0.3, 0.2, 1.0], point: [0.0, 0.0, 0.4], cap_color: None };
        let tirer = |v: &View3d| {
            let mut w = v.clone();
            w.set_section(Some(coupe));
            [v, &w].map(|v| rayons.iter().map(|&(o, d)| v.lancer(o, d).map(|h| (h.mesh, h.triangle, h.distance.to_bits(), h.point, h.normal))).collect::<Vec<_>>())
        };
        // Sans arbre : `demande` deja vrai, il ne se construit pas.
        for id in &ids {
            v.maillages[id].geometrie.demande.store(true, Ordering::Relaxed);
        }
        let attendu = tirer(&v);
        assert!(ids.iter().all(|i| v.maillages[i].geometrie.arbre.get().is_none()));
        for id in &ids {
            let g = &v.maillages[id].geometrie;
            g.arbre.set(ArbreRayons::construire(g)).unwrap();
        }
        let vu = tirer(&v);
        for c in 0..2 {
            let touches = attendu[c].iter().flatten().count();
            assert!(touches > 800 && touches < 3000, "des touches et des manques : {touches}");
            for (k, (a, b)) in attendu[c].iter().zip(&vu[c]).enumerate() {
                assert_eq!(a, b, "rayon {k}, coupe {c}");
            }
        }
        assert_ne!(attendu[0], attendu[1], "la coupe compte");
    }

    /// Construit une fois, au premier rayon, hors du fil ; garde quand la piece
    /// bouge, change de couleurs ou que la vue est copiee ; refait quand la
    /// geometrie change. Pas d'arbre pour une petite piece.
    #[test]
    fn l_arbre_des_rayons_suit_la_geometrie() {
        let mut v = View3d::new();
        let id = v.add_mesh(tore(60, 30));
        let petit = v.add_mesh(cube());
        let arbre = |v: &View3d, id: MeshId| v.maillages[&id].geometrie.arbre.get().map(|a| a as *const ArbreRayons);
        assert!(arbre(&v, id).is_none(), "rien avant le premier rayon");
        let copie = v.clone();
        assert!(copie.lancer(Vec3::new(2.0, 0.0, 10.0), Vec3::NEG_Z).is_some(), "touche, arbre pret ou non");
        attendre_l_arbre(&v, id);
        let premier = arbre(&v, id);
        assert_eq!(arbre(&copie, id), premier);
        v.set_instance(id, Instance { transform: Mat4::from_translation(Vec3::X).to_cols_array_2d(), ..Default::default() });
        v.update_mesh_colors(id, vec![[1.0; 4]; 61 * 31]);
        v.lancer(Vec3::new(3.0, 0.0, 10.0), Vec3::NEG_Z);
        assert_eq!(arbre(&v, id), premier, "deplacee ou recoloree : le meme");
        v.update_mesh(id, plaque(40));
        assert!(arbre(&v, id).is_none());
        v.lancer(Vec3::new(1.0, 0.0, 10.0), Vec3::NEG_Z);
        attendre_l_arbre(&v, id);
        assert!(!v.maillages[&petit].geometrie.demande.load(Ordering::Relaxed), "la petite : sans arbre");
        // Vide, ou rien que des NaN : pas de panique, rien de touche.
        for n in [0, 1200] {
            let w = { let mut w = View3d::new(); w.add_mesh(MeshData { positions: vec![[f32::NAN; 3]; 3], indices: [0, 1, 2].repeat(n), ..Default::default() }); w };
            let g = &w.maillages.values().next().unwrap().geometrie;
            assert!(ArbreRayons::construire(g).plus_proche(g, Vec3::Z, Vec3::NEG_Z, f32::INFINITY, |_| true).is_none());
        }
    }

    /// Mesure (a la main, en release) : un rayon et les lettres des axes sur
    /// 7,4 millions de triangles, sans puis avec l'arbre ; sa construction.
    /// `cargo test --release --features "view3d testing" --lib mesure_des_rayons -- --ignored --nocapture`
    #[test]
    #[ignore]
    fn mesure_des_rayons() {
        let mut v = View3d::new();
        let id = v.add_mesh(tore(2720, 1360));
        v.show_axes(true);
        v.set_axes_style(AxesStyle::SketchUp);
        v.set_view(StdView::Iso);
        v.cadrer(1.6);
        v.camera.distance *= 0.2; // de pres : les lettres sont devant la piece
        let g = v.maillages[&id].geometrie.clone();
        let mesurer = |nom: &str, n: u32| {
            let t = std::time::Instant::now();
            for _ in 0..n {
                std::hint::black_box(super::super::places_des_lettres(&v, [1600.0, 1000.0], 14.0, 0.0));
            }
            let lettres = t.elapsed() / n;
            let t = std::time::Instant::now();
            for k in 0..n {
                std::hint::black_box(v.pick(400.0 + (k % 800) as f32, 500.0, 1600.0, 1000.0));
            }
            eprintln!("{nom} : lettres des axes {lettres:.2?} par image, pick {:.2?}", t.elapsed() / n);
        };
        g.demande.store(true, Ordering::Relaxed);
        mesurer("sans arbre", 10);
        let t = std::time::Instant::now();
        let a = ArbreRayons::construire(&g);
        eprintln!("{} triangles, arbre construit en {:.0?}", g.indices.len() / 3, t.elapsed());
        g.arbre.set(a).unwrap();
        mesurer("avec arbre", 1000);
    }

    /// Un tore de `nu` x `nv` x 2 triangles (rayons 2 et 0,6), pose sur le sol.
    fn tore(nu: usize, nv: usize) -> MeshData {
        let mut positions = vec![];
        for j in 0..=nv {
            for i in 0..=nu {
                let (u, w) = (i as f32 / nu as f32 * std::f32::consts::TAU, j as f32 / nv as f32 * std::f32::consts::TAU);
                let r = 2.0 + 0.6 * w.cos();
                positions.push([r * u.cos(), r * u.sin(), 0.6 * w.sin() + 0.6]);
            }
        }
        MeshData { indices: grille(nu, nv), positions, normals: None, colors: None }
    }

    /// Une plaque ondulee de `n` x `n` x 2 triangles (6 x 6).
    fn plaque(n: usize) -> MeshData {
        let mut positions = vec![];
        for j in 0..=n {
            for i in 0..=n {
                let (x, y) = (i as f32 / n as f32 * 6.0 - 3.0, j as f32 / n as f32 * 6.0 - 3.0);
                positions.push([x, y, 0.3 + 0.15 * (3.0 * x).sin() * (2.0 * y).cos()]);
            }
        }
        MeshData { indices: grille(n, n), positions, normals: None, colors: None }
    }

    /// Les triangles d'une grille de (`nu` + 1) x (`nv` + 1) sommets.
    fn grille(nu: usize, nv: usize) -> Vec<u32> {
        let ligne = nu as u32 + 1;
        let mut indices = vec![];
        for j in 0..nv as u32 {
            for i in 0..nu as u32 {
                let (a, b) = (j * ligne + i, (j + 1) * ligne + i);
                indices.extend([a, b, a + 1, a + 1, b, b + 1]);
            }
        }
        indices
    }

    /// Mesure (a la main, en release) : la vitesse du trace sur une scene
    /// d'environ un million de triangles en plusieurs pieces (deux spheres,
    /// un tore, une plaque ondulee de 250 000 chacune, et un bloc brillant),
    /// en 1600 x 1000 : construction des arbres (CPU), preparation au
    /// chargement et aux changements, ms par echantillon, debruiteur, affichage.
    /// `cargo test --release --features "view3d testing" --lib mesure_de_la_vitesse -- --ignored --nocapture`
    #[test]
    #[ignore]
    fn mesure_de_la_vitesse() {
        let (l, h) = (1600u32, 1000u32);
        let mut v = View3d::new();
        let pieces = [sphere_250k(), tore(500, 250), plaque(354), sphere_250k()];
        let places = [Vec3::new(-5.0, -3.0, 0.0), Vec3::new(4.5, -3.0, 0.0), Vec3::new(0.0, 4.0, 0.0), Vec3::new(5.0, 5.0, 0.0)];
        let mut ids = vec![];
        let mut triangles = 0;
        for (i, (m, p)) in pieces.iter().zip(places).enumerate() {
            triangles += m.indices.len() / 3;
            // Bvh::construire seul, comme Traceur::maillage (boites des triangles).
            let debut = std::time::Instant::now();
            let boites: Vec<(Vec3, Vec3)> = m
                .indices
                .chunks_exact(3)
                .map(|t| {
                    let [a, b, c] = [t[0], t[1], t[2]].map(|k| Vec3::from(m.positions[k as usize]));
                    (a.min(b).min(c), a.max(b).max(c))
                })
                .collect();
            let arbre = super::super::Bvh::construire(&boites);
            let feuilles: Vec<u32> = arbre.noeuds.iter().filter(|n| n.nombre > 0).map(|n| n.nombre).collect();
            eprintln!(
                "piece {i} : {} triangles, arbre en {:.0} ms (CPU), {} noeuds, {} feuilles de {:.1} triangles en moyenne",
                m.indices.len() / 3,
                debut.elapsed().as_secs_f64() * 1000.0,
                arbre.noeuds.len(),
                feuilles.len(),
                feuilles.iter().sum::<u32>() as f64 / feuilles.len() as f64
            );
            let id = v.add_mesh(m.clone());
            v.set_instance(id, Instance { color: [0.75, 0.75, 0.78, 1.0], transform: Mat4::from_translation(p).to_cols_array_2d(), ..Default::default() });
            ids.push(id);
        }
        let bloc = v.add_mesh(cube());
        v.set_instance(bloc, Instance { color: [0.9, 0.35, 0.2, 1.0], transform: Mat4::from_translation(Vec3::new(0.0, -1.0, 1.0)).to_cols_array_2d(), ..Default::default() });
        v.set_instance_material(bloc, Material { roughness: 0.15, specular: 0.8, metallic: 0.0, transmission: 0.0, ior: 1.5, tint: 1.0 });
        v.set_background_preset(BackgroundPreset::LightGrey);
        v.set_render_style(RenderStyle::RayTraced);
        v.set_raytrace_samples(100_000);
        v.set_view(StdView::Iso);
        v.cadrer(l as f32 / h as f32);
        eprintln!("{triangles} triangles en tout, {l} x {h}");
        // Chargement ; une piece de 250 000 triangles remplacee ; une piece deplacee.
        let mut changee = v.clone();
        changee.update_mesh(ids[1], pieces[1].clone());
        let mut deplacee = changee.clone();
        let mut i = deplacee.instance(ids[0]).unwrap();
        i.transform = Mat4::from_translation(places[0] + Vec3::new(0.0, 0.0, 0.5)).to_cols_array_2d();
        deplacee.set_instance(ids[0], i);
        // De pres : les pieces remplissent l'image (le tore et la plaque).
        let vue_loin = deplacee.camera;
        let mut proche = deplacee.clone();
        proche.camera.target = [2.0, 0.5, 0.5];
        proche.camera.distance *= 0.3;
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        for (nom, vue) in [("vitesse_loin.png", &deplacee), ("vitesse_pres.png", &proche)] {
            vue.render_with_samples(800, 500, None, 64).unwrap().save_png(dossier.join(nom)).unwrap();
        }
        let (prep, ecran, ech, debruiteur, passe) = super::super::gpu::mesurer_les_passes(&[v, changee, deplacee], l, h, &[1, 4, 16]).unwrap();
        eprintln!("preparation : chargement {:.0} ms, une piece changee {:.0} ms, une piece deplacee {:.1} ms", prep[0], prep[1], prep[2]);
        for (nom, (total, gel)) in ["chargement", "une piece changee", "une piece deplacee"].iter().zip(&ecran) {
            eprintln!("a l'ecran, {nom} : pret en {total:.0} ms, fil de l'interface gele au plus {gel:.1} ms");
        }
        let chemins = |ms: f64| (l * h) as f64 / ms / 1000.0;
        for (k, ms) in ech {
            eprintln!("loin, par lots de {k:2} : {ms:.2} ms par echantillon, {:.0} M chemins par seconde", chemins(ms));
        }
        eprintln!("debruiteur {debruiteur:.2} ms, affichage seul {:.2} ms", passe - debruiteur);
        let (_, _, ech, _, _) = super::super::gpu::mesurer_les_passes(std::slice::from_ref(&proche), l, h, &[1, 4, 16]).unwrap();
        for (k, ms) in ech {
            eprintln!("pres, par lots de {k:2} : {ms:.2} ms par echantillon, {:.0} M chemins par seconde", chemins(ms));
        }
        // A l'ecran (le chemin du widget image par image), jusqu'a 256.
        proche.set_raytrace_samples(256);
        eprintln!("pres, a l'ecran :");
        mesurer_jusqu_a_propre(&proche);
        let mut loin = proche.clone();
        loin.camera = vue_loin;
        eprintln!("loin, a l'ecran :");
        mesurer_jusqu_a_propre(&loin);
    }

    /// Une boite ouverte vers le haut (fond et quatre parois, sans epaisseur),
    /// de `cote` de large et `hauteur` de haut, posee sur le sol.
    fn boite_ouverte(cote: f32, hauteur: f32) -> MeshData {
        let c = cote * 0.5;
        let positions = vec![[-c, -c, 0.0], [c, -c, 0.0], [c, c, 0.0], [-c, c, 0.0], [-c, -c, hauteur], [c, -c, hauteur], [c, c, hauteur], [-c, c, hauteur]];
        // Fond, puis les parois ; normales vers l'interieur.
        let quads = [[0u32, 1, 2, 3], [0, 4, 5, 1], [1, 5, 6, 2], [2, 6, 7, 3], [3, 7, 4, 0]];
        let indices = quads.iter().flat_map(|q| [q[0], q[1], q[2], q[0], q[2], q[3]]).collect();
        MeshData { positions, indices, normals: None, colors: None }
    }

    /// Une plaque de 78 x 21 x 1,6. `fins` : le dessus a l'eventail de longs
    /// triangles fins de la carte de Bool3D (sommets exacts), du coin arrondi
    /// (1, 0) au bas d'un trou de fixation (22,3 ; 1,4) ; sinon le dessus est
    /// fait de quelques grands triangles.
    fn plaque_a_triangles_fins(fins: bool) -> MeshData {
        let (l, h, e) = (78.0f32, 21.0f32, 1.6f32);
        let a = [1.0, 0.0];
        // Le bas du trou, par angle croissant vu de a ; le premier : le bas
        // de l'autre trou (cote USB-C).
        let mut chaine: Vec<[f32; 2]> = vec![[75.483734, 0.97904825]];
        if fins {
            chaine.extend([[22.321596, 0.30021203], [22.278402, 0.30021203], [22.256815, 0.30084807], [22.235243, 0.30190784], [22.213696, 0.30339092], [22.17071, 0.3076247], [22.149286, 0.31037372]]);
        }
        let (premier, dernier) = (chaine[0], *chaine.last().unwrap());
        let (coin_bd, coin_hd, coin_hg, coin_bg) = ([l, 0.0], [l, h], [0.0, h], [0.0, 0.0]);
        let mut tris: Vec<[[f32; 2]; 3]> = vec![[a, coin_bd, premier], [coin_bd, coin_hd, premier], [coin_hd, coin_hg, dernier], [coin_hg, coin_bg, dernier], [coin_bg, a, dernier]];
        for k in 0..chaine.len() - 1 {
            tris.push([a, chaine[k], chaine[k + 1]]);
            tris.push([coin_hd, chaine[k + 1], chaine[k]]);
        }
        let (mut positions, mut normals, mut indices) = (vec![], vec![], vec![]);
        for t in tris {
            // Vers +z.
            let ccw = (t[1][0] - t[0][0]) * (t[2][1] - t[0][1]) - (t[1][1] - t[0][1]) * (t[2][0] - t[0][0]) > 0.0;
            let ordre = if ccw { [0, 1, 2] } else { [0, 2, 1] };
            for k in ordre {
                indices.push(positions.len() as u32);
                positions.push([t[k][0], t[k][1], e]);
                normals.push([0.0, 0.0, 1.0]);
            }
        }
        let mut face = |coins: [[f32; 3]; 4], normale: [f32; 3]| {
            let base = positions.len() as u32;
            positions.extend(coins);
            normals.extend([normale; 4]);
            indices.extend([0, 1, 2, 0, 2, 3].map(|k| base + k));
        };
        face([[0.0, 0.0, 0.0], [0.0, h, 0.0], [l, h, 0.0], [l, 0.0, 0.0]], [0.0, 0.0, -1.0]);
        face([[0.0, 0.0, 0.0], [l, 0.0, 0.0], [l, 0.0, e], [0.0, 0.0, e]], [0.0, -1.0, 0.0]);
        face([[l, 0.0, 0.0], [l, h, 0.0], [l, h, e], [l, 0.0, e]], [1.0, 0.0, 0.0]);
        face([[l, h, 0.0], [0.0, h, 0.0], [0.0, h, e], [l, h, e]], [0.0, 1.0, 0.0]);
        face([[0.0, h, 0.0], [0.0, 0.0, 0.0], [0.0, 0.0, e], [0.0, h, e]], [-1.0, 0.0, 0.0]);
        MeshData { positions, indices, normals: Some(normals), colors: None }
    }

    /// Le dessus d'une plaque est plan : des triangles longs et fins n'y
    /// laissent pas de trait. Le point d'impact se calcule par les
    /// barycentriques ; par o + t d, il tombait sous la face (le t de
    /// Moller-Trumbore se trompe de dixiemes de mm sur ces triangles), et
    /// l'ombre du soleil la recoupait. Vue de dessus en orthographique (les
    /// rayons partent de loin), 256 echantillons, contre la meme plaque sans
    /// l'eventail : le meme rendu, au bruit pres.
    #[test]
    fn des_triangles_fins_ne_laissent_pas_de_trait() {
        let rendre = |fins: bool| {
            let mut v = View3d::new();
            let p = v.add_mesh(plaque_a_triangles_fins(fins));
            v.set_instance(p, Instance { color: [0.1, 0.45, 0.2, 1.0], ..Default::default() });
            v.set_background_preset(BackgroundPreset::LightGrey);
            v.set_render_style(RenderStyle::RayTraced);
            v.set_raytrace_denoise(false);
            v.set_view(StdView::Top);
            let mut c = v.camera();
            c.ortho = true;
            v.set_camera(c);
            v.fit_all_aspect(1.6);
            v.render_with_samples(1600, 1000, None, 256)
        };
        let Ok(simple) = rendre(false) else {
            eprintln!("pas de GPU : test saute");
            return;
        };
        let i = rendre(true).unwrap();
        let d: Vec<i32> = i.rgba.iter().zip(&simple.rgba).map(|(a, b)| (*a as i32 - *b as i32).abs()).collect();
        let au_dela = d.chunks(4).filter(|p| p[..3].iter().any(|c| *c > 3)).count();
        let max = *d.iter().max().unwrap();
        eprintln!("eventail fin contre grands triangles : ecart max {max}, {au_dela} pixels a plus de 3");
        assert!(au_dela == 0, "un trait sur la face plane : {au_dela} pixels a plus de 3 (ecart max {max})");
    }

    /// Pour les lucioles et le metal : un grand miroir derriere un coffre
    /// ouvert jaune (une bille tres brillante au fond), une sphere chromee et
    /// un cube d'aluminium.
    fn scene_miroir() -> View3d {
        let mut v = View3d::new();
        let c = v.add_mesh(boite_ouverte(2.0, 1.8));
        v.set_instance(c, Instance { color: [0.95, 0.78, 0.12, 1.0], ..Default::default() });
        v.set_instance_material(c, Material { roughness: 0.35, specular: 1.0, metallic: 0.0, transmission: 0.0, ior: 1.5, tint: 1.0 });
        let bille = v.add_mesh(sphere_lisse(64, 32));
        v.set_instance(bille, Instance { color: [0.8, 0.8, 0.8, 1.0], transform: (Mat4::from_translation(Vec3::new(0.3, -0.2, 0.0)) * Mat4::from_scale(Vec3::splat(0.45))).to_cols_array_2d(), ..Default::default() });
        v.set_instance_material(bille, Material { roughness: 0.05, specular: 1.0, metallic: 0.0, transmission: 0.0, ior: 1.5, tint: 1.0 });
        let chrome = v.add_mesh(sphere_lisse(64, 32));
        v.set_instance(chrome, Instance { color: [0.9, 0.9, 0.92, 1.0], transform: (Mat4::from_translation(Vec3::new(-2.4, -0.6, 0.0)) * Mat4::from_scale(Vec3::splat(0.8))).to_cols_array_2d(), ..Default::default() });
        v.set_instance_material(chrome, Material { roughness: 0.2, specular: 0.5, metallic: 1.0, transmission: 0.0, ior: 1.5, tint: 1.0 });
        poser_cube(&mut v, [2.6, 0.0, 0.6], [0.6; 3], [0.8, 0.82, 0.85, 1.0], Material { roughness: 0.3, specular: 0.5, metallic: 1.0, transmission: 0.0, ior: 1.5, tint: 1.0 });
        poser_cube(&mut v, [0.0, 3.0, 1.6], [4.0, 0.025, 1.6], [0.95, 0.95, 0.95, 1.0], MIROIR);
        v
    }

    /// Outil (a la main) : compare deux series d'images de
    /// target/view3d-tests/justesse, prefixees par RUSTUI_A et RUSTUI_B :
    /// ecart max et pixels a plus de 2 (sur 255), par image.
    /// `RUSTUI_A=avant RUSTUI_B=apres cargo test --features "view3d testing" --lib comparer_les_images -- --ignored --nocapture`
    #[test]
    #[ignore]
    fn comparer_les_images() {
        let (Ok(a), Ok(b)) = (std::env::var("RUSTUI_A"), std::env::var("RUSTUI_B")) else {
            eprintln!("RUSTUI_A et RUSTUI_B : les deux prefixes");
            return;
        };
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests/justesse");
        let mut noms: Vec<String> = std::fs::read_dir(&dossier).unwrap().filter_map(|e| e.ok()?.file_name().into_string().ok()).filter_map(|n| n.strip_prefix(&format!("{a}_")).map(str::to_string)).collect();
        noms.sort();
        for nom in noms {
            let (Some(x), Some(y)) = (lire_png(&dossier.join(format!("{a}_{nom}"))), lire_png(&dossier.join(format!("{b}_{nom}")))) else { continue };
            let d: Vec<i32> = x.rgba.iter().zip(&y.rgba).map(|(p, q)| (*p as i32 - *q as i32).abs()).collect();
            let au_dela = d.chunks(4).filter(|p| p[..3].iter().any(|c| *c > 2)).count();
            eprintln!("{nom:32} ecart max {:3}, {au_dela:6} pixels a plus de 2", d.iter().max().unwrap());
        }
    }

    /// Outil (a la main) : les images d'aujourd'hui, a comparer au pixel
    /// pres apres un changement qui ne doit rien changer par defaut
    /// (`comparer_les_images` : ecart max 0). Quatre echantillons : un seul
    /// envoi, le resultat ne depend pas du decoupage des envois.
    /// `RUSTUI_ETIQUETTE=avant cargo test --features "view3d testing" --lib images_temoins -- --ignored --nocapture`
    #[test]
    #[ignore]
    fn images_temoins() {
        let etiquette = std::env::var("RUSTUI_ETIQUETTE").unwrap_or_else(|_| "avant".into());
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests/justesse");
        std::fs::create_dir_all(&dossier).unwrap();
        let mut coupe = scene_miroir();
        coupe.set_section(Some(Plane { point: [0.0; 3], normal: [0.0, -1.0, 0.0], cap_color: None }));
        coupe.set_section_cap_opacity(0.5);
        let mut fondu = scene_vitre();
        fondu.set_ground_opacity(0.4);
        let mut ortho = scene_vitre();
        ortho.camera.ortho = true;
        // Une transmission partielle, sans refraction, devant la bille.
        let mut gaz = scene_vitre();
        poser_cube(&mut gaz, [0.3, -0.2, 0.6], [0.8, 0.8, 0.5], [0.3, 0.5, 0.9, 1.0], Material { roughness: 0.0, specular: 0.0, transmission: 0.7, ior: 1.0, ..Default::default() });
        for (nom, mut v) in [("miroir", scene_miroir()), ("vitre", scene_vitre()), ("coupe", coupe), ("fondu", fondu), ("ortho", ortho), ("gaz", gaz)] {
            v.set_background_preset(BackgroundPreset::LightGrey);
            v.set_view(StdView::Iso);
            for (style, nom_style) in [(RenderStyle::RayTraced, "shader"), (RenderStyle::RayTracedRt, "coeurs")] {
                v.set_render_style(style);
                for debruite in [false, true] {
                    v.set_raytrace_denoise(debruite);
                    let i = v.render_with_samples(960, 720, None, 4).unwrap();
                    i.save_png(dossier.join(format!("{etiquette}_temoin_{nom}_{nom_style}{}.png", if debruite { "_debruite" } else { "" }))).unwrap();
                }
            }
        }
    }

    /// Mesure (a la main) : les scenes du miroir et de la vitre dans les quatre rendus,
    /// dans target/view3d-tests/miroir.
    #[test]
    #[ignore]
    fn rendus_du_metal() {
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests/miroir");
        std::fs::create_dir_all(&dossier).unwrap();
        for (scene, mut v) in [("scene", scene_miroir()), ("vitre", scene_vitre())] {
            v.set_background_preset(BackgroundPreset::LightGrey);
            v.set_view(StdView::Iso);
            for (style, nom) in [(RenderStyle::Shaded, "lissee"), (RenderStyle::Shadowed, "ombree"), (RenderStyle::Sketch, "croquis"), (RenderStyle::RayTraced, "pathtracing")] {
                v.set_render_style(style);
                v.render_with_samples(800, 600, None, 256).unwrap().save_png(dossier.join(format!("{scene}_{nom}.png"))).unwrap();
            }
        }
    }

    /// Pour la lumiere au travers du verre et les lucioles : le coffre jaune
    /// (bille tres brillante au fond) ferme d'une vitre, et une vitre debout,
    /// legerement verte, devant une sphere chromee.
    fn scene_vitre() -> View3d {
        let mut v = View3d::new();
        let c = v.add_mesh(boite_ouverte(2.0, 1.8));
        v.set_instance(c, Instance { color: [0.95, 0.78, 0.12, 1.0], ..Default::default() });
        v.set_instance_material(c, Material { roughness: 0.35, specular: 1.0, ..Default::default() });
        let bille = v.add_mesh(sphere_lisse(64, 32));
        v.set_instance(bille, Instance { color: [0.8, 0.8, 0.8, 1.0], transform: (Mat4::from_translation(Vec3::new(0.3, -0.2, 0.0)) * Mat4::from_scale(Vec3::splat(0.45))).to_cols_array_2d(), ..Default::default() });
        v.set_instance_material(bille, Material { roughness: 0.05, specular: 1.0, ..Default::default() });
        poser_cube(&mut v, [0.0, 0.0, 1.83], [1.05, 1.05, 0.03], [1.0; 4], VITRE);
        let chrome = v.add_mesh(sphere_lisse(64, 32));
        v.set_instance(chrome, Instance { color: [0.9, 0.9, 0.92, 1.0], transform: (Mat4::from_translation(Vec3::new(-2.6, 1.2, 0.0)) * Mat4::from_scale(Vec3::splat(0.7))).to_cols_array_2d(), ..Default::default() });
        v.set_instance_material(chrome, Material { roughness: 0.2, metallic: 1.0, ..Default::default() });
        poser_cube(&mut v, [-2.4, -0.4, 1.0], [1.0, 0.03, 1.0], [0.85, 1.0, 0.9, 1.0], VITRE);
        v
    }

    /// Un cube de cote 2 * `demi`, centre en `c`, de couleur `couleur`, et sa matiere.
    fn poser_cube(v: &mut View3d, c: [f32; 3], demi: [f32; 3], couleur: [f32; 4], matiere: Material) -> MeshId {
        let id = v.add_mesh(cube());
        let t = Mat4::from_translation(Vec3::from(c)) * Mat4::from_scale(Vec3::from(demi));
        v.set_instance(id, Instance { color: couleur, transform: t.to_cols_array_2d(), ..Default::default() });
        v.set_instance_material(id, matiere);
        id
    }

    const MIROIR: Material = Material { roughness: 0.02, specular: 0.5, metallic: 1.0, transmission: 0.0, ior: 1.5, tint: 1.0 };
    const MAT: Material = Material { roughness: 1.0, specular: 0.0, metallic: 0.0, transmission: 0.0, ior: 1.5, tint: 1.0 };
    const ROUGE: [f32; 4] = [0.9, 0.1, 0.1, 1.0];

    /// Les pixels nettement rouges (le cube), et ceux nettement bleus.
    fn rouges(i: &Image) -> Vec<bool> {
        i.rgba.chunks(4).map(|p| p[0] as i32 > 60 && p[0] as i32 > p[1] as i32 + 40 && p[0] as i32 > p[2] as i32 + 40).collect()
    }

    fn bleus(i: &Image) -> Vec<bool> {
        i.rgba.chunks(4).map(|p| p[2] as i32 > p[0] as i32 + 50 && p[2] as i32 > p[1] as i32 + 20).collect()
    }

    /// Les taches d'un masque (4-voisins), d'au moins `min` pixels.
    fn taches(masque: &[bool], l: usize, min: usize) -> usize {
        let mut vu = vec![false; masque.len()];
        let mut n = 0;
        for depart in 0..masque.len() {
            if !masque[depart] || vu[depart] {
                continue;
            }
            let (mut pile, mut taille) = (vec![depart], 0);
            vu[depart] = true;
            while let Some(k) = pile.pop() {
                taille += 1;
                let (x, y) = (k % l, k / l);
                let mut voisin = |j: usize| {
                    if masque[j] && !vu[j] {
                        vu[j] = true;
                        pile.push(j);
                    }
                };
                if x > 0 { voisin(k - 1); }
                if x + 1 < l { voisin(k + 1); }
                if y > 0 { voisin(k - l); }
                if k + l < masque.len() { voisin(k + l); }
            }
            if taille >= min {
                n += 1;
            }
        }
        n
    }

    /// Un miroir plan vertical (x = 0, face vers +x) et un cube rouge devant :
    /// en RayTraced, le miroir montre le cube la ou le montrerait son image
    /// symetrique (un cube rouge derriere le plan, sans miroir). Compare dans
    /// la place du miroir (rendue en bleu mat a part), hors du cube lui-meme.
    #[test]
    fn un_miroir_montre_le_cube() {
        let camera = Camera { target: [0.0, 0.0, 1.5], distance: 9.0, yaw: 20.0, pitch: 10.0, fov: 40.0, ortho: false };
        let cube_reel = ([3.0, -2.5, 1.0], [0.6; 3]);
        let rendre = |miroir: Option<Material>, image_virtuelle: bool, debruite: bool| {
            let mut v = View3d::new();
            poser_cube(&mut v, cube_reel.0, cube_reel.1, ROUGE, MAT);
            if let Some(m) = miroir {
                let couleur = if m.metallic > 0.0 { [0.95, 0.95, 0.95, 1.0] } else { [0.1, 0.2, 0.9, 1.0] };
                poser_cube(&mut v, [-0.025, 0.0, 1.5], [0.025, 2.5, 1.5], couleur, m);
            }
            if image_virtuelle {
                poser_cube(&mut v, [-3.0, cube_reel.0[1], cube_reel.0[2]], cube_reel.1, ROUGE, MAT);
            }
            v.set_background_preset(BackgroundPreset::LightGrey);
            v.set_ground_shadows(false);
            v.set_render_style(RenderStyle::RayTraced);
            v.set_raytrace_denoise(debruite);
            v.set_camera(camera);
            v.render_with_samples(480, 320, None, 64)
        };
        let Ok(place) = rendre(Some(MAT), false, false) else {
            eprintln!("pas de GPU : test saute");
            return;
        };
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests/miroir");
        std::fs::create_dir_all(&dossier).unwrap();
        let virtuel = rendre(None, true, false).unwrap();
        virtuel.save_png(dossier.join("image_virtuelle.png")).unwrap();
        let place = bleus(&place);
        let attendu = rouges(&virtuel);
        for debruite in [false, true] {
            let miroir = rendre(Some(MIROIR), false, debruite).unwrap();
            miroir.save_png(dossier.join(format!("miroir{}.png", if debruite { "_debruite" } else { "" }))).unwrap();
            let vu = rouges(&miroir);
            let dans: Vec<usize> = (0..place.len()).filter(|k| place[*k]).collect();
            let rouges_attendus = dans.iter().filter(|k| attendu[**k]).count();
            let accord = dans.iter().filter(|k| attendu[**k] == vu[**k]).count() as f64 / dans.len() as f64;
            eprintln!("debruite {debruite} : {} pixels de miroir, {rouges_attendus} rouges attendus, {} vus, accord {:.3}", dans.len(), dans.iter().filter(|k| vu[**k]).count(), accord);
            assert!(rouges_attendus > 300, "le cube doit se voir dans le miroir (scene de test)");
            assert!(accord > 0.97, "le reflet du cube n'est pas a sa place : accord {accord:.3}");
        }
    }

    const VITRE: Material = Material { roughness: 0.02, specular: 0.5, metallic: 0.0, transmission: 1.0, ior: 1.5, tint: 1.0 };

    /// Une vitre (plaque de verre clair de 0,05 d'epaisseur) entre l'oeil et
    /// un cube rouge : on voit le cube au travers, a peine decale (les deux
    /// refractions se compensent). Compare au cube sans vitre, dans la place
    /// de la vitre (rendue en bleu mat a part).
    #[test]
    fn une_vitre_laisse_voir_le_cube() {
        let camera = Camera { target: [0.0, 0.0, 1.0], distance: 9.0, yaw: 15.0, pitch: 12.0, fov: 40.0, ortho: false };
        let rendre = |vitre: Option<Material>| {
            let mut v = View3d::new();
            poser_cube(&mut v, [-2.0, 0.0, 1.0], [0.8; 3], ROUGE, MAT);
            if let Some(m) = vitre {
                let couleur = if m.transmission > 0.0 { [1.0; 4] } else { [0.1, 0.2, 0.9, 1.0] };
                poser_cube(&mut v, [0.5, 0.0, 1.3], [0.025, 2.2, 1.3], couleur, m);
            }
            v.set_background_preset(BackgroundPreset::LightGrey);
            v.set_render_style(RenderStyle::RayTraced);
            v.set_raytrace_denoise(true);
            v.set_camera(camera);
            v.render_with_samples(480, 320, None, 64)
        };
        let Ok(place) = rendre(Some(MAT)) else {
            eprintln!("pas de GPU : test saute");
            return;
        };
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests/vitre");
        std::fs::create_dir_all(&dossier).unwrap();
        let sans = rendre(None).unwrap();
        let avec = rendre(Some(VITRE)).unwrap();
        sans.save_png(dossier.join("sans_vitre.png")).unwrap();
        avec.save_png(dossier.join("vitre.png")).unwrap();
        let place = bleus(&place);
        let (attendu, vu) = (rouges(&sans), rouges(&avec));
        let dans: Vec<usize> = (0..place.len()).filter(|k| place[*k]).collect();
        let rouges_attendus = dans.iter().filter(|k| attendu[**k]).count();
        let accord = dans.iter().filter(|k| attendu[**k] == vu[**k]).count() as f64 / dans.len() as f64;
        eprintln!("{} pixels de vitre, {rouges_attendus} rouges attendus, {} vus, accord {accord:.3}", dans.len(), dans.iter().filter(|k| vu[**k]).count());
        assert!(rouges_attendus > 2000, "le cube doit etre derriere la vitre (scene de test)");
        assert!(accord > 0.97, "le cube vu au travers de la vitre n'est pas a sa place : accord {accord:.3}");
    }

    /// `Material::tint` a 0 : un voile noir de deux faces laisse passer
    /// transmission au carre, sans teinte, vers l'oeil comme pour l'ombre ;
    /// a 1, la teinte du verre. Et le fond se voit tel quel au travers.
    #[test]
    fn un_voile_laisse_passer_sans_teinter() {
        if sans_carte() {
            return;
        }
        let voile = |tint: f32| Material { roughness: 1.0, specular: 0.0, metallic: 0.0, transmission: 0.7, ior: 1.0, tint };
        let gris = |lineaire: f32| { let c = 1.055 * lineaire.powf(1.0 / 2.4) - 0.055; [c, c, c, 1.0] };
        for style in TRACES {
            // Vers l'oeil : le sol eclaire, la lumiere sous le voile.
            let sol = |plaque: Option<([f32; 4], Material, f32)>| {
                let mut v = View3d::new();
                poser_cube(&mut v, [0.0, 0.0, -0.1], [4.0, 4.0, 0.1], [0.8, 0.8, 0.8, 1.0], MAT);
                dans_le_noir(&mut v);
                v.set_render_style(style);
                v.set_view(StdView::Top);
                v.add_light(plafonnier([0.0, 0.0, 1.0], 0.5, 0.5, 2.0));
                let (x, y) = pixel_de(&v, 200.0, 200.0, Vec3::new(1.2, 0.0, 0.0));
                if let Some((c, m, z)) = plaque {
                    poser_cube(&mut v, [0.0, 0.0, z], [3.9, 3.9, 0.02], c, m);
                }
                radiance(&v.render_with_samples(200, 200, None, 512).unwrap(), x, y)
            };
            let nu = sol(None);
            // Au-dessus de la lumiere : vu une fois au travers ; dessous, la lumiere passe aussi.
            for (nom, couleur, tint, z, attendu) in [
                ("voile", gris(0.0), 0.0, 1.5, 0.49),
                ("voile, ombre comprise", gris(0.0), 0.0, 0.5, 0.49 * 0.49),
            ] {
                let part = sol(Some((couleur, voile(tint), z))) / nu;
                eprintln!("{style:?}, {nom} : {part:.3}, attendu {attendu:.3}");
                assert!((part / attendu - 1.0).abs() < 0.06, "{style:?}, {nom} : {part} contre {attendu}");
            }
            // Teinte : tout passe, seule la couleur compte (0,25 : racine 0,5 par face).
            for (tint, attendu) in [(1.0, 0.25), (0.5, 0.75 * 0.75), (0.0, 1.0)] {
                let m = Material { transmission: 1.0, ..voile(tint) };
                let part = sol(Some((gris(0.25), m, 1.5))) / nu;
                eprintln!("{style:?}, tint {tint} : {part:.3}, attendu {attendu:.3}");
                assert!((part / attendu - 1.0).abs() < 0.06, "{style:?}, tint {tint} : {part} contre {attendu}");
            }
            // Le fond, derriere un voile entierement transparent : exact.
            let mut v = View3d::new();
            poser_cube(&mut v, [0.0; 3], [1.0; 3], [0.1, 0.1, 0.1, 1.0], Material { transmission: 1.0, ..voile(0.0) });
            v.set_background([0.3, 0.5, 0.7, 1.0]);
            v.set_ground_shadows(false);
            v.set_render_style(style);
            let i = v.render_with_samples(120, 90, Some(StdView::Iso), 16).unwrap();
            let coin = &i.rgba[..3];
            let milieu = &i.rgba[4 * (45 * 120 + 60)..][..3];
            assert!(coin.iter().zip(milieu).all(|(a, b)| a.abs_diff(*b) <= 1), "{style:?} : fond {coin:?}, au travers {milieu:?}");
        }
    }

    /// Une boite creuse #2B2B2B a transmission 0,7 : le cylindre rouge dedans
    /// se voit nettement avec `tint` 0, a sa place, et pas avec le verre teinte.
    #[test]
    fn on_voit_dans_un_capot() {
        if sans_carte() {
            return;
        }
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests/capot");
        std::fs::create_dir_all(&dossier).unwrap();
        for style in TRACES {
            let rendre = |tint: Option<f32>, nom: &str| {
                let mut v = View3d::new();
                let n = 64u32;
                let mut positions = vec![[0.0, 0.0, -1.0], [0.0, 0.0, 1.0]];
                let mut indices = vec![];
                for k in 0..n {
                    let a = k as f32 / n as f32 * std::f32::consts::TAU;
                    positions.extend([[a.cos(), a.sin(), -1.0], [a.cos(), a.sin(), 1.0]]);
                    let (b, h, b2, h2) = (2 + 2 * k, 3 + 2 * k, 2 + 2 * ((k + 1) % n), 3 + 2 * ((k + 1) % n));
                    indices.extend([0, b2, b, 1, h, h2, b, b2, h, b2, h2, h]);
                }
                let c = v.add_mesh(MeshData { positions, indices, normals: None, colors: None });
                let t = Mat4::from_translation(Vec3::new(0.0, 0.0, 1.0)) * Mat4::from_scale(Vec3::new(0.5, 0.5, 0.7));
                v.set_instance(c, Instance { color: ROUGE, transform: t.to_cols_array_2d(), ..Default::default() });
                if let Some(tint) = tint {
                    let (m, g) = (Material { transmission: 0.7, ior: 1.0, tint, ..Default::default() }, [43.0 / 255.0, 43.0 / 255.0, 43.0 / 255.0, 1.0]);
                    for (c, d) in [([1.2, 0.0, 1.0], [0.03, 1.23, 1.0]), ([-1.2, 0.0, 1.0], [0.03, 1.23, 1.0]), ([0.0, 1.2, 1.0], [1.17, 0.03, 1.0]), ([0.0, -1.2, 1.0], [1.17, 0.03, 1.0]), ([0.0, 0.0, 2.03], [1.23, 1.23, 0.03])] {
                        poser_cube(&mut v, c, d, g, m);
                    }
                }
                v.set_background_preset(BackgroundPreset::LightGrey);
                v.set_render_style(style);
                v.set_camera(Camera { target: [0.0, 0.0, 1.0], distance: 8.0, yaw: 30.0, pitch: 20.0, fov: 35.0, ortho: false });
                let i = v.render_with_samples(480, 360, None, 64).unwrap();
                i.save_png(dossier.join(format!("{nom}_{style:?}.png"))).unwrap();
                i
            };
            let (nu, voile, verre) = (rouges(&rendre(None, "nu")), rouges(&rendre(Some(0.0), "voile")), rouges(&rendre(Some(1.0), "verre")));
            let attendus = nu.iter().filter(|r| **r).count();
            let vus = (0..nu.len()).filter(|&k| nu[k] && voile[k]).count();
            let ailleurs = (0..nu.len()).filter(|&k| !nu[k] && voile[k]).count();
            let teintes = (0..nu.len()).filter(|&k| nu[k] && verre[k]).count();
            eprintln!("{style:?} : {attendus} pixels rouges, {vus} vus au travers, {ailleurs} ailleurs ; verre teinte : {teintes}");
            assert!(attendus > 3000, "{style:?} : scene de test, {attendus}");
            assert!(vus as f64 > 0.95 * attendus as f64, "{style:?} : {vus} sur {attendus}");
            assert!((ailleurs as f64) < 0.03 * attendus as f64, "{style:?} : {ailleurs} ailleurs");
            assert!((teintes as f64) < 0.05 * attendus as f64, "{style:?} : verre teinte, {teintes}");
        }
    }

    /// L'ombre d'une vitre au sol est claire : le sol assombri par une plaque
    /// opaque l'est a peine (moins d'un quart) par la meme plaque en verre.
    #[test]
    fn l_ombre_d_une_vitre_est_claire() {
        let rendre = |plaque: Option<Material>| {
            let mut v = View3d::new();
            // Un petit cube, pour cadrer la meme scene dans les trois cas.
            poser_cube(&mut v, [-3.0, -3.0, 0.2], [0.2; 3], ROUGE, MAT);
            let couleur = [1.0; 4];
            if let Some(m) = plaque {
                poser_cube(&mut v, [0.0, 0.0, 1.5], [1.5, 0.025, 1.5], couleur, m);
            } else {
                poser_cube(&mut v, [3.0, 3.0, 0.2], [0.2; 3], ROUGE, MAT);
            }
            v.set_background_preset(BackgroundPreset::LightGrey);
            v.set_render_style(RenderStyle::RayTraced);
            v.set_raytrace_denoise(true);
            v.set_camera(Camera { target: [0.0, 0.0, 0.0], distance: 16.0, yaw: -60.0, pitch: 60.0, fov: 40.0, ortho: false });
            v.render_with_samples(480, 320, None, 64)
        };
        let Ok(sol) = rendre(None) else {
            eprintln!("pas de GPU : test saute");
            return;
        };
        let (opaque, verre) = (rendre(Some(MAT)).unwrap(), rendre(Some(VITRE)).unwrap());
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests/vitre");
        std::fs::create_dir_all(&dossier).unwrap();
        opaque.save_png(dossier.join("ombre_opaque.png")).unwrap();
        verre.save_png(dossier.join("ombre_vitre.png")).unwrap();
        let y = |i: &Image, k: usize| i.rgba[4 * k..4 * k + 3].iter().map(|c| *c as f64).sum::<f64>() / 3.0;
        // L'ombre de la plaque opaque : le sol nettement assombri, hors de la plaque elle-meme.
        let ombre: Vec<usize> = (0..sol.rgba.len() / 4).filter(|k| y(&sol, *k) - y(&opaque, *k) > 25.0 && (y(&verre, *k) - y(&opaque, *k)).abs() > 0.5 && !rouges(&sol)[*k]).collect();
        let fonce = ombre.iter().map(|k| y(&sol, *k) - y(&opaque, *k)).sum::<f64>() / ombre.len() as f64;
        let vitre = ombre.iter().map(|k| y(&sol, *k) - y(&verre, *k)).sum::<f64>() / ombre.len() as f64;
        eprintln!("{} pixels d'ombre : assombris de {fonce:.1} par la plaque opaque, de {vitre:.1} par la vitre", ombre.len());
        assert!(ombre.len() > 1000, "l'ombre de la plaque doit etre au sol (scene de test)");
        assert!(vitre < 0.25 * fonce, "l'ombre de la vitre est trop sombre : {vitre:.1} contre {fonce:.1}");
    }

    /// Deux miroirs face a face (x = 0 et x = 6), un cube rouge entre eux :
    /// au moins deux reflets (le cube vu dans un miroir, et vu de miroir en
    /// miroir), qu'un seul miroir ne donne pas.
    #[test]
    fn deux_miroirs_face_a_face() {
        let camera = Camera { target: [-1.0, 0.0, 1.2], distance: 9.0, yaw: -40.0, pitch: 18.0, fov: 50.0, ortho: false };
        let rendre = |second: Material| {
            let mut v = View3d::new();
            poser_cube(&mut v, [3.0, 0.0, 1.0], [0.5; 3], ROUGE, MAT);
            poser_cube(&mut v, [-0.025, 0.0, 1.5], [0.025, 4.0, 1.5], [0.95, 0.95, 0.95, 1.0], MIROIR);
            poser_cube(&mut v, [6.025, 0.0, 1.5], [0.025, 4.0, 1.5], [0.95, 0.95, 0.95, 1.0], second);
            v.set_background_preset(BackgroundPreset::LightGrey);
            v.set_ground_shadows(false);
            v.set_render_style(RenderStyle::RayTraced);
            v.set_raytrace_denoise(false);
            v.set_camera(camera);
            v.render_with_samples(640, 400, None, 64)
        };
        let Ok(un) = rendre(MAT) else {
            eprintln!("pas de GPU : test saute");
            return;
        };
        let deux = rendre(MIROIR).unwrap();
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests/miroir");
        std::fs::create_dir_all(&dossier).unwrap();
        un.save_png(dossier.join("un_miroir.png")).unwrap();
        deux.save_png(dossier.join("deux_miroirs.png")).unwrap();
        let (n1, n2) = (taches(&rouges(&un), 640, 30), taches(&rouges(&deux), 640, 30));
        eprintln!("cubes rouges vus : un miroir {n1}, deux miroirs {n2}");
        assert!(n1 >= 2, "un miroir : le cube et son reflet ({n1})");
        assert!(n2 > n1 && n2 >= 3, "deux miroirs : le cube et au moins deux reflets, de miroir en miroir ({n2})");
    }

    /// Une image PNG en RGBA, s'il y en a une.
    fn lire_png(chemin: &std::path::Path) -> Option<Image> {
        let mut lecteur = png::Decoder::new(std::fs::File::open(chemin).ok()?).read_info().ok()?;
        let mut rgba = vec![0; lecteur.output_buffer_size()];
        let info = lecteur.next_frame(&mut rgba).ok()?;
        rgba.truncate(info.buffer_size());
        (info.color_type == png::ColorType::Rgba).then_some(Image { width: info.width, height: info.height, rgba })
    }

    /// Un STL binaire : chaque triangle a ses sommets, et la normale du fichier.
    fn lire_stl(chemin: &std::path::Path) -> Option<MeshData> {
        let o = std::fs::read(chemin).ok()?;
        let n = u32::from_le_bytes(o[80..84].try_into().ok()?) as usize;
        let f = |k: usize| f32::from_le_bytes(o[k..k + 4].try_into().unwrap());
        let (mut positions, mut normals) = (vec![], vec![]);
        for t in 0..n {
            let b = 84 + 50 * t;
            let normale = [f(b), f(b + 4), f(b + 8)];
            for s in 0..3 {
                let c = b + 12 + 12 * s;
                positions.push([f(c), f(c + 4), f(c + 8)]);
                normals.push(normale);
            }
        }
        let indices = (0..positions.len() as u32).collect();
        Some(MeshData { positions, indices, normals: Some(normals), colors: None })
    }

    /// Mesure (a la main) : la carte de Bool3D (target/bool3d-cas/esp32.stl,
    /// exportee par `bool3d esp32_p4_eth.bool3d -o esp32.stl`), vue de dessus
    /// en RayTraced (256 echantillons) et en Shaded ; images dans
    /// target/view3d-tests/plaque.
    #[test]
    #[ignore]
    fn mesure_de_la_carte() {
        let etiquette = std::env::var("RUSTUI_ETIQUETTE").unwrap_or_else(|_| "avant".into());
        let racine = std::path::Path::new(env!("CARGO_MANIFEST_DIR"));
        let dossier = racine.join("target/view3d-tests/plaque");
        std::fs::create_dir_all(&dossier).unwrap();
        let Some(m) = lire_stl(&racine.join("target/bool3d-cas/esp32.stl")) else {
            eprintln!("pas de target/bool3d-cas/esp32.stl");
            return;
        };
        // Les triangles du dessus du PCB (z = 1,6) : leur forme, et l'ecart
        // de leur normale geometrique (f32) a (0, 0, 1).
        let (mut nombre, mut finesse, mut pente, mut zmax) = (0, f32::MAX, 0.0f32, 0.0f32);
        for t in m.positions.chunks(3) {
            if t.iter().all(|p| (p[2] - 1.6).abs() < 1e-3) {
                let (a, b, c) = (Vec3::from(t[0]), Vec3::from(t[1]), Vec3::from(t[2]));
                let n = (b - a).cross(c - a);
                let long = (b - a).length().max((c - a).length()).max((c - b).length());
                nombre += 1;
                finesse = finesse.min(n.length() / (long * long));
                pente = pente.max((n.x * n.x + n.y * n.y).sqrt() / n.length());
                zmax = zmax.max(t.iter().map(|p| (p[2] - 1.6).abs()).fold(0.0, f32::max));
            }
        }
        eprintln!("dessus : {nombre} triangles, finesse min (aire*2 / plus long cote^2) {finesse:.2e}, pente max de la normale {pente:.2e}, ecart en z {zmax:.2e}");
        // Moller-Trumbore en f32 (comme le shader), depuis un oeil a 150 au-dessus
        // (vue de dessus, en perspective), vers des points de chaque triangle :
        // l'erreur sur t, contre le plan (t exact).
        let (mut pire, mut au_dela) = ([0.0f32; 2], [0; 2]);
        let oeil = Vec3::new(39.0, 10.5, 150.0);
        for t in m.positions.chunks(3) {
            if !t.iter().all(|p| (p[2] - 1.6).abs() < 1e-3) {
                continue;
            }
            let (p0, p1, p2) = (Vec3::from(t[0]), Vec3::from(t[1]), Vec3::from(t[2]));
            for (a, b) in [(0.33, 0.33), (0.1, 0.1), (0.6, 0.2), (0.2, 0.6), (0.05, 0.9)] {
                let cible = p0 + (p1 - p0) * a + (p2 - p0) * b;
                let d = (cible - oeil).normalize();
                let (e1, e2) = (p1 - p0, p2 - p0);
                let q = d.cross(e2);
                let det = e1.dot(q);
                let f = 1.0 / det;
                let s = oeil - p0;
                let r = s.cross(e1);
                let t_mt = f * e2.dot(r);
                // Le correctif du shader : le point par les barycentriques.
                let (u, v) = (f * s.dot(q), f * d.dot(r));
                let point = p0 + e1 * u + e2 * v;
                let t_bary = (point - oeil).dot(d) / d.dot(d);
                let exact = (1.6 - oeil.z) / d.z;
                for (k, t) in [t_mt, t_bary].into_iter().enumerate() {
                    let erreur = (t - exact).abs();
                    pire[k] = pire[k].max(erreur);
                    if erreur > 82.0 * 2e-5 {
                        au_dela[k] += 1;
                    }
                }
            }
        }
        eprintln!("Moller-Trumbore : erreur max sur t {:.2e}, {} impacts au-dela du decalage des rayons", pire[0], au_dela[0]);
        eprintln!("par les barycentriques : erreur max sur t {:.2e}, {} impacts au-dela", pire[1], au_dela[1]);
        // Les rayons secondaires : depuis un point de chaque triangle du dessus,
        // releve de eps selon +z, vers le haut (directions variees). Un rayon
        // qui recoupe le dessus est une fausse ombre. Variantes : l'origine par
        // o + t d (t de Moller-Trumbore, oeil a 150) ou par les barycentriques ;
        // sans ou avec le triangle de depart ignore ; et le test du cote du
        // plan (l'origine et la direction de part et d'autre).
        let dessus: Vec<[Vec3; 3]> = m.positions.chunks(3).filter(|t| t.iter().all(|p| (p[2] - 1.6).abs() < 1e-3)).map(|t| [t[0].into(), t[1].into(), t[2].into()]).collect();
        let eps = 82.0 * 2e-5;
        let touche = |o: Vec3, d: Vec3, tri: &[Vec3; 3], cote: bool| -> Option<f32> {
            let (e1, e2) = (tri[1] - tri[0], tri[2] - tri[0]);
            let q = d.cross(e2);
            let det = e1.dot(q);
            if det.abs() < 1e-20 {
                return None;
            }
            let f = 1.0 / det;
            let s = o - tri[0];
            let u = f * s.dot(q);
            if !(0.0..=1.0).contains(&u) {
                return None;
            }
            let r = s.cross(e1);
            let v = f * d.dot(r);
            if v < 0.0 || u + v > 1.0 {
                return None;
            }
            if cote {
                let ng = e1.cross(e2);
                if s.dot(ng) * d.dot(ng) >= 0.0 {
                    return None;
                }
            }
            let t = f * e2.dot(r);
            (t > eps).then_some(t)
        };
        let mut fausses = [0usize; 6];
        let mut rayons = 0;
        let mut graine = 12345u32;
        let mut hasard = || {
            graine = graine.wrapping_mul(1664525).wrapping_add(1013904223);
            (graine >> 8) as f32 / (1u32 << 24) as f32
        };
        for (k, tri) in dessus.iter().enumerate() {
            for (a, b) in [(0.33, 0.33), (0.1, 0.1), (0.6, 0.2), (0.2, 0.6), (0.05, 0.9)] {
                let cible = tri[0] + (tri[1] - tri[0]) * a + (tri[2] - tri[0]) * b;
                // Le point d'impact du rayon de l'oeil, des deux facons.
                let d0 = (cible - oeil).normalize();
                let (e1, e2) = (tri[1] - tri[0], tri[2] - tri[0]);
                let q = d0.cross(e2);
                let f = 1.0 / e1.dot(q);
                let s = oeil - tri[0];
                let r = s.cross(e1);
                let (u, v) = (f * s.dot(q), f * d0.dot(r));
                let par_t = oeil + d0 * (f * e2.dot(r));
                let par_bary = tri[0] + e1 * u + e2 * v;
                for _ in 0..4 {
                    let (z, phi) = (hasard().max(0.02), hasard() * std::f32::consts::TAU);
                    let rxy = (1.0 - z * z).sqrt();
                    let d = Vec3::new(rxy * phi.cos(), rxy * phi.sin(), z);
                    rayons += 1;
                    for (variante, (depart, sauf_soi, cote)) in [(par_t, false, false), (par_bary, false, false), (par_bary, true, false), (par_bary, false, true), (par_t, true, true), (par_bary, true, true)].into_iter().enumerate() {
                        let o = depart + Vec3::Z * eps;
                        if let Some((j, _)) = dessus.iter().enumerate().find(|(j, t)| !(sauf_soi && *j == k) && touche(o, d, t, cote).is_some()) {
                            fausses[variante] += 1;
                            if variante == 0 && fausses[0] <= 3 {
                                eprintln!("fausse ombre : depart sur {:?}, recoupe {:?}", tri, dessus[j]);
                            }
                        }
                    }
                }
            }
        }
        eprintln!("rayons secondaires : {rayons} ; fausses ombres : par t {}, barycentriques {}, + sauf soi {}, + cote du plan {}, par t + sauf soi + cote {}, barycentriques + sauf soi + cote {}", fausses[0], fausses[1], fausses[2], fausses[3], fausses[4], fausses[5]);
        // Enregistre l'image ; apres, la compare a celle d'« avant » (le hasard
        // est le meme d'un rendu a l'autre : ce qui change vient du correctif),
        // et enregistre la difference, multipliee par 8.
        let garder = |i: &Image, nom: &str| {
            i.save_png(dossier.join(format!("{etiquette}_{nom}.png"))).unwrap();
            let Some(a) = lire_png(&dossier.join(format!("avant_{nom}.png"))).filter(|_| etiquette != "avant") else {
                return;
            };
            let d: Vec<u8> = a.rgba.iter().zip(&i.rgba).enumerate().map(|(k, (x, y))| if k % 4 == 3 { 255 } else { ((*x as i32 - *y as i32).unsigned_abs() * 8).min(255) as u8 }).collect();
            let max = d.chunks(4).map(|p| *p[..3].iter().max().unwrap() / 8).max().unwrap();
            let au_dela = d.chunks(4).filter(|p| p[..3].iter().any(|c| *c > 24)).count();
            eprintln!("{nom} : contre avant, ecart max {max}, {au_dela} pixels a plus de 3");
            Image { width: i.width, height: i.height, rgba: d }.save_png(dossier.join(format!("difference_{nom}.png"))).unwrap();
        };
        let mut v = View3d::new();
        let p = v.add_mesh(m);
        v.set_instance(p, Instance { color: [0.1, 0.45, 0.2, 1.0], ..Default::default() });
        v.set_background_preset(BackgroundPreset::LightGrey);
        for (vue, nom) in [(StdView::Top, "dessus"), (StdView::Iso, "iso")] {
            v.set_view(vue);
            for (style, nom_style) in [(RenderStyle::RayTraced, "trace"), (RenderStyle::Shaded, "shaded")] {
                v.set_render_style(style);
                v.set_raytrace_denoise(false);
                let i = v.render_with_samples(1600, 600, None, 256).unwrap();
                garder(&i, &format!("carte_{nom}_{nom_style}"));
            }
        }
        // De pres : le dessus nu, entre le RJ45 et les connecteurs.
        v.set_view(StdView::Top);
        let mut c = v.camera();
        c.target = [38.0, 10.5, 1.6];
        c.distance *= 0.3;
        v.set_camera(c);
        for (style, nom_style) in [(RenderStyle::RayTraced, "trace"), (RenderStyle::Shaded, "shaded")] {
            v.set_render_style(style);
            let i = v.render_with_samples(1600, 1000, None, 256).unwrap();
            garder(&i, &format!("carte_pres_{nom_style}"));
        }
        v.set_render_style(RenderStyle::RayTraced);
        v.set_raytrace_denoise(true);
        for spp in [4, 16, 64, 256] {
            let i = v.render_with_samples(1600, 1000, None, spp).unwrap();
            garder(&i, &format!("carte_pres_debruite_{spp}"));
        }
        // En orthographique : les rayons partent du plan proche, loin de la piece.
        v.set_raytrace_denoise(false);
        for (vue, nom) in [(StdView::Top, "dessus"), (StdView::Iso, "iso")] {
            v.set_view(vue);
            let mut c = v.camera();
            c.ortho = true;
            v.set_camera(c);
            v.fit_all_aspect(1.6);
            let i = v.render_with_samples(1600, 1000, None, 256).unwrap();
            garder(&i, &format!("carte_ortho_{nom}"));
        }
    }

    /// Une sphere lisse (normales) de rayon 1, posee sur le sol.
    fn sphere_lisse(nu: usize, nv: usize) -> MeshData {
        let mut positions = vec![];
        for j in 0..=nv {
            for i in 0..=nu {
                let (t, p) = (i as f32 / nu as f32 * std::f32::consts::TAU, j as f32 / nv as f32 * std::f32::consts::PI);
                positions.push([p.sin() * t.cos(), p.sin() * t.sin(), p.cos() + 1.0]);
            }
        }
        let mut indices = vec![];
        let ligne = nu as u32 + 1;
        for j in 0..nv as u32 {
            for i in 0..nu as u32 {
                let (a, b) = (j * ligne + i, (j + 1) * ligne + i);
                indices.extend([a, b, a + 1, a + 1, b, b + 1]);
            }
        }
        let normals = Some(positions.iter().map(|p: &[f32; 3]| Vec3::new(p[0], p[1], p[2] - 1.0).normalize().into()).collect());
        MeshData { positions, indices, normals, colors: None }
    }

    /// Mesure (a la main) : la justesse du trace, sur le bloc brillant, la
    /// sphere brillante et un coffre ouvert jaune avec une bille brillante au
    /// fond (lucioles). Rend chaque scene a 16, 64, 256 et 2048 echantillons
    /// (bruts, et debruites a 16, 64 et 256), compte les points isoles, dans
    /// target/view3d-tests/justesse,
    /// prefixes par RUSTUI_ETIQUETTE (« avant » par defaut). Avec « apres »,
    /// compare aussi aux images « avant » : ecart quadratique (sur 255) de
    /// chaque nombre d'echantillons a la reference de 2048 de sa version, et
    /// des deux references entre elles (le biais).
    /// `RUSTUI_ETIQUETTE=avant cargo test --release --features "view3d testing" --lib mesure_de_la_justesse -- --ignored --nocapture`
    #[test]
    #[ignore]
    fn mesure_de_la_justesse() {
        let etiquette = std::env::var("RUSTUI_ETIQUETTE").unwrap_or_else(|_| "avant".into());
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests/justesse");
        std::fs::create_dir_all(&dossier).unwrap();
        let mut bloc = View3d::new();
        let b = bloc.add_mesh(cube());
        bloc.set_instance(b, Instance { color: [0.9, 0.35, 0.2, 1.0], transform: Mat4::from_translation(Vec3::new(0.0, 0.0, 1.0)).to_cols_array_2d(), ..Default::default() });
        bloc.set_instance_material(b, Material { roughness: 0.15, specular: 0.8, metallic: 0.0, transmission: 0.0, ior: 1.5, tint: 1.0 });
        let mut sphere = View3d::new();
        let s = sphere.add_mesh(sphere_lisse(128, 64));
        sphere.set_instance(s, Instance { color: [0.25, 0.45, 0.8, 1.0], ..Default::default() });
        sphere.set_instance_material(s, Material { roughness: 0.25, specular: 1.0, metallic: 0.0, transmission: 0.0, ior: 1.5, tint: 1.0 });
        // Un coffre ouvert vers le haut, interieur jaune brillant : eclaire
        // surtout en indirect (le cas des lucioles du robot de Bool3D).
        let mut coffre = View3d::new();
        let c = coffre.add_mesh(boite_ouverte(2.0, 1.8));
        coffre.set_instance(c, Instance { color: [0.95, 0.78, 0.12, 1.0], ..Default::default() });
        coffre.set_instance_material(c, Material { roughness: 0.35, specular: 1.0, metallic: 0.0, transmission: 0.0, ior: 1.5, tint: 1.0 });
        // Au fond, une bille tres brillante : les chemins diffus -> speculaire etroit -> soleil.
        let bille = coffre.add_mesh(sphere_lisse(64, 32));
        coffre.set_instance(bille, Instance { color: [0.8, 0.8, 0.8, 1.0], transform: (Mat4::from_translation(Vec3::new(0.3, -0.2, 0.0)) * Mat4::from_scale(Vec3::splat(0.45))).to_cols_array_2d(), ..Default::default() });
        coffre.set_instance_material(bille, Material { roughness: 0.05, specular: 1.0, metallic: 0.0, transmission: 0.0, ior: 1.5, tint: 1.0 });
        let rmse = |a: &Image, b: &Image| (a.rgba.iter().zip(&b.rgba).map(|(x, y)| (*x as f64 - *y as f64).powi(2)).sum::<f64>() / a.rgba.len() as f64).sqrt();
        // Les points isoles : plus clairs de 40 (sur 255) que le plus clair de leurs 8 voisins.
        let isoles = |i: &Image| {
            let (l, h) = (i.width as usize, i.height as usize);
            let y = |x: usize, z: usize| {
                let p = &i.rgba[4 * (z * l + x)..];
                (p[0] as i32 * 54 + p[1] as i32 * 183 + p[2] as i32 * 19) / 256
            };
            let mut n = 0;
            for z in 1..h - 1 {
                for x in 1..l - 1 {
                    let voisins = (0..9).filter(|k| *k != 4).map(|k| y(x + k % 3 - 1, z + k / 3 - 1)).max().unwrap();
                    if y(x, z) > voisins + 40 {
                        n += 1;
                    }
                }
            }
            n
        };
        let lire = |nom: &str| -> Option<Image> {
            let mut lecteur = png::Decoder::new(std::fs::File::open(dossier.join(nom)).ok()?).read_info().ok()?;
            let mut rgba = vec![0; lecteur.output_buffer_size()];
            let info = lecteur.next_frame(&mut rgba).ok()?;
            rgba.truncate(info.buffer_size());
            (info.color_type == png::ColorType::Rgba).then_some(Image { width: info.width, height: info.height, rgba })
        };
        for (nom, mut v) in [("bloc", bloc), ("sphere", sphere), ("coffre", coffre), ("miroir", scene_miroir()), ("vitre", scene_vitre())] {
            v.set_background_preset(BackgroundPreset::LightGrey);
            v.set_render_style(RenderStyle::RayTraced);
            v.set_view(StdView::Iso);
            let mut images = std::collections::HashMap::new();
            for (spp, debruite) in [(2048, false), (16, false), (64, false), (256, false), (16, true), (64, true), (256, true)] {
                v.set_raytrace_denoise(debruite);
                let debut = std::time::Instant::now();
                let i = v.render_with_samples(480, 360, None, spp).unwrap();
                let fichier = format!("{etiquette}_{nom}_{spp}{}.png", if debruite { "_debruite" } else { "" });
                i.save_png(dossier.join(&fichier)).unwrap();
                eprintln!("{fichier} en {:.0} ms, {} points isoles", debut.elapsed().as_secs_f64() * 1000.0, isoles(&i));
                images.insert((spp, debruite), i);
            }
            let reference = &images[&(2048, false)];
            for (spp, debruite) in [(16, false), (64, false), (256, false), (16, true), (64, true), (256, true)] {
                let suffixe = if debruite { "_debruite" } else { "" };
                let ici = rmse(&images[&(spp, debruite)], reference);
                match (lire(&format!("avant_{nom}_{spp}{suffixe}.png")), lire(&format!("avant_{nom}_2048.png"))) {
                    (Some(a), Some(ra)) if etiquette != "avant" => {
                        eprintln!("{nom} {spp:4}{suffixe:9} : ecart a la reference avant {:6.2}, apres {ici:6.2} (avant contre la reference apres : {:6.2})", rmse(&a, &ra), rmse(&a, reference))
                    }
                    _ => eprintln!("{nom} {spp:4}{suffixe:9} : ecart a la reference {ici:6.2}"),
                }
            }
            if etiquette != "avant"
                && let Some(ra) = lire(&format!("avant_{nom}_2048.png"))
            {
                eprintln!("{nom} : le biais, reference avant contre reference apres : {:.2}", rmse(&ra, reference));
            }
        }
    }

    /// Mesure (a la main) : l'ecart a une image de 2048 echantillons (brute),
    /// avec et sans debruiteur, selon le nombre d'echantillons ; images dans
    /// target/view3d-tests (debruite_8.png, brut_8.png, reference.png).
    #[test]
    #[ignore]
    fn mesure_du_debruiteur() {
        let mut v = View3d::new();
        let bloc = v.add_mesh(cube());
        v.set_instance(bloc, Instance { color: [0.9, 0.35, 0.2, 1.0], transform: Mat4::from_translation(Vec3::new(-1.6, 0.0, 1.0)).to_cols_array_2d(), ..Default::default() });
        v.set_instance_material(bloc, Material { roughness: 0.15, specular: 0.8, metallic: 0.0, transmission: 0.0, ior: 1.5, tint: 1.0 });
        let t = v.add_mesh(tube());
        v.set_instance(t, Instance { color: [0.3, 0.6, 0.9, 1.0], transform: Mat4::from_translation(Vec3::new(1.6, 0.0, 1.0)).to_cols_array_2d(), ..Default::default() });
        v.set_background_preset(BackgroundPreset::LightGrey);
        v.set_render_style(RenderStyle::RayTraced);
        v.set_view(StdView::Iso);
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        let (l, h) = (800, 600);
        v.set_raytrace_denoise(false);
        let reference = v.render_with_samples(l, h, None, 2048).unwrap();
        reference.save_png(dossier.join("reference.png")).unwrap();
        let rmse = |a: &Image| (a.rgba.iter().zip(&reference.rgba).map(|(x, y)| (*x as f64 - *y as f64).powi(2)).sum::<f64>() / a.rgba.len() as f64).sqrt();
        for spp in [1u32, 2, 4, 8, 16, 32, 64, 128, 256] {
            v.set_raytrace_denoise(false);
            let brut = v.render_with_samples(l, h, None, spp).unwrap();
            v.set_raytrace_denoise(true);
            let debruite = v.render_with_samples(l, h, None, spp).unwrap();
            if spp == 8 {
                brut.save_png(dossier.join("brut_8.png")).unwrap();
                debruite.save_png(dossier.join("debruite_8.png")).unwrap();
            }
            eprintln!("{spp:4} echantillons : brut {:6.2}, debruite {:6.2}", rmse(&brut), rmse(&debruite));
        }
    }

    /// Ombree : Lissee plus les ombres portees du soleil (sur le sol a z = 0
    /// et entre les pieces) ; un fantome ne porte pas d'ombre ; sans sol, le
    /// sol ne montre rien.
    #[test]
    fn rendu_ombre() {
        let mut v = View3d::new();
        let bloc = v.add_mesh(cube());
        v.set_instance(bloc, Instance { color: [0.9, 0.35, 0.2, 1.0], edges: true, transform: (Mat4::from_translation(Vec3::new(-1.6, 0.0, 2.0)) * Mat4::from_scale(Vec3::new(1.0, 1.0, 2.0))).to_cols_array_2d(), ..Default::default() });
        let t = v.add_mesh(tube());
        v.set_instance(t, Instance { color: [0.3, 0.6, 0.9, 1.0], transform: Mat4::from_translation(Vec3::new(1.6, 0.0, 1.0)).to_cols_array_2d(), ..Default::default() });
        v.set_background_preset(BackgroundPreset::LightGrey);
        v.set_view(StdView::Iso);
        let rendre = |v: &View3d| match v.render(480, 360, None) {
            Ok(i) => Some(i),
            Err(e) if e.contains("adaptateur") => None,
            Err(e) => panic!("{e}"),
        };
        let Some(lisse) = rendre(&v) else {
            eprintln!("pas de GPU, test du rendu saute");
            return;
        };
        v.set_render_style(RenderStyle::Shadowed);
        let image = rendre(&v).unwrap();
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        image.save_png(dossier.join("ombre.png")).unwrap();
        let differents = |a: &Image, b: &Image| a.rgba.chunks(4).zip(b.rgba.chunks(4)).filter(|(x, y)| x.iter().zip(y.iter()).any(|(p, q)| (*p as i32 - *q as i32).abs() > 20)).count();
        assert_eq!(rendre(&v).unwrap().rgba, image.rgba, "la meme image deux fois");
        let ombres = differents(&image, &lisse);
        assert!(ombres > 3000, "des ombres : {ombres} pixels");
        // Le fond la ou il n'y a rien.
        assert_eq!(image.pixel(3, 3), lisse.pixel(3, 3), "le fond");
        // Sans sol : moins de pixels changent (seulement sur les pieces).
        v.set_ground_shadows(false);
        let sans_sol = rendre(&v).unwrap();
        let sur_pieces = differents(&sans_sol, &lisse);
        assert!(sur_pieces > 200 && sur_pieces + 2000 < ombres, "sur les pieces : {sur_pieces}, en tout : {ombres}");
        v.set_ground_shadows(true);
        // Un fantome ne porte pas d'ombre : la sienne disparait du sol.
        let mut i = v.instance(t).unwrap();
        i.style = Style::Ghost(0.3);
        v.set_instance(t, i);
        let fantome = rendre(&v).unwrap();
        fantome.save_png(dossier.join("ombre_fantome.png")).unwrap();
        v.set_render_style(RenderStyle::Shaded);
        let fantome_lisse = rendre(&v).unwrap();
        v.set_render_style(RenderStyle::Shadowed);
        assert!(differents(&fantome, &fantome_lisse) + 1000 < ombres, "sans l'ombre du tube");
        i.style = Style::Solid;
        v.set_instance(t, i);
        v.render_sheet(512).unwrap().save_png(dossier.join("ombre_planche.png")).unwrap();
    }

    /// `RayTracedRt` (coeurs RT) donne l'image de `RayTraced` (le shader) :
    /// memes tirages, seul le parcours de la scene change. Scene simple, puis
    /// avec coupe (les candidats tries un a un), verre (ombres qui le
    /// traversent) et miroir. Ecart moyen par canal sous 1,5 sur 255, et
    /// pas plus de 2 % des pixels a plus de 24. Sans coeurs RT : saute.
    #[test]
    fn pathtracing_rt_comme_le_shader() {
        if !View3d::rt_cores_available() {
            eprintln!("pas de coeurs RT (Vulkan, ray query) : test saute");
            return;
        }
        let camera = Camera { target: [0.0, 0.0, 1.0], distance: 9.0, yaw: 25.0, pitch: 20.0, fov: 40.0, ortho: false };
        for (nom, coupe, verre) in [("simple", false, false), ("coupe, verre, miroir", true, true)] {
            let rendre = |style: RenderStyle| {
                let mut v = View3d::new();
                poser_cube(&mut v, [-1.5, 0.0, 1.0], [0.8; 3], ROUGE, MAT);
                poser_cube(&mut v, [1.2, 0.5, 0.9], [0.6, 0.6, 0.9], [0.3, 0.6, 0.9, 1.0], Material::default());
                if verre {
                    poser_cube(&mut v, [0.0, -1.2, 1.0], [0.9, 0.05, 1.0], [1.0; 4], VITRE);
                    poser_cube(&mut v, [0.0, 2.2, 1.0], [1.5, 0.05, 1.0], [0.9, 0.9, 0.9, 1.0], MIROIR);
                }
                if coupe {
                    v.set_section(Some(Plane { point: [0.0, 0.0, 1.2], normal: [0.0, 0.0, 1.0], cap_color: None }));
                }
                v.set_background_preset(BackgroundPreset::LightGrey);
                v.set_ground_shadows(true);
                v.set_render_style(style);
                v.set_raytrace_denoise(false);
                v.set_camera(camera);
                v.render_with_samples(320, 240, None, 32).unwrap()
            };
            let (a, b) = (rendre(RenderStyle::RayTraced), rendre(RenderStyle::RayTracedRt));
            if let Some(d) = std::env::var_os("RUSTUI_CAPTURE") {
                let d = std::path::PathBuf::from(d);
                a.save_png(d.join(format!("rt_shader_{}.png", nom.len()))).unwrap();
                b.save_png(d.join(format!("rt_coeurs_{}.png", nom.len()))).unwrap();
            }
            let (mut somme, mut loin) = (0u64, 0usize);
            for (p, q) in a.rgba.chunks_exact(4).zip(b.rgba.chunks_exact(4)) {
                let e = (0..3).map(|k| (p[k] as i32 - q[k] as i32).unsigned_abs()).max().unwrap_or(0);
                somme += (0..3).map(|k| (p[k] as i32 - q[k] as i32).unsigned_abs() as u64).sum::<u64>();
                loin += usize::from(e > 24);
            }
            let pixels = (a.width * a.height) as f64;
            let moyen = somme as f64 / (pixels * 3.0);
            let part = loin as f64 / pixels;
            eprintln!("{nom} : ecart moyen {moyen:.3} / 255, {:.2} % de pixels a plus de 24", part * 100.0);
            assert!(moyen < 1.5 && part < 0.02, "{nom} : ecart moyen {moyen:.3}, {:.2} % loin", part * 100.0);
        }
    }

    /// Banc (ignore ; `cargo test --release --features view3d -- --ignored
    /// --nocapture comparer_shader_et_coeurs_rt`) : `RayTraced` (parcours par
    /// le shader) contre `RayTracedRt` (coeurs RT), hors fenetre, en 1280 x 720.
    /// Pour chaque scene : la preparation (arbre sur le CPU ou BLAS sur la
    /// carte, jusqu'au premier echantillon), puis le temps d'un echantillon
    /// par pixel et le debit, et l'ecart entre les deux images.
    #[test]
    #[ignore]
    fn comparer_shader_et_coeurs_rt() {
        if !View3d::rt_cores_available() {
            eprintln!("pas de coeurs RT : banc saute");
            return;
        }
        let (l, h) = (1280u32, 720u32);
        let scene = |lourde: bool, style: RenderStyle| {
            let mut v = View3d::new();
            let n = if lourde { 8 } else { 1 };
            for k in 0..n {
                let id = v.add_mesh(sphere_250k());
                let (x, y) = ((k % 4) as f32 * 4.5 - 6.75, (k / 4) as f32 * 4.5 - 2.25 * (n / 4).min(1) as f32);
                let couleur = [0.3 + 0.08 * k as f32, 0.55, 0.85 - 0.08 * k as f32, 1.0];
                v.set_instance(id, Instance { color: couleur, transform: Mat4::from_translation(Vec3::new(x, y, 0.0)).to_cols_array_2d(), ..Default::default() });
                v.set_instance_material(id, Material { roughness: 0.35, ..Material::default() });
            }
            if lourde {
                poser_cube(&mut v, [0.0, -5.0, 1.5], [6.0, 0.05, 1.5], [1.0; 4], VITRE);
                poser_cube(&mut v, [0.0, 5.5, 2.0], [8.0, 0.05, 2.0], [0.9, 0.9, 0.9, 1.0], MIROIR);
                v.set_section(Some(Plane { point: [0.0, 0.0, 3.2], normal: [0.0, 0.0, 1.0], cap_color: None }));
            }
            v.set_background_preset(BackgroundPreset::LightGrey);
            v.set_ground_shadows(true);
            v.set_raytrace_denoise(false);
            v.set_render_style(style);
            v.set_view(StdView::Iso);
            v
        };
        // Le plus court de trois rendus (le cout fixe d'un rendu varie).
        let chrono = |v: &View3d, n: u32| {
            let mut meilleur = (f64::MAX, None);
            for _ in 0..3 {
                let t = std::time::Instant::now();
                let image = v.render_with_samples(l, h, None, n).unwrap();
                let ms = t.elapsed().as_secs_f64() * 1000.0;
                if ms < meilleur.0 {
                    meilleur = (ms, Some(image));
                }
            }
            (meilleur.0, meilleur.1.expect("un rendu"))
        };
        let premier = |v: &View3d| {
            let t = std::time::Instant::now();
            v.render_with_samples(l, h, None, 1).unwrap();
            t.elapsed().as_secs_f64() * 1000.0
        };
        eprintln!("coeurs RT : {}", crate::view3d::PontRt::materiel().map(|m| m.nom.clone()).unwrap_or_default());
        for (nom, lourde) in [("1 sphere de 250 000 triangles", false), ("8 spheres (2 M de triangles), verre, miroir, coupe", true)] {
            let mut images = vec![];
            for style in [RenderStyle::RayTraced, RenderStyle::RayTracedRt] {
                let v = scene(lourde, style);
                let premiere = premier(&v);
                let (une, _) = chrono(&v, 1);
                let (beaucoup, image) = chrono(&v, 257);
                let par = (beaucoup - une) / 256.0;
                eprintln!("{nom} | {:<18} | preparation {:7.0} ms | {:6.2} ms par echantillon | {:6.1} echantillons/s", format!("{style:?}"), premiere - une, par, 1000.0 / par);
                images.push(image);
            }
            let (a, b) = (&images[0], &images[1]);
            let ecart = a.rgba.iter().zip(&b.rgba).map(|(p, q)| (*p as i32 - *q as i32).unsigned_abs() as u64).sum::<u64>() as f64 / a.rgba.len() as f64;
            eprintln!("{nom} | ecart moyen entre les deux images : {ecart:.3} / 255");
            if let Some(d) = std::env::var_os("RUSTUI_CAPTURE") {
                let d = std::path::PathBuf::from(d);
                a.save_png(d.join(format!("banc_shader_{}.png", lourde as u8))).unwrap();
                b.save_png(d.join(format!("banc_rt_{}.png", lourde as u8))).unwrap();
            }
        }
    }

    /// Le polygone du plan de coupe dessine : la ou le plan traverse la boite
    /// des maillages coupes (elargie de 2 %), dans l'ordre ; rien a cote.
    #[test]
    fn polygone_du_plan_de_coupe() {
        let mut v = View3d::new();
        assert!(v.polygone_de_coupe().is_none(), "sans coupe");
        v.add_mesh(cube());
        // Un repere hors coupe loin du cube ne compte pas.
        let loin = v.add_mesh(cube());
        v.set_instance(loin, Instance { transform: Mat4::from_translation(Vec3::new(50.0, 0.0, 0.0)).to_cols_array_2d(), ignore_section: true, ..Default::default() });
        let m = 1.0 + 0.02 * (2.0 * 3f32.sqrt());
        v.set_section(Some(Plane { point: [0.0, 0.0, 0.5], normal: [0.0, 0.0, 1.0], cap_color: None }));
        let p = v.polygone_de_coupe().expect("un carre");
        assert_eq!(p.len(), 4, "{p:?}");
        for q in &p {
            assert!((q.z - 0.5).abs() < 1e-5 && (q.x.abs() - m).abs() < 1e-4 && (q.y.abs() - m).abs() < 1e-4, "{q:?}");
        }
        // Les sommets se suivent : deux voisins different d'une seule coordonnee.
        for k in 0..4 {
            let (a, b) = (p[k], p[(k + 1) % 4]);
            assert!((a.x - b.x).abs() < 1e-4 || (a.y - b.y).abs() < 1e-4, "{p:?}");
        }
        // En travers de la diagonale : un hexagone.
        v.set_section(Some(Plane { point: [0.0; 3], normal: [1.0, 1.0, 1.0], cap_color: None }));
        assert_eq!(v.polygone_de_coupe().map(|p| p.len()), Some(6));
        // A cote de la boite : rien.
        v.set_section(Some(Plane { point: [0.0, 0.0, 3.0], normal: [0.0, 0.0, 1.0], cap_color: None }));
        assert!(v.polygone_de_coupe().is_none());
    }

    /// Le plan de coupe dessine (`set_section_visible`), perpendiculaire a la
    /// camera comme dans Bool3D : un voile de sa couleur sur la coupe, dans
    /// tous les styles ; rien ailleurs ; bounds ne change pas ; un maillage
    /// hors coupe devant lui le cache.
    #[test]
    fn plan_de_coupe_visible() {
        let mut v = View3d::new();
        let bloc = v.add_mesh(cube());
        v.set_instance(bloc, Instance { color: [0.85, 0.15, 0.1, 1.0], ..Default::default() });
        v.show_axes(false);
        v.show_grid(None);
        v.set_background([0.1, 0.1, 0.1, 1.0]);
        v.set_view(StdView::Iso);
        let vers_l_oeil = -v.camera.avant();
        v.set_section(Some(Plane { point: [0.0; 3], normal: vers_l_oeil.into(), cap_color: None }));
        if v.render(64, 48, None).is_err() {
            eprintln!("pas de GPU, test du rendu saute");
            return;
        }
        let dossier = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("target/view3d-tests");
        let (l, h) = (320u32, 240u32);
        let bornes = v.bounds();
        let froid = |p: [u8; 4]| p[1] as i32 + p[2] as i32 - 2 * p[0] as i32;
        for style in [RenderStyle::Shaded, RenderStyle::Shadowed, RenderStyle::Sketch, RenderStyle::RayTraced] {
            v.set_render_style(style);
            let rendre = |v: &View3d| v.render_with_samples(l, h, None, 16).unwrap();
            v.set_section_visible(None);
            let sans = rendre(&v);
            sans.save_png(dossier.join(format!("plan_de_coupe_{style:?}_sans.png"))).unwrap();
            v.set_section_visible(Some([0.0, 0.8, 1.0, 0.4]));
            assert_eq!(v.section_visible(), Some([0.0, 0.8, 1.0, 0.4]));
            let avec = rendre(&v);
            avec.save_png(dossier.join(format!("plan_de_coupe_{style:?}.png"))).unwrap();
            assert_eq!(v.bounds(), bornes, "{style:?} : hors de bounds");
            let (a, b) = (sans.pixel(l / 2, h / 2), avec.pixel(l / 2, h / 2));
            assert!(froid(b) > froid(a) + 40, "{style:?} : le voile bleu-vert au centre : {a:?} -> {b:?}");
            assert_eq!(sans.pixel(2, 2), avec.pixel(2, 2), "{style:?} : le coin ne change pas");
            let changes = (0..h).flat_map(|y| (0..l).map(move |x| (x, y))).filter(|&(x, y)| sans.pixel(x, y) != avec.pixel(x, y)).count();
            assert!(changes > 2000 && changes < (l * h) as usize / 2, "{style:?} : {changes} pixels changent");
        }
        // Devant le plan, un petit cube hors coupe le cache.
        v.set_render_style(RenderStyle::Shaded);
        let devant = v.add_mesh(cube());
        let pose = Mat4::from_translation(vers_l_oeil * 1.5) * Mat4::from_scale(Vec3::splat(0.25));
        v.set_instance(devant, Instance { transform: pose.to_cols_array_2d(), color: [0.9, 0.9, 0.2, 1.0], ignore_section: true, ..Default::default() });
        v.set_section_visible(None);
        let sans = v.render(l, h, None).unwrap();
        v.set_section_visible(Some([0.0, 0.8, 1.0, 0.4]));
        let avec = v.render(l, h, None).unwrap();
        assert_eq!(sans.pixel(l / 2, h / 2), avec.pixel(l / 2, h / 2), "le cube devant cache le plan");
    }
}
