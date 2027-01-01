//! Le dessin d'une `View3d` sur le GPU, le meme a l'ecran (dans le widget
//! `shader` d'iced) et hors fenetre (`View3d::render`, son propre peripherique).
//!
//! Passes, dans une seule passe de rendu : faces opaques, puis traits (aretes,
//! couche libre, axes, grille), puis faces translucides de la plus lointaine a
//! la plus proche (sans ecrire la profondeur). Une future extension (voxels de
//! ThermoSim) se placera entre les opaques et les translucides, avec le groupe
//! 0 du shader et `DEPTH_FORMAT` ; la profondeur est en Z inverse (1 tout
//! pres, 0 au loin, effacee a 0, comparaison `GreaterEqual`).
//!
//! Pieges deja payes par ThermoSim, evites ici : le format de la cible vient
//! d'iced (jamais ecrit en dur) ; la couleur est chargee (`LoadOp::Load`) ; le
//! viewport est la place du widget en pixels physiques et le rognage
//! (`clip_bounds`) passe par le scissor, pas par le viewport ; un tampon ne
//! depasse pas 128 Mo (les gros maillages sont decoupes).

#[cfg(feature = "view3d")]
use std::collections::HashMap;
#[cfg(feature = "view3d")]
use std::sync::{Arc, Mutex, OnceLock};

#[cfg(feature = "view3d")]
use glam::{Mat3, Mat4, Vec3};
#[cfg(feature = "view3d")]
use iced::wgpu;
#[cfg(feature = "view3d")]
use wgpu::util::DeviceExt;

#[cfg(feature = "view3d")]
use super::{AxesStyle, Camera, Geometrie, Image, Maillage, MarkerShape, MeshId, OverlayLine, OverlayStyle, Style, View3d};
#[cfg(feature = "view3d")]
import { surveiller } from "./perte.rsc";
#[cfg(feature = "view3d")]
import { aretes_choisies, voisinages, Genre, Voisinage } from "./surbrillance.rsc";

/// Format de la profondeur (une extension y accorde son pipeline). Z inverse :
/// 1 tout pres, 0 au loin ; comparer avec `GreaterEqual`.
#[cfg(feature = "view3d")]
pub const DEPTH_FORMAT: wgpu::TextureFormat = wgpu::TextureFormat::Depth32Float;

/// Les faces opaques reculent selon leur pente (la technique des lignes
/// cachees) : une face vue de face presque pas (`constant`, quelques ulp du
/// flottant), une face rasante davantage, juste assez pour que ses propres
/// aretes, dessinees sans decalage, passent devant elle sans clignoter (un
/// pixel d'une ligne est a au plus un demi-pixel du trait). Une arete sous une
/// face est cachee des qu'elle est plus loin que ce recul : bien moins d'un
/// millimetre a 2 m vue de face, 1,5 pixel de pente de biais. Negatif : Z
/// inverse (1 tout pres). Les traits (aretes, couche libre, traits par-dessus)
/// ne sont plus avances vers l'oeil.
#[cfg(feature = "view3d")]
const RECUL_FACES: wgpu::DepthBiasState = wgpu::DepthBiasState { constant: -16, slope_scale: -1.5, clamp: 0.0 };

/// Les faces translucides (Ghost) reculent moitie moins : devant l'opaque sur
/// lequel elles sont posees, derriere leurs propres aretes.
#[cfg(feature = "view3d")]
const RECUL_TRANSLUCIDES: wgpu::DepthBiasState = wgpu::DepthBiasState { constant: -8, slope_scale: -0.75, clamp: 0.0 };

/// Fil de fer polygonal : deux triangles voisins sont du meme plan si leurs
/// normales font moins d'environ 0,25 degre.
#[cfg(feature = "view3d")]
const COPLANAIRES: f32 = 1.0 - 1e-5;

/// Taille maximale d'un tampon (la limite courante est 256 Mo).
#[cfg(feature = "view3d")]
const LIMITE: usize = 128 << 20;

/// Les preparations d'avance de pieces cachees (`View3d::set_preload`) en
/// cours a la fois, par vue (faces et aretes ensemble ; arbres du rendu a part).
#[cfg(feature = "view3d")]
pub(crate) const PRECHARGES: usize = 3;

/// Format des images hors fenetre.
#[cfg(feature = "view3d")]
const FORMAT_IMAGE: wgpu::TextureFormat = wgpu::TextureFormat::Rgba8UnormSrgb;

#[cfg(feature = "view3d")]
const SHADER: &str = include_str!(concat!(env!("CARGO_MANIFEST_DIR"), "/src/view3d/view3d.wgsl"));

#[cfg(feature = "view3d")]
#[repr(C)]
#[derive(Clone, Copy, bytemuck::Pod, bytemuck::Zeroable)]
struct Uniforme {
    view_proj: [[f32; 4]; 4],
    eye: [f32; 4],
    forward: [f32; 4],
    lumiere: [f32; 4],
    section: [f32; 4],
    cap: [f32; 4],
    flags: [f32; 4],
    // La place en pixels physiques (largeur, hauteur), et l'echelle (pixels physiques par pixel logique).
    taille: [f32; 4],
    // Ajouts en fin (une extension qui declare le debut le lit toujours).
    inv_view_proj: [[f32; 4]; 4],
    // Croquis : actif, lavis, ecart des hachures (pixels), pas du tremblement.
    croquis: [f32; 4],
    // Le coin de la place dans la cible (pixels physiques) ; z : densite du croquis.
    origine: [f32; 4],
    // Ombree : la vue du soleil, les ombres, le sol, le soleil.
    vue_soleil: [[f32; 4]; 4],
    ombres: [f32; 4],
    sol: [f32; 4],
    soleil: [f32; 4],
    // La face de coupe : son opacite (`set_section_cap_opacity`).
    remplissage: [f32; 4],
}

/// Cote de la carte des ombres (texels).
#[cfg(feature = "view3d")]
const CARTE: u32 = 2048;

/// La carte des ombres du rendu Ombree (une seule, partagee par les vues :
/// chacune la refait juste avant sa passe) et le groupe qui la lit.
#[cfg(feature = "view3d")]
struct Ombres {
    _texture: wgpu::Texture,
    vue: wgpu::TextureView,
    groupe: wgpu::BindGroup,
}

/// Format des normales du rendu croquis.
#[cfg(feature = "view3d")]
const FORMAT_NORMALES: wgpu::TextureFormat = wgpu::TextureFormat::Rgba8Unorm;

/// La couche des fantomes du croquis (a la taille de la profondeur) : couleur
/// lineaire et opacite, normales, profondeur propre ; et le groupe qui les
/// donne a la passe qui la pose sur l'image.
#[cfg(feature = "view3d")]
struct Fantomes {
    _textures: [wgpu::Texture; 3],
    couleur: wgpu::TextureView,
    normales: wgpu::TextureView,
    profondeur: wgpu::TextureView,
    groupe: wgpu::BindGroup,
}

/// Format de la couleur de la couche des fantomes (lineaire, avec l'opacite).
#[cfg(feature = "view3d")]
const FORMAT_FANTOMES: wgpu::TextureFormat = wgpu::TextureFormat::Rgba16Float;

/// Les normales du rendu croquis (a la taille de la profondeur) et le groupe
/// qui les donne, avec la profondeur, a la passe des contours.
#[cfg(feature = "view3d")]
struct Croquis {
    _normales: wgpu::Texture,
    vue: wgpu::TextureView,
    groupe: wgpu::BindGroup,
}

#[cfg(feature = "view3d")]
#[repr(C)]
#[derive(Clone, Copy, bytemuck::Pod, bytemuck::Zeroable)]
struct InstanceGpu {
    modele: [[f32; 4]; 4],
    normale: [[f32; 4]; 3],
    teinte: [f32; 4],
    params: [f32; 4],
}

#[cfg(feature = "view3d")]
#[repr(C)]
#[derive(Clone, Copy, bytemuck::Pod, bytemuck::Zeroable)]
struct Sommet {
    position: [f32; 3],
    normale: [f32; 3],
}

#[cfg(feature = "view3d")]
#[repr(C)]
#[derive(Clone, Copy, bytemuck::Pod, bytemuck::Zeroable)]
struct SommetDessus {
    position: [f32; 3],
    // L'autre bout du segment (pour la direction a l'ecran du pointille).
    autre: [f32; 3],
    couleur: [f32; 4],
    // y : 1 pointille, 2 pointille seulement la ou il est cache.
    params: [f32; 4],
}

#[cfg(feature = "view3d")]
#[repr(C)]
#[derive(Clone, Copy, bytemuck::Pod, bytemuck::Zeroable)]
struct SommetRepere {
    centre: [f32; 3],
    // Le coin du carre (-1 ou 1).
    coin: [f32; 2],
    couleur: [f32; 4],
    // Taille (pixels logiques), rond, devant tout.
    params: [f32; 4],
}

#[cfg(feature = "view3d")]
#[repr(C)]
#[derive(Clone, Copy, bytemuck::Pod, bytemuck::Zeroable)]
struct SommetTrait {
    position: [f32; 3],
    couleur: [f32; 4],
}

/// D'ou viennent les sommets d'un morceau.
#[cfg(feature = "view3d")]
enum Sources {
    /// Les sommets du maillage, tels quels (un seul morceau).
    Identite,
    /// Trois sommets par triangle (normales plates).
    Deplie,
    /// Les sommets utilises par le morceau (`sources`), et ses coins renumerotes.
    Table(Vec<u32>, Vec<u32>),
}

/// D'ou viennent les sommets d'un morceau, pour son fil de fer (prepare hors
/// du fil de l'interface : les coins renumerotes sont copies).
#[cfg(feature = "view3d")]
enum SourceFil {
    Identite,
    Deplie,
    Table(Vec<u32>),
}

#[cfg(feature = "view3d")]
impl SourceFil {
    fn de(sources: &Sources) -> Self {
        match sources {
            Sources::Identite => SourceFil::Identite,
            Sources::Deplie => SourceFil::Deplie,
            Sources::Table(_, coins) => SourceFil::Table(coins.clone()),
        }
    }
}

/// Une suite de triangles `t0..t1`, avec ses tampons.
#[cfg(feature = "view3d")]
struct Morceau {
    t0: usize,
    t1: usize,
    sources: Sources,
    sommets: wgpu::Buffer,
    couleurs: wgpu::Buffer,
    opaques: Option<(wgpu::Buffer, u32)>,
    translucides: Option<(wgpu::Buffer, u32)>,
}

#[cfg(feature = "view3d")]
struct Aretes {
    tampon: wgpu::Buffer,
    /// Sommets des aretes vives (en tete du tampon), puis de toutes.
    vives: u32,
    toutes: u32,
}

#[cfg(feature = "view3d")]
struct MaillageGpu {
    version: u64,
    version_couleurs: u64,
    morceaux: Vec<Morceau>,
    aretes: Option<Aretes>,
    /// Le fil de fer, par morceau : ses indices de segments (en tampons d'au
    /// plus `LIMITE`), dans les sommets du morceau.
    fil: Option<Vec<Vec<(wgpu::Buffer, u32)>>>,
    vu: u64,
    /// La surbrillance par identifiants (`set_id_highlight`), si elle le touche.
    surlignes: Option<Surlignes>,
}

/// Les triangles surlignes d'un maillage (`set_id_highlight`) : leurs coins
/// par morceau (dans les sommets du morceau), puis, une fois les voisinages
/// prets, les aretes et le fil de fer de la partie choisie.
#[cfg(feature = "view3d")]
struct Surlignes {
    /// (version de la surbrillance, du maillage, de ses identifiants).
    cle: (u64, u64, u64),
    faces: Vec<Option<(wgpu::Buffer, u32)>>,
    aretes: Option<Aretes>,
    /// `Some(None)` : calcule, vide.
    fil: Option<Option<(wgpu::Buffer, u32)>>,
}

/// Les aretes d'un maillage et leurs faces (`voisinages`), partagees.
#[cfg(feature = "view3d")]
type Voisins = Arc<Vec<Voisinage>>;

/// Les aretes que dessine un `Appel::Aretes`.
#[cfg(feature = "view3d")]
#[derive(Clone, Copy, PartialEq)]
enum ListeAretes {
    /// Celles du maillage.
    Maillage,
    /// Celles de sa partie surlignee.
    Surlignes,
    /// Le fil de fer de sa partie surlignee.
    FilSurligne,
}

#[cfg(feature = "view3d")]
#[derive(Clone)]
enum Appel {
    /// `croquis` : avec le pipeline des faces du croquis (deux cibles) ;
    /// `profondeur` : la profondeur seule (rendu : l'image vient du traceur) ;
    /// `ombree` : avec les ombres portees (rendu Ombree).
    /// `surlignes` : les triangles surlignes du morceau (`set_id_highlight`),
    /// a la place de ses opaques ou translucides.
    Faces { maillage: (u64, MeshId), morceau: usize, translucides: bool, passe_translucide: bool, croquis: bool, profondeur: bool, ombree: bool, instance: u32, surlignes: bool },
    /// Le sol qui recoit les ombres (rendu Ombree).
    Sol,
    Aretes { maillage: (u64, MeshId), sommets: u32, instance: u32, liste: ListeAretes },
    /// Le fil de fer du morceau `morceau`.
    Fil { maillage: (u64, MeshId), morceau: usize, instance: u32 },
    Traits { premier: u32, sommets: u32, instance: u32 },
    Reperes { sommets: u32 },
    /// Traits par-dessus, avec le pipeline `dessus[pipeline]`.
    Dessus { pipeline: usize, premier: u32, sommets: u32 },
}

/// Ce qu'il faut pour dessiner une vue : uniforme, instances, traits, appels.
#[cfg(feature = "view3d")]
struct Cible {
    uniforme: wgpu::Buffer,
    groupe: wgpu::BindGroup,
    instances: Option<wgpu::Buffer>,
    traits: Option<wgpu::Buffer>,
    reperes: Option<wgpu::Buffer>,
    dessus: Option<wgpu::Buffer>,
    appels: Vec<Appel>,
    /// Rendu croquis : les faces opaques (premiere passe, avec les
    /// normales), avant les contours puis `appels`.
    croquis: Option<Vec<Appel>>,
    /// Rendu (lancer de rayons) : les faces opaques, pour la profondeur
    /// seule, avant `appels` (par-dessus l'image du traceur).
    rendu: Option<Vec<Appel>>,
    /// Rendu Ombree : les faces qui portent ombre, dessinees dans la carte
    /// des ombres avant la passe.
    ombres: Option<Vec<Appel>>,
    /// Croquis avec des fantomes : leurs faces (dans la couche a part), les
    /// traits a redessiner la ou ils sont devant elle, puis ce qui se pose
    /// par-dessus (traits par-dessus, reperes) ; `appels` n'a alors que ce
    /// qui passe avant la couche (traits, translucides).
    fantomes: Option<(Vec<Appel>, Vec<Appel>, Vec<Appel>)>,
    /// Ou dessiner, en pixels physiques (x, y, largeur, hauteur).
    viewport: [f32; 4],
    /// Le rendu vient des coeurs RT (`PontRt`), pas de `traceur`.
    par_pont: bool,
    vu: u64,
}

/// Le peripherique du rendu hors fenetre, cree au premier `View3d::render`.
#[cfg(feature = "view3d")]
type Materiel = Mutex<(wgpu::Device, wgpu::Queue, Gpu)>;
#[cfg(feature = "view3d")]
static MATERIEL: OnceLock<Result<Materiel, String>> = OnceLock::new();

#[cfg(feature = "view3d")]
pub(crate) class Gpu {
    srgb: bool,
    format: wgpu::TextureFormat,
    /// Les coeurs RT (`RenderStyle::RayTracedRt`) : ouvert a la premiere
    /// vue qui les demande ; `Some(None)` : pas de coeurs RT ici.
    pont: Option<Option<super::PontRt>>,
    disposition: wgpu::BindGroupLayout,
    faces: wgpu::RenderPipeline,
    translucides: wgpu::RenderPipeline,
    traits: wgpu::RenderPipeline,
    /// Le fil de fer : les cotes des triangles, lus dans les tampons des faces.
    fil: wgpu::RenderPipeline,
    reperes: wgpu::RenderPipeline,
    // Traits par-dessus : toujours, la part visible, la part cachee (en pointille).
    dessus: [wgpu::RenderPipeline; 6],
    maillages: HashMap<(u64, MeshId), MaillageGpu>,
    /// Les vues deja dessinees ici, pour rendre ce qui est aux detruites.
    vies: super::Vies,
    cibles: HashMap<u64, Cible>,
    profondeur: Option<(wgpu::Texture, wgpu::TextureView)>,
    image: u64,
    faces_croquis: wgpu::RenderPipeline,
    contours: wgpu::RenderPipeline,
    disposition_croquis: wgpu::BindGroupLayout,
    textures_croquis: Option<Croquis>,
    faces_fantomes: wgpu::RenderPipeline,
    pose_fantomes: wgpu::RenderPipeline,
    traits_devant: wgpu::RenderPipeline,
    disposition_fantomes: wgpu::BindGroupLayout,
    textures_fantomes: Option<Fantomes>,
    profondeur_seule: wgpu::RenderPipeline,
    traceur: Option<super::Traceur>,
    /// Les preparations en cours hors du fil de l'interface : faces, aretes.
    atelier_faces: super::Atelier<(u64, MeshId), MaillageCpu>,
    atelier_aretes: super::Atelier<(u64, MeshId), (Vec<SommetTrait>, u32)>,
    /// Les segments du fil de fer, par morceau.
    atelier_fils: super::Atelier<(u64, MeshId), Vec<Vec<u32>>>,
    /// Les aretes et leurs faces, pour la surbrillance par identifiants
    /// (calculees au premier besoin, gardees tant que la geometrie ne change pas).
    atelier_voisins: super::Atelier<(u64, MeshId), Voisins>,
    voisins: HashMap<(u64, MeshId), (u64, Voisins)>,
    /// Le GPU du rendu hors fenetre (son accumulation ne s'affiche pas).
    hors_ecran: bool,
    /// Les triangles dessines par la derniere `passe` (ombres comprises),
    /// pour le chronometre de l'interface.
    pub(crate) triangles: std::sync::atomic::AtomicU64,
    ombre: wgpu::RenderPipeline,
    faces_ombrees: wgpu::RenderPipeline,
    sol: wgpu::RenderPipeline,
    ombres: Ombres,

