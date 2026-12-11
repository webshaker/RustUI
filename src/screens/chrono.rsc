//! Le chronometre de l'interface (`Window::on_timing`) : pour chaque entree
//! (clic, touche, molette, glisser) ou image sans entree, le temps de chaque
//! etape jusqu'a l'image, remis a l'application par un rappel.
//!
//! Sans rappel, chaque point de mesure ne lit qu'un booleen du fil.
//!
//! Le deroulement d'un tour d'iced : les evenements traversent les widgets
//! (`Pisteur`, a la racine, les voit d'abord), les messages passent par
//! `Moteur::mise_a_jour`, puis `Moteur::vue` reconstruit l'interface, mise
//! en page (`Pisteur::layout`), dessinee (`Pisteur::draw`) ; enfin le
//! compositeur prepare puis encode les primitives des View3d, avant de
//! soumettre l'image a la carte graphique. L'image est comptee prete a la
//! fin de l'encodage de la derniere View3d dessinee (ou a la fin du dessin
//! s'il n'y en a pas).

use std::cell::{Cell, RefCell};
use std::fmt;
use std::rc::Rc;
use std::time::{Duration, Instant};

use iced::{Event, Point, keyboard, mouse};

/// Ce qui a lance la mesure.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TimingKind {
    /// Une entree ponctuelle (clic, touche) ou un message sans entree
    /// (minuterie, dialogue de fichier) : jusqu'a la premiere image qui suit
    /// son action.
    Event,
    /// Un mouvement continu : glisser (bouton tenu), suite de crans de
    /// molette (moins de 300 ms entre deux). Un seul rapport pour tout le
    /// geste, a sa fin.
    Gesture,
    /// Une image sans entree ni message : redessin demande par un widget
    /// (survol, lancer de rayons qui s'accumule, pieces preparees qui
    /// arrivent).
    Frame,
}

/// Une etape du traitement.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Stage {
    /// Les actions de l'application (les closures appelees, `around_actions` compris).
    Update,
    /// La construction de la vue (les remplissages des panneaux).
    View,
    /// La mise en page de l'arbre des widgets.
    Layout,
    /// Le dessin de l'arbre des widgets (enregistrement des primitives).
    Draw,
    /// La preparation des View3d (envoi des maillages et des matrices, lancer de rayons).
    Prepare3d,
    /// L'encodage des passes des View3d.
    Render3d,
    /// Le reste : attente de la carte graphique et de la presentation,
    /// systeme, temps entre deux evenements pendant un geste.
    Other,
}

impl fmt::Display for Stage {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Stage::Update => "action",
            Stage::View => "vue",
            Stage::Layout => "mise en page",
            Stage::Draw => "dessin",
            Stage::Prepare3d => "preparation 3D",
            Stage::Render3d => "encodage 3D",
            Stage::Other => "reste (GPU, presentation, attente)",
        })
    }
}

/// Une View3d dessinee pendant la mesure (temps additionnes sur les images).
#[derive(Debug, Clone, Default, PartialEq)]
pub struct View3dTiming {
    /// Son style de rendu a la derniere image (`Shaded`, `RayTraced`...).
    pub style: String,
    /// Temps CPU de preparation (`prepare` : maillages, matrices, lancer de
    /// rayons), sur toutes les images.
    pub prepare: Duration,
    /// Temps CPU d'encodage de ses passes, sur toutes les images.
    pub render: Duration,
    /// Triangles dessines a la derniere image (ombres comprises).
    pub triangles: u64,
    /// Les preparations de pieces en cours hors du fil de l'interface, au plus.
    pub pending_preparations: u32,
    /// Lancer de rayons : echantillons par pixel accumules a la derniere image.
    pub raytrace_samples: u32,
}

