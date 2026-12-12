//! `Habillage` : une vue (3D ou 2D) et ce qui est pose par-dessus, dans ses
//! coins (`Panel::add_overlay`), plus ses propres icones.
//!
//! Pas le `Stack` d'iced : il cache la souris a la vue des qu'elle passe sur un
//! element du dessus, meme au milieu d'un geste (la camera reviendrait a son
//! depart, ou le relache serait perdu). Ici, un bouton appuye dans la vue est a
//! elle jusqu'au relache ; sinon la souris est a l'element du dessus, et a la
//! vue partout ou il n'y en a pas.

#[cfg(any(feature = "view3d", feature = "view2d"))]
use iced::advanced::layout::{self, Layout};
#[cfg(any(feature = "view3d", feature = "view2d"))]
use iced::advanced::widget::{Operation, Tree, tree};
#[cfg(any(feature = "view3d", feature = "view2d"))]
use iced::advanced::{Clipboard, Renderer as _, Shell, Widget, overlay, renderer};
#[cfg(any(feature = "view3d", feature = "view2d"))]
use iced::widget::Space;
#[cfg(any(feature = "view3d", feature = "view2d"))]
use iced::{Element, Event, Length, Point, Rectangle, Renderer, Size, Theme, Vector, mouse};

/// L'ecart entre le bord de la vue et ce qui est pose dans un coin, le meme
/// que celui des icones de la vue 3D.
#[cfg(any(feature = "view3d", feature = "view2d"))]
const MARGE: f32 = 8.0;

/// Les rangs des enfants, toujours tous la : un element qui apparait ou
/// disparait ne deplace pas les autres, et la vue garde son etat (un geste en cours).
#[cfg(any(feature = "view3d", feature = "view2d"))]
const VUE: usize = 0;
#[cfg(any(feature = "view3d", feature = "view2d"))]
const ICONES: usize = 1;
/// Puis les quatre coins, dans l'ordre de `Corner`.
#[cfg(any(feature = "view3d", feature = "view2d"))]
const COINS: usize = 2;
/// Du dessous au dessus : les menus des icones s'ouvrent par-dessus les coins.
#[cfg(any(feature = "view3d", feature = "view2d"))]
const DESSUS: [usize; 5] = [COINS, COINS + 1, COINS + 2, COINS + 3, ICONES];

/// Les boutons de la souris appuyes dans la vue, pas encore relaches.
#[cfg(any(feature = "view3d", feature = "view2d"))]
#[derive(Default)]
struct Etat {
    boutons: Vec<mouse::Button>,
}

#[cfg(any(feature = "view3d", feature = "view2d"))]
pub(crate) class Habillage<'a, M: 'a> {
    enfants: Vec<Element<'a, M>>,
    /// Par coin, la place deja prise par la vue (legende, icones, echelle) :
    /// ce qui y est pose se decale d'autant vers l'interieur.
    reserves: [Vector; 4],

