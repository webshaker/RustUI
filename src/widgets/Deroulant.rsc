//! Un bouton qui deroule un panneau sous lui, par-dessus le reste de la
//! fenetre (un calque iced, comme la liste d'un `pick_list`).
//!
//! **Generique** : il ne connait que deux elements, le bouton et le panneau.
//! L'ouverture est un etat du widget (dans son `Tree`), pas de l'application :
//!
//! - un clic sur le bouton ouvre ou ferme le panneau ;
//! - une entree du panneau qui produit son message (un bouton relache dessus)
//!   le ferme ;
//! - un clic hors du panneau, ou Escape, le ferme seulement (l'evenement est
//!   pris : il ne passe ni a ce qui est dessous, ni aux raccourcis).
//!
//! Le panneau est pose sous le bouton, aligne a gauche, rabattu dans la
//! fenetre (au-dessus du bouton s'il n'y a pas la place dessous).

use iced::advanced::layout::{self, Layout};
use iced::advanced::widget::{Operation, Tree, tree};
use iced::advanced::{Clipboard, Shell, Widget, overlay, renderer};
use iced::{Element, Event, Length, Rectangle, Renderer, Size, Theme, Vector, mouse};

import { PanneauDeroulant } from "./PanneauDeroulant.rsc";

/// L'etat du widget : le panneau est-il ouvert ?
#[derive(Default)]
pub(crate) struct Ouvert(pub(crate) bool);

pub(crate) class Deroulant<'a, Message> {
    bouton: Element<'a, Message>,
    panneau: Element<'a, Message>,

    #[cfg_attr(not(feature = "image"), allow(dead_code))]
    pub(crate) fn new(bouton: impl Into<Element<'a, Message>>, panneau: impl Into<Element<'a, Message>>) -> Self {
        Deroulant { bouton: bouton.into(), panneau: panneau.into() }
    }

    impl Widget<Message, Theme, Renderer> {
        fn tag(&self) -> tree::Tag {
            tree::Tag::of::<Ouvert>()
        }

        fn state(&self) -> tree::State {
            tree::State::new(Ouvert::default())
        }

        fn children(&self) -> Vec<Tree> {
            vec![Tree::new(&self.bouton), Tree::new(&self.panneau)]
        }

        fn diff(&self, tree: &mut Tree) {
            tree.diff_children(&[&self.bouton, &self.panneau]);
        }

        fn size(&self) -> Size<Length> {
            self.bouton.as_widget().size()
        }

        fn size_hint(&self) -> Size<Length> {
            self.bouton.as_widget().size_hint()
        }

        fn layout(&mut self, tree: &mut Tree, renderer: &Renderer, limits: &layout::Limits) -> layout::Node {
            self.bouton.as_widget_mut().layout(&mut tree.children[0], renderer, limits)
        }

        fn draw(&self, tree: &Tree, renderer: &mut Renderer, theme: &Theme, style: &renderer::Style, layout: Layout<'_>, cursor: mouse::Cursor, viewport: &Rectangle) {
            self.bouton.as_widget().draw(&tree.children[0], renderer, theme, style, layout, cursor, viewport);
        }

        fn operate(&mut self, tree: &mut Tree, layout: Layout<'_>, renderer: &Renderer, operation: &mut dyn Operation) {
            self.bouton.as_widget_mut().operate(&mut tree.children[0], layout, renderer, operation);
        }

        fn update(
            &mut self,
            tree: &mut Tree,
            event: &Event,
            layout: Layout<'_>,
            cursor: mouse::Cursor,
            renderer: &Renderer,
            clipboard: &mut dyn Clipboard,
            shell: &mut Shell<'_, Message>,
            viewport: &Rectangle,
        ) {
            // Le clic sur le bouton ouvre (ou ferme) : le bouton ne le recoit
            // pas, il n'a pas d'action a lui.
            if matches!(event, Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left))) && cursor.is_over(layout.bounds()) {
                let ouvert = tree.state.downcast_mut::<Ouvert>();
                ouvert.0 = !ouvert.0;
                shell.invalidate_layout();
                return shell.capture_event();
            }
            self.bouton.as_widget_mut().update(&mut tree.children[0], event, layout, cursor, renderer, clipboard, shell, viewport)
        }

        fn mouse_interaction(&self, tree: &Tree, layout: Layout<'_>, cursor: mouse::Cursor, viewport: &Rectangle, renderer: &Renderer) -> mouse::Interaction {
            self.bouton.as_widget().mouse_interaction(&tree.children[0], layout, cursor, viewport, renderer)
        }

        fn overlay<'b>(&'b mut self, tree: &'b mut Tree, layout: Layout<'b>, renderer: &Renderer, viewport: &Rectangle, translation: Vector) -> Option<overlay::Element<'b, Message, Theme, Renderer>> {
            let Tree { state, children, .. } = tree;
            let ouvert = state.downcast_mut::<Ouvert>();
            let [arbre_bouton, arbre_panneau] = children.as_mut_slice() else { return None };
            if !ouvert.0 {
                // Ferme : la bulle du bouton, s'il en a une.
                return self.bouton.as_widget_mut().overlay(arbre_bouton, layout, renderer, viewport, translation);
            }
            let ancre = layout.bounds() + translation;
            Some(overlay::Element::new(Box::new(PanneauDeroulant::new(&mut self.panneau, arbre_panneau, ouvert, ancre))))
        }
    }
}

impl<'a, Message: 'a> From<Deroulant<'a, Message>> for Element<'a, Message> {
    fn from(d: Deroulant<'a, Message>) -> Self {
        Element::new(d)
    }
}