    pub(crate) fn new(device: &wgpu::Device, format: wgpu::TextureFormat) -> Self {
        let module = device.create_shader_module(wgpu::ShaderModuleDescriptor { label: Some("view3d"), source: wgpu::ShaderSource::Wgsl(SHADER.into()) });
        let disposition = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("view3d frame"),
            entries: &[wgpu::BindGroupLayoutEntry {
                binding: 0,
                visibility: wgpu::ShaderStages::VERTEX_FRAGMENT,
                ty: wgpu::BindingType::Buffer { ty: wgpu::BufferBindingType::Uniform, has_dynamic_offset: false, min_binding_size: None },
                count: None,
            }],
        });
        let agencement = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor { label: Some("view3d"), bind_group_layouts: &[&disposition], push_constant_ranges: &[] });

        const SOMMET: [wgpu::VertexAttribute; 2] = wgpu::vertex_attr_array![0 => Float32x3, 1 => Float32x3];
        const COULEUR: [wgpu::VertexAttribute; 1] = wgpu::vertex_attr_array![2 => Float32x4];
        const TRAIT: [wgpu::VertexAttribute; 2] = wgpu::vertex_attr_array![0 => Float32x3, 1 => Float32x4];
        const REPERE: [wgpu::VertexAttribute; 4] = wgpu::vertex_attr_array![0 => Float32x3, 1 => Float32x2, 2 => Float32x4, 3 => Float32x4];
        const INSTANCE: [wgpu::VertexAttribute; 9] = wgpu::vertex_attr_array![
            3 => Float32x4, 4 => Float32x4, 5 => Float32x4, 6 => Float32x4,
            7 => Float32x4, 8 => Float32x4, 9 => Float32x4, 10 => Float32x4, 11 => Float32x4
        ];
        let tampon = |taille: usize, pas: wgpu::VertexStepMode, attributs: &'static [wgpu::VertexAttribute]| wgpu::VertexBufferLayout {
            array_stride: taille as wgpu::BufferAddress,
            step_mode: pas,
            attributes: attributs,
        };
        let instance = tampon(std::mem::size_of::<InstanceGpu>(), wgpu::VertexStepMode::Instance, &INSTANCE);
        let faces_tampons = [
            tampon(std::mem::size_of::<Sommet>(), wgpu::VertexStepMode::Vertex, &SOMMET),
            tampon(16, wgpu::VertexStepMode::Vertex, &COULEUR),
            instance.clone(),
        ];
        let traits_tampons = [tampon(std::mem::size_of::<SommetTrait>(), wgpu::VertexStepMode::Vertex, &TRAIT), instance];

        let pipeline = |nom: &str, vs: &str, fs: &str, tampons: &[wgpu::VertexBufferLayout], topologie: wgpu::PrimitiveTopology, ecrit: bool, comparaison: wgpu::CompareFunction, biais: wgpu::DepthBiasState| {
            device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
                label: Some(nom),
                layout: Some(&agencement),
                vertex: wgpu::VertexState { module: &module, entry_point: Some(vs), compilation_options: Default::default(), buffers: tampons },
                primitive: wgpu::PrimitiveState { topology: topologie, front_face: wgpu::FrontFace::Ccw, cull_mode: None, ..Default::default() },
                depth_stencil: Some(wgpu::DepthStencilState {
                    format: DEPTH_FORMAT,
                    depth_write_enabled: ecrit,
                    depth_compare: comparaison,
                    stencil: Default::default(),
                    bias: biais,
                }),
                multisample: wgpu::MultisampleState::default(),
                fragment: Some(wgpu::FragmentState {
                    module: &module,
                    entry_point: Some(fs), compilation_options: Default::default(),
                    targets: &[Some(wgpu::ColorTargetState { format, blend: Some(wgpu::BlendState::ALPHA_BLENDING), write_mask: wgpu::ColorWrites::ALL })],
                }),
                multiview: None,
                cache: None,
            })
        };
        let sans_biais = wgpu::DepthBiasState::default();
        let faces = pipeline("view3d faces", "vs_face", "fs_face", &faces_tampons, wgpu::PrimitiveTopology::TriangleList, true, wgpu::CompareFunction::GreaterEqual, RECUL_FACES);
        // Les translucides (Ghost) gagnent contre l'opaque sur lequel ils sont
        // poses et perdent contre les traits : ils reculent moitie moins que lui.
        let translucides = pipeline("view3d translucides", "vs_face_translucide", "fs_face", &faces_tampons, wgpu::PrimitiveTopology::TriangleList, false, wgpu::CompareFunction::GreaterEqual, RECUL_TRANSLUCIDES);
        let traits = pipeline("view3d traits", "vs_trait", "fs_trait", &traits_tampons, wgpu::PrimitiveTopology::LineList, true, wgpu::CompareFunction::GreaterEqual, sans_biais);
        // Le fil de fer : chaque cote est dessine deux fois (une par triangle) ;
        // `Greater` ne garde que le premier (un fantome n'est pas plus opaque
        // sur ses cotes partages).
        let fil = pipeline("view3d fil de fer", "vs_fil", "fs_trait", &faces_tampons, wgpu::PrimitiveTopology::LineList, true, wgpu::CompareFunction::Greater, sans_biais);
        let reperes_tampons = [tampon(std::mem::size_of::<SommetRepere>(), wgpu::VertexStepMode::Vertex, &REPERE)];
        let reperes = pipeline("view3d reperes", "vs_repere", "fs_repere", &reperes_tampons, wgpu::PrimitiveTopology::TriangleList, false, wgpu::CompareFunction::GreaterEqual, sans_biais);
        const DESSUS: [wgpu::VertexAttribute; 4] = wgpu::vertex_attr_array![0 => Float32x3, 1 => Float32x3, 2 => Float32x4, 3 => Float32x4];
        let dessus_tampons = [tampon(std::mem::size_of::<SommetDessus>(), wgpu::VertexStepMode::Vertex, &DESSUS)];
        // 0 a 2 : traits fins (LineList) ; 3 a 5 : epais (deux triangles par segment).
        let dessus = |nom: &str, vs: &str, fs: &str, topologie, comparaison| pipeline(nom, vs, fs, &dessus_tampons, topologie, false, comparaison, sans_biais);
        let (ligne, triangles) = (wgpu::PrimitiveTopology::LineList, wgpu::PrimitiveTopology::TriangleList);
        let dessus = [
            dessus("view3d dessus", "vs_dessus", "fs_dessus", ligne, wgpu::CompareFunction::Always),
            dessus("view3d dessus visible", "vs_dessus", "fs_dessus", ligne, wgpu::CompareFunction::GreaterEqual),
            dessus("view3d dessus cache", "vs_dessus", "fs_dessus_cache", ligne, wgpu::CompareFunction::Less),
            dessus("view3d dessus epais", "vs_dessus_epais", "fs_dessus", triangles, wgpu::CompareFunction::Always),
            dessus("view3d dessus epais visible", "vs_dessus_epais", "fs_dessus", triangles, wgpu::CompareFunction::GreaterEqual),
            dessus("view3d dessus epais cache", "vs_dessus_epais", "fs_dessus_cache", triangles, wgpu::CompareFunction::Less),
        ];
        // Le croquis : les faces opaques avec une seconde cible (les normales),
        // puis les contours en plein ecran (profondeur et normales lues).
        let faces_croquis = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("view3d faces croquis"),
            layout: Some(&agencement),
            vertex: wgpu::VertexState { module: &module, entry_point: Some("vs_face"), compilation_options: Default::default(), buffers: &faces_tampons },
            primitive: wgpu::PrimitiveState { topology: wgpu::PrimitiveTopology::TriangleList, front_face: wgpu::FrontFace::Ccw, cull_mode: None, ..Default::default() },
            depth_stencil: Some(wgpu::DepthStencilState {
                format: DEPTH_FORMAT,
                depth_write_enabled: true,
                depth_compare: wgpu::CompareFunction::GreaterEqual,
                stencil: Default::default(),
                bias: RECUL_FACES,
            }),
            multisample: wgpu::MultisampleState::default(),
            fragment: Some(wgpu::FragmentState {
                module: &module,
                entry_point: Some("fs_face_croquis"), compilation_options: Default::default(),
                targets: &[
                    Some(wgpu::ColorTargetState { format, blend: Some(wgpu::BlendState::ALPHA_BLENDING), write_mask: wgpu::ColorWrites::ALL }),
                    Some(wgpu::ColorTargetState { format: FORMAT_NORMALES, blend: None, write_mask: wgpu::ColorWrites::ALL }),
                ],
            }),
            multiview: None,
            cache: None,
        });
        // Le rendu : la profondeur des faces opaques, sans couleur (l'image vient du traceur).
        let profondeur_seule = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("view3d profondeur seule"),
            layout: Some(&agencement),
            vertex: wgpu::VertexState { module: &module, entry_point: Some("vs_face"), compilation_options: Default::default(), buffers: &faces_tampons },
            primitive: wgpu::PrimitiveState { topology: wgpu::PrimitiveTopology::TriangleList, front_face: wgpu::FrontFace::Ccw, cull_mode: None, ..Default::default() },
            depth_stencil: Some(wgpu::DepthStencilState {
                format: DEPTH_FORMAT,
                depth_write_enabled: true,
                depth_compare: wgpu::CompareFunction::GreaterEqual,
                stencil: Default::default(),
                bias: RECUL_FACES,
            }),
            multisample: wgpu::MultisampleState::default(),
            fragment: Some(wgpu::FragmentState {
                module: &module,
                entry_point: Some("fs_face"), compilation_options: Default::default(),
                targets: &[Some(wgpu::ColorTargetState { format, blend: None, write_mask: wgpu::ColorWrites::empty() })],
            }),
            multiview: None,
            cache: None,
        });
        let disposition_croquis = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("view3d croquis"),
            entries: &[
                wgpu::BindGroupLayoutEntry {
                    binding: 0,
                    visibility: wgpu::ShaderStages::FRAGMENT,
                    ty: wgpu::BindingType::Texture { sample_type: wgpu::TextureSampleType::Depth, view_dimension: wgpu::TextureViewDimension::D2, multisampled: false },
                    count: None,
                },
                wgpu::BindGroupLayoutEntry {
                    binding: 1,
                    visibility: wgpu::ShaderStages::FRAGMENT,
                    ty: wgpu::BindingType::Texture { sample_type: wgpu::TextureSampleType::Float { filterable: false }, view_dimension: wgpu::TextureViewDimension::D2, multisampled: false },
                    count: None,
                },
            ],
        });
        let agencement_contours = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor { label: Some("view3d contours"), bind_group_layouts: &[&disposition, &disposition_croquis], push_constant_ranges: &[] });
        let contours = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("view3d contours"),
            layout: Some(&agencement_contours),
            vertex: wgpu::VertexState { module: &module, entry_point: Some("vs_plein"), compilation_options: Default::default(), buffers: &[] },
            primitive: wgpu::PrimitiveState::default(),
            depth_stencil: None,
            multisample: wgpu::MultisampleState::default(),
            fragment: Some(wgpu::FragmentState {
                module: &module,
                entry_point: Some("fs_contours"), compilation_options: Default::default(),
                targets: &[Some(wgpu::ColorTargetState { format, blend: Some(wgpu::BlendState::ALPHA_BLENDING), write_mask: wgpu::ColorWrites::ALL })],
            }),
            multiview: None,
            cache: None,
        });
        // Les fantomes du croquis : leurs faces dans une couche a part (couleur,
        // normales, profondeur propre ; la profondeur principale est lue, en
        // groupe 1), puis la couche posee sur l'image, avec ses contours.
        let faces_fantomes = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("view3d faces fantomes"),
            layout: Some(&agencement_contours),
            vertex: wgpu::VertexState { module: &module, entry_point: Some("vs_face_translucide"), compilation_options: Default::default(), buffers: &faces_tampons },
            primitive: wgpu::PrimitiveState { topology: wgpu::PrimitiveTopology::TriangleList, front_face: wgpu::FrontFace::Ccw, cull_mode: None, ..Default::default() },
            depth_stencil: Some(wgpu::DepthStencilState { format: DEPTH_FORMAT, depth_write_enabled: true, depth_compare: wgpu::CompareFunction::GreaterEqual, stencil: Default::default(), bias: RECUL_TRANSLUCIDES }),
            multisample: wgpu::MultisampleState::default(),
            fragment: Some(wgpu::FragmentState {
                module: &module,
                entry_point: Some("fs_face_fantome"), compilation_options: Default::default(),
                targets: &[
                    Some(wgpu::ColorTargetState { format: FORMAT_FANTOMES, blend: None, write_mask: wgpu::ColorWrites::ALL }),
                    Some(wgpu::ColorTargetState { format: FORMAT_NORMALES, blend: None, write_mask: wgpu::ColorWrites::ALL }),
                ],
            }),
            multiview: None,
            cache: None,
        });
        let texture_lue = |binding: u32, sample_type| wgpu::BindGroupLayoutEntry {
            binding,
            visibility: wgpu::ShaderStages::FRAGMENT,
            ty: wgpu::BindingType::Texture { sample_type, view_dimension: wgpu::TextureViewDimension::D2, multisampled: false },
            count: None,
        };
        let disposition_fantomes = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("view3d fantomes"),
            entries: &[
                texture_lue(0, wgpu::TextureSampleType::Depth),
                texture_lue(1, wgpu::TextureSampleType::Float { filterable: false }),
                texture_lue(2, wgpu::TextureSampleType::Float { filterable: false }),
            ],
        });
        let agencement_fantomes = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor { label: Some("view3d fantomes"), bind_group_layouts: &[&disposition, &disposition_fantomes], push_constant_ranges: &[] });
        let pose_fantomes = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("view3d pose des fantomes"),
            layout: Some(&agencement_fantomes),
            vertex: wgpu::VertexState { module: &module, entry_point: Some("vs_plein"), compilation_options: Default::default(), buffers: &[] },
            primitive: wgpu::PrimitiveState::default(),
            depth_stencil: None,
            multisample: wgpu::MultisampleState::default(),
            fragment: Some(wgpu::FragmentState {
                module: &module,
                entry_point: Some("fs_fantomes"), compilation_options: Default::default(),
                targets: &[Some(wgpu::ColorTargetState { format, blend: Some(wgpu::BlendState::ALPHA_BLENDING), write_mask: wgpu::ColorWrites::ALL })],
            }),
            multiview: None,
            cache: None,
        });
        let traits_devant = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("view3d traits devant les fantomes"),
            layout: Some(&agencement_fantomes),
            vertex: wgpu::VertexState { module: &module, entry_point: Some("vs_trait"), compilation_options: Default::default(), buffers: &traits_tampons },
            primitive: wgpu::PrimitiveState { topology: wgpu::PrimitiveTopology::LineList, front_face: wgpu::FrontFace::Ccw, cull_mode: None, ..Default::default() },
            depth_stencil: Some(wgpu::DepthStencilState { format: DEPTH_FORMAT, depth_write_enabled: false, depth_compare: wgpu::CompareFunction::GreaterEqual, stencil: Default::default(), bias: sans_biais }),
            multisample: wgpu::MultisampleState::default(),
            fragment: Some(wgpu::FragmentState {
                module: &module,
                entry_point: Some("fs_trait_devant"), compilation_options: Default::default(),
                targets: &[Some(wgpu::ColorTargetState { format, blend: Some(wgpu::BlendState::ALPHA_BLENDING), write_mask: wgpu::ColorWrites::ALL })],
            }),
            multiview: None,
            cache: None,
        });
        // Ombree : la carte des ombres (profondeur vue du soleil, Z droit :
        // 0 pres, effacee a 1, `Less`), lue par une comparaison filtree.
        let disposition_ombre = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("view3d ombres"),
            entries: &[
                wgpu::BindGroupLayoutEntry {
                    binding: 2,
                    visibility: wgpu::ShaderStages::FRAGMENT,
                    ty: wgpu::BindingType::Texture { sample_type: wgpu::TextureSampleType::Depth, view_dimension: wgpu::TextureViewDimension::D2, multisampled: false },
                    count: None,
                },
                wgpu::BindGroupLayoutEntry { binding: 3, visibility: wgpu::ShaderStages::FRAGMENT, ty: wgpu::BindingType::Sampler(wgpu::SamplerBindingType::Comparison), count: None },
            ],
        });
        let texture = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("view3d carte des ombres"),
            size: wgpu::Extent3d { width: CARTE, height: CARTE, depth_or_array_layers: 1 },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: DEPTH_FORMAT,
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::TEXTURE_BINDING,
            view_formats: &[],
        });
        let vue_carte = texture.create_view(&Default::default());
        let echantillonneur = device.create_sampler(&wgpu::SamplerDescriptor {
            label: Some("view3d ombres"),
            address_mode_u: wgpu::AddressMode::ClampToEdge,
            address_mode_v: wgpu::AddressMode::ClampToEdge,
            mag_filter: wgpu::FilterMode::Linear,
            min_filter: wgpu::FilterMode::Linear,
            compare: Some(wgpu::CompareFunction::LessEqual),
            ..Default::default()
        });
        let groupe_ombres = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("view3d ombres"),
            layout: &disposition_ombre,
            entries: &[
                wgpu::BindGroupEntry { binding: 2, resource: wgpu::BindingResource::TextureView(&vue_carte) },
                wgpu::BindGroupEntry { binding: 3, resource: wgpu::BindingResource::Sampler(&echantillonneur) },
            ],
        });
        let ombre = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("view3d carte des ombres"),
            layout: Some(&agencement),
            vertex: wgpu::VertexState { module: &module, entry_point: Some("vs_ombre"), compilation_options: Default::default(), buffers: &faces_tampons },
            primitive: wgpu::PrimitiveState { topology: wgpu::PrimitiveTopology::TriangleList, front_face: wgpu::FrontFace::Ccw, cull_mode: None, ..Default::default() },
            depth_stencil: Some(wgpu::DepthStencilState {
                format: DEPTH_FORMAT,
                depth_write_enabled: true,
                depth_compare: wgpu::CompareFunction::Less,
                stencil: Default::default(),
                bias: wgpu::DepthBiasState { constant: 0, slope_scale: 1.5, clamp: 0.0 },
            }),
            multisample: wgpu::MultisampleState::default(),
            fragment: Some(wgpu::FragmentState { module: &module, entry_point: Some("fs_ombre"), compilation_options: Default::default(), targets: &[] }),
            multiview: None,
            cache: None,
        });
        let agencement_ombres = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor { label: Some("view3d ombree"), bind_group_layouts: &[&disposition, &disposition_ombre], push_constant_ranges: &[] });
        let faces_ombrees = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("view3d faces ombrees"),
            layout: Some(&agencement_ombres),
            vertex: wgpu::VertexState { module: &module, entry_point: Some("vs_face"), compilation_options: Default::default(), buffers: &faces_tampons },
            primitive: wgpu::PrimitiveState { topology: wgpu::PrimitiveTopology::TriangleList, front_face: wgpu::FrontFace::Ccw, cull_mode: None, ..Default::default() },
            depth_stencil: Some(wgpu::DepthStencilState { format: DEPTH_FORMAT, depth_write_enabled: true, depth_compare: wgpu::CompareFunction::GreaterEqual, stencil: Default::default(), bias: RECUL_FACES }),
            multisample: wgpu::MultisampleState::default(),
            fragment: Some(wgpu::FragmentState {
                module: &module,
                entry_point: Some("fs_face_ombre"), compilation_options: Default::default(),
                targets: &[Some(wgpu::ColorTargetState { format, blend: Some(wgpu::BlendState::ALPHA_BLENDING), write_mask: wgpu::ColorWrites::ALL })],
            }),
            multiview: None,
            cache: None,
        });
        // Le sol : derriere les pieces (profondeur lue, pas ecrite : la grille passe ensuite).
        let sol = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("view3d sol"),
            layout: Some(&agencement_ombres),
            vertex: wgpu::VertexState { module: &module, entry_point: Some("vs_sol"), compilation_options: Default::default(), buffers: &[] },
            primitive: wgpu::PrimitiveState { topology: wgpu::PrimitiveTopology::TriangleList, cull_mode: None, ..Default::default() },
            depth_stencil: Some(wgpu::DepthStencilState { format: DEPTH_FORMAT, depth_write_enabled: false, depth_compare: wgpu::CompareFunction::GreaterEqual, stencil: Default::default(), bias: sans_biais }),
            multisample: wgpu::MultisampleState::default(),
            fragment: Some(wgpu::FragmentState {
                module: &module,
                entry_point: Some("fs_sol"), compilation_options: Default::default(),
                targets: &[Some(wgpu::ColorTargetState { format, blend: Some(wgpu::BlendState::ALPHA_BLENDING), write_mask: wgpu::ColorWrites::ALL })],
            }),
            multiview: None,
            cache: None,
        });
        Gpu {
            ombre,
            faces_ombrees,
            sol,
            ombres: Ombres { _texture: texture, vue: vue_carte, groupe: groupe_ombres },
            faces_croquis,
            contours,
            disposition_croquis,
            textures_croquis: None,
            faces_fantomes,
            pose_fantomes,
            traits_devant,
            disposition_fantomes,
            textures_fantomes: None,
            profondeur_seule,
            traceur: super::Traceur::new(device, format, false),
            atelier_faces: super::Atelier::new(),
            atelier_aretes: super::Atelier::new(),
            atelier_fils: super::Atelier::new(),
            atelier_voisins: super::Atelier::new(),
            voisins: HashMap::new(),
            hors_ecran: false,
            triangles: Default::default(),
            srgb: format.is_srgb(),
            format,
            pont: None,
            disposition,
            faces,
            translucides,
            traits,
            fil,
            reperes,
            dessus,
            maillages: HashMap::new(),
            vies: super::Vies::new(),
            cibles: HashMap::new(),
            profondeur: None,
            image: 0,
        }
    }

    /// La profondeur, a la taille de la cible entiere (pixels physiques).
    pub(crate) fn profondeur(&mut self, device: &wgpu::Device, largeur: u32, hauteur: u32) {
        let (l, h) = (largeur.max(1), hauteur.max(1));
        if let Some((t, _)) = &self.profondeur
            && t.width() == l
            && t.height() == h
        {
            return;
        }
        let texture = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("view3d profondeur"),
            size: wgpu::Extent3d { width: l, height: h, depth_or_array_layers: 1 },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: DEPTH_FORMAT,
            // TEXTURE_BINDING : une extension pourra un jour la lire.
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::TEXTURE_BINDING,
            view_formats: &[],
        });
        let vue = texture.create_view(&Default::default());
        // Les normales du croquis, a la meme taille, et leur groupe.
        let normales = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("view3d normales"),
            size: wgpu::Extent3d { width: l, height: h, depth_or_array_layers: 1 },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: FORMAT_NORMALES,
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::TEXTURE_BINDING,
            view_formats: &[],
        });
        let vue_normales = normales.create_view(&Default::default());
        let groupe = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("view3d croquis"),
            layout: &self.disposition_croquis,
            entries: &[
                wgpu::BindGroupEntry { binding: 0, resource: wgpu::BindingResource::TextureView(&vue) },
                wgpu::BindGroupEntry { binding: 1, resource: wgpu::BindingResource::TextureView(&vue_normales) },
            ],
        });
        // La couche des fantomes du croquis, a la meme taille.
        let texture_couche = |nom: &str, format| {
            device.create_texture(&wgpu::TextureDescriptor {
                label: Some(nom),
                size: wgpu::Extent3d { width: l, height: h, depth_or_array_layers: 1 },
                mip_level_count: 1,
                sample_count: 1,
                dimension: wgpu::TextureDimension::D2,
                format,
                usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::TEXTURE_BINDING,
                view_formats: &[],
            })
        };
        let textures = [
            texture_couche("view3d fantomes couleur", FORMAT_FANTOMES),
            texture_couche("view3d fantomes normales", FORMAT_NORMALES),
            texture_couche("view3d fantomes profondeur", DEPTH_FORMAT),
        ];
        let [couleur, normales_f, profondeur_f] = [0, 1, 2].map(|k| textures[k].create_view(&Default::default()));
        let groupe_f = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("view3d fantomes"),
            layout: &self.disposition_fantomes,
            entries: &[
                wgpu::BindGroupEntry { binding: 0, resource: wgpu::BindingResource::TextureView(&profondeur_f) },
                wgpu::BindGroupEntry { binding: 1, resource: wgpu::BindingResource::TextureView(&normales_f) },
                wgpu::BindGroupEntry { binding: 2, resource: wgpu::BindingResource::TextureView(&couleur) },
            ],
        });
        self.textures_fantomes = Some(Fantomes { _textures: textures, couleur, normales: normales_f, profondeur: profondeur_f, groupe: groupe_f });
        self.textures_croquis = Some(Croquis { _normales: normales, vue: vue_normales, groupe });
        self.profondeur = Some((texture, vue));
    }

    /// Rend tout ce qui etait aux vues detruites depuis la derniere image :
    /// maillages, cibles, preparations en cours, rendu. Une vue seulement
    /// cachee (un autre onglet) garde les siens.
    fn rendre_les_detruites(&mut self) -> bool {
        let mortes = self.vies.mortes();
        for &(vue, cle) in &mortes {
            self.maillages.retain(|k, _| k.0 != vue);
            self.cibles.remove(&cle);
            self.atelier_faces.oublier(|k| k.0 != vue);
            self.atelier_aretes.oublier(|k| k.0 != vue);
            self.atelier_fils.oublier(|k| k.0 != vue);
            self.atelier_voisins.oublier(|k| k.0 != vue);
            self.voisins.retain(|k, _| k.0 != vue);
            if let Some(t) = &mut self.traceur {
                t.oublier_vue(vue, cle);
            }
            if let Some(Some(p)) = &mut self.pont {
                p.oublier_vue(vue, cle);
            }
        }
        !mortes.is_empty()
    }

    /// Le meme menage dans le GPU du rendu hors fenetre, qui ne dessine
    /// peut-etre plus. S'il dessine en ce moment, a la prochaine image.
    pub(crate) fn rendre_hors_ecran() {
        if let Some(Ok(m)) = MATERIEL.get()
            && let Ok(mut verrou) = m.try_lock()
        {
            let (device, _, gpu) = &mut *verrou;
            if gpu.rendre_les_detruites() {
                let _ = device.poll(wgpu::PollType::Poll);
            }
        }
    }

    /// Tests : ce qui est encore garde pour la vue `vue` (sa cible : `cle`).
    #[cfg(test)]
    fn gardes(&self, vue: u64, cle: u64) -> usize {
        let a_elle = |k: &(u64, MeshId)| k.0 == vue;
        self.maillages.keys().filter(|k| a_elle(k)).count() + usize::from(self.cibles.contains_key(&cle)) + self.atelier_faces.en_cours(a_elle) + self.atelier_aretes.en_cours(a_elle)
            + self.traceur.as_ref().map_or(0, |t| t.gardes(vue, cle)) + self.atelier_fils.en_cours(a_elle) + self.atelier_voisins.en_cours(a_elle) + self.voisins.keys().filter(|k| a_elle(k)).count()
            + self.pont.as_ref().and_then(|p| p.as_ref()).map_or(0, |p| p.gardes(vue, cle))
    }

    /// Charge ce qui a change et prepare les appels de la vue `cle`.
    /// `viewport` : sa place dans la cible, en pixels physiques.
    pub(crate) fn preparer(&mut self, device: &wgpu::Device, queue: &wgpu::Queue, vue: &View3d, cle: u64, viewport: [f32; 4], echelle: f32) {
        self.rendre_les_detruites();
        self.vies.noter(vue, cle);
        self.image += 1;
        let image = self.image;
        let aspect = viewport[2] / viewport[3].max(1.0);

        let croquis = vue.style_rendu == super::RenderStyle::Sketch;
        let fil = vue.style_rendu == super::RenderStyle::Wireframe;
        // Le rendu : trace a cette image (sinon, pendant un geste, Shaded).
        // Les coeurs RT : par le pont (sinon, le traceur du shader).
        if vue.style_rendu == super::RenderStyle::RayTracedRt && self.pont.is_none() {
            self.pont = Some(super::PontRt::new(device, self.format));
        }
        let par_pont = vue.style_rendu == super::RenderStyle::RayTracedRt && matches!(self.pont, Some(Some(_)));
        let rendu = vue.style_rendu.trace()
            && match (par_pont, &mut self.traceur, &mut self.pont) {
                (true, _, Some(Some(p))) => p.preparer(device, queue, vue, cle, viewport, self.hors_ecran),
                (false, Some(t), _) => t.preparer(device, queue, vue, cle, viewport, self.hors_ecran),
                _ => {
                    vue.rt_compteur.store(u32::MAX, std::sync::atomic::Ordering::Relaxed);
                    false
                }
            };
        if (!vue.style_rendu.trace() || par_pont)
            && let Some(t) = &mut self.traceur
        {
            t.sans_attente(vue.id);
        }
        if !par_pont
            && let Some(Some(p)) = &mut self.pont
        {
            p.sans_attente(vue.id);
        }

        // Les maillages : charges, recolores, aretes au besoin. Le calcul se
        // fait hors du fil de l'interface (sauf hors fenetre) ; en attendant,
        // l'ancienne version reste, ou la piece manque si elle est nouvelle.
        let ici = self.hors_ecran;
        // Les aretes ne se preparent que si l'image les dessine (voir les
        // appels plus bas) : pas en croquis (sauf `Wire`), pas pour une piece
        // tracee (pleine, opaque) quand le rendu est dans l'image. A l'ecran,
        // une piece tracee les a quand meme, pour les images de geste (en
        // Shaded), mais une fois l'arbre du rendu pret : le premier rendu
        // complet ne les attend pas.
        let trace_occupe = vue.style_rendu.trace() && self.traceur.as_ref().map_or(0, |t| t.en_preparation(vue.id)) + self.pont.as_ref().and_then(|p| p.as_ref()).map_or(0, |p| p.en_preparation(vue.id)) > 0;
        let aretes_utiles = |style: Style, couleur: [f32; 4], aretes: bool| {
            // En fil de fer, les cotes des triangles les remplacent toutes.
            if fil {
                return false;
            }
            if style == Style::Wire {
                return true;
            }
            if !aretes || croquis {
                return false;
            }
            let tracee = vue.style_rendu.trace() && style == Style::Solid && couleur[3] >= 0.999;
            match (tracee, ici) {
                (false, _) => true,
                (true, true) => !rendu,
                (true, false) => !trace_occupe,
            }
        };
        for (id, m) in &vue.maillages {
            if m.instance.style == Style::Hidden {
                continue;
            }
            let k = (vue.id, *id);
            let a_jour = self.maillages.get(&k).is_some_and(|g| g.version == m.version);
            if !a_jour {
                let (geometrie, couleurs, version, version_couleurs) = (m.geometrie.clone(), m.couleurs.clone(), m.version, m.version_couleurs);
                let pret = self.atelier_faces.obtenir(k, m.version, ici, move || MaillageGpu::calculer(&geometrie, couleurs.as_deref().map(|c| c.as_slice()), version, version_couleurs));
                if let Some(cpu) = pret {
                    self.maillages.insert(k, MaillageGpu::charger(device, cpu));
                }
            }
            let Some(g) = self.maillages.get_mut(&k) else { continue };
            g.vu = image;
            // L'ancienne version en attendant la nouvelle : telle quelle.
            if g.version != m.version {
                continue;
            }
            if g.version_couleurs != m.version_couleurs {
                g.recolorer(device, queue, m);
            }
            if g.aretes.is_none() && aretes_utiles(m.instance.style, m.instance.color, m.instance.edges) {
                let geometrie = m.geometrie.clone();
                if let Some(a) = self.atelier_aretes.obtenir(k, m.version, ici, move || Aretes::calculer(&geometrie)) {
                    g.aretes = Some(Aretes::charger(device, a));
                }
            }
            if !fil {
                // Hors du fil de fer, ses segments ne gardent pas de place.
                g.fil = None;
            } else if g.fil.is_none() {
                let (geometrie, sources) = (m.geometrie.clone(), g.morceaux.iter().map(|mc| (mc.t0, mc.t1, SourceFil::de(&mc.sources))).collect::<Vec<_>>());
                if let Some(f) = self.atelier_fils.obtenir(k, m.version, ici, move || MaillageGpu::fil(&geometrie, &sources)) {
                    g.fil = Some(MaillageGpu::charger_fil(device, f));
                }
            }
        }
        // Les pieces cachees a preparer d'avance (`set_preload`) : apres les
        // visibles (aucun travail d'une piece visible en cours), quelques-unes
        // a la fois (une piece qui se montre n'attend pas derriere toutes) ;
        // aretes comprises si elle en montre une fois visible (pleine). Celles
        // qui attendent leur tour comptent dans `vue.preparations` : la vue
        // se redessine jusqu'a ce qu'elles soient pretes.
        let mut attente = 0;
        if !ici {
            let visible = |k: &(u64, MeshId)| k.0 == vue.id && vue.maillages.get(&k.1).is_some_and(|m| m.instance.style != Style::Hidden);
            let cachee = |k: &(u64, MeshId)| k.0 == vue.id && vue.maillages.get(&k.1).is_some_and(|m| m.instance.style == Style::Hidden);
            let libre = self.atelier_faces.en_cours(visible) + self.atelier_aretes.en_cours(visible) == 0;
            let mut place = PRECHARGES.saturating_sub(self.atelier_faces.en_cours(cachee) + self.atelier_aretes.en_cours(cachee));
            for (id, m) in vue.maillages.iter().filter(|(_, m)| m.precharger && m.instance.style == Style::Hidden) {
                let k = (vue.id, *id);
                if self.maillages.get(&k).is_none_or(|g| g.version != m.version) {
                    let lance = self.atelier_faces.en_cours(|c| *c == k) > 0;
                    if !lance && (!libre || place == 0) {
                        attente += 1;
                        continue;
                    }
                    place -= usize::from(!lance);
                    let (geometrie, couleurs, version, version_couleurs) = (m.geometrie.clone(), m.couleurs.clone(), m.version, m.version_couleurs);
                    if let Some(cpu) = self.atelier_faces.obtenir(k, m.version, false, move || MaillageGpu::calculer(&geometrie, couleurs.as_deref().map(|c| c.as_slice()), version, version_couleurs)) {
                        self.maillages.insert(k, MaillageGpu::charger(device, cpu));
                    }
                }
                let Some(g) = self.maillages.get_mut(&k) else { continue };
                g.vu = image;
                if g.version != m.version || g.aretes.is_some() || !aretes_utiles(Style::Solid, m.instance.color, m.instance.edges) {
                    continue;
                }
                let lance = self.atelier_aretes.en_cours(|c| *c == k) > 0;
                if !lance && (!libre || place == 0) {
                    attente += 1;
                    continue;
                }
                place -= usize::from(!lance);
                let geometrie = m.geometrie.clone();
                if let Some(a) = self.atelier_aretes.obtenir(k, m.version, false, move || Aretes::calculer(&geometrie)) {
                    g.aretes = Some(Aretes::charger(device, a));
                }
            }
        }
        // Les travaux des pieces retirees de la vue : oublies.
        self.atelier_faces.oublier(|k| k.0 != vue.id || vue.maillages.contains_key(&k.1));
        self.atelier_aretes.oublier(|k| k.0 != vue.id || vue.maillages.contains_key(&k.1));
        self.atelier_fils.oublier(|k| k.0 != vue.id || (fil && vue.maillages.contains_key(&k.1)));
        self.surligner(device, vue, ici, fil);

        let de_la_vue = |k: &(u64, MeshId)| k.0 == vue.id;
        let en_cours = attente
            + self.atelier_faces.en_cours(de_la_vue)
            + self.atelier_aretes.en_cours(de_la_vue)
            + self.atelier_fils.en_cours(de_la_vue)
            + self.atelier_voisins.en_cours(de_la_vue)
            + self.traceur.as_ref().map_or(0, |t| t.en_preparation(vue.id))
            + self.pont.as_ref().and_then(|p| p.as_ref()).map_or(0, |p| p.en_preparation(vue.id));
        // Hors fenetre (tout est fait sur place), rien a publier : le compteur
        // est partage avec la vue a l'ecran.
        if !self.hors_ecran {
            vue.preparations.store(en_cours as u32, std::sync::atomic::Ordering::Relaxed);
        }
        // Ombree : seulement s'il y a des pieces (la carte est cadree sur elles).
        let boite = vue.boite();
        let ombree = vue.style_rendu == super::RenderStyle::Shadowed && boite.is_some();
        let camera = vue.camera;
        let oeil = camera.oeil();
        let mut instances: Vec<InstanceGpu> = vec![];
        let (mut opaques, mut traits, mut translucides): (Vec<Appel>, Vec<Appel>, Vec<(f32, Appel)>) = (vec![], vec![], vec![]);
        let mut fantomes: Vec<Appel> = vec![];
        // Les aretes surlignees (`set_id_highlight`) : apres celles des pieces,
        // comme celles d'une copie ajoutee apres elles.
        let mut traits_surlignes: Vec<Appel> = vec![];
        // Fil de fer : la profondeur des faces qui cachent, avant tout trait.
        let mut caches: Vec<Appel> = vec![];
        for (id, m) in &vue.maillages {
            let i = &m.instance;
            if i.style == Style::Hidden {
                continue;
            }
            let k = (vue.id, *id);
            let Some(g) = self.maillages.get(&k) else { continue };
            let modele = Mat4::from_cols_array_2d(&i.transform);
            let n = Mat3::from_mat4(modele).inverse().transpose();
            let normale = [n.x_axis.extend(0.0).into(), n.y_axis.extend(0.0).into(), n.z_axis.extend(0.0).into()];
            // Le verre (hors RayTraced, qui le trace) : un fantome leger, avec
            // un reflet de Fresnel aux bords (params.w negatif : -transmission).
            let verre = if rendu { 0.0 } else { m.materiau.transmission.clamp(0.0, 1.0) };
            let opacite = match i.style {
                Style::Ghost(a) => a.clamp(0.0, 1.0),
                _ => 1.0,
            } * (1.0 - 0.8 * verre);
            let hors_coupe = if i.ignore_section { 1.0 } else { 0.0 };
            let surbrillance = if i.highlight { 1.0 } else { 0.0 };
            let faces = instances.len() as u32;
            instances.push(InstanceGpu { modele: modele.to_cols_array_2d(), normale, teinte: i.color, params: [hors_coupe, surbrillance, opacite, if verre > 0.0 { -verre } else { metal(&m.materiau) }] });
            let teinte_aretes = if i.style == Style::Wire { i.color } else { [0.1, 0.1, 0.12, i.color[3] * opacite] };
            let aretes = instances.len() as u32;
            instances.push(InstanceGpu { modele: modele.to_cols_array_2d(), normale, teinte: teinte_aretes, params: [hors_coupe, surbrillance, 1.0, 0.0] });

            // La surbrillance par identifiants : la partie choisie, dessinee
            // comme une copie de ses triangles avec l'aspect de la surbrillance
            // (a la place de la piece : sa matrice, sa coupe), juste apres elle.
            if let (Some(s), Some(sl)) = (vue.surbrillance_ids.as_deref(), g.surlignes.as_ref()) {
                let opacite_s = match s.style {
                    Style::Ghost(a) => a.clamp(0.0, 1.0),
                    _ => 1.0,
                };
                let surb = if s.surbrillance { 1.0 } else { 0.0 };
                let faces_s = instances.len() as u32;
                instances.push(InstanceGpu { modele: modele.to_cols_array_2d(), normale, teinte: s.couleur, params: [hors_coupe, surb, opacite_s, 0.0] });
                let aretes_s = instances.len() as u32;
                let teinte = if s.style == Style::Wire { s.couleur } else { [0.1, 0.1, 0.12, s.couleur[3] * opacite_s] };
                instances.push(InstanceGpu { modele: modele.to_cols_array_2d(), normale, teinte, params: [hors_coupe, surb, 1.0, 0.0] });
                let tout_translucide = matches!(s.style, Style::Ghost(_)) || s.couleur[3] < 0.999;
                let loin = (modele.transform_point3((m.geometrie.min + m.geometrie.max) * 0.5) - oeil).length() * (1.0 - 1e-6);
                let morceaux = || sl.faces.iter().enumerate().filter(|(_, f)| f.is_some()).map(|(n, _)| n);
                let faces_s_appel = |n: usize, passe_translucide: bool, croquis: bool, ombree: bool| Appel::Faces { maillage: k, morceau: n, translucides: false, passe_translucide, croquis, profondeur: false, ombree, instance: faces_s, surlignes: true };
                if fil {
                    if s.style == Style::Solid && !tout_translucide {
                        for n in morceaux() {
                            caches.push(Appel::Faces { maillage: k, morceau: n, translucides: false, passe_translucide: false, croquis: false, profondeur: true, ombree: false, instance: faces_s, surlignes: true });
                        }
                    }
                    if opacite_s * s.couleur[3] > 1e-3
                        && let Some(Some((_, n))) = &sl.fil
                    {
                        let instance = instances.len() as u32;
                        instances.push(InstanceGpu { modele: modele.to_cols_array_2d(), normale, teinte: s.couleur, params: [hors_coupe, surb, opacite_s, 0.0] });
                        let appel = Appel::Aretes { maillage: k, sommets: *n, instance, liste: ListeAretes::FilSurligne };
                        if opacite_s * s.couleur[3] < 0.999 {
                            translucides.push((loin, appel));
                        } else {
                            opaques.push(appel);
                        }
                    }
                } else {
                    if s.style != Style::Wire {
                        for n in morceaux() {
                            if croquis && tout_translucide {
                                if opacite_s * s.couleur[3] > 1e-3 {
                                    fantomes.push(faces_s_appel(n, true, true, false));
                                }
                            } else if tout_translucide {
                                translucides.push((loin, faces_s_appel(n, true, false, false)));
                            } else {
                                // Pleine, meme en rendu (le traceur ne la trace pas).
                                opaques.push(faces_s_appel(n, false, croquis, ombree));
                            }
                        }
                    }
                    if let Some(a) = &sl.aretes {
                        let vives = s.aretes && !(croquis || rendu && s.style == Style::Solid && s.couleur[3] >= 0.999);
                        let sommets = if s.style == Style::Wire { a.toutes } else if vives { a.vives } else { 0 };
                        if sommets > 0 {
                            traits_surlignes.push(Appel::Aretes { maillage: k, sommets, instance: aretes_s, liste: ListeAretes::Surlignes });
                        }
                    }
                }
            }

            if fil {
                // Le fil de fer : les cotes des triangles, dans la couleur de la
                // piece ; un fantome attenue par son opacite (sans le verre).
                let opacite_fil = match i.style {
                    Style::Ghost(a) => a.clamp(0.0, 1.0),
                    _ => 1.0,
                };
                // Faces cachees : les faces opaques d'une piece pleine
                // remplissent la profondeur (sans couleur, reculees comme en
                // Shaded) ; les cotes derriere elles ne passent pas.
                if i.style == Style::Solid && i.color[3] >= 0.999 && verre == 0.0 {
                    for (n, _) in g.morceaux.iter().enumerate().filter(|(_, mc)| mc.opaques.is_some()) {
                        caches.push(Appel::Faces { maillage: k, morceau: n, translucides: false, passe_translucide: false, croquis: false, profondeur: true, ombree: false, instance: faces, surlignes: false });
                    }
                }
                if opacite_fil * i.color[3] > 1e-3 {
                    let instance = instances.len() as u32;
                    instances.push(InstanceGpu { modele: modele.to_cols_array_2d(), normale, teinte: i.color, params: [hors_coupe, surbrillance, opacite_fil, 0.0] });
                    let translucide = opacite_fil * i.color[3] < 0.999 || g.morceaux.iter().any(|mc| mc.translucides.is_some());
                    let loin = (modele.transform_point3((m.geometrie.min + m.geometrie.max) * 0.5) - oeil).length();
                    for morceau in 0..g.fil.as_ref().map_or(0, |f| f.len()) {
                        let appel = Appel::Fil { maillage: k, morceau, instance };
                        if translucide {
                            translucides.push((loin, appel));
                        } else {
                            opaques.push(appel);
                        }
                    }
                }
                continue;
            }
            if i.style != Style::Wire {
                let tout_translucide = matches!(i.style, Style::Ghost(_)) || i.color[3] < 0.999 || verre > 0.0;
                let centre = modele.transform_point3((m.geometrie.min + m.geometrie.max) * 0.5);
                let loin = (centre - oeil).length();
                // En croquis, un fantome reste un croquis : dans la couche a
                // part, attenue par son opacite (rien s'il est invisible).
                if croquis && tout_translucide && opacite * i.color[3] > 1e-3 {
                    for (n, mc) in g.morceaux.iter().enumerate() {
                        for (translucides, la) in [(false, &mc.opaques), (true, &mc.translucides)] {
                            if la.is_some() {
                                fantomes.push(Appel::Faces { maillage: k, morceau: n, translucides, passe_translucide: true, croquis: true, profondeur: false, ombree: false, instance: faces, surlignes: false });
                            }
                        }
                    }
                }
                for (n, mc) in g.morceaux.iter().enumerate().filter(|_| !(croquis && tout_translucide)) {
                    if mc.opaques.is_some() {
                        let appel = Appel::Faces { maillage: k, morceau: n, translucides: false, passe_translucide: tout_translucide, croquis: croquis && !tout_translucide, profondeur: rendu && !tout_translucide, ombree: ombree && !tout_translucide, instance: faces, surlignes: false };
                        if tout_translucide {
                            translucides.push((loin, appel));
                        } else {
                            opaques.push(appel);
                        }
                    }
                    if mc.translucides.is_some() {
                        translucides.push((loin, Appel::Faces { maillage: k, morceau: n, translucides: true, passe_translucide: true, croquis: false, profondeur: false, ombree: false, instance: faces, surlignes: false }));
                    }
                }
            }
            if let Some(a) = &g.aretes {
                // En croquis, les contours tracent deja les aretes vives des pieces
                // pleines ; en rendu, elles sont dans l'image.
                // Les fantomes aussi en croquis : leur couche a ses contours.
                let aretes_vives = i.edges && !(croquis || rendu && i.style == Style::Solid && i.color[3] >= 0.999);
                let sommets = if i.style == Style::Wire { a.toutes } else if aretes_vives { a.vives } else { 0 };
                if sommets > 0 {
                    traits.push(Appel::Aretes { maillage: k, sommets, instance: aretes, liste: ListeAretes::Maillage });
                }
            }
        }
        traits.extend(traits_surlignes);
        let (centre, rayon) = vue.sphere();
        let vue_proj = camera.projection(aspect, centre, rayon) * camera.vue();
        let mut lignes: Vec<SommetTrait> = vue
            .tous_les_traits()
            .iter()
            .flat_map(|l| [SommetTrait { position: l.a, couleur: l.color }, SommetTrait { position: l.b, couleur: l.color }])
            .collect();
        let identite = Mat4::IDENTITY.to_cols_array_2d();
        if !lignes.is_empty() {
            let instance = instances.len() as u32;
            let normale = [[1.0, 0.0, 0.0, 0.0], [0.0, 1.0, 0.0, 0.0], [0.0, 0.0, 1.0, 0.0]];
            instances.push(InstanceGpu { modele: identite, normale, teinte: [1.0; 4], params: [1.0, 0.0, 1.0, 0.0] });
            traits.push(Appel::Traits { premier: 0, sommets: lignes.len() as u32, instance });
        }
        if vue.axes && vue.style_axes == AxesStyle::SketchUp {
            for m in axes_infinis(&camera, vue_proj, camera.plans(centre, rayon), [viewport[2], viewport[3]]) {
                let premier = lignes.len() as u32;
                lignes.push(SommetTrait { position: m.a.into(), couleur: m.couleur });
                lignes.push(SommetTrait { position: m.b.into(), couleur: m.couleur });
                // Pour les traits, la ligne 0 de `normale` porte le motif : direction a l'ecran, pointille.
                let normale = [[m.ecran[0], m.ecran[1], 0.0, if m.pointille { 1.0 } else { 0.0 }], [0.0; 4], [0.0; 4]];
                let instance = instances.len() as u32;
                instances.push(InstanceGpu { modele: identite, normale, teinte: [1.0; 4], params: [1.0, 0.0, 1.0, m.profondeur] });
                traits.push(Appel::Traits { premier, sommets: 2, instance });
            }
        }
        translucides.sort_by(|a, b| b.0.total_cmp(&a.0));
        if !caches.is_empty() {
            caches.append(&mut opaques);
            opaques = caches;
        }
        // Ombree : les opaques portent ombre (carte des ombres d'abord) ; le
        // sol, vu d'en dessus seulement, apres eux.
        let porteurs = ombree.then(|| opaques.clone());
        let au_dessus = if camera.ortho { camera.avant().z < -1e-3 } else { oeil.z > vue.hauteur_sol };
        let sol = ombree && vue.sol && vue.opacite_sol > 0.0 && au_dessus;
        // En croquis, les opaques font leur propre passe (avec les normales).
        let (mut appels, premiers, profondeurs) = if croquis {
            (vec![], Some(opaques), None)
        } else if rendu {
            (vec![], None, Some(opaques))
        } else {
            (opaques, None, None)
        };
        if sol {
            appels.push(Appel::Sol);
        }
        appels.extend(traits);
        appels.extend(translucides.into_iter().map(|(_, a)| a));

        // Les traits par-dessus, fins (LineList) puis epais (deux triangles
        // par segment, elargis a l'ecran par le shader) : d'abord ceux qui ne
        // regardent pas la profondeur, puis ceux qui se dessinent en deux fois
        // (plein la ou ils se voient, en pointille la ou ils sont caches), puis
        // ceux qui ne se dessinent que la ou ils se voient.
        let mut dessus: Vec<SommetDessus> = vec![];
        let ajouter = |dessus: &mut Vec<SommetDessus>, l: &OverlayLine, motif: f32| {
            let s = |position, autre, cote: f32| SommetDessus { position, autre, couleur: l.color, params: [cote, motif, l.width, 0.0] };
            if l.width > 1.0 {
                // Le cote (-1 ou 1) ecarte le sommet de part et d'autre du trait ;
                // au bout b la direction est inversee : son cote 1 est le -1 de a.
                let (a1, a2, b1, b2) = (s(l.a, l.b, -1.0), s(l.a, l.b, 1.0), s(l.b, l.a, 1.0), s(l.b, l.a, -1.0));
                dessus.extend([a1, a2, b1, a2, b2, b1]);
            } else {
                dessus.extend([s(l.a, l.b, 0.0), s(l.b, l.a, 0.0)]);
            }
        };
        // Le plan de coupe (`set_section_visible`), sous les traits de
        // l'application : un aplat translucide (des triangles « epais » de
        // largeur nulle : ils ne s'elargissent pas) puis son contour plein, la
        // ou il se voit (passes « visible »).
        if let (Some(couleur), Some(poly)) = (vue.coupe_visible, vue.polygone_de_coupe()) {
            let s = |p: Vec3, couleur: [f32; 4]| SommetDessus { position: p.into(), autre: p.into(), couleur, params: [0.0; 4] };
            let debut = dessus.len() as u32;
            for k in 1..poly.len() - 1 {
                dessus.extend([s(poly[0], couleur), s(poly[k], couleur), s(poly[k + 1], couleur)]);
            }
            let contour = dessus.len() as u32;
            let plein = [couleur[0], couleur[1], couleur[2], 1.0];
            for (k, &p) in poly.iter().enumerate() {
                let q = poly[(k + 1) % poly.len()];
                dessus.extend([SommetDessus { autre: q.into(), ..s(p, plein) }, SommetDessus { autre: p.into(), ..s(q, plein) }]);
            }
            appels.push(Appel::Dessus { pipeline: 4, premier: debut, sommets: contour - debut });
            appels.push(Appel::Dessus { pipeline: 1, premier: contour, sommets: dessus.len() as u32 - contour });
        }
        for epais in [false, true] {
            // Les pipelines 0, 1, 2 (traits fins) ou 3, 4, 5 (epais).
            let p = if epais { 3 } else { 0 };
            let lignes = || vue.dessus.iter().filter(move |l| (l.width > 1.0) == epais);
            let debut = dessus.len() as u32;
            for l in lignes() {
                match l.style {
                    OverlayStyle::Solid => ajouter(&mut dessus, l, 0.0),
                    OverlayStyle::Dashed => ajouter(&mut dessus, l, 1.0),
                    OverlayStyle::HiddenDashed | OverlayStyle::Visible => {}
                }
            }
            let toujours = dessus.len() as u32;
            for l in lignes().filter(|l| l.style == OverlayStyle::HiddenDashed) {
                ajouter(&mut dessus, l, 2.0);
            }
            let n = dessus.len() as u32;
            // Les traits seulement visibles : la passe « visible », sans la « cachee ».
            for l in lignes().filter(|l| l.style == OverlayStyle::Visible) {
                ajouter(&mut dessus, l, 0.0);
            }
            let visibles = dessus.len() as u32;
            if toujours > debut {
                appels.push(Appel::Dessus { pipeline: p, premier: debut, sommets: toujours - debut });
            }
            if n > toujours {
                appels.push(Appel::Dessus { pipeline: p + 1, premier: toujours, sommets: n - toujours });
                appels.push(Appel::Dessus { pipeline: p + 2, premier: toujours, sommets: n - toujours });
            }
            if visibles > n {
                appels.push(Appel::Dessus { pipeline: p + 1, premier: n, sommets: visibles - n });
            }
        }

        // Les reperes, en dernier (ceux « devant tout » apres les autres) :
        // deux triangles chacun, agrandis a l'ecran par le shader.
        let mut reperes: Vec<SommetRepere> = vec![];
        for dessus in [false, true] {
            for m in vue.reperes.iter().filter(|m| m.on_top == dessus) {
                let params = [m.size_px.max(1.0), if m.shape == MarkerShape::Circle { 1.0 } else { 0.0 }, if m.on_top { 1.0 } else { 0.0 }, 0.0];
                for coin in [[-1.0, -1.0], [1.0, -1.0], [1.0, 1.0], [-1.0, -1.0], [1.0, 1.0], [-1.0, 1.0]] {
                    reperes.push(SommetRepere { centre: m.position, coin, couleur: m.color, params });
                }
            }
        }
        if !reperes.is_empty() {
            appels.push(Appel::Reperes { sommets: reperes.len() as u32 });
        }

        // L'uniforme.
        let (section, cap, coupe) = match vue.coupe {
            Some(p) => {
                let n = Vec3::from(p.normal).normalize_or_zero();
                let cap = p.cap_color.unwrap_or([0.0, 0.0, 0.0, -1.0]);
                ([n.x, n.y, n.z, -n.dot(Vec3::from(p.point))], cap, if n == Vec3::ZERO { 0.0 } else { 1.0 })
            }
            None => ([0.0; 4], [0.0; 4], 0.0),
        };
        // Ombree : la carte cadree sur les pieces et sur leur ombre au sol
        // (leurs coins projetes sur le sol le long du soleil), vue du soleil.
        let soleil = camera.soleil();
        let (vue_soleil, ombres, sol_u) = match boite.filter(|_| ombree) {
            Some((a, b)) => {
                let centre = (a + b) * 0.5;
                let diagonale = (b - a).length().max(1e-6);
                let haut = if soleil.z.abs() > 0.99 { Vec3::Y } else { Vec3::Z };
                let regard = Mat4::look_at_rh(centre + soleil * diagonale, centre, haut);
                let (mut mn, mut mx) = (Vec3::splat(f32::MAX), Vec3::splat(f32::MIN));
                for k in 0..8 {
                    let c = Vec3::new(if k & 1 == 0 { a.x } else { b.x }, if k & 2 == 0 { a.y } else { b.y }, if k & 4 == 0 { a.z } else { b.z });
                    let au_sol = if vue.sol && c.z > vue.hauteur_sol { c - soleil * ((c.z - vue.hauteur_sol) / soleil.z.max(0.1)) } else { c };
                    for p in [c, au_sol] {
                        let q = regard.transform_point3(p);
                        (mn, mx) = (mn.min(q), mx.max(q));
                    }
                }
                let marge = (mx - mn).max_element() * 0.02 + 1e-4;
                let (mn, mx) = (mn - Vec3::splat(marge), mx + Vec3::splat(marge));
                let projection = Mat4::orthographic_rh(mn.x, mx.x, mn.y, mx.y, -mx.z, -mn.z);
                let etendue = (mx.x - mn.x).max(mx.y - mn.y);
                let texel = etendue / CARTE as f32;
                // Flou d'environ trois texels : bords doux, sans escalier.
                let flou = 3.0 / CARTE as f32;
                let sol_u = [centre.x, centre.y, diagonale * 1.5, if sol { 0.45 * vue.opacite_sol } else { 0.0 }];
                ((projection * regard).to_cols_array_2d(), [1.0, texel, flou, 0.45], sol_u)
            }
            None => (Mat4::IDENTITY.to_cols_array_2d(), [0.0; 4], [0.0; 4]),
        };
        let u = Uniforme {
            vue_soleil,
            ombres,
            sol: sol_u,
            soleil: soleil.extend(vue.hauteur_sol).into(),
            view_proj: vue_proj.to_cols_array_2d(),
            eye: oeil.extend(1.0).into(),
            forward: camera.avant().extend(0.0).into(),
            lumiere: (-camera.avant() + camera.haut() * 0.55 - camera.droite() * 0.35).normalize().extend(0.0).into(),
            section,
            cap,
            flags: [coupe, if self.srgb { 1.0 } else { 0.0 }, if camera.ortho { 1.0 } else { 0.0 }, 0.004 * camera.demi_hauteur()],
            taille: [viewport[2].max(1.0), viewport[3].max(1.0), echelle, 0.0],
            inv_view_proj: vue_proj.inverse().to_cols_array_2d(),
            croquis: {
                // Hachures a environ 4,5 pixels / densite ; tremblement d'apres la taille des pieces.
                let taille = vue.boite().map(|(a, b)| (b - a).length()).unwrap_or(rayon * 2.0).max(1e-6);
                [if croquis { 1.0 } else { 0.0 }, vue.lavis, 4.5 / vue.densite_croquis, taille / 40.0]
            },
            origine: [viewport[0], viewport[1], vue.densite_croquis, 0.0],
            remplissage: [vue.opacite_coupe, 0.0, 0.0, 0.0],
        };

        if !self.cibles.contains_key(&cle) {
            let uniforme = device.create_buffer(&wgpu::BufferDescriptor {
                label: Some("view3d uniforme"),
                size: std::mem::size_of::<Uniforme>() as u64,
                usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
                mapped_at_creation: false,
            });
            let groupe = device.create_bind_group(&wgpu::BindGroupDescriptor {
                label: Some("view3d frame"),
                layout: &self.disposition,
                entries: &[wgpu::BindGroupEntry { binding: 0, resource: uniforme.as_entire_binding() }],
            });
            self.cibles.insert(cle, Cible { uniforme, groupe, instances: None, traits: None, reperes: None, dessus: None, appels: vec![], croquis: None, rendu: None, ombres: None, fantomes: None, viewport, par_pont: false, vu: image });
        }
        let cible = self.cibles.get_mut(&cle).expect("cible creee");
        queue.write_buffer(&cible.uniforme, 0, bytemuck::bytes_of(&u));
        cible.instances = (!instances.is_empty()).then(|| {
            device.create_buffer_init(&wgpu::util::BufferInitDescriptor { label: Some("view3d instances"), contents: bytemuck::cast_slice(&instances), usage: wgpu::BufferUsages::VERTEX })
        });
        cible.traits = (!lignes.is_empty()).then(|| {
            device.create_buffer_init(&wgpu::util::BufferInitDescriptor { label: Some("view3d traits"), contents: bytemuck::cast_slice(&lignes), usage: wgpu::BufferUsages::VERTEX })
        });
        cible.dessus = (!dessus.is_empty()).then(|| {
            device.create_buffer_init(&wgpu::util::BufferInitDescriptor { label: Some("view3d dessus"), contents: bytemuck::cast_slice(&dessus), usage: wgpu::BufferUsages::VERTEX })
        });
        cible.reperes = (!reperes.is_empty()).then(|| {
            device.create_buffer_init(&wgpu::util::BufferInitDescriptor { label: Some("view3d reperes"), contents: bytemuck::cast_slice(&reperes), usage: wgpu::BufferUsages::VERTEX })
        });
        // Croquis avec des fantomes : les traits par-dessus et les reperes se
        // posent apres leur couche.
        cible.fantomes = (croquis && !fantomes.is_empty()).then(|| {
            let (apres, avant): (Vec<Appel>, Vec<Appel>) = std::mem::take(&mut appels).into_iter().partition(|a| matches!(a, Appel::Dessus { .. } | Appel::Reperes { .. }));
            appels = avant;
            let traits = appels.iter().filter(|a| matches!(a, Appel::Traits { .. } | Appel::Aretes { .. })).cloned().collect();
            (fantomes, traits, apres)
        });
        cible.appels = appels;
        cible.croquis = premiers;
        cible.rendu = profondeurs;
        cible.par_pont = par_pont;
        cible.ombres = porteurs;
        cible.viewport = viewport;
        cible.vu = image;

        // Oublie ce qui n'a pas servi depuis longtemps (maillages retires, vues cachees).
        self.maillages.retain(|_, g| image - g.vu < 600);
        self.cibles.retain(|_, c| image - c.vu < 600);
    }

    /// La passe de rendu de la vue `cle` dans `cible` : couleur chargee (ou
    /// effacee avec `fond`), profondeur effacee, rognee a `rognage`.
    pub(crate) fn passe(&self, encodeur: &mut wgpu::CommandEncoder, cible: &wgpu::TextureView, cle: u64, rognage: [u32; 4], fond: Option<wgpu::Color>) {
        self.triangles.store(0, std::sync::atomic::Ordering::Relaxed);
        let compter = |n: u32| {
            self.triangles.fetch_add(u64::from(n / 3), std::sync::atomic::Ordering::Relaxed);
        };
        let (Some(c), Some((_, profondeur))) = (self.cibles.get(&cle), &self.profondeur) else { return };
        if rognage[2] == 0 || rognage[3] == 0 || c.viewport[2] < 1.0 || c.viewport[3] < 1.0 {
            return;
        }
        let couleur = |load| Some(wgpu::RenderPassColorAttachment { view: cible, depth_slice: None, resolve_target: None, ops: wgpu::Operations { load, store: wgpu::StoreOp::Store } });
        let charge_ou_efface = fond.map(wgpu::LoadOp::Clear).unwrap_or(wgpu::LoadOp::Load);
        let [x, y, l, h] = c.viewport;
        let placer = |passe: &mut wgpu::RenderPass| {
            passe.set_viewport(x, y, l, h, 0.0, 1.0);
            passe.set_scissor_rect(rognage[0], rognage[1], rognage[2], rognage[3]);
        };
        // Rendu : les echantillons de cette image, l'image du traceur, puis par-dessus
        // (sur la profondeur des faces opaques) fantomes, traits, reperes.
        let pont = self.pont.as_ref().and_then(|p| p.as_ref()).filter(|_| c.par_pont);
        if let Some(profondeurs) = &c.rendu
            && (pont.is_some() || self.traceur.is_some())
        {
            // Le traceur du shader trace ici ; les coeurs RT ont deja trace
            // (sur leur device) et recopie l'image.
            if let (None, Some(t)) = (pont, &self.traceur) {
                t.lancer(encodeur, cle);
                t.debruiter(encodeur, cle);
            }
            {
                let mut passe = encodeur.begin_render_pass(&wgpu::RenderPassDescriptor {
                    label: Some("view3d rendu"),
                    color_attachments: &[couleur(charge_ou_efface)],
                    depth_stencil_attachment: None,
                    timestamp_writes: None,
                    occlusion_query_set: None,
                });
                placer(&mut passe);
                match (pont, &self.traceur) {
                    (Some(p), _) => p.afficher(&mut passe, cle),
                    (None, Some(t)) => t.afficher(&mut passe, cle),
                    _ => {}
                }
            }
            let mut passe = encodeur.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: Some("view3d rendu dessus"),
                color_attachments: &[couleur(wgpu::LoadOp::Load)],
                depth_stencil_attachment: Some(wgpu::RenderPassDepthStencilAttachment {
                    view: profondeur,
                    depth_ops: Some(wgpu::Operations { load: wgpu::LoadOp::Clear(0.0), store: wgpu::StoreOp::Discard }),
                    stencil_ops: None,
                }),
                timestamp_writes: None,
                occlusion_query_set: None,
            });
            placer(&mut passe);
            self.dessiner(&mut passe, c, profondeurs);
            self.dessiner(&mut passe, c, &c.appels);
            return;
        }
        // Croquis : les faces opaques (et leurs normales), les contours et le
        // papier, puis le reste sur la profondeur gardee.
        if let (Some(premiers), Some(t)) = (&c.croquis, &self.textures_croquis) {
            {
                let mut passe = encodeur.begin_render_pass(&wgpu::RenderPassDescriptor {
                    label: Some("view3d croquis faces"),
                    color_attachments: &[
                        couleur(charge_ou_efface),
                        Some(wgpu::RenderPassColorAttachment { view: &t.vue, depth_slice: None, resolve_target: None, ops: wgpu::Operations { load: wgpu::LoadOp::Clear(wgpu::Color::TRANSPARENT), store: wgpu::StoreOp::Store } }),
                    ],
                    depth_stencil_attachment: Some(wgpu::RenderPassDepthStencilAttachment {
                        view: profondeur,
                        depth_ops: Some(wgpu::Operations { load: wgpu::LoadOp::Clear(0.0), store: wgpu::StoreOp::Store }),
                        stencil_ops: None,
                    }),
                    timestamp_writes: None,
                    occlusion_query_set: None,
                });
                placer(&mut passe);
                self.dessiner(&mut passe, c, premiers);
            }
            {
                let mut passe = encodeur.begin_render_pass(&wgpu::RenderPassDescriptor {
                    label: Some("view3d croquis contours"),
                    color_attachments: &[couleur(wgpu::LoadOp::Load)],
                    depth_stencil_attachment: None,
                    timestamp_writes: None,
                    occlusion_query_set: None,
                });
                placer(&mut passe);
                passe.set_pipeline(&self.contours);
                passe.set_bind_group(0, &c.groupe, &[]);
                passe.set_bind_group(1, &t.groupe, &[]);
                passe.draw(0..3, 0..1);
            }
            let (Some((faces, traits_devant, apres)), Some(f)) = (&c.fantomes, &self.textures_fantomes) else {
                let mut passe = passe_chargee(encodeur, "view3d croquis dessus", cible, profondeur, false);
                placer(&mut passe);
                self.dessiner(&mut passe, c, &c.appels);
                return;
            };
            // La couche des fantomes : le plus proche par pixel, derriere les
            // faces opaques (profondeur principale lue, groupe 1 ; les traits
            // n'y sont pas encore : ils n'y font pas de trous).
            {
                let efface = |vue| Some(wgpu::RenderPassColorAttachment { view: vue, depth_slice: None, resolve_target: None, ops: wgpu::Operations { load: wgpu::LoadOp::Clear(wgpu::Color::TRANSPARENT), store: wgpu::StoreOp::Store } });
                let mut passe = encodeur.begin_render_pass(&wgpu::RenderPassDescriptor {
                    label: Some("view3d croquis fantomes"),
                    color_attachments: &[efface(&f.couleur), efface(&f.normales)],
                    depth_stencil_attachment: Some(wgpu::RenderPassDepthStencilAttachment {
                        view: &f.profondeur,
                        depth_ops: Some(wgpu::Operations { load: wgpu::LoadOp::Clear(0.0), store: wgpu::StoreOp::Store }),
                        stencil_ops: None,
                    }),
                    timestamp_writes: None,
                    occlusion_query_set: None,
                });
                placer(&mut passe);
                passe.set_bind_group(1, &t.groupe, &[]);
                self.dessiner(&mut passe, c, faces);
            }
            // Les traits (et translucides), sous la couche : attenues la ou un
            // fantome passe devant eux.
            {
                let mut passe = passe_chargee(encodeur, "view3d croquis dessus", cible, profondeur, true);
                placer(&mut passe);
                self.dessiner(&mut passe, c, &c.appels);
            }
            // La couche posee sur l'image, avec ses contours, a l'opacite des pieces.
            {
                let mut passe = encodeur.begin_render_pass(&wgpu::RenderPassDescriptor {
                    label: Some("view3d croquis pose des fantomes"),
                    color_attachments: &[couleur(wgpu::LoadOp::Load)],
                    depth_stencil_attachment: None,
                    timestamp_writes: None,
                    occlusion_query_set: None,
                });
                placer(&mut passe);
                passe.set_pipeline(&self.pose_fantomes);
                passe.set_bind_group(0, &c.groupe, &[]);
                passe.set_bind_group(1, &f.groupe, &[]);
                passe.draw(0..3, 0..1);
            }
            // Les traits devant un fantome, redessines nets ; puis ce qui se pose par-dessus.
            let mut passe = passe_chargee(encodeur, "view3d croquis dessus des fantomes", cible, profondeur, false);
            placer(&mut passe);
            passe.set_bind_group(1, &f.groupe, &[]);
            self.dessiner_traits(&mut passe, c, traits_devant, &self.traits_devant);
            self.dessiner(&mut passe, c, apres);
            return;
        }
        // Ombree : la carte des ombres d'abord (toute la carte, vue du soleil).
        if let Some(porteurs) = &c.ombres {
            let mut passe = encodeur.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: Some("view3d carte des ombres"),
                color_attachments: &[],
                depth_stencil_attachment: Some(wgpu::RenderPassDepthStencilAttachment {
                    view: &self.ombres.vue,
                    depth_ops: Some(wgpu::Operations { load: wgpu::LoadOp::Clear(1.0), store: wgpu::StoreOp::Store }),
                    stencil_ops: None,
                }),
                timestamp_writes: None,
                occlusion_query_set: None,
            });
            passe.set_bind_group(0, &c.groupe, &[]);
            passe.set_pipeline(&self.ombre);
            if let Some(instances) = &c.instances {
                for appel in porteurs {
                    let Appel::Faces { maillage, morceau, instance, .. } = appel else { continue };
                    let Some(mc) = self.maillages.get(maillage).and_then(|g| g.morceaux.get(*morceau)) else { continue };
                    let Some((indices, n)) = &mc.opaques else { continue };
                    passe.set_vertex_buffer(0, mc.sommets.slice(..));
                    passe.set_vertex_buffer(1, mc.couleurs.slice(..));
                    passe.set_vertex_buffer(2, instances.slice(..));
                    passe.set_index_buffer(indices.slice(..), wgpu::IndexFormat::Uint32);
                    passe.draw_indexed(0..*n, 0, *instance..*instance + 1);
                    compter(*n);
                }
            }
        }
        let mut passe = encodeur.begin_render_pass(&wgpu::RenderPassDescriptor {
            label: Some("view3d"),
            color_attachments: &[couleur(charge_ou_efface)],
            depth_stencil_attachment: Some(wgpu::RenderPassDepthStencilAttachment {
                view: profondeur,
                depth_ops: Some(wgpu::Operations { load: wgpu::LoadOp::Clear(0.0), store: wgpu::StoreOp::Discard }),
                stencil_ops: None,
            }),
            timestamp_writes: None,
            occlusion_query_set: None,
        });
        placer(&mut passe);
        self.dessiner(&mut passe, c, &c.appels);
    }

    /// Les traits et aretes de `appels`, avec le pipeline `pipeline` (meme
    /// tampons que `self.traits`) ; le reste est ignore.
    fn dessiner_traits<'p>(&'p self, passe: &mut wgpu::RenderPass<'p>, c: &'p Cible, appels: &'p [Appel], pipeline: &'p wgpu::RenderPipeline) {
        let Some(instances) = c.instances.as_ref() else { return };
        passe.set_bind_group(0, &c.groupe, &[]);
        passe.set_pipeline(pipeline);
        passe.set_vertex_buffer(1, instances.slice(..));
        for appel in appels {
            match appel {
                Appel::Traits { premier, sommets, instance } => {
                    let Some(t) = &c.traits else { continue };
                    passe.set_vertex_buffer(0, t.slice(..));
                    passe.draw(*premier..*premier + *sommets, *instance..*instance + 1);
                }
                Appel::Aretes { maillage, sommets, instance, liste } => {
                    let Some(a) = self.tampon_aretes(maillage, *liste) else { continue };
                    passe.set_vertex_buffer(0, a.slice(..));
                    passe.draw(0..*sommets, *instance..*instance + 1);
                }
                _ => {}
            }
        }
    }

    /// Le tampon des aretes d'un `Appel::Aretes`.
    fn tampon_aretes(&self, maillage: &(u64, MeshId), liste: ListeAretes) -> Option<&wgpu::Buffer> {
        let g = self.maillages.get(maillage)?;
        match liste {
            ListeAretes::Maillage => g.aretes.as_ref().map(|a| &a.tampon),
            ListeAretes::Surlignes => g.surlignes.as_ref()?.aretes.as_ref().map(|a| &a.tampon),
            ListeAretes::FilSurligne => g.surlignes.as_ref()?.fil.as_ref()?.as_ref().map(|f| &f.0),
        }
    }

    /// La surbrillance par identifiants (`set_id_highlight`) : pour chaque
    /// maillage concerne (charge, a jour, avec ses identifiants), les coins
    /// de ses triangles choisis par morceau ; puis, une fois ses voisinages
    /// prets (hors du fil de l'interface, une fois par geometrie), les aretes
    /// et le fil de fer de la partie choisie. Rien n'est recalcule tant que
    /// ni le choix ni le maillage ne changent.
    fn surligner(&mut self, device: &wgpu::Device, vue: &View3d, ici: bool, fil: bool) {
        let s = vue.surbrillance_ids.as_ref();
        // Ceux qui ne sont plus surlignes : plus rien.
        for (k, g) in self.maillages.iter_mut().filter(|(k, _)| k.0 == vue.id) {
            if s.is_none_or(|s| !s.maillages.contains(&k.1)) {
                g.surlignes = None;
            }
        }
        self.voisins.retain(|k, (v, _)| k.0 != vue.id || vue.maillages.get(&k.1).is_some_and(|m| m.version == *v));
        let Some(s) = s else {
            self.atelier_voisins.oublier(|k| k.0 != vue.id);
            return;
        };
        self.atelier_voisins.oublier(|k| k.0 != vue.id || s.maillages.contains(&k.1));
        let veut_aretes = !fil && (s.aretes || s.style == Style::Wire);
        for id in &s.maillages {
            let k = (vue.id, *id);
            let Some(m) = vue.maillages.get(id) else { continue };
            let Some(ids) = m.ids_triangles.as_deref() else { continue };
            if m.instance.style == Style::Hidden || s.style == Style::Hidden {
                continue;
            }
            let Some(g) = self.maillages.get_mut(&k) else { continue };
            if g.version != m.version {
                continue;
            }
            let cle = (s.version, m.version, m.version_ids);
            if g.surlignes.as_ref().is_none_or(|x| x.cle != cle) {
                let faces = g
                    .morceaux
                    .iter()
                    .map(|mc| {
                        let mut coins = vec![];
                        for t in (mc.t0..mc.t1).filter(|&t| s.ensemble.contient(ids[t])) {
                            coins.extend_from_slice(&MaillageGpu::coins(&m.geometrie, t, mc.t0, &mc.sources));
                        }
                        tampon_indices(device, &coins)
                    })
                    .collect();
                g.surlignes = Some(Surlignes { cle, faces, aretes: None, fil: None });
            }
            // Les aretes (hors fil de fer) et le fil de fer : seulement ce qui
            // se dessine, une fois par choix.
            let manque = |sl: &Surlignes| (veut_aretes && sl.aretes.is_none()) || (fil && sl.fil.is_none());
            if !g.surlignes.as_ref().is_some_and(manque) {
                continue;
            }
            // Les voisinages : gardes, ou calcules (une fois par geometrie).
            let voisins = match self.voisins.get(&k) {
                Some((v, a)) if *v == m.version => Some(a.clone()),
                _ => {
                    let geometrie = m.geometrie.clone();
                    let pret = self.atelier_voisins.obtenir(k, m.version, ici, move || Arc::new(voisinages(&geometrie, COPLANAIRES)));
                    if let Some(a) = &pret {
                        self.voisins.insert(k, (m.version, a.clone()));
                    }
                    pret
                }
            };
            let Some(voisins) = voisins else { continue };
            let Some(g) = self.maillages.get_mut(&k) else { continue };
            let Some(sl) = g.surlignes.as_mut() else { continue };
            let choisi = |t: u32| s.ensemble.contient(ids[t as usize]);
            let sommets = |genre: Genre| {
                let (aretes, vives) = aretes_choisies(&voisins, choisi, genre);
                let mut sommets: Vec<SommetTrait> = aretes.iter().map(|&i| SommetTrait { position: m.geometrie.positions[i as usize], couleur: [1.0; 4] }).collect();
                sommets.truncate(LIMITE / std::mem::size_of::<SommetTrait>() / 2 * 2);
                (sommets, vives as u32)
            };
            if veut_aretes && sl.aretes.is_none() {
                sl.aretes = Some(Aretes::charger(device, sommets(if s.style == Style::Wire { Genre::Toutes } else { Genre::Vives })));
            }
            if fil && sl.fil.is_none() {
                let (sommets, _) = sommets(Genre::Fil);
                sl.fil = Some((!sommets.is_empty()).then(|| {
                    let n = sommets.len() as u32;
                    (device.create_buffer_init(&wgpu::util::BufferInitDescriptor { label: Some("view3d fil surligne"), contents: bytemuck::cast_slice(&sommets), usage: wgpu::BufferUsages::VERTEX }), n)
                }));
            }
        }
    }

    fn dessiner<'p>(&'p self, passe: &mut wgpu::RenderPass<'p>, c: &'p Cible, appels: &'p [Appel]) {
        let instances = c.instances.as_ref();
        passe.set_bind_group(0, &c.groupe, &[]);
        for appel in appels {
            match appel {
                Appel::Faces { maillage, morceau, translucides, passe_translucide, croquis, profondeur, ombree, instance, surlignes } => {
                    let Some(g) = self.maillages.get(maillage) else { continue };
                    let Some(mc) = g.morceaux.get(*morceau) else { continue };
                    let liste = if *surlignes {
                        g.surlignes.as_ref().and_then(|s| s.faces.get(*morceau)).and_then(|f| f.as_ref())
                    } else if *translucides {
                        mc.translucides.as_ref()
                    } else {
                        mc.opaques.as_ref()
                    };
                    let Some((indices, n)) = liste else { continue };
                    passe.set_pipeline(if *profondeur {
                        &self.profondeur_seule
                    } else if *croquis && *passe_translucide {
                        &self.faces_fantomes
                    } else if *croquis {
                        &self.faces_croquis
                    } else if *passe_translucide {
                        &self.translucides
                    } else if *ombree {
                        &self.faces_ombrees
                    } else {
                        &self.faces
                    });
                    if *ombree {
                        passe.set_bind_group(1, &self.ombres.groupe, &[]);
                    }
                    passe.set_vertex_buffer(0, mc.sommets.slice(..));
                    passe.set_vertex_buffer(1, mc.couleurs.slice(..));
                    let Some(instances) = instances else { continue };
                    passe.set_vertex_buffer(2, instances.slice(..));
                    passe.set_index_buffer(indices.slice(..), wgpu::IndexFormat::Uint32);
                    passe.draw_indexed(0..*n, 0, *instance..*instance + 1);
                    self.triangles.fetch_add(u64::from(*n / 3), std::sync::atomic::Ordering::Relaxed);
                }
                Appel::Sol => {
                    passe.set_pipeline(&self.sol);
                    passe.set_bind_group(1, &self.ombres.groupe, &[]);
                    passe.draw(0..6, 0..1);
                }
                Appel::Fil { maillage, morceau, instance } => {
                    let Some(g) = self.maillages.get(maillage) else { continue };
                    let (Some(mc), Some(tampons)) = (g.morceaux.get(*morceau), g.fil.as_ref().and_then(|f| f.get(*morceau))) else { continue };
                    let Some(instances) = instances else { continue };
                    passe.set_pipeline(&self.fil);
                    passe.set_vertex_buffer(0, mc.sommets.slice(..));
                    passe.set_vertex_buffer(1, mc.couleurs.slice(..));
                    passe.set_vertex_buffer(2, instances.slice(..));
                    for (indices, n) in tampons {
                        passe.set_index_buffer(indices.slice(..), wgpu::IndexFormat::Uint32);
                        passe.draw_indexed(0..*n, 0, *instance..*instance + 1);
                    }
                }
                Appel::Aretes { maillage, sommets, instance, liste } => {
                    let Some(a) = self.tampon_aretes(maillage, *liste) else { continue };
                    passe.set_pipeline(&self.traits);
                    passe.set_vertex_buffer(0, a.slice(..));
                    let Some(instances) = instances else { continue };
                    passe.set_vertex_buffer(1, instances.slice(..));
                    passe.draw(0..*sommets, *instance..*instance + 1);
                }
                Appel::Dessus { pipeline, premier, sommets } => {
                    let Some(t) = &c.dessus else { continue };
                    passe.set_pipeline(&self.dessus[*pipeline]);
                    passe.set_vertex_buffer(0, t.slice(..));
                    passe.draw(*premier..*premier + *sommets, 0..1);
                }
                Appel::Reperes { sommets } => {
                    let Some(r) = &c.reperes else { continue };
                    passe.set_pipeline(&self.reperes);
                    passe.set_vertex_buffer(0, r.slice(..));
                    passe.draw(0..*sommets, 0..1);
                }
                Appel::Traits { premier, sommets, instance } => {
                    let Some(t) = &c.traits else { continue };
                    passe.set_pipeline(&self.traits);
                    passe.set_vertex_buffer(0, t.slice(..));
                    let Some(instances) = instances else { continue };
                    passe.set_vertex_buffer(1, instances.slice(..));
                    passe.draw(*premier..*premier + *sommets, *instance..*instance + 1);
                }
            }
        }
    }

    /// Dessine `vue` hors fenetre, avec un peripherique a soi (cree une fois).
    /// `echantillons` : par pixel, en `RenderStyle::RayTraced`.
    pub(crate) fn hors_ecran(vue: &View3d, largeur: u32, hauteur: u32, echantillons: u32) -> Result<Image, String> {
        let materiel = MATERIEL.get_or_init(|| {
            let instance = wgpu::Instance::new(&wgpu::InstanceDescriptor { backends: wgpu::Backends::all(), ..Default::default() });
            let adaptateur = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
                power_preference: wgpu::PowerPreference::HighPerformance,
                force_fallback_adapter: false,
                compatible_surface: None,
            }))
            .map_err(|_| "view3d : aucun adaptateur graphique pour le rendu hors fenetre")?;
            let (device, queue) = pollster::block_on(adaptateur.request_device(
                &wgpu::DeviceDescriptor { label: Some("rust_ui view3d"), required_features: wgpu::Features::empty(), required_limits: adaptateur.limits(), ..Default::default() },
            ))
            .map_err(|e| format!("view3d : {e}"))?;
            surveiller(&device, "hors fenetre");
            let mut gpu = Gpu::new(&device, FORMAT_IMAGE);
            gpu.hors_ecran = true;
            Ok(Mutex::new((device, queue, gpu)))
        });
        let materiel = materiel.as_ref().map_err(|e| e.clone())?;
        let mut verrou = materiel.lock().map_err(|_| "view3d : rendu hors fenetre empoisonne".to_string())?;
        let (device, queue, gpu) = &mut *verrou;

        let texture = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("view3d image"),
            size: wgpu::Extent3d { width: largeur, height: hauteur, depth_or_array_layers: 1 },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: FORMAT_IMAGE,
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::COPY_SRC,
            view_formats: &[],
        });
        let cible = texture.create_view(&Default::default());
        gpu.profondeur(device, largeur, hauteur);
        let cle = u64::MAX - vue.id;
        gpu.preparer(device, queue, vue, cle, [0.0, 0.0, largeur as f32, hauteur as f32], 1.0);
        // Rendu : les echantillons par envois (un envoi trop long ferait
        // abandonner le pilote), puis l'affichage de leur moyenne.
        if gpu.cibles.get(&cle).is_some_and(|c| c.rendu.is_some() && c.par_pont)
            && let Some(Some(p)) = gpu.pont.as_mut()
        {
            p.accumuler(queue, cle, echantillons);
        } else if gpu.cibles.get(&cle).is_some_and(|c| c.rendu.is_some())
            && let Some(t) = gpu.traceur.as_mut()
        {
            let (mut n, mut precedent) = (0, None);
            while n < echantillons {
                let k = super::Traceur::par_envoi(precedent).min(echantillons - n);
                n = t.lot(queue, cle, k);
                let debut = std::time::Instant::now();
                let mut e = device.create_command_encoder(&wgpu::CommandEncoderDescriptor { label: Some("view3d rendu") });
                t.lancer(&mut e, cle);
                queue.submit([e.finish()]);
                let _ = device.poll(wgpu::PollType::wait_indefinitely());
                precedent = Some((k, debut.elapsed().as_secs_f64() * 1000.0));
            }
            t.lot(queue, cle, 0);
        }
        let lin = |c: f32| c.clamp(0.0, 1.0).powf(2.2) as f64;
        let f = vue.fond_effectif();
        let fond = wgpu::Color { r: lin(f[0]), g: lin(f[1]), b: lin(f[2]), a: f[3] as f64 };

        let ligne = largeur * 4;
        let ligne_alignee = ligne.div_ceil(wgpu::COPY_BYTES_PER_ROW_ALIGNMENT) * wgpu::COPY_BYTES_PER_ROW_ALIGNMENT;
        let lecture = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("view3d lecture"),
            size: (ligne_alignee * hauteur) as u64,
            usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ,
            mapped_at_creation: false,
        });
        let mut encodeur = device.create_command_encoder(&wgpu::CommandEncoderDescriptor { label: Some("view3d image") });
        gpu.passe(&mut encodeur, &cible, cle, [0, 0, largeur, hauteur], Some(fond));
        // Une scene vide n'a pas de passe : le fond seul.
        // (En croquis, la passe des contours a deja mis le papier.)
        if gpu.cibles.get(&cle).is_none_or(|c| c.instances.is_none() && c.croquis.is_none() && c.rendu.is_none()) {
            encodeur.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: Some("view3d fond"),
                color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                    view: &cible,
                    depth_slice: None,
                    resolve_target: None,
                    ops: wgpu::Operations { load: wgpu::LoadOp::Clear(fond), store: wgpu::StoreOp::Store },
                })],
                depth_stencil_attachment: None,
                timestamp_writes: None,
                occlusion_query_set: None,
            });
        }
        encodeur.copy_texture_to_buffer(
            wgpu::TexelCopyTextureInfo { texture: &texture, mip_level: 0, origin: wgpu::Origin3d::ZERO, aspect: wgpu::TextureAspect::All },
            wgpu::TexelCopyBufferInfo { buffer: &lecture, layout: wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some(ligne_alignee), rows_per_image: Some(hauteur) } },
            wgpu::Extent3d { width: largeur, height: hauteur, depth_or_array_layers: 1 },
        );
        queue.submit([encodeur.finish()]);
        let tranche = lecture.slice(..);
        let (envoi, reception) = std::sync::mpsc::channel();
        tranche.map_async(wgpu::MapMode::Read, move |r| {
            let _ = envoi.send(r);
        });
        let _ = device.poll(wgpu::PollType::wait_indefinitely());
        reception.recv().map_err(|e| e.to_string())?.map_err(|e| format!("view3d : lecture de l'image : {e}"))?;
        let mut rgba = Vec::with_capacity((ligne * hauteur) as usize);
        {
            let donnees = tranche.get_mapped_range();
            for j in 0..hauteur as usize {
                let debut = j * ligne_alignee as usize;
                rgba.extend_from_slice(&donnees[debut..debut + ligne as usize]);
            }
        }
        lecture.unmap();
        gpu.cibles.remove(&cle);
        Ok(Image { width: largeur, height: hauteur, rgba })
    }
}

