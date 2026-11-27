//! Enveloppe un element et signale sa taille apres la mise en page : au
//! premier affichage, puis a chaque changement (`Window::on_resize`,
//! `Panel::on_resize`). La mise en page ne peut pas envoyer de message : la
//! taille y est retenue, et envoyee au prochain evenement (le dessin de
//! l'image qui suit en est un).

use iced::advanced::layout::{self, Layout};
use iced::advanced::widget::{Operation, Tree, tree};
use iced::advanced::{Clipboard, Shell, Widget, overlay, renderer};
use iced::{Element, Event, Length, Rectangle, Size, Vector, mouse};

import { Msg } from "./Panel.rsc";

/// La taille vue a la derniere mise en page, et la derniere envoyee.
#[derive(Default)]
struct Etat {
    vue: Option<Size>,
    envoyee: Option<Size>,
}

pub(crate) class Mesure<'a, Theme, Renderer> {
    contenu: Element<'a, Msg, Theme, Renderer>,
    message: Box<dyn Fn(Size) -> Msg + 'a>,

    pub(crate) fn new(contenu: impl Into<Element<'a, Msg, Theme, Renderer>>, message: impl Fn(Size) -> Msg + 'a) -> Self {
        Mesure { contenu: contenu.into(), message: Box::new(message) }
    }

    impl Widget<Msg, Theme, Renderer>
    where
        Renderer: iced::advanced::Renderer,
    {
        fn tag(&self) -> tree::Tag {
            tree::Tag::of::<Etat>()
        }

        fn state(&self) -> tree::State {
            tree::State::new(Etat::default())
        }

        fn size(&self) -> Size<Length> {
            self.contenu.as_widget().size()
        }

        fn size_hint(&self) -> Size<Length> {
            self.contenu.as_widget().size_hint()
        }

        fn children(&self) -> Vec<Tree> {
            vec![Tree::new(&self.contenu)]
        }

        fn diff(&self, tree: &mut Tree) {
            tree.diff_children(std::slice::from_ref(&self.contenu));
        }

        fn layout(&mut self, tree: &mut Tree, renderer: &Renderer, limits: &layout::Limits) -> layout::Node {
            let noeud = self.contenu.as_widget_mut().layout(&mut tree.children[0], renderer, limits);
            tree.state.downcast_mut::<Etat>().vue = Some(noeud.size());
            noeud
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
            let etat = tree.state.downcast_mut::<Etat>();
            if let Some(vue) = etat.vue
                && etat.envoyee != Some(vue)
            {
                etat.envoyee = Some(vue);
                shell.publish((self.message)(vue));
            }
            self.contenu.as_widget_mut().update(&mut tree.children[0], event, layout, cursor, renderer, clipboard, shell, viewport)
        }

        fn draw(&self, tree: &Tree, renderer: &mut Renderer, theme: &Theme, style: &renderer::Style, layout: Layout<'_>, cursor: mouse::Cursor, viewport: &Rectangle) {
            self.contenu.as_widget().draw(&tree.children[0], renderer, theme, style, layout, cursor, viewport);
        }

        fn mouse_interaction(&self, tree: &Tree, layout: Layout<'_>, cursor: mouse::Cursor, viewport: &Rectangle, renderer: &Renderer) -> mouse::Interaction {
            self.contenu.as_widget().mouse_interaction(&tree.children[0], layout, cursor, viewport, renderer)
        }

        fn overlay<'b>(&'b mut self, tree: &'b mut Tree, layout: Layout<'b>, renderer: &Renderer, viewport: &Rectangle, translation: Vector) -> Option<overlay::Element<'b, Msg, Theme, Renderer>> {
            self.contenu.as_widget_mut().overlay(&mut tree.children[0], layout, renderer, viewport, translation)
        }
    }
}

impl<'a, Theme: 'a, Renderer: iced::advanced::Renderer + 'a> From<Mesure<'a, Theme, Renderer>> for Element<'a, Msg, Theme, Renderer> {
    fn from(m: Mesure<'a, Theme, Renderer>) -> Self {
        Element::new(m)
    }
}
