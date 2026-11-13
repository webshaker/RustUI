//! Le widget d'une `View3d` (widget `shader` d'iced) et ses gestes :
//! glisser a gauche tourne autour du point sous le curseur, glisser au milieu
//! (ou Maj + gauche) deplace en gardant ce point sous le curseur, la molette
//! zoome vers le curseur ; un clic sans glisser designe (`Picked`).
//!
//! La camera n'est pas gardee ici : chaque geste rend une camera a ecrire dans
//! le document (`Sortie::Camera`), que `Panel::add_view3d` y range.

#[cfg(feature = "view3d")]
use glam::Vec3;
#[cfg(feature = "view3d")]
use iced::advanced::Shell;
#[cfg(feature = "view3d")]
use iced::widget::shader::{self, wgpu};
#[cfg(feature = "view3d")]
use iced::{Element, Length, Point, Rectangle, event, keyboard, mouse};

#[cfg(feature = "view3d")]
use super::{Camera, Gpu, MeshId, View3d, View3dEvent};

/// Ce que le widget envoie : une camera a ranger, ou un evenement.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone)]
pub(crate) enum Sortie {
    Camera(Camera),
    Event(View3dEvent),
}

#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq)]
enum Geste {
    Orbite,
    Deplacement,
    /// Bouton sans geste (droit...) : seulement le clic.
    Clic,
}

#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy)]
struct Glisse {
    bouton: mouse::Button,
    geste: Geste,
    /// Position du curseur a l'appui (dans la fenetre).
    depart: Point,
    camera: Camera,
    pivot: Vec3,
    bouge: bool,
}

#[cfg(feature = "view3d")]
#[derive(Default)]
pub(crate) struct Etat3d {
    glisse: Option<Glisse>,
    touches: keyboard::Modifiers,
    survol: Option<(MeshId, usize)>,
}

/// Au-dela de ce deplacement (pixels), l'appui est un geste, plus un clic.
#[cfg(feature = "view3d")]
const SEUIL_CLIC: f32 = 3.0;

#[cfg(feature = "view3d")]
pub(crate) class Programme {
    vue: View3d,

    /// Le widget, sur toute la place, sur le fond de la vue.
    pub(crate) fn element<'a>(vue: &View3d) -> Element<'a, Sortie> {
        let [r, g, b, a] = vue.fond;
        let dessin = iced::widget::shader(Programme { vue: vue.clone() }).width(Length::Fill).height(Length::Fill);
        iced::widget::container(dessin)
            .width(Length::Fill)
            .height(Length::Fill)
            .style(move |_| iced::widget::container::Style { background: Some(iced::Color::from_rgba(r, g, b, a).into()), ..Default::default() })
            .into()
    }

    fn camera_du_geste(&self, g: &Glisse, p: Point, bounds: Rectangle) -> Camera {
        let (dx, dy) = (p.x - g.depart.x, p.y - g.depart.y);
        match g.geste {
            Geste::Orbite => g.camera.orbiter(g.pivot, dx, dy),
            Geste::Deplacement => g.camera.deplacer(g.pivot, dx, dy, bounds.height),
            Geste::Clic => g.camera,
        }
    }

    impl shader::Program<Sortie> {
        type State = Etat3d;
        type Primitive = Primitif;