/// Le rapport de temps d'une entree, d'un geste ou d'une image
/// (`Window::on_timing`). Les temps d'etape sont additionnes sur toutes les
/// images de la mesure.
#[derive(Debug, Clone, PartialEq)]
pub struct Timing {
    pub kind: TimingKind,
    /// L'entree : « clic gauche », « touche F5 », « glisser milieu »,
    /// « molette » ; sans entree : « minuterie », « fichier », « message »,
    /// « redessin ».
    pub input: String,
    /// Ce que l'action visait, si connu : « bouton « Ouvrir » », « menu
    /// « Enregistrer » », « onglet « a.bool3d » », « vue 3D »...
    pub target: Option<String>,
    /// De la premiere entree (ou du debut du travail) a la derniere image.
    pub duration: Duration,
    /// De l'entree qui a lance l'action (ou de la premiere entree) a la
    /// premiere image qui suit ; `None` sans entree ou sans image.
    pub latency: Option<Duration>,
    /// Les images dessinees.
    pub frames: u32,
    /// `duration / frames`.
    pub mean_frame: Duration,
    /// Le plus long intervalle entre deux images (la premiere : depuis le debut).
    pub worst_frame: Duration,
    pub update: Duration,
    pub view: Duration,
    pub layout: Duration,
    pub draw: Duration,
    /// Chaque View3d dessinee, dans l'ordre de son premier dessin.
    pub views3d: Vec<View3dTiming>,
}

impl Timing {
    /// Le temps d'une etape (`Other` : `duration` moins les etapes mesurees).
    pub fn stage(&self, s: Stage) -> Duration {
        let somme = |f: fn(&View3dTiming) -> Duration| self.views3d.iter().map(f).sum::<Duration>();
        match s {
            Stage::Update => self.update,
            Stage::View => self.view,
            Stage::Layout => self.layout,
            Stage::Draw => self.draw,
            Stage::Prepare3d => somme(|v| v.prepare),
            Stage::Render3d => somme(|v| v.render),
            Stage::Other => {
                let mesure: Duration = [Stage::Update, Stage::View, Stage::Layout, Stage::Draw, Stage::Prepare3d, Stage::Render3d].iter().map(|s| self.stage(*s)).sum();
                self.duration.saturating_sub(mesure)
            }
        }
    }

    /// L'etape la plus longue.
    pub fn dominant(&self) -> Stage {
        const TOUTES: [Stage; 7] = [Stage::Update, Stage::View, Stage::Layout, Stage::Draw, Stage::Prepare3d, Stage::Render3d, Stage::Other];
        TOUTES.into_iter().max_by_key(|s| self.stage(*s)).unwrap_or(Stage::Other)
    }
}

/// Une ligne de journal : « clic gauche sur bouton « Ouvrir » : 182.0 ms,
/// latence 35.2 ms, 2 images (moy. 91.0, pire 120.3 ms) ; action 20.1,
/// vue 5.0, ... ; domine : preparation 3D ».
impl fmt::Display for Timing {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let ms = |d: Duration| d.as_secs_f64() * 1000.0;
        write!(f, "{}", self.input)?;
        if let Some(c) = &self.target {
            write!(f, " sur {c}")?;
        }
        write!(f, " : {:.1} ms", ms(self.duration))?;
        if let Some(l) = self.latency {
            write!(f, ", latence {:.1} ms", ms(l))?;
        }
        write!(f, ", {} image{}", self.frames, if self.frames > 1 { "s" } else { "" })?;
        if self.frames > 1 {
            write!(f, " (moy. {:.1}, pire {:.1} ms)", ms(self.mean_frame), ms(self.worst_frame))?;
        }
        write!(f, " ; action {:.1}, vue {:.1}, mise en page {:.1}, dessin {:.1}", ms(self.update), ms(self.view), ms(self.layout), ms(self.draw))?;
        for v in &self.views3d {
            write!(f, " ; 3D {} : preparation {:.1}, encodage {:.1}, {} triangles", v.style, ms(v.prepare), ms(v.render), v.triangles)?;
            if v.pending_preparations > 0 {
                write!(f, ", {} preparations en cours", v.pending_preparations)?;
            }
            if v.raytrace_samples > 0 {
                write!(f, ", {} echantillons", v.raytrace_samples)?;
            }
        }
        write!(f, " ; reste {:.1} ; domine : {}", ms(self.stage(Stage::Other)), self.dominant())
    }
}

