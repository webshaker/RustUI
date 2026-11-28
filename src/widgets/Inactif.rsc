//! Un widget inactif : grise, sourd aux evenements. Pour ce qui n'a pas
//! d'etat inactif dans iced (`pick_list`, un widget de l'application...).
//!
//! ```ignore
//! let liste = pick_list(choix, choisi, |c| c);
//! p.add_widget(if atelier { rust_ui::disabled(liste) } else { liste.into() }, |d, c| d.choisir(c));
//! ```

use iced::advanced::layout::{self, Layout};
use iced::advanced::widget::{Operation, Tree};
use iced::advanced::{Clipboard, Shell, Widget, overlay, renderer};
use iced::{Color, Element, Event, Length, Rectangle, Size, Vector, mouse};
use crate::colors::PANEL_BG;

/// Le voile pose sur le widget : le fond des panneaux, aux deux tiers.
const VOILE: Color = Color { a: 0.65, ..PANEL_BG };

/// `element` grise (un voile du fond des panneaux par-dessus) et inerte :
/// ni clic, ni clavier, ni survol, ni menu deroule.
pub fn disabled<'a, Message: 'a>(element: impl Into<Element<'a, Message>>) -> Element<'a, Message> {
    Element::new(Inactif { contenu: element.into() })
}

pub(crate) class Inactif<'a, Message, Theme, Renderer> {
    contenu: Element<'a, Message, Theme, Renderer>,

    impl Widget<Message, Theme, Renderer>
    where
        Renderer: iced::advanced::Renderer,
    {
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
            self.contenu.as_widget_mut().layout(&mut tree.children[0], renderer, limits)
        }

        fn operate(&mut self, tree: &mut Tree, layout: Layout<'_>, renderer: &Renderer, operation: &mut dyn Operation) {
            self.contenu.as_widget_mut().operate(&mut tree.children[0], layout, renderer, operation);
        }

        /// Rien ne passe : le widget ne voit aucun evenement.
        fn update(
            &mut self,
            _tree: &mut Tree,
            _event: &Event,
            _layout: Layout<'_>,
            _cursor: mouse::Cursor,
            _renderer: &Renderer,
            _clipboard: &mut dyn Clipboard,
            _shell: &mut Shell<'_, Message>,
            _viewport: &Rectangle,
        ) {
        }

        /// Dessine sans la souris (pas de survol), puis le voile, dans un calque
        /// au-dessus : sinon le texte, dessine apres les aplats, le traverserait.
        fn draw(&self, tree: &Tree, renderer: &mut Renderer, theme: &Theme, style: &renderer::Style, layout: Layout<'_>, _cursor: mouse::Cursor, viewport: &Rectangle) {
            self.contenu.as_widget().draw(&tree.children[0], renderer, theme, style, layout, mouse::Cursor::Unavailable, viewport);
            let b = layout.bounds();
            renderer.with_layer(b, |r| {
                r.fill_quad(renderer::Quad { bounds: b, ..Default::default() }, VOILE);
            });
        }

        fn mouse_interaction(&self, _tree: &Tree, _layout: Layout<'_>, _cursor: mouse::Cursor, _viewport: &Rectangle, _renderer: &Renderer) -> mouse::Interaction {
            mouse::Interaction::default()
        }

        fn overlay<'b>(&'b mut self, _tree: &'b mut Tree, _layout: Layout<'b>, _renderer: &Renderer, _viewport: &Rectangle, _translation: Vector) -> Option<overlay::Element<'b, Message, Theme, Renderer>> {
            None
        }
    }
}

#[cfg(all(test, feature = "testing"))]
mod essais {
    use super::*;
    use iced::advanced::{Shell, clipboard};
    use iced::widget::{button, pick_list, text};

    /// Un bouton dans `disabled` : le clic ne passe pas ; un `pick_list`
    /// inactif est plus sombre que l'actif et ne deroule rien au clic.
    #[test]
    fn un_widget_inactif_est_grise_et_inerte() {
        let renderer = crate::testing::capture::moteur();
        let vue = Rectangle::with_size(Size::new(200.0, 40.0));
        let clic = Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left));
        let lache = Event::Mouse(mouse::Event::ButtonReleased(mouse::Button::Left));
        for inactif in [false, true] {
            let b = button(text("Ok")).on_press(1).width(200).height(40);
            let mut e: Element<'_, i32> = if inactif { disabled(b) } else { b.into() };
            let mut t = Tree::new(&e);
            let n = e.as_widget_mut().layout(&mut t, &renderer, &layout::Limits::new(Size::ZERO, vue.size()));
            let mut messages = vec![];
            let souris = mouse::Cursor::Available(iced::Point::new(100.0, 20.0));
            for ev in [&clic, &lache] {
                // Un shell par evenement : un evenement pris ne passe plus.
                let mut shell = Shell::new(&mut messages);
                e.as_widget_mut().update(&mut t, ev, Layout::new(&n), souris, &renderer, &mut clipboard::Null, &mut shell, &vue);
            }
            assert_eq!(messages.is_empty(), inactif, "inactif {inactif} : {messages:?}");
        }

        let clarte = |inactif: bool| {
            let l = pick_list(vec!["Cube".to_string(), "Sphere".to_string()], Some("Cube".to_string()), |s| s).width(200);
            let mut e: Element<'_, String> = if inactif { disabled(l) } else { l.into() };
            let image = crate::testing::capture::rendre(&mut e, 200, 40);
            image.pixels().iter().map(|p| p.red() as u64 + p.green() as u64 + p.blue() as u64).sum::<u64>()
        };
        let (actif, inactif) = (clarte(false), clarte(true));
        assert!(inactif * 10 < actif * 7, "grise : {inactif} contre {actif}");
    }
}
