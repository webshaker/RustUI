//! Le widget d'une `View2d` (un `canvas` d'iced) et ses gestes : la molette
//! zoome vers le curseur, glisser a droite ou au milieu deplace la vue, le
//! bouton gauche est a l'application (`Pressed`, `Picked`, `DoubleClicked`,
//! `Drag`).
//!
//! La camera n'est pas gardee ici : chaque geste rend une camera a ecrire dans
//! le document, que `Panel::add_view2d` y range. La grille et les formes sont
//! gardees en cache tant que la camera et les formes ne changent pas ; ce qui
//! est par-dessus est redessine a chaque image.

#[cfg(feature = "view2d")]
use std::cell::Cell;
#[cfg(feature = "view2d")]
use std::time::{Duration, Instant};

#[cfg(feature = "view2d")]
use iced::widget::canvas::{self, Frame, Path, Stroke};
#[cfg(feature = "view2d")]
use iced::{Color, Element, Length, Point, Rectangle, Renderer, Size, Theme, Vector, event, keyboard, mouse};

#[cfg(feature = "view2d")]
use super::{Camera2d, Cursor, DragPhase, FillRule, Hit, MarkerShape, OverlayStyle, View2d, View2dEvent};

/// Ce que le widget envoie : une camera a ranger et/ou un evenement.
#[cfg(feature = "view2d")]
#[derive(Debug, Clone)]
pub(crate) struct Sortie2d {
    pub(crate) camera: Option<Camera2d>,
    pub(crate) event: Option<View2dEvent>,
}

#[cfg(feature = "view2d")]
#[derive(Debug, Clone, Copy)]
struct Glisse2d {
    bouton: mouse::Button,
    /// Deplacement de la vue (droit, milieu) ; sinon, a l'application.
    vue: bool,
    /// Position du curseur a l'appui (dans la fenetre).
    depart: Point,
    camera: Camera2d,
    bouge: bool,
    debut: Option<Hit>,
    debut_monde: [f64; 2],
    /// Echap pendant le glisser : le lacher ne fait plus rien.
    annule: bool,
}

/// Ce qui identifie un dessin en cache.
#[cfg(feature = "view2d")]
#[derive(Debug, Clone, Copy, PartialEq)]
struct Cle {
    camera: Camera2d,
    taille: (f32, f32),
    version: u64,
    grille: bool,
    axes: bool,
    fond: [f32; 4],
}

#[cfg(feature = "view2d")]
pub(crate) struct Etat2d {
    glisse: Option<Glisse2d>,
    touches: keyboard::Modifiers,
    survol: Option<Hit>,
    /// Le dernier clic gauche, pour le double clic.
    dernier_clic: Option<(Instant, Point)>,
    /// Le dernier clic a eu lieu hors de la vue : les touches ne sont plus
    /// pour elle jusqu'au prochain clic dedans (ou `claim_keys`).
    ailleurs: bool,
    /// Les touches dont l'appui a ete laisse a la fenetre (un raccourci) :
    /// leur relache aussi.
    laissees: Vec<keyboard::Key>,
    reprise_cles: u64,
    fond: canvas::Cache,
    contenu: canvas::Cache,
    cle_fond: Cell<Option<Cle>>,
    cle_contenu: Cell<Option<Cle>>,
}

#[cfg(feature = "view2d")]
impl Default for Etat2d {
    fn default() -> Self {
        Etat2d {
            glisse: None,
            touches: keyboard::Modifiers::default(),
            survol: None,
            dernier_clic: None,
            ailleurs: false,
            reprise_cles: 0,
            laissees: Vec::new(),
            fond: canvas::Cache::new(),
            contenu: canvas::Cache::new(),
            cle_fond: Cell::new(None),
            cle_contenu: Cell::new(None),
        }
    }
}

/// Au-dela de ce deplacement (pixels), l'appui est un glisser, plus un clic.
#[cfg(feature = "view2d")]
const SEUIL_CLIC: f32 = 3.0;
#[cfg(feature = "view2d")]
const DOUBLE_CLIC: Duration = Duration::from_millis(400);
#[cfg(feature = "view2d")]
const SEUIL_DOUBLE: f32 = 6.0;
/// Facteur d'echelle par cran de molette.
#[cfg(feature = "view2d")]
const ZOOM_PAR_CRAN: f64 = 1.2;
/// Ecart minimal entre deux lignes de la grille, en pixels.
#[cfg(feature = "view2d")]
const ECART_GRILLE: f64 = 8.0;
#[cfg(feature = "view2d")]
const TIRETS: &[f32] = &[6.0, 4.0];

#[cfg(feature = "view2d")]
fn couleur(c: [f32; 4]) -> Color {
    Color::from_rgba(c[0], c[1], c[2], c[3])
}

#[cfg(feature = "view2d")]
pub(crate) class Programme2d {
    pub(crate) vue: View2d,

    /// Le widget, sur toute la place, rogne a sa place (un canvas deborde sinon).
    pub(crate) fn element<'a>(vue: &View2d) -> Element<'a, Sortie2d> {
        crate::layer(canvas::Canvas::new(Programme2d { vue: vue.clone() }).width(Length::Fill).height(Length::Fill))
    }

    /// La place prise par la vue dans chaque coin (ordre de `Corner`) :
    /// l'echelle graphique en bas a gauche (sa marge, sa regle, sa longueur).
    pub(crate) fn reserves(vue: &View2d) -> [Vector; 4] {
        let echelle = if vue.barre { 32.0 } else { 0.0 };
        [Vector::ZERO, Vector::ZERO, Vector::new(0.0, echelle), Vector::ZERO]
    }

    /// Ce qui sort : la camera a ranger (celle du cadrage en attente, a
    /// defaut d'une autre) et l'evenement.
    fn sortie(&self, actuelle: Camera2d, camera: Option<Camera2d>, event: Option<View2dEvent>) -> Option<Sortie2d> {
        let camera = camera.or(self.vue.cadrage.map(|_| actuelle));
        (camera.is_some() || event.is_some()).then_some(Sortie2d { camera, event })
    }

    fn glisser(&self, phase: DragPhase, g: &Glisse2d, position: Point, bounds: Rectangle, camera: Camera2d, touches: keyboard::Modifiers) -> View2dEvent {
        let (x, y) = (position.x - bounds.x, position.y - bounds.y);
        View2dEvent::Drag { phase, start_hit: g.debut, start: g.debut_monde, point: camera.to_world(x, y, bounds.width, bounds.height), x, y, modifiers: touches }
    }

