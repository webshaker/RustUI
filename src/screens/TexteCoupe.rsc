//! `TexteCoupe` : un texte sur une seule ligne, coupe a la largeur disponible
//! et fini par « … » quand il depasse (`Text::truncate`). La coupe se fait a
//! la mise en page, donc a chaque largeur (redimensionnement compris) ; elle
//! est partagee avec `BulleSiCoupe`, qui ne montre le texte complet que si
//! le texte est coupe.

use std::cell::Cell;
use std::rc::Rc;

use iced::advanced::layout::{self, Layout};
use iced::advanced::text::{self as atext, Paragraph as _, Renderer as _};
use iced::advanced::widget::{Tree, tree};
use iced::advanced::{Widget, renderer};
use iced::advanced::Renderer as _;
use iced::{Color, Element, Font, Length, Pixels, Rectangle, Renderer, Size, Theme, alignment, mouse};

type Paragraphe = <Renderer as atext::Renderer>::Paragraph;

/// Ce qui a servi a la derniere coupe, et son resultat.
#[derive(Default)]
struct Etat {
    cle: Option<(String, u16, Font, f32)>,
    paragraphe: Option<Paragraphe>,
    coupe: bool,
}

pub(crate) class TexteCoupe {
    contenu: String,
    taille: u16,
    couleur: Color,
    police: Option<Font>,
    largeur: Option<f32>,
    coupe: Rc<Cell<bool>>,
    align: alignment::Horizontal,
    /// Un trait sous le texte, a travers le texte.
    souligne: bool,
    barre: bool,

    /// Les retours a la ligne du texte deviennent des espaces.
    pub(crate) fn new(contenu: &str, taille: u16, couleur: Color, police: Option<Font>, largeur: Option<f32>, coupe: Rc<Cell<bool>>) -> Self {
        let contenu = contenu.replace("\r\n", " ").replace(['\n', '\r'], " ");
        TexteCoupe { contenu, taille, couleur, police, largeur, coupe, align: alignment::Horizontal::Left, souligne: false, barre: false }
    }

    /// Le texte a gauche (defaut), au milieu ou a droite de sa place.
    pub(crate) fn align(mut self, align: alignment::Horizontal) -> Self {
        self.align = align;
        self
    }

    /// Souligne et / ou barre : un trait d'un pixel de la couleur du texte,
    /// sur la largeur du texte montre.
    pub(crate) fn decor(mut self, souligne: bool, barre: bool) -> Self {
        self.souligne = souligne;
        self.barre = barre;
        self
    }

    /// Le paragraphe d'une ligne de `s`, sans limite de largeur.
    fn paragraphe(s: &str, taille: u16, police: Font) -> Paragraphe {
        Paragraphe::with_text(atext::Text {
            content: s,
            bounds: Size::INFINITE,
            size: Pixels(f32::from(taille)),
            line_height: atext::LineHeight::default(),
            font: police,
            align_x: atext::Alignment::Default,
            align_y: alignment::Vertical::Top,
            shaping: atext::Shaping::Advanced,
            wrapping: atext::Wrapping::None,
        })
    }

    /// Le texte tel qu'il tient dans `max` pixels (`largeur_de` mesure une
    /// ligne) : entier s'il tient, sinon le plus long debut (sans espace
    /// final) suivi de « … », ou « … » seul. Rendu : ce texte et s'il est coupe.
    pub(crate) fn couper(texte: &str, largeur_de: impl Fn(&str) -> f32, max: f32) -> (String, bool) {
        if largeur_de(texte) <= max + 0.5 {
            return (texte.to_string(), false);
        }
        let bornes: Vec<usize> = texte.char_indices().map(|(i, _)| i).collect();
        let essai = |n: usize| format!("{}…", texte[..bornes[n]].trim_end());
        // Le plus grand n (caracteres gardes) qui tient : par dichotomie.
        let (mut bas, mut haut) = (0usize, bornes.len() - 1);
        while bas < haut {
            let milieu = (bas + haut).div_ceil(2);
            if largeur_de(&essai(milieu)) <= max + 0.5 {
                bas = milieu;
            } else {
                haut = milieu - 1;
            }
        }
        (essai(bas), true)
    }

    impl<Message> Widget<Message, Theme, Renderer> {
        fn tag(&self) -> tree::Tag {
            tree::Tag::of::<Etat>()
        }

        fn state(&self) -> tree::State {
            tree::State::new(Etat::default())
        }

        fn size(&self) -> Size<Length> {
            Size::new(self.largeur.map_or(Length::Fill, Length::Fixed), Length::Shrink)
        }

        fn layout(&mut self, tree: &mut Tree, renderer: &Renderer, limits: &layout::Limits) -> layout::Node {
            let hauteur = atext::LineHeight::default().to_absolute(Pixels(f32::from(self.taille))).0.ceil().max(20.0);
            let limites = limits.width(self.largeur.map_or(Length::Fill, Length::Fixed)).height(hauteur);
            let taille = limites.resolve(self.largeur.map_or(Length::Fill, Length::Fixed), hauteur, Size::ZERO);
            let police = self.police.unwrap_or_else(|| renderer.default_font());
            let etat = tree.state.downcast_mut::<Etat>();
            let cle = (self.contenu.clone(), self.taille, police, taille.width);
            if etat.cle.as_ref() != Some(&cle) {
                let (montre, coupe) = Self::couper(&self.contenu, |s| Self::paragraphe(s, self.taille, police).min_width(), taille.width);
                etat.paragraphe = Some(Self::paragraphe(&montre, self.taille, police));
                etat.coupe = coupe;
                etat.cle = Some(cle);
            }
            // Le drapeau partage est neuf a chaque vue : on le remet d'apres
            // la coupe gardee.
            self.coupe.set(etat.coupe);
            layout::Node::new(taille)
        }

