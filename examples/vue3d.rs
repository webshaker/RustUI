//! Une vue 3D dans un decoupage : `cargo run --example vue3d --features view3d`.
//!
//! Glisser a gauche : tourner autour du point sous le curseur ; au milieu (ou
//! Maj + gauche) : deplacer ; molette : zoomer vers le curseur ; clic : designer.
//! La bordure entre les panneaux se tire.
use rust_ui::view3d::{AxesStyle, Instance, MeshData, Navigation, Plane, RenderStyle, StdView, View3d, View3dEvent};
use rust_ui::{Direction, Panel, Window};

struct Document {
    vue: View3d,
    designe: String,
    coupe: bool,
}

/// Un cube de cote 2, centre sur `c`, triangles tournes vers l'exterieur.
fn cube(c: [f32; 3]) -> MeshData {
    let positions: Vec<[f32; 3]> = (0..8)
        .map(|i| [c[0] + if i & 1 == 0 { -1.0 } else { 1.0 }, c[1] + if i & 2 == 0 { -1.0 } else { 1.0 }, c[2] + if i & 4 == 0 { -1.0 } else { 1.0 }])
        .collect();
    let indices = vec![0, 2, 1, 1, 2, 3, 4, 5, 6, 5, 7, 6, 0, 1, 4, 1, 5, 4, 2, 6, 3, 3, 6, 7, 0, 4, 2, 2, 4, 6, 1, 3, 5, 3, 7, 5];
    MeshData { positions, indices, ..Default::default() }
}

fn main() -> rust_ui::AppResult {
    let mut vue = View3d::new();
    let a = vue.add_mesh(cube([0.0, 0.0, 1.0]));
    vue.set_tag(a, 1);
    let b = vue.add_mesh(cube([3.0, 0.5, 1.0]));
    vue.set_tag(b, 2);
    vue.set_instance(b, Instance { color: [0.9, 0.55, 0.2, 1.0], ..Default::default() });
    vue.show_axes(true);
    vue.show_grid(Some(1.0));
    vue.set_view(StdView::Iso);
    // L'icone du coin choisit le style ; VUE3D_STYLE=rt ou shader : demarrer
    // en path tracing (coeurs RT ou shader), pour les comparer.
    vue.set_render_style_picker(true);
    match std::env::var("VUE3D_STYLE").as_deref() {
        Ok("rt") => vue.set_render_style(RenderStyle::RayTracedRt),
        Ok("shader") => vue.set_render_style(RenderStyle::RayTraced),
        _ => {}
    }

    let mut window = Window::new("Vue 3D", 1200.0, 700.0);
    let ecran = window.add_screen("vue");
    let split = ecran.add_splitter(Direction::Horizontal, [1, 3]);
    split.add_panel(|_, p: &mut Panel<Document>, d| {
        p.add_title("Vue 3D");
        p.add_line("Designe", d.designe.clone());
        p.add_checkbox("Coupe", d.coupe, |d: &mut Document, v| {
            d.coupe = v;
            d.vue.set_section(v.then_some(Plane { point: [0.0, 0.0, 1.0], normal: [0.0, -1.0, 0.0], cap_color: Some([0.85, 0.3, 0.25, 1.0]) }));
        });
        let sketchup = d.vue.navigation() == Navigation::SketchUp;
        p.add_checkbox("Navigation et axes SketchUp", sketchup, |d: &mut Document, v| {
            d.vue.set_navigation(if v { Navigation::SketchUp } else { Navigation::Default });
            d.vue.set_axes_style(if v { AxesStyle::SketchUp } else { AxesStyle::Gizmo });
        });
        if sketchup {
            p.add_line("Outil", format!("{:?}", d.vue.nav_tool()));
        }
        p.add_button("Iso", |d: &mut Document| d.vue.set_view(StdView::Iso));
        p.add_button("Dessus", |d: &mut Document| d.vue.set_view(StdView::Top));
        p.add_button("Planche PNG", |d: &mut Document| {
            if let Err(e) = d.vue.render_sheet(1024).and_then(|i| i.save_png("vue3d_planche.png")) {
                d.designe = e;
            }
        });
    });
    split.add_panel(|_, p: &mut Panel<Document>, d| {
        p.set_padding(0);
        p.add_view3d(&d.vue, |d: &mut Document| &mut d.vue, |d, ev| {
            if let View3dEvent::Picked { hit, .. } = ev {
                d.designe = hit.map(|h| format!("objet {} (triangle {})", h.tag, h.triangle)).unwrap_or_else(|| "rien".into());
                for id in d.vue.meshes() {
                    let mut i = d.vue.instance(id).unwrap_or_default();
                    i.highlight = hit.is_some_and(|h| h.mesh == id);
                    d.vue.set_instance(id, i);
                }
            }
        });
    });
    window.show("vue");
    window.run(Document { vue, designe: "rien".into(), coupe: false })
}