/// Un morceau calcule sur le CPU (hors du fil de l'interface), pas encore
/// envoye au GPU : sommets, couleurs, indices opaques et translucides.
#[cfg(feature = "view3d")]
struct MorceauCpu {
    t0: usize,
    t1: usize,
    sources: Sources,
    sommets: Vec<Sommet>,
    couleurs: Vec<[f32; 4]>,
    opaques: Vec<u32>,
    translucides: Vec<u32>,
}

/// Un maillage calcule sur le CPU, pour les versions `version`, `version_couleurs`.
#[cfg(feature = "view3d")]
struct MaillageCpu {
    version: u64,
    version_couleurs: u64,
    morceaux: Vec<MorceauCpu>,
}

/// Le metal d'une piece pour le shader des faces (params.w) : 0 sans metal ;
/// sinon la part metallique en centiemes (partie entiere, au moins 1) plus
/// la rugosite (partie decimale).
#[cfg(feature = "view3d")]
fn metal(m: &super::Material) -> f32 {
    let part = (m.metallic.clamp(0.0, 1.0) * 100.0).round();
    if part < 1.0 {
        return 0.0;
    }
    part + m.roughness.clamp(0.0, 0.99)
}

#[cfg(feature = "view3d")]
fn tampon_indices(device: &wgpu::Device, indices: &[u32]) -> Option<(wgpu::Buffer, u32)> {
    (!indices.is_empty()).then(|| {
        let b = device.create_buffer_init(&wgpu::util::BufferInitDescriptor { label: Some("view3d indices"), contents: bytemuck::cast_slice(indices), usage: wgpu::BufferUsages::INDEX });
        (b, indices.len() as u32)
    })
}

