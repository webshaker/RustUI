//! `OngletsDocuments` : la barre d'onglets de `Tabs::closable`, facon
//! navigateur. Un onglet par document, chacun de la largeur de son titre
//! (`LARGEUR_MAX` au plus) ; quand ils ne tiennent pas, les plus larges
//! retrecissent d'abord, jusqu'a la meme largeur pour tous, et leur titre
//! est coupe par « … » ; jamais sous `LARGEUR_MIN` (au-dela, la barre est
//! coupee a droite). Une croix ferme l'onglet ; un onglet modifie montre un
//! point a sa place tant qu'il n'est pas survole. Sous `SEUIL_CROIX`, seul
//! l'onglet actif garde sa croix.
//!
//! Le widget dessine tout lui-meme (cadres, titres, croix) : le survol d'un
//! onglet change ce qu'affiche sa croix, ce qu'un bouton iced ne sait pas
//! faire. Meme allure que la barre de `Tabs` : intercalaires de classeur.

use std::cell::{Cell, RefCell};
use std::rc::Rc;

use iced::advanced::layout::{self, Layout};
use iced::advanced::text::{self as atext, Paragraph as _, Renderer as _};
use iced::advanced::widget::{Tree, tree};
use iced::advanced::{Clipboard, Renderer as _, Shell, Widget, renderer};
use iced::border::Radius;
use iced::{Border, Color, Element, Event, Font, Length, Pixels, Point, Rectangle, Renderer, Size, Theme, Vector, alignment, mouse};

use crate::colors::{TEXT, TEXT_MUTED, TEXT_SECONDARY};
import { Msg } from "./Panel.rsc";
import { TexteCoupe } from "./TexteCoupe.rsc";
import { FEUILLE, DOS, DOS_SURVOL, TRAIT } from "./Tabs.rsc";

type Paragraphe = <Renderer as atext::Renderer>::Paragraph;

/// Un onglet de document.
pub(crate) struct Onglet {
    pub(crate) titre: String,
    /// `None` : grise ; l'actif a `Msg::Rien`.
    pub(crate) choisir: Option<Msg>,
    /// `None` : pas de croix.
    pub(crate) fermer: Option<Msg>,
    pub(crate) actif: bool,
    pub(crate) modifie: bool,
}

/// Ce que la barre partage avec sa bulle : l'onglet survole, et les titres coupes.
#[derive(Default)]
pub(crate) struct Partage {
    pub(crate) survol: Option<usize>,
    pub(crate) coupes: Vec<bool>,
}

/// Largeur d'un onglet au plus (titre long), et au moins (barre trop pleine).
pub(crate) const LARGEUR_MAX: f32 = 200.0;
pub(crate) const LARGEUR_MIN: f32 = 40.0;
/// Sous cette largeur, un onglet inactif n'a plus de croix.
pub(crate) const SEUIL_CROIX: f32 = 60.0;
/// Hauteur de la barre (l'onglet actif) et d'un onglet inactif.
pub(crate) const HAUTEUR: f32 = 30.0;
const HAUTEUR_DOS: f32 = 27.0;
/// Le bord de la feuille avant le premier onglet, et entre deux onglets.
const MARGE: f32 = 8.0;
const ECART: f32 = 3.0;
/// Dans un onglet : le cadre, la marge avant le titre, l'ecart titre-croix,
/// la croix (un carre), la marge apres elle.
const CADRE: f32 = 1.0;
const AVANT: f32 = 12.0;
const ENTRE: f32 = 4.0;
const CROIX: f32 = 16.0;
const APRES: f32 = 6.0;
/// Le titre en dessous de cette place n'est plus montre.
const TITRE_MIN: f32 = 10.0;
const TAILLE_TITRE: f32 = 13.0;
/// Le titre d'un document modifie (`Tabs::modified`) : le rouge de la
/// palette, lisible sur la feuille comme sur le dos des onglets ; plus clair
/// au survol ; sombre pour un onglet grise.
const MODIFIE: Color = crate::colors::RED;
const MODIFIE_SURVOL: Color = Color::from_rgb(1.0, 0.52, 0.52);
const MODIFIE_GRISE: Color = Color::from_rgb(0.55, 0.28, 0.28);
const LIGNE: f32 = 17.0;

