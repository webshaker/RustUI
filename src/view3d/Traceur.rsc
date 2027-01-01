//! Le rendu `RenderStyle::RayTraced` sur le GPU : lancer de rayons
//! progressif par un compute shader (`rendu.wgsl`), sans dependance de plus.
//!
//! Chaque maillage a son arbre de boites (`Bvh`), construit sur le CPU une
//! fois par version de sa geometrie ; les maillages d'une vue sont mis bout
//! a bout dans trois tampons (reconstruits quand l'ensemble change). Un petit
//! arbre au-dessus reunit les instances avec leur transform (refait a chaque
//! changement : bouger une piece ne reconstruit pas son arbre). Les
//! echantillons s'ajoutent dans une somme par pixel ; elle repart de zero
//! quand la signature de la vue change (`View3d::signature_rt`).

#[cfg(feature = "view3d")]
use std::collections::HashMap;
#[cfg(feature = "view3d")]
use std::sync::atomic::Ordering;

#[cfg(feature = "view3d")]
use glam::{Mat4, Vec3};
#[cfg(feature = "view3d")]
use iced::wgpu;
#[cfg(feature = "view3d")]
use wgpu::util::DeviceExt;

#[cfg(feature = "view3d")]
use super::{Bvh, Geometrie, MeshId, NoeudGpu, RectLight, Style, View3d};

#[cfg(feature = "view3d")]
const SOURCE: &str = include_str!(concat!(env!("CARGO_MANIFEST_DIR"), "/src/view3d/rendu.wgsl"));
#[cfg(feature = "view3d")]
const SOURCE_RT: &str = include_str!(concat!(env!("CARGO_MANIFEST_DIR"), "/src/view3d/rendu_rt.wgsl"));
#[cfg(feature = "view3d")]
const SOURCE_DEBRUITEUR: &str = include_str!(concat!(env!("CARGO_MANIFEST_DIR"), "/src/view3d/debruiteur.wgsl"));
#[cfg(feature = "view3d")]
const SOURCE_AFFICHAGE: &str = include_str!(concat!(env!("CARGO_MANIFEST_DIR"), "/src/view3d/rendu_affichage.wgsl"));

/// Echantillons par pixel a l'ecran : a la premiere image (avant toute
/// mesure), puis autant que `BUDGET_IMAGE_MS` en permet (au plus
/// `MAX_PAR_IMAGE`), la fraction d'echantillon reportee a l'image suivante.
/// Le budget laisse a 60 Hz de quoi debruiter, afficher et dessiner le reste.
#[cfg(feature = "view3d")]
const PAR_IMAGE: u32 = 2;
#[cfg(feature = "view3d")]
const BUDGET_IMAGE_MS: f64 = 14.0;
/// Le budget d'une image ou seule la camera a bouge (orbite, zoom,
/// panoramique) : l'image a 60 Hz passe avant la qualite pendant le geste,
/// l'accumulation reprend au budget plein des que la camera s'arrete
/// (mesure sur 3 millions de triangles : mediane 16,2 -> 8,1 ms par image).
#[cfg(feature = "view3d")]
const BUDGET_NAVIGATION_MS: f64 = 5.0;
/// A l'ecran, la duree des echantillons est mesuree (le GPU attendu) une
/// image sur tant ; les autres sont envoyees sans attendre.
#[cfg(feature = "view3d")]
const MESURE_TOUTES: u32 = 60;
#[cfg(feature = "view3d")]
const MAX_PAR_IMAGE: u32 = 128;
/// Hors fenetre : le premier envoi, puis autant que `BUDGET_ENVOI_MS` en
/// permet (un envoi trop long ferait abandonner le pilote).
#[cfg(feature = "view3d")]
const PAR_ENVOI: u32 = 4;
#[cfg(feature = "view3d")]
const BUDGET_ENVOI_MS: f64 = 60.0;
/// Les tampons par pixel (les guides sont copies d'une image a l'autre).
#[cfg(feature = "view3d")]
const PIXELS: wgpu::BufferUsages = wgpu::BufferUsages::STORAGE.union(wgpu::BufferUsages::COPY_SRC).union(wgpu::BufferUsages::COPY_DST);

#[cfg(feature = "view3d")]
#[repr(C)]
#[derive(Clone, Copy, bytemuck::Pod, bytemuck::Zeroable)]
struct UniformeRt {
    inv_view_proj: [[f32; 4]; 4],
    viewport: [f32; 4],
    fond: [f32; 4],
    section: [f32; 4],
    cap: [f32; 4],
    soleil: [f32; 4],
    scene: [f32; 4],
    compte: [u32; 4],
    tailles: [u32; 4],
    // La face de coupe : x son opacite (`set_section_cap_opacity`).
    remplissage: [f32; 4],
    // x : lumieres ; y : la graine de l'image, melangee (0 : la suite d'origine).
    reglages: [u32; 4],
    // La lentille : rayon, mise au point, plan proche (le long du regard).
    optique: [f32; 4],
    // Le regard ; la droite et le haut de l'image, longs du rayon de la lentille.
    avant: [f32; 4],
    lentille_u: [f32; 4],
    lentille_v: [f32; 4],
    lampes: [LampeRt; LAMPES],
}

/// Les lumieres que le shader connait (la taille de `Rt::lampes`).
#[cfg(feature = "view3d")]
pub(crate) const LAMPES: usize = 32;

/// Une lumiere rectangulaire (`rendu.wgsl`, `Lampe`).
#[cfg(feature = "view3d")]
#[repr(C)]
#[derive(Clone, Copy, bytemuck::Pod, bytemuck::Zeroable)]
struct LampeRt {
    centre: [f32; 4],
    normale: [f32; 4],
    u: [f32; 4],
    v: [f32; 4],
    du: [f32; 4],
    dv: [f32; 4],
    couleur: [f32; 4],
}

#[cfg(feature = "view3d")]
impl LampeRt {
    /// `None` : rien a eclairer (eteinte, sans surface, valeurs non finies).
    fn de(l: &RectLight, exposition: f32) -> Option<Self> {
        let (c, u, v) = (Vec3::from(l.center), Vec3::from(l.half_u), Vec3::from(l.half_v));
        let n = u.cross(v);
        let aire = 4.0 * n.length();
        let n = n.normalize_or_zero();
        let couleur = l.color.map(|x| x.clamp(0.0, 1.0).powf(2.2) * l.intensity * exposition);
        let y = 0.2126 * couleur[0] + 0.7152 * couleur[1] + 0.0722 * couleur[2];
        if !c.is_finite() || !u.is_finite() || !v.is_finite() || n == Vec3::ZERO || !aire.is_finite() || !y.is_finite() || y <= 0.0 {
            return None;
        }
        let (du, dv) = (v.cross(n), n.cross(u));
        let (du, dv) = (du / du.dot(u), dv / dv.dot(v));
        Some(LampeRt {
            centre: c.extend(aire).into(),
            normale: n.extend(l.two_sided as u32 as f32).into(),
            u: u.extend(0.0).into(),
            v: v.extend(0.0).into(),
            du: du.extend(0.0).into(),
            dv: dv.extend(0.0).into(),
            couleur: [couleur[0], couleur[1], couleur[2], y],
        })
    }
}