#[cfg(feature = "view3d")]
impl MaillageGpu {
    /// Le travail long, sur le CPU (n'importe quel fil).
    fn calculer(g: &Geometrie, couleurs: Option<&[[f32; 4]]>, version: u64, version_couleurs: u64) -> MaillageCpu {
        let morceaux = Self::decouper(g)
            .into_iter()
            .map(|(t0, t1, sources)| {
                let sommets = Self::sommets(g, t0, t1, &sources);
                let c = Self::couleurs(g, couleurs, t0, t1, &sources);
                let (opaques, translucides) = Self::trier(g, couleurs, t0, t1, &sources);
                MorceauCpu { t0, t1, sources, sommets, couleurs: c, opaques, translucides }
            })
            .collect();
        MaillageCpu { version, version_couleurs, morceaux }
    }

    /// L'envoi au GPU (fil de l'interface).
    fn charger(device: &wgpu::Device, cpu: MaillageCpu) -> Self {
        let morceaux = cpu
            .morceaux
            .into_iter()
            .map(|mc| {
                let sommets = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
                    label: Some("view3d sommets"),
                    contents: bytemuck::cast_slice(&mc.sommets),
                    usage: wgpu::BufferUsages::VERTEX,
                });
                let couleurs = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
                    label: Some("view3d couleurs"),
                    contents: bytemuck::cast_slice(&mc.couleurs),
                    usage: wgpu::BufferUsages::VERTEX | wgpu::BufferUsages::COPY_DST,
                });
                Morceau { t0: mc.t0, t1: mc.t1, sources: mc.sources, sommets, couleurs, opaques: tampon_indices(device, &mc.opaques), translucides: tampon_indices(device, &mc.translucides) }
            })
            .collect();
        MaillageGpu { version: cpu.version, version_couleurs: cpu.version_couleurs, morceaux, aretes: None, fil: None, vu: 0, surlignes: None }
    }

    /// Nouvelles couleurs : seules les couleurs et les listes de triangles
    /// (opaques / translucides) sont rechargees.
    fn recolorer(&mut self, device: &wgpu::Device, queue: &wgpu::Queue, m: &Maillage) {
        let couleurs = m.couleurs.as_deref().map(|c| c.as_slice());
        for mc in &mut self.morceaux {
            let c = Self::couleurs(&m.geometrie, couleurs, mc.t0, mc.t1, &mc.sources);
            queue.write_buffer(&mc.couleurs, 0, bytemuck::cast_slice(&c));
            let (opaques, translucides) = Self::trier(&m.geometrie, couleurs, mc.t0, mc.t1, &mc.sources);
            mc.opaques = tampon_indices(device, &opaques);
            mc.translucides = tampon_indices(device, &translucides);
        }
        self.version_couleurs = m.version_couleurs;
    }

    /// Les triangles en morceaux dont aucun tampon ne depasse `LIMITE`.
    fn decouper(g: &Geometrie) -> Vec<(usize, usize, Sources)> {
        let triangles = g.indices.len() / 3;
        if g.normales.is_none() {
            // Trois sommets (24 octets) et trois indices par triangle.
            let par_morceau = (LIMITE / (3 * std::mem::size_of::<Sommet>())).max(1);
            return (0..triangles.div_ceil(par_morceau).max(1))
                .map(|k| (k * par_morceau, ((k + 1) * par_morceau).min(triangles), Sources::Deplie))
                .collect();
        }
        if g.positions.len() * std::mem::size_of::<Sommet>() <= LIMITE && g.indices.len() * 4 <= LIMITE {
            return vec![(0, triangles, Sources::Identite)];
        }
        let max_sommets = LIMITE / std::mem::size_of::<Sommet>();
        let mut morceaux = vec![];
        let mut t0 = 0;
        while t0 < triangles {
            let mut table: HashMap<u32, u32> = HashMap::new();
            let (mut sources, mut coins) = (vec![], vec![]);
            let mut t = t0;
            while t < triangles && sources.len() + 3 <= max_sommets && coins.len() * 4 + 12 <= LIMITE {
                for &i in &g.indices[3 * t..3 * t + 3] {
                    let local = *table.entry(i).or_insert_with(|| {
                        sources.push(i);
                        sources.len() as u32 - 1
                    });
                    coins.push(local);
                }
                t += 1;
            }
            morceaux.push((t0, t, Sources::Table(sources, coins)));
            t0 = t;
        }
        morceaux
    }

    /// Le fil de fer polygonal, par morceau `(t0, t1, source)` : les cotes
    /// des polygones (deux indices par segment), dans les sommets du
    /// morceau. Sommets soudes par position, chaque cote une fois ; un cote
    /// entre deux triangles du meme plan (normales a moins de `COPLANAIRES`,
    /// dans le meme sens) ne se dessine pas : pas de diagonales de la
    /// triangulation. Bords, plis et cotes entre facettes d'une surface
    /// courbe restent. Un triangle degenere (sans normale) est du plan de
    /// son voisin.
    fn fil(g: &Geometrie, morceaux: &[(usize, usize, SourceFil)]) -> Vec<Vec<u32>> {
        let gardes = Self::cotes_du_fil(g);
        morceaux
            .iter()
            .map(|(t0, t1, source)| {
                let mut segments = Vec::with_capacity(2 * (t1 - t0));
                for (t, &garde) in gardes.iter().enumerate().take(*t1).skip(*t0).filter(|(_, g)| **g != 0) {
                    let [a, b, c] = match source {
                        SourceFil::Identite => [g.indices[3 * t], g.indices[3 * t + 1], g.indices[3 * t + 2]],
                        SourceFil::Deplie => {
                            let k = (3 * (t - t0)) as u32;
                            [k, k + 1, k + 2]
                        }
                        SourceFil::Table(coins) => {
                            let k = 3 * (t - t0);
                            [coins[k], coins[k + 1], coins[k + 2]]
                        }
                    };
                    for (k, (u, v)) in [(a, b), (b, c), (c, a)].into_iter().enumerate() {
                        if garde & (1 << k) != 0 {
                            segments.extend_from_slice(&[u, v]);
                        }
                    }
                }
                segments
            })
            .collect()
    }

    /// Les cotes du fil de fer polygonal : pour chaque triangle, un bit par
    /// cote (`a b`, `b c`, `c a`) a dessiner.
    fn cotes_du_fil(g: &Geometrie) -> Vec<u8> {
        let triangles = g.indices.len() / 3;
        let mut soudure: HashMap<[u32; 3], u32> = HashMap::with_capacity(g.positions.len());
        let canonique: Vec<u32> = g.positions.iter().enumerate().map(|(i, p)| *soudure.entry(p.map(|v| (v + 0.0).to_bits())).or_insert(i as u32)).collect();
        drop(soudure);
        let point = |i: u32| Vec3::from(g.positions[i as usize]);
        // La normale de chaque triangle (zero s'il est degenere).
        let normales: Vec<Vec3> = g
            .indices
            .chunks_exact(3)
            .map(|tri| {
                let [pa, pb, pc] = [tri[0], tri[1], tri[2]].map(point);
                let n = (pb - pa).cross(pc - pa);
                let cote = (pb - pa).length_squared().max((pc - pb).length_squared()).max((pa - pc).length_squared());
                if n.length_squared() <= 1e-14 * cote * cote { Vec3::ZERO } else { n.normalize() }
            })
            .collect();
        // (cote soude, triangle et cote), tries par cote.
        let mut cotes: Vec<(u64, u32)> = Vec::with_capacity(3 * triangles);
        for (t, tri) in g.indices.chunks_exact(3).enumerate() {
            let [a, b, c] = [tri[0], tri[1], tri[2]].map(|i| canonique[i as usize]);
            for (k, (u, v)) in [(a, b), (b, c), (c, a)].into_iter().enumerate() {
                if u != v {
                    cotes.push(((u64::from(u.min(v)) << 32) | u64::from(u.max(v)), (3 * t + k) as u32));
                }
            }
        }
        drop(canonique);
        cotes.sort_unstable();
        let mut gardes = vec![0u8; triangles];
        let mut debut = 0;
        while debut < cotes.len() {
            let mut fin = debut + 1;
            while fin < cotes.len() && cotes[fin].0 == cotes[debut].0 {
                fin += 1;
            }
            let normale = |e: (u64, u32)| normales[(e.1 / 3) as usize];
            let (n0, n1) = (normale(cotes[debut]), if fin - debut == 2 { normale(cotes[debut + 1]) } else { Vec3::ZERO });
            let plat = fin - debut == 2 && (n0 == Vec3::ZERO || n1 == Vec3::ZERO || n0.dot(n1) > COPLANAIRES);
            if !plat {
                let premier = cotes[debut].1;
                gardes[(premier / 3) as usize] |= 1 << (premier % 3);
            }
            debut = fin;
        }
        gardes
    }

    /// L'envoi du fil de fer au GPU (fil de l'interface), en tampons d'au
    /// plus `LIMITE` (un nombre pair d'indices).
    fn charger_fil(device: &wgpu::Device, fil: Vec<Vec<u32>>) -> Vec<Vec<(wgpu::Buffer, u32)>> {
        fil.iter().map(|segments| segments.chunks(LIMITE / 8 * 2).filter_map(|t| tampon_indices(device, t)).collect()).collect()
    }

    fn sommets(g: &Geometrie, t0: usize, t1: usize, sources: &Sources) -> Vec<Sommet> {
        let p = |i: u32| g.positions[i as usize];
        let n = |i: u32| g.normales.as_ref().map(|n| n[i as usize]).unwrap_or([0.0, 0.0, 1.0]);
        match sources {
            Sources::Identite => g.positions.iter().enumerate().map(|(i, _)| Sommet { position: p(i as u32), normale: n(i as u32) }).collect(),
            Sources::Table(s, _) => s.iter().map(|&i| Sommet { position: p(i), normale: n(i) }).collect(),
            Sources::Deplie => (t0..t1)
                .flat_map(|t| {
                    let tri = &g.indices[3 * t..3 * t + 3];
                    let [a, b, c] = [tri[0], tri[1], tri[2]].map(|i| Vec3::from(p(i)));
                    let normale: [f32; 3] = (b - a).cross(c - a).normalize_or_zero().into();
                    [tri[0], tri[1], tri[2]].map(|i| Sommet { position: p(i), normale })
                })
                .collect(),
        }
    }

    fn couleurs(g: &Geometrie, couleurs: Option<&[[f32; 4]]>, t0: usize, t1: usize, sources: &Sources) -> Vec<[f32; 4]> {
        let c = |i: u32| couleurs.map(|c| c[i as usize]).unwrap_or([1.0; 4]);
        match sources {
            Sources::Identite => (0..g.positions.len() as u32).map(c).collect(),
            Sources::Table(s, _) => s.iter().map(|&i| c(i)).collect(),
            Sources::Deplie => g.indices[3 * t0..3 * t1].iter().map(|&i| c(i)).collect(),
        }
    }

    /// Les coins du triangle `t` dans les sommets du morceau qui commence a `t0`.
    fn coins(g: &Geometrie, t: usize, t0: usize, sources: &Sources) -> [u32; 3] {
        match sources {
            Sources::Identite => [g.indices[3 * t], g.indices[3 * t + 1], g.indices[3 * t + 2]],
            Sources::Deplie => {
                let k = (3 * (t - t0)) as u32;
                [k, k + 1, k + 2]
            }
            Sources::Table(_, coins) => {
                let k = 3 * (t - t0);
                [coins[k], coins[k + 1], coins[k + 2]]
            }
        }
    }

    /// Repartit les triangles du morceau : opaques, ou translucides (un
    /// sommet au moins pas tout a fait opaque).
    fn trier(g: &Geometrie, couleurs: Option<&[[f32; 4]]>, t0: usize, t1: usize, sources: &Sources) -> (Vec<u32>, Vec<u32>) {
        let (mut opaques, mut translucides) = (vec![], vec![]);
        for t in t0..t1 {
            let originaux = &g.indices[3 * t..3 * t + 3];
            let locaux = Self::coins(g, t, t0, sources);
            let translucide = couleurs.is_some_and(|c| originaux.iter().any(|&i| c[i as usize][3] < 0.999));
            if translucide {
                translucides.extend_from_slice(&locaux);
            } else {
                opaques.extend_from_slice(&locaux);
            }
        }
        (opaques, translucides)
    }
}

