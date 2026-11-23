//! Le panneau ouvert d'un [`Deroulant`](super::Deroulant) : le calque iced
//! pose sous le bouton, rabattu dans la fenetre.

use iced::advanced::layout::{self, Layout};
use iced::advanced::widget::Tree;
use iced::advanced::{Clipboard, Shell, overlay, renderer};
use iced::keyboard::{self, key::Named};
use iced::{Element, Event, Point, Rectangle, Renderer, Size, Theme, event, mouse};

import { Ouvert } from "./Deroulant.rsc";

/// Ecart entre le bouton et le panneau.
const ECART: f32 = 2.0;

pub(crate) class PanneauDeroulant<'b, 'a, Message> {
    contenu: &'b mut Element<'a, Message>,
    arbre: &'b mut Tree,
    ouvert: &'b mut Ouvert,
    /// Le bouton, en coordonnees de la fenetre.
    ancre: Rectangle,

    pub(crate) fn new(contenu: &'b mut Element<'a, Message>, arbre: &'b mut Tree, ouvert: &'b mut Ouvert, ancre: Rectangle) -> Self {
        PanneauDeroulant { contenu, arbre, ouvert, ancre }
    }

    fn fermer(&mut self, shell: &mut Shell<'_, Message>) -> event::Status {
        self.ouvert.0 = false;
        shell.invalidate_layout();
        event::Status::Captured
    }

    impl overlay::Overlay<Message, Theme, Renderer> {
        fn layout(&mut self, renderer: &Renderer, bounds: Size) -> layout::Node {
            let noeud = self.contenu.as_widget().layout(self.arbre, renderer, &layout::Limits::new(Size::ZERO, bounds));
            let taille = noeud.size();
            let a = self.ancre;
            let x = a.x.min(bounds.width - taille.width).max(0.0);
            let dessous = a.y + a.height + ECART;
            let y = if dessous + taille.height <= bounds.height { dessous } else { (a.y - ECART - taille.height).max(0.0) };
            noeud.move_to(Point::new(x, y))
        }

        fn draw(&self, renderer: &mut Renderer, theme: &Theme, style: &renderer::Style, layout: Layout<'_>, cursor: mouse::Cursor) {
            let zone = layout.bounds();
            self.contenu.as_widget().draw(self.arbre, renderer, theme, style, layout, cursor, &zone);
        }

        fn on_event(&mut self, event: Event, layout: Layout<'_>, cursor: mouse::Cursor, renderer: &Renderer, clipboard: &mut dyn Clipboard, shell: &mut Shell<'_, Message>) -> event::Status {
            let zone = layout.bounds();
            match &event {
                Event::Keyboard(keyboard::Event::KeyPressed { key: keyboard::Key::Named(Named::Escape), .. }) => return self.fermer(shell),
                Event::Mouse(mouse::Event::ButtonPressed(_)) if !cursor.is_over(zone) => return self.fermer(shell),
                _ => {}
            }
            let relache = matches!(event, Event::Mouse(mouse::Event::ButtonReleased(mouse::Button::Left)));
            let statut = self.contenu.as_widget_mut().on_event(self.arbre, event, layout, cursor, renderer, clipboard, shell, &zone);
            // Une entree relachee a produit son message : le panneau se ferme.
            if relache && statut == event::Status::Captured {
                return self.fermer(shell);
            }
            statut
        }

        fn mouse_interaction(&self, layout: Layout<'_>, cursor: mouse::Cursor, viewport: &Rectangle, renderer: &Renderer) -> mouse::Interaction {
            self.contenu.as_widget().mouse_interaction(self.arbre, layout, cursor, viewport, renderer)
        }
    }
}