    /// `coins` : le contenu de chaque coin, dans l'ordre de `Corner`.
    pub(crate) fn new(vue: Element<'a, M>, icones: Option<Element<'a, M>>, coins: [Option<Element<'a, M>>; 4], reserves: [Vector; 4]) -> Self {
        let mut enfants = vec![vue];
        enfants.extend(std::iter::once(icones).chain(coins).map(|e| e.unwrap_or_else(|| Space::new().into())));
        Habillage { enfants, reserves }
    }

    /// Le rang de l'element du dessus sous la souris, s'il y en a un.
    fn couvert(&self, tree: &Tree, layout: Layout<'_>, cursor: mouse::Cursor, viewport: &Rectangle, renderer: &Renderer) -> Option<usize> {
        if !cursor.is_over(layout.bounds()) || !tree.state.downcast_ref::<Etat>().boutons.is_empty() {
            return None;
        }
        DESSUS.into_iter().rev().find(|&k| {
            self.enfants[k].as_widget().mouse_interaction(&tree.children[k], layout.child(k), cursor, viewport, renderer) != mouse::Interaction::None
        })
    }

    impl Widget<M, Theme, Renderer> {
        fn tag(&self) -> tree::Tag {
            tree::Tag::of::<Etat>()
        }

        fn state(&self) -> tree::State {
            tree::State::new(Etat::default())
        }

        fn size(&self) -> Size<Length> {
            Size::new(Length::Fill, Length::Fill)
        }

        fn children(&self) -> Vec<Tree> {
            self.enfants.iter().map(Tree::new).collect()
        }

        fn diff(&self, tree: &mut Tree) {
            tree.diff_children(&self.enfants);
        }

        fn layout(&mut self, tree: &mut Tree, renderer: &Renderer, limits: &layout::Limits) -> layout::Node {
            let taille = limits.max();
            let reserves = self.reserves;
            let noeuds = self
                .enfants
                .iter_mut()
                .zip(&mut tree.children)
                .enumerate()
                .map(|(k, (enfant, arbre))| {
                    if k < COINS {
                        return enfant.as_widget_mut().layout(arbre, renderer, &layout::Limits::new(Size::ZERO, taille));
                    }
                    let coin = k - COINS;
                    let (dx, dy) = (MARGE + reserves[coin].x, MARGE + reserves[coin].y);
                    let place = Size::new((taille.width - dx - MARGE).max(0.0), (taille.height - dy - MARGE).max(0.0));
                    let noeud = enfant.as_widget_mut().layout(arbre, renderer, &layout::Limits::new(Size::ZERO, place));
                    let t = noeud.size();
                    let x = if coin.is_multiple_of(2) { dx } else { taille.width - dx - t.width };
                    let y = if coin < 2 { dy } else { taille.height - dy - t.height };
                    noeud.move_to(Point::new(x, y))
                })
                .collect();
            layout::Node::with_children(taille, noeuds)
        }

        fn operate(&mut self, tree: &mut Tree, layout: Layout<'_>, renderer: &Renderer, operation: &mut dyn Operation) {
            for ((enfant, arbre), l) in self.enfants.iter_mut().zip(&mut tree.children).zip(layout.children()) {
                enfant.as_widget_mut().operate(arbre, l, renderer, operation);
            }
        }

        fn update(
            &mut self,
            tree: &mut Tree,
            event: &Event,
            layout: Layout<'_>,
            cursor: mouse::Cursor,
            renderer: &Renderer,
            clipboard: &mut dyn Clipboard,
            shell: &mut Shell<'_, M>,
            viewport: &Rectangle,
        ) {
            let boutons = &mut tree.state.downcast_mut::<Etat>().boutons;
            if let Event::Mouse(mouse::Event::ButtonPressed(b)) = event
                && boutons.contains(b)
            {
                // Son relache n'est jamais arrive (fenetre quittee) : on repart.
                boutons.clear();
            }
            let geste = !boutons.is_empty();
            let mut souris = if geste { mouse::Cursor::Unavailable } else { cursor };
            let mut couvert = false;
            for k in DESSUS.into_iter().rev() {
                let (enfant, arbre, l) = (&mut self.enfants[k], &mut tree.children[k], layout.child(k));
                enfant.as_widget_mut().update(arbre, event, l, souris, renderer, clipboard, shell, viewport);
                if shell.is_event_captured() {
                    return;
                }
                if !couvert && souris.is_over(layout.bounds()) && enfant.as_widget().mouse_interaction(arbre, l, souris, viewport, renderer) != mouse::Interaction::None {
                    couvert = true;
                    souris = souris.levitate();
                }
            }
            // Les touches restent a la vue, souris sur un element pose ou non.
            let souris = if couvert && !matches!(event, Event::Keyboard(_)) { souris } else { cursor };
            let boutons = &mut tree.state.downcast_mut::<Etat>().boutons;
            match event {
                Event::Mouse(mouse::Event::ButtonPressed(b)) if souris.is_over(layout.bounds()) => boutons.push(*b),
                Event::Mouse(mouse::Event::ButtonReleased(b)) => boutons.retain(|x| x != b),
                _ => {}
            }
            self.enfants[VUE].as_widget_mut().update(&mut tree.children[VUE], event, layout.child(VUE), souris, renderer, clipboard, shell, viewport);
        }

        fn draw(&self, tree: &Tree, renderer: &mut Renderer, theme: &Theme, style: &renderer::Style, layout: Layout<'_>, cursor: mouse::Cursor, viewport: &Rectangle) {
            let Some(visible) = layout.bounds().intersection(viewport) else { return };
            let geste = !tree.state.downcast_ref::<Etat>().boutons.is_empty();
            let couvert = self.couvert(tree, layout, cursor, viewport, renderer);
            let souris = |k: usize| {
                let a_lui = if k == VUE { couvert.is_none() } else { !geste && couvert.is_none_or(|c| c == k) };
                if a_lui { cursor } else { mouse::Cursor::Unavailable }
            };
            self.enfants[VUE].as_widget().draw(&tree.children[VUE], renderer, theme, style, layout.child(VUE), souris(VUE), viewport);
            for k in DESSUS {
                let l = layout.child(k);
                if l.bounds().width <= 0.0 || l.bounds().height <= 0.0 {
                    continue;
                }
                // Un calque a part : au-dessus du dessin de la vue, rogne a sa place.
                renderer.with_layer(visible, |renderer| {
                    self.enfants[k].as_widget().draw(&tree.children[k], renderer, theme, style, l, souris(k), &visible);
                });
            }
        }

        fn mouse_interaction(&self, tree: &Tree, layout: Layout<'_>, cursor: mouse::Cursor, viewport: &Rectangle, renderer: &Renderer) -> mouse::Interaction {
            let k = self.couvert(tree, layout, cursor, viewport, renderer).unwrap_or(VUE);
            self.enfants[k].as_widget().mouse_interaction(&tree.children[k], layout.child(k), cursor, viewport, renderer)
        }

        fn overlay<'b>(&'b mut self, tree: &'b mut Tree, layout: Layout<'b>, renderer: &Renderer, viewport: &Rectangle, translation: Vector) -> Option<overlay::Element<'b, M, Theme, Renderer>> {
            overlay::from_children(&mut self.enfants, tree, layout, renderer, viewport, translation)
        }
    }
}

