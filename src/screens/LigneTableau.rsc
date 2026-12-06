//! `LigneTableau` : une ligne d'un tableau : son fond (zebre, choisie,
//! groupe, en-tete), un trait fin dessous, et le clic (avec les touches
//! tenues : Ctrl+clic) quand elle est cliquable : le gauche et le droit,
//! chacun a son action s'il est demande (`clics`).

use std::cell::Cell;
use std::rc::Rc;
use std::sync::Arc;

use iced::advanced::layout::{self, Layout};
use iced::advanced::widget::{Operation, Tree, tree};
use iced::advanced::{Clipboard, Shell, Widget, renderer};
use iced::advanced::renderer::Renderer as _;
use iced::keyboard::{self, Modifiers};
use iced::{Color, Element, Event, Length, Rectangle, Renderer, Size, Theme, mouse};

import { Msg, Payload } from "./Panel.rsc";

/// Le trait fin sous chaque ligne.
const TRAIT: Color = Color::from_rgba(1.0, 1.0, 1.0, 0.07);
/// Le voile d'une ligne cliquable survolee.
const SURVOL: Color = Color::from_rgba(1.0, 1.0, 1.0, 0.07);

/// Le numero d'une action (`Msg::Event`), lu au moment du clic.
pub(crate) type ActionLue = Rc<Cell<Option<usize>>>;

/// Les actions des lignes d'un tableau : [gauche, droit] pour les lignes de
/// donnees, les totaux et les groupes.
#[derive(Clone, Default)]
pub(crate) struct ActionsDesLignes {
    pub(crate) donnees: [ActionLue; 2],
    pub(crate) totaux: [ActionLue; 2],
    pub(crate) groupes: [ActionLue; 2],
}

#[derive(Default)]
struct Etat {
    touches: Modifiers,
    survolee: bool,
}

pub(crate) class LigneTableau<'a> {
    contenu: Element<'a, Msg>,
    fond: Color,
    /// Le rang de la ligne, si elle peut etre cliquee.
    rang: Option<usize>,
    /// Les actions (`Msg::Event` : rang et touches) du clic gauche et du clic
    /// droit, lues au moment du clic (posees apres la construction de la
    /// ligne) ; sans action, le clic passe. Ni l'une ni l'autre : la ligne est
    /// inerte, sans survol.
    gauche: ActionLue,
    droit: ActionLue,

    /// Une ligne inerte (en-tete, groupe, total sans action).
    pub(crate) fn new(contenu: impl Into<Element<'a, Msg>>, fond: Color) -> Self {
        LigneTableau { contenu: contenu.into(), fond, rang: None, gauche: Rc::default(), droit: Rc::default() }
    }

    /// Les clics de la ligne `rang` : ses actions [gauche, droit].
    pub(crate) fn clics(mut self, rang: usize, actions: &[ActionLue; 2]) -> Self {
        self.rang = Some(rang);
        self.gauche = actions[0].clone();
        self.droit = actions[1].clone();
        self
    }

    /// Cliquable : un rang et au moins une action.
    fn cliquable(&self) -> bool {
        self.rang.is_some() && (self.gauche.get().is_some() || self.droit.get().is_some())
    }

    impl Widget<Msg, Theme, Renderer> {
        fn tag(&self) -> tree::Tag {
            tree::Tag::of::<Etat>()
        }

        fn state(&self) -> tree::State {
            tree::State::new(Etat::default())
        }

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
            self.contenu.as_widget_mut().update(&mut tree.children[0], event, layout, cursor, renderer, clipboard, shell, viewport);
            if shell.is_event_captured() {
                return;
            }
            let etat = tree.state.downcast_mut::<Etat>();
            let dessus = self.cliquable() && cursor.is_over(layout.bounds());
            match event {
                Event::Keyboard(keyboard::Event::ModifiersChanged(m)) => etat.touches = *m,
                Event::Mouse(mouse::Event::ButtonPressed(bouton)) if dessus => {
                    let action = match bouton {
                        mouse::Button::Left => self.gauche.get(),
                        mouse::Button::Right => self.droit.get(),
                        _ => None,
                    };
                    let action = action.zip(self.rang);
                    if let Some((action, rang)) = action {
                        shell.publish(Msg::Event(action, Payload(Arc::new((rang, etat.touches)))));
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
            if self.cliquable() && cursor.is_over(b) {
                renderer.fill_quad(renderer::Quad { bounds: b, ..Default::default() }, SURVOL);
            }
            renderer.fill_quad(renderer::Quad { bounds: Rectangle { y: b.y + b.height - 1.0, height: 1.0, ..b }, ..Default::default() }, TRAIT);
            self.contenu.as_widget().draw(&tree.children[0], renderer, theme, style, layout, cursor, viewport);
        }

        fn mouse_interaction(&self, tree: &Tree, layout: Layout<'_>, cursor: mouse::Cursor, viewport: &Rectangle, renderer: &Renderer) -> mouse::Interaction {
            if self.cliquable() && cursor.is_over(layout.bounds()) {
                return mouse::Interaction::Pointer;
            }
            self.contenu.as_widget().mouse_interaction(&tree.children[0], layout, cursor, viewport, renderer)
        }
    }
}

impl<'a> From<LigneTableau<'a>> for Element<'a, Msg> {
    fn from(l: LigneTableau<'a>) -> Self {
        Element::new(l)
    }
}