pub(crate) type Rappel = Rc<dyn Fn(&Timing)>;

/// Un deplacement de moins que cela, bouton tenu, reste un clic.
const SEUIL_GLISSER: f32 = 3.0;
/// Deux crans de molette plus espaces que cela font deux gestes.
const PAUSE_MOLETTE: Duration = Duration::from_millis(300);

/// Quand une mesure s'arrete.
#[derive(Debug, Clone, Copy, PartialEq)]
enum Fin {
    /// A la premiere image prete.
    Image,
    /// Le bouton n'est pas encore relache (clic ou glisser).
    Relache,
    /// Molette : a la prochaine entree d'un autre genre, ou apres une pause.
    Molette(Instant),
}

/// Une mesure en cours.
struct Cycle {
    genre: TimingKind,
    entree: String,
    cible: Option<String>,
    debut: Instant,
    fin: Fin,
    /// L'entree qui a lance la premiere action (sinon la premiere entree).
    declencheur: Option<Instant>,
    action: bool,
    latence: Option<Duration>,
    update: Duration,
    view: Duration,
    layout: Duration,
    draw: Duration,
    vues: Vec<(u64, View3dTiming)>,
    images: u32,
    derniere_image: Option<Instant>,
    pire: Duration,
    /// Le dernier instant de travail (sans image : la fin de la mesure).
    dernier: Instant,
}

impl Cycle {
    fn new(genre: TimingKind, entree: String, debut: Instant, fin: Fin, declencheur: Option<Instant>) -> Self {
        Cycle {
            genre, entree, cible: None, debut, fin, declencheur, action: false, latence: None,
            update: Duration::ZERO, view: Duration::ZERO, layout: Duration::ZERO, draw: Duration::ZERO,
            vues: vec![], images: 0, derniere_image: None, pire: Duration::ZERO, dernier: debut,
        }
    }

    /// Rien n'a ete fait : pas de rapport.
    fn vide(&self) -> bool {
        self.images == 0 && !self.action && self.view.is_zero() && self.layout.is_zero() && self.draw.is_zero()
    }

    fn rapport(self) -> Timing {
        let fin = self.derniere_image.unwrap_or(self.dernier);
        let duration = fin.saturating_duration_since(self.debut);
        Timing {
            kind: self.genre,
            input: self.entree,
            target: self.cible,
            duration,
            latency: self.latence,
            frames: self.images,
            mean_frame: if self.images > 0 { duration / self.images } else { Duration::ZERO },
            worst_frame: self.pire,
            update: self.update,
            view: self.view,
            layout: self.layout,
            draw: self.draw,
            views3d: self.vues.into_iter().map(|(_, v)| v).collect(),
        }
    }
}

#[derive(Default)]
struct Etat {
    rappel: Option<Rappel>,
    cycle: Option<Cycle>,
    /// Le dernier evenement d'entree (le declencheur d'une action).
    derniere_entree: Option<Instant>,
    /// Bouton tenu : lequel, ou il a ete appuye, deja deplace.
    bouton: Option<(mouse::Button, Point, bool)>,
    /// Une image dessinee dont des View3d n'ont pas encore ete encodees : combien.
    attendues: Option<u32>,
    /// La fin du dernier travail de l'image en cours (dessin, encodage).
    fin_image: Option<Instant>,
    /// Les cibles des actions de l'affichage en cours, par rang d'action.
    noms: std::collections::HashMap<usize, String>,
}

thread_local! {
    static ACTIF: Cell<bool> = const { Cell::new(false) };
    static ETAT: RefCell<Etat> = RefCell::new(Etat::default());
}