        fn update(&self, etat: &mut Etat3d, event: shader::Event, bounds: Rectangle, cursor: mouse::Cursor, shell: &mut Shell<'_, Sortie>) -> (event::Status, Option<Sortie>) {
            match event {
                shader::Event::Keyboard(keyboard::Event::ModifiersChanged(m)) => etat.touches = m,
                shader::Event::Mouse(mouse::Event::ButtonPressed(bouton)) => {
                    if etat.glisse.is_none()
                        && let (Some(local), Some(depart)) = (cursor.position_in(bounds), cursor.position())
                    {
                        let geste = match bouton {
                            mouse::Button::Left if etat.touches.shift() => Geste::Deplacement,
                            mouse::Button::Left => Geste::Orbite,
                            mouse::Button::Middle => Geste::Deplacement,
                            _ => Geste::Clic,
                        };
                        let pivot = self.vue.point_sous(local.x, local.y, bounds.width, bounds.height);
                        etat.glisse = Some(Glisse { bouton, geste, depart, camera: self.vue.camera, pivot, bouge: false });
                        return (event::Status::Captured, None);
                    }
                }
                shader::Event::Mouse(mouse::Event::CursorMoved { position }) => {
                    if let Some(g) = &mut etat.glisse {
                        if position.distance(g.depart) > SEUIL_CLIC {
                            g.bouge = true;
                        }
                        let g = *g;
                        if g.bouge && g.geste != Geste::Clic {
                            return (event::Status::Captured, Some(Sortie::Camera(self.camera_du_geste(&g, position, bounds))));
                        }
                        return (event::Status::Captured, None);
                    }
                    if self.vue.survol {
                        let hit = cursor.position_in(bounds).and_then(|l| self.vue.pick(l.x, l.y, bounds.width, bounds.height));
                        let cle = hit.as_ref().map(|h| (h.mesh, h.triangle));
                        if cle != etat.survol {
                            etat.survol = cle;
                            return (event::Status::Ignored, Some(Sortie::Event(View3dEvent::Hovered(hit))));
                        }
                    }
                }
                shader::Event::Mouse(mouse::Event::ButtonReleased(bouton)) => {
                    if let Some(g) = etat.glisse.filter(|g| g.bouton == bouton) {
                        etat.glisse = None;
                        if !g.bouge {
                            let local = Point::new(g.depart.x - bounds.x, g.depart.y - bounds.y);
                            let hit = self.vue.pick(local.x, local.y, bounds.width, bounds.height);
                            return (event::Status::Captured, Some(Sortie::Event(View3dEvent::Picked { hit, button: bouton, modifiers: etat.touches })));
                        }
                        if g.geste != Geste::Clic {
                            let camera = self.camera_du_geste(&g, cursor.position().unwrap_or(g.depart), bounds);
                            shell.publish(Sortie::Camera(camera));
                            return (event::Status::Captured, Some(Sortie::Event(View3dEvent::CameraChanged(camera))));
                        }
                        return (event::Status::Captured, None);
                    }
                }
                shader::Event::Mouse(mouse::Event::WheelScrolled { delta }) => {
                    if let Some(local) = cursor.position_in(bounds) {
                        let crans = match delta {
                            mouse::ScrollDelta::Lines { y, .. } => y,
                            mouse::ScrollDelta::Pixels { y, .. } => y / 40.0,
                        };
                        let vers = self.vue.point_sous(local.x, local.y, bounds.width, bounds.height);
                        let camera = self.vue.camera.zoomer(vers, 0.85f32.powf(crans));
                        shell.publish(Sortie::Camera(camera));
                        return (event::Status::Captured, Some(Sortie::Event(View3dEvent::CameraChanged(camera))));
                    }
                }
                _ => {}
            }
            (event::Status::Ignored, None)
        }

        fn draw(&self, _etat: &Etat3d, _cursor: mouse::Cursor, _bounds: Rectangle) -> Primitif {
            Primitif { vue: self.vue.clone() }
        }

        fn mouse_interaction(&self, etat: &Etat3d, _bounds: Rectangle, _cursor: mouse::Cursor) -> mouse::Interaction {
            match etat.glisse {
                Some(g) if g.bouge && g.geste != Geste::Clic => mouse::Interaction::Grabbing,
                _ => mouse::Interaction::default(),
            }
        }
    }
}

/// Ce que le widget donne a dessiner : la scene telle quelle (les maillages
/// sont partages, pas copies).
#[cfg(feature = "view3d")]
#[derive(Debug)]
pub(crate) class Primitif {
    vue: View3d,

    impl shader::Primitive {
        fn prepare(&self, device: &wgpu::Device, queue: &wgpu::Queue, format: wgpu::TextureFormat, storage: &mut shader::Storage, bounds: &Rectangle, viewport: &shader::Viewport) {
            if bounds.width < 1.0 || bounds.height < 1.0 {
                return;
            }
            if !storage.has::<Gpu>() {
                storage.store(Gpu::new(device, format));
            }
            let Some(gpu) = storage.get_mut::<Gpu>() else { return };
            let taille = viewport.physical_size();
            gpu.profondeur(device, taille.width, taille.height);
            let s = viewport.scale_factor() as f32;
            gpu.preparer(device, queue, &self.vue, self.vue.id, [bounds.x * s, bounds.y * s, bounds.width * s, bounds.height * s]);
        }

        fn render(&self, encoder: &mut wgpu::CommandEncoder, storage: &shader::Storage, target: &wgpu::TextureView, clip_bounds: &Rectangle<u32>) {
            if let Some(gpu) = storage.get::<Gpu>() {
                gpu.passe(encoder, target, self.vue.id, [clip_bounds.x, clip_bounds.y, clip_bounds.width, clip_bounds.height], None);
            }
        }
    }
}
