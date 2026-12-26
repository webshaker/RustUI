//! `Repere` : enveloppe transparente d'un element de panneau, pour retrouver
//! son rectangle a l'ecran (`Window::add_automation`). Il ne change rien a
//! l'arbre des widgets (meme etat, memes enfants que l'element) ; il se
//! signale seulement aux operations qui le parcourent (`Arpenteur`).

use iced::advanced::layout::{self, Layout};
use iced::advanced::widget::{Operation, Tree, tree};
use iced::advanced::{Clipboard, Shell, Widget, overlay, renderer};
use iced::{Element, Event, Length, Rectangle, Size, Vector, mouse};

import { Msg } from "./Panel.rsc";

/// La cle d'un element, telle qu'un `Repere` la donne a `Operation::custom`.
pub(crate) struct CleRepere(pub(crate) String);

pub(crate) class Repere<'a, Theme, Renderer> {
    contenu: Element<'a, Msg, Theme, Renderer>,
    cle: CleRepere,

    pub(crate) fn new(contenu: impl Into<Element<'a, Msg, Theme, Renderer>>, cle: String) -> Self {
        Repere { contenu: contenu.into(), cle: CleRepere(cle) }
    }

    impl Widget<Msg, Theme, Renderer>
    where
        Renderer: iced::advanced::Renderer,
    {
        fn tag(&self) -> tree::Tag {
            self.contenu.as_widget().tag()
        }

        fn state(&self) -> tree::State {
            self.contenu.as_widget().state()
        }

        fn children(&self) -> Vec<Tree> {
            self.contenu.as_widget().children()
        }

        fn diff(&self, tree: &mut Tree) {
            self.contenu.as_widget().diff(tree);
        }

        fn size(&self) -> Size<Length> {
            self.contenu.as_widget().size()
        }

        fn size_hint(&self) -> Size<Length> {
            self.contenu.as_widget().size_hint()
        }

        fn layout(&mut self, tree: &mut Tree, renderer: &Renderer, limits: &layout::Limits) -> layout::Node {
            self.contenu.as_widget_mut().layout(tree, renderer, limits)
        }

        fn operate(&mut self, tree: &mut Tree, layout: Layout<'_>, renderer: &Renderer, operation: &mut dyn Operation) {
            operation.custom(None, layout.bounds(), &mut self.cle);
            self.contenu.as_widget_mut().operate(tree, layout, renderer, operation);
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
            self.contenu.as_widget_mut().update(tree, event, layout, cursor, renderer, clipboard, shell, viewport)
        }

        fn draw(&self, tree: &Tree, renderer: &mut Renderer, theme: &Theme, style: &renderer::Style, layout: Layout<'_>, cursor: mouse::Cursor, viewport: &Rectangle) {
            self.contenu.as_widget().draw(tree, renderer, theme, style, layout, cursor, viewport);
        }

        fn mouse_interaction(&self, tree: &Tree, layout: Layout<'_>, cursor: mouse::Cursor, viewport: &Rectangle, renderer: &Renderer) -> mouse::Interaction {
            self.contenu.as_widget().mouse_interaction(tree, layout, cursor, viewport, renderer)
        }

        fn overlay<'b>(&'b mut self, tree: &'b mut Tree, layout: Layout<'b>, renderer: &Renderer, viewport: &Rectangle, translation: Vector) -> Option<overlay::Element<'b, Msg, Theme, Renderer>> {
            self.contenu.as_widget_mut().overlay(tree, layout, renderer, viewport, translation)
        }
    }
}

impl<'a, Theme: 'a, Renderer: iced::advanced::Renderer + 'a> From<Repere<'a, Theme, Renderer>> for Element<'a, Msg, Theme, Renderer> {
    fn from(r: Repere<'a, Theme, Renderer>) -> Self {
        Element::new(r)
    }
}