    /// La reaction a un evenement, dans la forme d'iced 0.13 (voir `canvas_action`).
    fn reagir(&self, etat: &mut Etat2d, event: canvas::Event, bounds: Rectangle, cursor: mouse::Cursor) -> (event::Status, Option<Sortie2d>) {
        if etat.reprise_cles != self.vue.reprise_cles {
            etat.reprise_cles = self.vue.reprise_cles;
            etat.ailleurs = false;
        }
        let (l, h) = (bounds.width, bounds.height);
        let camera = self.vue.camera_pour(l, h);
        let capture = |s: Option<Sortie2d>| (event::Status::Captured, s);
        match event {
            canvas::Event::Keyboard(keyboard::Event::ModifiersChanged(m)) => {
                etat.touches = m;
                // Pour l'application, curseur sur la vue (meme apres un
                // clic ailleurs : ce n'est pas de la frappe). Non capture :
                // la fenetre les voit aussi.
                if self.vue.cles_application && cursor.is_over(bounds) {
                    return (event::Status::Ignored, self.sortie(camera, None, Some(View2dEvent::ModifiersChanged(m))));
                }
            }
            canvas::Event::Keyboard(keyboard::Event::KeyPressed { key, modifiers, .. }) => {
                // Echap pendant un glisser de l'application : abandon.
                if let Some(g) = &mut etat.glisse
                    && !g.vue
                    && g.bouge
                    && !g.annule
                    && key == keyboard::Key::Named(keyboard::key::Named::Escape)
                {
                    g.annule = true;
                    let g = *g;
                    let position = cursor.position().unwrap_or(g.depart);
                    return capture(self.sortie(camera, None, Some(self.glisser(DragPhase::Cancel, &g, position, bounds, camera, etat.touches))));
                }
                let ici = cursor.is_over(bounds) && !etat.ailleurs;
                if !ici || modifiers.control() || modifiers.alt() || modifiers.logo() {
                    return (event::Status::Ignored, None);
                }
                let maj_z = matches!(key.as_ref(), keyboard::Key::Character(c) if c.eq_ignore_ascii_case("z")) && modifiers.shift();
                if maj_z
                    && self.vue.cles_navigation
                    && etat.glisse.is_none()
                {
                    if let Some((a, b)) = self.vue.bounds() {
                        let c = Camera2d::fitted(a, b, l, h);
                        return capture(self.sortie(camera, Some(c), Some(View2dEvent::CameraChanged(c))));
                    }
                    return capture(None);
                }
                if self.vue.cles_application {
                    // Un raccourci de la fenetre passe avant l'application, comme
                    // un accelerateur de menu : non capture, la fenetre l'execute.
                    if crate::screens::laisser_a_la_fenetre(&mut etat.laissees, &key, modifiers, true) {
                        return (event::Status::Ignored, None);
                    }
                    return capture(self.sortie(camera, None, Some(View2dEvent::Key { key, modifiers, pressed: true })));
                }
            }
            canvas::Event::Keyboard(keyboard::Event::KeyReleased { key, modifiers, .. }) => {
                if crate::screens::laisser_a_la_fenetre(&mut etat.laissees, &key, modifiers, false) {
                    return (event::Status::Ignored, None);
                }
                let ici = cursor.is_over(bounds) && !etat.ailleurs;
                if self.vue.cles_application && ici && !modifiers.control() && !modifiers.alt() && !modifiers.logo() {
                    return capture(self.sortie(camera, None, Some(View2dEvent::Key { key, modifiers, pressed: false })));
                }
            }
            canvas::Event::Mouse(mouse::Event::ButtonPressed(_)) if !cursor.is_over(bounds) => {
                etat.ailleurs = true;
            }
            canvas::Event::Mouse(mouse::Event::ButtonPressed(bouton)) => {
                etat.ailleurs = false;
                if etat.glisse.is_none()
                    && let (Some(local), Some(depart)) = (cursor.position_in(bounds), cursor.position())
                {
                    let vue = matches!(bouton, mouse::Button::Right | mouse::Button::Middle);
                    let point = camera.to_world(local.x, local.y, l, h);
                    let debut = if vue { None } else { self.vue.pick(local.x, local.y, l, h) };
                    etat.glisse = Some(Glisse2d { bouton, vue, depart, camera, bouge: false, debut, debut_monde: point, annule: false });
                    let ev = (bouton == mouse::Button::Left).then_some(View2dEvent::Pressed { hit: debut, point, x: local.x, y: local.y, modifiers: etat.touches });
                    return capture(self.sortie(camera, None, ev));
                }
            }
            canvas::Event::Mouse(mouse::Event::CursorMoved { position }) => {
                if let Some(g) = &mut etat.glisse {
                    let demarre = !g.bouge && position.distance(g.depart) > SEUIL_CLIC;
                    if demarre {
                        g.bouge = true;
                    }
                    let g = *g;
                    if !g.bouge || g.annule {
                        return capture(None);
                    }
                    if g.vue {
                        let c = g.camera.panned(position.x - g.depart.x, position.y - g.depart.y);
                        return capture(self.sortie(camera, Some(c), None));
                    }
                    if g.bouton != mouse::Button::Left {
                        return capture(None);
                    }
                    let phase = if demarre { DragPhase::Start } else { DragPhase::Move };
                    return capture(self.sortie(camera, None, Some(self.glisser(phase, &g, position, bounds, camera, etat.touches))));
                }
                let Some(local) = cursor.position_in(bounds) else {
                    if self.vue.survol && etat.survol.is_some() {
                        etat.survol = None;
                        return (event::Status::Ignored, self.sortie(camera, None, Some(View2dEvent::Hovered(None))));
                    }
                    return (event::Status::Ignored, None);
                };
                if self.vue.survol || self.vue.pointeur {
                    let hit = self.vue.pick(local.x, local.y, l, h);
                    let survol = (self.vue.survol && hit != etat.survol).then(|| {
                        etat.survol = hit;
                        View2dEvent::Hovered(hit)
                    });
                    // Un seul message : avec `Pointer`, le survol est dans `hit`.
                    let ev = if self.vue.pointeur {
                        Some(View2dEvent::Pointer { point: camera.to_world(local.x, local.y, l, h), x: local.x, y: local.y, hit })
                    } else {
                        survol
                    };
                    return (event::Status::Ignored, self.sortie(camera, None, ev));
                }
            }
            canvas::Event::Mouse(mouse::Event::ButtonReleased(bouton)) => {
                if let Some(g) = etat.glisse.filter(|g| g.bouton == bouton) {
                    etat.glisse = None;
                    let position = cursor.position().unwrap_or(g.depart);
                    if g.bouge {
                        if g.annule {
                            return capture(None);
                        }
                        if g.vue {
                            let c = g.camera.panned(position.x - g.depart.x, position.y - g.depart.y);
                            return capture(self.sortie(camera, Some(c), Some(View2dEvent::CameraChanged(c))));
                        }
                        if bouton == mouse::Button::Left {
                            return capture(self.sortie(camera, None, Some(self.glisser(DragPhase::End, &g, position, bounds, camera, etat.touches))));
                        }
                        return capture(None);
                    }
                    // Un clic : designe ce qui etait sous le curseur a l'appui.
                    let local = Point::new(g.depart.x - bounds.x, g.depart.y - bounds.y);
                    let hit = if g.vue { self.vue.pick(local.x, local.y, l, h) } else { g.debut };
                    let point = g.debut_monde;
                    if bouton == mouse::Button::Left {
                        let maintenant = Instant::now();
                        let double = etat.dernier_clic.is_some_and(|(t, p)| maintenant.duration_since(t) <= DOUBLE_CLIC && p.distance(g.depart) <= SEUIL_DOUBLE);
                        if double {
                            etat.dernier_clic = None;
                            return capture(self.sortie(camera, None, Some(View2dEvent::DoubleClicked { hit, point, modifiers: etat.touches })));
                        }
                        etat.dernier_clic = Some((maintenant, g.depart));
                    }
                    return capture(self.sortie(camera, None, Some(View2dEvent::Picked { hit, point, button: bouton, modifiers: etat.touches })));
                }
            }
            canvas::Event::Mouse(mouse::Event::WheelScrolled { delta }) => {
                if let Some(local) = cursor.position_in(bounds) {
                    let crans = match delta {
                        mouse::ScrollDelta::Lines { y, .. } => y,
                        mouse::ScrollDelta::Pixels { y, .. } => y / 40.0,
                    };
                    let vers = camera.to_world(local.x, local.y, l, h);
                    let c = camera.zoomed(vers, ZOOM_PAR_CRAN.powf(crans as f64));
                    return capture(self.sortie(camera, Some(c), Some(View2dEvent::CameraChanged(c))));
                }
            }
            _ => {}
        }
        (event::Status::Ignored, None)
    }

    impl canvas::Program<Sortie2d> {
        type State = Etat2d;

        fn update(&self, etat: &mut Etat2d, event: &canvas::Event, bounds: Rectangle, cursor: mouse::Cursor) -> Option<canvas::Action<Sortie2d>> {
            let (statut, message) = self.reagir(etat, event.clone(), bounds, cursor);
            crate::widgets::canvas_action::action(statut, message)
        }