#[cfg(feature = "view3d")]
impl Aretes {
    /// Les aretes, sommets soudes par position : vives (bord, ou angle de
    /// plus de 30 degres entre les faces) en tete, puis les autres.
    /// Le travail long, sur le CPU (n'importe quel fil) : les segments (vives
    /// en tete) et le nombre de sommets des vives.
    fn calculer(g: &Geometrie) -> (Vec<SommetTrait>, u32) {
        let mut soudure: HashMap<[u32; 3], u32> = HashMap::with_capacity(g.positions.len());
        let canonique: Vec<u32> = g
            .positions
            .iter()
            .enumerate()
            .map(|(i, p)| *soudure.entry(p.map(|v| (v + 0.0).to_bits())).or_insert(i as u32))
            .collect();
        // Arete -> (normale de la premiere face, nombre de faces, vive).
        let mut aretes: HashMap<(u32, u32), (Vec3, u32, bool)> = HashMap::new();
        let mut ordre: Vec<(u32, u32)> = vec![];
        for tri in g.indices.chunks_exact(3) {
            let [a, b, c] = [tri[0], tri[1], tri[2]].map(|i| canonique[i as usize]);
            let [pa, pb, pc] = [a, b, c].map(|i| Vec3::from(g.positions[i as usize]));
            let n = (pb - pa).cross(pc - pa).normalize_or_zero();
            for (u, v) in [(a, b), (b, c), (c, a)] {
                if u == v {
                    continue;
                }
                let cle = (u.min(v), u.max(v));
                match aretes.get_mut(&cle) {
                    Some(e) => {
                        e.1 += 1;
                        if e.0.dot(n) < 0.866 {
                            e.2 = true;
                        }
                    }
                    None => {
                        aretes.insert(cle, (n, 1, false));
                        ordre.push(cle);
                    }
                }
            }
        }
        let point = |i: u32| SommetTrait { position: g.positions[i as usize], couleur: [1.0; 4] };
        let (mut vives, mut autres) = (vec![], vec![]);
        for cle in ordre {
            let (_, n, vive) = aretes[&cle];
            let segment = [point(cle.0), point(cle.1)];
            if vive || n != 2 {
                vives.extend_from_slice(&segment);
            } else {
                autres.extend_from_slice(&segment);
            }
        }
        let nb_vives = vives.len() as u32;
        vives.extend(autres);
        // Pas plus d'un tampon : au-dela, les dernieres aretes (les moins vives) sautent.
        vives.truncate(LIMITE / std::mem::size_of::<SommetTrait>() / 2 * 2);
        (vives, nb_vives)
    }

