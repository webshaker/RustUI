//! `LigneGrille` : une ligne d'une grille (`Panel::add_grid`). Elle dispose
//! elle-meme ses cellules sur les colonnes (fixes ou a parts), une cellule
//! pouvant en couvrir plusieurs (fusionnees) ; son fond, son survol, un trait
//! fin dessous ; et, si elle a une cle, le clic : la ligne, la colonne sous
//! le curseur, le bouton, le double clic et les touches tenues.

use std::sync::Arc;
use std::time::{Duration, Instant};

use iced::advanced::layout::{self, Layout};
use iced::advanced::widget::{Operation, Tree, tree};
use iced::advanced::{Clipboard, Shell, Widget, renderer};
use iced::advanced::renderer::Renderer as _;
use iced::keyboard::{self, Modifiers};
use iced::{Color, Element, Event, Length, Point, Rectangle, Renderer, Size, Theme, mouse};

import { Msg, Payload } from "./Panel.rsc";
import { Largeur } from "./TableColumn.rsc";
import { BARRE, HAUTEUR_LIGNE } from "./Table.rsc";
import { GridButton } from "./Grid.rsc";

/// Le trait fin sous chaque ligne.
const TRAIT: Color = Color::from_rgba(1.0, 1.0, 1.0, 0.07);
/// Le voile d'une ligne cliquable survolee.
const SURVOL: Color = Color::from_rgba(1.0, 1.0, 1.0, 0.07);
/// Deux clics du meme bouton sur la meme ligne, a moins de ce temps et de
/// cette distance (pixels) : un double clic.
const DOUBLE_CLIC: Duration = Duration::from_millis(400);
const SEUIL_DOUBLE: f32 = 6.0;

/// Ce que publie un clic : la ligne (son rang dans la grille), la colonne, le
/// bouton, double clic, les touches.
pub(crate) type ClicGrille = (usize, usize, GridButton, bool, Modifiers);

/// La largeur de chaque colonne pour une ligne de `total` pixels : les fixes,
/// puis le reste (moins la place de la barre de defilement) partage selon les
/// parts. La meme pour toutes les lignes : les colonnes s'alignent.
pub(crate) fn largeurs_colonnes(colonnes: &[Largeur], total: f32) -> Vec<f32> {
    let fixe: f32 = colonnes.iter().map(|c| if let Largeur::Fixe(px) = c { *px } else { 0.0 }).sum();
    let parts: f32 = colonnes.iter().map(|c| if let Largeur::Part { part, .. } = c { f32::from(*part) } else { 0.0 }).sum();
    let reste = (total - BARRE - fixe).max(0.0);
    colonnes
        .iter()
        .map(|c| match c {
            Largeur::Fixe(px) => *px,
            Largeur::Part { part, .. } => reste * f32::from(*part) / parts.max(1.0),
        })
        .collect()
}

#[derive(Default)]
struct Etat {
    touches: Modifiers,
    survolee: bool,
    /// Le dernier clic sur la ligne, pour le double clic.
    dernier: Option<(Instant, Point, GridButton)>,
}

