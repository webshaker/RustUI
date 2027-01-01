//! `RenderStyle::RayTracedRt` : le path tracing par les coeurs RT.
//!
//! Le ray query de wgpu 27 est experimental et doit etre demande a la
//! creation du device ; celui de la fenetre est cree par iced 0.14 sans lui
//! (et sans moyen de le demander). Le pont ouvre donc son propre device
//! Vulkan (un seul pour tout le programme), y fait tourner un `Traceur` en
//! mode RT (memes echantillons, meme debruiteur, meme affichage que
//! `RayTraced` : seul le parcours de la scene change), puis recopie l'image
//! obtenue dans une texture du device de la fenetre, qu'une passe pose a la
//! place de la vue. La recopie ne se fait que quand l'image a change.

#[cfg(feature = "view3d")]
use std::collections::HashMap;
#[cfg(feature = "view3d")]
use std::sync::OnceLock;

#[cfg(feature = "view3d")]
use iced::wgpu;
#[cfg(feature = "view3d")]
use wgpu::util::DeviceExt;

#[cfg(feature = "view3d")]
use super::{Traceur, View3d};
#[cfg(feature = "view3d")]
import { surveiller } from "./perte.rsc";

/// Pose l'image recopiee sur la place de la vue (pixel pour pixel).
#[cfg(feature = "view3d")]
const SOURCE_COPIE: &str = r#"
struct Place { xy: vec4<f32> };
@group(0) @binding(0) var<uniform> place: Place;
@group(0) @binding(1) var image: texture_2d<f32>;

@vertex
fn vs_plein(@builtin(vertex_index) i: u32) -> @builtin(position) vec4<f32> {
    let p = vec2<f32>(f32((i << 1u) & 2u), f32(i & 2u));
    return vec4<f32>(p * 2.0 - 1.0, 0.0, 1.0);
}

@fragment
fn fs_copie(@builtin(position) pos: vec4<f32>) -> @location(0) vec4<f32> {
    let t = vec2<i32>(textureDimensions(image));
    let p = clamp(vec2<i32>(floor(pos.xy - place.xy.xy)), vec2<i32>(0), t - vec2<i32>(1));
    return textureLoad(image, p, 0);
}
"#;

/// Le device Vulkan avec ray query, et sa file.
#[cfg(feature = "view3d")]
pub(crate) struct MaterielRt {
    pub(crate) device: wgpu::Device,
    pub(crate) queue: wgpu::Queue,
    /// Le nom de la carte (le banc l'affiche).
    #[cfg_attr(not(test), allow(dead_code))]
    pub(crate) nom: String,
}

/// Ce qu'il faut pour une vue : l'image sur le device RT, sa lecture, la
/// texture du device de la fenetre et son groupe.
#[cfg(feature = "view3d")]
struct VuePont {
    taille: (u32, u32),
    vue_rt: wgpu::TextureView,
    texture_rt: wgpu::Texture,
    lecture: wgpu::Buffer,
    ligne: u32,
    texture: wgpu::Texture,
    place: wgpu::Buffer,
    groupe: wgpu::BindGroup,
    /// L'etat du traceur deja recopie (echantillons, signature).
    recopie: Option<(u32, u64)>,
    vu: u64,
}

#[cfg(feature = "view3d")]
pub(crate) class PontRt {
    traceur: Traceur,
    format: wgpu::TextureFormat,
    copie: wgpu::RenderPipeline,
    disposition: wgpu::BindGroupLayout,
    vues: HashMap<u64, VuePont>,
    image: u64,

