//! L'icone d'engrenage des reglages de la discussion, dessinee : le glyphe
//! « ⚙ » manque dans la police par defaut (un carre vide a l'ecran).

#[cfg(feature = "ia")]
use iced::widget::canvas::{self, Fill, Frame, Geometry, Path, fill};
#[cfg(feature = "ia")]
use iced::{Color, Point, Rectangle, Renderer, Theme, mouse};

#[cfg(feature = "ia")]
pub(crate) class Engrenage {
    pub(crate) couleur: Color,

    impl<M> canvas::Program<M> {
        type State = ();

        fn draw(&self, _: &(), renderer: &Renderer, _: &Theme, bounds: Rectangle, _: mouse::Cursor) -> Vec<Geometry> {
            // Cadre de l'origine de la fenetre au coin de l'icone : le moteur
            // logiciel d'iced rognerait sinon le dessin (voir la vue 2D).
            let mut f = Frame::new(renderer, iced::Size::new(bounds.x.max(0.0) + bounds.width, bounds.y.max(0.0) + bounds.height));
            let c = Point::new(bounds.width / 2.0, bounds.height / 2.0);
            let r = bounds.width.min(bounds.height) / 2.0;
            let (dehors, dedans, trou) = (r, r * 0.72, r * 0.32);
            // Huit dents : un contour qui alterne rayon exterieur et interieur.
            let dents = 8;
            let pas = std::f32::consts::TAU / dents as f32;
            let gear = Path::new(|b| {
                for k in 0..dents {
                    let a = k as f32 * pas;
                    for (angle, rayon) in [(a - pas * 0.30, dedans), (a - pas * 0.18, dehors), (a + pas * 0.18, dehors), (a + pas * 0.30, dedans)] {
                        let p = Point::new(c.x + rayon * angle.cos(), c.y + rayon * angle.sin());
                        if k == 0 && rayon == dedans && angle < a {
                            b.move_to(p);
                        } else {
                            b.line_to(p);
                        }
                    }
                }
                b.close();
                b.circle(c, trou);
            });
            f.fill(&gear, Fill { style: canvas::Style::Solid(self.couleur), rule: fill::Rule::EvenOdd });
            vec![f.into_geometry()]
        }
    }
}
