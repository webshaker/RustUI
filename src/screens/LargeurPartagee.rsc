//! `LargeurPartagee` : la largeur d'un tableau qui defile de cote. Dans un
//! `scrollable` horizontal, le contenu ne connait pas la largeur visible
//! (elle y est infinie) : `mesure` la releve au-dessus du defilement, et
//! `au_moins` la reprend dessous, sans descendre sous le minimum des
//! colonnes. Le drapeau partage est mis a jour a chaque mise en page, la
//! mesure avant le contenu.

use std::cell::Cell;
use std::rc::Rc;

use iced::advanced::layout::{self, Layout};
use iced::advanced::widget::{Operation, Tree};
use iced::advanced::{Clipboard, Shell, Widget, renderer};
use iced::{Element, Event, Length, Rectangle, Renderer, Size, Theme, mouse};

import { Msg } from "./Panel.rsc";

pub(crate) class LargeurPartagee<'a> {
    contenu: Element<'a, Msg>,
    largeur: Rc<Cell<f32>>,
    /// `None` : releve la largeur ; `Some(min)` : la reprend, `min` au moins.
    min: Option<f32>,

    /// Releve la largeur donnee a `contenu` (toute la place).
    pub(crate) fn mesure(contenu: impl Into<Element<'a, Msg>>, largeur: Rc<Cell<f32>>) -> Self {
        LargeurPartagee { contenu: contenu.into(), largeur, min: None }
    }

    /// `contenu` a la largeur relevee, `min` pixels au moins.
    pub(crate) fn au_moins(contenu: impl Into<Element<'a, Msg>>, largeur: Rc<Cell<f32>>, min: f32) -> Self {
        LargeurPartagee { contenu: contenu.into(), largeur, min: Some(min) }
    }

    impl Widget<Msg, Theme, Renderer> {
        fn size(&self) -> Size<Length> {
            match self.min {
                None => Size::new(Length::Fill, Length::Fill),
                Some(_) => Size::new(Length::Shrink, Length::Fill),
            }
        }

        fn children(&self) -> Vec<Tree> {
            vec![Tree::new(&self.contenu)]
        }

        fn diff(&self, tree: &mut Tree) {
            tree.diff_children(std::slice::from_ref(&self.contenu));
        }

        fn layout(&mut self, tree: &mut Tree, renderer: &Renderer, limits: &layout::Limits) -> layout::Node {
            let max = limits.max();
            let n = match self.min {
                None => {
                    let taille = limits.resolve(Length::Fill, Length::Fill, Size::ZERO);
                    self.largeur.set(taille.width);
                    self.contenu.as_widget_mut().layout(&mut tree.children[0], renderer, &layout::Limits::new(Size::ZERO, taille))
                }
                Some(min) => {
                    let mut l = self.largeur.get();
                    if !l.is_finite() {
                        l = 0.0;
                    }
                    let l = l.max(min);
                    let h = if max.height.is_finite() { max.height } else { 0.0 };
                    self.contenu.as_widget_mut().layout(&mut tree.children[0], renderer, &layout::Limits::new(Size::new(l, 0.0), Size::new(l, h)))
                }
            };
            layout::Node::with_children(n.size(), vec![n])
        }

        fn operate(&mut self, tree: &mut Tree, layout: Layout<'_>, renderer: &Renderer, operation: &mut dyn Operation) {
            if let Some(enfant) = layout.children().next() {
                self.contenu.as_widget_mut().operate(&mut tree.children[0], enfant, renderer, operation);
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
            if let Some(enfant) = layout.children().next() {
                self.contenu.as_widget_mut().update(&mut tree.children[0], event, enfant, cursor, renderer, clipboard, shell, viewport);
            }
        }

        fn draw(&self, tree: &Tree, renderer: &mut Renderer, theme: &Theme, style: &renderer::Style, layout: Layout<'_>, cursor: mouse::Cursor, viewport: &Rectangle) {
            if let Some(enfant) = layout.children().next() {
                self.contenu.as_widget().draw(&tree.children[0], renderer, theme, style, enfant, cursor, viewport);
            }
        }

        fn mouse_interaction(&self, tree: &Tree, layout: Layout<'_>, cursor: mouse::Cursor, viewport: &Rectangle, renderer: &Renderer) -> mouse::Interaction {
            match layout.children().next() {
                Some(enfant) => self.contenu.as_widget().mouse_interaction(&tree.children[0], enfant, cursor, viewport, renderer),
                None => mouse::Interaction::None,
            }
        }
    }
}

impl<'a> From<LargeurPartagee<'a>> for Element<'a, Msg> {
    fn from(l: LargeurPartagee<'a>) -> Self {
        Element::new(l)
    }
}
