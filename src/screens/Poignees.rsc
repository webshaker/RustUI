//! Les poignees d'un `Splitter` : la bordure entre deux places se tire a la
//! souris. Le widget enveloppe la ligne (ou colonne) des places, dont les
//! enfants alternent place, separateur, place... ; il lit leur taille dans la
//! mise en page et, pendant qu'on tire, envoie les nouvelles parts au moteur.
//! Seules les deux places voisines de la bordure changent de taille.

use iced::advanced::layout::{self, Layout};
use iced::advanced::widget::{Operation, Tree, tree};
use iced::advanced::{Clipboard, Shell, Widget, overlay, renderer};
use iced::{Element, Event, Length, Rectangle, Size, Vector, mouse};

use crate::colors::*;
import { Msg } from "./Panel.rsc";
import { Direction } from "./Screen.rsc";

/// Demi-largeur de la zone ou l'on attrape une bordure, en pixels.
const PRISE: f32 = 3.0;

/// Une place du decoupage, telle qu'affichee.
#[derive(Debug, Clone, Copy)]
pub(crate) struct Place {
    /// Son rang parmi les enfants du `Splitter` (les places cachees n'ont pas de `Place`).
    pub(crate) enfant: usize,
    /// Elle prend une part de la place (et non une taille fixe) : seules ces places se tirent.
    pub(crate) part: bool,
    /// Sa taille minimale, en pixels.
    pub(crate) min: f32,
}