#[cfg(any(feature = "view3d", feature = "view2d"))]
impl<'a, M: 'a> From<Habillage<'a, M>> for Element<'a, M> {
    fn from(h: Habillage<'a, M>) -> Self {
        Element::new(h)
    }
}

#[cfg(all(test, feature = "testing", feature = "view3d", feature = "view2d"))]
mod tests {
    use super::*;
    use std::cell::RefCell;
    use iced::advanced::clipboard;
    use iced::keyboard;
    use crate::colors::PANEL_BG;
    use crate::view2d::{View2d, View2dEvent};
    use crate::view3d::{Camera, View3d, View3dEvent};
    import { Actions, Msg, Panel } from "./Panel.rsc";
    import { Corner } from "./Corner.rsc";

    const ZONE: Rectangle = Rectangle { x: 0.0, y: 0.0, width: 600.0, height: 400.0 };

    /// Le document : ses vues, et ce qui est arrive.
    #[derive(Default)]
    struct Doc {
        vue: View3d,
        plan: View2d,
        choisies: bool,
        journal: Vec<String>,
    }

    /// Deux boutons cote a cote, un texte et un bouton grise au-dessus.
    fn poser(p: &mut Panel<'_, Doc>, d: &Doc) {
        p.add_overlay(Corner::BottomLeft, |p| {
            if d.choisies {
                p.add_text("3 pieces");
                p.add_button_if("Inactif", false, |_| {});
                p.add_row(|l| {
                    l.add_button("Impression selective", |d: &mut Doc| d.journal.push("imprimer".into())).primary();
                    l.add_button("Tout", |d: &mut Doc| d.journal.push("tout".into()));
                })
                .spacing(20);
            }
        });
    }

    fn panneau_3d(p: &mut Panel<'_, Doc>, d: &Doc) {
        p.set_padding(0);
        p.add_view3d(&d.vue, |d: &mut Doc| &mut d.vue, |d, ev| match ev {
            View3dEvent::Picked { .. } => d.journal.push("designe".into()),
            View3dEvent::CameraChanged(_) => d.journal.push("camera".into()),
            View3dEvent::Key { .. } => d.journal.push("touche".into()),
            _ => {}
        });
        poser(p, d);
    }

    fn panneau_2d(p: &mut Panel<'_, Doc>, d: &Doc) {
        p.set_padding(0);
        p.add_view2d(&d.plan, |d: &mut Doc| &mut d.plan, |d, ev| {
            if let View2dEvent::Picked { .. } = ev {
                d.journal.push("designe".into());
            }
        });
        poser(p, d);
    }

    /// Une fenetre d'essai : refait l'affichage avant chaque evenement, comme
    /// le moteur, en gardant l'etat des widgets.
    struct Essai {
        doc: Doc,
        arbre: Tree,
        remplir: fn(&mut Panel<'_, Doc>, &Doc),
    }