        fn draw(&self, etat: &Etat2d, renderer: &Renderer, _theme: &Theme, bounds: Rectangle, _cursor: mouse::Cursor) -> Vec<canvas::Geometry> {
            let (l, h) = (bounds.width, bounds.height);
            // Pour `render` : meme centre et meme etendue verticale qu'ici.
            self.vue.noter_taille(l, h);
            let camera = self.vue.camera_pour(l, h);
            let cle = Cle { camera, taille: (l, h), version: self.vue.version, grille: self.vue.grille, axes: self.vue.axes, fond: self.vue.fond };
            let fond_cle = Cle { version: 0, ..cle };
            if etat.cle_fond.get() != Some(fond_cle) {
                etat.cle_fond.set(Some(fond_cle));
                etat.fond.clear();
            }
            if etat.cle_contenu.get() != Some(cle) {
                etat.cle_contenu.set(Some(cle));
                etat.contenu.clear();
            }
            // Le moteur logiciel d'iced (captures, tests) prend la zone de
            // decoupe d'un dessin (0, 0, taille) sans la decaler a la place de la
            // vue : un cadre allant de l'origine de la fenetre au coin bas droit
            // de la vue la couvre quand meme. Le calque de `element` rogne.
            let cadre = Size::new(bounds.x.max(0.0) + l, bounds.y.max(0.0) + h);
            let fond = etat.fond.draw(renderer, cadre, |f| self.dessiner_fond(f, camera, l, h));
            let contenu = etat.contenu.draw(renderer, cadre, |f| self.dessiner_formes(f, camera, l, h));
            let mut dessus = Frame::new(renderer, cadre);
            self.dessiner_dessus(&mut dessus, camera, l, h);
            vec![fond, contenu, dessus.into_geometry()]
        }

        fn mouse_interaction(&self, etat: &Etat2d, bounds: Rectangle, cursor: mouse::Cursor) -> mouse::Interaction {
            let application = match self.vue.curseur {
                Cursor::Default => mouse::Interaction::default(),
                Cursor::Crosshair => mouse::Interaction::Crosshair,
                Cursor::Hand => mouse::Interaction::Grab,
                Cursor::Pointer => mouse::Interaction::Pointer,
                Cursor::Move => mouse::Interaction::Move,
            };
            match etat.glisse {
                Some(g) if g.vue && g.bouge => mouse::Interaction::Grabbing,
                Some(g) if !g.vue => application,
                _ if cursor.is_over(bounds) => application,
                _ => mouse::Interaction::default(),
            }
        }
    }

    /// Le fond, la grille et les axes.
    fn dessiner_fond(&self, f: &mut Frame, camera: Camera2d, l: f32, h: f32) {
        f.fill_rectangle(Point::ORIGIN, Size::new(l, h), couleur(self.vue.fond));
        let encre = |a: f32| self.encre(a);
        let haut_gauche = camera.to_world(0.0, 0.0, l, h);
        let bas_droite = camera.to_world(l, h, l, h);
        // Une ligne d'un pixel tombe au milieu d'un pixel : nette.
        let net = |v: f64| (v.floor() + 0.5) as f32;
        if self.vue.grille {
            // Lignes majeures tous les 10 pas.
            let (mineur, opacite) = pas_de_grille(camera.scale);
            let mut traits = [Vec::new(), Vec::new()];
            let (x0, x1) = ((haut_gauche[0] / mineur).ceil() as i64, (bas_droite[0] / mineur).floor() as i64);
            for i in x0..=x1 {
                if self.vue.axes && i == 0 {
                    continue;
                }
                let x = net(camera.to_screen([i as f64 * mineur, 0.0], l, h)[0]);
                traits[usize::from(i % 10 == 0)].push((Point::new(x, 0.0), Point::new(x, h)));
            }
            let (y0, y1) = ((bas_droite[1] / mineur).ceil() as i64, (haut_gauche[1] / mineur).floor() as i64);
            for j in y0..=y1 {
                if self.vue.axes && j == 0 {
                    continue;
                }
                let y = net(camera.to_screen([0.0, j as f64 * mineur], l, h)[1]);
                traits[usize::from(j % 10 == 0)].push((Point::new(0.0, y), Point::new(l, y)));
            }
            for (k, a) in [(0, 0.07 * opacite), (1, 0.16)] {
                if traits[k].is_empty() || a <= 0.0 {
                    continue;
                }
                f.stroke(&segments(&traits[k]), Stroke::default().with_color(encre(a)).with_width(1.0));
            }
        }
        if self.vue.axes {
            let o = camera.to_screen([0.0, 0.0], l, h);
            let (ox, oy) = (net(o[0]), net(o[1]));
            let trait_ = |f: &mut Frame, a: Point, b: Point, c: Color| {
                if a != b {
                    f.stroke(&segments(&[(a, b)]), Stroke::default().with_color(c).with_width(1.0));
                }
            };
            let (rouge, rouge_pale) = (Color::from_rgb(0.85, 0.2, 0.2), Color::from_rgba(0.85, 0.2, 0.2, 0.35));
            let (vert, vert_pale) = (Color::from_rgb(0.2, 0.7, 0.25), Color::from_rgba(0.2, 0.7, 0.25, 0.35));
            if (0.0..=h).contains(&oy) {
                let xo = ox.clamp(0.0, l);
                trait_(f, Point::new(xo, oy), Point::new(l, oy), rouge);
                trait_(f, Point::new(0.0, oy), Point::new(xo, oy), rouge_pale);
            }
            if (0.0..=l).contains(&ox) {
                let yo = oy.clamp(0.0, h);
                trait_(f, Point::new(ox, yo), Point::new(ox, 0.0), vert);
                trait_(f, Point::new(ox, h), Point::new(ox, yo), vert_pale);
            }
        }
    }

    /// Les formes, dans l'ordre.
    fn dessiner_formes(&self, f: &mut Frame, camera: Camera2d, l: f32, h: f32) {
        let ecran = |p: [f64; 2]| {
            let s = camera.to_screen(p, l, h);
            Point::new(s[0] as f32, s[1] as f32)
        };
        for forme in self.vue.formes.iter() {
            let chemin = Path::new(|p| {
                for contour in forme.contours.iter().filter(|c| c.len() >= 2) {
                    p.move_to(ecran(contour[0]));
                    for q in &contour[1..] {
                        p.line_to(ecran(*q));
                    }
                    p.close();
                }
            });
            if forme.fill[3] > 0.0 {
                let rule = match forme.rule {
                    FillRule::EvenOdd => canvas::fill::Rule::EvenOdd,
                    FillRule::NonZero => canvas::fill::Rule::NonZero,
                };
                f.fill(&chemin, canvas::Fill { style: canvas::Style::Solid(couleur(forme.fill)), rule });
            }
            if forme.stroke_width > 0.0 && forme.stroke[3] > 0.0 {
                f.stroke(&chemin, Stroke::default().with_color(couleur(forme.stroke)).with_width(forme.stroke_width).with_line_join(canvas::LineJoin::Round));
            }
        }
    }

    /// Les traits, les arcs, puis les reperes.
    fn dessiner_dessus(&self, f: &mut Frame, camera: Camera2d, l: f32, h: f32) {
        let ecran = |p: [f64; 2]| {
            let s = camera.to_screen(p, l, h);
            Point::new(s[0] as f32, s[1] as f32)
        };
        let trait_ = |f: &mut Frame, chemin: &Path, c: [f32; 4], largeur: f32, style: OverlayStyle| {
            let mut s = Stroke::default().with_color(couleur(c)).with_width(largeur);
            if style == OverlayStyle::Dashed {
                s.line_dash = canvas::LineDash { segments: TIRETS, offset: 0 };
            }
            f.stroke(chemin, s);
        };
        for ligne in self.vue.lignes.iter().filter(|g| g.points.len() >= 2) {
            let points: Vec<Point> = ligne.points.iter().map(|q| ecran(*q)).collect();
            let chemin = Path::new(|p| {
                p.move_to(points[0]);
                for q in &points[1..] {
                    p.line_to(*q);
                }
                if ligne.closed {
                    p.close();
                }
                pas_plat(p, &points);
            });
            trait_(f, &chemin, ligne.color, ligne.width, ligne.style);
        }
        for arc in self.vue.arcs.iter() {
            let c = ecran(arc.center);
            let r = arc.radius_px as f64;
            let plein = arc.sweep.abs() >= std::f64::consts::TAU;
            let balayage = if plein { std::f64::consts::TAU } else { arc.sweep };
            let n = ((balayage.abs() * r / 3.0).ceil() as usize).clamp(8, 720);
            let chemin = Path::new(|p| {
                for k in 0..=n {
                    let a = arc.start + balayage * k as f64 / n as f64;
                    // Y vers le haut dans le plan, vers le bas a l'ecran.
                    let q = Point::new(c.x + (r * a.cos()) as f32, c.y - (r * a.sin()) as f32);
                    if k == 0 { p.move_to(q) } else { p.line_to(q) }
                }
                if plein {
                    p.close();
                }
            });
            trait_(f, &chemin, arc.color, arc.width, arc.style);
        }
        let bord = Color::from_rgba(0.0, 0.0, 0.0, 0.8);
        for m in self.vue.reperes.iter() {
            let c = ecran(m.position);
            let d = m.size_px * 0.5;
            let chemin = match m.shape {
                MarkerShape::Square => Path::rectangle(Point::new(c.x - d, c.y - d), Size::new(m.size_px, m.size_px)),
                MarkerShape::Circle => Path::circle(c, d),
            };
            f.fill(&chemin, couleur(m.color));
            f.stroke(&chemin, Stroke::default().with_color(bord).with_width(1.0));
        }
        if self.vue.barre {
            self.dessiner_echelle(f, camera, h);
        }
    }