        fn draw(&self, tree: &Tree, renderer: &mut Renderer, _theme: &Theme, _style: &renderer::Style, layout: Layout<'_>, _cursor: mouse::Cursor, _viewport: &Rectangle) {
            let bornes = layout.bounds();
            if let Some(p) = tree.state.downcast_ref::<Etat>().paragraphe.as_ref() {
                let reste = (bornes.width - p.min_width()).max(0.0);
                let dx = match self.align {
                    alignment::Horizontal::Left => 0.0,
                    alignment::Horizontal::Center => (reste / 2.0).floor(),
                    alignment::Horizontal::Right => reste,
                };
                renderer.fill_paragraph(p, bornes.position() + iced::Vector::new(dx, 0.0), self.couleur, bornes);
                // Le texte occupe le haut de sa ligne (`min_height`) : le
                // souligne pres du bas, le barre un peu au-dessus du milieu.
                let (l, h) = (p.min_width(), p.min_height());
                let trait_ = |renderer: &mut Renderer, y: f32| {
                    let r = Rectangle { x: (bornes.x + dx).round(), y: (bornes.y + y).round(), width: l.round(), height: 1.0 };
                    renderer.fill_quad(renderer::Quad { bounds: r, ..Default::default() }, self.couleur);
                };
                if self.souligne {
                    trait_(renderer, h * 0.86);
                }
                if self.barre {
                    trait_(renderer, h * 0.55);
                }
            }
        }
    }
}

impl<'a, Message: 'a> From<TexteCoupe> for Element<'a, Message> {
    fn from(t: TexteCoupe) -> Self {
        Element::new(t)
    }
}

#[cfg(all(test, feature = "testing"))]
mod tests {
    use super::*;
    import { BulleSiCoupe } from "./BulleSiCoupe.rsc";

    const LONG: &str = "construction 12/40 : roue() translate([10, 0, 5]) : difference de deux cylindres et d'un cube";

    #[test]
    fn la_coupe_avec_points_de_suspension() {
        let w = |s: &str| s.chars().count() as f32 * 10.0;
        assert_eq!(TexteCoupe::couper("court", w, 100.0), ("court".to_string(), false));
        assert_eq!(TexteCoupe::couper("construction 12/40", w, 100.0), ("construct…".to_string(), true));
        // Pas d'espace avant « … ».
        assert_eq!(TexteCoupe::couper("ab cd ef", w, 40.0), ("ab…".to_string(), true));
        // Rien ne tient : « … » seul.
        assert_eq!(TexteCoupe::couper("abcdef", w, 5.0), ("…".to_string(), true));
        // Caracteres sur plusieurs octets.
        assert_eq!(TexteCoupe::couper("éléphant à pois", w, 50.0), ("élép…".to_string(), true));
        // Les retours a la ligne deviennent des espaces.
        assert_eq!(TexteCoupe::new("a\nb\r\nc", 12, Color::WHITE, None, None, Rc::default()).contenu, "a b c");
    }

    /// Dans une rangee : une seule ligne de 20 px a toute largeur, coupee
    /// a la place qui reste, entiere quand elle tient ; la bulle n'existe
    /// que si le texte est coupe.
    #[test]
    fn dans_une_rangee_a_toute_largeur() {
        let renderer = crate::testing::capture::moteur();
        let disposer = |largeur: u32| {
            let coupe = Rc::new(Cell::new(false));
            let mut e: Element<'_, ()> = iced::widget::row![
                iced::widget::text("Etat :"),
                TexteCoupe::new(LONG, 12, Color::WHITE, None, None, coupe.clone()),
                iced::widget::text("fin"),
            ].spacing(8).into();
            let (arbre, racine) = crate::testing::capture::disposer(&mut e, &renderer, largeur, 100);
            let enfants: Vec<Rectangle> = Layout::new(&racine).children().map(|l| l.bounds()).collect();
            let montre = arbre.children[1].state.downcast_ref::<Etat>().paragraphe.as_ref().unwrap().min_width();
            (coupe.get(), enfants, montre)
        };
        for largeur in [200, 300, 500] {
            let (coupe, enfants, montre) = disposer(largeur);
            assert!(coupe, "{largeur} px : coupe");
            assert_eq!(enfants[1].height, 20.0, "{largeur} px : une ligne");
            assert!(montre <= enfants[1].width + 0.5 && montre > enfants[1].width - 40.0, "{largeur} px : {montre} dans {}", enfants[1].width);
            assert!(enfants[2].x + enfants[2].width <= largeur as f32 + 0.5, "« fin » reste dans la rangee");
        }
        let (coupe, enfants, montre) = disposer(3000);
        assert!(!coupe);
        assert_eq!(enfants[1].height, 20.0);
        assert!(montre < enfants[1].width);

        // La bulle : rien sans coupe, le texte complet avec.
        let bulle = |c: bool| {
            let mut e: Element<'_, ()> = BulleSiCoupe::new(iced::widget::text(LONG), Rc::new(Cell::new(c))).into();
            crate::testing::capture::disposer(&mut e, &renderer, 400, 300).1.size()
        };
        assert_eq!(bulle(false), Size::ZERO);
        assert!(bulle(true).width > 100.0);
    }
}