pub(crate) class Poignees<'a, Theme, Renderer> {
    contenu: Element<'a, Msg, Theme, Renderer>,
    direction: Direction,
    places: Vec<Place>,
    /// Le decoupage, dans le registre du moteur (`Msg::Resize`).
    split: usize,

    pub(crate) fn new(contenu: impl Into<Element<'a, Msg, Theme, Renderer>>, direction: Direction, places: Vec<Place>, split: usize) -> Self {
        Poignees { contenu: contenu.into(), direction, places, split }
    }

    /// Position le long de l'axe du decoupage.
    fn axe(&self, p: iced::Point) -> f32 {
        match self.direction {
            Direction::Horizontal => p.x,
            Direction::Vertical => p.y,
        }
    }

    /// Debut et longueur d'un rectangle le long de l'axe.
    fn segment(&self, r: Rectangle) -> (f32, f32) {
        match self.direction {
            Direction::Horizontal => (r.x, r.width),
            Direction::Vertical => (r.y, r.height),
        }
    }

    /// La bordure `k` (apres la place `k`) s'attrape : ses deux voisines prennent une part.
    fn mobile(&self, k: usize) -> bool {
        k + 1 < self.places.len() && self.places[k].part && self.places[k + 1].part
    }

    /// La zone ou l'on attrape la bordure `k`.
    fn zone(&self, layout: Layout<'_>, k: usize) -> Option<Rectangle> {
        let sep = layout.children().nth(2 * k + 1)?.bounds();
        Some(match self.direction {
            Direction::Horizontal => Rectangle { x: sep.x - PRISE, width: sep.width + 2.0 * PRISE, ..sep },
            Direction::Vertical => Rectangle { y: sep.y - PRISE, height: sep.height + 2.0 * PRISE, ..sep },
        })
    }

    /// La bordure sous le curseur, s'il y en a une qui s'attrape.
    fn sous(&self, layout: Layout<'_>, cursor: mouse::Cursor) -> Option<usize> {
        let p = cursor.position()?;
        (0..self.places.len()).find(|&k| self.mobile(k) && self.zone(layout, k).is_some_and(|z| z.contains(p)))
    }

    fn curseur(&self) -> mouse::Interaction {
        match self.direction {
            Direction::Horizontal => mouse::Interaction::ResizingHorizontally,
            Direction::Vertical => mouse::Interaction::ResizingVertically,
        }
    }

    /// Les nouvelles parts quand la bordure `k` arrive en `position` : chaque
    /// place qui prend une part recoit sa taille actuelle en pixels (les parts
    /// restent ainsi proportionnelles a ce qu'on voit), les deux voisines se
    /// partagent leur total.
    fn parts(&self, layout: Layout<'_>, k: usize, position: f32) -> Option<Vec<(usize, u16)>> {
        let tailles: Vec<(f32, f32)> = layout.children().step_by(2).map(|l| self.segment(l.bounds())).collect();
        let (debut, a) = *tailles.get(k)?;
        let (_, b) = *tailles.get(k + 1)?;
        let total = a + b;
        let (min_a, min_b) = (self.places[k].min, self.places[k + 1].min);
        if total < min_a + min_b {
            return None;
        }
        let nouvelle = (position - debut).clamp(min_a, total - min_b);
        let parts = self
            .places
            .iter()
            .zip(&tailles)
            .enumerate()
            .filter(|(_, (p, _))| p.part)
            .map(|(m, (p, &(_, t)))| {
                let t = if m == k {
                    nouvelle
                } else if m == k + 1 {
                    total - nouvelle
                } else {
                    t
                };
                (p.enfant, t.round().clamp(1.0, u16::MAX as f32) as u16)
            })
            .collect();
        Some(parts)
    }

    impl Widget<Msg, Theme, Renderer>
    where
        Renderer: iced::advanced::Renderer,
    {
        fn size(&self) -> Size<Length> {
            self.contenu.as_widget().size()
        }

        fn size_hint(&self) -> Size<Length> {
            self.contenu.as_widget().size_hint()
        }

        fn tag(&self) -> tree::Tag {
            tree::Tag::of::<Etat>()
        }

        fn state(&self) -> tree::State {
            tree::State::new(Etat::default())
        }

        fn children(&self) -> Vec<Tree> {
            vec![Tree::new(&self.contenu)]
        }

        fn diff(&self, tree: &mut Tree) {
            tree.diff_children(std::slice::from_ref(&self.contenu));
        }

        // La mise en page est celle du contenu, telle quelle : `layout` designe
        // donc directement la ligne des places.
        fn layout(&mut self, tree: &mut Tree, renderer: &Renderer, limits: &layout::Limits) -> layout::Node {
            self.contenu.as_widget_mut().layout(&mut tree.children[0], renderer, limits)
        }

        fn operate(&mut self, tree: &mut Tree, layout: Layout<'_>, renderer: &Renderer, operation: &mut dyn Operation) {
            self.contenu.as_widget_mut().operate(&mut tree.children[0], layout, renderer, operation);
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
            let tiree = tree.state.downcast_ref::<Etat>().tiree;
            match (&event, tiree) {
                (Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left)), None) => {
                    if let (Some(k), Some(p)) = (self.sous(layout, cursor), cursor.position()) {
                        let bordure = layout.children().nth(2 * k + 1).map(|l| self.segment(l.bounds()).0).unwrap_or(0.0);
                        tree.state.downcast_mut::<Etat>().tiree = Some((k, self.axe(p) - bordure));
                        return shell.capture_event();
                    }
                }
                (Event::Mouse(mouse::Event::CursorMoved { position }), Some((k, ecart))) => {
                    if let Some(parts) = self.parts(layout, k, self.axe(*position) - ecart) {
                        shell.publish(Msg::Resize(self.split, parts));
                    }
                    return shell.capture_event();
                }
                (Event::Mouse(mouse::Event::ButtonReleased(mouse::Button::Left)), Some(_)) => {
                    tree.state.downcast_mut::<Etat>().tiree = None;
                    shell.publish(Msg::ResizeEnd(self.split));
                    return shell.capture_event();
                }
                _ => {}
            }
            self.contenu.as_widget_mut().update(&mut tree.children[0], event, layout, cursor, renderer, clipboard, shell, viewport)
        }

        fn draw(&self, tree: &Tree, renderer: &mut Renderer, theme: &Theme, style: &renderer::Style, layout: Layout<'_>, cursor: mouse::Cursor, viewport: &Rectangle) {
            self.contenu.as_widget().draw(&tree.children[0], renderer, theme, style, layout, cursor, viewport);
            // La bordure tiree, ou survolee, s'eclaire.
            let etat = tree.state.downcast_ref::<Etat>();
            if let Some(k) = etat.tiree.map(|(k, _)| k).or_else(|| self.sous(layout, cursor))
                && let Some(sep) = layout.children().nth(2 * k + 1)
            {
                let b = sep.bounds();
                let r = match self.direction {
                    Direction::Horizontal => Rectangle { x: b.x - 1.0, width: b.width + 2.0, ..b },
                    Direction::Vertical => Rectangle { y: b.y - 1.0, height: b.height + 2.0, ..b },
                };
                renderer.with_layer(*viewport, |renderer| {
                    renderer.fill_quad(renderer::Quad { bounds: r, ..Default::default() }, SELECTION);
                });
            }
        }

        fn mouse_interaction(&self, tree: &Tree, layout: Layout<'_>, cursor: mouse::Cursor, viewport: &Rectangle, renderer: &Renderer) -> mouse::Interaction {
            if tree.state.downcast_ref::<Etat>().tiree.is_some() || self.sous(layout, cursor).is_some() {
                return self.curseur();
            }
            self.contenu.as_widget().mouse_interaction(&tree.children[0], layout, cursor, viewport, renderer)
        }

        fn overlay<'b>(&'b mut self, tree: &'b mut Tree, layout: Layout<'b>, renderer: &Renderer, viewport: &Rectangle, translation: Vector) -> Option<overlay::Element<'b, Msg, Theme, Renderer>> {
            self.contenu.as_widget_mut().overlay(&mut tree.children[0], layout, renderer, viewport, translation)
        }
    }
}

#[derive(Default)]
struct Etat {
    /// La bordure tiree (entre la place `k` et `k + 1`), et l'ecart entre le
    /// curseur et la bordure au moment ou on l'a attrapee.
    tiree: Option<(usize, f32)>,
}

impl<'a, Theme: 'a, Renderer: iced::advanced::Renderer + 'a> From<Poignees<'a, Theme, Renderer>> for Element<'a, Msg, Theme, Renderer> {
    fn from(p: Poignees<'a, Theme, Renderer>) -> Self {
        Element::new(p)
    }
}