pub(crate) class LigneGrille<'a> {
    cellules: Vec<Element<'a, Msg>>,
    /// Pour chaque cellule : sa premiere colonne et le nombre de colonnes couvertes.
    places: Vec<(usize, usize)>,
    colonnes: Arc<[Largeur]>,
    fond: Color,
    /// L'action (`Msg::Event`) et le rang de la ligne, si elle a une cle.
    clic: Option<(usize, usize)>,

    /// `cellules` et leurs `places` (premiere colonne, nombre), qui couvrent
    /// les colonnes de gauche a droite.
    pub(crate) fn new(cellules: Vec<Element<'a, Msg>>, places: Vec<(usize, usize)>, colonnes: Arc<[Largeur]>, fond: Color, clic: Option<(usize, usize)>) -> Self {
        LigneGrille { cellules, places, colonnes, fond, clic }
    }

    /// La colonne sous `x` (la premiere d'une cellule fusionnee ; dans la
    /// place de la barre, celle de la derniere cellule).
    fn colonne_sous(&self, layout: Layout<'_>, x: f32) -> usize {
        for (cellule, &(debut, _)) in layout.children().zip(&self.places) {
            let b = cellule.bounds();
            if x < b.x + b.width {
                return debut;
            }
        }
        self.places.last().map_or(0, |&(debut, _)| debut)
    }

    impl Widget<Msg, Theme, Renderer> {
        fn tag(&self) -> tree::Tag {
            tree::Tag::of::<Etat>()
        }

        fn state(&self) -> tree::State {
            tree::State::new(Etat::default())
        }

        fn size(&self) -> Size<Length> {
            Size::new(Length::Fill, Length::Fixed(HAUTEUR_LIGNE))
        }

        fn children(&self) -> Vec<Tree> {
            self.cellules.iter().map(Tree::new).collect()
        }

        fn diff(&self, tree: &mut Tree) {
            tree.diff_children(&self.cellules);
        }

        fn layout(&mut self, tree: &mut Tree, renderer: &Renderer, limits: &layout::Limits) -> layout::Node {
            let total = limits.max().width;
            let largeurs = largeurs_colonnes(&self.colonnes, if total.is_finite() { total } else { 0.0 });
            let debuts: Vec<f32> = largeurs.iter().scan(0.0, |x, l| {
                let d = *x;
                *x += l;
                Some(d)
            }).collect();
            let mut enfants = vec![];
            for ((cellule, arbre), &(debut, n)) in self.cellules.iter_mut().zip(&mut tree.children).zip(&self.places) {
                let l: f32 = largeurs[debut..debut + n].iter().sum();
                let taille = Size::new(l, HAUTEUR_LIGNE);
                let noeud = cellule.as_widget_mut().layout(arbre, renderer, &layout::Limits::new(taille, taille));
                enfants.push(noeud.move_to(Point::new(debuts[debut], 0.0)));
            }
            let largeur = if total.is_finite() { total } else { largeurs.iter().sum::<f32>() + BARRE };
            layout::Node::with_children(Size::new(largeur, HAUTEUR_LIGNE), enfants)
        }

        fn operate(&mut self, tree: &mut Tree, layout: Layout<'_>, renderer: &Renderer, operation: &mut dyn Operation) {
            for ((cellule, arbre), l) in self.cellules.iter_mut().zip(&mut tree.children).zip(layout.children()) {
                cellule.as_widget_mut().operate(arbre, l, renderer, operation);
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
            shell: &mut Shell<'_, Msg>,
            viewport: &Rectangle,
        ) {
            for ((cellule, arbre), l) in self.cellules.iter_mut().zip(&mut tree.children).zip(layout.children()) {
                cellule.as_widget_mut().update(arbre, event, l, cursor, renderer, clipboard, shell, viewport);
            }
            if shell.is_event_captured() {
                return;
            }
            let dessus = self.clic.is_some() && cursor.is_over(layout.bounds());
            let colonne = cursor.position().map(|p| self.colonne_sous(layout, p.x));
            let etat = tree.state.downcast_mut::<Etat>();
            match event {
                Event::Keyboard(keyboard::Event::ModifiersChanged(m)) => etat.touches = *m,
                Event::Mouse(mouse::Event::ButtonPressed(b)) if dessus => {
                    let bouton = match b {
                        mouse::Button::Left => Some(GridButton::Left),
                        mouse::Button::Right => Some(GridButton::Right),
                        _ => None,
                    };
                    if let (Some(bouton), Some((action, rang)), Some(colonne), Some(p)) = (bouton, self.clic, colonne, cursor.position()) {
                        let maintenant = Instant::now();
                        let double = etat
                            .dernier
                            .is_some_and(|(t, q, b)| b == bouton && maintenant.duration_since(t) < DOUBLE_CLIC && p.distance(q) < SEUIL_DOUBLE);
                        // Apres un double clic, le suivant recommence a un.
                        etat.dernier = if double { None } else { Some((maintenant, p, bouton)) };
                        let clic: ClicGrille = (rang, colonne, bouton, double, etat.touches);
                        shell.publish(Msg::Event(action, Payload(Arc::new(clic))));
                        shell.capture_event();
                    }
                }
                _ => {}
            }
            if dessus != etat.survolee {
                etat.survolee = dessus;
                shell.request_redraw();
            }
        }

        fn draw(&self, tree: &Tree, renderer: &mut Renderer, theme: &Theme, style: &renderer::Style, layout: Layout<'_>, cursor: mouse::Cursor, viewport: &Rectangle) {
            let b = layout.bounds();
            if self.fond.a > 0.0 {
                renderer.fill_quad(renderer::Quad { bounds: b, ..Default::default() }, self.fond);
            }
            if self.clic.is_some() && cursor.is_over(b) {
                renderer.fill_quad(renderer::Quad { bounds: b, ..Default::default() }, SURVOL);
            }
            renderer.fill_quad(renderer::Quad { bounds: Rectangle { y: b.y + b.height - 1.0, height: 1.0, ..b }, ..Default::default() }, TRAIT);
            for ((cellule, arbre), l) in self.cellules.iter().zip(&tree.children).zip(layout.children()) {
                cellule.as_widget().draw(arbre, renderer, theme, style, l, cursor, viewport);
            }
        }

        fn mouse_interaction(&self, tree: &Tree, layout: Layout<'_>, cursor: mouse::Cursor, viewport: &Rectangle, renderer: &Renderer) -> mouse::Interaction {
            if self.clic.is_some() && cursor.is_over(layout.bounds()) {
                return mouse::Interaction::Pointer;
            }
            self.cellules
                .iter()
                .zip(&tree.children)
                .zip(layout.children())
                .map(|((c, a), l)| c.as_widget().mouse_interaction(a, l, cursor, viewport, renderer))
                .max()
                .unwrap_or_default()
        }
    }
}

impl<'a> From<LigneGrille<'a>> for Element<'a, Msg> {
    fn from(l: LigneGrille<'a>) -> Self {
        Element::new(l)
    }
}