    /// L'encre de la grille et de l'echelle : noire sur fond clair, blanche sur fond sombre.
    fn encre(&self, alpha: f32) -> Color {
        let [r, g, b, _] = self.vue.fond;
        if 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.5 { Color::from_rgba(0.0, 0.0, 0.0, alpha) } else { Color::from_rgba(1.0, 1.0, 1.0, alpha) }
    }

    /// L'echelle graphique en bas a gauche, cernee d'un halo de la couleur du
    /// fond pour se lire par-dessus les formes.
    fn dessiner_echelle(&self, f: &mut Frame, camera: Camera2d, h: f32) {
        const MARGE: f32 = 12.0;
        let (_, px, texte) = barre_d_echelle(camera.scale);
        let (x0, y) = (MARGE + 0.5, (h - MARGE).floor() + 0.5);
        let x1 = x0 + px.round();
        let regle = [(Point::new(x0, y), Point::new(x1, y)), (Point::new(x0, y - 5.0), Point::new(x0, y)), (Point::new(x1, y - 5.0), Point::new(x1, y))];
        let [r, g, b, _] = self.vue.fond;
        let halo = Color::from_rgba(r, g, b, 0.75);
        f.stroke(&segments(&regle), Stroke::default().with_color(halo).with_width(3.0));
        f.stroke(&segments(&regle), Stroke::default().with_color(self.encre(0.9)).with_width(1.0));
        let etiquette = |couleur: Color, dx: f32, dy: f32| canvas::Text {
            content: texte.clone(),
            position: Point::new((x0 + x1) * 0.5 + dx, y - 7.0 + dy),
            color: couleur,
            size: iced::Pixels(11.0),
            align_x: iced::alignment::Horizontal::Center.into(),
            align_y: iced::alignment::Vertical::Bottom,
            ..Default::default()
        };
        for (dx, dy) in [(-1.0, 0.0), (1.0, 0.0), (0.0, -1.0), (0.0, 1.0)] {
            f.fill_text(etiquette(halo, dx, dy));
        }
        f.fill_text(etiquette(self.encre(0.9), 0.0, 0.0));
    }
}

/// Des segments separes, en un chemin.
#[cfg(feature = "view2d")]
fn segments(paires: &[(Point, Point)]) -> Path {
    Path::new(|p| {
        for (a, b) in paires {
            p.move_to(*a);
            p.line_to(*b);
        }
        let points: Vec<Point> = paires.iter().flat_map(|(a, b)| [*a, *b]).collect();
        pas_plat(p, &points);
    })
}

/// Le moteur logiciel d'iced (captures, tests) ne dessine pas un trait dont
/// la boite est plate (une ligne horizontale ou verticale seule) : il la
/// croise avec sa zone et n'y trouve rien. Un brin invisible de 0.02 pixel
/// donne une epaisseur a la boite.
#[cfg(feature = "view2d")]
fn pas_plat(p: &mut canvas::path::Builder, points: &[Point]) {
    let Some(premier) = points.first() else { return };
    let (mut min, mut max) = (*premier, *premier);
    for q in points {
        min = Point::new(min.x.min(q.x), min.y.min(q.y));
        max = Point::new(max.x.max(q.x), max.y.max(q.y));
    }
    if max.x - min.x < 0.01 || max.y - min.y < 0.01 {
        p.move_to(min);
        p.line_to(Point::new(min.x + 0.02, min.y + 0.02));
    }
}

/// L'echelle graphique pour une echelle de `echelle` pixels par mm : sa
/// longueur ronde (1, 2 ou 5 x 10^k mm, la plus petite qui fasse au moins 80
/// pixels), sa longueur en pixels et son texte (« 20 mm », « 0.5 mm », « 2 m »).
#[cfg(feature = "view2d")]
pub(crate) fn barre_d_echelle(echelle: f64) -> (f64, f32, String) {
    const MIN_PX: f64 = 80.0;
    let mut k = (MIN_PX / echelle).log10().floor() as i32 - 1;
    loop {
        for m in [1.0, 2.0, 5.0] {
            let mm = m * 10f64.powi(k);
            if mm * echelle >= MIN_PX {
                let texte = if k >= 3 {
                    format!("{} m", m as i64 * 10i64.pow((k - 3) as u32))
                } else if k >= 0 {
                    format!("{} mm", m as i64 * 10i64.pow(k as u32))
                } else {
                    format!("{:.*} mm", (-k) as usize, mm)
                };
                return (mm, (mm * echelle) as f32, texte);
            }
        }
        k += 1;
    }
}

/// Le pas de la grille (mm) pour une echelle (pixels par mm) : le plus petit
/// de 1, 5, 10, 50... (et 0.5, 0.1...) dont les lignes sont a au moins
/// `ECART_GRILLE` pixels ; et l'opacite des lignes mineures, qui apparaissent
/// en fondu quand on zoome.
#[cfg(feature = "view2d")]
pub(crate) fn pas_de_grille(echelle: f64) -> (f64, f32) {
    let mut pas = 10f64.powi((ECART_GRILLE / echelle).log10().floor() as i32 - 1);
    while pas * echelle < ECART_GRILLE {
        let suivant = if (pas / 10f64.powi(pas.log10().floor() as i32) - 1.0).abs() < 1e-6 { pas * 5.0 } else { pas * 2.0 };
        pas = suivant;
    }
    let opacite = (((pas * echelle - ECART_GRILLE) / 12.0).clamp(0.0, 1.0) * 0.7 + 0.3) as f32;
    (pas, opacite)
}

#[cfg(all(test, feature = "view2d"))]
mod tests {
    use super::*;
    use crate::view2d::{Marker, Shape};
    use canvas::Program;

    const B: Rectangle = Rectangle { x: 0.0, y: 0.0, width: 400.0, height: 300.0 };

    /// Un carre de 40 mm centre sur l'origine, perce d'un trou de 20 mm, a 4 px/mm.
    fn plan() -> View2d {
        let mut vue = View2d::new();
        let dehors = vec![[-20.0, -20.0], [20.0, -20.0], [20.0, 20.0], [-20.0, 20.0]];
        let trou = vec![[-10.0, -10.0], [10.0, -10.0], [10.0, 10.0], [-10.0, 10.0]];
        vue.set_shapes(vec![Shape { id: 7, contours: vec![dehors, trou], fill: [0.9, 0.1, 0.1, 1.0], ..Default::default() }]);
        vue
    }

    fn envoyer(vue: &View2d, etat: &mut Etat2d, ev: canvas::Event, curseur: Point) -> Option<Sortie2d> {
        Programme2d { vue: vue.clone() }.reagir(etat, ev, B, mouse::Cursor::Available(curseur)).1
    }

    fn souris(vue: &View2d, etat: &mut Etat2d, ev: mouse::Event, curseur: Point) -> Option<Sortie2d> {
        envoyer(vue, etat, canvas::Event::Mouse(ev), curseur)
    }