    /// Le device RT, ouvert au premier appel (Vulkan, la carte la plus
    /// puissante, `EXPERIMENTAL_RAY_QUERY`) ; l'erreur sinon, pour toujours.
    pub(crate) fn materiel() -> Result<&'static MaterielRt, String> {
        static MATERIEL: OnceLock<Result<MaterielRt, String>> = OnceLock::new();
        MATERIEL
            .get_or_init(|| {
                let instance = wgpu::Instance::new(&wgpu::InstanceDescriptor { backends: wgpu::Backends::VULKAN, ..Default::default() });
                let adaptateur = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
                    power_preference: wgpu::PowerPreference::HighPerformance,
                    force_fallback_adapter: false,
                    compatible_surface: None,
                }))
                .map_err(|_| "view3d : pas d'adaptateur Vulkan pour les coeurs RT".to_string())?;
                if !adaptateur.features().contains(wgpu::Features::EXPERIMENTAL_RAY_QUERY) {
                    return Err(format!("view3d : {} n'a pas de ray query (Vulkan)", adaptateur.get_info().name));
                }
                let (device, queue) = pollster::block_on(adaptateur.request_device(&wgpu::DeviceDescriptor {
                    label: Some("rust_ui view3d coeurs RT"),
                    required_features: wgpu::Features::EXPERIMENTAL_RAY_QUERY,
                    required_limits: adaptateur.limits(),
                    // SAFETY : fonction experimentale de wgpu (des bogues possibles,
                    // pas d'usage indefini de notre cote) ; accord d'Etienne du
                    // 2026-11-27 pour ce style de rendu.
                    experimental_features: unsafe { wgpu::ExperimentalFeatures::enabled() },
                    ..Default::default()
                }))
                .map_err(|e| format!("view3d : coeurs RT : {e}"))?;
                surveiller(&device, "coeurs RT");
                Ok(MaterielRt { device, queue, nom: adaptateur.get_info().name })
            })
            .as_ref()
            .map_err(|e| e.clone())
    }

    /// Le pont vers le device de la fenetre `device` (cible au format
    /// `format`) ; `None` sans coeurs RT.
    pub(crate) fn new(device: &wgpu::Device, format: wgpu::TextureFormat) -> Option<Self> {
        let m = Self::materiel().ok()?;
        let traceur = Traceur::new(&m.device, format, true)?;
        let module = device.create_shader_module(wgpu::ShaderModuleDescriptor { label: Some("view3d coeurs RT copie"), source: wgpu::ShaderSource::Wgsl(SOURCE_COPIE.into()) });
        let f = wgpu::ShaderStages::FRAGMENT;
        let disposition = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("view3d coeurs RT copie"),
            entries: &[
                wgpu::BindGroupLayoutEntry { binding: 0, visibility: f, ty: wgpu::BindingType::Buffer { ty: wgpu::BufferBindingType::Uniform, has_dynamic_offset: false, min_binding_size: None }, count: None },
                wgpu::BindGroupLayoutEntry { binding: 1, visibility: f, ty: wgpu::BindingType::Texture { sample_type: wgpu::TextureSampleType::Float { filterable: false }, view_dimension: wgpu::TextureViewDimension::D2, multisampled: false }, count: None },
            ],
        });
        let agencement = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor { label: Some("view3d coeurs RT copie"), bind_group_layouts: &[&disposition], push_constant_ranges: &[] });
        let copie = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("view3d coeurs RT copie"),
            layout: Some(&agencement),
            vertex: wgpu::VertexState { module: &module, entry_point: Some("vs_plein"), compilation_options: Default::default(), buffers: &[] },
            primitive: wgpu::PrimitiveState::default(),
            depth_stencil: None,
            multisample: wgpu::MultisampleState::default(),
            fragment: Some(wgpu::FragmentState { module: &module, entry_point: Some("fs_copie"), compilation_options: Default::default(), targets: &[Some(wgpu::ColorTargetState { format, blend: None, write_mask: wgpu::ColorWrites::ALL })] }),
            multiview: None,
            cache: None,
        });
        Some(PontRt { traceur, format, copie, disposition, vues: HashMap::new(), image: 0 })
    }

    /// Prepare la vue `cle` (comme `Traceur::preparer`, sur le device RT) ;
    /// a l'ecran, les echantillons de cette image y sont lances et l'image
    /// recopiee. Rend `false` quand la vue se dessine en `Shaded` (geste).
    pub(crate) fn preparer(&mut self, device: &wgpu::Device, queue: &wgpu::Queue, vue: &View3d, cle: u64, viewport: [f32; 4], hors_ecran: bool) -> bool {
        let Ok(m) = Self::materiel() else { return false };
        self.image += 1;
        let (l, h) = (viewport[2].round().max(1.0) as u32, viewport[3].round().max(1.0) as u32);
        let trace = self.traceur.preparer(&m.device, &m.queue, vue, cle, [0.0, 0.0, l as f32, h as f32], hors_ecran);
        self.place(device, queue, cle, (l, h), [viewport[0], viewport[1]]);
        if trace && !hors_ecran {
            self.recopier(queue, cle);
        }
        self.vues.retain(|_, v| self.image - v.vu < 600);
        trace
    }

    /// Hors fenetre : `echantillons` par pixel par envois (comme
    /// `Gpu::hors_ecran`), puis l'image recopiee.
    pub(crate) fn accumuler(&mut self, queue: &wgpu::Queue, cle: u64, echantillons: u32) {
        let Ok(m) = Self::materiel() else { return };
        let (mut n, mut precedent) = (0, None);
        while n < echantillons {
            let k = Traceur::par_envoi(precedent).min(echantillons - n);
            n = self.traceur.lot(&m.queue, cle, k);
            let debut = std::time::Instant::now();
            let mut e = m.device.create_command_encoder(&wgpu::CommandEncoderDescriptor { label: Some("view3d coeurs RT") });
            self.traceur.lancer(&mut e, cle);
            m.queue.submit([e.finish()]);
            let _ = m.device.poll(wgpu::PollType::wait_indefinitely());
            precedent = Some((k, debut.elapsed().as_secs_f64() * 1000.0));
        }
        self.traceur.lot(&m.queue, cle, 0);
        if let Some(v) = self.vues.get_mut(&cle) {
            v.recopie = None;
        }
        self.recopier(queue, cle);
    }

    /// Les tampons et textures de la vue `cle` a la taille `(l, h)`, posee
    /// en `xy` (pixels physiques) dans la cible de la fenetre.
    fn place(&mut self, device: &wgpu::Device, queue: &wgpu::Queue, cle: u64, (l, h): (u32, u32), xy: [f32; 2]) {
        let Ok(m) = Self::materiel() else { return };
        let image = self.image;
        if self.vues.get(&cle).is_none_or(|v| v.taille != (l, h)) {
            let taille = wgpu::Extent3d { width: l, height: h, depth_or_array_layers: 1 };
            let texture_rt = m.device.create_texture(&wgpu::TextureDescriptor {
                label: Some("view3d coeurs RT image"),
                size: taille,
                mip_level_count: 1,
                sample_count: 1,
                dimension: wgpu::TextureDimension::D2,
                format: self.format,
                usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::COPY_SRC,
                view_formats: &[],
            });
            let ligne = (l * 4).div_ceil(wgpu::COPY_BYTES_PER_ROW_ALIGNMENT) * wgpu::COPY_BYTES_PER_ROW_ALIGNMENT;
            let lecture = m.device.create_buffer(&wgpu::BufferDescriptor { label: Some("view3d coeurs RT lecture"), size: ligne as u64 * h as u64, usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ, mapped_at_creation: false });
            let texture = device.create_texture(&wgpu::TextureDescriptor {
                label: Some("view3d coeurs RT recopie"),
                size: taille,
                mip_level_count: 1,
                sample_count: 1,
                dimension: wgpu::TextureDimension::D2,
                format: self.format,
                usage: wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::COPY_DST,
                view_formats: &[],
            });
            let place = device.create_buffer_init(&wgpu::util::BufferInitDescriptor { label: Some("view3d coeurs RT place"), contents: bytemuck::cast_slice(&[xy[0], xy[1], 0.0f32, 0.0]), usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST });
            let vue_texture = texture.create_view(&Default::default());
            let groupe = device.create_bind_group(&wgpu::BindGroupDescriptor {
                label: Some("view3d coeurs RT copie"),
                layout: &self.disposition,
                entries: &[wgpu::BindGroupEntry { binding: 0, resource: place.as_entire_binding() }, wgpu::BindGroupEntry { binding: 1, resource: wgpu::BindingResource::TextureView(&vue_texture) }],
            });
            let vue_rt = texture_rt.create_view(&Default::default());
            self.vues.insert(cle, VuePont { taille: (l, h), vue_rt, texture_rt, lecture, ligne, texture, place, groupe, recopie: None, vu: image });
        }
        let v = self.vues.get_mut(&cle).expect("vue du pont");
        v.vu = image;
        queue.write_buffer(&v.place, 0, bytemuck::cast_slice(&[xy[0], xy[1], 0.0f32, 0.0]));
    }

    /// Debruite et affiche l'accumulation sur le device RT, la lit, et la
    /// recopie dans la texture de la fenetre (si elle a change depuis).
    fn recopier(&mut self, queue: &wgpu::Queue, cle: u64) {
        let Ok(m) = Self::materiel() else { return };
        let etat = self.traceur.etat(cle);
        let Some(v) = self.vues.get_mut(&cle) else { return };
        if etat.is_some() && v.recopie == etat {
            return;
        }
        let (l, h) = v.taille;
        let mut e = m.device.create_command_encoder(&wgpu::CommandEncoderDescriptor { label: Some("view3d coeurs RT recopie") });
        self.traceur.debruiter(&mut e, cle);
        {
            let mut passe = e.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: Some("view3d coeurs RT affichage"),
                color_attachments: &[Some(wgpu::RenderPassColorAttachment { view: &v.vue_rt, depth_slice: None, resolve_target: None, ops: wgpu::Operations { load: wgpu::LoadOp::Clear(wgpu::Color::TRANSPARENT), store: wgpu::StoreOp::Store } })],
                depth_stencil_attachment: None,
                timestamp_writes: None,
                occlusion_query_set: None,
            });
            self.traceur.afficher(&mut passe, cle);
        }
        let taille = wgpu::Extent3d { width: l, height: h, depth_or_array_layers: 1 };
        e.copy_texture_to_buffer(
            wgpu::TexelCopyTextureInfo { texture: &v.texture_rt, mip_level: 0, origin: wgpu::Origin3d::ZERO, aspect: wgpu::TextureAspect::All },
            wgpu::TexelCopyBufferInfo { buffer: &v.lecture, layout: wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some(v.ligne), rows_per_image: Some(h) } },
            taille,
        );
        m.queue.submit([e.finish()]);
        let tranche = v.lecture.slice(..);
        let (envoi, reception) = std::sync::mpsc::channel();
        tranche.map_async(wgpu::MapMode::Read, move |r| {
            let _ = envoi.send(r);
        });
        let _ = m.device.poll(wgpu::PollType::wait_indefinitely());
        if !matches!(reception.recv(), Ok(Ok(()))) {
            return;
        }
        {
            let octets = tranche.get_mapped_range();
            queue.write_texture(
                wgpu::TexelCopyTextureInfo { texture: &v.texture, mip_level: 0, origin: wgpu::Origin3d::ZERO, aspect: wgpu::TextureAspect::All },
                &octets,
                wgpu::TexelCopyBufferLayout { offset: 0, bytes_per_row: Some(v.ligne), rows_per_image: Some(h) },
                taille,
            );
        }
        v.lecture.unmap();
        v.recopie = etat;
    }

    /// Pose l'image recopiee de la vue `cle` (viewport et rognage deja poses).
    pub(crate) fn afficher<'p>(&'p self, passe: &mut wgpu::RenderPass<'p>, cle: u64) {
        let Some(v) = self.vues.get(&cle) else { return };
        passe.set_pipeline(&self.copie);
        passe.set_bind_group(0, &v.groupe, &[]);
        passe.draw(0..3, 0..1);
    }

    /// Les arbres de la vue `vue` encore en preparation.
    pub(crate) fn en_preparation(&self, vue: u64) -> usize {
        self.traceur.en_preparation(vue)
    }

    /// La vue `vue` est detruite : plus rien a elle (sa cible : `cle`).
    pub(crate) fn oublier_vue(&mut self, vue: u64, cle: u64) {
        self.traceur.oublier_vue(vue, cle);
        self.vues.remove(&cle);
        // Ce device ne recoit plus rien si aucune autre vue ne s'y trace :
        // rendre tout de suite ce que ses envois finis retenaient.
        if let Ok(m) = Self::materiel() {
            let _ = m.device.poll(wgpu::PollType::Poll);
        }
    }

    /// Tests : ce qui est encore garde pour la vue `vue` (sa cible : `cle`).
    #[cfg(test)]
    pub(crate) fn gardes(&self, vue: u64, cle: u64) -> usize {
        self.traceur.gardes(vue, cle) + usize::from(self.vues.contains_key(&cle))
    }

    /// La vue `vue` n'est plus tracee par les coeurs RT.
    pub(crate) fn sans_attente(&mut self, vue: u64) {
        self.traceur.sans_attente(vue);
    }
}
