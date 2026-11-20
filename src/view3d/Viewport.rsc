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
use super::{Camera, Cursor, DragPhase, Gpu, Hit, MeshId, NavTool, Navigation, View3d, View3dEvent};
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
    /// Un fond choisi a l'icone du coin (`set_background_picker`).
    Fond(super::BackgroundPreset),
}

#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq)]
enum Geste {
    Orbite,
    Deplacement,
    Zoom,
    /// Le glisser est a l'application (`View3dEvent::Drag`).
    Application,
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
    /// Ce qui etait sous le curseur a l'appui (`Application`).
    debut: Option<Hit>,
    /// Echap pendant le glisser : le lacher ne fait plus rien.
    annule: bool,
}

#[cfg(feature = "view3d")]
#[derive(Default)]
pub(crate) struct Etat3d {
    glisse: Option<Glisse>,
    touches: keyboard::Modifiers,
    survol: Option<(MeshId, usize, Option<u64>)>,
    /// Le dernier clic du milieu, pour le double clic.
    clic_milieu: Option<(Instant, Point)>,
    /// Le dernier clic a eu lieu hors de la vue (dans l'editeur...) : les
    /// touches ne sont plus pour elle jusqu'au prochain clic dedans.
    ailleurs: bool,
    /// Le dernier `View3d::claim_keys` vu.
    reprise_cles: u64,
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

/// Hauteur des noms des axes dans le widget, en pixels logiques.
#[cfg(feature = "view3d")]
const LETTRE: f32 = 15.0;

/// Les noms des axes infinis X, Y, Z, en texte droit (police de
/// l'interface), par-dessus la vue ; sans evenement ni curseur.
#[cfg(feature = "view3d")]
pub(crate) struct Lettres {
    pub(crate) vue: View3d,
}

#[cfg(feature = "view3d")]
impl<M> iced::advanced::Widget<M, iced::Theme, iced::Renderer> for Lettres {
    fn size(&self) -> iced::Size<Length> {
        iced::Size::new(Length::Fill, Length::Fill)
    }

    fn layout(&self, _: &mut iced::advanced::widget::Tree, _: &iced::Renderer, limits: &iced::advanced::layout::Limits) -> iced::advanced::layout::Node {
        iced::advanced::layout::Node::new(limits.max())
    }

    fn draw(
        &self,
        _: &iced::advanced::widget::Tree,
        renderer: &mut iced::Renderer,
        _: &iced::Theme,
        _: &iced::advanced::renderer::Style,
        layout: iced::advanced::Layout<'_>,
        _: mouse::Cursor,
        viewport: &Rectangle,
    ) {
        use iced::advanced::Renderer as _;
        use iced::advanced::text::{self, Renderer as _};
        let b = layout.bounds();
        let places = super::places_des_lettres(&self.vue, [b.width, b.height], LETTRE, 0.0);
        let encre = if self.vue.fond_clair() { iced::Color::from_rgb8(55, 55, 65) } else { iced::Color::from_rgb8(215, 215, 220) };
        // Un calque a part : au-dessus du dessin du shader.
        renderer.with_layer(b, |renderer| {
            for (k, [x, y]) in places {
                let t = text::Text {
                    content: ["X", "Y", "Z"][k].to_string(),
                    bounds: iced::Size::new(LETTRE * 2.0, LETTRE * 2.0),
                    size: iced::Pixels(LETTRE),
                    line_height: text::LineHeight::default(),
                    font: renderer.default_font(),
                    horizontal_alignment: iced::alignment::Horizontal::Center,
                    vertical_alignment: iced::alignment::Vertical::Center,
                    shaping: text::Shaping::Basic,
                    wrapping: text::Wrapping::None,
                };
                renderer.fill_text(t, Point::new(b.x + x, b.y + y), encre, *viewport);
            }
        });
    }
}

/// Le cote de l'icone du choix du fond, sa marge au coin, le cote d'une pastille.
#[cfg(feature = "view3d")]
const ICONE: f32 = 26.0;
#[cfg(feature = "view3d")]
const MARGE_ICONE: f32 = 8.0;
#[cfg(feature = "view3d")]
const PASTILLE: f32 = 20.0;

/// Ce qui est sous le curseur dans le choix du fond.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq)]
enum CibleFond {
    Icone,
    Pastille(super::BackgroundPreset),
    /// Le cadre des pastilles, entre elles.
    Cadre,
}

/// L'icone (en haut a droite de `b`), le cadre des pastilles dessous, et chaque pastille.
#[cfg(feature = "view3d")]
fn places_du_choix(b: Rectangle) -> (Rectangle, Rectangle, Vec<(super::BackgroundPreset, Rectangle)>) {
    let icone = Rectangle { x: b.x + b.width - MARGE_ICONE - ICONE, y: b.y + MARGE_ICONE, width: ICONE, height: ICONE };
    let n = super::BackgroundPreset::ALL.len() as f32;
    let pas = PASTILLE + 6.0;
    let cadre = Rectangle { x: icone.x, y: icone.y + ICONE + 4.0, width: ICONE, height: n * pas };
    let pastilles = super::BackgroundPreset::ALL
        .into_iter()
        .enumerate()
        .map(|(i, p)| (p, Rectangle { x: cadre.x + (ICONE - PASTILLE) * 0.5, y: cadre.y + 3.0 + i as f32 * pas, width: PASTILLE, height: PASTILLE }))
        .collect();
    (icone, cadre, pastilles)
}

#[cfg(feature = "view3d")]
fn cible_fond(b: Rectangle, ouvert: bool, p: Point) -> Option<CibleFond> {
    let (icone, cadre, pastilles) = places_du_choix(b);
    if icone.contains(p) {
        return Some(CibleFond::Icone);
    }
    if !ouvert {
        return None;
    }
    if let Some((preset, _)) = pastilles.iter().find(|(_, r)| r.contains(p)) {
        return Some(CibleFond::Pastille(*preset));
    }
    cadre.contains(p).then_some(CibleFond::Cadre)
}

/// Ouvert ou ferme.
#[cfg(feature = "view3d")]
#[derive(Debug, Default)]
pub(crate) struct EtatFond {
    pub(crate) ouvert: bool,
}

/// Le choix du fond (`View3d::set_background_picker`) : une icone en haut a
/// droite de la vue ; un clic ouvre une colonne de pastilles dessous ; en
/// choisir une envoie `Sortie::Fond`. Un clic ailleurs, ou Echap, referme
/// sans rien changer (ce clic-la n'atteint pas la vue). Ailleurs, la vue
/// recoit tout.
#[cfg(feature = "view3d")]
pub(crate) struct ChoixFond {
    pub(crate) fond: [f32; 4],
}

#[cfg(feature = "view3d")]
impl iced::advanced::Widget<Sortie, iced::Theme, iced::Renderer> for ChoixFond {
    fn tag(&self) -> iced::advanced::widget::tree::Tag {
        iced::advanced::widget::tree::Tag::of::<EtatFond>()
    }