    fn geste(vue: &View2d, etat: &mut Etat2d, bouton: mouse::Button, chemin: &[Point]) -> Vec<Sortie2d> {
        let mut s: Vec<Sortie2d> = souris(vue, etat, mouse::Event::ButtonPressed(bouton), chemin[0]).into_iter().collect();
        for p in &chemin[1..] {
            s.extend(souris(vue, etat, mouse::Event::CursorMoved { position: *p }, *p));
        }
        s.extend(souris(vue, etat, mouse::Event::ButtonReleased(bouton), *chemin.last().unwrap()));
        s
    }

    fn touche(vue: &View2d, etat: &mut Etat2d, key: keyboard::Key, mods: keyboard::Modifiers, ou: Point) -> Option<Sortie2d> {
        let ev = keyboard::Event::KeyPressed { key: key.clone(), modified_key: key, physical_key: keyboard::key::Physical::Unidentified(keyboard::key::NativeCode::Unidentified), location: keyboard::Location::Standard, repeat: false, modifiers: mods, text: None };
        envoyer(vue, etat, canvas::Event::Keyboard(ev), ou)
    }

    fn ecran(vue: &View2d, p: [f64; 2]) -> Point {
        let s = vue.to_screen(p, B.width, B.height);
        Point::new(s[0], s[1])
    }

    #[test]
    fn camera_et_grille() {
        let c = Camera2d { center: [10.0, -5.0], scale: 4.0 };
        let p = c.to_world(300.0, 50.0, 400.0, 300.0);
        assert_eq!(p, [10.0 + 100.0 / 4.0, -5.0 + 100.0 / 4.0], "Y vers le haut");
        assert_eq!(c.to_screen(p, 400.0, 300.0), [300.0, 50.0]);
        let z = c.zoomed(p, 3.0);
        assert_eq!(z.scale, 12.0);
        let s = z.to_screen(p, 400.0, 300.0);
        assert!((s[0] - 300.0).abs() < 1e-9 && (s[1] - 50.0).abs() < 1e-9, "le point sous le curseur y reste");
        let d = c.panned(40.0, 20.0);
        assert_eq!(d.center, [0.0, 0.0], "le plan suit la souris");
        let f = Camera2d::fitted([0.0, 0.0], [100.0, 10.0], 400.0, 300.0);
        assert_eq!(f.center, [50.0, 5.0]);
        assert!((f.scale - 3.6).abs() < 1e-9, "100 mm sur 400 px, moins la marge");
        // Pas de 1, 5 ou 10 a une puissance de 10 pres, lignes a 8 px au moins.
        assert_eq!(pas_de_grille(10.0).0, 1.0);
        assert_eq!(pas_de_grille(4.0).0, 5.0);
        assert_eq!(pas_de_grille(1.0).0, 10.0);
        assert!((pas_de_grille(0.1).0 - 100.0).abs() < 1e-9);
        assert!((pas_de_grille(100.0).0 - 0.1).abs() < 1e-12);
        assert!((pas_de_grille(20.0).0 - 0.5).abs() < 1e-12);
        assert!(pas_de_grille(8.0).1 < pas_de_grille(15.0).1, "les lignes mineures apparaissent en fondu");
        let mut vue = View2d::new();
        vue.set_camera(Camera2d { center: [0.0, 0.0], scale: 4.0 });
        assert_eq!(vue.grid_step(), 5.0);
        // Echelle graphique : 1, 2 ou 5 x 10^k mm, au moins 80 px (moins de 200).
        let cas = [(4.0, 20.0, "20 mm"), (1.0, 100.0, "100 mm"), (0.5, 200.0, "200 mm"), (0.1, 1000.0, "1 m"), (0.03, 5000.0, "5 m"), (100.0, 1.0, "1 mm"), (200.0, 0.5, "0.5 mm"), (5000.0, 0.02, "0.02 mm"), (90.0, 1.0, "1 mm")];
        for (echelle, mm, texte) in cas {
            let (l, px, t) = barre_d_echelle(echelle);
            assert!((l - mm).abs() < 1e-12, "{echelle} px/mm : {l} mm");
            assert_eq!(t, texte);
            assert!((80.0..200.0).contains(&px), "{echelle} px/mm : {px} px");
        }
    }

    #[test]
    fn designer_formes_trous_et_reperes() {
        let mut vue = plan();
        let (l, h) = (B.width, B.height);
        let sous = |vue: &View2d, p: [f64; 2], dx: f32| {
            let s = ecran(vue, p);
            vue.pick(s.x + dx, s.y, l, h)
        };
        // Dans l'anneau : la forme ; dans le trou ou dehors : rien.
        assert_eq!(sous(&vue, [15.0, 0.0], 0.0), Some(Hit { shape: Some(7), marker: None }));
        assert_eq!(sous(&vue, [0.0, 0.0], 0.0), None, "pair-impair : le trou");
        assert_eq!(sous(&vue, [30.0, 0.0], 0.0), None);
        // Pres du bord du trou (0.8 mm = 3.2 px ; contour de 1 px, tolerance 3 px) : la forme.
        assert!(sous(&vue, [9.2, 0.0], 0.0).is_some());
        assert!(sous(&vue, [8.0, 0.0], 0.0).is_none());
        // Non nul : le trou tourne dans le meme sens, il est plein.
        let mut f = vue.shapes()[0].clone();
        f.rule = FillRule::NonZero;
        vue.set_shapes(vec![f.clone()]);
        assert!(sous(&vue, [0.0, 0.0], 0.0).is_some());
        f.contours[1].reverse();
        vue.set_shapes(vec![f.clone()]);
        assert!(sous(&vue, [0.0, 0.0], 0.0).is_none(), "non nul, trou a l'envers");
        // Sans remplissage : seul le contour.
        f.fill[3] = 0.0;
        vue.set_shapes(vec![f]);
        assert!(sous(&vue, [15.0, 0.0], 0.0).is_none());
        assert!(sous(&vue, [20.0, 0.0], 0.0).is_some());
        // Un repere designe avant la forme, a sa taille plus la tolerance.
        vue.set_markers(vec![Marker { position: [20.0, 0.0], tag: 3, ..Default::default() }]);
        assert_eq!(sous(&vue, [20.0, 0.0], 6.5), Some(Hit { shape: None, marker: Some(3) }), "4 + 3 px");
        assert_eq!(sous(&vue, [20.0, 0.0], 0.0), Some(Hit { shape: Some(7), marker: Some(3) }));
        assert_eq!(sous(&vue, [20.0, 0.0], 8.0), None);
        assert_eq!(vue.pixel_size(), 0.25);
    }