    impl Essai {
        fn new(remplir: fn(&mut Panel<'_, Doc>, &Doc), doc: Doc) -> Self {
            Essai { doc, arbre: Tree::empty(), remplir }
        }

        /// Envoie `ev`, souris en `p` ; rend l'interaction de la souris.
        fn envoyer(&mut self, ev: Event, p: Point) -> mouse::Interaction {
            use crate::screens::Action;
            let renderer = crate::testing::capture::moteur();
            let actions: Actions<Doc> = RefCell::new(vec![]);
            let (messages, interaction) = {
                let mut panneau = Panel::new(&actions, false);
                (self.remplir)(&mut panneau, &self.doc);
                let mut e = panneau.into_element(PANEL_BG);
                self.arbre.diff(&e);
                let n = e.as_widget_mut().layout(&mut self.arbre, &renderer, &layout::Limits::new(Size::ZERO, ZONE.size()));
                let mut messages = vec![];
                let souris = mouse::Cursor::Available(p);
                e.as_widget_mut().update(&mut self.arbre, &ev, Layout::new(&n), souris, &renderer, &mut clipboard::Null, &mut Shell::new(&mut messages), &ZONE);
                (messages, e.as_widget().mouse_interaction(&self.arbre, Layout::new(&n), souris, &ZONE, &renderer))
            };
            for m in messages {
                match (&m, &actions.borrow()[match &m { Msg::Action(i) | Msg::Event(i, _) | Msg::Direct(i, _) => *i, m => panic!("{m:?}") }]) {
                    (Msg::Action(_), Action::Simple(f)) => f(&mut self.doc),
                    (Msg::Event(_, v), Action::Event(f)) | (Msg::Direct(_, v), Action::Direct(f)) => f(&mut self.doc, v),
                    (m, _) => panic!("{m:?}"),
                }
            }
            interaction
        }

        fn appuyer(&mut self, b: mouse::Button, p: Point) {
            self.envoyer(Event::Mouse(mouse::Event::ButtonPressed(b)), p);
        }

        fn relacher(&mut self, b: mouse::Button, p: Point) {
            self.envoyer(Event::Mouse(mouse::Event::ButtonReleased(b)), p);
        }

        fn bouger(&mut self, p: Point) -> mouse::Interaction {
            self.envoyer(Event::Mouse(mouse::Event::CursorMoved { position: p }), p)
        }

        /// Ce qu'un clic gauche en `p` a fait.
        fn clic(&mut self, p: Point) -> Vec<String> {
            self.doc.journal.clear();
            self.bouger(p);
            self.appuyer(mouse::Button::Left, p);
            self.relacher(mouse::Button::Left, p);
            std::mem::take(&mut self.doc.journal)
        }

        /// La place de chaque coin (dans l'ordre de `Corner`).
        fn coins(&self) -> Vec<Rectangle> {
            places(self.remplir, &self.doc).0
        }

        /// Les places des elements poses en bas a gauche : le texte, le bouton
        /// grise, les deux boutons.
        fn elements(&self) -> [Rectangle; 4] {
            places(self.remplir, &self.doc).1.try_into().unwrap()
        }
    }