/// Les largeurs des onglets, en pixels entiers : chacun `naturelles[k]`
/// borne a [`LARGEUR_MIN`, `LARGEUR_MAX`] ; si leur somme depasse `dispo`,
/// les plus larges sont ramenes a une meme largeur, la plus grande qui fait
/// tenir le tout (jamais sous `LARGEUR_MIN`).
pub(crate) fn largeurs(naturelles: &[f32], dispo: f32) -> Vec<f32> {
    let bornees: Vec<f32> = naturelles.iter().map(|n| n.ceil().clamp(LARGEUR_MIN, LARGEUR_MAX)).collect();
    if bornees.iter().sum::<f32>() <= dispo {
        return bornees;
    }
    let mut triees = bornees.clone();
    triees.sort_by(f32::total_cmp);
    let n = triees.len();
    // Le plafond : les i plus etroits gardent leur largeur, les autres se partagent le reste.
    let mut plafond = LARGEUR_MIN;
    let mut avant = 0.0;
    for (i, &l) in triees.iter().enumerate() {
        let c = (dispo - avant) / (n - i) as f32;
        if c <= l {
            plafond = c;
            break;
        }
        avant += l;
    }
    let plafond = plafond.floor().max(LARGEUR_MIN);
    let mut r: Vec<f32> = bornees.iter().map(|&l| l.min(plafond)).collect();
    // Les pixels qui restent, un par onglet au plafond, de gauche a droite.
    let mut reste = (dispo - r.iter().sum::<f32>()).floor();
    for l in r.iter_mut() {
        if reste < 1.0 {
            break;
        }
        if *l == plafond && plafond < LARGEUR_MAX && plafond > LARGEUR_MIN {
            *l += 1.0;
            reste -= 1.0;
        }
    }
    r
}

/// Le paragraphe d'une ligne de titre.
fn paragraphe(s: &str, police: Font) -> Paragraphe {
    Paragraphe::with_text(atext::Text {
        content: s,
        bounds: Size::INFINITE,
        size: Pixels(TAILLE_TITRE),
        line_height: atext::LineHeight::Absolute(Pixels(LIGNE)),
        font: police,
        align_x: atext::Alignment::Default,
        align_y: alignment::Vertical::Top,
        shaping: atext::Shaping::Advanced,
        wrapping: atext::Wrapping::None,
    })
}

/// Ou est la souris : sur l'onglet `k`, sur sa croix ou non.
#[derive(Debug, Clone, Copy, PartialEq)]
struct Survol {
    onglet: usize,
    croix: bool,
}

/// Un bouton enfonce sur un onglet : la croix (gauche) ou l'onglet (milieu) ;
/// il ferme s'il est relache au meme endroit.
#[derive(Debug, Clone, Copy, PartialEq)]
enum Appui {
    Croix(usize),
    Milieu(usize),
}

/// La place d'un onglet dans la barre, relative a la barre.
#[derive(Debug, Clone, Default)]
struct Place {
    cadre: Rectangle,
    /// La croix, si elle est montree.
    croix: Option<Rectangle>,
    /// Le titre (montre si `Some`) et sa ligne.
    titre: Option<Rectangle>,
}

#[derive(Default)]
struct Etat {
    /// Par onglet : (titre, place pour lui) -> le paragraphe montre.
    titres: Vec<Option<((String, f32), Paragraphe)>>,
    largeurs_naturelles: Vec<(String, f32)>,
    places: Vec<Place>,
    survol: Option<Survol>,
    appui: Option<Appui>,
}

pub(crate) class OngletsDocuments {
    onglets: Vec<Onglet>,
    /// La barre au-dessus de la feuille (sinon dessous).
    haut: bool,
    partage: Rc<RefCell<Partage>>,

    pub(crate) fn new(onglets: Vec<Onglet>, haut: bool, partage: Rc<RefCell<Partage>>) -> Self {
        OngletsDocuments { onglets, haut, partage }
    }

    /// La place de l'onglet `k` de largeur `l` a l'abscisse `x` : son cadre,
    /// sa croix, son titre.
    fn placer(&self, k: usize, x: f32, l: f32) -> Place {
        let o = &self.onglets[k];
        let h = if o.actif { HAUTEUR } else { HAUTEUR_DOS };
        // Les inactifs sont du cote de la feuille (le bord de la feuille passe devant eux).
        let y = if self.haut { HAUTEUR - h } else { 0.0 };
        let cadre = Rectangle { x, y, width: l, height: h };
        // Le haut de la ligne de titre : sous le cadre (ferme, sauf l'actif
        // du cote de la feuille) et la marge (6 pour l'actif, 4 sinon).
        let haut_texte = if o.actif { y + if self.haut { CADRE } else { 0.0 } + 6.0 } else { y + CADRE + 4.0 };
        let avec_croix = o.fermer.is_some() && (o.actif || l >= SEUIL_CROIX);
        let fin_texte = if avec_croix { x + l - CADRE - APRES - CROIX - ENTRE } else { x + l - CADRE - APRES };
        let debut = x + CADRE + AVANT;
        let titre = (fin_texte - debut >= TITRE_MIN).then_some(Rectangle { x: debut, y: haut_texte, width: fin_texte - debut, height: LIGNE });
        let croix = avec_croix.then(|| {
            // Sans place pour le titre (l'actif tres etroit) : la croix au milieu.
            let cx = if titre.is_some() { x + l - CADRE - APRES - CROIX } else { (x + (l - CROIX) / 2.0).round() };
            Rectangle { x: cx, y: (haut_texte + (LIGNE - CROIX) / 2.0).round(), width: CROIX, height: CROIX }
        });
        Place { cadre, croix, titre }
    }