    #[test]
    fn clics_glisser_et_vue() {
        let mut vue = plan();
        let mut etat = Etat2d::default();
        let anneau = ecran(&vue, [15.0, 0.0]);
        let loin = Point::new(anneau.x + 40.0, anneau.y);
        // Clic gauche : Pressed puis Picked, au point du plan sous le curseur.
        let s = geste(&vue, &mut etat, mouse::Button::Left, &[anneau]);
        assert!(matches!(s[0].event, Some(View2dEvent::Pressed { hit: Some(Hit { shape: Some(7), .. }), .. })), "{s:?}");
        let Some(View2dEvent::Picked { hit, point, button: mouse::Button::Left, .. }) = s[1].event else { panic!("{:?}", s[1]) };
        assert_eq!(hit.and_then(|h| h.shape), Some(7));
        assert!((point[0] - 15.0).abs() < 1e-9 && point[1].abs() < 1e-9);
        assert!(s.iter().all(|s| s.camera.is_none()), "un clic ne bouge pas la vue");
        // Un second clic aussitot : DoubleClicked a la place de Picked.
        let s = geste(&vue, &mut etat, mouse::Button::Left, &[anneau]);
        assert!(matches!(s[1].event, Some(View2dEvent::DoubleClicked { hit: Some(_), .. })), "{s:?}");
        let s = geste(&vue, &mut etat, mouse::Button::Left, &[anneau]);
        assert!(matches!(s[1].event, Some(View2dEvent::Picked { .. })), "un troisieme : un clic");

        // Glisser a gauche : Start, Move, End ; ce qui etait dessous a l'appui.
        let s = geste(&vue, &mut etat, mouse::Button::Left, &[anneau, loin, Point::new(loin.x, loin.y + 10.0)]);
        let phases: Vec<_> = s
            .iter()
            .filter_map(|s| match &s.event {
                Some(View2dEvent::Drag { phase, start_hit, start, .. }) => Some((*phase, start_hit.and_then(|h| h.shape), *start)),
                _ => None,
            })
            .collect();
        assert_eq!(phases.iter().map(|p| p.0).collect::<Vec<_>>(), [DragPhase::Start, DragPhase::Move, DragPhase::End]);
        assert!(phases.iter().all(|p| p.1 == Some(7) && (p.2[0] - 15.0).abs() < 1e-9));
        let Some(View2dEvent::Drag { point, .. }) = s.last().unwrap().event else { panic!() };
        assert!((point[0] - 25.0).abs() < 1e-9 && (point[1] + 2.5).abs() < 1e-9, "40 px a droite, 10 en bas, a 4 px/mm");
        // Echap pendant le glisser : Cancel, puis rien au lacher.
        souris(&vue, &mut etat, mouse::Event::ButtonPressed(mouse::Button::Left), anneau);
        souris(&vue, &mut etat, mouse::Event::CursorMoved { position: loin }, loin);
        let s = touche(&vue, &mut etat, keyboard::Key::Named(keyboard::key::Named::Escape), keyboard::Modifiers::empty(), loin);
        assert!(matches!(s.and_then(|s| s.event), Some(View2dEvent::Drag { phase: DragPhase::Cancel, .. })));
        assert!(souris(&vue, &mut etat, mouse::Event::ButtonReleased(mouse::Button::Left), loin).is_none());

        // Glisser a droite ou au milieu : la vue suit la souris.
        for bouton in [mouse::Button::Right, mouse::Button::Middle] {
            let s = geste(&vue, &mut etat, bouton, &[anneau, loin]);
            let fin = s.last().unwrap();
            let c = fin.camera.expect("une camera");
            assert!(matches!(fin.event, Some(View2dEvent::CameraChanged(_))));
            assert_eq!(c.center, [-10.0, 0.0]);
            assert!(s.iter().all(|s| !matches!(s.event, Some(View2dEvent::Picked { .. } | View2dEvent::Drag { .. } | View2dEvent::Pressed { .. }))));
        }
        // Un clic droit sans glisser : Picked (menu contextuel).
        let s = geste(&vue, &mut etat, mouse::Button::Right, &[anneau]);
        assert!(matches!(s.last().unwrap().event, Some(View2dEvent::Picked { button: mouse::Button::Right, hit: Some(_), .. })));

        // La molette zoome vers le curseur.
        let s = souris(&vue, &mut etat, mouse::Event::WheelScrolled { delta: mouse::ScrollDelta::Lines { x: 0.0, y: 1.0 } }, anneau).unwrap();
        let c = s.camera.unwrap();
        assert!((c.scale - 4.8).abs() < 1e-9);
        let p = c.to_world(anneau.x, anneau.y, B.width, B.height);
        assert!((p[0] - 15.0).abs() < 1e-9 && p[1].abs() < 1e-9);

        // Un cadrage en attente : resolu a la taille de la vue, la camera part au premier message.
        vue.fit_all();
        let c = vue.camera_pour(B.width, B.height);
        assert_eq!(c.center, [0.0, 0.0]);
        assert!((c.scale - 300.0 / 40.0 * 0.9).abs() < 1e-9);
        let s = geste(&vue, &mut etat, mouse::Button::Left, &[Point::new(5.0, 5.0)]);
        assert_eq!(s[0].camera, Some(c));
        vue.set_camera(c);
        assert!(vue.cadrage.is_none());
    }

    /// Un raccourci de la fenetre (F1) passe avant l'application : appui et
    /// relache non captures, rien de publie ; « m » reste a l'application.
    #[test]
    fn les_raccourcis_passent_avant_l_application() {
        use keyboard::key::Named;
        let mut vue = plan();
        vue.set_key_events(true);
        let mut etat = Etat2d::default();
        crate::screens::prendre_les_touches(vec![crate::screens::Raccourci::lire("F1").unwrap()]);
        let c = Point::new(200.0, 150.0);
        let reagir = |etat: &mut Etat2d, key: keyboard::Key, appui: bool| {
            let (physical_key, location, modifiers) = (keyboard::key::Physical::Unidentified(keyboard::key::NativeCode::Unidentified), keyboard::Location::Standard, keyboard::Modifiers::empty());
            let ev = if appui {
                keyboard::Event::KeyPressed { key: key.clone(), modified_key: key, physical_key, location, repeat: false, modifiers, text: None }
            } else {
                keyboard::Event::KeyReleased { key: key.clone(), modified_key: key, physical_key, location, modifiers }
            };
            let (statut, s) = Programme2d { vue: vue.clone() }.reagir(etat, canvas::Event::Keyboard(ev), B, mouse::Cursor::Available(c));
            (statut, matches!(s.and_then(|s| s.event), Some(View2dEvent::Key { .. })))
        };
        let f1 = keyboard::Key::Named(Named::F1);
        assert_eq!(reagir(&mut etat, f1.clone(), true), (event::Status::Ignored, false), "F1 a la fenetre");
        assert_eq!(reagir(&mut etat, f1, false), (event::Status::Ignored, false), "son relache aussi");
        let m = keyboard::Key::Character("m".into());
        assert_eq!(reagir(&mut etat, m.clone(), true), (event::Status::Captured, true), "m a l'application");
        assert_eq!(reagir(&mut etat, m, false), (event::Status::Captured, true));
        crate::screens::prendre_les_touches(vec![]);
    }

