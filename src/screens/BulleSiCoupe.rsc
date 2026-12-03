//! `BulleSiCoupe` : le contenu d'une infobulle qui n'apparait que si un
//! `TexteCoupe` est coupe (drapeau partage, mis a jour a sa mise en page).
//! Sinon : taille nulle, rien de dessine.

use std::cell::Cell;
use std::rc::Rc;

use iced::advanced::layout::{self, Layout};
use iced::advanced::widget::{Tree, Widget};
use iced::advanced::renderer;
use iced::{Element, Length, Rectangle, Renderer, Size, Theme, mouse};

pub(crate) class BulleSiCoupe<'a, Message> {
    contenu: Element<'a, Message>,
    coupe: Rc<Cell<bool>>,

    pub(crate) fn new(contenu: impl Into<Element<'a, Message>>, coupe: Rc<Cell<bool>>) -> Self {
        BulleSiCoupe { contenu: contenu.into(), coupe }
    }

    impl Widget<Message, Theme, Renderer> {
        fn size(&self) -> Size<Length> {
            self.contenu.as_widget().size()
        }

        fn children(&self) -> Vec<Tree> {
            vec![Tree::new(&self.contenu)]
        }

        fn diff(&self, tree: &mut Tree) {
            tree.diff_children(std::slice::from_ref(&self.contenu));
        }

        fn layout(&mut self, tree: &mut Tree, renderer: &Renderer, limits: &layout::Limits) -> layout::Node {
            if self.coupe.get() {
                let n = self.contenu.as_widget_mut().layout(&mut tree.children[0], renderer, limits);
                layout::Node::with_children(n.size(), vec![n])
            } else {
                layout::Node::new(Size::ZERO)
            }
        }

        fn draw(&self, tree: &Tree, renderer: &mut Renderer, theme: &Theme, style: &renderer::Style, layout: Layout<'_>, cursor: mouse::Cursor, viewport: &Rectangle) {
            if let Some(enfant) = layout.children().next() {
                self.contenu.as_widget().draw(&tree.children[0], renderer, theme, style, enfant, cursor, viewport);
            }
        }
    }
}

impl<'a, Message: 'a> From<BulleSiCoupe<'a, Message>> for Element<'a, Message> {
    fn from(b: BulleSiCoupe<'a, Message>) -> Self {
        Element::new(b)
    }
}