    fn state(&self) -> iced::advanced::widget::tree::State {
        iced::advanced::widget::tree::State::new(EtatFond::default())
    }

    fn size(&self) -> iced::Size<Length> {
        iced::Size::new(Length::Fill, Length::Fill)
    }

    fn layout(&self, _: &mut iced::advanced::widget::Tree, _: &iced::Renderer, limits: &iced::advanced::layout::Limits) -> iced::advanced::layout::Node {
        iced::advanced::layout::Node::new(limits.max())
    }

    fn on_event(
        &mut self,
        tree: &mut iced::advanced::widget::Tree,
        event: iced::Event,
        layout: iced::advanced::Layout<'_>,
        cursor: mouse::Cursor,
        _: &iced::Renderer,
        _: &mut dyn iced::advanced::Clipboard,
        shell: &mut Shell<'_, Sortie>,
        _: &Rectangle,
    ) -> event::Status {
        let etat = tree.state.downcast_mut::<EtatFond>();
        let b = layout.bounds();
        match event {
            iced::Event::Mouse(mouse::Event::ButtonPressed(bouton)) => {
                let cible = cursor.position().and_then(|p| cible_fond(b, etat.ouvert, p));
                match cible {
                    Some(CibleFond::Icone) if bouton == mouse::Button::Left => etat.ouvert = !etat.ouvert,
                    Some(CibleFond::Pastille(p)) if bouton == mouse::Button::Left => {
                        etat.ouvert = false;
                        shell.publish(Sortie::Fond(p));
                    }
                    Some(_) => {}
                    // Ferme : le clic est a la vue. Ouvert : il referme, seulement.
                    None if !etat.ouvert => return event::Status::Ignored,
                    None => etat.ouvert = false,
                }
                shell.invalidate_layout();
                event::Status::Captured
            }
            // Le lacher qui suit un clic sur l'icone ne va pas a la vue non plus.
            iced::Event::Mouse(mouse::Event::ButtonReleased(_)) if cursor.position().is_some_and(|p| cible_fond(b, etat.ouvert, p).is_some()) => event::Status::Captured,
            iced::Event::Keyboard(keyboard::Event::KeyPressed { key: keyboard::Key::Named(keyboard::key::Named::Escape), .. }) if etat.ouvert => {
                etat.ouvert = false;
                event::Status::Captured
            }
            _ => event::Status::Ignored,
        }
    }

    fn mouse_interaction(&self, tree: &iced::advanced::widget::Tree, layout: iced::advanced::Layout<'_>, cursor: mouse::Cursor, _: &Rectangle, _: &iced::Renderer) -> mouse::Interaction {
        let ouvert = tree.state.downcast_ref::<EtatFond>().ouvert;
        match cursor.position().and_then(|p| cible_fond(layout.bounds(), ouvert, p)) {
            Some(CibleFond::Icone | CibleFond::Pastille(_)) => mouse::Interaction::Pointer,
            // Sur le cadre : rien pour la vue dessous (pas de survol a travers).
            Some(CibleFond::Cadre) => mouse::Interaction::Idle,
            None => mouse::Interaction::None,
        }
    }