/// La graine d'une image (`View3d::set_raytrace_seed`) telle que le shader la
/// melange a celle de chaque pixel : 0 seulement pour 0 (l'image d'origine) ;
/// deux graines voisines donnent des nombres sans rapport (la fin de murmur3).
#[cfg(feature = "view3d")]
pub(crate) fn melanger_graine(graine: u32) -> u32 {
    let mut h = graine;
    h = (h ^ (h >> 16)).wrapping_mul(0x85eb_ca6b);
    h = (h ^ (h >> 13)).wrapping_mul(0xc2b2_ae35);
    h ^ (h >> 16)
}

/// L'image d'ou vient l'historique du debruiteur (`debruiteur.wgsl`).
#[cfg(feature = "view3d")]
#[repr(C)]
#[derive(Clone, Copy, bytemuck::Pod, bytemuck::Zeroable)]
struct UniformeAncien {
    vue_proj: [[f32; 4]; 4],
    inv_vue_proj: [[f32; 4]; 4],
    etat: [u32; 4],
}

#[cfg(feature = "view3d")]
#[repr(C)]
#[derive(Clone, Copy, bytemuck::Pod, bytemuck::Zeroable)]
struct SommetRt {
    p: [f32; 3],
    couleur: u32,
    n: [f32; 3],
    rien: u32,
}

#[cfg(feature = "view3d")]
#[repr(C)]
#[derive(Clone, Copy, bytemuck::Pod, bytemuck::Zeroable)]
struct InstanceRt {
    inv: [[f32; 4]; 4],
    teinte: [f32; 4],
    materiau: [f32; 4],
    decalages: [u32; 4],
    // x : metallic ; y : transmission ; z : indice de refraction ; w : 1 - tint.
    optique: [f32; 4],
}

/// Un maillage pret pour les rayons (sur le CPU).
#[cfg(feature = "view3d")]
struct MaillageRt {
    version: u64,
    version_couleurs: u64,
    noeuds: Vec<NoeudGpu>,
    /// Les triangles dans l'ordre des feuilles.
    triangles: Vec<[u32; 4]>,
    sommets: Vec<SommetRt>,
    /// La boite de la geometrie de cette version (repere de l'objet).
    min: Vec3,
    max: Vec3,
    vu: u64,
}

/// Les maillages d'une vue, bout a bout sur le GPU.
#[cfg(feature = "view3d")]
struct SceneRt {
    cle: Vec<(MeshId, u64, u64)>,
    noeuds: wgpu::Buffer,
    triangles: wgpu::Buffer,
    sommets: wgpu::Buffer,
    /// Premier noeud, premier triangle, premier sommet de chaque maillage.
    decalages: HashMap<MeshId, [u32; 3]>,
    /// Coeurs RT : les indices des triangles (dans l'ordre de `triangles`),
    /// un BLAS par maillage (construit avec la scene), et s'il est construit.
    indices: Option<wgpu::Buffer>,
    blas: HashMap<MeshId, (wgpu::Blas, wgpu::BlasTriangleGeometrySizeDescriptor, [u32; 2])>,
    blas_construits: bool,
}

/// Le shader des coeurs RT : `rendu.wgsl` dont la fonction `lancer` (le
/// parcours de l'arbre) est remplacee par celle de `rendu_rt.wgsl`.
#[cfg(feature = "view3d")]
pub(crate) fn source_rt() -> Option<String> {
    let debut = SOURCE.find("// Le plus proche le long du rayon")?;
    let fin = SOURCE.find("// Ce qu'un rayon d'ombre laisse passer")?;
    Some(format!("{}{}\n{}", &SOURCE[..debut], SOURCE_RT, &SOURCE[fin..]))
}

/// L'etat d'une vue : sa scene, sa somme, ou en est l'accumulation.
#[cfg(feature = "view3d")]
struct VueRt {
    scene: Option<SceneRt>,
    uniforme: wgpu::Buffer,
    somme: wgpu::Buffer,
    /// Par pixel : les guides du debruiteur, ses deux images (aller-retour),
    /// ses deux historiques (aller-retour) et les guides de l'image precedente.
    pixels: [wgpu::Buffer; 6],
    /// L'image d'ou vient l'historique (`UniformeAncien`).
    ancien: wgpu::Buffer,
    /// L'historique ecrit en dernier, celui que lit cette image ; valable
    /// (une image de geste l'a ecrit, rien n'a change depuis sans geste).
    ecrite: usize,
    lecture: usize,
    valide: bool,
    /// Copier les guides avant de lancer (image de geste, et la suivante).
    copie_due: bool,
    /// La camera de cette image, celle de l'historique.
    vue_proj: Mat4,
    vue_proj_avant: Mat4,
    /// Les tampons des historiques ont la taille de l'image.
    avec_histoire: bool,
    /// Le debruiteur : la preparation (selon l'historique lu : 0, 1) puis
    /// les cinq passes a-trous.
    debruitage: Vec<wgpu::BindGroup>,
    taille: (u32, u32),
    groupes: Option<(wgpu::BindGroup, wgpu::BindGroup)>,
    /// Garde vivants les tampons des groupes.
    _instances: Option<(wgpu::Buffer, wgpu::Buffer)>,
    /// Coeurs RT : les instances de la scene (TLAS).
    tlas: Option<wgpu::Tlas>,
    u: UniformeRt,
    signature: u64,
    /// La meme sans la camera : inchangee quand seule la camera bouge.
    signature_scene: u64,
    /// La camera seule a change a cette image (navigation) : budget reduit.
    navigation: bool,
    /// Echantillons accumules, et a ajouter a cette image.
    n: u32,
    a_faire: u32,
    /// Duree mesuree d'un echantillon (ms, moyenne glissante ; 0 : pas encore).
    cout: f64,
    /// La fraction d'echantillon que le budget permettait en plus (reportee).
    report: f64,
    /// Images envoyees sans attendre depuis la derniere mesure.
    depuis_mesure: u32,
    /// Les echantillons de la derniere image.
    dernier_k: u32,
    /// Les mesures faites depuis la derniere remise a zero de la duree :
    /// d'abord souvent (apres 1, 2, 4... images), puis une sur `MESURE_TOUTES`.
    mesures: u32,
    vu: u64,
}

#[cfg(feature = "view3d")]
fn tampon(device: &wgpu::Device, nom: &str, octets: &[u8], usage: wgpu::BufferUsages) -> wgpu::Buffer {
    // Jamais vide, et au moins un element de chaque sorte (un tampon de
    // stockage lie doit contenir un element du tableau du shader : une
    // instance fait 112 octets ; scene sans piece tracee).
    let octets = if octets.is_empty() { &[0u8; 256][..] } else { octets };
    device.create_buffer_init(&wgpu::util::BufferInitDescriptor { label: Some(nom), contents: octets, usage })
}

#[cfg(feature = "view3d")]
fn emballer(c: [f32; 4]) -> u32 {
    let o = |v: f32| (v.clamp(0.0, 1.0) * 255.0).round() as u32;
    o(c[0]) | (o(c[1]) << 8) | (o(c[2]) << 16) | (o(c[3]) << 24)
}