/// Une mesure est demandee (`Window::on_timing`) : la seule lecture faite
/// sans rappel.
#[inline]
pub(crate) fn actif() -> bool {
    ACTIF.with(Cell::get)
}

/// Le rappel de la fenetre de ce fil (`None` : plus de mesure).
pub(crate) fn installer(rappel: Option<Rappel>) {
    ACTIF.with(|a| a.set(rappel.is_some()));
    ETAT.with(|e| *e.borrow_mut() = Etat { rappel, ..Etat::default() });
}

/// Rend les rapports termines au rappel, hors de l'emprunt de l'etat (le
/// rappel peut lire `actif`, voire en reinstaller un).
fn remettre(rapports: Vec<Timing>, rappel: Option<Rappel>) {
    if let Some(r) = rappel {
        for t in &rapports {
            r(t);
        }
    }
}

fn avec<R>(f: impl FnOnce(&mut Etat, &mut Vec<Timing>) -> R) -> R {
    let mut rapports = vec![];
    let (r, rappel) = ETAT.with(|e| {
        let mut e = e.borrow_mut();
        let r = f(&mut e, &mut rapports);
        (r, if rapports.is_empty() { None } else { e.rappel.clone() })
    });
    remettre(rapports, rappel);
    r
}

impl Etat {
    /// Termine la mesure en cours (sans rapport si rien n'a ete fait).
    fn clore(&mut self, rapports: &mut Vec<Timing>) {
        self.terminer_image_en_suspens(rapports);
        if let Some(c) = self.cycle.take()
            && !c.vide()
        {
            rapports.push(c.rapport());
        }
    }

    /// Une image dessinee dont l'encodage n'a pas ete vu (View3d hors de
    /// l'ecran, rendu logiciel) : prete a la fin du dernier travail vu.
    fn terminer_image_en_suspens(&mut self, rapports: &mut Vec<Timing>) {
        if self.attendues.is_some()
            && let Some(t) = self.fin_image
        {
            self.image_prete(t, rapports);
        }
    }

    /// La mesure en cours ; sans elle, une image sans entree commence.
    fn cycle(&mut self, maintenant: Instant) -> &mut Cycle {
        self.cycle.get_or_insert_with(|| Cycle::new(TimingKind::Frame, "redessin".into(), maintenant, Fin::Image, None))
    }

    fn image_prete(&mut self, t: Instant, rapports: &mut Vec<Timing>) {
        self.attendues = None;
        self.fin_image = None;
        let Some(c) = self.cycle.as_mut() else { return };
        c.images += 1;
        c.pire = c.pire.max(t.saturating_duration_since(c.derniere_image.unwrap_or(c.debut)));
        c.derniere_image = Some(t);
        c.dernier = t;
        if c.latence.is_none() && let Some(d) = c.declencheur {
            c.latence = Some(t.saturating_duration_since(d));
        }
        if c.fin == Fin::Image
            && let Some(c) = self.cycle.take()
        {
            rapports.push(c.rapport());
        }
    }

    /// Une nouvelle mesure commence par une entree.
    fn commencer(&mut self, genre: TimingKind, entree: String, t: Instant, fin: Fin, rapports: &mut Vec<Timing>) {
        self.clore(rapports);
        self.cycle = Some(Cycle::new(genre, entree, t, fin, Some(t)));
    }
}

fn nom_bouton(b: mouse::Button) -> String {
    match b {
        mouse::Button::Left => "gauche".into(),
        mouse::Button::Right => "droit".into(),
        mouse::Button::Middle => "milieu".into(),
        mouse::Button::Back => "precedent".into(),
        mouse::Button::Forward => "suivant".into(),
        mouse::Button::Other(n) => format!("{n}"),
    }
}