    fn draw(
        &self,
        tree: &iced::advanced::widget::Tree,
        renderer: &mut iced::Renderer,
        _: &iced::Theme,
        _: &iced::advanced::renderer::Style,
        layout: iced::advanced::Layout<'_>,
        cursor: mouse::Cursor,
        _: &Rectangle,
    ) {
        use iced::advanced::Renderer as _;
        use iced::advanced::renderer::Quad;
        use iced::{Background, Border, Color};
        let ouvert = tree.state.downcast_ref::<EtatFond>().ouvert;
        let b = layout.bounds();
        let (icone, cadre, pastilles) = places_du_choix(b);
        let survol = cursor.position().and_then(|p| cible_fond(b, ouvert, p));
        let quad = |r: Rectangle, fond: Color, bord: Color, largeur: f32, rayon: f32| {
            (Quad { bounds: r, border: Border { color: bord, width: largeur, radius: rayon.into() }, ..Default::default() }, Background::Color(fond))
        };
        // Sombre et translucide, bord clair : lisible sur tous les fonds.
        let plaque = Color::from_rgba8(30, 30, 34, 0.82);
        let plaque_survol = Color::from_rgba8(60, 60, 66, 0.9);
        let bord = Color::from_rgba8(170, 170, 178, 0.7);
        let accent = Color::from_rgb8(90, 160, 255);
        let mut quads = vec![];
        let sur_icone = survol == Some(CibleFond::Icone) || ouvert;
        quads.push(quad(icone, if sur_icone { plaque_survol } else { plaque }, bord, 1.0, 6.0));
        // L'icone : trois pastilles (sombre, grise, claire) en triangle.
        let d = 10.0;
        for (dx, dy, g) in [(4.0, 4.0, 20u8), (12.0, 4.0, 128), (8.0, 12.0, 245)] {
            let r = Rectangle { x: icone.x + dx, y: icone.y + dy, width: d, height: d };
            quads.push(quad(r, Color::from_rgb8(g, g, g), Color::from_rgb8(150, 150, 156), 1.0, d * 0.5));
        }
        if ouvert {
            quads.push(quad(cadre, plaque, bord, 1.0, 6.0));
            let actuel = self.fond;
            for (p, r) in pastilles {
                let [cr, cg, cb, _] = p.color();
                let choisi = p.color() == actuel;
                let (couleur_bord, largeur) = if choisi {
                    (accent, 2.0)
                } else if survol == Some(CibleFond::Pastille(p)) {
                    (Color::WHITE, 2.0)
                } else {
                    (Color::from_rgb8(150, 150, 156), 1.0)
                };
                quads.push(quad(r, Color::from_rgb(cr, cg, cb), couleur_bord, largeur, PASTILLE * 0.5));
            }
        }
        // Un calque a part : au-dessus du dessin du shader.
        renderer.with_layer(b, |renderer| {
            for (q, f) in quads {
                renderer.fill_quad(q, f);
            }
        });
    }
}

#[cfg(feature = "view3d")]
pub(crate) class Programme {
    vue: View3d,

    /// Le widget, sur toute la place, sur le fond de la vue.
    pub(crate) fn element<'a>(vue: &View3d) -> Element<'a, Sortie> {
        let [r, g, b, a] = vue.fond;
        let dessin: Element<'a, Sortie> = iced::widget::shader(Programme { vue: vue.clone() }).width(Length::Fill).height(Length::Fill).into();
        // Par-dessus le dessin : les noms des axes infinis (du texte), puis l'icone du fond.
        let mut calques = vec![dessin];
        if vue.axes && vue.style_axes == super::AxesStyle::SketchUp && vue.lettres_axes {
            calques.push(Element::new(Lettres { vue: vue.clone() }));
        }
        if vue.selecteur_fond {
            calques.push(Element::new(ChoixFond { fond: vue.fond }));
        }
        let dessin = if calques.len() > 1 { iced::widget::Stack::with_children(calques).into() } else { calques.remove(0) };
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
            Geste::Clic | Geste::Application => g.camera,
        }
    }