    fn survol(&self, etat: &Etat, bornes: Rectangle, curseur: mouse::Cursor) -> Option<Survol> {
        let p = curseur.position_over(bornes)? - Vector::new(bornes.x, bornes.y);
        let p = Point::new(p.x, p.y);
        etat.places.iter().enumerate().find(|(_, pl)| pl.cadre.contains(p)).map(|(k, pl)| Survol { onglet: k, croix: pl.croix.is_some_and(|c| c.contains(p)) })
    }

    impl Widget<Msg, Theme, Renderer> {
        fn tag(&self) -> tree::Tag {
            tree::Tag::of::<Etat>()
        }

        fn state(&self) -> tree::State {
            tree::State::new(Etat::default())
        }

        fn size(&self) -> Size<Length> {
            Size::new(Length::Fill, Length::Fixed(HAUTEUR))
        }

        fn layout(&mut self, tree: &mut Tree, renderer: &Renderer, limits: &layout::Limits) -> layout::Node {
            let taille = limits.resolve(Length::Fill, Length::Fixed(HAUTEUR), Size::ZERO);
            let police = renderer.default_font();
            let etat = tree.state.downcast_mut::<Etat>();
            let n = self.onglets.len();
            // Les largeurs des titres entiers (gardees tant que le titre ne change pas).
            etat.largeurs_naturelles.resize(n, (String::new(), -1.0));
            let naturelles: Vec<f32> = self
                .onglets
                .iter()
                .zip(etat.largeurs_naturelles.iter_mut())
                .map(|(o, memo)| {
                    if memo.0 != o.titre || memo.1 < 0.0 {
                        *memo = (o.titre.clone(), paragraphe(&o.titre, police).min_width());
                    }
                    let croix = if o.fermer.is_some() { ENTRE + CROIX } else { 0.0 };
                    2.0 * CADRE + AVANT + memo.1 + croix + APRES
                })
                .collect();
            let dispo = taille.width - MARGE - ECART * n.saturating_sub(1) as f32;
            let ls = largeurs(&naturelles, dispo);
            let mut x = MARGE;
            etat.places = (0..n)
                .map(|k| {
                    let p = self.placer(k, x, ls[k]);
                    x += ls[k] + ECART;
                    p
                })
                .collect();
            // Les titres coupes a leur place.
            etat.titres.resize_with(n, || None);
            let mut partage = self.partage.borrow_mut();
            partage.coupes = vec![false; n];
            for k in 0..n {
                let Some(r) = etat.places[k].titre else {
                    etat.titres[k] = None;
                    partage.coupes[k] = true;
                    continue;
                };
                let cle = (self.onglets[k].titre.clone(), r.width);
                if etat.titres[k].as_ref().map(|(c, _)| c) != Some(&cle) {
                    let (montre, _) = TexteCoupe::couper(&cle.0, |s| paragraphe(s, police).min_width(), r.width);
                    etat.titres[k] = Some((cle, paragraphe(&montre, police)));
                }
                partage.coupes[k] = naturelles[k] > ls[k] + 0.5;
            }
            layout::Node::new(taille)
        }

        fn update(
            &mut self,
            tree: &mut Tree,
            event: &Event,
            layout: Layout<'_>,
            cursor: mouse::Cursor,
            _renderer: &Renderer,
            _clipboard: &mut dyn Clipboard,
            shell: &mut Shell<'_, Msg>,
            _viewport: &Rectangle,
        ) {
            let Event::Mouse(evenement) = event else { return };
            let bornes = layout.bounds();
            let etat = tree.state.downcast_mut::<Etat>();
            let survol = self.survol(etat, bornes, cursor);
            if survol != etat.survol {
                etat.survol = survol;
                self.partage.borrow_mut().survol = survol.map(|s| s.onglet);
                shell.request_redraw();
            }
            match evenement {
                mouse::Event::ButtonPressed(mouse::Button::Left) => {
                    let Some(s) = survol else { return };
                    let o = &self.onglets[s.onglet];
                    if s.croix {
                        etat.appui = Some(Appui::Croix(s.onglet));
                        shell.request_redraw();
                    } else if let Some(m) = &o.choisir {
                        // Comme un navigateur : l'onglet se choisit a l'appui.
                        if !o.actif {
                            shell.publish(m.clone());
                        }
                    }
                    shell.capture_event();
                }
                mouse::Event::ButtonPressed(mouse::Button::Middle) => {
                    if let Some(s) = survol.filter(|s| self.onglets[s.onglet].fermer.is_some()) {
                        etat.appui = Some(Appui::Milieu(s.onglet));
                        shell.capture_event();
                    }
                }
                mouse::Event::ButtonReleased(bouton @ (mouse::Button::Left | mouse::Button::Middle)) => {
                    let Some(appui) = etat.appui else { return };
                    let k = match (appui, bouton) {
                        (Appui::Croix(k), mouse::Button::Left) => survol.filter(|s| s.onglet == k && s.croix).map(|_| k),
                        (Appui::Milieu(k), mouse::Button::Middle) => survol.filter(|s| s.onglet == k).map(|_| k),
                        _ => return,
                    };
                    etat.appui = None;
                    if let Some(m) = k.and_then(|k| self.onglets[k].fermer.clone()) {
                        shell.publish(m);
                    }
                    shell.request_redraw();
                    shell.capture_event();
                }
                _ => {}
            }
        }

