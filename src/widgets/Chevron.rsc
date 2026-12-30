//! La fleche d'une entree de menu qui ouvre un sous-menu : un chevron vers la
//! droite, dessine en points ronds qui se chevauchent plutot qu'en caractere
//! (`›` est petit, et sa taille depend de la police).
//!
//! La couleur est celle du texte que le bouton transmet : l'entree grisee a
//! une fleche grisee.

use iced::advanced::layout::{self, Layout};
use iced::advanced::widget::Tree;
use iced::advanced::{Widget, renderer};
use iced::{Border, Element, Length, Rectangle, Size, mouse};

/// Largeur du chevron, sans marge : sa pointe touche le bord droit.
pub(crate) const LARGEUR_CHEVRON: f32 = 8.0;

/// Hauteur du chevron ; moins qu'une ligne de texte de 13, l'entree garde sa hauteur.
const HAUTEUR_CHEVRON: f32 = 13.0;

/// Epaisseur du trait.
const TRAIT: f32 = 2.0;

pub(crate) class Chevron {
    pub(crate) fn new() -> Self {
        Chevron {}
    }

    impl<Message, Theme, Renderer> Widget<Message, Theme, Renderer>
    where
        Renderer: iced::advanced::Renderer,
    {
        fn size(&self) -> Size<Length> {
            Size::new(Length::Fixed(LARGEUR_CHEVRON), Length::Fixed(HAUTEUR_CHEVRON))
        }

        fn layout(&mut self, _tree: &mut Tree, _renderer: &Renderer, _limits: &layout::Limits) -> layout::Node {
            layout::Node::new(Size::new(LARGEUR_CHEVRON, HAUTEUR_CHEVRON))
        }

        fn draw(&self, _tree: &Tree, renderer: &mut Renderer, _theme: &Theme, style: &renderer::Style, layout: Layout<'_>, _cursor: mouse::Cursor, _viewport: &Rectangle) {
            let b = layout.bounds();
            // De la pointe (t = 0) aux deux bouts (t = 1), un point tous les demi-pixels.
            let (dx, dy) = (b.width - TRAIT, (b.height - TRAIT) / 2.0);
            let n = (dx.hypot(dy) * 2.0).ceil() as i32;
            for i in -n..=n {
                let t = i as f32 / n as f32;
                let bounds = Rectangle { x: b.x + dx * (1.0 - t.abs()), y: b.y + dy * (1.0 + t), width: TRAIT, height: TRAIT };
                let quad = renderer::Quad { bounds, border: Border { radius: (TRAIT / 2.0).into(), ..Default::default() }, ..Default::default() };
                renderer.fill_quad(quad, style.text_color);
            }
        }
    }
}

impl<'a, Message, Theme, Renderer: iced::advanced::Renderer> From<Chevron> for Element<'a, Message, Theme, Renderer> {
    fn from(c: Chevron) -> Self {
        Element::new(c)
    }
}