#[cfg(feature = "view3d")]
pub(crate) class Traceur {
    calcul: wgpu::ComputePipeline,
    disposition_calcul: wgpu::BindGroupLayout,
    affichage: wgpu::RenderPipeline,
    disposition_affichage: wgpu::BindGroupLayout,
    preparation: wgpu::ComputePipeline,
    atrous: wgpu::ComputePipeline,
    /// Les pas des passes a-trous (1, 2, 4, 8, 16 pixels).
    pas: Vec<wgpu::Buffer>,
    maillages: HashMap<(u64, MeshId), MaillageRt>,
    /// Les arbres en construction hors du fil de l'interface.
    atelier: super::Atelier<(u64, MeshId), MaillageRt>,
    /// Par vue : les pieces cachees a preparer d'avance qui attendent leur tour.
    attentes: HashMap<u64, usize>,
    vues: HashMap<u64, VueRt>,
    image: u64,
    limite: u64,
    /// La cible encode le sRGB elle-meme.
    srgb: bool,
    /// Le parcours par les coeurs RT (`RenderStyle::RayTracedRt`, sur un
    /// device qui a `EXPERIMENTAL_RAY_QUERY`).
    rt: bool,

    /// `None` si la carte n'a pas ce qu'il faut (stockage, compute ; ray query
    /// pour `rt`).
    pub(crate) fn new(device: &wgpu::Device, format: wgpu::TextureFormat, rt: bool) -> Option<Self> {
        let limites = device.limits();
        if limites.max_storage_buffers_per_shader_stage < 7 || limites.max_compute_invocations_per_workgroup < 64 || limites.max_compute_workgroups_per_dimension == 0 {
            return None;
        }
        if rt && !device.features().contains(wgpu::Features::EXPERIMENTAL_RAY_QUERY) {
            return None;
        }
        let source = if rt { source_rt()? } else { SOURCE.to_string() };
        let stockage = |binding: u32, lecture: bool, visibilite: wgpu::ShaderStages| wgpu::BindGroupLayoutEntry {
            binding,
            visibility: visibilite,
            ty: wgpu::BindingType::Buffer { ty: wgpu::BufferBindingType::Storage { read_only: lecture }, has_dynamic_offset: false, min_binding_size: None },
            count: None,
        };
        let uniforme = |visibilite: wgpu::ShaderStages| wgpu::BindGroupLayoutEntry {
            binding: 0,
            visibility: visibilite,
            ty: wgpu::BindingType::Buffer { ty: wgpu::BufferBindingType::Uniform, has_dynamic_offset: false, min_binding_size: None },
            count: None,
        };
        let c = wgpu::ShaderStages::COMPUTE;
        let mut entrees = vec![uniforme(c), stockage(1, true, c), stockage(2, true, c), stockage(3, true, c), stockage(4, true, c), stockage(5, true, c), stockage(6, false, c), stockage(7, false, c)];
        if rt {
            entrees.push(wgpu::BindGroupLayoutEntry { binding: 8, visibility: c, ty: wgpu::BindingType::AccelerationStructure { vertex_return: false }, count: None });
        }
        let disposition_calcul = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor { label: Some("view3d rendu"), entries: &entrees });
        let f = wgpu::ShaderStages::FRAGMENT;
        let disposition_affichage = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor { label: Some("view3d rendu affichage"), entries: &[uniforme(f), stockage(1, true, f), stockage(2, true, f), stockage(3, true, f)] });
        let module = device.create_shader_module(wgpu::ShaderModuleDescriptor { label: Some("view3d rendu"), source: wgpu::ShaderSource::Wgsl(source.into()) });
        let agencement = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor { label: Some("view3d rendu"), bind_group_layouts: &[&disposition_calcul], push_constant_ranges: &[] });
        let calcul = device.create_compute_pipeline(&wgpu::ComputePipelineDescriptor { label: Some("view3d rendu"), layout: Some(&agencement), module: &module, entry_point: Some("cs_rendu"), compilation_options: Default::default(), cache: None });
        let module = device.create_shader_module(wgpu::ShaderModuleDescriptor { label: Some("view3d rendu affichage"), source: wgpu::ShaderSource::Wgsl(SOURCE_AFFICHAGE.into()) });
        let agencement = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor { label: Some("view3d rendu affichage"), bind_group_layouts: &[&disposition_affichage], push_constant_ranges: &[] });
        let affichage = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("view3d rendu affichage"),
            layout: Some(&agencement),
            vertex: wgpu::VertexState { module: &module, entry_point: Some("vs_plein"), compilation_options: Default::default(), buffers: &[] },
            primitive: wgpu::PrimitiveState::default(),
            depth_stencil: None,
            multisample: wgpu::MultisampleState::default(),
            fragment: Some(wgpu::FragmentState { module: &module, entry_point: Some("fs_afficher"), compilation_options: Default::default(), targets: &[Some(wgpu::ColorTargetState { format, blend: None, write_mask: wgpu::ColorWrites::ALL })] }),
            multiview: None,
            cache: None,
        });
        let module = device.create_shader_module(wgpu::ShaderModuleDescriptor { label: Some("view3d debruiteur"), source: wgpu::ShaderSource::Wgsl(SOURCE_DEBRUITEUR.into()) });
        let passe = |point: &str| device.create_compute_pipeline(&wgpu::ComputePipelineDescriptor { label: Some("view3d debruiteur"), layout: None, module: &module, entry_point: Some(point), compilation_options: Default::default(), cache: None });
        let (preparation, atrous) = (passe("cs_preparer"), passe("cs_atrous"));
        let pas = [1u32, 2, 4, 8, 16].iter().map(|&p| tampon(device, "view3d debruiteur pas", bytemuck::cast_slice(&[p, 0, 0, 0]), wgpu::BufferUsages::UNIFORM)).collect();
        Some(Traceur {
            preparation,
            atrous,
            pas,
            calcul,
            disposition_calcul,
            affichage,
            disposition_affichage,
            maillages: HashMap::new(),
            atelier: super::Atelier::new(),
            attentes: HashMap::new(),
            vues: HashMap::new(),
            image: 0,
            limite: limites.max_storage_buffer_binding_size as u64,
            srgb: format.is_srgb(),
            rt,
        })
    }

    /// Les pieces tracees : pleines, opaques, non vides.
    fn tracees(vue: &View3d) -> impl Iterator<Item = (&MeshId, &super::Maillage)> {
        vue.maillages.iter().filter(|(_, m)| m.instance.style == Style::Solid && m.instance.color[3] >= 0.999 && !m.geometrie.indices.is_empty())
    }

    /// Prepare la vue `cle` pour cette image. Rend `false` quand il faut la
    /// dessiner en `Shaded` (elle vient de changer : geste en cours, ou trop
    /// grande pour la carte). `hors_ecran` : repartir de zero sans attendre
    /// (les echantillons viennent ensuite par `lot`) ; sinon, publier le
    /// compte dans `vue.rt_compteur`.
    pub(crate) fn preparer(&mut self, device: &wgpu::Device, queue: &wgpu::Queue, vue: &View3d, cle: u64, viewport: [f32; 4], hors_ecran: bool) -> bool {
        let srgb = self.srgb;
        self.image += 1;
        let image = self.image;
        let (l, h) = (viewport[2].round().max(1.0) as u32, viewport[3].round().max(1.0) as u32);
        // Le plus grand tampon par pixel : 16 octets (somme, guides, images du debruiteur).
        let octets = l as u64 * h as u64 * 16;
        if octets > self.limite {
            vue.rt_compteur.store(u32::MAX, Ordering::Relaxed);
            return false;
        }

        let rt = self.rt;
        // Les maillages : arbre a chaque nouvelle geometrie (hors du fil de
        // l'interface, sauf hors fenetre ; en attendant, l'ancienne version,
        // ou rien pour une piece nouvelle), sommets a chaque nouvelle couleur.
        for (id, m) in Self::tracees(vue) {
            let k = (vue.id, *id);
            let a_jour = self.maillages.get(&k).is_some_and(|r| r.version == m.version);
            if !a_jour {
                let (geometrie, couleurs, version, version_couleurs) = (m.geometrie.clone(), m.couleurs.clone(), m.version, m.version_couleurs);
                if let Some(r) = self.atelier.obtenir(k, m.version, hors_ecran, move || Self::maillage(&geometrie, couleurs.as_deref().map(|c| c.as_slice()), version, version_couleurs, rt)) {
                    self.maillages.insert(k, r);
                }
            }
            let Some(r) = self.maillages.get_mut(&k) else { continue };
            if r.version == m.version && r.version_couleurs != m.version_couleurs {
                r.sommets = Self::sommets(&m.geometrie, m.couleurs.as_deref().map(|c| c.as_slice()));
                r.version_couleurs = m.version_couleurs;
            }
            r.vu = image;
        }
        // Les pieces cachees a preparer d'avance (`View3d::set_preload`),
        // pleines et opaques une fois montrees : apres les tracees, quelques-unes a la fois.
        let mut attente = 0;
        if !hors_ecran {
            let tracee = |k: &(u64, MeshId)| k.0 == vue.id && vue.maillages.get(&k.1).is_some_and(|m| m.instance.style != Style::Hidden);
            let libre = self.atelier.en_cours(tracee) == 0;
            let mut place = super::PRECHARGES.saturating_sub(self.atelier.en_cours(|k| k.0 == vue.id) - self.atelier.en_cours(tracee));
            for (id, m) in vue.maillages.iter().filter(|(_, m)| m.precharger && m.instance.style == Style::Hidden && m.instance.color[3] >= 0.999 && !m.geometrie.indices.is_empty()) {
                let k = (vue.id, *id);
                if self.maillages.get(&k).is_none_or(|r| r.version != m.version) {
                    let lance = self.atelier.en_cours(|c| *c == k) > 0;
                    if !lance && (!libre || place == 0) {
                        attente += 1;
                        continue;
                    }
                    place -= usize::from(!lance);
                    let (geometrie, couleurs, version, version_couleurs) = (m.geometrie.clone(), m.couleurs.clone(), m.version, m.version_couleurs);
                    if let Some(r) = self.atelier.obtenir(k, m.version, false, move || Self::maillage(&geometrie, couleurs.as_deref().map(|c| c.as_slice()), version, version_couleurs, rt)) {
                        self.maillages.insert(k, r);
                    }
                }
                if let Some(r) = self.maillages.get_mut(&k) {
                    r.vu = image;
                }
            }
        }
        self.attentes.insert(vue.id, attente);
        self.atelier.oublier(|k| k.0 != vue.id || vue.maillages.contains_key(&k.1));
        // Les pieces tracees a cette image : celles dont un arbre est pret
        // (de cette version ou d'une ancienne).
        let pretes: Vec<(MeshId, u64, u64)> = Self::tracees(vue).filter_map(|(id, _)| self.maillages.get(&(vue.id, *id)).map(|r| (*id, r.version, r.version_couleurs))).collect();

        let signature = {
            use std::hash::{Hash, Hasher};
            let mut s = std::collections::hash_map::DefaultHasher::new();
            (vue.signature_rt(), l, h, srgb, &pretes).hash(&mut s);
            s.finish()
        };
        let signature_scene = {
            use std::hash::{Hash, Hasher};
            let mut s = std::collections::hash_map::DefaultHasher::new();
            (vue.signature_scene_rt(), l, h, srgb, &pretes).hash(&mut s);
            s.finish()
        };
        let vrt = self.vues.entry(cle).or_insert_with(|| VueRt {
            scene: None,
            uniforme: device.create_buffer(&wgpu::BufferDescriptor { label: Some("view3d rendu"), size: std::mem::size_of::<UniformeRt>() as u64, usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST, mapped_at_creation: false }),
            somme: device.create_buffer(&wgpu::BufferDescriptor { label: Some("view3d rendu somme"), size: 16, usage: wgpu::BufferUsages::STORAGE, mapped_at_creation: false }),
            pixels: std::array::from_fn(|_| device.create_buffer(&wgpu::BufferDescriptor { label: Some("view3d rendu pixels"), size: 16, usage: PIXELS, mapped_at_creation: false })),
            ancien: device.create_buffer(&wgpu::BufferDescriptor { label: Some("view3d debruiteur ancien"), size: std::mem::size_of::<UniformeAncien>() as u64, usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST, mapped_at_creation: false }),
            ecrite: 0,
            lecture: 0,
            valide: false,
            copie_due: false,
            vue_proj: Mat4::IDENTITY,
            vue_proj_avant: Mat4::IDENTITY,
            avec_histoire: false,
            debruitage: vec![],
            taille: (0, 0),
            groupes: None,
            _instances: None,
            tlas: None,
            u: bytemuck::Zeroable::zeroed(),
            signature: signature.wrapping_add(1),
            signature_scene: signature_scene.wrapping_add(1),
            navigation: false,
            n: 0,
            cout: 0.0,
            report: 0.0,
            depuis_mesure: 0,
            dernier_k: 0,
            mesures: 0,
            a_faire: 0,
            vu: image,
        });
        vrt.vu = image;
        let change = vrt.signature != signature;
        // Seule la camera a bouge (ni la scene, ni la taille, ni les pieces
        // pretes) : une navigation, a l'ecran.
        vrt.navigation = change && !hors_ecran && vrt.signature_scene == signature_scene;
        vrt.signature_scene = signature_scene;
        if change || hors_ecran {
            vrt.signature = signature;
            vrt.n = 0;
            vrt.a_faire = 0;
            if !hors_ecran && let Ok(mut c) = vue.rt_chrono.lock() {
                c.repartir(self.rt);
            }
            // La geometrie bout a bout, si l'ensemble a change.
            let cle_scene = pretes.clone();
            if vrt.scene.as_ref().is_none_or(|s| s.cle != cle_scene) {
                // Autres pieces : la duree d'un echantillon est a remesurer.
                vrt.cout = 0.0;
                vrt.report = 0.0;
                vrt.mesures = 0;
                let (mut noeuds, mut triangles, mut sommets) = (vec![], vec![], vec![]);
                let mut decalages = HashMap::new();
                for (id, _, _) in &cle_scene {
                    let r = &self.maillages[&(vue.id, *id)];
                    decalages.insert(*id, [noeuds.len() as u32, triangles.len() as u32, sommets.len() as u32]);
                    noeuds.extend_from_slice(&r.noeuds);
                    triangles.extend_from_slice(&r.triangles);
                    sommets.extend_from_slice(&r.sommets);
                }
                let s = wgpu::BufferUsages::STORAGE;
                // Coeurs RT : les sommets servent aussi aux BLAS, avec les indices a plat.
                let rt = self.rt;
                let entree_blas = if rt { s | wgpu::BufferUsages::BLAS_INPUT } else { s };
                let indices: Vec<u32> = if rt { triangles.iter().flat_map(|t| [t[0], t[1], t[2]]).collect() } else { vec![] };
                let mut blas = HashMap::new();
                if rt {
                    for (id, _, _) in &cle_scene {
                        let r = &self.maillages[&(vue.id, *id)];
                        let d = decalages[id];
                        let taille = wgpu::BlasTriangleGeometrySizeDescriptor {
                            vertex_format: wgpu::VertexFormat::Float32x3,
                            vertex_count: r.sommets.len() as u32,
                            index_format: Some(wgpu::IndexFormat::Uint32),
                            index_count: Some(r.triangles.len() as u32 * 3),
                            // Pas opaque : la coupe et le verre des ombres trient les candidats.
                            flags: wgpu::AccelerationStructureGeometryFlags::empty(),
                        };
                        let b = device.create_blas(
                            &wgpu::CreateBlasDescriptor { label: Some("view3d rendu blas"), flags: wgpu::AccelerationStructureFlags::PREFER_FAST_TRACE, update_mode: wgpu::AccelerationStructureUpdateMode::Build },
                            wgpu::BlasGeometrySizeDescriptors::Triangles { descriptors: vec![taille.clone()] },
                        );
                        blas.insert(*id, (b, taille, [d[2], d[1] * 3]));
                    }
                }
                vrt.scene = Some(SceneRt {
                    cle: cle_scene,
                    noeuds: tampon(device, "view3d rendu noeuds", bytemuck::cast_slice(&noeuds), s),
                    triangles: tampon(device, "view3d rendu triangles", bytemuck::cast_slice(&triangles), s),
                    sommets: tampon(device, "view3d rendu sommets", bytemuck::cast_slice(&sommets), entree_blas),
                    decalages,
                    indices: rt.then(|| tampon(device, "view3d rendu indices", bytemuck::cast_slice(&indices), wgpu::BufferUsages::BLAS_INPUT)),
                    blas,
                    blas_construits: false,
                });
            }
            let scene = vrt.scene.as_ref().expect("scene prete");
            // Les instances et leur arbre.
            let mut instances = vec![];
            let mut poses: Vec<(MeshId, Mat4)> = vec![];
            let mut boites = vec![];
            for (id, m) in Self::tracees(vue) {
                // La boite de la version chargee (pas forcement la derniere).
                let Some(r) = self.maillages.get(&(vue.id, *id)) else { continue };
                let i = &m.instance;
                let modele = Mat4::from_cols_array_2d(&i.transform);
                let (a, b) = (r.min, r.max);
                let (mut mn, mut mx) = (Vec3::splat(f32::MAX), Vec3::splat(f32::MIN));
                for k in 0..8 {
                    let c = Vec3::new(if k & 1 == 0 { a.x } else { b.x }, if k & 2 == 0 { a.y } else { b.y }, if k & 4 == 0 { a.z } else { b.z });
                    let p = modele.transform_point3(c);
                    mn = mn.min(p);
                    mx = mx.max(p);
                }
                boites.push((mn, mx));
                poses.push((*id, modele));
                let d = scene.decalages[id];
                instances.push(InstanceRt {
                    inv: modele.inverse().to_cols_array_2d(),
                    teinte: i.color,
                    materiau: [m.materiau.roughness, m.materiau.specular, if i.highlight { 1.0 } else { 0.0 }, if i.ignore_section { 1.0 } else { 0.0 }],
                    decalages: [d[0], d[1], d[2], 0],
                    optique: [m.materiau.metallic.clamp(0.0, 1.0), m.materiau.transmission.clamp(0.0, 1.0), m.materiau.ior.clamp(1.0, 3.0), 1.0 - m.materiau.tint.clamp(0.0, 1.0)],
                });
            }
            let arbre = Bvh::construire(&boites);
            let instances: Vec<InstanceRt> = arbre.ordre.iter().map(|&k| instances[k as usize]).collect();
            let poses: Vec<(MeshId, Mat4)> = arbre.ordre.iter().map(|&k| poses[k as usize]).collect();
            let verre = instances.iter().any(|i| i.optique[1] > 0.0);
            // Comme `voile` dans rendu.wgsl.
            let voile = instances.iter().any(|i| i.optique[1] > 0.0 && i.optique[3] > 0.0 && i.optique[2] == 1.0);
            // Coeurs RT : les instances (leur rang dans `instances` en custom
            // data), construites avec les BLAS de la scene s'ils ne le sont pas.
            if self.rt {
                let scene = vrt.scene.as_mut().expect("scene prete");
                let mut tlas = device.create_tlas(&wgpu::CreateTlasDescriptor {
                    label: Some("view3d rendu tlas"),
                    max_instances: poses.len().max(1) as u32,
                    flags: wgpu::AccelerationStructureFlags::PREFER_FAST_TRACE,
                    update_mode: wgpu::AccelerationStructureUpdateMode::Build,
                });
                for (k, (id, modele)) in poses.iter().enumerate() {
                    let Some((b, _, _)) = scene.blas.get(id) else { continue };
                    let m = modele.transpose().to_cols_array();
                    tlas[k] = Some(wgpu::TlasInstance::new(b, m[..12].try_into().expect("3 lignes"), k as u32, 0xff));
                }
                let mut e = device.create_command_encoder(&wgpu::CommandEncoderDescriptor { label: Some("view3d rendu tlas") });
                let indices = scene.indices.as_ref().expect("indices des blas");
                let geometries: Vec<(MeshId, wgpu::BlasTriangleGeometry)> = if scene.blas_construits {
                    vec![]
                } else {
                    scene
                        .blas
                        .iter()
                        .map(|(id, (_, taille, [premier_sommet, premier_indice]))| {
                            (*id, wgpu::BlasTriangleGeometry { size: taille, vertex_buffer: &scene.sommets, first_vertex: *premier_sommet, vertex_stride: std::mem::size_of::<SommetRt>() as u64, index_buffer: Some(indices), first_index: Some(*premier_indice), transform_buffer: None, transform_buffer_offset: None })
                        })
                        .collect()
                };
                let entrees: Vec<wgpu::BlasBuildEntry> = geometries.into_iter().map(|(id, g)| wgpu::BlasBuildEntry { blas: &scene.blas[&id].0, geometry: wgpu::BlasGeometries::TriangleGeometries(vec![g]) }).collect();
                e.build_acceleration_structures(entrees.iter(), std::iter::once(&tlas));
                queue.submit([e.finish()]);
                scene.blas_construits = true;
                vrt.tlas = Some(tlas);
            }
            let scene = vrt.scene.as_ref().expect("scene prete");
            let s = wgpu::BufferUsages::STORAGE;
            let tampon_instances = tampon(device, "view3d rendu instances", bytemuck::cast_slice(&instances), s);
            let tampon_dessus = tampon(device, "view3d rendu instances arbre", bytemuck::cast_slice(&arbre.noeuds), s);
            let histoire = !hors_ecran && vue.rt_gestes;
            if vrt.taille != (l, h) || vrt.avec_histoire != histoire {
                vrt.somme = device.create_buffer(&wgpu::BufferDescriptor { label: Some("view3d rendu somme"), size: l as u64 * h as u64 * 16, usage: wgpu::BufferUsages::STORAGE, mapped_at_creation: false });
                // Les historiques : seulement pour les gestes (sinon minuscules).
                vrt.pixels = std::array::from_fn(|k| device.create_buffer(&wgpu::BufferDescriptor { label: Some("view3d rendu pixels"), size: if k < 3 || histoire { octets } else { 16 }, usage: PIXELS, mapped_at_creation: false }));
                vrt.avec_histoire = histoire;
                vrt.taille = (l, h);
                vrt.valide = false;
            }
            // Le debruiteur : preparation (somme -> image A ; historique lu
            // 0 ou 1, l'autre ecrit), puis A -> B, B -> A, A -> B, B -> A,
            // A -> B ; l'affichage lit B.
            let [guides, ia, ib, h0, h1, guides_avant] = &vrt.pixels;
            let mut debruitage: Vec<wgpu::BindGroup> = [(h0, h1), (h1, h0)]
                .iter()
                .map(|(lue, neuve)| {
                    device.create_bind_group(&wgpu::BindGroupDescriptor {
                        label: Some("view3d debruiteur"),
                        layout: &self.preparation.get_bind_group_layout(0),
                        entries: &[entree(0, &vrt.uniforme), entree(1, &vrt.somme), entree(2, guides), entree(4, ia), entree(6, lue), entree(7, neuve), entree(8, guides_avant), entree(9, &vrt.ancien)],
                    })
                })
                .collect();
            for (k, pas) in self.pas.iter().enumerate() {
                let (de, vers) = if k % 2 == 0 { (ia, ib) } else { (ib, ia) };
                debruitage.push(device.create_bind_group(&wgpu::BindGroupDescriptor {
                    label: Some("view3d debruiteur"),
                    layout: &self.atrous.get_bind_group_layout(0),
                    entries: &[entree(0, &vrt.uniforme), entree(2, guides), entree(3, de), entree(4, vers), entree(5, pas)],
                }));
            }
            let calcul = device.create_bind_group(&wgpu::BindGroupDescriptor {
                label: Some("view3d rendu"),
                layout: &self.disposition_calcul,
                entries: &[
                    wgpu::BindGroupEntry { binding: 0, resource: vrt.uniforme.as_entire_binding() },
                    wgpu::BindGroupEntry { binding: 1, resource: scene.noeuds.as_entire_binding() },
                    wgpu::BindGroupEntry { binding: 2, resource: scene.triangles.as_entire_binding() },
                    wgpu::BindGroupEntry { binding: 3, resource: scene.sommets.as_entire_binding() },
                    wgpu::BindGroupEntry { binding: 4, resource: tampon_instances.as_entire_binding() },
                    wgpu::BindGroupEntry { binding: 5, resource: tampon_dessus.as_entire_binding() },
                    wgpu::BindGroupEntry { binding: 6, resource: vrt.somme.as_entire_binding() },
                    entree(7, guides),
                ]
                .into_iter()
                .chain(vrt.tlas.as_ref().filter(|_| self.rt).map(|t| wgpu::BindGroupEntry { binding: 8, resource: t.as_binding() }))
                .collect::<Vec<_>>(),
            });
            let affichage = device.create_bind_group(&wgpu::BindGroupDescriptor {
                label: Some("view3d rendu affichage"),
                layout: &self.disposition_affichage,
                entries: &[entree(0, &vrt.uniforme), entree(1, &vrt.somme), entree(2, ib), entree(3, guides)],
            });
            vrt.debruitage = debruitage;
            vrt.groupes = Some((calcul, affichage));
            vrt._instances = Some((tampon_instances, tampon_dessus));

            // L'uniforme (les comptes a chaque image).
            let camera = vue.camera;
            let (centre, rayon) = vue.sphere();
            let vue_proj = camera.projection(viewport[2] / viewport[3].max(1.0), centre, rayon) * camera.vue();
            vrt.vue_proj = vue_proj;
            let lin = |c: f32| c.clamp(0.0, 1.0).powf(2.2);
            let (section, cap, coupe) = match vue.coupe {
                Some(p) => {
                    let n = Vec3::from(p.normal).normalize_or_zero();
                    ([n.x, n.y, n.z, -n.dot(Vec3::from(p.point))], p.cap_color.unwrap_or([0.0, 0.0, 0.0, -1.0]), n != Vec3::ZERO)
                }
                None => ([0.0; 4], [0.0; 4], false),
            };
            let soleil = vue.soleil_dir.unwrap_or_else(|| camera.soleil());
            // L'exposition multiplie les sources, pas l'image : le fond et
            // le sol gardent leur couleur, le plafond des lucioles la suit.
            let e = vue.exposition;
            let mut lampes = [bytemuck::Zeroable::zeroed(); LAMPES];
            let allumees: Vec<LampeRt> = vue.lumieres.values().filter_map(|l| LampeRt::de(l, e)).take(LAMPES).collect();
            lampes[..allumees.len()].copy_from_slice(&allumees);
            let lentille = vue.lentille.unwrap_or(super::Lens { radius: 0.0, focus_distance: 1.0 });
            let (pres, _) = camera.plans(centre, rayon);
            let axe = |a: Vec3| (a * lentille.radius).extend(0.0).into();
            let diagonale = vue.boite().map(|(a, b)| (b - a).length()).unwrap_or(rayon * 2.0).max(1e-6);
            // Bits 8 a 23 : l'opacite du sol (`set_ground_opacity`), sur 65535.
            let opacite = (vue.opacite_sol.clamp(0.0, 1.0) * 65535.0).round() as u32;
            let drapeaux = ((vue.sol && opacite > 0) as u32) | ((coupe as u32) << 1) | ((srgb as u32) << 2) | (opacite << 8);
            vrt.u = UniformeRt {
                inv_view_proj: vue_proj.inverse().to_cols_array_2d(),
                viewport: [viewport[0], viewport[1], l as f32, h as f32],
                fond: [lin(vue.fond[0]), lin(vue.fond[1]), lin(vue.fond[2]), vue.hauteur_sol],
                section,
                cap,
                soleil: [soleil.x, soleil.y, soleil.z, 2.5f32.to_radians().cos()],
                scene: [diagonale * 2e-5, 0.85, 2.8 * vue.soleil_force * e, 0.9 * vue.ciel_force * e],
                compte: [0, 0, 0, drapeaux],
                tailles: [instances.len() as u32, 0, 0, verre as u32 | (voile as u32) << 1],
                remplissage: [vue.opacite_coupe, 0.0, 0.0, 0.0],
                reglages: [allumees.len() as u32, melanger_graine(vue.graine), 0, 0],
                optique: [lentille.radius, lentille.focus_distance, pres, 0.0],
                avant: camera.avant().extend(0.0).into(),
                lentille_u: axe(camera.droite()),
                lentille_v: axe(camera.haut()),
                lampes,
            };
        }
        // L'historique du debruiteur (`rt_gestes`) : une image de geste lit
        // celui de l'image precedente et ecrit l'autre ; a l'arret, il est lu
        // tel quel (meme camera). Un changement sans geste l'invalide.
        let geste = change && !hors_ecran && vue.rt_gestes;
        if change && !geste {
            vrt.valide = false;
        }
        vrt.lecture = vrt.ecrite;
        let ancien = UniformeAncien {
            vue_proj: vrt.vue_proj_avant.to_cols_array_2d(),
            inv_vue_proj: vrt.vue_proj_avant.inverse().to_cols_array_2d(),
            etat: [(vrt.valide && vue.rt_gestes && !hors_ecran) as u32, geste as u32, 0, 0],
        };
        queue.write_buffer(&vrt.ancien, 0, bytemuck::bytes_of(&ancien));
        let copier = (geste || vrt.copie_due) && vrt.avec_histoire;
        if geste {
            vrt.ecrite = 1 - vrt.ecrite;
            vrt.vue_proj_avant = vrt.vue_proj;
            vrt.valide = true;
        }
        vrt.copie_due = geste;
        // Pendant un geste (la vue vient de changer) : Shaded, sans rien lancer
        // (sauf `rt_gestes` : l'image repart de zero avec tout le budget).
        if change && !hors_ecran && !vue.rt_gestes {
            vue.rt_compteur.store(0, Ordering::Relaxed);
            queue.write_buffer(&vrt.uniforme, 0, bytemuck::bytes_of(&vrt.u));
            return false;
        }
        if !hors_ecran {
            // Autant d'echantillons que le budget de l'image en permet, d'apres
            // la duree mesuree des precedents, la fraction reportee ; l'image
            // n'affiche que la moyenne (apres eux dans la file du GPU).
            // Le GPU a-t-il fini ce qu'on lui a envoye ? Sinon, il est en
            // retard : cette image mesure (et attend), le travail ne s'empile pas.
            let en_retard = !device.poll(wgpu::PollType::Poll).is_ok_and(|s| s.is_queue_empty());
            let k = if vrt.cout > 0.0 {
                let budget = if vrt.navigation { BUDGET_NAVIGATION_MS } else { BUDGET_IMAGE_MS };
                let possible = budget / vrt.cout + vrt.report;
                // Au plus le double de l'image precedente (une duree perimee
                // ne lance pas d'un coup un enorme envoi).
                let k = (possible as u32).clamp(1, MAX_PAR_IMAGE).min(vrt.dernier_k.max(PAR_IMAGE) * 2);
                vrt.report = (possible - k as f64).clamp(0.0, 1.0);
                k
            } else {
                PAR_IMAGE
            };
            let k = k.min(vue.rt_max.saturating_sub(vrt.n));
            if k > 0 {
                vrt.dernier_k = k;
                vrt.a_faire = k;
                vrt.u.compte = [vrt.n, k, vrt.n + k, vrt.u.compte[3]];
                queue.write_buffer(&vrt.uniforme, 0, bytemuck::bytes_of(&vrt.u));
                // Mesurer (attendre le GPU : iced ne demande pas la mesure du
                // temps au GPU) a la premiere image, quand il est en retard,
                // puis une image sur `MESURE_TOUTES` ; les autres sont
                // envoyees sans attendre.
                let mesurer = vrt.cout <= 0.0 || en_retard || vrt.depuis_mesure >= (1u32 << vrt.mesures.min(6)).min(MESURE_TOUTES);
                if mesurer {
                    vrt.mesures += 1;
                }
                vrt.depuis_mesure = if mesurer { 0 } else { vrt.depuis_mesure + 1 };
                let mut e = device.create_command_encoder(&wgpu::CommandEncoderDescriptor { label: Some("view3d rendu") });
                if copier {
                    let v = &self.vues[&cle];
                    e.copy_buffer_to_buffer(&v.pixels[0], 0, &v.pixels[5], 0, v.pixels[0].size());
                }
                self.lancer(&mut e, cle);
                if mesurer {
                    // Ce qui precede dans la file d'abord (hors mesure).
                    let _ = device.poll(wgpu::PollType::wait_indefinitely());
                }
                let debut = std::time::Instant::now();
                queue.submit([e.finish()]);
                let vrt = self.vues.get_mut(&cle).expect("vue prete");
                if mesurer {
                    let _ = device.poll(wgpu::PollType::wait_indefinitely());
                    let ms = debut.elapsed().as_secs_f64() * 1000.0 / k as f64;
                    // Les premieres mesures apres un changement telles quelles (le
                    // GPU sort souvent du repos : la toute premiere est lente) ;
                    // ensuite vite a la hausse (ne pas deborder), en douceur a la baisse.
                    vrt.cout = if vrt.cout <= 0.0 || vrt.mesures <= 4 || ms > vrt.cout { ms } else { 0.7 * vrt.cout + 0.3 * ms };
                }
                vrt.n += k;
            }
            let vrt = self.vues.get_mut(&cle).expect("vue prete");
            vrt.a_faire = 0;
            vrt.u.compte = [vrt.n, 0, vrt.n, vrt.u.compte[3]];
            vue.rt_compteur.store(vrt.n, Ordering::Relaxed);
            if let Ok(mut c) = vue.rt_chrono.lock() {
                c.avancer(vrt.n, vue.rt_max);
            }
        }
        let vrt = self.vues.get_mut(&cle).expect("vue prete");
        vrt.u.tailles[1] = vue.rt_max;
        vrt.u.tailles[2] = vue.debruiteur as u32;
        queue.write_buffer(&vrt.uniforme, 0, bytemuck::bytes_of(&vrt.u));

        // Oublie ce qui n'a pas servi depuis longtemps.
        self.maillages.retain(|_, r| image - r.vu < 600);
        self.vues.retain(|_, v| image - v.vu < 600);
        true
    }

    /// Tests : la version dont l'arbre de la piece `k` est pret.
    #[cfg(test)]
    pub(crate) fn version_preparee(&self, k: (u64, MeshId)) -> Option<u64> {
        self.maillages.get(&k).map(|r| r.version)
    }

    /// Tests : les arbres en construction dont la piece plait a `filtre`.
    #[cfg(test)]
    pub(crate) fn en_construction(&self, filtre: impl Fn(&(u64, MeshId)) -> bool) -> usize {
        self.atelier.en_cours(filtre)
    }

    /// Ou en est l'accumulation de la vue `cle` (echantillons, signature) :
    /// la meme image tant qu'il ne change pas.
    pub(crate) fn etat(&self, cle: u64) -> Option<(u32, u64)> {
        self.vues.get(&cle).map(|v| (v.n, v.signature))
    }

    /// Les arbres de la vue `vue` encore en construction.
    pub(crate) fn en_preparation(&self, vue: u64) -> usize {
        self.atelier.en_cours(|k| k.0 == vue) + self.attentes.get(&vue).copied().unwrap_or(0)
    }

    /// La vue `vue` est detruite : plus rien a elle (sa cible : `cle`).
    pub(crate) fn oublier_vue(&mut self, vue: u64, cle: u64) {
        self.maillages.retain(|k, _| k.0 != vue);
        self.atelier.oublier(|k| k.0 != vue);
        self.attentes.remove(&vue);
        self.vues.remove(&cle);
    }

    /// Tests : ce qui est encore garde pour la vue `vue` (sa cible : `cle`).
    #[cfg(test)]
    pub(crate) fn gardes(&self, vue: u64, cle: u64) -> usize {
        self.maillages.keys().filter(|k| k.0 == vue).count() + self.atelier.en_cours(|k| k.0 == vue) + usize::from(self.attentes.contains_key(&vue)) + usize::from(self.vues.contains_key(&cle))
    }

    /// La vue `vue` n'est plus tracee : ses pieces cachees n'attendent plus.
    pub(crate) fn sans_attente(&mut self, vue: u64) {
        self.attentes.remove(&vue);
    }

    /// Hors fenetre : `k` echantillons de plus au prochain `lancer` (0 : aucun,
    /// l'affichage de ce qui est accumule). Rend le total.
    pub(crate) fn lot(&mut self, queue: &wgpu::Queue, cle: u64, k: u32) -> u32 {
        let Some(v) = self.vues.get_mut(&cle) else { return 0 };
        v.a_faire = k;
        v.u.compte = [v.n, k, v.n + k, v.u.compte[3]];
        v.n += k;
        queue.write_buffer(&v.uniforme, 0, bytemuck::bytes_of(&v.u));
        v.n
    }

    /// Hors fenetre : les echantillons du prochain envoi, d'apres la duree
    /// (ms) du precedent de `k` echantillons (`None` : le premier).
    pub(crate) fn par_envoi(precedent: Option<(u32, f64)>) -> u32 {
        match precedent {
            Some((k, ms)) if k > 0 && ms > 0.0 => ((BUDGET_ENVOI_MS / (ms / k as f64)) as u32).clamp(1, 256),
            _ => PAR_ENVOI,
        }
    }

    /// Ajoute les echantillons prevus a la somme de la vue `cle`.
    pub(crate) fn lancer(&self, encodeur: &mut wgpu::CommandEncoder, cle: u64) {
        let Some(v) = self.vues.get(&cle) else { return };
        let Some((groupe, _)) = &v.groupes else { return };
        if v.a_faire == 0 {
            return;
        }
        let mut passe = encodeur.begin_compute_pass(&wgpu::ComputePassDescriptor { label: Some("view3d rendu"), timestamp_writes: None });
        passe.set_pipeline(&self.calcul);
        passe.set_bind_group(0, groupe, &[]);
        passe.dispatch_workgroups(v.taille.0.div_ceil(8), v.taille.1.div_ceil(8), 1);
    }

    /// Debruite ce qui est accumule pour la vue `cle` (avant `afficher`) :
    /// seulement s'il est demande et qu'il compte encore (loin du nombre vise).
    pub(crate) fn debruiter(&self, encodeur: &mut wgpu::CommandEncoder, cle: u64) {
        let Some(v) = self.vues.get(&cle) else { return };
        let (n, vise) = (v.u.compte[2], v.u.tailles[1].max(1));
        if v.u.tailles[2] == 0 || n == 0 || n >= vise || v.debruitage.len() != self.pas.len() + 2 {
            return;
        }
        let mut passe = encodeur.begin_compute_pass(&wgpu::ComputePassDescriptor { label: Some("view3d debruiteur"), timestamp_writes: None });
        let groupes = (v.taille.0.div_ceil(8), v.taille.1.div_ceil(8));
        // La preparation selon l'historique lu, puis les passes a-trous.
        let preparation = &v.debruitage[v.lecture];
        for (k, g) in std::iter::once(preparation).chain(&v.debruitage[2..]).enumerate() {
            passe.set_pipeline(if k == 0 { &self.preparation } else { &self.atrous });
            passe.set_bind_group(0, g, &[]);
            passe.dispatch_workgroups(groupes.0, groupes.1, 1);
        }
    }

    /// Affiche la moyenne sur la place de la vue `cle` (viewport et rognage deja poses).
    pub(crate) fn afficher<'p>(&'p self, passe: &mut wgpu::RenderPass<'p>, cle: u64) {
        let Some(v) = self.vues.get(&cle) else { return };
        let Some((_, groupe)) = &v.groupes else { return };
        passe.set_pipeline(&self.affichage);
        passe.set_bind_group(0, groupe, &[]);
        passe.draw(0..3, 0..1);
    }

    /// L'arbre, les triangles (dans l'ordre des feuilles) et les sommets d'un
    /// maillage. Coeurs RT (`rt`) : pas d'arbre (le BLAS est construit par la
    /// carte), les triangles dans leur ordre.
    fn maillage(g: &Geometrie, couleurs: Option<&[[f32; 4]]>, version: u64, version_couleurs: u64, rt: bool) -> MaillageRt {
        if rt {
            let triangles = g.indices.chunks_exact(3).map(|t| [t[0], t[1], t[2], 0]).collect();
            return MaillageRt { version, version_couleurs, noeuds: vec![], triangles, sommets: Self::sommets(g, couleurs), min: g.min, max: g.max, vu: 0 };
        }
        let p = |i: u32| Vec3::from(g.positions[i as usize]);
        let boites: Vec<(Vec3, Vec3)> = g
            .indices
            .chunks_exact(3)
            .map(|t| {
                let (a, b, c) = (p(t[0]), p(t[1]), p(t[2]));
                (a.min(b).min(c), a.max(b).max(c))
            })
            .collect();
        let arbre = Bvh::construire(&boites);
        let triangles = arbre.ordre.iter().map(|&k| {
            let t = &g.indices[3 * k as usize..3 * k as usize + 3];
            [t[0], t[1], t[2], 0]
        });
        MaillageRt { version, version_couleurs, noeuds: arbre.noeuds, triangles: triangles.collect(), sommets: Self::sommets(g, couleurs), min: g.min, max: g.max, vu: 0 }
    }

    fn sommets(g: &Geometrie, couleurs: Option<&[[f32; 4]]>) -> Vec<SommetRt> {
        (0..g.positions.len())
            .map(|i| SommetRt {
                p: g.positions[i],
                couleur: emballer(couleurs.map(|c| c[i]).unwrap_or([1.0; 4])),
                n: g.normales.as_ref().map(|n| n[i]).unwrap_or([0.0; 3]),
                rien: 0,
            })
            .collect()
    }
}

#[cfg(feature = "view3d")]
fn entree(binding: u32, b: &wgpu::Buffer) -> wgpu::BindGroupEntry<'_> {
    wgpu::BindGroupEntry { binding, resource: b.as_entire_binding() }
}