        fn mouse_interaction(&self, tree: &Tree, layout: Layout<'_>, cursor: mouse::Cursor, _viewport: &Rectangle, _renderer: &Renderer) -> mouse::Interaction {
            let etat = tree.state.downcast_ref::<Etat>();
            match self.survol(etat, layout.bounds(), cursor) {
                Some(s) if s.croix => mouse::Interaction::Pointer,
                Some(s) if !self.onglets[s.onglet].actif && self.onglets[s.onglet].choisir.is_some() => mouse::Interaction::Pointer,
                _ => mouse::Interaction::None,
            }
        }

        fn draw(&self, tree: &Tree, renderer: &mut Renderer, _theme: &Theme, _style: &renderer::Style, layout: Layout<'_>, cursor: mouse::Cursor, _viewport: &Rectangle) {
            let bornes = layout.bounds();
            let etat = tree.state.downcast_ref::<Etat>();
            let survol = self.survol(etat, bornes, cursor);
            let haut = self.haut;
            let decale = |r: Rectangle| Rectangle { x: bornes.x + r.x, y: bornes.y + r.y, ..r };
            // Les coins arrondis du cote de la barre (l'oppose de la feuille).
            let coins = |r: f32| if haut { Radius { top_left: r, top_right: r, bottom_right: 0.0, bottom_left: 0.0 } } else { Radius { top_left: 0.0, top_right: 0.0, bottom_right: r, bottom_left: r } };
            let quad = |renderer: &mut Renderer, r: Rectangle, rayon: Radius, couleur: Color| {
                renderer.fill_quad(renderer::Quad { bounds: r, border: Border { radius: rayon, ..Default::default() }, ..Default::default() }, couleur);
            };
            renderer.with_layer(bornes, |renderer| {
                // Le bord de la feuille, sur toute la largeur : les inactifs le
                // gardent, l'actif le recouvre.
                let y_bord = if haut { bornes.y + HAUTEUR - 1.0 } else { bornes.y };
                quad(renderer, Rectangle { x: bornes.x, y: y_bord, width: bornes.width, height: 1.0 }, Radius::default(), TRAIT);
                for (k, (o, place)) in self.onglets.iter().zip(&etat.places).enumerate() {
                    let survole = survol.is_some_and(|s| s.onglet == k);
                    let cadre = decale(place.cadre);
                    // Le cadre : le trait, puis le fond en retrait d'un pixel,
                    // sauf du cote de la feuille pour l'actif.
                    quad(renderer, cadre, coins(4.0), TRAIT);
                    let (cote_barre, cote_feuille) = (CADRE, if o.actif { 0.0 } else { CADRE });
                    let (dessus, dessous) = if haut { (cote_barre, cote_feuille) } else { (cote_feuille, cote_barre) };
                    let fond = Rectangle { x: cadre.x + CADRE, y: cadre.y + dessus, width: cadre.width - 2.0 * CADRE, height: cadre.height - dessus - dessous };
                    let actif = o.choisir.is_some();
                    let couleur_fond = if o.actif { FEUILLE } else if survole && actif { DOS_SURVOL } else { DOS };
                    quad(renderer, fond, coins(3.0), couleur_fond);
                    let encre = if o.actif { Color::WHITE } else if !actif { TEXT_MUTED } else if survole { TEXT } else { TEXT_SECONDARY };
                    if let (Some(r), Some(Some((_, p)))) = (place.titre, etat.titres.get(k)) {
                        let r = decale(r);
                        // Un document modifie : le titre en rouge (plus clair au
                        // survol, attenue s'il est grise).
                        let titre = match (o.modifie, actif, survole) {
                            (false, _, _) => encre,
                            (true, false, _) => MODIFIE_GRISE,
                            (true, true, true) => MODIFIE_SURVOL,
                            (true, true, false) => MODIFIE,
                        };
                        renderer.fill_paragraph(p, r.position(), titre, r);
                    }
                    let Some(croix) = place.croix.map(decale) else { continue };
                    let (cx, cy) = (croix.center_x(), croix.center_y());
                    if o.modifie && !survole {
                        // Le point des modifications, a la place de la croix.
                        let d = 8.0;
                        quad(renderer, Rectangle { x: cx - d / 2.0, y: cy - d / 2.0, width: d, height: d }, Radius::from(d / 2.0), encre);
                        continue;
                    }
                    let sur_croix = survol.is_some_and(|s| s.onglet == k && s.croix);
                    if sur_croix {
                        let enfonce = etat.appui == Some(Appui::Croix(k));
                        let gris = if enfonce { 0.36 } else { 0.28 };
                        quad(renderer, croix, Radius::from(3.0), Color::from_rgb(gris, gris, gris + 0.02));
                    }
                    // Une croix de 8 px : deux diagonales de petits disques
                    // (un disque est lisse a toute position, un trait droit ne
                    // se tourne pas).
                    let encre_croix = if sur_croix { Color::WHITE } else { encre };
                    let (demi, d, pas) = (3.5, 1.5, 24);
                    for i in 0..=pas {
                        let t = -demi + 2.0 * demi * i as f32 / pas as f32;
                        for (x, y) in [(cx + t, cy + t), (cx + t, cy - t)] {
                            quad(renderer, Rectangle { x: x - d / 2.0, y: y - d / 2.0, width: d, height: d }, Radius::from(d / 2.0), encre_croix);
                        }
                    }
                }
            });
        }
    }
}