    /// La place des quatre coins, et celles des elements du coin bas gauche de `poser`.
    fn places(remplir: fn(&mut Panel<'_, Doc>, &Doc), doc: &Doc) -> (Vec<Rectangle>, Vec<Rectangle>) {
        let actions: Actions<Doc> = RefCell::new(vec![]);
        let mut panneau = Panel::new(&actions, false);
        remplir(&mut panneau, doc);
        let mut e = panneau.into_element(PANEL_BG);
        let n = crate::testing::layout_of(&mut e, ZONE.width as u32, ZONE.height as u32);
        // Le panneau, sa colonne, l'habillage.
        let habillage = Layout::new(&n).child(0).child(0);
        assert_eq!(habillage.children().count(), 6);
        let coins = (COINS..COINS + 4).map(|k| habillage.child(k).bounds()).collect();
        let mut elements = vec![];
        if let Some(colonne) = habillage.child(COINS + 2).children().next() {
            let v: Vec<Layout<'_>> = colonne.children().collect();
            if v.len() == 3 {
                elements = vec![v[0].bounds(), v[1].bounds()];
                // Le groupe : sa boite, sa rangee.
                elements.extend(v[2].child(0).children().map(|l| l.bounds()));
            }
        }
        (coins, elements)
    }

    /// Sur un element pose, la vue ne voit pas le clic (bouton, bouton grise,
    /// texte) ; entre deux boutons et a cote, elle le voit. En 3D et en 2D.
    #[test]
    fn un_clic_est_a_l_element_ou_a_la_vue() {
        for remplir in [panneau_3d as fn(&mut Panel<'_, Doc>, &Doc), panneau_2d] {
            let mut e = Essai::new(remplir, Doc { choisies: true, ..Default::default() });
            let [texte, grise, imprimer, tout] = e.elements();
            assert_eq!(e.clic(imprimer.center()), ["imprimer"]);
            assert_eq!(e.clic(tout.center()), ["tout"]);
            assert!(e.clic(grise.center()).is_empty(), "un bouton grise garde le clic");
            assert!(e.clic(texte.center()).is_empty(), "un texte aussi");
            assert!((tout.x - imprimer.x - imprimer.width - 20.0).abs() < 0.5);
            let entre = Point::new(tout.x - 10.0, tout.center_y());
            assert_eq!(e.clic(entre), ["designe"], "entre les deux boutons");
            assert_eq!(e.clic(Point::new(tout.x + 5.0, grise.center_y())), ["designe"], "a droite du bouton grise, au-dessus de la rangee");
            assert_eq!(e.clic(Point::new(2.0, 398.0)), ["designe"], "dans la marge");
            assert_eq!(e.clic(Point::new(300.0, 100.0)), ["designe"]);
            assert_eq!(e.bouger(imprimer.center()), mouse::Interaction::Pointer);
            assert_ne!(e.bouger(entre), mouse::Interaction::Pointer);
            // Plus rien de choisi : la place est a la vue.
            e.doc.choisies = false;
            assert_eq!(e.clic(imprimer.center()), ["designe"]);
            assert!(e.coins().iter().all(|r| r.width == 0.0 && r.height == 0.0), "vide : rien");
        }
    }

    /// Un geste commence dans la vue passe par-dessus les boutons et s'y
    /// finit comme sans eux ; un geste commence sur un bouton n'est pas a la vue.
    #[test]
    fn un_geste_continue_par_dessus() {
        let glisser = |choisies: bool, apparait: bool| -> (Camera, Vec<String>) {
            let mut e = Essai::new(panneau_3d, Doc { choisies, ..Default::default() });
            let cible = Essai::new(panneau_3d, Doc { choisies: true, ..Default::default() }).elements()[2].center();
            e.appuyer(mouse::Button::Left, Point::new(300.0, 100.0));
            e.bouger(Point::new(250.0, 200.0));
            e.doc.choisies |= apparait;
            let curseur = e.bouger(cible);
            assert_eq!(curseur, mouse::Interaction::Grabbing, "le curseur du geste");
            e.relacher(mouse::Button::Left, cible);
            let fin = e.doc.vue.camera;
            // Fini : la souris ne tourne plus la vue.
            e.bouger(Point::new(100.0, 50.0));
            assert_eq!(e.doc.vue.camera, fin);
            (fin, e.doc.journal)
        };
        let sans = glisser(false, false);
        assert_ne!(sans.0, View3d::default().camera);
        assert_eq!(sans.1, ["camera"]);
        assert_eq!(glisser(true, false), sans, "par-dessus un bouton");
        assert_eq!(glisser(false, true), sans, "les boutons apparaissent pendant le geste");

        let mut e = Essai::new(panneau_3d, Doc { choisies: true, ..Default::default() });
        let avant = e.doc.vue.camera;
        let depart = e.elements()[2].center();
        e.appuyer(mouse::Button::Left, depart);
        e.bouger(Point::new(300.0, 100.0));
        e.relacher(mouse::Button::Left, Point::new(300.0, 100.0));
        assert_eq!(e.doc.vue.camera, avant);
        assert!(e.doc.journal.is_empty(), "{:?}", e.doc.journal);
        // Ni la molette ; mais les touches restent a la vue.
        let cran = Event::Mouse(mouse::Event::WheelScrolled { delta: mouse::ScrollDelta::Lines { x: 0.0, y: 1.0 } });
        e.envoyer(cran.clone(), depart);
        assert_eq!(e.doc.vue.camera, avant);
        e.envoyer(cran, Point::new(300.0, 100.0));
        assert_ne!(e.doc.vue.camera, avant);
        e.doc.journal.clear();
        e.doc.vue.set_key_events(true);
        let key = keyboard::Key::Character("m".into());
        let touche = keyboard::Event::KeyPressed {
            key: key.clone(),
            modified_key: key,
            physical_key: keyboard::key::Physical::Code(keyboard::key::Code::KeyM),
            location: keyboard::Location::Standard,
            modifiers: keyboard::Modifiers::empty(),
            text: None,
            repeat: false,
        };
        e.envoyer(Event::Keyboard(touche), depart);
        assert_eq!(e.doc.journal, ["touche"]);
    }

    /// Les quatre coins, a 8 px des bords, decales de ce que la vue y montre ;
    /// deux appels pour un coin se suivent.
    #[test]
    fn les_coins_et_leurs_reserves() {
        fn partout(p: &mut Panel<'_, Doc>) {
            for c in [Corner::TopLeft, Corner::TopRight, Corner::BottomLeft, Corner::BottomRight] {
                p.add_overlay(c, |p| { p.add_gap(30.0); });
                p.add_overlay(c, |p| { p.set_spacing(0); p.add_button("Bouton", |_| {}); });
            }
        }
        fn en_3d(p: &mut Panel<'_, Doc>, d: &Doc) {
            p.set_padding(0);
            p.add_view3d(&d.vue, |d: &mut Doc| &mut d.vue, |_, _| {});
            partout(p);
        }
        fn en_2d(p: &mut Panel<'_, Doc>, d: &Doc) {
            p.set_padding(0);
            p.add_view2d(&d.plan, |d: &mut Doc| &mut d.plan, |_, _| {});
            partout(p);
        }
        // L'ecart aux bords de chaque coin, en x puis en y.
        let ecarts = |remplir: fn(&mut Panel<'_, Doc>, &Doc), doc: &Doc| {
            let r = places(remplir, doc).0;
            assert!(r.iter().all(|r| r.height > 45.0 && r.width > 40.0), "l'espace puis le bouton : {r:?}");
            [(r[0].x, r[0].y), (600.0 - r[1].x - r[1].width, r[1].y), (r[2].x, 400.0 - r[2].y - r[2].height), (600.0 - r[3].x - r[3].width, 400.0 - r[3].y - r[3].height)].map(|(x, y): (f32, f32)| (x.round(), y.round()))
        };
        let mut doc = Doc::default();
        let m = MARGE;
        assert_eq!(ecarts(en_3d, &doc), [(m, m); 4]);
        doc.vue.set_background_picker(true);
        doc.vue.set_render_style_picker(true);
        doc.vue.set_caption(Some("une\ndeux".to_string()));
        let e = ecarts(en_3d, &doc);
        assert_eq!(e[1], (m + 64.0, m), "a gauche des deux icones");
        assert!(e[0].0 == m && e[0].1 > m + 30.0, "sous la legende : {e:?}");
        assert_eq!((e[2], e[3]), ((m, m), (m, m)));
        let e = ecarts(en_2d, &doc);
        assert_eq!((e[0], e[1], e[2], e[3]), ((m, m), (m, m), (m, m + 32.0), (m, m)), "au-dessus de l'echelle");
        doc.plan.show_scale_bar(false);
        assert_eq!(ecarts(en_2d, &doc), [(m, m); 4]);
    }

    #[test]
    #[should_panic(expected = "ajouter d'abord la vue")]
    fn sans_vue_rien_ou_poser() {
        let actions: Actions<Doc> = RefCell::new(vec![]);
        Panel::new(&actions, false).add_overlay(Corner::TopLeft, |_| {});
    }

    /// RUSTUI_CAPTURE=dossier : les elements poses sur une vue 2D, en PNG.
    #[test]
    fn capture_des_elements_poses() {
        fn remplir(p: &mut Panel<'_, Doc>, d: &Doc) {
            panneau_2d(p, d);
            p.add_overlay(Corner::TopRight, |p| {
                p.add_button("Court", |_| {});
                p.add_button("Un bouton plus long", |_| {});
            });
            p.add_overlay(Corner::BottomRight, |p| {
                p.set_background(PANEL_BG);
                p.set_padding(8);
                p.add_text("sur un fond");
            });
        }
        let Some(dossier) = std::env::var_os("RUSTUI_CAPTURE") else { return };
        let actions: Actions<Doc> = RefCell::new(vec![]);
        let mut panneau = Panel::new(&actions, false);
        remplir(&mut panneau, &Doc { choisies: true, ..Default::default() });
        crate::testing::capture_png(&mut panneau.into_element(PANEL_BG), 600, 400, &std::path::PathBuf::from(dossier).join("elements_poses.png"));
    }
}