fn nom_touche(k: &keyboard::Key, m: keyboard::Modifiers) -> String {
    let mut s = String::new();
    for (actif, nom) in [(m.control(), "Ctrl+"), (m.alt(), "Alt+"), (m.shift(), "Maj+"), (m.logo(), "Logo+")] {
        if actif {
            s.push_str(nom);
        }
    }
    match k {
        keyboard::Key::Named(n) => s.push_str(&format!("{n:?}")),
        keyboard::Key::Character(c) => s.push_str(&c.to_uppercase()),
        keyboard::Key::Unidentified => s.push('?'),
    }
    s
}

/// `Pisteur::update`, avant les widgets : les entrees.
pub(crate) fn entree(evenement: &Event) {
    if !actif() {
        return;
    }
    let t = Instant::now();
    avec(|e, rapports| {
        // Une image dont l'encodage n'est pas venu : prete maintenant.
        e.terminer_image_en_suspens(rapports);
        match evenement {
            Event::Mouse(mouse::Event::ButtonPressed(b)) => {
                e.derniere_entree = Some(t);
                e.commencer(TimingKind::Event, format!("clic {}", nom_bouton(*b)), t, Fin::Relache, rapports);
                e.bouton = Some((*b, POSITION.with(Cell::get), false));
            }
            Event::Mouse(mouse::Event::CursorMoved { position }) => {
                match &mut e.bouton {
                    Some((b, depart, bouge)) => {
                        if !*bouge && position.distance(*depart) > SEUIL_GLISSER {
                            *bouge = true;
                            let b = *b;
                            if let Some(c) = e.cycle.as_mut()
                                && c.fin == Fin::Relache
                            {
                                c.genre = TimingKind::Gesture;
                                c.entree = format!("glisser {}", nom_bouton(b));
                            }
                        }
                        if *bouge {
                            e.derniere_entree = Some(t);
                        }
                    }
                    None => {
                        let fini = match e.cycle.as_ref() {
                            // Une touche sans effet (ni action ni image) : finie.
                            Some(c) if c.fin == Fin::Image => c.genre != TimingKind::Frame && !c.action && c.images == 0,
                            // La molette s'est arretee.
                            Some(Cycle { fin: Fin::Molette(derniere), .. }) => t.saturating_duration_since(*derniere) > PAUSE_MOLETTE,
                            _ => false,
                        };
                        if fini {
                            e.clore(rapports);
                        }
                    }
                }
                POSITION.with(|p| p.set(*position));
            }
            Event::Mouse(mouse::Event::ButtonReleased(b)) => {
                e.derniere_entree = Some(t);
                if e.bouton.is_some_and(|(tenu, _, _)| tenu == *b) {
                    e.bouton = None;
                }
                match e.cycle.as_mut() {
                    Some(c) if c.fin == Fin::Relache => c.fin = Fin::Image,
                    _ => e.commencer(TimingKind::Event, format!("relache {}", nom_bouton(*b)), t, Fin::Image, rapports),
                }
            }
            Event::Mouse(mouse::Event::WheelScrolled { .. }) => {
                e.derniere_entree = Some(t);
                match e.cycle.as_mut() {
                    Some(c) if matches!(c.fin, Fin::Molette(d) if t.saturating_duration_since(d) <= PAUSE_MOLETTE) => c.fin = Fin::Molette(t),
                    // Molette pendant un glisser : du meme geste.
                    Some(c) if c.fin == Fin::Relache => {}
                    _ => e.commencer(TimingKind::Gesture, "molette".into(), t, Fin::Molette(t), rapports),
                }
            }
            Event::Keyboard(keyboard::Event::KeyPressed { key, modifiers, .. }) => {
                e.derniere_entree = Some(t);
                if e.cycle.as_ref().is_some_and(|c| c.fin == Fin::Relache) {
                    // Une touche pendant un glisser (Maj, Ctrl) : du meme geste.
                    return;
                }
                e.commencer(TimingKind::Event, format!("touche {}", nom_touche(key, *modifiers)), t, Fin::Image, rapports);
            }
            _ => {}
        }
    });
}

thread_local! {
    /// La derniere position de la souris (le point de depart d'un glisser).
    static POSITION: Cell<Point> = const { Cell::new(Point::ORIGIN) };
}