impl<'a> From<OngletsDocuments> for Element<'a, Msg> {
    fn from(o: OngletsDocuments) -> Self {
        Element::new(o)
    }
}

/// La bulle d'une barre de documents : celle de l'onglet survole, son
/// infobulle (`Tabs::tooltip`) ou, sans elle, son titre entier s'il est coupe.
/// Rien (taille nulle) sinon.
pub(crate) class BulleOnglet<'a> {
    /// Par onglet : la bulle, et si elle est toujours montree (une infobulle
    /// donnee) ou seulement quand le titre est coupe.
    bulles: Vec<(Element<'a, Msg>, bool)>,
    partage: Rc<RefCell<Partage>>,
    /// La bulle disposee (pour `draw`).
    montree: Cell<Option<usize>>,

    pub(crate) fn new(bulles: Vec<(Element<'a, Msg>, bool)>, partage: Rc<RefCell<Partage>>) -> Self {
        BulleOnglet { bulles, partage, montree: Cell::new(None) }
    }

    impl Widget<Msg, Theme, Renderer> {
        fn size(&self) -> Size<Length> {
            Size::new(Length::Shrink, Length::Shrink)
        }

        fn children(&self) -> Vec<Tree> {
            self.bulles.iter().map(|(e, _)| Tree::new(e)).collect()
        }

        fn diff(&self, tree: &mut Tree) {
            let enfants: Vec<&Element<'a, Msg>> = self.bulles.iter().map(|(e, _)| e).collect();
            tree.diff_children(&enfants);
        }

        fn layout(&mut self, tree: &mut Tree, renderer: &Renderer, limits: &layout::Limits) -> layout::Node {
            let partage = self.partage.borrow();
            let k = partage.survol.filter(|&k| self.bulles.get(k).is_some_and(|(_, toujours)| *toujours || partage.coupes.get(k).copied().unwrap_or(false)));
            self.montree.set(k);
            match k {
                Some(k) => {
                    let n = self.bulles[k].0.as_widget_mut().layout(&mut tree.children[k], renderer, limits);
                    layout::Node::with_children(n.size(), vec![n])
                }
                None => layout::Node::new(Size::ZERO),
            }
        }

        fn draw(&self, tree: &Tree, renderer: &mut Renderer, theme: &Theme, style: &renderer::Style, layout: Layout<'_>, cursor: mouse::Cursor, viewport: &Rectangle) {
            if let (Some(k), Some(enfant)) = (self.montree.get(), layout.children().next()) {
                self.bulles[k].0.as_widget().draw(&tree.children[k], renderer, theme, style, enfant, cursor, viewport);
            }
        }
    }
}

impl<'a> From<BulleOnglet<'a>> for Element<'a, Msg> {
    fn from(b: BulleOnglet<'a>) -> Self {
        Element::new(b)
    }
}

#[cfg(all(test, feature = "testing"))]
mod tests {
    use super::*;
    use iced::advanced::clipboard;
    use iced::widget::container;
    import { Panel, Item, Action } from "./Panel.rsc";
    import { TabsPosition } from "./Tabs.rsc";

