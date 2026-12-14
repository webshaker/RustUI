//! `BulleOnglet` : le calque de la bulle d'un onglet de document
//! (`OngletsDocuments`). Elle est posee contre l'onglet, alignee sur son bord
//! gauche : dessous si la barre est en haut de la feuille, dessus si elle est
//! en bas ; de l'autre cote si la place manque, et toujours dans la fenetre.
//! Elle ne prend aucun evenement : la souris agit sur ce qui est dessous.

use iced::advanced::layout::{self, Layout};
use iced::advanced::widget::Tree;
use iced::advanced::{overlay, renderer};
use iced::{Element, Point, Rectangle, Renderer, Size, Theme, mouse};

import { Msg } from "./Panel.rsc";

/// Entre l'onglet et sa bulle.
pub(crate) const ECART_BULLE: f32 = 4.0;

pub(crate) class BulleOnglet<'a, 'b> {
    bulle: &'b mut Element<'a, Msg>,
    arbre: &'b mut Tree,
    /// L'onglet, dans la fenetre.
    onglet: Rectangle,
    /// De preference sous l'onglet (sinon dessus).
    dessous: bool,

    pub(crate) fn new(bulle: &'b mut Element<'a, Msg>, arbre: &'b mut Tree, onglet: Rectangle, dessous: bool) -> Self {
        BulleOnglet { bulle, arbre, onglet, dessous }
    }

    /// Le coin haut gauche d'une bulle de taille `taille` dans `fenetre`.
    pub(crate) fn position(onglet: Rectangle, taille: Size, fenetre: Size, dessous: bool) -> Point {
        let sous = onglet.y + onglet.height + ECART_BULLE;
        let sur = onglet.y - ECART_BULLE - taille.height;
        let (tient_sous, tient_sur) = (sous + taille.height <= fenetre.height, sur >= 0.0);
        let en_dessous = if dessous { tient_sous || !tient_sur } else { tient_sous && !tient_sur };
        let y = if en_dessous { sous } else { sur };
        let dedans = |v: f32, reste: f32| v.min(reste).max(0.0);
        Point::new(dedans(onglet.x, fenetre.width - taille.width), dedans(y, fenetre.height - taille.height))
    }

    impl overlay::Overlay<Msg, Theme, Renderer> {
        fn layout(&mut self, renderer: &Renderer, bounds: Size) -> layout::Node {
            let bulle = self.bulle.as_widget_mut().layout(self.arbre, renderer, &layout::Limits::new(Size::ZERO, bounds));
            let p = BulleOnglet::position(self.onglet, bulle.size(), bounds, self.dessous);
            bulle.move_to(p)
        }

        fn draw(&self, renderer: &mut Renderer, theme: &Theme, style: &renderer::Style, layout: Layout<'_>, cursor: mouse::Cursor) {
            self.bulle.as_widget().draw(self.arbre, renderer, theme, style, layout, cursor, &Rectangle::with_size(Size::INFINITE));
        }
    }
}