    /// L'envoi au GPU (fil de l'interface).
    fn charger(device: &wgpu::Device, (vives, nb_vives): (Vec<SommetTrait>, u32)) -> Self {
        let toutes = vives.len() as u32;
        let contenu: &[u8] = if vives.is_empty() { &[0u8; 28] } else { bytemuck::cast_slice(&vives) };
        let tampon = device.create_buffer_init(&wgpu::util::BufferInitDescriptor { label: Some("view3d aretes"), contents: contenu, usage: wgpu::BufferUsages::VERTEX });
        Aretes { tampon, vives: nb_vives.min(toutes), toutes }
    }
}

/// Un morceau d'axe infini (`AxesStyle::SketchUp`).
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy)]
struct MorceauAxe {
    a: Vec3,
    b: Vec3,
    couleur: [f32; 4],
    /// 0 : profondeur vraie ; 1 : au fond (au-dela du plan lointain) ; 2 :
    /// devant tout (en deca du plan proche).
    profondeur: f32,
    /// Direction du morceau a l'ecran (pixels), pour le pointille.
    ecran: [f32; 2],
    pointille: bool,
    /// 0, 1, 2 : X, Y, Z.
    axe: usize,
}

/// Hauteur des noms des axes infinis (`set_axis_labels`), a l'ecran comme
/// dans `render`, en pixels logiques.
#[cfg(feature = "view3d")]
pub(crate) const LETTRE_AXES: f32 = 15.0;

/// L'encre des noms des axes, sans fond : gris fonce sur un fond clair, gris
/// clair sur un fond sombre (`View3d::fond_clair`).
#[cfg(feature = "view3d")]
pub(crate) fn encre_des_lettres(clair: bool) -> [u8; 3] {
    if clair { [55, 55, 65] } else { [215, 215, 220] }
}

/// Ou ecrire les noms des axes infinis X, Y, Z (`AxesStyle::SketchUp`),
/// dans une vue de `taille` pixels : le centre de chaque lettre (0, 1, 2 :
/// X, Y, Z), la ou le demi-axe positif sort de la vue, juste en deca du bord
/// et a cote du trait, du cote du centre ; s'il ne sort pas (point de fuite
/// dans la vue), au bout du morceau visible ; aucune pour un axe vu de bout.
/// `haut` : la hauteur d'une lettre ; `bandeaux` : pixels laisses libres en
/// haut et en bas.
#[cfg(feature = "view3d")]
pub(crate) fn places_des_lettres(vue: &View3d, taille: [f32; 2], haut: f32, bandeaux: f32) -> Vec<(usize, [f32; 2])> {
    if !(vue.axes && vue.style_axes == AxesStyle::SketchUp && vue.lettres_axes) {
        return vec![];
    }
    let (l, h) = (taille[0].max(1.0), taille[1].max(1.0));
    let camera = vue.camera;
    let (centre, rayon) = vue.sphere();
    let vue_proj = camera.projection(l / h, centre, rayon) * camera.vue();
    let morceaux = axes_infinis(&camera, vue_proj, camera.plans(centre, rayon), [l, h]);
    // Le centre de la lettre a au moins cette distance du bord (et des bandeaux).
    let marge = haut * 0.5 + haut * 0.25;
    let marge_y = marge + bandeaux;
    let pixel = |p: Vec3| {
        let c = vue_proj * p.extend(1.0);
        (c.w.abs() > 1e-12).then(|| glam::Vec2::new((c.x / c.w + 1.0) * 0.5 * l, (1.0 - c.y / c.w) * 0.5 * h))
    };
    let mut places = vec![];
    for k in 0..3 {
        // Le demi-axe positif a l'ecran : du debut de son premier morceau a la fin du dernier.
        let positifs: Vec<&MorceauAxe> = morceaux.iter().filter(|m| m.axe == k && !m.pointille).collect();
        let debut = positifs.iter().map(|m| m.a).min_by(|a, b| a.length().total_cmp(&b.length()));
        let fin = positifs.iter().map(|m| m.b).max_by(|a, b| a.length().total_cmp(&b.length()));
        let (Some(s), Some(e)) = (debut.and_then(pixel), fin.and_then(pixel)) else { continue };
        if s.distance(e) < 2.0 * haut {
            continue; // vu de bout
        }
        // Le segment [s, e] rogne a la vue retrecie des marges : la lettre a son bout cote e.
        let (mut t0, mut t1) = (0.0f32, 1.0f32);
        let d = e - s;
        for (p, q) in [(-d.x, s.x - marge), (d.x, l - marge - s.x), (-d.y, s.y - marge_y), (d.y, h - marge_y - s.y)] {
            if p.abs() < 1e-9 {
                if q < 0.0 {
                    t1 = -1.0;
                }
            } else if p < 0.0 {
                t0 = t0.max(q / p);
            } else {
                t1 = t1.min(q / p);
            }
        }
        if t1 <= t0 {
            continue; // le demi-axe ne passe pas dans la vue
        }
        let dir = d.normalize();
        let bout = s + d * t1;
        // A cote du trait, du cote du centre de la vue, et un peu en arriere.
        let mut n = glam::Vec2::new(-dir.y, dir.x);
        if n.dot(glam::Vec2::new(l, h) * 0.5 - bout) < 0.0 {
            n = -n;
        }
        let c = bout + n * haut * 0.75 - dir * haut * 0.3;
        let c = [c.x.clamp(marge, (l - marge).max(marge)), c.y.clamp(marge_y, (h - marge_y).max(marge_y))];
        // Cachee si une piece pleine passe devant son point sur l'axe (celui
        // du bout, au point de fuite pour un axe qui s'eloigne) : le rayon
        // de son centre touche une piece moins profonde que ce point.
        let mut axe = Vec3::ZERO;
        axe[k] = 1.0;
        let (o, r) = vue.rayon(bout.x, bout.y, l, h);
        let b = axe.dot(r);
        let point = if 1.0 - b * b > 1e-9 { axe * ((axe.dot(o) - b * r.dot(o)) / (1.0 - b * b)) } else { fin.unwrap_or(Vec3::ZERO) };
        let (o, r) = vue.rayon(c[0], c[1], l, h);
        let avant = camera.avant();
        if vue.lancer_opaque(o, r).is_some_and(|t| (Vec3::from(t.point) - o).dot(avant) < (point - o).dot(avant)) {
            continue;
        }
        places.push((k, c));
    }
    places
}

/// Ou poser les etiquettes (`View3d::set_overlay_labels`) dans une vue de
/// `taille` pixels : le centre de chacune (son rang dans la liste), la
/// projection de sa position ; aucune pour une position derriere la camera
/// (en perspective) ou non finie.
#[cfg(feature = "view3d")]
pub(crate) fn places_des_etiquettes(vue: &View3d, taille: [f32; 2]) -> Vec<(usize, [f32; 2])> {
    if vue.etiquettes.is_empty() {
        return vec![];
    }
    let (l, h) = (taille[0].max(1.0), taille[1].max(1.0));
    let (centre, rayon) = vue.sphere();
    let vue_proj = vue.camera.projection(l / h, centre, rayon) * vue.camera.vue();
    let mut places = vec![];
    for (k, e) in vue.etiquettes.iter().enumerate() {
        let c = vue_proj * Vec3::from(e.position).extend(1.0);
        if c.w.partial_cmp(&1e-9) != Some(std::cmp::Ordering::Greater) {
            continue;
        }
        let p = [(c.x / c.w + 1.0) * 0.5 * l, (1.0 - c.y / c.w) * 0.5 * h];
        if p[0].is_finite() && p[1].is_finite() {
            places.push((k, p));
        }
    }
    places
}

/// Les trois axes, droites infinies, decoupes par les plans de la camera :
/// entre les plans, la profondeur vraie (caches par le modele) ; au-dela du
/// lointain, jusque presque au point de fuite, au fond ; en deca du proche
/// (jusque pres de l'oeil en perspective), devant tout. `plans` : (proche, lointain) de
/// `Camera::plans` ; `taille` : la place en pixels.
#[cfg(feature = "view3d")]
fn axes_infinis(camera: &Camera, vue_proj: Mat4, plans: (f32, f32), taille: [f32; 2]) -> Vec<MorceauAxe> {
    const MARGE: f32 = 1.2;
    const COULEURS: [[f32; 3]; 3] = [[0.92, 0.12, 0.12], [0.1, 0.72, 0.1], [0.15, 0.3, 0.98]];
    let (proche, loin) = plans;
    let (oeil, avant) = (camera.oeil(), camera.avant());
    let tan = (camera.fov.to_radians() * 0.5).tan();
    let (l, h) = (taille[0].max(1.0), taille[1].max(1.0));
    let profondeur0 = (-oeil).dot(avant);
    // Assez loin pour sortir de l'image sur le cote.
    let largeur_vue = if camera.ortho { camera.demi_hauteur() } else { profondeur0.abs().max(proche) * tan };
    let cote = 4.0 * (oeil.length() + largeur_vue * (l / h + 1.0) + loin);
    let ecran = |p: Vec3| {
        let c = vue_proj * p.extend(1.0);
        [c.x / c.w * l * 0.5, -c.y / c.w * h * 0.5]
    };
    let mut morceaux = vec![];
    for (k, rgb) in COULEURS.into_iter().enumerate() {
        for signe in [1.0f32, -1.0] {
            let mut d = Vec3::ZERO;
            d[k] = signe;
            let dd = d.dot(avant);
            // Jusqu'ou aller : sortir de l'image, et (en perspective) arriver a
            // moins d'un pixel du point de fuite.
            let mut fin = cote;
            if !camera.ortho && dd > 1e-6 {
                let fuite = loin.max(oeil.length() * h / tan * 2.0) * 1e3;
                fin = fin.max((fuite - profondeur0) / dd);
            }
            let couleur = if signe > 0.0 { [rgb[0], rgb[1], rgb[2], 1.0] } else { [rgb[0] * 0.7, rgb[1] * 0.7, rgb[2] * 0.7, 0.55] };
            let pres_de_l_oeil = if camera.ortho { f32::NEG_INFINITY } else { proche * 1e-4 };
            // En deca du plan proche : devant tout. En perspective, jusque tout
            // pres de l'oeil (ce qui est derriere ne se voit pas).
            let zones = [(proche, loin, 0.0), (loin, f32::INFINITY, 1.0), (pres_de_l_oeil, proche, 2.0)];
            for (bas, haut, profondeur) in zones {
                // Les t de [0, fin] ou la profondeur est dans [bas, haut].
                let (mut t0, mut t1) = if dd.abs() < 1e-6 {
                    if profondeur0 < bas || profondeur0 > haut {
                        continue;
                    }
                    (0.0, fin)
                } else {
                    let (u, v) = ((bas - profondeur0) / dd, (haut - profondeur0) / dd);
                    (u.min(v).max(0.0), u.max(v).min(fin))
                };
                // Et dans l'image (avec une marge) : pas de sommet a des millions
                // de pixels, que le GPU decouperait mal.
                let (c0, c1) = (vue_proj * glam::Vec4::new(0.0, 0.0, 0.0, 1.0), vue_proj * d.extend(0.0));
                for (sx, sy) in [(1.0, 0.0), (-1.0, 0.0), (0.0, 1.0), (0.0, -1.0)] {
                    // MARGE * w - (sx * x + sy * y) >= 0, lineaire en t.
                    let f0 = MARGE * c0.w - sx * c0.x - sy * c0.y;
                    let f1 = MARGE * c1.w - sx * c1.x - sy * c1.y;
                    if f1.abs() < 1e-12 {
                        if f0 < 0.0 {
                            t1 = t0;
                        }
                    } else if f1 > 0.0 {
                        t0 = t0.max(-f0 / f1);
                    } else {
                        t1 = t1.min(-f0 / f1);
                    }
                }
                // Vide ou presque, relativement a sa propre place (pas a `fin`,
                // qui vaut des milliards pour un axe qui s'eloigne : le morceau
                // entre les plans, de quelques centaines, passait pour vide).
                if t1 - t0 <= t1.abs().max(t0.abs()) * 1e-6 {
                    continue;
                }
                let (a, b) = (d * t0, d * t1);
                let (ea, eb) = (ecran(a), ecran(b));
                let dir = glam::Vec2::new(eb[0] - ea[0], eb[1] - ea[1]).normalize_or_zero();
                morceaux.push(MorceauAxe { a, b, couleur, profondeur, ecran: dir.into(), pointille: signe < 0.0, axe: k });
            }
        }
    }
    morceaux
}