    /// Largeur du titre, puis bornes ; trop pleins, les plus larges
    /// retrecissent d'abord, a une meme largeur ; jamais sous le minimum.
    #[test]
    fn largeurs_facon_navigateur() {
        // Tout tient : chacun sa largeur, 200 au plus, 40 au moins.
        assert_eq!(largeurs(&[80.0, 250.0, 20.0], 1000.0), [80.0, 200.0, 40.0]);
        // 80 + 200 + 150 = 430 dans 300 : 80 garde sa largeur, les deux autres 110.
        assert_eq!(largeurs(&[80.0, 250.0, 150.0], 300.0), [80.0, 110.0, 110.0]);
        // Plus serre : tous a la meme largeur, les pixels restants a gauche.
        assert_eq!(largeurs(&[80.0, 250.0, 150.0], 200.0), [67.0, 67.0, 66.0]);
        // Jamais sous 40 : la barre deborde.
        assert_eq!(largeurs(&[80.0, 250.0, 150.0], 90.0), [40.0, 40.0, 40.0]);
        // Toute la place quand il faut retrecir.
        let l = largeurs(&[120.0; 7], 500.0);
        assert_eq!(l.iter().sum::<f32>(), 500.0, "{l:?}");
        assert!(l.iter().all(|&x| x == 71.0 || x == 72.0), "{l:?}");
    }

    fn onglet(titre: &str, k: usize, actif: bool, modifie: bool) -> Onglet {
        Onglet { titre: titre.into(), choisir: Some(if actif { Msg::Rien } else { Msg::Action(k) }), fermer: Some(Msg::Action(100 + k)), actif, modifie }
    }

    /// La barre seule, disposee dans `largeur` pixels (en haut de la feuille).
    struct Barre {
        e: Element<'static, Msg>,
        arbre: Tree,
        racine: layout::Node,
        renderer: Renderer,
        partage: Rc<RefCell<Partage>>,
    }

    impl Barre {
        fn new(onglets: Vec<Onglet>, largeur: f32) -> Self {
            let renderer = crate::testing::capture::moteur();
            let partage = Rc::new(RefCell::new(Partage::default()));
            let mut e: Element<'static, Msg> = OngletsDocuments::new(onglets, true, partage.clone()).into();
            let mut arbre = Tree::new(&e);
            let racine = e.as_widget_mut().layout(&mut arbre, &renderer, &layout::Limits::new(Size::ZERO, Size::new(largeur, 100.0)));
            Barre { e, arbre, racine, renderer, partage }
        }

        fn places(&self) -> Vec<Place> {
            self.arbre.state.downcast_ref::<Etat>().places.clone()
        }

        /// Les actions publiees par une suite d'evenements, chacun a son point.
        fn evenements(&mut self, suite: &[(mouse::Event, Point)]) -> Vec<usize> {
            let vue = Rectangle::with_size(self.racine.size());
            let mut messages = vec![];
            for (ev, p) in suite {
                let mut shell = Shell::new(&mut messages);
                self.e.as_widget_mut().update(&mut self.arbre, &Event::Mouse(*ev), Layout::new(&self.racine), mouse::Cursor::Available(*p), &self.renderer, &mut clipboard::Null, &mut shell, &vue);
            }
            messages
                .into_iter()
                .map(|m| match m {
                    Msg::Action(i) => i,
                    m => panic!("{m:?}"),
                })
                .collect()
        }

        /// L'image, la souris en `p` (survol retenu par un deplacement).
        fn rendre(&mut self, p: Point) -> tiny_skia::Pixmap {
            self.evenements(&[(mouse::Event::CursorMoved { position: p }, p)]);
            crate::testing::capture::rendre_arbre(&self.e, &self.arbre, &self.racine, crate::testing::capture::moteur(), mouse::Cursor::Available(p))
        }
    }

    /// La croix ferme sans choisir ; l'onglet se choisit a l'appui ; un clic
    /// du milieu ferme ; une croix relachee ailleurs ne ferme pas.
    #[test]
    fn croix_onglet_et_clic_du_milieu() {
        let mut b = Barre::new(vec![onglet("piece.bool3d", 0, true, false), onglet("support.bool3d", 1, false, true)], 600.0);
        let pl = b.places();
        let croix = |k: usize| pl[k].croix.unwrap().center();
        let titre = |k: usize| pl[k].titre.unwrap().center();
        let (gauche, milieu) = (mouse::Button::Left, mouse::Button::Middle);
        use mouse::Event::{ButtonPressed as Appui, ButtonReleased as Lache};
        let rien: Vec<usize> = vec![];
        assert_eq!(b.evenements(&[(Appui(gauche), croix(1)), (Lache(gauche), croix(1))]), [101], "la croix du second");
        assert_eq!(b.evenements(&[(Appui(gauche), croix(0)), (Lache(gauche), croix(0))]), [100], "la croix de l'actif");
        assert_eq!(b.evenements(&[(Appui(gauche), croix(1)), (Lache(gauche), titre(1))]), rien, "relachee hors de la croix");
        assert_eq!(b.evenements(&[(Appui(gauche), titre(1))]), [1], "choisi a l'appui");
        assert_eq!(b.evenements(&[(Lache(gauche), titre(1))]), rien);
        assert_eq!(b.evenements(&[(Appui(gauche), titre(0)), (Lache(gauche), titre(0))]), rien, "l'actif ne fait rien");
        assert_eq!(b.evenements(&[(Appui(milieu), titre(1)), (Lache(milieu), titre(1))]), [101], "clic du milieu");
        assert_eq!(b.evenements(&[(Appui(gauche), Point::new(500.0, 15.0))]), rien, "hors des onglets");
    }

