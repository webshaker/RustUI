//! Le widget d'une `View3d` (widget `shader` d'iced) et ses gestes.
//!
//! `Navigation::Default` : glisser a gauche tourne autour du point sous le
//! curseur, glisser au milieu (ou Maj + gauche) deplace en gardant ce point
//! sous le curseur. `Navigation::SketchUp` : le milieu tourne, Maj + milieu (ou le droit)
//! deplace, double clic du milieu recentre ; le gauche suit l'outil
//! (`NavTool`, touches O, H, Z, Echap ; Maj + Z cadre tout). Dans les deux,
//! la molette zoome vers le curseur et un clic sans glisser designe (`Picked`).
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
use super::{Camera, Gpu, MeshId, NavTool, Navigation, View3d, View3dEvent};
#[cfg(feature = "view3d")]
use std::time::{Duration, Instant};

/// Ce que le widget envoie : une camera a ranger, ou un evenement.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone)]
pub(crate) enum Sortie {
    Camera(Camera),
    Event(View3dEvent),
    /// L'outil de navigation choisi au clavier (navigation SketchUp).
    Outil(NavTool),
}

#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq)]
enum Geste {
    Orbite,
    Deplacement,
    Zoom,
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
    /// Le dernier clic du milieu, pour le double clic.
    clic_milieu: Option<(Instant, Point)>,
}