/// `Moteur::mise_a_jour` : une action (`rang` : celui de l'action, pour
/// nommer sa cible ; `cause` : l'entree d'une mesure sans entree).
pub(crate) fn action(debut: Instant, rang: Option<usize>, cause: &'static str) {
    if !actif() {
        return;
    }
    let fin = Instant::now();
    avec(|e, _| {
        let nom = rang.and_then(|i| e.noms.get(&i).cloned());
        let derniere = e.derniere_entree;
        let c = e.cycle.get_or_insert_with(|| Cycle::new(TimingKind::Event, cause.into(), debut, Fin::Image, None));
        if !c.action {
            c.action = true;
            if let Some(d) = derniere.filter(|d| *d >= c.debut) {
                c.declencheur = Some(d);
            }
        }
        if c.cible.is_none() {
            c.cible = nom;
        }
        c.update += fin.saturating_duration_since(debut);
        c.dernier = fin;
    });
}

/// `Moteur::vue` commence : les noms de l'affichage precedent ne servent plus.
pub(crate) fn debut_vue() {
    if actif() {
        ETAT.with(|e| e.borrow_mut().noms.clear());
    }
}

/// La cible de l'action `rang` de l'affichage en cours (calculee seulement
/// pendant une mesure).
pub(crate) fn nommer(rang: usize, nom: impl FnOnce() -> String) {
    if actif() {
        let nom = nom();
        ETAT.with(|e| e.borrow_mut().noms.insert(rang, nom));
    }
}

/// Le temps d'une etape de l'interface (`Moteur::vue`, `Pisteur::layout`).
pub(crate) fn etape(debut: Instant, s: Stage) {
    if !actif() {
        return;
    }
    let fin = Instant::now();
    avec(|e, _| {
        let c = e.cycle(debut);
        let d = fin.saturating_duration_since(debut);
        match s {
            Stage::View => c.view += d,
            Stage::Layout => c.layout += d,
            _ => {}
        }
        c.dernier = fin;
    });
}

/// `Pisteur::draw` commence : une image en suspens est prete.
pub(crate) fn debut_dessin() -> Option<Instant> {
    if !actif() {
        return None;
    }
    avec(|e, rapports| e.terminer_image_en_suspens(rapports));
    Some(Instant::now())
}

/// `Pisteur::draw` fini : sans View3d dessinee, l'image est prete.
pub(crate) fn fin_dessin(debut: Instant) {
    let fin = Instant::now();
    avec(|e, rapports| {
        let c = e.cycle(debut);
        c.draw += fin.saturating_duration_since(debut);
        c.dernier = fin;
        e.fin_image = Some(fin);
        match e.attendues {
            Some(n) if n > 0 => {}
            _ => e.image_prete(fin, rapports),
        }
    });
}

/// Une View3d est dessinee (sa primitive sera preparee puis encodee).
#[cfg_attr(not(feature = "view3d"), allow(dead_code))]
pub(crate) fn vue3d_dessinee() {
    if actif() {
        ETAT.with(|e| {
            let mut e = e.borrow_mut();
            *e.attendues.get_or_insert(0) += 1;
        });
    }
}

/// La preparation d'une View3d (`id`) : son temps, son style, ses
/// preparations en cours, ses echantillons accumules.
#[cfg_attr(not(feature = "view3d"), allow(dead_code))]
pub(crate) fn vue3d_preparee(debut: Instant, id: u64, style: &dyn fmt::Debug, preparations: u32, echantillons: u32) {
    let fin = Instant::now();
    avec(|e, _| {
        let c = e.cycle(debut);
        let v = vue3d(c, id);
        v.prepare += fin.saturating_duration_since(debut);
        v.style = format!("{style:?}");
        v.pending_preparations = v.pending_preparations.max(preparations);
        v.raytrace_samples = echantillons;
        c.dernier = fin;
        e.fin_image = Some(fin);
    });
}

