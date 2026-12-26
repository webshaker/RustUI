//! Enveloppe toute la fenetre et retient, sans envoyer de message, ou est la
//! souris et la taille de la fenetre : le menu contextuel s'ouvre la ou etait
//! la souris quand sa condition est devenue vraie.

use std::cell::Cell;
use std::rc::Rc;

use iced::advanced::layout::{self, Layout};
use iced::advanced::widget::{Operation, Tree};
use iced::advanced::{Clipboard, Shell, Widget, overlay, renderer};
use iced::{Element, Event, Length, Point, Rectangle, Size, Vector, mouse};

import { Msg } from "./Panel.rsc";
import { chrono_actif, chrono_debut_dessin, chrono_entree, chrono_etape, chrono_fin_dessin } from "./chrono.rsc";
import { Stage } from "./Timing.rsc";
import { Arpenteur } from "./Arpenteur.rsc";
import { evenements_du_clic, prendre_clics, ranger_rects, reperes_actifs } from "./reperes.rsc";

pub(crate) class Pisteur<'a, Theme, Renderer> {
    contenu: Element<'a, Msg, Theme, Renderer>,
    souris: Rc<Cell<Point>>,
    taille: Rc<Cell<Size>>,

    pub(crate) fn new(contenu: impl Into<Element<'a, Msg, Theme, Renderer>>, souris: Rc<Cell<Point>>, taille: Rc<Cell<Size>>) -> Self {
        Pisteur { contenu: contenu.into(), souris, taille }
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

        fn children(&self) -> Vec<Tree> {
            vec![Tree::new(&self.contenu)]
        }

        fn diff(&self, tree: &mut Tree) {
            tree.diff_children(std::slice::from_ref(&self.contenu));
        }

        fn layout(&mut self, tree: &mut Tree, renderer: &Renderer, limits: &layout::Limits) -> layout::Node {
            let debut = chrono_actif().then(std::time::Instant::now);
            let noeud = self.contenu.as_widget_mut().layout(&mut tree.children[0], renderer, limits);
            self.taille.set(noeud.size());
            if let Some(d) = debut {
                chrono_etape(d, Stage::Layout);
            }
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
            if let Event::Mouse(mouse::Event::CursorMoved { position }) = event {
                self.souris.set(*position);
            }
            chrono_entree(event);
            // Avec `add_automation`, a chaque image : les rectangles des
            // elements, puis les clics demandes, joues comme la vraie souris.
            if reperes_actifs() && matches!(event, Event::Window(iced::window::Event::RedrawRequested(_))) {
                let mut a = Arpenteur::default();
                self.contenu.as_widget_mut().operate(&mut tree.children[0], layout, renderer, &mut a);
                ranger_rects(a.rects);
                for c in prendre_clics() {
                    self.souris.set(c.position);
                    // Un shell par evenement, comme iced : un appui capture
                    // ne doit pas faire ignorer le relache qui suit.
                    for e in evenements_du_clic(&c) {
                        let mut messages = vec![];
                        let mut s = Shell::new(&mut messages);
                        self.contenu.as_widget_mut().update(&mut tree.children[0], &e, layout, mouse::Cursor::Available(c.position), renderer, clipboard, &mut s, viewport);
                        let (mise_en_page, widgets) = (s.is_layout_invalid(), s.are_widgets_invalid());
                        if mise_en_page {
                            shell.invalidate_layout();
                        }
                        if widgets {
                            shell.invalidate_widgets();
                        }
                        messages.into_iter().for_each(|m| shell.publish(m));
                    }
                    shell.request_redraw();
                }
            }
            self.contenu.as_widget_mut().update(&mut tree.children[0], event, layout, cursor, renderer, clipboard, shell, viewport)
        }

        fn draw(&self, tree: &Tree, renderer: &mut Renderer, theme: &Theme, style: &renderer::Style, layout: Layout<'_>, cursor: mouse::Cursor, viewport: &Rectangle) {
            let debut = chrono_debut_dessin();
            self.contenu.as_widget().draw(&tree.children[0], renderer, theme, style, layout, cursor, viewport);
            if let Some(d) = debut {
                chrono_fin_dessin(d);
            }
        }

        fn mouse_interaction(&self, tree: &Tree, layout: Layout<'_>, cursor: mouse::Cursor, viewport: &Rectangle, renderer: &Renderer) -> mouse::Interaction {
            self.contenu.as_widget().mouse_interaction(&tree.children[0], layout, cursor, viewport, renderer)
        }

        fn overlay<'b>(&'b mut self, tree: &'b mut Tree, layout: Layout<'b>, renderer: &Renderer, viewport: &Rectangle, translation: Vector) -> Option<overlay::Element<'b, Msg, Theme, Renderer>> {
            self.contenu.as_widget_mut().overlay(&mut tree.children[0], layout, renderer, viewport, translation)
        }
    }
}

impl<'a, Theme: 'a, Renderer: iced::advanced::Renderer + 'a> From<Pisteur<'a, Theme, Renderer>> for Element<'a, Msg, Theme, Renderer> {
    fn from(p: Pisteur<'a, Theme, Renderer>) -> Self {
        Element::new(p)
    }
}