/// Au-dela de ce deplacement (pixels), l'appui est un geste, plus un clic.
#[cfg(feature = "view3d")]
const SEUIL_CLIC: f32 = 3.0;
#[cfg(feature = "view3d")]
const DOUBLE_CLIC: Duration = Duration::from_millis(400);
#[cfg(feature = "view3d")]
const SEUIL_DOUBLE: f32 = 6.0;
/// Outil Zoom : facteur de distance par pixel glisse (vers le bas : on recule).
#[cfg(feature = "view3d")]
const ZOOM_PAR_PIXEL: f32 = 1.01;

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
            // Vers le haut : on se rapproche du point vise a l'appui.
            Geste::Zoom => g.camera.zoomer(g.pivot, ZOOM_PAR_PIXEL.powf(dy)),
            Geste::Clic => g.camera,
        }
    }

    /// Le geste d'un bouton, selon la navigation et l'outil.
    fn geste(&self, bouton: mouse::Button, touches: keyboard::Modifiers) -> Geste {
        match self.vue.navigation {
            Navigation::Default => match bouton {
                mouse::Button::Left if touches.shift() => Geste::Deplacement,
                mouse::Button::Left => Geste::Orbite,
                mouse::Button::Middle => Geste::Deplacement,
                _ => Geste::Clic,
            },
            Navigation::SketchUp => match bouton {
                mouse::Button::Middle if touches.shift() => Geste::Deplacement,
                mouse::Button::Middle => Geste::Orbite,
                // Glisser a droite deplace aussi ; un clic droit reste un `Picked` (menu contextuel).
                mouse::Button::Right => Geste::Deplacement,
                mouse::Button::Left => match self.vue.outil {
                    NavTool::Select => Geste::Clic,
                    NavTool::Orbit => Geste::Orbite,
                    NavTool::Pan => Geste::Deplacement,
                    NavTool::Zoom => Geste::Zoom,
                },
                _ => Geste::Clic,
            },
        }
    }

    /// Les touches de la navigation SketchUp (curseur sur la vue) : un outil a
    /// ranger dans le document, ou une camera (Maj + Z : tout cadrer).
    fn touche(&self, key: &keyboard::Key, touches: keyboard::Modifiers, bounds: Rectangle) -> Option<Sortie> {
        use keyboard::key::Named;
        if touches.control() || touches.alt() || touches.logo() {
            return None;
        }
        let outil = match key.as_ref() {
            keyboard::Key::Named(Named::Escape) => NavTool::Select,
            keyboard::Key::Character(c) if c.eq_ignore_ascii_case("o") => NavTool::Orbit,
            keyboard::Key::Character(c) if c.eq_ignore_ascii_case("h") => NavTool::Pan,
            keyboard::Key::Character(c) if c.eq_ignore_ascii_case("z") && touches.shift() => {
                let (a, b) = self.vue.boite()?;
                let mut camera = self.vue.camera;
                camera.cadrer(a, b, bounds.width / bounds.height.max(1.0));
                return Some(Sortie::Camera(camera));
            }
            keyboard::Key::Character(c) if c.eq_ignore_ascii_case("z") => NavTool::Zoom,
            _ => return None,
        };
        // Echap deja en Select : laisse passer, l'application s'en sert.
        (outil != self.vue.outil).then_some(Sortie::Outil(outil))
    }

    impl shader::Program<Sortie> {
        type State = Etat3d;
        type Primitive = Primitif;

        fn update(&self, etat: &mut Etat3d, event: shader::Event, bounds: Rectangle, cursor: mouse::Cursor, shell: &mut Shell<'_, Sortie>) -> (event::Status, Option<Sortie>) {
            let sketchup = self.vue.navigation == Navigation::SketchUp;
            match event {
                shader::Event::Keyboard(keyboard::Event::ModifiersChanged(m)) => etat.touches = m,
                shader::Event::Keyboard(keyboard::Event::KeyPressed { key, modifiers, .. }) => {
                    if sketchup
                        && etat.glisse.is_none()
                        && cursor.is_over(bounds)
                        && let Some(s) = self.touche(&key, modifiers, bounds)
                    {
                        if let Sortie::Camera(c) = s {
                            shell.publish(Sortie::Camera(c));
                            return (event::Status::Captured, Some(Sortie::Event(View3dEvent::CameraChanged(c))));
                        }
                        return (event::Status::Captured, Some(s));
                    }
                }
                shader::Event::Mouse(mouse::Event::ButtonPressed(bouton)) => {
                    if etat.glisse.is_none()
                        && let (Some(local), Some(depart)) = (cursor.position_in(bounds), cursor.position())
                    {
                        let geste = self.geste(bouton, etat.touches);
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
                            // Double clic du milieu (SketchUp) : recentre sur le point vise.
                            if sketchup && bouton == mouse::Button::Middle {
                                let maintenant = Instant::now();
                                let double = etat.clic_milieu.is_some_and(|(t, p)| maintenant.duration_since(t) <= DOUBLE_CLIC && p.distance(g.depart) <= SEUIL_DOUBLE);
                                if double {
                                    etat.clic_milieu = None;
                                    let camera = g.camera.recentrer(g.pivot);
                                    shell.publish(Sortie::Camera(camera));
                                    return (event::Status::Captured, Some(Sortie::Event(View3dEvent::CameraChanged(camera))));
                                }
                                etat.clic_milieu = Some((maintenant, g.depart));
                            }
                            // Avec un outil de navigation, le clic gauche ne designe pas.
                            if sketchup && bouton == mouse::Button::Left && g.geste != Geste::Clic {
                                return (event::Status::Captured, None);
                            }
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

        fn mouse_interaction(&self, etat: &Etat3d, bounds: Rectangle, cursor: mouse::Cursor) -> mouse::Interaction {
            match etat.glisse {
                Some(g) if g.bouge && g.geste != Geste::Clic => mouse::Interaction::Grabbing,
                Some(_) => mouse::Interaction::default(),
                // L'outil de navigation se voit au curseur.
                None if self.vue.navigation == Navigation::SketchUp && cursor.is_over(bounds) => match self.vue.outil {
                    NavTool::Select => mouse::Interaction::default(),
                    NavTool::Orbit | NavTool::Pan => mouse::Interaction::Grab,
                    NavTool::Zoom => mouse::Interaction::ResizingVertically,
                },
                None => mouse::Interaction::default(),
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

#[cfg(all(test, feature = "view3d"))]
mod tests {
    use super::*;
    use crate::view3d::{MeshData, StdView};

    use iced::widget::shader::Program;

    const B: Rectangle = Rectangle { x: 0.0, y: 0.0, width: 400.0, height: 300.0 };

    /// Un carre de 4 dans le plan z = 0, vu de dessus.
    fn scene(navigation: Navigation) -> View3d {
        let mut vue = View3d::new();
        let positions = vec![[-2.0, -2.0, 0.0], [2.0, -2.0, 0.0], [2.0, 2.0, 0.0], [-2.0, 2.0, 0.0]];
        vue.add_mesh(MeshData { positions, indices: vec![0, 1, 2, 0, 2, 3], ..Default::default() });
        vue.set_view(StdView::Top);
        vue.set_navigation(navigation);
        vue
    }

    /// Envoie un evenement ; rend ce qui sort (publie, puis rendu).
    fn envoyer(vue: &View3d, etat: &mut Etat3d, ev: shader::Event, curseur: Point) -> Vec<Sortie> {
        let mut publies = vec![];
        let mut shell = Shell::new(&mut publies);
        let (_, sortie) = Programme { vue: vue.clone() }.update(etat, ev, B, mouse::Cursor::Available(curseur), &mut shell);
        publies.extend(sortie);
        publies
    }

    /// Appui, deplacement eventuel, lacher : tout ce qui sort.
    fn geste(vue: &View3d, etat: &mut Etat3d, bouton: mouse::Button, de: Point, a: Point) -> Vec<Sortie> {
        let mut s = envoyer(vue, etat, shader::Event::Mouse(mouse::Event::ButtonPressed(bouton)), de);
        if a != de {
            s.extend(envoyer(vue, etat, shader::Event::Mouse(mouse::Event::CursorMoved { position: a }), a));
        }
        s.extend(envoyer(vue, etat, shader::Event::Mouse(mouse::Event::ButtonReleased(bouton)), a));
        s
    }

    fn camera(s: &[Sortie]) -> bool {
        s.iter().any(|s| matches!(s, Sortie::Camera(_)))
    }

    fn designe(s: &[Sortie]) -> bool {
        s.iter().any(|s| matches!(s, Sortie::Event(View3dEvent::Picked { .. })))
    }

    fn touche(vue: &View3d, etat: &mut Etat3d, c: &str, touches: keyboard::Modifiers) -> Vec<Sortie> {
        let key = keyboard::Key::Character(c.into());
        let ev = keyboard::Event::KeyPressed { key: key.clone(), modified_key: key, physical_key: keyboard::key::Physical::Unidentified(keyboard::key::NativeCode::Unidentified), location: keyboard::Location::Standard, modifiers: touches, text: None };
        envoyer(vue, etat, shader::Event::Keyboard(ev), Point::new(200.0, 150.0))
    }

    #[test]
    fn navigation_par_defaut_inchangee() {
        let vue = scene(Navigation::Default);
        let mut etat = Etat3d::default();
        let (c, loin) = (Point::new(200.0, 150.0), Point::new(260.0, 150.0));
        assert!(camera(&geste(&vue, &mut etat, mouse::Button::Left, c, loin)), "gauche : orbite");
        assert!(camera(&geste(&vue, &mut etat, mouse::Button::Middle, c, loin)), "milieu : deplace");
        assert!(designe(&geste(&vue, &mut etat, mouse::Button::Left, c, c)));
        assert!(touche(&vue, &mut etat, "o", keyboard::Modifiers::empty()).is_empty(), "pas de touches");
    }

    #[test]
    fn navigation_sketchup() {
        let mut vue = scene(Navigation::SketchUp);
        let mut etat = Etat3d::default();
        let (c, loin) = (Point::new(200.0, 150.0), Point::new(260.0, 150.0));
        // Le gauche est a l'application : il designe, ne tourne pas.
        let s = geste(&vue, &mut etat, mouse::Button::Left, c, loin);
        assert!(!camera(&s) && !designe(&s), "un glisser gauche ne fait rien");
        assert!(designe(&geste(&vue, &mut etat, mouse::Button::Left, c, c)));
        // Le milieu tourne autour du point vise, Maj + milieu deplace.
        let s = geste(&vue, &mut etat, mouse::Button::Middle, c, loin);
        let Some(Sortie::Camera(orbite)) = s.first() else { panic!("milieu : pas de camera") };
        assert!((orbite.yaw - vue.camera.yaw).abs() > 1.0);
        etat.touches = keyboard::Modifiers::SHIFT;
        let s = geste(&vue, &mut etat, mouse::Button::Middle, c, loin);
        let Some(Sortie::Camera(depl)) = s.first() else { panic!("Maj + milieu : pas de camera") };
        assert_eq!(depl.yaw, vue.camera.yaw);
        assert_ne!(depl.target, vue.camera.target);
        etat.touches = keyboard::Modifiers::empty();
        // Glisser a droite deplace ; un clic droit designe (menu contextuel).
        let s = geste(&vue, &mut etat, mouse::Button::Right, c, loin);
        let Some(Sortie::Camera(droit)) = s.first() else { panic!("droit : pas de camera") };
        assert_eq!(droit.yaw, vue.camera.yaw);
        assert_ne!(droit.target, vue.camera.target);
        let s = geste(&vue, &mut etat, mouse::Button::Right, c, Point::new(202.0, 151.0));
        assert!(s.iter().any(|s| matches!(s, Sortie::Event(View3dEvent::Picked { button: mouse::Button::Right, .. }))));

        // Touches : O, puis le gauche tourne et ne designe plus ; Echap revient.
        let s = touche(&vue, &mut etat, "o", keyboard::Modifiers::empty());
        assert!(matches!(s.as_slice(), [Sortie::Outil(NavTool::Orbit)]));
        vue.set_nav_tool(NavTool::Orbit);
        assert!(camera(&geste(&vue, &mut etat, mouse::Button::Left, c, loin)));
        assert!(!designe(&geste(&vue, &mut etat, mouse::Button::Left, c, c)));
        vue.set_nav_tool(NavTool::Zoom);
        let s = geste(&vue, &mut etat, mouse::Button::Left, c, Point::new(200.0, 100.0));
        let Some(Sortie::Camera(z)) = s.first() else { panic!("zoom : pas de camera") };
        assert!(z.distance < vue.camera.distance, "vers le haut : on se rapproche");
        let echap = keyboard::Event::KeyPressed {
            key: keyboard::Key::Named(keyboard::key::Named::Escape),
            modified_key: keyboard::Key::Named(keyboard::key::Named::Escape),
            physical_key: keyboard::key::Physical::Unidentified(keyboard::key::NativeCode::Unidentified),
            location: keyboard::Location::Standard,
            modifiers: keyboard::Modifiers::empty(),
            text: None,
        };
        let s = envoyer(&vue, &mut etat, shader::Event::Keyboard(echap), c);
        assert!(matches!(s.as_slice(), [Sortie::Outil(NavTool::Select)]));
        vue.set_nav_tool(NavTool::Select);

        // Maj + Z : tout cadrer.
        let mut eloignee = vue.camera;
        eloignee.distance *= 10.0;
        vue.set_camera(eloignee);
        let s = touche(&vue, &mut etat, "Z", keyboard::Modifiers::SHIFT);
        let Some(Sortie::Camera(cadre)) = s.first() else { panic!("Maj + Z : pas de camera") };
        assert!(cadre.distance < eloignee.distance / 2.0);
        vue.set_camera(*cadre);

        // Double clic du milieu : le point vise passe au centre.
        let coin = Point::new(300.0, 100.0);
        let vise = vue.point_sous(coin.x, coin.y, B.width, B.height);
        assert!(!camera(&geste(&vue, &mut etat, mouse::Button::Middle, coin, coin)));
        let s = geste(&vue, &mut etat, mouse::Button::Middle, coin, coin);
        let Some(Sortie::Camera(centre)) = s.first() else { panic!("double clic : pas de camera") };
        assert!((Vec3::from(centre.target) - vise).length() < 1e-4);
        let (o1, o2) = (vue.camera.oeil(), centre.oeil());
        assert!((o2 - o1).dot(vue.camera.avant()).abs() < 1e-4, "l'oeil glisse dans son plan");

    }
}