/// L'encodage d'une View3d (`triangles` dessines) ; la derniere attendue
/// rend l'image prete.
#[cfg_attr(not(feature = "view3d"), allow(dead_code))]
pub(crate) fn vue3d_encodee(debut: Instant, id: u64, triangles: u64) {
    let fin = Instant::now();
    avec(|e, rapports| {
        let c = e.cycle(debut);
        let v = vue3d(c, id);
        v.render += fin.saturating_duration_since(debut);
        v.triangles = triangles;
        c.dernier = fin;
        e.fin_image = Some(fin);
        if let Some(n) = &mut e.attendues {
            *n = n.saturating_sub(1);
            if *n == 0 {
                e.image_prete(fin, rapports);
            }
        }
    });
}

#[cfg_attr(not(feature = "view3d"), allow(dead_code))]
fn vue3d(c: &mut Cycle, id: u64) -> &mut View3dTiming {
    match c.vues.iter().position(|(i, _)| *i == id) {
        Some(k) => &mut c.vues[k].1,
        None => {
            c.vues.push((id, View3dTiming::default()));
            &mut c.vues.last_mut().unwrap().1
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Installe un rappel qui garde les rapports.
    fn ecouter() -> Rc<RefCell<Vec<Timing>>> {
        let recus = Rc::new(RefCell::new(vec![]));
        let r = recus.clone();
        installer(Some(Rc::new(move |t: &Timing| r.borrow_mut().push(t.clone()))));
        recus
    }

    fn appui(b: mouse::Button) -> Event {
        Event::Mouse(mouse::Event::ButtonPressed(b))
    }

    fn relache(b: mouse::Button) -> Event {
        Event::Mouse(mouse::Event::ButtonReleased(b))
    }

    fn souris(x: f32, y: f32) -> Event {
        Event::Mouse(mouse::Event::CursorMoved { position: Point::new(x, y) })
    }

    /// Une image sans View3d.
    fn image() {
        let d = debut_dessin().unwrap();
        fin_dessin(d);
    }

    #[test]
    fn sans_rappel_rien() {
        installer(None);
        assert!(!actif());
        entree(&appui(mouse::Button::Left));
        assert!(debut_dessin().is_none());
        ETAT.with(|e| assert!(e.borrow().cycle.is_none()));
    }

    #[test]
    fn un_clic_sur_un_bouton() {
        let recus = ecouter();
        debut_vue();
        nommer(3, || "bouton « Ouvrir »".into());
        entree(&souris(10.0, 10.0));
        entree(&appui(mouse::Button::Left));
        image(); // le bouton enfonce
        assert!(recus.borrow().is_empty(), "rien avant le relache");
        entree(&relache(mouse::Button::Left));
        let t = Instant::now();
        action(t, Some(3), "message");
        etape(Instant::now(), Stage::View);
        image();
        let r = recus.borrow();
        assert_eq!(r.len(), 1);
        let t = &r[0];
        assert_eq!((t.kind, t.input.as_str(), t.target.as_deref()), (TimingKind::Event, "clic gauche", Some("bouton « Ouvrir »")));
        assert_eq!(t.frames, 2);
        assert!(t.latency.is_some_and(|l| l <= t.duration), "latence depuis le relache, dans la duree");
        assert!(t.to_string().starts_with("clic gauche sur bouton « Ouvrir » : "), "{t}");
        installer(None);
    }

    #[test]
    fn un_glisser_est_un_geste() {
        let recus = ecouter();
        entree(&souris(100.0, 100.0));
        entree(&appui(mouse::Button::Middle));
        for k in 1..=5 {
            entree(&souris(100.0 + 4.0 * k as f32, 100.0));
            image();
        }
        assert!(recus.borrow().is_empty(), "un seul rapport, a la fin");
        entree(&relache(mouse::Button::Middle));
        image();
        let r = recus.borrow();
        assert_eq!(r.len(), 1);
        assert_eq!((r[0].kind, r[0].input.as_str(), r[0].frames), (TimingKind::Gesture, "glisser milieu", 6));
        assert!(r[0].worst_frame >= r[0].mean_frame || r[0].frames == 0);
        installer(None);
    }

    #[test]
    fn molette_par_geste_et_redessin_sans_entree() {
        let recus = ecouter();
        for _ in 0..3 {
            entree(&Event::Mouse(mouse::Event::WheelScrolled { delta: mouse::ScrollDelta::Lines { x: 0.0, y: 1.0 } }));
            image();
        }
        assert!(recus.borrow().is_empty(), "le geste dure tant que la molette tourne");
        // Une touche : la molette est finie, la touche fait son rapport a son image.
        entree(&Event::Keyboard(keyboard::Event::KeyPressed {
            key: keyboard::Key::Named(keyboard::key::Named::F5),
            modified_key: keyboard::Key::Named(keyboard::key::Named::F5),
            physical_key: keyboard::key::Physical::Unidentified(keyboard::key::NativeCode::Unidentified),
            location: keyboard::Location::Standard,
            modifiers: keyboard::Modifiers::CTRL,
            text: None,
            repeat: false,
        }));
        image();
        // Une image sans entree : un redessin.
        image();
        let r = recus.borrow();
        let vus: Vec<_> = r.iter().map(|t| (t.kind, t.input.as_str(), t.frames)).collect();
        assert_eq!(vus, [(TimingKind::Gesture, "molette", 3), (TimingKind::Event, "touche Ctrl+F5", 1), (TimingKind::Frame, "redessin", 1)]);
        installer(None);
    }

    #[test]
    fn image_prete_apres_l_encodage_des_vues_3d() {
        let recus = ecouter();
        entree(&appui(mouse::Button::Left));
        entree(&relache(mouse::Button::Left));
        let d = debut_dessin().unwrap();
        vue3d_dessinee();
        vue3d_dessinee();
        fin_dessin(d);
        for id in [7, 8] {
            vue3d_preparee(Instant::now(), id, &"Shaded", 2, 0);
        }
        vue3d_encodee(Instant::now(), 7, 100);
        assert!(recus.borrow().is_empty(), "une vue reste a encoder");
        vue3d_encodee(Instant::now(), 8, 4_600_000);
        let r = recus.borrow();
        assert_eq!(r.len(), 1);
        let v: Vec<_> = r[0].views3d.iter().map(|v| (v.style.as_str(), v.triangles, v.pending_preparations)).collect();
        assert_eq!(v, [("\"Shaded\"", 100, 2), ("\"Shaded\"", 4_600_000, 2)]);
        installer(None);
    }

    #[test]
    fn encodage_jamais_vu_l_image_est_prete_au_prochain_evenement() {
        let recus = ecouter();
        entree(&appui(mouse::Button::Left));
        entree(&relache(mouse::Button::Left));
        let d = debut_dessin().unwrap();
        vue3d_dessinee();
        fin_dessin(d);
        assert!(recus.borrow().is_empty());
        entree(&souris(1.0, 1.0));
        assert_eq!(recus.borrow().len(), 1);
        assert_eq!(recus.borrow()[0].frames, 1);
        installer(None);
    }

    #[test]
    fn etape_dominante() {
        let mut t = Timing {
            kind: TimingKind::Event, input: "x".into(), target: None, duration: Duration::from_millis(100), latency: None, frames: 1,
            mean_frame: Duration::ZERO, worst_frame: Duration::ZERO, update: Duration::from_millis(10), view: Duration::from_millis(5),
            layout: Duration::ZERO, draw: Duration::ZERO, views3d: vec![View3dTiming { prepare: Duration::from_millis(60), ..Default::default() }],
        };
        assert_eq!((t.dominant(), t.stage(Stage::Other)), (Stage::Prepare3d, Duration::from_millis(25)));
        t.views3d.clear();
        assert_eq!(t.dominant(), Stage::Other);
    }
}