/// Tests : des images (`preparer`) jusqu'a ce que les pieces de `vue` soient
/// pretes (preparees hors de ce fil). Rend le temps total (ms) et le plus
/// long `preparer` (le gel du fil de l'interface).
/// iced 0.14 cree le pipeline d'une primitive lui-meme, au premier dessin.
#[cfg(feature = "view3d")]
impl iced::widget::shader::Pipeline for Gpu {
    fn new(device: &wgpu::Device, _queue: &wgpu::Queue, format: wgpu::TextureFormat) -> Self {
        surveiller(device, "fenetre");
        Gpu::new(device, format)
    }

    /// A chaque image de la fenetre, meme sans vue 3D affichee : la derniere
    /// vue fermee ne laisse rien non plus.
    fn trim(&mut self) {
        self.rendre_les_detruites();
        Gpu::rendre_hors_ecran();
    }
}

#[cfg(all(any(test, feature = "testing"), feature = "view3d"))]
pub(crate) fn attendre_les_preparations(gpu: &mut Gpu, device: &wgpu::Device, queue: &wgpu::Queue, vue: &View3d, cle: u64, place: [f32; 4]) -> (f64, f64) {
    let debut = std::time::Instant::now();
    let mut pire: f64 = 0.0;
    loop {
        let t = std::time::Instant::now();
        gpu.preparer(device, queue, vue, cle, place, 1.0);
        pire = pire.max(t.elapsed().as_secs_f64() * 1000.0);
        if vue.preparations.load(std::sync::atomic::Ordering::Relaxed) == 0 {
            break;
        }
        std::thread::sleep(std::time::Duration::from_millis(1));
    }
    let _ = device.poll(wgpu::PollType::wait_indefinitely());
    (debut.elapsed().as_secs_f64() * 1000.0, pire)
}

/// Mesure du rendu `RayTraced` a l'ecran, sans fenetre : le chemin du widget
/// (`preparer` puis `passe`, accumulation affichee) image par image, sur un
/// peripherique a soi. Rend, par image, le compte d'echantillons et sa duree
/// (ms, attente du GPU comprise), jusqu'a `rt_max` (ou 4000 images).
#[cfg(all(test, feature = "view3d"))]
pub(crate) fn mesurer_a_l_ecran(vue: &View3d, largeur: u32, hauteur: u32) -> Result<Vec<(u32, f64)>, String> {
    let instance = wgpu::Instance::new(&wgpu::InstanceDescriptor { backends: wgpu::Backends::all(), ..Default::default() });
    let adaptateur = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions { power_preference: wgpu::PowerPreference::HighPerformance, force_fallback_adapter: false, compatible_surface: None }))
        .map_err(|_| "view3d : aucun adaptateur graphique")?;
    // Comme iced : sans option (pas de mesure du temps par le GPU).
    let (device, queue) = pollster::block_on(adaptateur.request_device(&wgpu::DeviceDescriptor { label: None, required_features: wgpu::Features::empty(), required_limits: wgpu::Limits::default(), ..Default::default() }))
        .map_err(|e| e.to_string())?;
    let mut gpu = Gpu::new(&device, FORMAT_IMAGE);
    let texture = device.create_texture(&wgpu::TextureDescriptor {
        label: None,
        size: wgpu::Extent3d { width: largeur, height: hauteur, depth_or_array_layers: 1 },
        mip_level_count: 1,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D2,
        format: FORMAT_IMAGE,
        usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
        view_formats: &[],
    });
    let cible = texture.create_view(&Default::default());
    gpu.profondeur(&device, largeur, hauteur);
    // Les pieces d'abord (preparees hors de ce fil).
    attendre_les_preparations(&mut gpu, &device, &queue, vue, 1, [0.0, 0.0, largeur as f32, hauteur as f32]);
    let mut images = vec![];
    for _ in 0..4000 {
        let t = std::time::Instant::now();
        gpu.preparer(&device, &queue, vue, 1, [0.0, 0.0, largeur as f32, hauteur as f32], 1.0);
        let mut e = device.create_command_encoder(&Default::default());
        gpu.passe(&mut e, &cible, 1, [0, 0, largeur, hauteur], Some(wgpu::Color::BLACK));
        queue.submit([e.finish()]);
        let _ = device.poll(wgpu::PollType::wait_indefinitely());
        let n = vue.rt_compteur.load(std::sync::atomic::Ordering::Relaxed);
        images.push((n, t.elapsed().as_secs_f64() * 1000.0));
        if n == u32::MAX || n >= vue.rt_max {
            break;
        }
    }
    Ok(images)
}

/// Mesure d'une vue a l'ecran, sans fenetre (tests, a la main) : la duree des
/// preparations (ms, jusqu'aux pieces pretes), puis celle de `images` images
/// (ms chacune, attente du GPU comprise), la camera tournant d'un degre par image.
#[cfg(all(test, feature = "view3d"))]
pub(crate) fn mesurer_des_images(vue: &View3d, largeur: u32, hauteur: u32, images: usize) -> Result<(f64, Vec<f64>), String> {
    let instance = wgpu::Instance::new(&wgpu::InstanceDescriptor { backends: wgpu::Backends::all(), ..Default::default() });
    let adaptateur = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions { power_preference: wgpu::PowerPreference::HighPerformance, force_fallback_adapter: false, compatible_surface: None }))
        .map_err(|_| "view3d : aucun adaptateur graphique")?;
    let (device, queue) = pollster::block_on(adaptateur.request_device(&wgpu::DeviceDescriptor { label: None, required_features: wgpu::Features::empty(), required_limits: wgpu::Limits::default(), ..Default::default() }))
        .map_err(|e| e.to_string())?;
    let mut gpu = Gpu::new(&device, FORMAT_IMAGE);
    let texture = device.create_texture(&wgpu::TextureDescriptor {
        label: None,
        size: wgpu::Extent3d { width: largeur, height: hauteur, depth_or_array_layers: 1 },
        mip_level_count: 1,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D2,
        format: FORMAT_IMAGE,
        usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
        view_formats: &[],
    });
    let cible = texture.create_view(&Default::default());
    gpu.profondeur(&device, largeur, hauteur);
    let place = [0.0, 0.0, largeur as f32, hauteur as f32];
    let t = std::time::Instant::now();
    attendre_les_preparations(&mut gpu, &device, &queue, vue, 1, place);
    let preparation = t.elapsed().as_secs_f64() * 1000.0;
    let mut v = vue.clone();
    let mut durees = vec![];
    for _ in 0..images {
        v.camera.yaw += 1.0;
        let t = std::time::Instant::now();
        gpu.preparer(&device, &queue, &v, 1, place, 1.0);
        let mut e = device.create_command_encoder(&Default::default());
        gpu.passe(&mut e, &cible, 1, [0, 0, largeur, hauteur], Some(wgpu::Color::BLACK));
        queue.submit([e.finish()]);
        let _ = device.poll(wgpu::PollType::wait_indefinitely());
        durees.push(t.elapsed().as_secs_f64() * 1000.0);
    }
    Ok((preparation, durees))
}

/// Mesure d'un geste a l'ecran, sans fenetre (tests, a la main) : `bouger`
/// est applique a la vue a chacune des `images` premieres images, puis la vue
/// reste immobile jusqu'a `rt_max` echantillons (au plus 400 images). Rend,
/// par image, sa duree (ms, attente du GPU comprise) et les echantillons
/// accumules apres elle.
#[cfg(all(test, feature = "view3d"))]
pub(crate) fn mesurer_des_changements(vue: &View3d, largeur: u32, hauteur: u32, images: usize, bouger: impl Fn(&mut View3d, usize)) -> Result<Vec<(f64, u32)>, String> {
    let instance = wgpu::Instance::new(&wgpu::InstanceDescriptor { backends: wgpu::Backends::all(), ..Default::default() });
    let adaptateur = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions { power_preference: wgpu::PowerPreference::HighPerformance, force_fallback_adapter: false, compatible_surface: None }))
        .map_err(|_| "view3d : aucun adaptateur graphique")?;
    let (device, queue) = pollster::block_on(adaptateur.request_device(&wgpu::DeviceDescriptor { label: None, required_features: wgpu::Features::empty(), required_limits: adaptateur.limits(), ..Default::default() }))
        .map_err(|e| e.to_string())?;
    let mut gpu = Gpu::new(&device, FORMAT_IMAGE);
    let texture = device.create_texture(&wgpu::TextureDescriptor {
        label: None,
        size: wgpu::Extent3d { width: largeur, height: hauteur, depth_or_array_layers: 1 },
        mip_level_count: 1,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D2,
        format: FORMAT_IMAGE,
        usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
        view_formats: &[],
    });
    let cible = texture.create_view(&Default::default());
    gpu.profondeur(&device, largeur, hauteur);
    let place = [0.0, 0.0, largeur as f32, hauteur as f32];
    attendre_les_preparations(&mut gpu, &device, &queue, vue, 1, place);
    let mut v = vue.clone();
    let mut sortie = vec![];
    for i in 0..images + 400 {
        if i < images {
            bouger(&mut v, i);
        }
        let t = std::time::Instant::now();
        gpu.preparer(&device, &queue, &v, 1, place, 1.0);
        let mut e = device.create_command_encoder(&Default::default());
        gpu.passe(&mut e, &cible, 1, [0, 0, largeur, hauteur], Some(wgpu::Color::BLACK));
        queue.submit([e.finish()]);
        let _ = device.poll(wgpu::PollType::wait_indefinitely());
        let n = v.rt_compteur.load(std::sync::atomic::Ordering::Relaxed);
        sortie.push((t.elapsed().as_secs_f64() * 1000.0, n));
        if i >= images && n >= v.rt_max {
            break;
        }
    }
    Ok(sortie)
}

/// Preparations hors fenetre (ms), a l'ecran (jusqu'aux pieces pretes, plus long
/// `preparer`), ms par echantillon selon le lot, debruiteur, affichage.
#[cfg(all(test, feature = "view3d"))]
pub(crate) type Passes = (Vec<f64>, Vec<(f64, f64)>, Vec<(u32, f64)>, f64, f64);

/// Mesure du trace (tests, a la main) : chaque etape attendue a part, sur un
/// peripherique a soi. `vues` : la meme scene a des etats successifs
/// (chargement, puis changements) ; rend la duree de chaque preparation (ms :
/// CPU, arbres, envois), puis, sur la derniere, la duree d'un echantillon
/// pour des lots de `lots` echantillons, celle du debruiteur et celle de
/// l'affichage (meilleure de plusieurs).
#[cfg(all(test, feature = "view3d"))]
pub(crate) fn mesurer_les_passes(vues: &[View3d], largeur: u32, hauteur: u32, lots: &[u32]) -> Result<Passes, String> {
    let instance = wgpu::Instance::new(&wgpu::InstanceDescriptor { backends: wgpu::Backends::all(), ..Default::default() });
    let adaptateur = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions { power_preference: wgpu::PowerPreference::HighPerformance, force_fallback_adapter: false, compatible_surface: None }))
        .map_err(|_| "view3d : aucun adaptateur graphique")?;
    eprintln!("adaptateur : {:?}", adaptateur.get_info());
    let (device, queue) = pollster::block_on(adaptateur.request_device(&wgpu::DeviceDescriptor { label: None, required_features: wgpu::Features::empty(), required_limits: adaptateur.limits(), ..Default::default() }))
        .map_err(|e| e.to_string())?;
    let mut gpu = Gpu::new(&device, FORMAT_IMAGE);
    gpu.hors_ecran = true;
    let texture = device.create_texture(&wgpu::TextureDescriptor {
        label: None,
        size: wgpu::Extent3d { width: largeur, height: hauteur, depth_or_array_layers: 1 },
        mip_level_count: 1,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D2,
        format: FORMAT_IMAGE,
        usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
        view_formats: &[],
    });
    let cible = texture.create_view(&Default::default());
    gpu.profondeur(&device, largeur, hauteur);
    let (cle, place) = (7, [0.0, 0.0, largeur as f32, hauteur as f32]);
    let ms = |t: std::time::Instant| t.elapsed().as_secs_f64() * 1000.0;
    // A l'ecran (preparation hors du fil) : le temps jusqu'aux pieces pretes,
    // et le plus long `preparer` (le gel du fil de l'interface).
    let mut a_l_ecran = vec![];
    {
        let mut ecran = Gpu::new(&device, FORMAT_IMAGE);
        ecran.profondeur(&device, largeur, hauteur);
        for v in vues {
            a_l_ecran.push(attendre_les_preparations(&mut ecran, &device, &queue, v, 9, place));
        }
    }
    let mut preparations = vec![];
    for v in vues {
        let t = std::time::Instant::now();
        gpu.preparer(&device, &queue, v, cle, place, 1.0);
        let _ = device.poll(wgpu::PollType::wait_indefinitely());
        preparations.push(ms(t));
    }
    let mut echantillons = vec![];
    let debruiteur;
    {
        let t = gpu.traceur.as_mut().ok_or("view3d : pas de traceur")?;
        let lot = |t: &mut super::Traceur, k: u32| {
            t.lot(&queue, cle, k);
            let debut = std::time::Instant::now();
            let mut e = device.create_command_encoder(&Default::default());
            t.lancer(&mut e, cle);
            queue.submit([e.finish()]);
            let _ = device.poll(wgpu::PollType::wait_indefinitely());
            ms(debut)
        };
        lot(t, 1);
        for &k in lots {
            let meilleur = (0..3).map(|_| lot(t, k)).fold(f64::MAX, f64::min);
            echantillons.push((k, meilleur / k as f64));
        }
        t.lot(&queue, cle, 0);
        debruiteur = (0..5)
            .map(|_| {
                let debut = std::time::Instant::now();
                let mut e = device.create_command_encoder(&Default::default());
                t.debruiter(&mut e, cle);
                queue.submit([e.finish()]);
                let _ = device.poll(wgpu::PollType::wait_indefinitely());
                ms(debut)
            })
            .fold(f64::MAX, f64::min);
    }
    let affichage = (0..5)
        .map(|_| {
            let debut = std::time::Instant::now();
            let mut e = device.create_command_encoder(&Default::default());
            gpu.passe(&mut e, &cible, cle, [0, 0, largeur, hauteur], Some(wgpu::Color::BLACK));
            queue.submit([e.finish()]);
            let _ = device.poll(wgpu::PollType::wait_indefinitely());
            ms(debut)
        })
        .fold(f64::MAX, f64::min);
    Ok((preparations, a_l_ecran, echantillons, debruiteur, affichage))
}

/// Mesure d'un geste a l'ecran, sans fenetre : le chemin du widget image par
/// image, la camera de `vue` remplacee par `cameras[i]` a l'image `i`. Rend,
/// par image, le compte d'echantillons, sa duree (ms, attente du GPU
/// comprise) et l'image elle-meme pour celles que `lire` demande (lue apres
/// la mesure).
#[cfg(all(any(test, feature = "testing"), feature = "view3d"))]
pub(crate) fn mesurer_un_geste(vue: &View3d, largeur: u32, hauteur: u32, cameras: &[super::Camera], lire: &dyn Fn(usize) -> bool) -> Result<Vec<(u32, f64, Option<Image>)>, String> {
    let instance = wgpu::Instance::new(&wgpu::InstanceDescriptor { backends: wgpu::Backends::all(), ..Default::default() });
    let adaptateur = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions { power_preference: wgpu::PowerPreference::HighPerformance, force_fallback_adapter: false, compatible_surface: None }))
        .map_err(|_| "view3d : aucun adaptateur graphique")?;
    let (device, queue) = pollster::block_on(adaptateur.request_device(&wgpu::DeviceDescriptor { label: None, required_features: wgpu::Features::empty(), required_limits: wgpu::Limits::default(), ..Default::default() }))
        .map_err(|e| e.to_string())?;
    let mut gpu = Gpu::new(&device, FORMAT_IMAGE);
    let texture = device.create_texture(&wgpu::TextureDescriptor {
        label: None,
        size: wgpu::Extent3d { width: largeur, height: hauteur, depth_or_array_layers: 1 },
        mip_level_count: 1,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D2,
        format: FORMAT_IMAGE,
        usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::COPY_SRC,
        view_formats: &[],
    });
    let cible = texture.create_view(&Default::default());
    gpu.profondeur(&device, largeur, hauteur);
    let ligne = largeur * 4;
    let ligne_alignee = ligne.div_ceil(wgpu::COPY_BYTES_PER_ROW_ALIGNMENT) * wgpu::COPY_BYTES_PER_ROW_ALIGNMENT;
    let lecture = device.create_buffer(&wgpu::BufferDescriptor { label: None, size: (ligne_alignee * hauteur) as u64, usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ, mapped_at_creation: false });
    let mut v = vue.clone();
    // Les pieces d'abord (preparees hors de ce fil).
    v.camera = cameras.first().copied().unwrap_or(v.camera);
    attendre_les_preparations(&mut gpu, &device, &queue, &v, 1, [0.0, 0.0, largeur as f32, hauteur as f32]);
    let mut images = vec![];
    for (i, camera) in cameras.iter().enumerate() {
        v.camera = *camera;
        let t = std::time::Instant::now();
        gpu.preparer(&device, &queue, &v, 1, [0.0, 0.0, largeur as f32, hauteur as f32], 1.0);
        let mut e = device.create_command_encoder(&Default::default());
        gpu.passe(&mut e, &cible, 1, [0, 0, largeur, hauteur], Some(wgpu::Color::BLACK));
        queue.submit([e.finish()]);
        let _ = device.poll(wgpu::PollType::wait_indefinitely());
        let ms = t.elapsed().as_secs_f64() * 1000.0;
        let n = v.rt_compteur.load(std::sync::atomic::Ordering::Relaxed);
        let image = if lire(i) {
            let mut e = device.create_command_encoder(&Default::default());
            e.copy_texture_to_buffer(
                wgpu::TexelCopyTextureInfo { texture: &texture, mip_level: 0, origin: wgpu::Origin3d::ZERO, aspect: wgpu::TextureAspect::All },
                wgpu::TexelCopyBufferInfo { buffer: &lecture, layout: wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some(ligne_alignee), rows_per_image: Some(hauteur) } },
                wgpu::Extent3d { width: largeur, height: hauteur, depth_or_array_layers: 1 },
            );
            queue.submit([e.finish()]);
            let tranche = lecture.slice(..);
            tranche.map_async(wgpu::MapMode::Read, |_| {});
            let _ = device.poll(wgpu::PollType::wait_indefinitely());
            let mut rgba = Vec::with_capacity((ligne * hauteur) as usize);
            {
                let donnees = tranche.get_mapped_range();
                for j in 0..hauteur as usize {
                    rgba.extend_from_slice(&donnees[j * ligne_alignee as usize..j * ligne_alignee as usize + ligne as usize]);
                }
            }
            lecture.unmap();
            Some(Image { width: largeur, height: hauteur, rgba })
        } else {
            None
        };
        images.push((n, ms, image));
    }
    Ok(images)
}

/// Une passe sur la cible et la profondeur, chargees (`garder` : la
/// profondeur est gardee pour la suite).
#[cfg(feature = "view3d")]
fn passe_chargee<'e>(encodeur: &'e mut wgpu::CommandEncoder, nom: &str, cible: &'e wgpu::TextureView, profondeur: &'e wgpu::TextureView, garder: bool) -> wgpu::RenderPass<'e> {
    encodeur.begin_render_pass(&wgpu::RenderPassDescriptor {
        label: Some(nom),
        color_attachments: &[Some(wgpu::RenderPassColorAttachment { view: cible, depth_slice: None, resolve_target: None, ops: wgpu::Operations { load: wgpu::LoadOp::Load, store: wgpu::StoreOp::Store } })],
        depth_stencil_attachment: Some(wgpu::RenderPassDepthStencilAttachment {
            view: profondeur,
            depth_ops: Some(wgpu::Operations { load: wgpu::LoadOp::Load, store: if garder { wgpu::StoreOp::Store } else { wgpu::StoreOp::Discard } }),
            stencil_ops: None,
        }),
        timestamp_writes: None,
        occlusion_query_set: None,
    })
}