    #[test]
    fn touches_curseur_et_survol() {
        use keyboard::key::Named;
        let mut vue = plan();
        let mut etat = Etat2d::default();
        let c = Point::new(200.0, 150.0);
        let dehors = Point::new(500.0, 500.0);
        let fleche = keyboard::Key::Named(Named::ArrowRight);
        let rien = keyboard::Modifiers::empty();
        let cle = |s: Option<Sortie2d>| matches!(s.and_then(|s| s.event), Some(View2dEvent::Key { pressed: true, .. }));
        assert!(touche(&vue, &mut etat, fleche.clone(), rien, c).is_none(), "non par defaut");
        vue.set_key_events(true);
        assert!(cle(touche(&vue, &mut etat, fleche.clone(), rien, c)));
        assert!(touche(&vue, &mut etat, fleche.clone(), keyboard::Modifiers::CTRL, c).is_none(), "Ctrl : aux raccourcis");
        assert!(touche(&vue, &mut etat, fleche.clone(), rien, dehors).is_none());
        souris(&vue, &mut etat, mouse::Event::ButtonPressed(mouse::Button::Left), dehors);
        assert!(touche(&vue, &mut etat, fleche.clone(), rien, c).is_none(), "clic ailleurs");
        vue.claim_keys();
        assert!(cle(touche(&vue, &mut etat, fleche.clone(), rien, c)), "claim_keys");
        // Maj + Z cadre tout ; sans les touches de la vue, il va a l'application.
        let z = keyboard::Key::Character("Z".into());
        let s = touche(&vue, &mut etat, z.clone(), keyboard::Modifiers::SHIFT, c).unwrap();
        assert!(s.camera.is_some() && matches!(s.event, Some(View2dEvent::CameraChanged(_))));
        vue.set_nav_keys(false);
        assert!(cle(touche(&vue, &mut etat, z, keyboard::Modifiers::SHIFT, c)));

        // Alt enfonce puis relache, sans clic : l'etat des touches, curseur sur la vue.
        let mods = |vue: &View2d, etat: &mut Etat2d, m: keyboard::Modifiers, ou: Point| {
            envoyer(vue, etat, canvas::Event::Keyboard(keyboard::Event::ModifiersChanged(m)), ou).and_then(|s| s.event)
        };
        assert!(matches!(mods(&vue, &mut etat, keyboard::Modifiers::ALT, c), Some(View2dEvent::ModifiersChanged(m)) if m.alt()));
        assert!(matches!(mods(&vue, &mut etat, rien, c), Some(View2dEvent::ModifiersChanged(m)) if m.is_empty()));
        assert!(mods(&vue, &mut etat, keyboard::Modifiers::ALT, dehors).is_none(), "hors de la vue");
        assert!(etat.touches.alt(), "suivies quand meme");
        vue.set_key_events(false);
        assert!(mods(&vue, &mut etat, rien, c).is_none(), "non sans set_key_events");
        vue.set_key_events(true);

        // Curseur de l'application ; main fermee pendant que la vue glisse.
        let curseur = |vue: &View2d, etat: &Etat2d, p: Point| Programme2d { vue: vue.clone() }.mouse_interaction(etat, B, mouse::Cursor::Available(p));
        vue.set_cursor(Cursor::Crosshair);
        assert_eq!(curseur(&vue, &etat, c), mouse::Interaction::Crosshair);
        assert_eq!(curseur(&vue, &etat, dehors), mouse::Interaction::default());
        souris(&vue, &mut etat, mouse::Event::ButtonPressed(mouse::Button::Middle), c);
        souris(&vue, &mut etat, mouse::Event::CursorMoved { position: Point::new(240.0, 150.0) }, Point::new(240.0, 150.0));
        assert_eq!(curseur(&vue, &etat, c), mouse::Interaction::Grabbing);
        souris(&vue, &mut etat, mouse::Event::ButtonReleased(mouse::Button::Middle), c);

        // Survol : Hovered quand ce qui est dessous change ; Pointer a chaque mouvement.
        let anneau = ecran(&vue, [15.0, 0.0]);
        let s = souris(&vue, &mut etat, mouse::Event::CursorMoved { position: anneau }, anneau);
        assert!(matches!(s.and_then(|s| s.event), Some(View2dEvent::Hovered(Some(_)))));
        assert!(souris(&vue, &mut etat, mouse::Event::CursorMoved { position: anneau }, anneau).is_none(), "rien n'a change");
        vue.set_pointer_events(true);
        let s = souris(&vue, &mut etat, mouse::Event::CursorMoved { position: anneau }, anneau).and_then(|s| s.event);
        let Some(View2dEvent::Pointer { point, hit: Some(_), .. }) = s else { panic!("{s:?}") };
        assert!((point[0] - 15.0).abs() < 1e-9);
    }
}

/// Rendu par le moteur logiciel (celui des captures) : ce qui est dessine ou.
#[cfg(all(test, feature = "view2d", feature = "testing"))]
mod rendu {
    use super::*;
    use crate::view2d::{Marker, OverlayArc, OverlayLine, Shape};

    fn rendre(vue: &View2d) -> tiny_skia::Pixmap {
        crate::testing::capture::rendre(&mut Programme2d::element(vue), 400, 300)
    }

    fn pixel(p: &tiny_skia::Pixmap, x: f32, y: f32) -> [u8; 4] {
        let c = p.pixel(x as u32, y as u32).unwrap().demultiply();
        [c.red(), c.green(), c.blue(), c.alpha()]
    }

    fn proche(a: [u8; 4], b: [u8; 4], tolerance: i32) -> bool {
        a.iter().zip(b).all(|(x, y)| (*x as i32 - y as i32).abs() <= tolerance)
    }

    #[test]
    fn formes_grille_axes_et_dessus() {
        let mut vue = View2d::new();
        vue.set_camera(Camera2d { center: [0.0, 0.0], scale: 4.0 });
        let dehors = vec![[-20.0, -20.0], [20.0, -20.0], [20.0, 20.0], [-20.0, 20.0]];
        let trou = vec![[-10.0, -10.0], [10.0, -10.0], [10.0, 10.0], [-10.0, 10.0]];
        vue.set_shapes(vec![Shape { id: 1, contours: vec![dehors, trou], fill: [1.0, 0.0, 0.0, 1.0], stroke_width: 0.0, ..Default::default() }]);
        let ecran = |vue: &View2d, p: [f64; 2]| vue.to_screen(p, 400.0, 300.0);
        let p = rendre(&vue);
        let fond = [31, 31, 33, 255];
        // L'anneau est rouge ; le trou laisse voir le fond (hors des lignes).
        let [x, y] = ecran(&vue, [15.0, 7.0]);
        assert!(proche(pixel(&p, x, y), [255, 0, 0, 255], 2), "{:?}", pixel(&p, x, y));
        let [x, y] = ecran(&vue, [2.5, 2.5]);
        assert!(proche(pixel(&p, x, y), fond, 3), "le trou : {:?}", pixel(&p, x, y));
        // Les axes : X rouge a droite de l'origine, pale a gauche ; Y vert en haut.
        let [ox, oy] = ecran(&vue, [0.0, 0.0]);
        let droite = pixel(&p, ox + 120.0, oy);
        let gauche = pixel(&p, ox - 120.0, oy);
        assert!(droite[0] > 180 && droite[1] < 90, "axe X positif : {droite:?}");
        assert!(gauche[0] > fond[0] + 20 && gauche[0] < droite[0] - 60, "axe X negatif, pale : {gauche:?}");
        let haut = pixel(&p, ox, oy - 120.0);
        assert!(haut[1] > 150 && haut[0] < 90, "axe Y positif : {haut:?}");
        // La grille : a 4 px/mm, un pas de 5 mm (20 px) ; une ligne majeure a 50 mm.
        let [gx, _] = ecran(&vue, [-35.0, 0.0]);
        let ligne = pixel(&p, gx, 20.0);
        assert!(ligne[0] > fond[0] + 3, "ligne mineure : {ligne:?}");
        let [gx, _] = ecran(&vue, [-50.0, 0.0]);
        let majeure = pixel(&p, gx, 20.0);
        assert!(majeure[0] > ligne[0] + 5, "ligne majeure plus marquee : {majeure:?} / {ligne:?}");
        let entre = pixel(&p, gx + 10.0, 20.0);
        assert!(proche(entre, fond, 2), "entre deux lignes : {entre:?}");

        // Sans grille ni axes : le fond partout hors des formes.
        vue.show_grid(false);
        vue.show_axes(false);
        let p = rendre(&vue);
        assert!(proche(pixel(&p, ox + 120.0, oy), fond, 2));
        assert!(proche(pixel(&p, gx, 20.0), fond, 2));

        // Par-dessus : un repere blanc, un trait vert, un cercle bleu.
        vue.set_markers(vec![Marker { position: [30.0, -15.0], size_px: 10.0, ..Default::default() }]);
        vue.set_overlay_lines(vec![
            OverlayLine { points: vec![[-40.0, 30.0], [40.0, 30.0]], color: [0.0, 1.0, 0.0, 1.0], width: 3.0, ..Default::default() },
            // En pointille : des tirets de 6 px et des trous de 4.
            OverlayLine { points: vec![[-45.0, -30.0], [45.0, -30.0]], color: [1.0, 1.0, 0.0, 1.0], width: 3.0, style: OverlayStyle::Dashed, ..Default::default() },
        ]);
        vue.set_overlay_arcs(vec![OverlayArc { center: [-35.0, -20.0], radius_px: 20.0, color: [0.0, 0.0, 1.0, 1.0], width: 3.0, ..Default::default() }]);
        let p = rendre(&vue);
        let [x0, y] = ecran(&vue, [-45.0, -30.0]);
        let jaunes = (0..60).filter(|i| pixel(&p, x0 + *i as f32 + 0.5, y)[1] > 200).count();
        assert!((30..=42).contains(&jaunes), "pointille : {jaunes} pixels sur 60");
        let [x, y] = ecran(&vue, [30.0, -15.0]);
        assert!(proche(pixel(&p, x, y), [255, 255, 255, 255], 2), "repere : {:?}", pixel(&p, x, y));
        let [x, y] = ecran(&vue, [0.0, 30.0]);
        assert!(pixel(&p, x, y)[1] > 200, "trait : {:?}", pixel(&p, x, y));
        let [x, y] = ecran(&vue, [-35.0, -20.0]);
        assert!(pixel(&p, x + 20.0, y)[2] > 150, "cercle a 20 px : {:?}", pixel(&p, x + 20.0, y));
        assert!(proche(pixel(&p, x, y), fond, 2), "son centre : {:?}", pixel(&p, x, y));

        // L'echelle en bas a gauche : 20 mm = 80 px a 4 px/mm, ses tics, son texte.
        let y = (300.0f32 - 12.0).floor();
        assert!(pixel(&p, 50.0, y)[0] > 200, "la regle : {:?}", pixel(&p, 50.0, y));
        assert!(pixel(&p, 92.0, y - 3.0)[0] > 150, "le tic de droite : {:?}", pixel(&p, 92.0, y - 3.0));
        assert!(proche(pixel(&p, 100.0, y), fond, 4), "la regle s'arrete a 80 px : {:?}", pixel(&p, 100.0, y));
        let texte = (40..64).flat_map(|x| (266..281).map(move |y| (x, y))).filter(|(x, y)| pixel(&p, *x as f32, *y as f32)[0] > 150).count();
        assert!(texte > 10, "le texte au-dessus : {texte} pixels clairs");
        vue.show_scale_bar(false);
        let p = rendre(&vue);
        assert!(proche(pixel(&p, 50.0, y), fond, 2), "sans echelle");
    }

