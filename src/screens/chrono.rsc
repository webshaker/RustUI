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

import { Stage, Timing, TimingKind } from "./Timing.rsc";
import { View3dTiming } from "./View3dTiming.rsc";

pub(crate) type RappelChrono = Rc<dyn Fn(&Timing)>;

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
    rappel: Option<RappelChrono>,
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
pub(crate) fn chrono_actif() -> bool {
    ACTIF.with(Cell::get)
}

/// Le rappel de la fenetre de ce fil (`None` : plus de mesure).
pub(crate) fn installer_chrono(rappel: Option<RappelChrono>) {
    ACTIF.with(|a| a.set(rappel.is_some()));
    ETAT.with(|e| *e.borrow_mut() = Etat { rappel, ..Etat::default() });
}

/// Rend les rapports termines au rappel, hors de l'emprunt de l'etat (le
/// rappel peut lire `actif`, voire en reinstaller un).
fn remettre(rapports: Vec<Timing>, rappel: Option<RappelChrono>) {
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
pub(crate) fn chrono_entree(evenement: &Event) {
    if !chrono_actif() {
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
pub(crate) fn chrono_action(debut: Instant, rang: Option<usize>, cause: &'static str) {
    if !chrono_actif() {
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
pub(crate) fn chrono_debut_vue() {
    if chrono_actif() {
        ETAT.with(|e| e.borrow_mut().noms.clear());
    }
}

/// La cible de l'action `rang` de l'affichage en cours (calculee seulement
/// pendant une mesure).
pub(crate) fn nommer_cible(rang: usize, nom: impl FnOnce() -> String) {
    if chrono_actif() {
        let nom = nom();
        ETAT.with(|e| e.borrow_mut().noms.insert(rang, nom));
    }
}

/// Le temps d'une etape de l'interface (`Moteur::vue`, `Pisteur::layout`).
pub(crate) fn chrono_etape(debut: Instant, s: Stage) {
    if !chrono_actif() {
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
pub(crate) fn chrono_debut_dessin() -> Option<Instant> {
    if !chrono_actif() {
        return None;
    }
    avec(|e, rapports| e.terminer_image_en_suspens(rapports));
    Some(Instant::now())
}

/// `Pisteur::draw` fini : sans View3d dessinee, l'image est prete.
pub(crate) fn chrono_fin_dessin(debut: Instant) {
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
pub(crate) fn chrono_vue3d_dessinee() {
    if chrono_actif() {
        ETAT.with(|e| {
            let mut e = e.borrow_mut();
            *e.attendues.get_or_insert(0) += 1;
        });
    }
}

/// La preparation d'une View3d (`id`) : son temps, son style, ses
/// preparations en cours, ses echantillons accumules.
#[cfg_attr(not(feature = "view3d"), allow(dead_code))]
pub(crate) fn chrono_vue3d_preparee(debut: Instant, id: u64, style: &dyn fmt::Debug, preparations: u32, echantillons: u32) {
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
pub(crate) fn chrono_vue3d_encodee(debut: Instant, id: u64, triangles: u64) {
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
        installer_chrono(Some(Rc::new(move |t: &Timing| r.borrow_mut().push(t.clone()))));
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
        let d = chrono_debut_dessin().unwrap();
        chrono_fin_dessin(d);
    }

    #[test]
    fn sans_rappel_rien() {
        installer_chrono(None);
        assert!(!chrono_actif());
        chrono_entree(&appui(mouse::Button::Left));
        assert!(chrono_debut_dessin().is_none());
        ETAT.with(|e| assert!(e.borrow().cycle.is_none()));
    }

    #[test]
    fn un_clic_sur_un_bouton() {
        let recus = ecouter();
        chrono_debut_vue();
        nommer_cible(3, || "bouton « Ouvrir »".into());
        chrono_entree(&souris(10.0, 10.0));
        chrono_entree(&appui(mouse::Button::Left));
        image(); // le bouton enfonce
        assert!(recus.borrow().is_empty(), "rien avant le relache");
        chrono_entree(&relache(mouse::Button::Left));
        let t = Instant::now();
        chrono_action(t, Some(3), "message");
        chrono_etape(Instant::now(), Stage::View);
        image();
        let r = recus.borrow();
        assert_eq!(r.len(), 1);
        let t = &r[0];
        assert_eq!((t.kind, t.input.as_str(), t.target.as_deref()), (TimingKind::Event, "clic gauche", Some("bouton « Ouvrir »")));
        assert_eq!(t.frames, 2);
        assert!(t.latency.is_some_and(|l| l <= t.duration), "latence depuis le relache, dans la duree");
        assert!(t.to_string().starts_with("clic gauche sur bouton « Ouvrir » : "), "{t}");
        installer_chrono(None);
    }

    #[test]
    fn un_glisser_est_un_geste() {
        let recus = ecouter();
        chrono_entree(&souris(100.0, 100.0));
        chrono_entree(&appui(mouse::Button::Middle));
        for k in 1..=5 {
            chrono_entree(&souris(100.0 + 4.0 * k as f32, 100.0));
            image();
        }
        assert!(recus.borrow().is_empty(), "un seul rapport, a la fin");
        chrono_entree(&relache(mouse::Button::Middle));
        image();
        let r = recus.borrow();
        assert_eq!(r.len(), 1);
        assert_eq!((r[0].kind, r[0].input.as_str(), r[0].frames), (TimingKind::Gesture, "glisser milieu", 6));
        assert!(r[0].worst_frame >= r[0].mean_frame || r[0].frames == 0);
        installer_chrono(None);
    }

    #[test]
    fn molette_par_geste_et_redessin_sans_entree() {
        let recus = ecouter();
        for _ in 0..3 {
            chrono_entree(&Event::Mouse(mouse::Event::WheelScrolled { delta: mouse::ScrollDelta::Lines { x: 0.0, y: 1.0 } }));
            image();
        }
        assert!(recus.borrow().is_empty(), "le geste dure tant que la molette tourne");
        // Une touche : la molette est finie, la touche fait son rapport a son image.
        chrono_entree(&Event::Keyboard(keyboard::Event::KeyPressed {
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
        installer_chrono(None);
    }

    #[test]
    fn image_prete_apres_l_encodage_des_vues_3d() {
        let recus = ecouter();
        chrono_entree(&appui(mouse::Button::Left));
        chrono_entree(&relache(mouse::Button::Left));
        let d = chrono_debut_dessin().unwrap();
        chrono_vue3d_dessinee();
        chrono_vue3d_dessinee();
        chrono_fin_dessin(d);
        for id in [7, 8] {
            chrono_vue3d_preparee(Instant::now(), id, &"Shaded", 2, 0);
        }
        chrono_vue3d_encodee(Instant::now(), 7, 100);
        assert!(recus.borrow().is_empty(), "une vue reste a encoder");
        chrono_vue3d_encodee(Instant::now(), 8, 4_600_000);
        let r = recus.borrow();
        assert_eq!(r.len(), 1);
        let v: Vec<_> = r[0].views3d.iter().map(|v| (v.style.as_str(), v.triangles, v.pending_preparations)).collect();
        assert_eq!(v, [("\"Shaded\"", 100, 2), ("\"Shaded\"", 4_600_000, 2)]);
        installer_chrono(None);
    }

    #[test]
    fn encodage_jamais_vu_l_image_est_prete_au_prochain_evenement() {
        let recus = ecouter();
        chrono_entree(&appui(mouse::Button::Left));
        chrono_entree(&relache(mouse::Button::Left));
        let d = chrono_debut_dessin().unwrap();
        chrono_vue3d_dessinee();
        chrono_fin_dessin(d);
        assert!(recus.borrow().is_empty());
        chrono_entree(&souris(1.0, 1.0));
        assert_eq!(recus.borrow().len(), 1);
        assert_eq!(recus.borrow()[0].frames, 1);
        installer_chrono(None);
    }
}
