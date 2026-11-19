//! La coche ou la croix d'une note de la discussion, dessinee : les glyphes
//! ✓ et ✗ manquent dans la police par defaut (un carre vide a l'ecran).

#[cfg(feature = "ia")]
use iced::widget::canvas::{self, Frame, Geometry, LineCap, Path, Stroke};
#[cfg(feature = "ia")]
use iced::{Color, Point, Rectangle, Renderer, Size, Theme, mouse};

#[cfg(feature = "ia")]
pub(crate) class Marque {
    /// Une coche ; sinon une croix.
    pub(crate) coche: bool,
    pub(crate) couleur: Color,

    impl<M> canvas::Program<M> {
        type State = ();

        fn draw(&self, _: &(), renderer: &Renderer, _: &Theme, bounds: Rectangle, _: mouse::Cursor) -> Vec<Geometry> {
            // Cadre de l'origine de la fenetre au coin de la marque : le moteur
            // logiciel d'iced rognerait sinon le dessin (voir la vue 2D).
            let mut f = Frame::new(renderer, Size::new(bounds.x.max(0.0) + bounds.width, bounds.y.max(0.0) + bounds.height));
            let (l, h) = (bounds.width, bounds.height);
            let p = |x: f32, y: f32| Point::new(x * l, y * h);
            let trait_ = if self.coche {
                Path::new(|b| {
                    b.move_to(p(0.1, 0.55));
                    b.line_to(p(0.4, 0.85));
                    b.line_to(p(0.9, 0.15));
                })
            } else {
                Path::new(|b| {
                    b.move_to(p(0.15, 0.15));
                    b.line_to(p(0.85, 0.85));
                    b.move_to(p(0.85, 0.15));
                    b.line_to(p(0.15, 0.85));
                })
            };
            f.stroke(&trait_, Stroke::default().with_color(self.couleur).with_width(1.8).with_line_cap(LineCap::Round));
            vec![f.into_geometry()]
        }
    }
}