    /// Larges : chaque onglet a la largeur de son titre ; serres : une meme
    /// largeur, titres coupes, et sous 60 px seule la croix de l'actif.
    #[test]
    fn retrecir_jusqu_a_la_seule_croix_active() {
        let titres = ["a.bool3d", "un titre de document assez long.bool3d", "b.bool3d", "c.bool3d"];
        let faire = |largeur: f32| {
            let onglets = titres.iter().enumerate().map(|(k, t)| onglet(t, k, k == 1, false)).collect();
            let b = Barre::new(onglets, largeur);
            let coupes = b.partage.borrow().coupes.clone();
            (b.places(), coupes)
        };
        let (pl, coupes) = faire(1000.0);
        assert!(pl[0].cadre.width < 100.0 && (pl[0].cadre.width - pl[2].cadre.width).abs() <= 2.0, "{pl:?}");
        assert_eq!(pl[1].cadre.width, LARGEUR_MAX, "le long est borne");
        assert_eq!(coupes, [false, true, false, false]);
        assert!(pl.iter().all(|p| p.croix.is_some() && p.titre.is_some()));
        assert_eq!(pl[1].cadre.height, HAUTEUR, "l'actif touche la feuille");
        assert!(pl[0].cadre.height < HAUTEUR && pl[0].cadre.y + pl[0].cadre.height == HAUTEUR);
        assert_eq!(pl[0].cadre.x, MARGE);
        assert_eq!(pl[1].cadre.x, MARGE + pl[0].cadre.width + ECART);

        // Serre : tous a la meme largeur, sur toute la barre.
        let (pl, coupes) = faire(MARGE + 3.0 * ECART + 4.0 * 55.0);
        assert!(pl.iter().all(|p| p.cadre.width == 55.0), "{pl:?}");
        assert!(coupes.iter().all(|&c| c));
        assert!(pl[1].croix.is_some(), "l'actif garde sa croix");
        assert!(pl[0].croix.is_none() && pl[2].croix.is_none() && pl[0].titre.is_some(), "les autres, leur titre seul");

        // Au minimum : l'actif ne montre que sa croix, au milieu.
        let (pl, _) = faire(100.0);
        assert!(pl.iter().all(|p| p.cadre.width == LARGEUR_MIN));
        let c = pl[1].croix.unwrap();
        assert!(pl[1].titre.is_none() && (c.center_x() - pl[1].cadre.center_x()).abs() <= 0.5, "{pl:?}");
    }

    /// Par `Panel::add_tabs` : `closable` enregistre une action par croix,
    /// qui appelle `on_close` avec le rang ; un onglet grise n'a pas de croix.
    #[test]
    fn par_le_panneau() {
        let actions = RefCell::new(vec![]);
        let mut p: Panel<'_, Vec<usize>> = Panel::new(&actions, false);
        p.add_tabs(TabsPosition::Top, &["a", "b", "c"], 0, |d: &mut Vec<usize>, k| d.push(k), |p, _| {
            p.add_text("contenu");
        })
        .closable(|d: &mut Vec<usize>, k| d.push(10 + k))
        .modified(1, true)
        .modified(7, true)
        .tooltip(2, "C:/pieces/c.bool3d")
        .enabled(2, false);
        let Some(Item::Tabs(t)) = p.items.first() else { panic!("des onglets") };
        assert!(t.fermer.is_some() && t.modifies == [false, true, false]);
        assert_eq!(t.onglets[2].tooltip.as_deref(), Some("C:/pieces/c.bool3d"));
        let mut e = p.contenu(true);
        assert_eq!(actions.borrow().len(), 2 + 3, "le choix de b et de c, et trois croix");
        let mut d = vec![];
        for a in actions.borrow().iter().skip(2) {
            if let Action::Brute(f) = a {
                f.downcast_ref::<Box<dyn Fn(&mut Vec<usize>)>>().expect("une action sur le document")(&mut d);
            }
        }
        assert_eq!(d, [10, 11, 12]);
        // La barre facon navigateur au-dessus de la feuille, et la feuille dessous.
        let racine = crate::testing::layout_of(&mut e, 400, 300);
        let onglets = Layout::new(&racine).children().next().unwrap();
        let parts: Vec<_> = onglets.children().map(|l| l.bounds()).collect();
        assert_eq!((parts[0].y, parts[0].width, parts[0].height), (0.0, 400.0, HAUTEUR));
        assert_eq!((parts[1].y, parts[1].height), (HAUTEUR, 300.0 - HAUTEUR));
    }

