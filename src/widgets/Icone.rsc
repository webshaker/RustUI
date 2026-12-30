//! Les icones des boutons de la barre de menus (lecteur : arret, lecture,
//! pause, enregistrement), dessinees en rectangles plutot qu'en caracteres : U+23F8 (pause)
//! manque a bien des polices, et un rectangle ne depend d'aucune. Sans
//! l'option `canvas` : le triangle est une pile de tranches fines qui se
//! chevauchent (meme couleur opaque, le chevauchement ne se voit pas).
//!
//! La couleur est celle du texte que le bouton transmet (`renderer::Style`) :
//! grisee, survolee ou active, l'icone suit le style du bouton.

use iced::advanced::layout::{self, Layout};
use iced::advanced::widget::Tree;
use iced::advanced::{Widget, renderer};
use iced::{Border, Element, Length, Rectangle, Size, mouse};

/// Une icone de bouton de la barre de menus.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[non_exhaustive]
pub enum MenuIcon {
    /// Un carre : arreter, revenir au debut.
    Stop,
    /// Un triangle pointe a droite : lire.
    Play,
    /// Deux barres : mettre en pause.
    Pause,
    /// Un disque plein : jouer et enregistrer (rouge ; rouge vif quand
    /// `BarButton::active`, pendant l'enregistrement ; gris s'il est grise).
    Record,
}

/// Largeur de l'icone avec ses marges.
pub(crate) const LARGEUR_ICONE: f32 = 18.0;

/// Hauteur d'une ligne de texte de 14 (interligne 1,3) : celle des titres de menus.
pub(crate) const HAUTEUR_ICONE: f32 = 14.0 * 1.3;

pub(crate) class Icone {
    forme: MenuIcon,

    pub(crate) fn new(forme: MenuIcon) -> Self {
        Icone { forme }
    }

    impl<Message, Theme, Renderer> Widget<Message, Theme, Renderer>
    where
        Renderer: iced::advanced::Renderer,
    {
        fn size(&self) -> Size<Length> {
            Size::new(Length::Fixed(LARGEUR_ICONE), Length::Fixed(HAUTEUR_ICONE))
        }

        fn layout(&mut self, _tree: &mut Tree, _renderer: &Renderer, _limits: &layout::Limits) -> layout::Node {
            layout::Node::new(Size::new(LARGEUR_ICONE, HAUTEUR_ICONE))
        }

        fn draw(&self, _tree: &Tree, renderer: &mut Renderer, _theme: &Theme, style: &renderer::Style, layout: Layout<'_>, _cursor: mouse::Cursor, _viewport: &Rectangle) {
            let b = layout.bounds();
            let (cx, cy) = (b.center_x(), b.center_y());
            let couleur = style.text_color;
            let mut rect = |x: f32, y: f32, l: f32, h: f32, arrondi: f32| {
                let quad = renderer::Quad { bounds: Rectangle { x, y, width: l, height: h }, border: Border { radius: arrondi.into(), ..Default::default() }, ..Default::default() };
                renderer.fill_quad(quad, couleur);
            };
            match self.forme {
                MenuIcon::Stop => {
                    let c = 10.0;
                    rect(cx - c / 2.0, cy - c / 2.0, c, c, 1.5);
                }
                MenuIcon::Record => {
                    // Meme diametre que la hauteur du triangle de Play.
                    let d = 11.0;
                    rect(cx - d / 2.0, cy - d / 2.0, d, d, d / 2.0);
                }
                MenuIcon::Pause => {
                    let (h, l, ecart) = (11.0, 3.5, 3.0);
                    rect(cx - ecart / 2.0 - l, cy - h / 2.0, l, h, 1.0);
                    rect(cx + ecart / 2.0, cy - h / 2.0, l, h, 1.0);
                }
                MenuIcon::Play => {
                    // Triangle equilateral pointe a droite, centre sur son
                    // centre de gravite (a un tiers de sa largeur) : il parait
                    // alors centre dans le bouton.
                    let h = 12.0;
                    let l = h * 0.866;
                    let x0 = cx - l / 3.0;
                    let n = 24;
                    let pas = h / n as f32;
                    for i in 0..n {
                        let y = cy - h / 2.0 + i as f32 * pas;
                        let milieu = y + pas / 2.0;
                        let t = 1.0 - ((milieu - cy) / (h / 2.0)).abs();
                        rect(x0, y, l * t, pas * 1.8, 0.0);
                    }
                }
            }
        }
    }
}

impl<'a, Message, Theme, Renderer: iced::advanced::Renderer> From<Icone> for Element<'a, Message, Theme, Renderer> {
    fn from(i: Icone) -> Self {
        Element::new(i)
    }
}

/// L'image `chemin` en carre de `cote` pixels ; une place vide si le fichier
/// n'existe pas. Le moteur logiciel d'iced 0.14 (tiny-skia : tests, machine
/// sans GPU) panique au second dessin d'une image qu'il n'a pas pu lire.
#[cfg(feature = "image")]
pub(crate) fn icone<'a, Message: 'a>(chemin: std::path::PathBuf, cote: u32, opacite: f32) -> Element<'a, Message> {
    if chemin.is_file() {
        iced::widget::image(chemin).width(cote).height(cote).opacity(opacite).into()
    } else {
        iced::widget::Space::new().width(cote).height(cote).into()
    }
}