#[cfg(all(test, feature = "view3d"))]
mod preparation_differee {
    use super::*;
    use crate::view3d::{Instance, MeshData, MeshId, RenderStyle};

    /// Une grille de `n` x `n` x 2 triangles.
    fn grille(n: u32) -> MeshData {
        let positions = (0..=n).flat_map(|j| (0..=n).map(move |i| [i as f32 / n as f32, j as f32 / n as f32, 0.0])).collect();
        let mut indices = vec![];
        for j in 0..n {
            for i in 0..n {
                let (a, b) = (j * (n + 1) + i, (j + 1) * (n + 1) + i);
                indices.extend([a, b, a + 1, a + 1, b, b + 1]);
            }
        }
        MeshData { positions, indices, normals: None, colors: None }
    }

    /// Fil de fer polygonal : les cotes des polygones, chacun une fois ; pas
    /// les diagonales entre triangles du meme plan. Un cube : ses 12 aretes ;
    /// une grille pliee en toit : son contour et le pli ; un cylindre a
    /// facettes : ses bords et les cotes entre facettes ; un triangle degenere dans un plan :
    /// rien de plus.
    #[test]
    fn fil_polygonal() {
        let segments = |m: MeshData| -> Vec<[[f32; 3]; 2]> {
            let mut v = View3d::new();
            let id = v.add_mesh(m);
            let g = &v.maillages[&id].geometrie;
            let n = g.indices.len() / 3;
            let fil = MaillageGpu::fil(g, &[(0, n, SourceFil::Identite)]);
            fil[0].chunks_exact(2).map(|s| [g.positions[s[0] as usize], g.positions[s[1] as usize]]).collect()
        };
        // Un cube (8 sommets, 12 triangles).
        let positions: Vec<[f32; 3]> = (0..8).map(|i| [(i & 1) as f32, ((i >> 1) & 1) as f32, ((i >> 2) & 1) as f32]).collect();
        let indices = vec![0, 2, 1, 1, 2, 3, 4, 5, 6, 5, 7, 6, 0, 1, 4, 1, 5, 4, 2, 6, 3, 3, 6, 7, 0, 4, 2, 2, 4, 6, 1, 3, 5, 3, 7, 5];
        let cube = segments(MeshData { positions, indices, normals: None, colors: None });
        assert_eq!(cube.len(), 12, "{cube:?}");
        for [a, b] in &cube {
            let ecarts = (0..3).filter(|&k| a[k] != b[k]).count();
            assert_eq!(ecarts, 1, "une arete du cube, pas une diagonale : {a:?} {b:?}");
        }
        // Une grille de 10 x 10 pliee en toit au milieu.
        let mut toit = grille(10);
        for p in &mut toit.positions {
            p[2] = 0.5 - (p[0] - 0.5).abs();
        }
        assert_eq!(segments(toit).len(), 4 * 10 + 10);
        // Un cylindre ouvert a 16 facettes de 3 etages : les deux cercles du
        // bord et les cotes entre facettes ; pas les diagonales ni les
        // cercles entre etages (une facette est plane sur sa hauteur).
        let (f, e) = (16u32, 3u32);
        let positions = (0..=e).flat_map(|j| (0..f).map(move |i| {
            let a = i as f32 / f as f32 * std::f32::consts::TAU;
            [a.cos(), a.sin(), j as f32]
        })).collect();
        let mut indices = vec![];
        for j in 0..e {
            for i in 0..f {
                let (a, b, c, d) = (j * f + i, j * f + (i + 1) % f, (j + 1) * f + i, (j + 1) * f + (i + 1) % f);
                indices.extend([a, b, d, a, d, c]);
            }
        }
        assert_eq!(segments(MeshData { positions, indices, normals: None, colors: None }).len(), (2 * f + f * e) as usize);
        // Un carre : un triangle d'un cote de la diagonale, deux de l'autre
        // (coupee en son milieu), un triangle plat (degenere) entre eux, et
        // un sommet double (soude par position) : le contour seul.
        let positions = vec![[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [1.0, 1.0, 0.0], [0.0, 1.0, 0.0], [0.5, 0.5, 0.0], [1.0, 1.0, 0.0]];
        let indices = vec![0, 1, 2, 0, 2, 4, 0, 4, 3, 4, 5, 3];
        assert_eq!(segments(MeshData { positions, indices, normals: None, colors: None }).len(), 4);
    }

    /// A l'ecran, une piece se prepare hors du fil de l'interface : absente
    /// d'abord (nouvelle), puis la. Remplacee, elle garde son ancienne
    /// version jusqu'a ce que la nouvelle soit prete ; de meme pour l'arbre
    /// du rendu `RayTraced`. Chaque image se dessine en attendant.
    #[test]
    fn une_piece_se_prepare_hors_du_fil() {
        let instance = wgpu::Instance::new(&wgpu::InstanceDescriptor { backends: wgpu::Backends::all(), ..Default::default() });
        let Ok(adaptateur) = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions { power_preference: wgpu::PowerPreference::HighPerformance, force_fallback_adapter: false, compatible_surface: None })) else {
            eprintln!("pas de GPU, test saute");
            return;
        };
        let (device, queue) = pollster::block_on(adaptateur.request_device(&wgpu::DeviceDescriptor { label: None, required_features: wgpu::Features::empty(), required_limits: wgpu::Limits::default(), ..Default::default() })).unwrap();
        let mut gpu = Gpu::new(&device, FORMAT_IMAGE);
        let (l, h) = (160u32, 120u32);
        let texture = device.create_texture(&wgpu::TextureDescriptor {
            label: None,
            size: wgpu::Extent3d { width: l, height: h, depth_or_array_layers: 1 },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: FORMAT_IMAGE,
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
            view_formats: &[],
        });
        let cible = texture.create_view(&Default::default());
        gpu.profondeur(&device, l, h);
        let place = [0.0, 0.0, l as f32, h as f32];
        let mut image = |gpu: &mut Gpu, v: &View3d| {
            gpu.preparer(&device, &queue, v, 1, place, 1.0);
            let mut e = device.create_command_encoder(&Default::default());
            gpu.passe(&mut e, &cible, 1, [0, 0, l, h], Some(wgpu::Color::BLACK));
            queue.submit([e.finish()]);
            let _ = device.poll(wgpu::PollType::wait_indefinitely());
        };
        let attendre = |gpu: &mut Gpu, v: &View3d, image: &mut dyn FnMut(&mut Gpu, &View3d)| {
            for _ in 0..20_000 {
                image(gpu, v);
                if v.preparations.load(std::sync::atomic::Ordering::Relaxed) == 0 {
                    return;
                }
                std::thread::sleep(std::time::Duration::from_millis(1));
            }
            panic!("preparations jamais finies");
        };
        for style in [RenderStyle::Shaded, RenderStyle::RayTraced] {
            let mut v = View3d::new();
            v.set_render_style(style);
            let id = v.add_mesh(grille(300));
            v.set_instance(id, Instance { edges: true, ..Default::default() });
            let k = (v.id, id);
            // Nouvelle : absente a la premiere image, le travail en cours.
            image(&mut gpu, &v);
            assert!(!gpu.maillages.contains_key(&k), "{style:?} : pas encore");
            assert!(v.preparations.load(std::sync::atomic::Ordering::Relaxed) > 0);
            attendre(&mut gpu, &v, &mut image);
            let premiere = v.maillages[&id].version;
            assert_eq!(gpu.maillages[&k].version, premiere);
            assert!(gpu.maillages[&k].aretes.is_some(), "{style:?} : aretes pretes");
            let traceur = |gpu: &Gpu| gpu.traceur.as_ref().and_then(|t| t.version_preparee(k));
            if style == RenderStyle::RayTraced {
                assert_eq!(traceur(&gpu), Some(premiere));
            }
            // Remplacee : l'ancienne version reste en attendant la nouvelle.
            v.update_mesh(id, grille(301));
            image(&mut gpu, &v);
            assert_eq!(gpu.maillages[&k].version, premiere, "{style:?} : l'ancienne en attendant");
            if style == RenderStyle::RayTraced {
                assert_eq!(traceur(&gpu), Some(premiere));
            }
            attendre(&mut gpu, &v, &mut image);
            let seconde = v.maillages[&id].version;
            assert_ne!(seconde, premiere);
            assert_eq!(gpu.maillages[&k].version, seconde);
            if style == RenderStyle::RayTraced {
                assert_eq!(traceur(&gpu), Some(seconde));
            }
        }
    }

    /// Les aretes ne se preparent que si l'image les dessine. Hors fenetre :
    /// pas pour une piece tracee (pleine, opaque) en rendu, ni en croquis ;
    /// oui en Shaded, pour un fantome ou un fil de fer en rendu, et pour un
    /// fil de fer en croquis. A l'ecran, en rendu : pas tant que l'arbre du
    /// rendu se construit, puis oui (pour les images de geste).
    #[test]
    fn les_aretes_seulement_si_elles_se_dessinent() {
        use crate::view3d::Style;
        let instance = wgpu::Instance::new(&wgpu::InstanceDescriptor { backends: wgpu::Backends::all(), ..Default::default() });
        let Ok(adaptateur) = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions { power_preference: wgpu::PowerPreference::HighPerformance, force_fallback_adapter: false, compatible_surface: None })) else {
            eprintln!("pas de GPU, test saute");
            return;
        };
        let (device, queue) = pollster::block_on(adaptateur.request_device(&wgpu::DeviceDescriptor { label: None, required_features: wgpu::Features::empty(), required_limits: wgpu::Limits::default(), ..Default::default() })).unwrap();
        let place = [0.0, 0.0, 160.0, 120.0];
        let solide = Instance { edges: true, ..Default::default() };
        let fantome = Instance { edges: true, style: Style::Ghost(0.5), ..Default::default() };
        let fil = Instance { style: Style::Wire, ..Default::default() };
        let sans = Instance { edges: false, ..Default::default() };
        for (style, instance, attendu) in [
            (RenderStyle::Shaded, solide, true),
            (RenderStyle::Shadowed, solide, true),
            (RenderStyle::Shaded, sans, false),
            (RenderStyle::RayTraced, solide, false),
            (RenderStyle::RayTraced, fantome, true),
            (RenderStyle::RayTraced, fil, true),
            (RenderStyle::Sketch, solide, false),
            (RenderStyle::Sketch, fil, true),
            (RenderStyle::Wireframe, solide, false),
            (RenderStyle::Wireframe, fil, false),
        ] {
            let mut gpu = Gpu::new(&device, FORMAT_IMAGE);
            gpu.hors_ecran = true;
            gpu.profondeur(&device, 160, 120);
            let mut v = View3d::new();
            v.set_render_style(style);
            let id = v.add_mesh(grille(40));
            v.set_instance(id, instance);
            gpu.preparer(&device, &queue, &v, 1, place, 1.0);
            let g = &gpu.maillages[&(v.id, id)];
            assert_eq!(g.aretes.is_some(), attendu, "hors fenetre, {style:?}, {:?} aretes {}", instance.style, instance.edges);
            // Le fil de fer polygonal d'une grille plate : son contour, rien d'autre.
            let segments: u32 = g.fil.iter().flatten().flatten().map(|(_, n)| n).sum();
            assert_eq!(segments, if style == RenderStyle::Wireframe { 2 * 4 * 40 } else { 0 }, "{style:?}");
        }

        // A l'ecran, en rendu : l'arbre d'abord, les aretes ensuite.
        let mut gpu = Gpu::new(&device, FORMAT_IMAGE);
        gpu.profondeur(&device, 160, 120);
        let mut v = View3d::new();
        v.set_render_style(RenderStyle::RayTraced);
        let id = v.add_mesh(grille(300));
        v.set_instance(id, solide);
        let k = (v.id, id);
        let mut arbre_avant = false;
        for n in 0.. {
            assert!(n < 20_000, "preparations jamais finies");
            gpu.preparer(&device, &queue, &v, 1, place, 1.0);
            let arbre = gpu.traceur.as_ref().is_some_and(|t| t.en_preparation(v.id) > 0);
            if arbre {
                assert_eq!(gpu.atelier_aretes.en_cours(|c| *c == k), 0, "pas d'aretes pendant l'arbre");
                arbre_avant = true;
            }
            if v.preparations.load(std::sync::atomic::Ordering::Relaxed) == 0 && gpu.maillages.get(&k).is_some_and(|g| g.aretes.is_some()) {
                break;
            }
            std::thread::sleep(std::time::Duration::from_millis(1));
        }
        assert!(arbre_avant || gpu.traceur.is_none(), "l'arbre s'est construit");
    }

    /// `set_preload` : une piece cachee se prepare d'avance, apres les
    /// visibles et quelques-unes a la fois (faces, aretes, arbre du rendu) ;
    /// montree ensuite, elle est la des la premiere image, sans travail. Une
    /// piece cachee sans `set_preload` ne se prepare pas.
    #[test]
    fn une_piece_cachee_se_prepare_d_avance() {
        use crate::view3d::Style;
        let instance = wgpu::Instance::new(&wgpu::InstanceDescriptor { backends: wgpu::Backends::all(), ..Default::default() });
        let Ok(adaptateur) = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions { power_preference: wgpu::PowerPreference::HighPerformance, force_fallback_adapter: false, compatible_surface: None })) else {
            eprintln!("pas de GPU, test saute");
            return;
        };
        let (device, queue) = pollster::block_on(adaptateur.request_device(&wgpu::DeviceDescriptor { label: None, required_features: wgpu::Features::empty(), required_limits: wgpu::Limits::default(), ..Default::default() })).unwrap();
        let mut gpu = Gpu::new(&device, FORMAT_IMAGE);
        let (l, h) = (160u32, 120u32);
        let texture = device.create_texture(&wgpu::TextureDescriptor {
            label: None,
            size: wgpu::Extent3d { width: l, height: h, depth_or_array_layers: 1 },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: FORMAT_IMAGE,
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
            view_formats: &[],
        });
        let cible = texture.create_view(&Default::default());
        gpu.profondeur(&device, l, h);
        let place = [0.0, 0.0, l as f32, h as f32];
        let image = |gpu: &mut Gpu, v: &View3d| {
            gpu.preparer(&device, &queue, v, 1, place, 1.0);
            let mut e = device.create_command_encoder(&Default::default());
            gpu.passe(&mut e, &cible, 1, [0, 0, l, h], Some(wgpu::Color::BLACK));
            queue.submit([e.finish()]);
            let _ = device.poll(wgpu::PollType::wait_indefinitely());
        };
        let en_cours = |v: &View3d| v.preparations.load(std::sync::atomic::Ordering::Relaxed);
        for style in [RenderStyle::Shaded, RenderStyle::RayTraced] {
            let mut v = View3d::new();
            v.set_render_style(style);
            let visible = v.add_mesh(grille(300));
            let cachees: Vec<MeshId> = (0..8)
                .map(|n| {
                    let id = v.add_mesh(grille(150 + n));
                    v.set_instance(id, Instance { style: Style::Hidden, ..Default::default() });
                    v.set_preload(id, true);
                    id
                })
                .collect();
            assert!(v.preload(cachees[0]));
            let oubliee = v.add_mesh(grille(100));
            v.set_instance(oubliee, Instance { style: Style::Hidden, ..Default::default() });
            assert!(!v.preload(oubliee));
            let vid = v.id;
            let k = |id: MeshId| (vid, id);
            let cachee = |c: &(u64, MeshId)| cachees.iter().any(|id| k(*id) == *c);
            let preparees = |gpu: &Gpu| {
                let faces = gpu.atelier_faces.en_cours(cachee) + gpu.atelier_aretes.en_cours(cachee);
                let arbres = gpu.traceur.as_ref().map_or(0, |t| t.en_construction(cachee));
                (faces, arbres)
            };
            // La premiere image : la piece visible d'abord, aucune cachee lancee.
            image(&mut gpu, &v);
            assert_eq!(preparees(&gpu), (0, 0), "{style:?} : les visibles d'abord");
            // Puis toutes, quelques-unes a la fois.
            let mut n = 0;
            while en_cours(&v) > 0 {
                n += 1;
                assert!(n < 20_000, "{style:?} : preparations jamais finies");
                image(&mut gpu, &v);
                let (faces, arbres) = preparees(&gpu);
                assert!(faces <= PRECHARGES && arbres <= PRECHARGES, "{style:?} : {faces} + {arbres} a la fois");
                std::thread::sleep(std::time::Duration::from_millis(1));
            }
            assert!(gpu.maillages.contains_key(&k(visible)));
            for id in &cachees {
                let g = &gpu.maillages[&k(*id)];
                assert!(g.version == v.maillages[id].version && g.aretes.is_some(), "{style:?} : cachee preparee, aretes comprises");
                if style == RenderStyle::RayTraced {
                    assert_eq!(gpu.traceur.as_ref().and_then(|t| t.version_preparee(k(*id))), Some(v.maillages[id].version));
                }
            }
            assert!(!gpu.maillages.contains_key(&k(oubliee)), "{style:?} : sans set_preload, rien");
            // Montree : la des la premiere image, sans travail.
            v.set_instance(cachees[3], Instance { edges: true, ..Default::default() });
            image(&mut gpu, &v);
            assert_eq!(en_cours(&v), 0, "{style:?} : rien a preparer en la montrant");
            if style == RenderStyle::RayTraced {
                let t = gpu.traceur.as_ref().unwrap();
                assert!(t.version_preparee(k(cachees[3])).is_some());
            }
        }
    }
    /// Une vue detruite rend tout (maillages, cible, preparations en cours,
    /// rendu) a l'image suivante d'une autre vue, avant comme apres la
    /// livraison de ses maillages ; tant qu'une copie existe, elle garde tout.
    /// Une vue cachee pendant ce temps est la des sa premiere image.
    #[test]
    fn une_vue_detruite_rend_tout_a_l_image_suivante() {
        use std::sync::atomic::Ordering::Relaxed;
        let instance = wgpu::Instance::new(&wgpu::InstanceDescriptor { backends: wgpu::Backends::all(), ..Default::default() });
        let Ok(adaptateur) = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions { power_preference: wgpu::PowerPreference::HighPerformance, force_fallback_adapter: false, compatible_surface: None })) else {
            eprintln!("pas de GPU, test saute");
            return;
        };
        let (device, queue) = pollster::block_on(adaptateur.request_device(&wgpu::DeviceDescriptor { label: None, required_features: wgpu::Features::empty(), required_limits: wgpu::Limits::default(), ..Default::default() })).unwrap();
        let mut gpu = Gpu::new(&device, FORMAT_IMAGE);
        gpu.profondeur(&device, 160, 120);
        let image = |gpu: &mut Gpu, v: &View3d| gpu.preparer(&device, &queue, v, v.id, [0.0, 0.0, 160.0, 120.0], 1.0);
        let attendre = |gpu: &mut Gpu, v: &View3d| {
            for _ in 0..20_000 {
                image(gpu, v);
                if v.preparations.load(Relaxed) == 0 {
                    return;
                }
                std::thread::sleep(std::time::Duration::from_millis(1));
            }
            panic!("preparations jamais finies");
        };
        let vue = |style: RenderStyle| {
            let mut v = View3d::new();
            v.set_render_style(style);
            let id = v.add_mesh(grille(300));
            v.set_instance(id, Instance { edges: true, ..Default::default() });
            v.set_triangle_ids(id, Some(vec![1; 300 * 300 * 2]));
            v.set_id_highlight(Some(crate::view3d::IdHighlight { meshes: vec![id], ids: vec![1], ..Default::default() }));
            v
        };
        let autre = View3d::new();
        for style in [RenderStyle::Shaded, RenderStyle::Wireframe, RenderStyle::RayTraced, RenderStyle::RayTracedRt] {
            // Cachee ensuite, jamais detruite.
            let cachee = vue(style);
            attendre(&mut gpu, &cachee);
            let garde = gpu.gardes(cachee.id, cachee.id);
            assert!(garde >= 2, "{style:?} : {garde}");
            for livree in [false, true] {
                let v = vue(style);
                let id = v.id;
                image(&mut gpu, &v);
                if livree {
                    attendre(&mut gpu, &v);
                } else {
                    assert!(v.preparations.load(Relaxed) > 0, "{style:?} : travaux en cours");
                }
                let avant = gpu.gardes(id, id);
                assert!(avant >= 2, "{style:?}, livree {livree} : {avant}");
                // Une copie existe encore (celle de l'image en cours) : tout reste.
                let copie = v.clone();
                drop(v);
                image(&mut gpu, &autre);
                assert_eq!(gpu.gardes(id, id), avant, "{style:?}, livree {livree} : une copie la garde");
                drop(copie);
                image(&mut gpu, &autre);
                assert_eq!(gpu.gardes(id, id), 0, "{style:?}, livree {livree} : tout est rendu");
            }
            // Remontree : rien a refaire.
            assert_eq!(gpu.gardes(cachee.id, cachee.id), garde, "{style:?} : la cachee garde tout");
            image(&mut gpu, &cachee);
            assert_eq!(cachee.preparations.load(Relaxed), 0, "{style:?} : rien a preparer en la remontrant");
        }
    }

    /// Le GPU du rendu hors fenetre rend lui aussi ce qui etait a une vue
    /// detruite, sans attendre un autre rendu.
    #[test]
    fn une_vue_detruite_rend_aussi_le_hors_fenetre() {
        let mut v = View3d::new();
        v.add_mesh(grille(20));
        if v.render(64, 48, None).is_err() {
            eprintln!("pas de GPU, test saute");
            return;
        }
        let (id, cle) = (v.id, u64::MAX - v.id);
        let gardes = || MATERIEL.get().unwrap().as_ref().unwrap().lock().unwrap().2.gardes(id, cle);
        assert!(gardes() > 0);
        Gpu::rendre_hors_ecran();
        assert!(gardes() > 0, "la vue existe encore");
        drop(v);
        // D'autres essais dessinent hors fenetre en meme temps : reessayer.
        for _ in 0..2_000 {
            Gpu::rendre_hors_ecran();
            if gardes() == 0 {
                return;
            }
            std::thread::sleep(std::time::Duration::from_millis(5));
        }
        panic!("la vue detruite garde {} choses", gardes());
    }
}