    /// Le point d'un onglet modifie ; au survol de l'onglet, la croix (pixels).
    #[test]
    fn point_puis_croix_au_survol() {
        let mut b = Barre::new(vec![onglet("piece", 0, true, false), onglet("modifie", 1, false, true)], 400.0);
        let pl = b.places();
        let c = pl[1].croix.unwrap();
        // Le centre et un point d'une diagonale de la croix (a 3 px du centre).
        let (centre, diagonale, coin) = (c.center(), Point::new(c.center_x() + 3.0, c.center_y() + 3.0), Point::new(c.center_x() + 3.0, c.center_y() - 1.0));
        let clair = |image: &tiny_skia::Pixmap, p: Point| image.pixel(p.x as u32, p.y as u32).unwrap().red() > 100;
        let ailleurs = b.rendre(Point::new(390.0, 5.0));
        assert!(clair(&ailleurs, centre), "le point");
        assert!(!clair(&ailleurs, diagonale), "pas de croix");
        let sur_l_onglet = b.rendre(pl[1].titre.unwrap().center());
        assert!(clair(&sur_l_onglet, centre) && clair(&sur_l_onglet, diagonale), "la croix au survol");
        assert!(!clair(&sur_l_onglet, coin), "entre ses branches, le fond");
    }


    /// Le titre d'un onglet modifie est rouge, actif ou non, survole ou non ;
    /// les autres restent gris ou blancs.
    #[test]
    fn titre_rouge_si_modifie() {
        let mut b = Barre::new(vec![onglet("piece", 0, true, true), onglet("support", 1, false, true), onglet("axe", 2, false, false)], 500.0);
        let pl = b.places();
        // Le pixel le plus rouge du titre (r - g).
        let rouge = |image: &tiny_skia::Pixmap, k: usize| {
            let r = pl[k].titre.unwrap();
            let mut m = 0i32;
            for y in r.y as u32..(r.y + r.height) as u32 {
                for x in r.x as u32..(r.x + r.width) as u32 {
                    let p = image.pixel(x, y).unwrap();
                    m = m.max(p.red() as i32 - p.green() as i32);
                }
            }
            m
        };
        let ailleurs = b.rendre(Point::new(495.0, 5.0));
        assert!(rouge(&ailleurs, 0) > 80 && rouge(&ailleurs, 1) > 80, "actif et inactif modifies");
        assert!(rouge(&ailleurs, 2) < 20, "non modifie");
        let survol = b.rendre(pl[1].titre.unwrap().center());
        assert!(rouge(&survol, 1) > 60, "au survol");
    }
    /// Les images (avec `RUSTUI_CAPTURE=dossier`) : larges, serres, au
    /// minimum, avec le survol d'une croix.
    #[test]
    fn capture_des_onglets_de_documents() {
        let Some(dossier) = std::env::var_os("RUSTUI_CAPTURE") else { return };
        let titres = ["engrenage.bool3d", "support moteur avec un titre long.bool3d", "boitier.bool3d", "capot.bool3d", "axe.bool3d"];
        for (largeur, nom) in [(900.0, "documents_larges.png"), (420.0, "documents_serres.png"), (240.0, "documents_minimum.png")] {
            let onglets = titres.iter().enumerate().map(|(k, t)| onglet(t, k, k == 1, k == 2 || k == 3)).collect();
            let mut b = Barre::new(onglets, largeur);
            let p = b.places()[3].croix.map_or(Point::new(1.0, 1.0), |c| c.center());
            let image = b.rendre(p);
            image.save_png(std::path::PathBuf::from(&dossier).join(nom)).unwrap();
        }
        // Dans un panneau, au-dessus de la feuille.
        let actions = RefCell::new(vec![]);
        let mut p: Panel<'_, ()> = Panel::new(&actions, false);
        p.set_padding(8);
        p.add_tabs(TabsPosition::Top, &titres, 0, |_, _| {}, |p, _| {
            p.add_text("vue 3D");
        })
        .closable(|_: &mut (), _| {})
        .modified(2, true);
        let mut e: Element<'_, Msg> = container(p.contenu(true)).style(|_| container::Style { background: Some(crate::colors::PANEL_BG.into()), ..Default::default() }).into();
        crate::testing::capture_png(&mut e, 640, 160, &std::path::PathBuf::from(&dossier).join("documents_panneau.png"));
    }
}