    /// Un evenement de glisser de l'application, le curseur en `position`
    /// (dans la fenetre).
    fn glisser(&self, phase: DragPhase, g: &Glisse, position: Point, bounds: Rectangle, touches: keyboard::Modifiers) -> Sortie {
        let (x, y) = (position.x - bounds.x, position.y - bounds.y);
        let ray = self.vue.ray(x, y, bounds.width, bounds.height);
        Sortie::Event(View3dEvent::Drag { phase, start_hit: g.debut, ray, x, y, modifiers: touches })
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
                    NavTool::Select => Geste::Application,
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
        // Sans les touches de navigation, seul Maj + Z (tout cadrer) reste.
        let maj_z = matches!(key.as_ref(), keyboard::Key::Character(c) if c.eq_ignore_ascii_case("z")) && touches.shift();
        if !self.vue.cles_navigation && !maj_z {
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

    /// Une touche pour l'application (`set_key_events`) : curseur sur la vue,
    /// pas de clic ailleurs depuis, sans Ctrl, Alt ni Logo (ceux-la restent
    /// aux raccourcis de la fenetre).
    fn touche_application(&self, ici: bool, key: keyboard::Key, modifiers: keyboard::Modifiers, pressed: bool) -> Option<Sortie> {
        if !self.vue.cles_application || !ici || modifiers.control() || modifiers.alt() || modifiers.logo() {
            return None;
        }
        Some(Sortie::Event(View3dEvent::Key { key, modifiers, pressed }))
    }

    impl shader::Program<Sortie> {
        type State = Etat3d;
        type Primitive = Primitif;

        fn update(&self, etat: &mut Etat3d, event: shader::Event, bounds: Rectangle, cursor: mouse::Cursor, shell: &mut Shell<'_, Sortie>) -> (event::Status, Option<Sortie>) {
            let sketchup = self.vue.navigation == Navigation::SketchUp;
            if etat.reprise_cles != self.vue.reprise_cles {
                etat.reprise_cles = self.vue.reprise_cles;
                etat.ailleurs = false;
            }
            match event {
                shader::Event::Keyboard(keyboard::Event::ModifiersChanged(m)) => {
                    etat.touches = m;
                    // Pour l'application, curseur sur la vue (meme apres un
                    // clic ailleurs : ce n'est pas de la frappe). Non capture :
                    // la fenetre les voit aussi.
                    if self.vue.cles_application && cursor.is_over(bounds) {
                        return (event::Status::Ignored, Some(Sortie::Event(View3dEvent::ModifiersChanged(m))));
                    }
                }
                shader::Event::Keyboard(keyboard::Event::KeyPressed { key, modifiers, .. }) => {
                    // Echap pendant un glisser de l'application : abandon.
                    if let Some(g) = &mut etat.glisse
                        && g.geste == Geste::Application
                        && g.bouge
                        && !g.annule
                        && key == keyboard::Key::Named(keyboard::key::Named::Escape)
                    {
                        g.annule = true;
                        let g = *g;
                        let position = cursor.position().unwrap_or(g.depart);
                        return (event::Status::Captured, Some(self.glisser(DragPhase::Cancel, &g, position, bounds, etat.touches)));
                    }
                    let ici = cursor.is_over(bounds) && !etat.ailleurs;
                    if sketchup
                        && etat.glisse.is_none()
                        && ici
                        && let Some(s) = self.touche(&key, modifiers, bounds)
                    {
                        if let Sortie::Camera(c) = s {
                            shell.publish(Sortie::Camera(c));
                            return (event::Status::Captured, Some(Sortie::Event(View3dEvent::CameraChanged(c))));
                        }
                        return (event::Status::Captured, Some(s));
                    }
                    if let Some(s) = self.touche_application(ici, key, modifiers, true) {
                        return (event::Status::Captured, Some(s));
                    }
                }
                shader::Event::Keyboard(keyboard::Event::KeyReleased { key, modifiers, .. }) => {
                    let ici = cursor.is_over(bounds) && !etat.ailleurs;
                    if let Some(s) = self.touche_application(ici, key, modifiers, false) {
                        return (event::Status::Captured, Some(s));
                    }
                }
                shader::Event::Mouse(mouse::Event::ButtonPressed(_)) if !cursor.is_over(bounds) => {
                    // Un clic ailleurs (l'editeur...) : les touches ne sont plus pour la vue.
                    etat.ailleurs = true;
                }
                shader::Event::Mouse(mouse::Event::ButtonPressed(bouton)) => {
                    etat.ailleurs = false;
                    if etat.glisse.is_none()
                        && let (Some(local), Some(depart)) = (cursor.position_in(bounds), cursor.position())
                    {
                        let geste = self.geste(bouton, etat.touches);
                        let pivot = self.vue.point_sous(local.x, local.y, bounds.width, bounds.height);
                        let debut = if geste == Geste::Application { self.vue.pick(local.x, local.y, bounds.width, bounds.height) } else { None };
                        etat.glisse = Some(Glisse { bouton, geste, depart, camera: self.vue.camera, pivot, bouge: false, debut, annule: false });
                        return (event::Status::Captured, None);
                    }
                }
                shader::Event::Mouse(mouse::Event::CursorMoved { position }) => {
                    if let Some(g) = &mut etat.glisse {
                        let demarre = !g.bouge && position.distance(g.depart) > SEUIL_CLIC;
                        if demarre {
                            g.bouge = true;
                        }
                        let g = *g;
                        if g.geste == Geste::Application {
                            if !g.bouge || g.annule {
                                return (event::Status::Captured, None);
                            }
                            let phase = if demarre { DragPhase::Start } else { DragPhase::Move };
                            return (event::Status::Captured, Some(self.glisser(phase, &g, position, bounds, etat.touches)));
                        }
                        if g.bouge && g.geste != Geste::Clic {
                            return (event::Status::Captured, Some(Sortie::Camera(self.camera_du_geste(&g, position, bounds))));
                        }
                        return (event::Status::Captured, None);
                    }
                    let Some(local) = cursor.position_in(bounds) else {
                        // Sorti de la vue : plus rien dessous.
                        if self.vue.survol && etat.survol.is_some() {
                            etat.survol = None;
                            return (event::Status::Ignored, Some(Sortie::Event(View3dEvent::Hovered(None))));
                        }
                        return (event::Status::Ignored, None);
                    };
                    if self.vue.survol || self.vue.pointeur {
                        let hit = self.vue.pick(local.x, local.y, bounds.width, bounds.height);
                        let mut sortie = None;
                        let cle = hit.as_ref().map(|h| (h.mesh, h.triangle, h.marker));
                        if self.vue.survol && cle != etat.survol {
                            etat.survol = cle;
                            sortie = Some(Sortie::Event(View3dEvent::Hovered(hit)));
                        }
                        if self.vue.pointeur {
                            if let Some(s) = sortie.take() {
                                shell.publish(s);
                            }
                            let ray = self.vue.ray(local.x, local.y, bounds.width, bounds.height);
                            sortie = Some(Sortie::Event(View3dEvent::Pointer { ray, x: local.x, y: local.y, hit }));
                        }
                        return (event::Status::Ignored, sortie);
                    }
                }
                shader::Event::Mouse(mouse::Event::ButtonReleased(bouton)) => {
                    if let Some(g) = etat.glisse.filter(|g| g.bouton == bouton) {
                        etat.glisse = None;
                        if g.geste == Geste::Application && g.bouge {
                            if g.annule {
                                return (event::Status::Captured, None);
                            }
                            let position = cursor.position().unwrap_or(g.depart);
                            return (event::Status::Captured, Some(self.glisser(DragPhase::End, &g, position, bounds, etat.touches)));
                        }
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
                            if sketchup && bouton == mouse::Button::Left && !matches!(g.geste, Geste::Clic | Geste::Application) {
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
                        if self.vue.molette && etat.touches.control() {
                            let ray = self.vue.ray(local.x, local.y, bounds.width, bounds.height);
                            return (event::Status::Captured, Some(Sortie::Event(View3dEvent::Wheel { delta: crans, modifiers: etat.touches, ray, x: local.x, y: local.y })));
                        }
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
            let application = match self.vue.curseur {
                Cursor::Default => mouse::Interaction::default(),
                Cursor::Move => mouse::Interaction::Move,
                Cursor::Rotate => mouse::Interaction::Grab,
                Cursor::Scale => mouse::Interaction::ResizingDiagonallyDown,
                Cursor::Crosshair => mouse::Interaction::Crosshair,
            };
            match etat.glisse {
                Some(g) if g.bouge && !matches!(g.geste, Geste::Clic | Geste::Application) => mouse::Interaction::Grabbing,
                // Le glisser de l'outil de l'application garde son curseur.
                Some(g) if g.geste == Geste::Application => application,
                Some(_) => mouse::Interaction::default(),
                None if !cursor.is_over(bounds) => mouse::Interaction::default(),
                // L'outil de navigation se voit au curseur, sinon celui de l'application.
                None if self.vue.navigation == Navigation::SketchUp => match self.vue.outil {
                    NavTool::Select => application,
                    NavTool::Orbit | NavTool::Pan => mouse::Interaction::Grab,
                    NavTool::Zoom => mouse::Interaction::ResizingVertically,
                },
                None => application,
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
            gpu.preparer(device, queue, &self.vue, self.vue.id, [bounds.x * s, bounds.y * s, bounds.width * s, bounds.height * s], s);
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


    fn touche_nommee(n: keyboard::key::Named) -> keyboard::Event {
        let key = keyboard::Key::Named(n);
        keyboard::Event::KeyPressed { key: key.clone(), modified_key: key, physical_key: keyboard::key::Physical::Unidentified(keyboard::key::NativeCode::Unidentified), location: keyboard::Location::Standard, modifiers: keyboard::Modifiers::empty(), text: None }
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
        assert!(!camera(&s) && !designe(&s), "un glisser gauche ne bouge pas la camera");
        let phases: Vec<DragPhase> = s
            .iter()
            .filter_map(|s| match s {
                Sortie::Event(View3dEvent::Drag { phase, .. }) => Some(*phase),
                _ => None,
            })
            .collect();
        assert_eq!(phases, [DragPhase::Start, DragPhase::End]);
        let Some(Sortie::Event(View3dEvent::Drag { start_hit, ray, x, .. })) = s.first() else { panic!() };
        assert!(start_hit.is_some(), "le carre etait sous le curseur a l'appui");
        assert_eq!(*x, loin.x - B.x);
        let attendu = vue.ray(loin.x, loin.y, B.width, B.height);
        assert_eq!(*ray, attendu, "le rayon sous le curseur maintenant");
        assert!(designe(&geste(&vue, &mut etat, mouse::Button::Left, c, c)));
        // Echap pendant le glisser : Cancel, puis rien au lacher.
        let mut s = envoyer(&vue, &mut etat, shader::Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left)), c);
        s.extend(envoyer(&vue, &mut etat, shader::Event::Mouse(mouse::Event::CursorMoved { position: loin }), loin));
        s.extend(envoyer(&vue, &mut etat, shader::Event::Mouse(mouse::Event::CursorMoved { position: c }), c));
        s.extend(envoyer(&vue, &mut etat, shader::Event::Keyboard(touche_nommee(keyboard::key::Named::Escape)), c));
        s.extend(envoyer(&vue, &mut etat, shader::Event::Mouse(mouse::Event::ButtonReleased(mouse::Button::Left)), c));
        let phases: Vec<DragPhase> = s
            .iter()
            .filter_map(|s| match s {
                Sortie::Event(View3dEvent::Drag { phase, .. }) => Some(*phase),
                _ => None,
            })
            .collect();
        assert_eq!(phases, [DragPhase::Start, DragPhase::Move, DragPhase::Cancel]);
        // Le survol avec `set_pointer_events` : un rayon a chaque mouvement.
        vue.set_pointer_events(true);
        let s = envoyer(&vue, &mut etat, shader::Event::Mouse(mouse::Event::CursorMoved { position: loin }), loin);
        assert!(s.iter().any(|s| matches!(s, Sortie::Event(View3dEvent::Pointer { hit: Some(_), .. }))));
        vue.set_pointer_events(false);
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

    #[test]
    fn touches_pour_l_application() {
        use keyboard::key::Named;
        let mut vue = scene(Navigation::SketchUp);
        let mut etat = Etat3d::default();
        let c = Point::new(200.0, 150.0);
        let fleche = |vue: &View3d, etat: &mut Etat3d, mods: keyboard::Modifiers, ou: Point| {
            let key = keyboard::Key::Named(Named::ArrowRight);
            let ev = keyboard::Event::KeyPressed { key: key.clone(), modified_key: key, physical_key: keyboard::key::Physical::Unidentified(keyboard::key::NativeCode::Unidentified), location: keyboard::Location::Standard, modifiers: mods, text: None };
            envoyer(vue, etat, shader::Event::Keyboard(ev), ou)
        };
        let cle = |s: &[Sortie]| {
            s.iter().find_map(|s| match s {
                Sortie::Event(View3dEvent::Key { key, pressed, .. }) => Some((key.clone(), *pressed)),
                _ => None,
            })
        };
        assert!(fleche(&vue, &mut etat, keyboard::Modifiers::empty(), c).is_empty(), "non par defaut");
        vue.set_key_events(true);
        assert_eq!(cle(&fleche(&vue, &mut etat, keyboard::Modifiers::empty(), c)), Some((keyboard::Key::Named(Named::ArrowRight), true)));
        assert!(fleche(&vue, &mut etat, keyboard::Modifiers::CTRL, c).is_empty(), "Ctrl : aux raccourcis");
        assert!(fleche(&vue, &mut etat, keyboard::Modifiers::empty(), Point::new(500.0, 500.0)).is_empty(), "curseur hors de la vue");
        let key = keyboard::Key::Named(Named::ArrowRight);
        let lache = keyboard::Event::KeyReleased { key: key.clone(), location: keyboard::Location::Standard, modifiers: keyboard::Modifiers::empty() };
        assert_eq!(cle(&envoyer(&vue, &mut etat, shader::Event::Keyboard(lache), c)), Some((key, false)));
        // Un clic ailleurs (l'editeur) rend les touches ; un clic dans la vue les reprend.
        envoyer(&vue, &mut etat, shader::Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left)), Point::new(500.0, 500.0));
        assert!(fleche(&vue, &mut etat, keyboard::Modifiers::empty(), c).is_empty());
        // La barre d'outils choisit un outil et rend les touches : sans clic dans la vue.
        vue.claim_keys();
        assert!(cle(&fleche(&vue, &mut etat, keyboard::Modifiers::empty(), c)).is_some(), "claim_keys");
        envoyer(&vue, &mut etat, shader::Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left)), Point::new(500.0, 500.0));
        assert!(fleche(&vue, &mut etat, keyboard::Modifiers::empty(), c).is_empty(), "jusqu'au prochain clic ailleurs");
        geste(&vue, &mut etat, mouse::Button::Left, c, c);
        assert!(cle(&fleche(&vue, &mut etat, keyboard::Modifiers::empty(), c)).is_some());
        // Pendant un glisser aussi (blocage d'axe).
        envoyer(&vue, &mut etat, shader::Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left)), c);
        envoyer(&vue, &mut etat, shader::Event::Mouse(mouse::Event::CursorMoved { position: Point::new(230.0, 150.0) }), Point::new(230.0, 150.0));
        assert!(cle(&fleche(&vue, &mut etat, keyboard::Modifiers::empty(), c)).is_some());
        envoyer(&vue, &mut etat, shader::Event::Mouse(mouse::Event::ButtonReleased(mouse::Button::Left)), c);
        // O : un outil de navigation ; sans les touches de navigation, une touche pour l'application.
        assert!(matches!(touche(&vue, &mut etat, "o", keyboard::Modifiers::empty()).as_slice(), [Sortie::Outil(NavTool::Orbit)]));
        vue.set_nav_keys(false);
        assert!(cle(&touche(&vue, &mut etat, "o", keyboard::Modifiers::empty())).is_some());
        assert!(camera(&touche(&vue, &mut etat, "Z", keyboard::Modifiers::SHIFT)), "Maj + Z reste");
    }

    #[test]
    fn ctrl_molette_pour_l_application() {
        let mut vue = scene(Navigation::Default);
        let mut etat = Etat3d::default();
        let c = Point::new(200.0, 150.0);
        let molette = |vue: &View3d, etat: &mut Etat3d, delta: mouse::ScrollDelta| envoyer(vue, etat, shader::Event::Mouse(mouse::Event::WheelScrolled { delta }), c);
        let cran = mouse::ScrollDelta::Lines { x: 0.0, y: 1.0 };
        let ctrl = |etat: &mut Etat3d, m: keyboard::Modifiers| etat.touches = m;
        // Par defaut, Ctrl + molette zoome comme la molette seule.
        ctrl(&mut etat, keyboard::Modifiers::CTRL);
        assert!(camera(&molette(&vue, &mut etat, cran)));
        vue.set_wheel_events(true);
        let s = molette(&vue, &mut etat, mouse::ScrollDelta::Pixels { x: 0.0, y: -20.0 });
        assert!(!camera(&s), "Ctrl + molette : plus de zoom");
        let Some(Sortie::Event(View3dEvent::Wheel { delta, modifiers, ray, x, y })) = s.first() else { panic!("{s:?}") };
        assert_eq!((*delta, *x, *y), (-0.5, c.x, c.y));
        assert!(modifiers.control());
        assert_eq!(*ray, vue.ray(c.x, c.y, B.width, B.height));
        // Sans Ctrl, ou avec Maj seule : le zoom.
        ctrl(&mut etat, keyboard::Modifiers::empty());
        assert!(camera(&molette(&vue, &mut etat, cran)));
        ctrl(&mut etat, keyboard::Modifiers::SHIFT);
        assert!(camera(&molette(&vue, &mut etat, cran)));
    }

    #[test]
    fn touches_de_modification_pour_l_application() {
        let mut vue = scene(Navigation::SketchUp);
        let mut etat = Etat3d::default();
        let (c, dehors) = (Point::new(200.0, 150.0), Point::new(900.0, 900.0));
        let mods = |vue: &View3d, etat: &mut Etat3d, m: keyboard::Modifiers, ou: Point| envoyer(vue, etat, shader::Event::Keyboard(keyboard::Event::ModifiersChanged(m)), ou);
        assert!(mods(&vue, &mut etat, keyboard::Modifiers::ALT, c).is_empty(), "non par defaut");
        assert!(etat.touches.alt());
        vue.set_key_events(true);
        let s = mods(&vue, &mut etat, keyboard::Modifiers::ALT | keyboard::Modifiers::SHIFT, c);
        assert!(matches!(s.as_slice(), [Sortie::Event(View3dEvent::ModifiersChanged(m))] if m.alt() && m.shift()), "{s:?}");
        let s = mods(&vue, &mut etat, keyboard::Modifiers::empty(), c);
        assert!(matches!(s.as_slice(), [Sortie::Event(View3dEvent::ModifiersChanged(m))] if m.is_empty()), "{s:?}");
        assert!(mods(&vue, &mut etat, keyboard::Modifiers::ALT, dehors).is_empty(), "hors de la vue");
    }

    #[test]
    fn le_curseur_de_l_outil_de_l_application() {
        let mut vue = scene(Navigation::SketchUp);
        let mut etat = Etat3d::default();
        let (c, loin) = (Point::new(200.0, 150.0), Point::new(260.0, 150.0));
        let curseur = |vue: &View3d, etat: &Etat3d, p: Point| Programme { vue: vue.clone() }.mouse_interaction(etat, B, mouse::Cursor::Available(p));
        vue.set_cursor(Cursor::Move);
        assert_eq!(curseur(&vue, &etat, c), mouse::Interaction::Move);
        assert_eq!(curseur(&vue, &etat, Point::new(500.0, 500.0)), mouse::Interaction::default(), "hors de la vue");
        // Pendant le glisser de l'outil, le meme ; pendant une orbite, la main fermee.
        envoyer(&vue, &mut etat, shader::Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left)), c);
        envoyer(&vue, &mut etat, shader::Event::Mouse(mouse::Event::CursorMoved { position: loin }), loin);
        assert_eq!(curseur(&vue, &etat, loin), mouse::Interaction::Move);
        envoyer(&vue, &mut etat, shader::Event::Mouse(mouse::Event::ButtonReleased(mouse::Button::Left)), loin);
        envoyer(&vue, &mut etat, shader::Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Middle)), c);
        envoyer(&vue, &mut etat, shader::Event::Mouse(mouse::Event::CursorMoved { position: loin }), loin);
        assert_eq!(curseur(&vue, &etat, loin), mouse::Interaction::Grabbing);
        envoyer(&vue, &mut etat, shader::Event::Mouse(mouse::Event::ButtonReleased(mouse::Button::Middle)), loin);
        vue.set_cursor(Cursor::Scale);
        assert_eq!(curseur(&vue, &etat, c), mouse::Interaction::ResizingDiagonallyDown);
    }

    #[test]
    fn places_du_choix_du_fond() {
        use crate::view3d::BackgroundPreset;
        let (icone, cadre, pastilles) = places_du_choix(B);
        assert_eq!((icone.x + icone.width, icone.y), (B.width - MARGE_ICONE, MARGE_ICONE), "en haut a droite");
        assert_eq!(pastilles.len(), 6);
        assert!(pastilles.iter().all(|(_, r)| r.x >= cadre.x && r.x + r.width <= cadre.x + cadre.width && r.y >= cadre.y && r.y + r.height <= cadre.y + cadre.height));
        let centre = |r: Rectangle| Point::new(r.x + r.width * 0.5, r.y + r.height * 0.5);
        assert_eq!(cible_fond(B, false, centre(icone)), Some(CibleFond::Icone));
        assert_eq!(cible_fond(B, false, centre(pastilles[4].1)), None, "ferme : pas de pastilles");
        assert_eq!(cible_fond(B, true, centre(pastilles[4].1)), Some(CibleFond::Pastille(BackgroundPreset::White)));
        assert_eq!(cible_fond(B, true, Point::new(200.0, 150.0)), None);
        // Les fonds proposes, et le fond par defaut parmi eux.
        let mut v = View3d::new();
        assert_eq!(v.background_preset(), Some(BackgroundPreset::Black));
        v.set_background_preset(BackgroundPreset::Navy);
        assert_eq!(v.background(), BackgroundPreset::Navy.color());
        v.set_background([0.5, 0.2, 0.1, 1.0]);
        assert_eq!(v.background_preset(), None);
        assert!(!v.selecteur_fond, "pas d'icone par defaut");
        // Clair ou sombre, pour la grille et les lettres.
        let clairs: Vec<bool> = BackgroundPreset::ALL
            .into_iter()
            .map(|p| {
                v.set_background_preset(p);
                v.fond_clair()
            })
            .collect();
        assert_eq!(clairs, [false, false, false, true, true, false]);
        // La grille se detache de chaque fond (sa couleur melangee au fond).
        v.show_grid(Some(10.0));
        for p in BackgroundPreset::ALL {
            v.set_background_preset(p);
            let c = v.tous_les_traits()[0].color;
            let f = p.color();
            let vu = super::super::luminance([0, 1, 2, 3].map(|k| c[k] * c[3] + f[k] * (1.0 - c[3])));
            let ecart = (vu - super::super::luminance(f)).abs();
            assert!(ecart > 0.12, "{p:?} : grille a {ecart} du fond");
        }
    }

    /// Par la vue entiere (le dessin, l'icone par-dessus) : un clic sur
    /// l'icone ou une pastille n'atteint pas la vue ; une pastille envoie le
    /// fond ; ouvert, un clic ailleurs ou Echap referme seulement.
    #[cfg(feature = "testing")]
    #[test]
    fn choix_du_fond_par_l_icone() {
        use crate::view3d::BackgroundPreset;
        use iced::advanced::widget::Tree;
        let mut vue = scene(Navigation::SketchUp);
        vue.set_background_picker(true);
        let element = Programme::element(&vue);
        let renderer = crate::testing::capture::moteur();
        let (mut arbre, racine) = crate::testing::capture::disposer(&element, &renderer, B.width as u32, B.height as u32);
        let mut element = element;
        let mut envoyer = |arbre: &mut Tree, ev: iced::Event, p: Point| {
            let mut sorties = vec![];
            let mut shell = Shell::new(&mut sorties);
            element.as_widget_mut().on_event(arbre, ev, iced::advanced::Layout::new(&racine), mouse::Cursor::Available(p), &renderer, &mut iced::advanced::clipboard::Null, &mut shell, &B);
            sorties
        };
        let clic = |envoyer: &mut dyn FnMut(&mut Tree, iced::Event, Point) -> Vec<Sortie>, arbre: &mut Tree, p: Point| {
            let mut s = envoyer(arbre, iced::Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left)), p);
            s.extend(envoyer(arbre, iced::Event::Mouse(mouse::Event::ButtonReleased(mouse::Button::Left)), p));
            s
        };
        let (icone, _, pastilles) = places_du_choix(B);
        let centre = |r: Rectangle| Point::new(r.x + r.width * 0.5, r.y + r.height * 0.5);
        let (sur_icone, blanc, milieu) = (centre(icone), centre(pastilles[4].1), Point::new(200.0, 150.0));
        // Ferme : un clic au milieu va a la vue ; l'emplacement du blanc aussi.
        assert!(designe(&clic(&mut envoyer, &mut arbre, milieu)));
        assert!(designe(&clic(&mut envoyer, &mut arbre, blanc)));
        // L'icone ouvre, sans que la vue le voie ; le blanc envoie le fond et referme.
        assert!(clic(&mut envoyer, &mut arbre, sur_icone).is_empty());
        let s = clic(&mut envoyer, &mut arbre, blanc);
        assert!(matches!(s.as_slice(), [Sortie::Fond(BackgroundPreset::White)]), "{s:?}");
        assert!(designe(&clic(&mut envoyer, &mut arbre, blanc)), "referme");
        // Ouvert, un clic ailleurs referme seulement ; le suivant va a la vue.
        clic(&mut envoyer, &mut arbre, sur_icone);
        assert!(clic(&mut envoyer, &mut arbre, milieu).is_empty());
        assert!(designe(&clic(&mut envoyer, &mut arbre, milieu)));
        // Echap referme.
        clic(&mut envoyer, &mut arbre, sur_icone);
        envoyer(&mut arbre, iced::Event::Keyboard(touche_nommee(keyboard::key::Named::Escape)), milieu);
        assert!(designe(&clic(&mut envoyer, &mut arbre, blanc)));
        // La main sur l'icone ; ailleurs, le curseur de la vue.
        let main = |arbre: &Tree, p: Point| element_curseur(&Programme::element(&vue), arbre, &racine, &renderer, p);
        assert_eq!(main(&arbre, sur_icone), mouse::Interaction::Pointer);
        assert_ne!(main(&arbre, milieu), mouse::Interaction::Pointer);
        // Sans l'icone : rien au coin.
        vue.set_background_picker(false);
        let sans = Programme::element(&vue);
        let (arbre2, racine2) = crate::testing::capture::disposer(&sans, &renderer, B.width as u32, B.height as u32);
        assert_ne!(element_curseur(&sans, &arbre2, &racine2, &renderer, sur_icone), mouse::Interaction::Pointer);
    }

    #[cfg(feature = "testing")]
    fn element_curseur(e: &Element<'_, Sortie>, arbre: &iced::advanced::widget::Tree, racine: &iced::advanced::layout::Node, renderer: &iced::Renderer, p: Point) -> mouse::Interaction {
        e.as_widget().mouse_interaction(arbre, iced::advanced::Layout::new(racine), mouse::Cursor::Available(p), &B, renderer)
    }

    /// L'icone fermee, puis ouverte : les pastilles a leur place, de leur
    /// couleur, le fond actuel cerne de bleu.
    #[cfg(feature = "testing")]
    #[test]
    fn dessin_du_choix_du_fond() {
        use crate::view3d::BackgroundPreset;
        let choix: Element<'_, Sortie> = Element::new(ChoixFond { fond: BackgroundPreset::Charcoal.color() });
        let renderer = crate::testing::capture::moteur();
        let (mut arbre, racine) = crate::testing::capture::disposer(&choix, &renderer, B.width as u32, B.height as u32);
        let (icone, _, pastilles) = places_du_choix(B);
        let centre = |r: Rectangle| Point::new(r.x + r.width * 0.5, r.y + r.height * 0.5);
        let ferme = crate::testing::capture::rendre_arbre(&choix, &arbre, &racine, crate::testing::capture::moteur(), mouse::Cursor::Unavailable);
        let px = |image: &tiny_skia::Pixmap, p: Point| image.pixel(p.x as u32, p.y as u32).map(|c| [c.red(), c.green(), c.blue()]).unwrap_or_default();
        assert_ne!(px(&ferme, Point::new(icone.x + 13.0, icone.y + 17.0)), px(&ferme, Point::new(200.0, 150.0)), "l'icone se voit");
        assert_eq!(px(&ferme, centre(pastilles[4].1)), px(&ferme, Point::new(200.0, 150.0)), "ferme : pas de pastilles");
        // Ouvert par un clic.
        let mut choix = choix;
        let mut sorties = vec![];
        let mut shell = Shell::new(&mut sorties);
        choix.as_widget_mut().on_event(&mut arbre, iced::Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left)), iced::advanced::Layout::new(&racine), mouse::Cursor::Available(centre(icone)), &renderer, &mut iced::advanced::clipboard::Null, &mut shell, &B);
        let ouvert = crate::testing::capture::rendre_arbre(&choix, &arbre, &racine, crate::testing::capture::moteur(), mouse::Cursor::Unavailable);
        if let Some(d) = std::env::var_os("RUSTUI_CAPTURE") {
            ouvert.save_png(std::path::Path::new(&d).join("choix_du_fond.png")).unwrap();
        }
        for (p, r) in &pastilles {
            let [cr, cg, cb, _] = p.color();
            let attendu = [cr, cg, cb].map(|v| (v * 255.0).round() as i32);
            let vu = px(&ouvert, centre(*r)).map(i32::from);
            assert!((0..3).all(|k| (vu[k] - attendu[k]).abs() <= 3), "{p:?} : {vu:?} au lieu de {attendu:?}");
        }
        // Le fond actuel : un anneau bleu.
        let anneau = px(&ouvert, Point::new(pastilles[1].1.x + 1.0, pastilles[1].1.y + PASTILLE * 0.5));
        assert!(anneau[2] > 200 && anneau[0] < 150, "anneau du fond actuel : {anneau:?}");
    }
}