    /// Le cas de Bool3D : un cadrage en attente, puis des formes larges,
    /// remplies et cernees. Tout est dessine, d'un bout a l'autre.
    #[test]
    fn cadrage_en_attente_puis_formes() {
        let mut vue = View2d::new();
        vue.fit_box([-50.0, -50.0], [50.0, 50.0]);
        let ovale: Vec<[f64; 2]> = (0..96).map(|k| {
            let a = k as f64 / 96.0 * std::f64::consts::TAU;
            [20.0 + 25.0 * a.cos(), 15.0 + 15.0 * a.sin()]
        }).collect();
        vue.set_shapes(vec![Shape { id: 1, contours: vec![ovale], fill: [1.0, 0.0, 0.0, 1.0], stroke: [1.0, 1.0, 0.0, 1.0], stroke_width: 2.5, ..Default::default() }]);
        let p = rendre(&vue);
        for x in [-2.0, 10.0, 20.0, 30.0, 42.0] {
            let [sx, sy] = vue.to_screen([x, 15.0], 400.0, 300.0);
            assert!(proche(pixel(&p, sx, sy), [255, 0, 0, 255], 2), "x = {x} mm : {:?}", pixel(&p, sx, sy));
        }
        let [sx, sy] = vue.to_screen([45.0, 15.0], 400.0, 300.0);
        assert!(pixel(&p, sx, sy)[1] > 200, "le contour au bout droit : {:?}", pixel(&p, sx, sy));
    }

    /// La vue ne commence pas au bord de la fenetre (un panneau a sa gauche,
    /// comme dans Bool3D) : formes et traits dessines jusqu'a son bord droit.
    #[test]
    fn vue_decalee_dans_la_fenetre() {
        let mut vue = View2d::new();
        vue.set_camera(Camera2d { center: [0.0, 0.0], scale: 4.0 });
        vue.set_shapes(vec![Shape { id: 1, contours: vec![vec![[-40.0, -20.0], [90.0, -20.0], [90.0, 20.0], [-40.0, 20.0]]], fill: [1.0, 0.0, 0.0, 1.0], stroke: [1.0, 1.0, 0.0, 1.0], stroke_width: 2.5, ..Default::default() }]);
        vue.set_overlay_lines(vec![OverlayLine { points: vec![[-40.0, 30.0], [90.0, 30.0]], color: [0.0, 1.0, 0.0, 1.0], width: 3.0, style: OverlayStyle::Dashed, ..Default::default() }]);
        let (decalage, l, h) = (320.0f32, 800.0f32, 300.0f32);
        let mut fenetre: Element<'_, Sortie2d> = iced::widget::row![iced::widget::Space::new().width(decalage), Programme2d::element(&vue)].into();
        let p = crate::testing::capture::rendre(&mut fenetre, (decalage + l) as u32, h as u32);
        if let Ok(d) = std::env::var("RUSTUI_CAPTURE") {
            p.save_png(std::path::Path::new(&d).join("vue2d_decalee.png")).ok();
        }
        for x in [-30.0, 0.0, 50.0, 80.0] {
            let [sx, sy] = vue.to_screen([x, 0.0], l, h);
            assert!(proche(pixel(&p, decalage + sx, sy), [255, 0, 0, 255], 2), "forme a x = {x} mm : {:?}", pixel(&p, decalage + sx, sy));
        }
        let verts = (0..l as u32).filter(|x| { let [_, sy] = vue.to_screen([0.0, 30.0], l, h); pixel(&p, decalage + *x as f32 + 0.5, sy)[1] > 200 && pixel(&p, decalage + *x as f32 + 0.5, sy)[0] < 100 }).max();
        let [fin, _] = vue.to_screen([90.0, 30.0], l, h);
        assert!(verts.is_some_and(|x| x as f32 > fin - 12.0), "le pointille va jusqu'a {fin} : dernier pixel vert {verts:?}");
    }

    /// Comme dans Bool3D : une fenetre, un decoupage arbre | vue | code.
    #[test]
    fn vue_dans_un_decoupage_de_fenetre() {
        use crate::{Direction, Window};
        struct Doc {
            plan: View2d,
        }
        let mut w: Window<Doc> = Window::new("essai", 1600.0, 950.0);
        let ecran = w.add_screen("plan");
        let decoupe = ecran.add_splitter(Direction::Horizontal, [2, 5, 3]);
        decoupe.add_panel(|_, p, _| { p.add_text("arbre"); });
        decoupe.add_panel(|_, p, d: &Doc| {
            p.set_padding(0);
            p.add_view2d(&d.plan, |d: &mut Doc| &mut d.plan, |_, _| {});
        });
        decoupe.add_panel(|_, p, _| { p.add_text("code"); });
        let mut plan = View2d::new();
        plan.fit_box([-50.0, -50.0], [50.0, 50.0]);
        plan.set_shapes(vec![Shape { id: 1, contours: vec![vec![[-5.0, 0.0], [45.0, 0.0], [45.0, 30.0], [-5.0, 30.0]]], fill: [1.0, 0.0, 0.0, 1.0], stroke: [1.0, 1.0, 0.0, 1.0], stroke_width: 2.5, ..Default::default() }]);
        plan.set_overlay_lines(vec![OverlayLine { points: vec![[0.0, 35.0], [40.0, 35.0]], color: [0.0, 1.0, 0.0, 1.0], width: 3.0, ..Default::default() }]);
        let moteur = crate::screens::Moteur::new(w, Doc { plan });
        let p = crate::testing::capture::rendre(&mut moteur.vue(), 1600, 950);
        if let Ok(d) = std::env::var("RUSTUI_CAPTURE") {
            p.save_png(std::path::Path::new(&d).join("vue2d_fenetre.png")).ok();
        }
        // La vue : sa place dans la fenetre, d'apres ses pixels rouges.
        let rouges: Vec<u32> = (0..1600).filter(|x| (0..950).any(|y| proche(pixel(&p, *x as f32, y as f32), [255, 0, 0, 255], 2))).collect();
        let (gauche, droite) = (*rouges.first().expect("forme dessinee"), *rouges.last().unwrap());
        // 50 mm de large, plus de 400 px a cette echelle : pas coupee.
        assert!(droite - gauche > 300, "forme de {gauche} a {droite}");
        // Le trait par-dessus et l'axe X, jusqu'au bord droit de la vue.
        let axe = (0..950).find(|y| pixel(&p, 1100.0, *y as f32)[0] > 150 && pixel(&p, 1100.0, *y as f32)[1] < 100);
        assert!(axe.is_some(), "l'axe X rouge pres du bord droit : {:?}", (470..480).map(|y| pixel(&p, 1100.0, y as f32)).collect::<Vec<_>>());
    }
}
