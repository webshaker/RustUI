//! Le widget d'une `View3d` (widget `shader` d'iced) et ses gestes.
//!
//! `Navigation::Default` : glisser a gauche tourne autour du point sous le
//! curseur, glisser au milieu (ou Maj + gauche) deplace en gardant ce point
//! sous le curseur. `Navigation::SketchUp` : le milieu tourne, Maj + milieu (ou le droit)
//! deplace, double clic du milieu recentre ; le gauche suit l'outil
//! (`NavTool`, touches O, H, Z, Echap ; Maj + Z cadre tout). Dans les deux,
//! la molette zoome vers le curseur et un clic sans glisser designe (`Picked`).
//!
//! La camera n'est pas gardee ici : chaque geste rend une camera a ecrire dans
//! le document (`Sortie::Camera`), que `Panel::add_view3d` y range.

#[cfg(feature = "view3d")]
use glam::Vec3;
#[cfg(feature = "view3d")]
use iced::advanced::Shell;
#[cfg(feature = "view3d")]
use iced::widget::shader;
#[cfg(feature = "view3d")]
use iced::wgpu;
#[cfg(feature = "view3d")]
use iced::{Element, Length, Point, Rectangle, Vector, event, keyboard, mouse};

#[cfg(feature = "view3d")]
use super::{Camera, Cursor, DragPhase, Gpu, Hit, MeshId, NavTool, Navigation, View3d, View3dEvent};
#[cfg(feature = "view3d")]
use std::time::{Duration, Instant};
#[cfg(feature = "view3d")]
import { chrono_actif, chrono_vue3d_dessinee, chrono_vue3d_encodee, chrono_vue3d_preparee } from "../screens/chrono.rsc";

#[cfg(all(test, feature = "testing", feature = "view3d"))]
import { Habillage } from "../screens/Habillage.rsc";

/// Ce que le widget envoie : une camera a ranger, ou un evenement.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone)]
pub(crate) enum Sortie {
    Camera(Camera),
    Event(View3dEvent),
    /// L'outil de navigation choisi au clavier (navigation SketchUp).
    Outil(NavTool),
    /// Un fond choisi a l'icone du coin (`set_background_picker`).
    Fond(super::BackgroundPreset),
    /// Un style de rendu choisi a l'icone du coin (`set_render_style_picker`).
    Style(super::RenderStyle),
    /// Plusieurs a la fois, dans l'ordre (iced 0.14 : un message par evenement).
    Plusieurs(Vec<Sortie>),
}

#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq)]
enum Geste {
    Orbite,
    Deplacement,
    Zoom,
    /// Le glisser est a l'application (`View3dEvent::Drag`).
    Application,
    /// Bouton sans geste (droit...) : seulement le clic.
    Clic,
}

#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy)]
struct Glisse {
    bouton: mouse::Button,
    geste: Geste,
    /// Position du curseur a l'appui (dans la fenetre).
    depart: Point,
    camera: Camera,
    pivot: Vec3,
    bouge: bool,
    /// Ce qui etait sous le curseur a l'appui (`Application`).
    debut: Option<Hit>,
    /// Echap pendant le glisser : le lacher ne fait plus rien.
    annule: bool,
}

#[cfg(feature = "view3d")]
#[derive(Default)]
pub(crate) struct Etat3d {
    glisse: Option<Glisse>,
    touches: keyboard::Modifiers,
    survol: Option<(MeshId, usize, Option<u64>)>,
    /// Le dernier clic du milieu, pour le double clic.
    clic_milieu: Option<(Instant, Point)>,
    /// Le dernier clic a eu lieu hors de la vue (dans l'editeur...) : les
    /// touches ne sont plus pour elle jusqu'au prochain clic dedans.
    ailleurs: bool,
    /// Les touches dont l'appui a ete laisse a la fenetre (un raccourci) :
    /// leur relache aussi.
    laissees: Vec<keyboard::Key>,
    /// Le dernier `View3d::claim_keys` vu.
    reprise_cles: u64,
    /// La derniere `View3d::signature_preparation` vue a un dessin.
    preparation_vue: Option<u64>,
    /// Le compte d'echantillons vu au dernier dessin : une image de plus
    /// quand il a change (le compteur montre le dernier, et le temps final).
    compte_vu: u32,
}

/// Au-dela de ce deplacement (pixels), l'appui est un geste, plus un clic.
#[cfg(feature = "view3d")]
const SEUIL_CLIC: f32 = 3.0;
#[cfg(feature = "view3d")]
const DOUBLE_CLIC: Duration = Duration::from_millis(400);
#[cfg(feature = "view3d")]
const SEUIL_DOUBLE: f32 = 6.0;
/// Outil Zoom : facteur de distance par pixel glisse (vers le bas : on recule).
#[cfg(feature = "view3d")]
const ZOOM_PAR_PIXEL: f32 = 1.01;


/// Les noms des axes infinis X, Y, Z, en texte droit (police de
/// l'interface), par-dessus la vue ; sans evenement ni curseur.
#[cfg(feature = "view3d")]
pub(crate) struct Lettres {
    pub(crate) vue: View3d,
}

#[cfg(feature = "view3d")]
impl<M> iced::advanced::Widget<M, iced::Theme, iced::Renderer> for Lettres {
    fn size(&self) -> iced::Size<Length> {
        iced::Size::new(Length::Fill, Length::Fill)
    }

    fn layout(&mut self, _: &mut iced::advanced::widget::Tree, _: &iced::Renderer, limits: &iced::advanced::layout::Limits) -> iced::advanced::layout::Node {
        iced::advanced::layout::Node::new(limits.max())
    }

    fn draw(
        &self,
        _: &iced::advanced::widget::Tree,
        renderer: &mut iced::Renderer,
        _: &iced::Theme,
        _: &iced::advanced::renderer::Style,
        layout: iced::advanced::Layout<'_>,
        _: mouse::Cursor,
        viewport: &Rectangle,
    ) {
        use iced::advanced::Renderer as _;
        use iced::advanced::text::{self, Renderer as _};
        let b = layout.bounds();
        let places = super::places_des_lettres(&self.vue, [b.width, b.height], super::LETTRE_AXES, 0.0);
        let [r, g, b_] = super::encre_des_lettres(self.vue.fond_clair());
        let encre = iced::Color::from_rgb8(r, g, b_);
        // Un calque a part : au-dessus du dessin du shader.
        renderer.with_layer(b, |renderer| {
            for (k, [x, y]) in places {
                let t = text::Text {
                    content: ["X", "Y", "Z"][k].to_string(),
                    bounds: iced::Size::new(super::LETTRE_AXES * 2.0, super::LETTRE_AXES * 2.0),
                    size: iced::Pixels(super::LETTRE_AXES),
                    line_height: text::LineHeight::default(),
                    font: renderer.default_font(),
                    align_x: iced::alignment::Horizontal::Center.into(),
                    align_y: iced::alignment::Vertical::Center,
                    shaping: text::Shaping::Basic,
                    wrapping: text::Wrapping::None,
                };
                renderer.fill_text(t, Point::new(b.x + x, b.y + y), encre, *viewport);
            }
        });
    }
}

/// Les etiquettes (`View3d::set_overlay_labels`), du texte par-dessus la vue,
/// chacune centree sur la projection de sa position ; sans evenement ni curseur.
#[cfg(feature = "view3d")]
pub(crate) struct Etiquettes {
    pub(crate) vue: View3d,
}

#[cfg(feature = "view3d")]
impl<M> iced::advanced::Widget<M, iced::Theme, iced::Renderer> for Etiquettes {
    fn size(&self) -> iced::Size<Length> {
        iced::Size::new(Length::Fill, Length::Fill)
    }

    fn layout(&mut self, _: &mut iced::advanced::widget::Tree, _: &iced::Renderer, limits: &iced::advanced::layout::Limits) -> iced::advanced::layout::Node {
        iced::advanced::layout::Node::new(limits.max())
    }

    fn draw(
        &self,
        _: &iced::advanced::widget::Tree,
        renderer: &mut iced::Renderer,
        _: &iced::Theme,
        _: &iced::advanced::renderer::Style,
        layout: iced::advanced::Layout<'_>,
        _: mouse::Cursor,
        viewport: &Rectangle,
    ) {
        use iced::advanced::Renderer as _;
        use iced::advanced::text::{self, Renderer as _};
        let b = layout.bounds();
        let places = super::places_des_etiquettes(&self.vue, [b.width, b.height]);
        let couleur = |c: [f32; 4]| iced::Color::from_rgba(c[0], c[1], c[2], c[3]);
        // Un calque a part : au-dessus du dessin du shader.
        renderer.with_layer(b, |renderer| {
            for (k, [x, y]) in places {
                let e = &self.vue.etiquettes[k];
                let (l, h) = super::taille_etiquette(&e.text, e.size_px);
                let centre = Point::new(b.x + x, b.y + y);
                if let Some(f) = e.background {
                    let r = Rectangle { x: centre.x - l * 0.5, y: centre.y - h * 0.5, width: l, height: h };
                    renderer.fill_quad(
                        iced::advanced::renderer::Quad { bounds: r, border: iced::Border { radius: super::ETIQUETTE_COIN.into(), ..Default::default() }, ..Default::default() },
                        iced::Background::Color(couleur(f)),
                    );
                }
                let t = text::Text {
                    content: e.text.clone(),
                    bounds: iced::Size::new(l, h),
                    size: iced::Pixels(e.size_px.max(1.0)),
                    line_height: text::LineHeight::Relative(super::ETIQUETTE_LIGNE),
                    font: renderer.default_font(),
                    align_x: iced::alignment::Horizontal::Center.into(),
                    align_y: iced::alignment::Vertical::Center,
                    shaping: text::Shaping::Advanced,
                    wrapping: text::Wrapping::None,
                };
                renderer.fill_text(t, centre, couleur(e.color), *viewport);
            }
        });
    }
}

/// La banniere (`View3d::set_banner`) centree en haut, comme `render` ;
/// sans evenement ni curseur.
#[cfg(feature = "view3d")]
pub(crate) struct Banniere {
    pub(crate) vue: View3d,
}

#[cfg(feature = "view3d")]
impl<M> iced::advanced::Widget<M, iced::Theme, iced::Renderer> for Banniere {
    fn size(&self) -> iced::Size<Length> {
        iced::Size::new(Length::Fill, Length::Fill)
    }

    fn layout(&mut self, _: &mut iced::advanced::widget::Tree, _: &iced::Renderer, limits: &iced::advanced::layout::Limits) -> iced::advanced::layout::Node {
        iced::advanced::layout::Node::new(limits.max())
    }

    fn draw(
        &self,
        _: &iced::advanced::widget::Tree,
        renderer: &mut iced::Renderer,
        _: &iced::Theme,
        _: &iced::advanced::renderer::Style,
        layout: iced::advanced::Layout<'_>,
        _: mouse::Cursor,
        viewport: &Rectangle,
    ) {
        use iced::advanced::Renderer as _;
        use iced::advanced::text::{self, Renderer as _};
        let Some(contenu) = &self.vue.banniere else { return };
        let b = layout.bounds();
        let p = self.vue.place_banniere(b.width, b.height);
        let (l, h) = super::taille_banniere(contenu, &p);
        let lignes = super::lignes_banniere(contenu, &p);
        let (bl, bh) = (l + 2.0 * p.marge_x, h + 2.0 * p.marge_y);
        let cx = b.x + b.width * 0.5;
        let r = Rectangle { x: cx - bl * 0.5, y: b.y + p.haut, width: bl, height: bh };
        let (fond, encre) = super::couleurs_legende(self.vue.fond_clair());
        let couleur = |c: [u8; 4]| iced::Color::from_rgba8(c[0], c[1], c[2], c[3] as f32 / 255.0);
        renderer.with_layer(b, |renderer| {
            renderer.fill_quad(
                iced::advanced::renderer::Quad { bounds: r, border: iced::Border { radius: p.coin.into(), ..Default::default() }, ..Default::default() },
                iced::Background::Color(couleur(fond)),
            );
            // Une ligne a la fois, centree (iced aligne les lignes d'un bloc a
            // gauche) : coupees comme dans `render`.
            for (n, ligne) in lignes.into_iter().enumerate() {
                let t = text::Text {
                    content: ligne,
                    bounds: iced::Size::new(p.largeur_max + p.taille, p.ligne),
                    size: iced::Pixels(p.taille),
                    line_height: text::LineHeight::Absolute(iced::Pixels(p.ligne)),
                    font: renderer.default_font(),
                    align_x: iced::alignment::Horizontal::Center.into(),
                    align_y: iced::alignment::Vertical::Top,
                    shaping: text::Shaping::Advanced,
                    wrapping: text::Wrapping::None,
                };
                renderer.fill_text(t, Point::new(cx, r.y + p.marge_y + n as f32 * p.ligne), couleur(encre), *viewport);
            }
        });
    }
}

/// La legende (`View3d::set_caption`) en haut a gauche, comme `render` ;
/// sans evenement ni curseur.
#[cfg(feature = "view3d")]
pub(crate) struct Legende {
    pub(crate) vue: View3d,
}

#[cfg(feature = "view3d")]
impl<M> iced::advanced::Widget<M, iced::Theme, iced::Renderer> for Legende {
    fn size(&self) -> iced::Size<Length> {
        iced::Size::new(Length::Fill, Length::Fill)
    }

    fn layout(&mut self, _: &mut iced::advanced::widget::Tree, _: &iced::Renderer, limits: &iced::advanced::layout::Limits) -> iced::advanced::layout::Node {
        iced::advanced::layout::Node::new(limits.max())
    }

    fn draw(
        &self,
        _: &iced::advanced::widget::Tree,
        renderer: &mut iced::Renderer,
        _: &iced::Theme,
        _: &iced::advanced::renderer::Style,
        layout: iced::advanced::Layout<'_>,
        _: mouse::Cursor,
        viewport: &Rectangle,
    ) {
        use iced::advanced::Renderer as _;
        use iced::advanced::text::{self, Renderer as _};
        use super::{LEGENDE_COIN, LEGENDE_LIGNE, LEGENDE_MARGE, LEGENDE_TAILLE};
        let Some(contenu) = &self.vue.legende else { return };
        let b = layout.bounds();
        let (l, h) = super::taille_legende(contenu);
        let r = Rectangle { x: b.x + LEGENDE_COIN, y: b.y + LEGENDE_COIN, width: l, height: h };
        let (fond, encre) = super::couleurs_legende(self.vue.fond_clair());
        let couleur = |c: [u8; 4]| iced::Color::from_rgba8(c[0], c[1], c[2], c[3] as f32 / 255.0);
        renderer.with_layer(b, |renderer| {
            renderer.fill_quad(
                iced::advanced::renderer::Quad { bounds: r, border: iced::Border { radius: 4.0.into(), ..Default::default() }, ..Default::default() },
                iced::Background::Color(couleur(fond)),
            );
            let t = text::Text {
                content: contenu.clone(),
                bounds: iced::Size::new(l, h),
                size: iced::Pixels(LEGENDE_TAILLE),
                line_height: text::LineHeight::Absolute(iced::Pixels(LEGENDE_LIGNE)),
                font: renderer.default_font(),
                align_x: iced::alignment::Horizontal::Left.into(),
                align_y: iced::alignment::Vertical::Top,
                shaping: text::Shaping::Advanced,
                wrapping: text::Wrapping::None,
            };
            renderer.fill_text(t, Point::new(r.x + LEGENDE_MARGE, r.y + LEGENDE_MARGE), couleur(encre), *viewport);
        });
    }
}

/// Le texte du compteur du rendu.
#[cfg(feature = "view3d")]
pub(crate) fn texte_du_compteur(vue: &View3d) -> Option<String> {
    let s = vue.raytrace_stats();
    let coeurs = if s.rt_cores { "RT · " } else { "" };
    match vue.rt_compteur.load(std::sync::atomic::Ordering::Relaxed) {
        u32::MAX => None,
        0 => Some("…".to_string()),
        // Fini : le temps qu'il a fallu ; en cours : la vitesse.
        _ if s.finished => Some(format!("{coeurs}{} / {} · {} s", s.samples, s.target, decimale(s.elapsed.as_secs_f64(), 2))),
        _ => Some(format!("{coeurs}{} / {} · {} éch./s", s.samples, s.target, decimale(s.samples_per_second, 1))),
    }
}

/// `x` avec `chiffres` decimales et une virgule.
#[cfg(feature = "view3d")]
fn decimale(x: f64, chiffres: usize) -> String {
    format!("{x:.chiffres$}").replace('.', ",")
}

/// Le rendu (`RenderStyle::RayTraced`) : le nombre d'echantillons deja
/// accumules, petit et discret en bas a droite ; sans evenement ni curseur.
#[cfg(feature = "view3d")]
pub(crate) struct Compteur {
    pub(crate) vue: View3d,
}

#[cfg(feature = "view3d")]
impl<M> iced::advanced::Widget<M, iced::Theme, iced::Renderer> for Compteur {
    fn size(&self) -> iced::Size<Length> {
        iced::Size::new(Length::Fill, Length::Fill)
    }

    fn layout(&mut self, _: &mut iced::advanced::widget::Tree, _: &iced::Renderer, limits: &iced::advanced::layout::Limits) -> iced::advanced::layout::Node {
        iced::advanced::layout::Node::new(limits.max())
    }

    fn draw(
        &self,
        _: &iced::advanced::widget::Tree,
        renderer: &mut iced::Renderer,
        _: &iced::Theme,
        _: &iced::advanced::renderer::Style,
        layout: iced::advanced::Layout<'_>,
        _: mouse::Cursor,
        viewport: &Rectangle,
    ) {
        use iced::advanced::Renderer as _;
        use iced::advanced::text::{self, Renderer as _};
        let Some(contenu) = texte_du_compteur(&self.vue) else { return };
        let b = layout.bounds();
        let (l, h) = (8.0 + 7.0 * contenu.chars().count() as f32, COMPTEUR);
        let r = Rectangle { x: b.x + b.width - MARGE_ICONE - l, y: b.y + b.height - MARGE_ICONE - h, width: l, height: h };
        renderer.with_layer(b, |renderer| {
            renderer.fill_quad(
                iced::advanced::renderer::Quad { bounds: r, border: iced::Border { radius: 4.0.into(), ..Default::default() }, ..Default::default() },
                iced::Background::Color(iced::Color::from_rgba8(20, 20, 24, 0.55)),
            );
            let t = text::Text {
                content: contenu,
                bounds: iced::Size::new(l, h),
                size: iced::Pixels(11.0),
                line_height: text::LineHeight::default(),
                font: renderer.default_font(),
                align_x: iced::alignment::Horizontal::Center.into(),
                align_y: iced::alignment::Vertical::Center,
                shaping: text::Shaping::Advanced,
                wrapping: text::Wrapping::None,
            };
            renderer.fill_text(t, Point::new(r.x + l * 0.5, r.y + h * 0.5), iced::Color::from_rgba8(225, 225, 230, 0.85), *viewport);
        });
    }
}

/// Le cote d'une icone du coin, sa marge au coin, l'ecart entre deux icones,
/// le cote d'une pastille de fond.
#[cfg(feature = "view3d")]
const ICONE: f32 = 26.0;
/// La hauteur du compteur du lancer de rayons, en bas a droite.
#[cfg(feature = "view3d")]
const COMPTEUR: f32 = 18.0;
#[cfg(feature = "view3d")]
const MARGE_ICONE: f32 = 8.0;
#[cfg(feature = "view3d")]
const ECART_ICONES: f32 = 6.0;
#[cfg(feature = "view3d")]
const PASTILLE: f32 = 20.0;
/// La liste des styles : largeur, hauteur d'une ligne, taille du texte.
#[cfg(feature = "view3d")]
const LISTE: f32 = 140.0;
#[cfg(feature = "view3d")]
const LIGNE: f32 = 24.0;
#[cfg(feature = "view3d")]
const TEXTE: f32 = 13.0;

/// Les menus du coin.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Menu {
    Fond,
    Style,
}

/// Ce qui est sous le curseur dans le coin.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq)]
enum CibleCoin {
    Icone(Menu),
    Pastille(super::BackgroundPreset),
    Style(super::RenderStyle),
    /// Le cadre d'un menu ouvert, entre ses choix.
    Cadre,
}

/// Les icones (de droite a gauche : le fond, puis le style), et sous chacune
/// son menu.
#[cfg(feature = "view3d")]
struct PlacesCoin {
    icones: Vec<(Menu, Rectangle)>,
    cadre_fond: Rectangle,
    pastilles: Vec<(super::BackgroundPreset, Rectangle)>,
    cadre_style: Rectangle,
    styles: Vec<(super::RenderStyle, Rectangle)>,
}

#[cfg(feature = "view3d")]
fn places_du_coin(b: Rectangle, fond: bool, style: bool) -> PlacesCoin {
    let y = b.y + MARGE_ICONE;
    let mut droite = b.x + b.width - MARGE_ICONE;
    let mut icones = vec![];
    for (menu, montre) in [(Menu::Fond, fond), (Menu::Style, style)] {
        if montre {
            icones.push((menu, Rectangle { x: droite - ICONE, y, width: ICONE, height: ICONE }));
            droite -= ICONE + ECART_ICONES;
        }
    }
    let icone = |m: Menu| icones.iter().find(|(k, _)| *k == m).map(|(_, r)| *r).unwrap_or(Rectangle { x: b.x + b.width - MARGE_ICONE - ICONE, y, width: ICONE, height: ICONE });
    let f = icone(Menu::Fond);
    let pas = PASTILLE + 6.0;
    let cadre_fond = Rectangle { x: f.x, y: f.y + ICONE + 4.0, width: ICONE, height: super::BackgroundPreset::ALL.len() as f32 * pas };
    let pastilles = super::BackgroundPreset::ALL
        .into_iter()
        .enumerate()
        .map(|(i, p)| (p, Rectangle { x: cadre_fond.x + (ICONE - PASTILLE) * 0.5, y: cadre_fond.y + 3.0 + i as f32 * pas, width: PASTILLE, height: PASTILLE }))
        .collect();
    // La liste des styles sous son icone, alignee sur son bord droit (elle reste dans la vue).
    let s = icone(Menu::Style);
    let offerts = super::RenderStyle::offerts();
    let cadre_style = Rectangle { x: s.x + ICONE - LISTE, y: s.y + ICONE + 4.0, width: LISTE, height: offerts.len() as f32 * LIGNE + 6.0 };
    let styles = offerts
        .into_iter()
        .enumerate()
        .map(|(i, st)| (st,Rectangle { x: cadre_style.x + 3.0, y: cadre_style.y + 3.0 + i as f32 * LIGNE, width: LISTE - 6.0, height: LIGNE }))
        .collect();
    PlacesCoin { icones, cadre_fond, pastilles, cadre_style, styles }
}

#[cfg(feature = "view3d")]
fn cible_coin(pl: &PlacesCoin, ouvert: Option<Menu>, p: Point) -> Option<CibleCoin> {
    if let Some((m, _)) = pl.icones.iter().find(|(_, r)| r.contains(p)) {
        return Some(CibleCoin::Icone(*m));
    }
    match ouvert {
        Some(Menu::Fond) => {
            if let Some((f, _)) = pl.pastilles.iter().find(|(_, r)| r.contains(p)) {
                return Some(CibleCoin::Pastille(*f));
            }
            pl.cadre_fond.contains(p).then_some(CibleCoin::Cadre)
        }
        Some(Menu::Style) => {
            if let Some((s, _)) = pl.styles.iter().find(|(_, r)| r.contains(p)) {
                return Some(CibleCoin::Style(*s));
            }
            pl.cadre_style.contains(p).then_some(CibleCoin::Cadre)
        }
        None => None,
    }
}

/// Le menu ouvert, s'il y en a un.
#[cfg(feature = "view3d")]
#[derive(Debug, Default)]
pub(crate) struct EtatCoin {
    ouvert: Option<Menu>,
}

/// Les icones du coin haut droit de la vue : le fond
/// (`View3d::set_background_picker`, une colonne de pastilles) et, a sa
/// gauche, le style de rendu (`set_render_style_picker`, une liste). Un clic
/// sur une icone ouvre (ou referme) son menu ; un choix envoie `Sortie::Fond`
/// ou `Sortie::Style` et referme. Un clic ailleurs, ou Echap, referme sans
/// rien changer (ce clic-la n'atteint pas la vue). Ailleurs, la vue recoit tout.
#[cfg(feature = "view3d")]
pub(crate) struct Coin {
    /// Le fond actuel, si son icone est montree.
    pub(crate) fond: Option<[f32; 4]>,
    /// Le style actuel, si son icone est montree.
    pub(crate) style: Option<super::RenderStyle>,
}

#[cfg(feature = "view3d")]
impl iced::advanced::Widget<Sortie, iced::Theme, iced::Renderer> for Coin {
    fn tag(&self) -> iced::advanced::widget::tree::Tag {
        iced::advanced::widget::tree::Tag::of::<EtatCoin>()
    }

    fn state(&self) -> iced::advanced::widget::tree::State {
        iced::advanced::widget::tree::State::new(EtatCoin::default())
    }

    fn size(&self) -> iced::Size<Length> {
        iced::Size::new(Length::Fill, Length::Fill)
    }

    fn layout(&mut self, _: &mut iced::advanced::widget::Tree, _: &iced::Renderer, limits: &iced::advanced::layout::Limits) -> iced::advanced::layout::Node {
        iced::advanced::layout::Node::new(limits.max())
    }

    fn update(
        &mut self,
        tree: &mut iced::advanced::widget::Tree,
        event: &iced::Event,
        layout: iced::advanced::Layout<'_>,
        cursor: mouse::Cursor,
        _: &iced::Renderer,
        _: &mut dyn iced::advanced::Clipboard,
        shell: &mut Shell<'_, Sortie>,
        _: &Rectangle,
    ) {
        if self.reagir(tree, event.clone(), layout, cursor, shell) == event::Status::Captured {
            shell.capture_event();
        }
    }

    fn mouse_interaction(&self, tree: &iced::advanced::widget::Tree, layout: iced::advanced::Layout<'_>, cursor: mouse::Cursor, _: &Rectangle, _: &iced::Renderer) -> mouse::Interaction {
        let ouvert = tree.state.downcast_ref::<EtatCoin>().ouvert;
        let places = places_du_coin(layout.bounds(), self.fond.is_some(), self.style.is_some());
        match cursor.position().and_then(|p| cible_coin(&places, ouvert, p)) {
            Some(CibleCoin::Icone(_) | CibleCoin::Pastille(_) | CibleCoin::Style(_)) => mouse::Interaction::Pointer,
            // Sur le cadre : rien pour la vue dessous (pas de survol a travers).
            Some(CibleCoin::Cadre) => mouse::Interaction::Idle,
            None => mouse::Interaction::None,
        }
    }

    fn draw(
        &self,
        tree: &iced::advanced::widget::Tree,
        renderer: &mut iced::Renderer,
        _: &iced::Theme,
        _: &iced::advanced::renderer::Style,
        layout: iced::advanced::Layout<'_>,
        cursor: mouse::Cursor,
        viewport: &Rectangle,
    ) {
        use iced::advanced::Renderer as _;
        use iced::advanced::renderer::Quad;
        use iced::advanced::text::{self, Renderer as _};
        use iced::{Background, Border, Color};
        let ouvert = tree.state.downcast_ref::<EtatCoin>().ouvert;
        let b = layout.bounds();
        let places = places_du_coin(b, self.fond.is_some(), self.style.is_some());
        let survol = cursor.position().and_then(|p| cible_coin(&places, ouvert, p));
        let quad = |r: Rectangle, fond: Color, bord: Color, largeur: f32, rayon: f32| {
            (Quad { bounds: r, border: Border { color: bord, width: largeur, radius: rayon.into() }, ..Default::default() }, Background::Color(fond))
        };
        // Sombre et translucide, bord clair : lisible sur tous les fonds.
        let plaque = Color::from_rgba8(30, 30, 34, 0.82);
        let plaque_survol = Color::from_rgba8(60, 60, 66, 0.9);
        let bord = Color::from_rgba8(170, 170, 178, 0.7);
        let gris = Color::from_rgb8(150, 150, 156);
        let accent = Color::from_rgb8(90, 160, 255);
        let mut quads = vec![];
        let mut textes = vec![];
        for (menu, r) in &places.icones {
            let actif = survol == Some(CibleCoin::Icone(*menu)) || ouvert == Some(*menu);
            quads.push(quad(*r, if actif { plaque_survol } else { plaque }, bord, 1.0, 6.0));
            match menu {
                // Trois pastilles (sombre, grise, claire) en triangle.
                Menu::Fond => {
                    let d = 10.0;
                    for (dx, dy, g) in [(4.0, 4.0, 20u8), (12.0, 4.0, 128), (8.0, 12.0, 245)] {
                        quads.push(quad(Rectangle { x: r.x + dx, y: r.y + dy, width: d, height: d }, Color::from_rgb8(g, g, g), gris, 1.0, d * 0.5));
                    }
                }
                // Deux carres : l'un plein (ombre), l'autre au trait (croquis).
                Menu::Style => {
                    let c = 11.0;
                    quads.push(quad(Rectangle { x: r.x + 5.0, y: r.y + 10.0, width: c, height: c }, Color::from_rgb8(140, 140, 148), gris, 1.0, 1.5));
                    quads.push(quad(Rectangle { x: r.x + 10.0, y: r.y + 5.0, width: c, height: c }, Color::TRANSPARENT, Color::from_rgb8(235, 235, 240), 1.5, 1.5));
                }
            }
        }
        match ouvert {
            Some(Menu::Fond) if self.fond.is_some() => {
                quads.push(quad(places.cadre_fond, plaque, bord, 1.0, 6.0));
                for (p, r) in &places.pastilles {
                    let [cr, cg, cb, _] = p.color();
                    let (couleur_bord, largeur) = if Some(p.color()) == self.fond {
                        (accent, 2.0)
                    } else if survol == Some(CibleCoin::Pastille(*p)) {
                        (Color::WHITE, 2.0)
                    } else {
                        (gris, 1.0)
                    };
                    quads.push(quad(*r, Color::from_rgb(cr, cg, cb), couleur_bord, largeur, PASTILLE * 0.5));
                }
            }
            Some(Menu::Style) if self.style.is_some() => {
                quads.push(quad(places.cadre_style, plaque, bord, 1.0, 6.0));
                for (s, r) in &places.styles {
                    // L'autre path tracing (pose par set_render_style) allume la meme ligne.
                    if Some(*s) == self.style || (s.trace() && self.style.is_some_and(|c| c.trace())) {
                        quads.push(quad(*r, Color { a: 0.35, ..accent }, accent, 1.0, 4.0));
                    } else if survol == Some(CibleCoin::Style(*s)) {
                        quads.push(quad(*r, plaque_survol, Color::TRANSPARENT, 0.0, 4.0));
                    }
                    textes.push((s.nom(), Point::new(r.x + 8.0, r.y + r.height * 0.5), r.width - 10.0));
                }
            }
            _ => {}
        }
        // Un calque a part : au-dessus du dessin du shader.
        renderer.with_layer(b, |renderer| {
            for (q, f) in quads {
                renderer.fill_quad(q, f);
            }
            for (contenu, p, largeur) in textes {
                let t = text::Text {
                    content: contenu.to_string(),
                    bounds: iced::Size::new(largeur, LIGNE),
                    size: iced::Pixels(TEXTE),
                    line_height: text::LineHeight::default(),
                    font: renderer.default_font(),
                    align_x: iced::alignment::Horizontal::Left.into(),
                    align_y: iced::alignment::Vertical::Center,
                    shaping: text::Shaping::Advanced,
                    wrapping: text::Wrapping::None,
                };
                renderer.fill_text(t, p, Color::from_rgb8(235, 235, 240), *viewport);
            }
        });
    }
}

#[cfg(feature = "view3d")]
impl Coin {
    /// La reaction a un evenement, dans la forme d'iced 0.13 (statut rendu).
    fn reagir(&mut self, tree: &mut iced::advanced::widget::Tree, event: iced::Event, layout: iced::advanced::Layout<'_>, cursor: mouse::Cursor, shell: &mut Shell<'_, Sortie>) -> event::Status {
        let etat = tree.state.downcast_mut::<EtatCoin>();
        let places = places_du_coin(layout.bounds(), self.fond.is_some(), self.style.is_some());
        let cible = cursor.position().and_then(|p| cible_coin(&places, etat.ouvert, p));
        match event {
            iced::Event::Mouse(mouse::Event::ButtonPressed(bouton)) => {
                let gauche = bouton == mouse::Button::Left;
                match cible {
                    Some(CibleCoin::Icone(m)) if gauche => etat.ouvert = if etat.ouvert == Some(m) { None } else { Some(m) },
                    Some(CibleCoin::Pastille(f)) if gauche => {
                        etat.ouvert = None;
                        shell.publish(Sortie::Fond(f));
                    }
                    Some(CibleCoin::Style(s)) if gauche => {
                        etat.ouvert = None;
                        shell.publish(Sortie::Style(s));
                    }
                    Some(_) => {}
                    // Ferme : le clic est a la vue. Ouvert : il referme, seulement.
                    None if etat.ouvert.is_none() => return event::Status::Ignored,
                    None => etat.ouvert = None,
                }
                shell.invalidate_layout();
                event::Status::Captured
            }
            // Le lacher qui suit un clic dans le coin ne va pas a la vue non plus.
            iced::Event::Mouse(mouse::Event::ButtonReleased(_)) if cible.is_some() => event::Status::Captured,
            iced::Event::Keyboard(keyboard::Event::KeyPressed { key: keyboard::Key::Named(keyboard::key::Named::Escape), .. }) if etat.ouvert.is_some() => {
                etat.ouvert = None;
                event::Status::Captured
            }
            _ => event::Status::Ignored,
        }
    }

}

#[cfg(feature = "view3d")]
pub(crate) class Programme {
    vue: View3d,

    /// La vue telle qu'un panneau l'affiche, sans rien de pose dessus.
    #[cfg(all(test, feature = "testing"))]
    pub(crate) fn element<'a>(vue: &View3d) -> Element<'a, Sortie> {
        let (dessin, icones) = Self::couches(vue);
        Habillage::new(dessin, icones, [None, None, None, None], Self::reserves(vue)).into()
    }

    /// La place prise par la vue dans chaque coin (ordre de `Corner`) : la
    /// legende, les icones, rien, le compteur.
    pub(crate) fn reserves(vue: &View3d) -> [Vector; 4] {
        let legende = vue.legende.as_ref().map_or(0.0, |t| super::taille_legende(t).1 + ECART_ICONES);
        let icones = f32::from(u8::from(vue.selecteur_fond) + u8::from(vue.selecteur_style)) * (ICONE + ECART_ICONES);
        let compteur = if vue.style_rendu.trace() { COMPTEUR + ECART_ICONES } else { 0.0 };
        [Vector::new(0.0, legende), Vector::new(icones, 0.0), Vector::ZERO, Vector::new(0.0, compteur)]
    }

    /// Le dessin et ses textes, sur toute la place, sur le fond de la vue ;
    /// et les icones du coin haut droit, a mettre au-dessus de tout.
    pub(crate) fn couches<'a>(vue: &View3d) -> (Element<'a, Sortie>, Option<Element<'a, Sortie>>) {
        let [r, g, b, a] = vue.fond_effectif();
        let dessin: Element<'a, Sortie> = iced::widget::shader(Programme { vue: vue.clone() }).width(Length::Fill).height(Length::Fill).into();
        // Par-dessus le dessin : les noms des axes infinis et les autres textes.
        let mut calques = vec![dessin];
        if vue.axes && vue.style_axes == super::AxesStyle::SketchUp && vue.lettres_axes {
            calques.push(Element::new(Lettres { vue: vue.clone() }));
        }
        if !vue.etiquettes.is_empty() {
            calques.push(Element::new(Etiquettes { vue: vue.clone() }));
        }
        if vue.banniere.is_some() {
            calques.push(Element::new(Banniere { vue: vue.clone() }));
        }
        if vue.legende.is_some() {
            calques.push(Element::new(Legende { vue: vue.clone() }));
        }
        if vue.style_rendu.trace() {
            calques.push(Element::new(Compteur { vue: vue.clone() }));
        }
        let icones = (vue.selecteur_fond || vue.selecteur_style).then(|| {
            Element::new(Coin { fond: vue.selecteur_fond.then_some(vue.fond), style: vue.selecteur_style.then_some(vue.style_rendu) })
        });
        // Toujours une pile, meme d'un seul calque : un texte qui apparait ne
        // fait pas perdre a la vue son etat (un geste en cours).
        let dessin = iced::widget::container(iced::widget::Stack::with_children(calques))
            .width(Length::Fill)
            .height(Length::Fill)
            .style(move |_| iced::widget::container::Style { background: Some(iced::Color::from_rgba(r, g, b, a).into()), ..Default::default() })
            .into();
        (dessin, icones)
    }

    fn camera_du_geste(&self, g: &Glisse, p: Point, bounds: Rectangle) -> Camera {
        let (dx, dy) = (p.x - g.depart.x, p.y - g.depart.y);
        match g.geste {
            Geste::Orbite => g.camera.orbiter(g.pivot, dx, dy),
            Geste::Deplacement => g.camera.deplacer(g.pivot, dx, dy, bounds.height),
            // Vers le haut : on se rapproche du point vise a l'appui.
            Geste::Zoom => g.camera.zoomer(g.pivot, ZOOM_PAR_PIXEL.powf(dy)),
            Geste::Clic | Geste::Application => g.camera,
        }
    }

    /// Un evenement de glisser de l'application, le curseur en `position`
    /// (dans la fenetre).
    fn glisser(&self, phase: DragPhase, g: &Glisse, position: Point, bounds: Rectangle, touches: keyboard::Modifiers) -> Sortie {
        let (x, y) = (position.x - bounds.x, position.y - bounds.y);
        let ray = self.vue.ray(x, y, bounds.width, bounds.height);
        Sortie::Event(View3dEvent::Drag { phase, start_hit: g.debut, ray, x, y, modifiers: touches })
    }

    /// Le geste d'un bouton, selon la navigation et l'outil.
    fn geste(&self, bouton: mouse::Button, touches: keyboard::Modifiers) -> Geste {
        match self.vue.navigation {
            Navigation::Default => match bouton {
                mouse::Button::Left if touches.shift() => Geste::Deplacement,
                mouse::Button::Left => Geste::Orbite,
                mouse::Button::Middle => Geste::Deplacement,
                _ => Geste::Clic,
            },
            Navigation::SketchUp => match bouton {
                mouse::Button::Middle if touches.shift() => Geste::Deplacement,
                mouse::Button::Middle => Geste::Orbite,
                // Glisser a droite deplace aussi ; un clic droit reste un `Picked` (menu contextuel).
                mouse::Button::Right => Geste::Deplacement,
                mouse::Button::Left => match self.vue.outil {
                    NavTool::Select => Geste::Application,
                    NavTool::Orbit => Geste::Orbite,
                    NavTool::Pan => Geste::Deplacement,
                    NavTool::Zoom => Geste::Zoom,
                },
                _ => Geste::Clic,
            },
        }
    }

    /// Les touches de la navigation SketchUp (curseur sur la vue) : un outil a
    /// ranger dans le document, ou une camera (Maj + Z : tout cadrer).
    fn touche(&self, key: &keyboard::Key, touches: keyboard::Modifiers, bounds: Rectangle) -> Option<Sortie> {
        use keyboard::key::Named;
        if touches.control() || touches.alt() || touches.logo() {
            return None;
        }
        // Sans les touches de navigation, seul Maj + Z (tout cadrer) reste.
        let maj_z = matches!(key.as_ref(), keyboard::Key::Character(c) if c.eq_ignore_ascii_case("z")) && touches.shift();
        if !self.vue.cles_navigation && !maj_z {
            return None;
        }
        let outil = match key.as_ref() {
            keyboard::Key::Named(Named::Escape) => NavTool::Select,
            keyboard::Key::Character(c) if c.eq_ignore_ascii_case("o") => NavTool::Orbit,
            keyboard::Key::Character(c) if c.eq_ignore_ascii_case("h") => NavTool::Pan,
            keyboard::Key::Character(c) if c.eq_ignore_ascii_case("z") && touches.shift() => {
                let (a, b) = self.vue.boite()?;
                let mut camera = self.vue.camera;
                camera.cadrer(a, b, bounds.width / bounds.height.max(1.0));
                return Some(Sortie::Camera(camera));
            }
            keyboard::Key::Character(c) if c.eq_ignore_ascii_case("z") => NavTool::Zoom,
            _ => return None,
        };
        // Echap deja en Select : laisse passer, l'application s'en sert.
        (outil != self.vue.outil).then_some(Sortie::Outil(outil))
    }

    /// Une touche pour l'application (`set_key_events`) : curseur sur la vue,
    /// pas de clic ailleurs depuis, sans Ctrl, Alt ni Logo (ceux-la restent
    /// aux raccourcis de la fenetre).
    fn touche_application(&self, ici: bool, key: keyboard::Key, modifiers: keyboard::Modifiers, pressed: bool, location: keyboard::Location) -> Option<Sortie> {
        if !self.vue.cles_application || !ici || modifiers.control() || modifiers.alt() || modifiers.logo() {
            return None;
        }
        Some(Sortie::Event(View3dEvent::Key { key, modifiers, pressed, location }))
    }

    /// La reaction a un evenement, dans la forme d'iced 0.13 : les messages en
    /// plus du dernier vont dans `publies`, une image de plus dans `redessin`.
    fn reagir(&self, etat: &mut Etat3d, event: iced::Event, bounds: Rectangle, cursor: mouse::Cursor, publies: &mut Vec<Sortie>, redessin: &mut bool) -> (event::Status, Option<Sortie>) {
        let sketchup = self.vue.navigation == Navigation::SketchUp;
        if etat.reprise_cles != self.vue.reprise_cles {
            etat.reprise_cles = self.vue.reprise_cles;
            etat.ailleurs = false;
        }
        match event {
            // Rendu : une image de plus tant que l'accumulation n'est pas
            // finie, ou que des pieces se preparent (hors de ce fil).
            iced::Event::Window(iced::window::Event::RedrawRequested(_)) => {
                let rendu = self.vue.style_rendu.trace() && self.vue.rt_compteur.load(std::sync::atomic::Ordering::Relaxed) < self.vue.rt_max;
                // iced 0.14 ne redessine que sur demande. Une scene qui change
                // fait lancer ses preparations par le dessin qui suit cet
                // evenement (`preparations` est encore a zero ici) : une image
                // de plus, ou elles se comptent ; le compteur prend la suite.
                let signature = self.vue.signature_preparation();
                let nouvelle = etat.preparation_vue != Some(signature);
                etat.preparation_vue = Some(signature);
                let compte = self.vue.rt_compteur.load(std::sync::atomic::Ordering::Relaxed);
                let compte_change = self.vue.style_rendu.trace() && etat.compte_vu != compte;
                etat.compte_vu = compte;
                if rendu || nouvelle || compte_change || self.vue.preparations.load(std::sync::atomic::Ordering::Relaxed) > 0 {
                    *redessin = true;
                }
            }
            iced::Event::Keyboard(keyboard::Event::ModifiersChanged(m)) => {
                etat.touches = m;
                // Pour l'application, curseur sur la vue (meme apres un
                // clic ailleurs : ce n'est pas de la frappe). Non capture :
                // la fenetre les voit aussi.
                if self.vue.cles_application && cursor.is_over(bounds) {
                    return (event::Status::Ignored, Some(Sortie::Event(View3dEvent::ModifiersChanged(m))));
                }
            }
            iced::Event::Keyboard(keyboard::Event::KeyPressed { key, modifiers, location, .. }) => {
                // Echap pendant un glisser de l'application : abandon.
                if let Some(g) = &mut etat.glisse
                    && g.geste == Geste::Application
                    && g.bouge
                    && !g.annule
                    && key == keyboard::Key::Named(keyboard::key::Named::Escape)
                {
                    g.annule = true;
                    let g = *g;
                    let position = cursor.position().unwrap_or(g.depart);
                    return (event::Status::Captured, Some(self.glisser(DragPhase::Cancel, &g, position, bounds, etat.touches)));
                }
                let ici = cursor.is_over(bounds) && !etat.ailleurs;
                if sketchup
                    && etat.glisse.is_none()
                    && ici
                    && let Some(s) = self.touche(&key, modifiers, bounds)
                {
                    if let Sortie::Camera(c) = s {
                        publies.push(Sortie::Camera(c));
                        return (event::Status::Captured, Some(Sortie::Event(View3dEvent::CameraChanged(c))));
                    }
                    return (event::Status::Captured, Some(s));
                }
                // Un raccourci de la fenetre passe avant l'application, comme
                // un accelerateur de menu : non capture, la fenetre l'execute.
                if self.vue.cles_application && ici && crate::screens::laisser_a_la_fenetre(&mut etat.laissees, &key, modifiers, true) {
                    return (event::Status::Ignored, None);
                }
                if let Some(s) = self.touche_application(ici, key, modifiers, true, location) {
                    return (event::Status::Captured, Some(s));
                }
            }
            iced::Event::Keyboard(keyboard::Event::KeyReleased { key, modifiers, location, .. }) => {
                if crate::screens::laisser_a_la_fenetre(&mut etat.laissees, &key, modifiers, false) {
                    return (event::Status::Ignored, None);
                }
                let ici = cursor.is_over(bounds) && !etat.ailleurs;
                if let Some(s) = self.touche_application(ici, key, modifiers, false, location) {
                    return (event::Status::Captured, Some(s));
                }
            }
            iced::Event::Mouse(mouse::Event::ButtonPressed(_)) if !cursor.is_over(bounds) => {
                // Un clic ailleurs (l'editeur...) : les touches ne sont plus pour la vue.
                etat.ailleurs = true;
            }
            iced::Event::Mouse(mouse::Event::ButtonPressed(bouton)) => {
                etat.ailleurs = false;
                if etat.glisse.is_none()
                    && let (Some(local), Some(depart)) = (cursor.position_in(bounds), cursor.position())
                {
                    let geste = self.geste(bouton, etat.touches);
                    let pivot = self.vue.point_sous(local.x, local.y, bounds.width, bounds.height);
                    let debut = if geste == Geste::Application { self.vue.pick(local.x, local.y, bounds.width, bounds.height) } else { None };
                    etat.glisse = Some(Glisse { bouton, geste, depart, camera: self.vue.camera, pivot, bouge: false, debut, annule: false });
                    return (event::Status::Captured, None);
                }
            }
            iced::Event::Mouse(mouse::Event::CursorMoved { position }) => {
                if let Some(g) = &mut etat.glisse {
                    let demarre = !g.bouge && position.distance(g.depart) > SEUIL_CLIC;
                    if demarre {
                        g.bouge = true;
                    }
                    let g = *g;
                    if g.geste == Geste::Application {
                        if !g.bouge || g.annule {
                            return (event::Status::Captured, None);
                        }
                        let phase = if demarre { DragPhase::Start } else { DragPhase::Move };
                        return (event::Status::Captured, Some(self.glisser(phase, &g, position, bounds, etat.touches)));
                    }
                    if g.bouge && g.geste != Geste::Clic {
                        return (event::Status::Captured, Some(Sortie::Camera(self.camera_du_geste(&g, position, bounds))));
                    }
                    return (event::Status::Captured, None);
                }
                let Some(local) = cursor.position_in(bounds) else {
                    // Sorti de la vue : plus rien dessous.
                    if self.vue.survol && etat.survol.is_some() {
                        etat.survol = None;
                        return (event::Status::Ignored, Some(Sortie::Event(View3dEvent::Hovered(None))));
                    }
                    return (event::Status::Ignored, None);
                };
                if self.vue.survol || self.vue.pointeur {
                    let hit = self.vue.pick(local.x, local.y, bounds.width, bounds.height);
                    let mut sortie = None;
                    let cle = hit.as_ref().map(|h| (h.mesh, h.triangle, h.marker));
                    if self.vue.survol && cle != etat.survol {
                        etat.survol = cle;
                        sortie = Some(Sortie::Event(View3dEvent::Hovered(hit)));
                    }
                    if self.vue.pointeur {
                        if let Some(s) = sortie.take() {
                            publies.push(s);
                        }
                        let ray = self.vue.ray(local.x, local.y, bounds.width, bounds.height);
                        sortie = Some(Sortie::Event(View3dEvent::Pointer { ray, x: local.x, y: local.y, hit }));
                    }
                    return (event::Status::Ignored, sortie);
                }
            }
            iced::Event::Mouse(mouse::Event::ButtonReleased(bouton)) => {
                if let Some(g) = etat.glisse.filter(|g| g.bouton == bouton) {
                    etat.glisse = None;
                    if g.geste == Geste::Application && g.bouge {
                        if g.annule {
                            return (event::Status::Captured, None);
                        }
                        let position = cursor.position().unwrap_or(g.depart);
                        return (event::Status::Captured, Some(self.glisser(DragPhase::End, &g, position, bounds, etat.touches)));
                    }
                    if !g.bouge {
                        // Double clic du milieu (SketchUp) : recentre sur le point vise.
                        if sketchup && bouton == mouse::Button::Middle {
                            let maintenant = Instant::now();
                            let double = etat.clic_milieu.is_some_and(|(t, p)| maintenant.duration_since(t) <= DOUBLE_CLIC && p.distance(g.depart) <= SEUIL_DOUBLE);
                            if double {
                                etat.clic_milieu = None;
                                let camera = g.camera.recentrer(g.pivot);
                                publies.push(Sortie::Camera(camera));
                                return (event::Status::Captured, Some(Sortie::Event(View3dEvent::CameraChanged(camera))));
                            }
                            etat.clic_milieu = Some((maintenant, g.depart));
                        }
                        // Avec un outil de navigation, le clic gauche ne designe pas.
                        if sketchup && bouton == mouse::Button::Left && !matches!(g.geste, Geste::Clic | Geste::Application) {
                            return (event::Status::Captured, None);
                        }
                        let local = Point::new(g.depart.x - bounds.x, g.depart.y - bounds.y);
                        let hit = self.vue.pick(local.x, local.y, bounds.width, bounds.height);
                        return (event::Status::Captured, Some(Sortie::Event(View3dEvent::Picked { hit, button: bouton, modifiers: etat.touches })));
                    }
                    if g.geste != Geste::Clic {
                        let camera = self.camera_du_geste(&g, cursor.position().unwrap_or(g.depart), bounds);
                        publies.push(Sortie::Camera(camera));
                        return (event::Status::Captured, Some(Sortie::Event(View3dEvent::CameraChanged(camera))));
                    }
                    return (event::Status::Captured, None);
                }
            }
            iced::Event::Mouse(mouse::Event::WheelScrolled { delta }) => {
                if let Some(local) = cursor.position_in(bounds) {
                    let (x, y, par) = match delta {
                        mouse::ScrollDelta::Lines { x, y } => (x, y, 1.0),
                        mouse::ScrollDelta::Pixels { x, y } => (x, y, 40.0),
                    };
                    // Maj + molette arrive parfois en defilement horizontal
                    // (Windows, selon la souris) : winit y donne x positif pour
                    // la molette vers le haut, comme y.
                    let crans = if y == 0.0 && etat.touches.shift() { x } else { y } / par;
                    if (self.vue.molette && etat.touches.control()) || (self.vue.molette_maj && etat.touches.shift()) || (self.vue.molette_alt && etat.touches.alt()) {
                        let ray = self.vue.ray(local.x, local.y, bounds.width, bounds.height);
                        return (event::Status::Captured, Some(Sortie::Event(View3dEvent::Wheel { delta: crans, modifiers: etat.touches, ray, x: local.x, y: local.y })));
                    }
                    let vers = self.vue.point_sous(local.x, local.y, bounds.width, bounds.height);
                    let camera = self.vue.camera.zoomer(vers, 0.85f32.powf(crans));
                    publies.push(Sortie::Camera(camera));
                    return (event::Status::Captured, Some(Sortie::Event(View3dEvent::CameraChanged(camera))));
                }
            }
            _ => {}
        }
        (event::Status::Ignored, None)
    }

    impl shader::Program<Sortie> {
        type State = Etat3d;
        type Primitive = Primitif;

        fn update(&self, etat: &mut Etat3d, event: &iced::Event, bounds: Rectangle, cursor: mouse::Cursor) -> Option<shader::Action<Sortie>> {
            let (mut publies, mut redessin) = (vec![], false);
            let (statut, sortie) = self.reagir(etat, event.clone(), bounds, cursor, &mut publies, &mut redessin);
            publies.extend(sortie);
            // iced 0.14 : un seul message par evenement ; plusieurs vont ensemble.
            let message = if publies.len() > 1 { Some(Sortie::Plusieurs(publies)) } else { publies.pop() };
            if redessin && message.is_none() {
                return Some(shader::Action::request_redraw());
            }
            crate::widgets::canvas_action::action(statut, message)
        }

        fn draw(&self, _etat: &Etat3d, _cursor: mouse::Cursor, _bounds: Rectangle) -> Primitif {
            chrono_vue3d_dessinee();
            Primitif { vue: self.vue.clone() }
        }

        fn mouse_interaction(&self, etat: &Etat3d, bounds: Rectangle, cursor: mouse::Cursor) -> mouse::Interaction {
            let application = match self.vue.curseur {
                Cursor::Default => mouse::Interaction::default(),
                Cursor::Move => mouse::Interaction::Move,
                Cursor::Rotate => mouse::Interaction::Grab,
                Cursor::Scale => mouse::Interaction::ResizingDiagonallyDown,
                Cursor::Crosshair => mouse::Interaction::Crosshair,
            };
            match etat.glisse {
                Some(g) if g.bouge && !matches!(g.geste, Geste::Clic | Geste::Application) => mouse::Interaction::Grabbing,
                // Le glisser de l'outil de l'application garde son curseur.
                Some(g) if g.geste == Geste::Application => application,
                Some(_) => mouse::Interaction::default(),
                None if !cursor.is_over(bounds) => mouse::Interaction::default(),
                // L'outil de navigation se voit au curseur, sinon celui de l'application.
                None if self.vue.navigation == Navigation::SketchUp => match self.vue.outil {
                    NavTool::Select => application,
                    NavTool::Orbit | NavTool::Pan => mouse::Interaction::Grab,
                    NavTool::Zoom => mouse::Interaction::ResizingVertically,
                },
                None => application,
            }
        }
    }
}

/// Ce que le widget donne a dessiner : la scene telle quelle (les maillages
/// sont partages, pas copies).
#[cfg(feature = "view3d")]
#[derive(Debug)]
pub(crate) class Primitif {
    vue: View3d,

    impl shader::Primitive {
        type Pipeline = Gpu;

        fn prepare(&self, gpu: &mut Gpu, device: &wgpu::Device, queue: &wgpu::Queue, bounds: &Rectangle, viewport: &shader::Viewport) {
            if bounds.width < 1.0 || bounds.height < 1.0 {
                return;
            }
            let debut = chrono_actif().then(Instant::now);
            let taille = viewport.physical_size();
            gpu.profondeur(device, taille.width, taille.height);
            let s = viewport.scale_factor();
            Gpu::rendre_hors_ecran();
            gpu.preparer(device, queue, &self.vue, self.vue.id, [bounds.x * s, bounds.y * s, bounds.width * s, bounds.height * s], s);
            if let Some(d) = debut {
                let preparations = self.vue.preparations.load(std::sync::atomic::Ordering::Relaxed);
                chrono_vue3d_preparee(d, self.vue.id, &self.vue.style_rendu, preparations, self.vue.raytrace_progress());
            }
        }

        fn render(&self, gpu: &Gpu, encoder: &mut wgpu::CommandEncoder, target: &wgpu::TextureView, clip_bounds: &Rectangle<u32>) {
            let debut = chrono_actif().then(Instant::now);
            gpu.passe(encoder, target, self.vue.id, [clip_bounds.x, clip_bounds.y, clip_bounds.width, clip_bounds.height], None);
            if let Some(d) = debut {
                chrono_vue3d_encodee(d, self.vue.id, gpu.triangles.load(std::sync::atomic::Ordering::Relaxed));
            }
        }
    }
}

#[cfg(all(test, feature = "view3d"))]
mod tests {
    use super::*;
    use crate::view3d::{MeshData, StdView};

    use iced::widget::shader::Program;

    const B: Rectangle = Rectangle { x: 0.0, y: 0.0, width: 400.0, height: 300.0 };

    /// Un carre de 4 dans le plan z = 0, vu de dessus.
    fn scene(navigation: Navigation) -> View3d {
        let mut vue = View3d::new();
        let positions = vec![[-2.0, -2.0, 0.0], [2.0, -2.0, 0.0], [2.0, 2.0, 0.0], [-2.0, 2.0, 0.0]];
        vue.add_mesh(MeshData { positions, indices: vec![0, 1, 2, 0, 2, 3], ..Default::default() });
        vue.set_view(StdView::Top);
        vue.set_navigation(navigation);
        vue
    }

    /// Envoie un evenement ; rend ce qui sort (publie, puis rendu).
    fn envoyer(vue: &View3d, etat: &mut Etat3d, ev: iced::Event, curseur: Point) -> Vec<Sortie> {
        let (mut publies, mut redessin) = (vec![], false);
        let (_, sortie) = Programme { vue: vue.clone() }.reagir(etat, ev, B, mouse::Cursor::Available(curseur), &mut publies, &mut redessin);
        publies.extend(sortie);
        publies
    }

    /// Appui, deplacement eventuel, lacher : tout ce qui sort.
    fn geste(vue: &View3d, etat: &mut Etat3d, bouton: mouse::Button, de: Point, a: Point) -> Vec<Sortie> {
        let mut s = envoyer(vue, etat, iced::Event::Mouse(mouse::Event::ButtonPressed(bouton)), de);
        if a != de {
            s.extend(envoyer(vue, etat, iced::Event::Mouse(mouse::Event::CursorMoved { position: a }), a));
        }
        s.extend(envoyer(vue, etat, iced::Event::Mouse(mouse::Event::ButtonReleased(bouton)), a));
        s
    }

    fn camera(s: &[Sortie]) -> bool {
        s.iter().any(|s| matches!(s, Sortie::Camera(_)))
    }

    fn designe(s: &[Sortie]) -> bool {
        s.iter().any(|s| matches!(s, Sortie::Event(View3dEvent::Picked { .. })))
    }


    fn touche_nommee(n: keyboard::key::Named) -> keyboard::Event {
        let key = keyboard::Key::Named(n);
        keyboard::Event::KeyPressed { key: key.clone(), modified_key: key, physical_key: keyboard::key::Physical::Unidentified(keyboard::key::NativeCode::Unidentified), location: keyboard::Location::Standard, repeat: false, modifiers: keyboard::Modifiers::empty(), text: None }
    }
    fn touche(vue: &View3d, etat: &mut Etat3d, c: &str, touches: keyboard::Modifiers) -> Vec<Sortie> {
        let key = keyboard::Key::Character(c.into());
        let ev = keyboard::Event::KeyPressed { key: key.clone(), modified_key: key, physical_key: keyboard::key::Physical::Unidentified(keyboard::key::NativeCode::Unidentified), location: keyboard::Location::Standard, repeat: false, modifiers: touches, text: None };
        envoyer(vue, etat, iced::Event::Keyboard(ev), Point::new(200.0, 150.0))
    }

    #[test]
    fn navigation_par_defaut_inchangee() {
        let vue = scene(Navigation::Default);
        let mut etat = Etat3d::default();
        let (c, loin) = (Point::new(200.0, 150.0), Point::new(260.0, 150.0));
        assert!(camera(&geste(&vue, &mut etat, mouse::Button::Left, c, loin)), "gauche : orbite");
        assert!(camera(&geste(&vue, &mut etat, mouse::Button::Middle, c, loin)), "milieu : deplace");
        assert!(designe(&geste(&vue, &mut etat, mouse::Button::Left, c, c)));
        assert!(touche(&vue, &mut etat, "o", keyboard::Modifiers::empty()).is_empty(), "pas de touches");
    }

    #[test]
    fn navigation_sketchup() {
        let mut vue = scene(Navigation::SketchUp);
        let mut etat = Etat3d::default();
        let (c, loin) = (Point::new(200.0, 150.0), Point::new(260.0, 150.0));
        // Le gauche est a l'application : il designe, ne tourne pas.
        let s = geste(&vue, &mut etat, mouse::Button::Left, c, loin);
        assert!(!camera(&s) && !designe(&s), "un glisser gauche ne bouge pas la camera");
        let phases: Vec<DragPhase> = s
            .iter()
            .filter_map(|s| match s {
                Sortie::Event(View3dEvent::Drag { phase, .. }) => Some(*phase),
                _ => None,
            })
            .collect();
        assert_eq!(phases, [DragPhase::Start, DragPhase::End]);
        let Some(Sortie::Event(View3dEvent::Drag { start_hit, ray, x, .. })) = s.first() else { panic!() };
        assert!(start_hit.is_some(), "le carre etait sous le curseur a l'appui");
        assert_eq!(*x, loin.x - B.x);
        let attendu = vue.ray(loin.x, loin.y, B.width, B.height);
        assert_eq!(*ray, attendu, "le rayon sous le curseur maintenant");
        assert!(designe(&geste(&vue, &mut etat, mouse::Button::Left, c, c)));
        // Echap pendant le glisser : Cancel, puis rien au lacher.
        let mut s = envoyer(&vue, &mut etat, iced::Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left)), c);
        s.extend(envoyer(&vue, &mut etat, iced::Event::Mouse(mouse::Event::CursorMoved { position: loin }), loin));
        s.extend(envoyer(&vue, &mut etat, iced::Event::Mouse(mouse::Event::CursorMoved { position: c }), c));
        s.extend(envoyer(&vue, &mut etat, iced::Event::Keyboard(touche_nommee(keyboard::key::Named::Escape)), c));
        s.extend(envoyer(&vue, &mut etat, iced::Event::Mouse(mouse::Event::ButtonReleased(mouse::Button::Left)), c));
        let phases: Vec<DragPhase> = s
            .iter()
            .filter_map(|s| match s {
                Sortie::Event(View3dEvent::Drag { phase, .. }) => Some(*phase),
                _ => None,
            })
            .collect();
        assert_eq!(phases, [DragPhase::Start, DragPhase::Move, DragPhase::Cancel]);
        // Le survol avec `set_pointer_events` : un rayon a chaque mouvement.
        vue.set_pointer_events(true);
        let s = envoyer(&vue, &mut etat, iced::Event::Mouse(mouse::Event::CursorMoved { position: loin }), loin);
        assert!(s.iter().any(|s| matches!(s, Sortie::Event(View3dEvent::Pointer { hit: Some(_), .. }))));
        vue.set_pointer_events(false);
        // Le milieu tourne autour du point vise, Maj + milieu deplace.
        let s = geste(&vue, &mut etat, mouse::Button::Middle, c, loin);
        let Some(Sortie::Camera(orbite)) = s.first() else { panic!("milieu : pas de camera") };
        assert!((orbite.yaw - vue.camera.yaw).abs() > 1.0);
        etat.touches = keyboard::Modifiers::SHIFT;
        let s = geste(&vue, &mut etat, mouse::Button::Middle, c, loin);
        let Some(Sortie::Camera(depl)) = s.first() else { panic!("Maj + milieu : pas de camera") };
        assert_eq!(depl.yaw, vue.camera.yaw);
        assert_ne!(depl.target, vue.camera.target);
        etat.touches = keyboard::Modifiers::empty();
        // Glisser a droite deplace ; un clic droit designe (menu contextuel).
        let s = geste(&vue, &mut etat, mouse::Button::Right, c, loin);
        let Some(Sortie::Camera(droit)) = s.first() else { panic!("droit : pas de camera") };
        assert_eq!(droit.yaw, vue.camera.yaw);
        assert_ne!(droit.target, vue.camera.target);
        let s = geste(&vue, &mut etat, mouse::Button::Right, c, Point::new(202.0, 151.0));
        assert!(s.iter().any(|s| matches!(s, Sortie::Event(View3dEvent::Picked { button: mouse::Button::Right, .. }))));

        // Touches : O, puis le gauche tourne et ne designe plus ; Echap revient.
        let s = touche(&vue, &mut etat, "o", keyboard::Modifiers::empty());
        assert!(matches!(s.as_slice(), [Sortie::Outil(NavTool::Orbit)]));
        vue.set_nav_tool(NavTool::Orbit);
        assert!(camera(&geste(&vue, &mut etat, mouse::Button::Left, c, loin)));
        assert!(!designe(&geste(&vue, &mut etat, mouse::Button::Left, c, c)));
        vue.set_nav_tool(NavTool::Zoom);
        let s = geste(&vue, &mut etat, mouse::Button::Left, c, Point::new(200.0, 100.0));
        let Some(Sortie::Camera(z)) = s.first() else { panic!("zoom : pas de camera") };
        assert!(z.distance < vue.camera.distance, "vers le haut : on se rapproche");
        let echap = keyboard::Event::KeyPressed {
            key: keyboard::Key::Named(keyboard::key::Named::Escape),
            modified_key: keyboard::Key::Named(keyboard::key::Named::Escape),
            physical_key: keyboard::key::Physical::Unidentified(keyboard::key::NativeCode::Unidentified),
            location: keyboard::Location::Standard, repeat: false,
            modifiers: keyboard::Modifiers::empty(),
            text: None,
        };
        let s = envoyer(&vue, &mut etat, iced::Event::Keyboard(echap), c);
        assert!(matches!(s.as_slice(), [Sortie::Outil(NavTool::Select)]));
        vue.set_nav_tool(NavTool::Select);

        // Maj + Z : tout cadrer.
        let mut eloignee = vue.camera;
        eloignee.distance *= 10.0;
        vue.set_camera(eloignee);
        let s = touche(&vue, &mut etat, "Z", keyboard::Modifiers::SHIFT);
        let Some(Sortie::Camera(cadre)) = s.first() else { panic!("Maj + Z : pas de camera") };
        assert!(cadre.distance < eloignee.distance / 2.0);
        vue.set_camera(*cadre);

        // Double clic du milieu : le point vise passe au centre.
        let coin = Point::new(300.0, 100.0);
        let vise = vue.point_sous(coin.x, coin.y, B.width, B.height);
        assert!(!camera(&geste(&vue, &mut etat, mouse::Button::Middle, coin, coin)));
        let s = geste(&vue, &mut etat, mouse::Button::Middle, coin, coin);
        let Some(Sortie::Camera(centre)) = s.first() else { panic!("double clic : pas de camera") };
        assert!((Vec3::from(centre.target) - vise).length() < 1e-4);
        let (o1, o2) = (vue.camera.oeil(), centre.oeil());
        assert!((o2 - o1).dot(vue.camera.avant()).abs() < 1e-4, "l'oeil glisse dans son plan");

    }

    /// Un raccourci de la fenetre (F1) passe avant l'application : l'appui et
    /// son relache ne sont pas captures (la fenetre les voit) et la vue ne
    /// publie rien ; une autre touche (« m ») reste a l'application.
    #[test]
    fn les_raccourcis_passent_avant_l_application() {
        use keyboard::key::Named;
        let mut vue = scene(Navigation::Default);
        vue.set_key_events(true);
        let mut etat = Etat3d::default();
        crate::screens::prendre_les_touches(vec![crate::screens::Raccourci::lire("F1").unwrap()]);
        let c = Point::new(200.0, 150.0);
        let evenement = |key: keyboard::Key, appui: bool| {
            let (physical_key, location, modifiers) = (keyboard::key::Physical::Unidentified(keyboard::key::NativeCode::Unidentified), keyboard::Location::Standard, keyboard::Modifiers::empty());
            iced::Event::Keyboard(if appui {
                keyboard::Event::KeyPressed { key: key.clone(), modified_key: key, physical_key, location, repeat: false, modifiers, text: None }
            } else {
                keyboard::Event::KeyReleased { key: key.clone(), modified_key: key, physical_key, location, modifiers }
            })
        };
        let reagir = |etat: &mut Etat3d, key: keyboard::Key, appui: bool| {
            let (mut publies, mut redessin) = (vec![], false);
            let (statut, sortie) = Programme { vue: vue.clone() }.reagir(etat, evenement(key, appui), B, mouse::Cursor::Available(c), &mut publies, &mut redessin);
            publies.extend(sortie);
            (statut, publies.iter().any(|s| matches!(s, Sortie::Event(View3dEvent::Key { .. }))))
        };
        let f1 = keyboard::Key::Named(Named::F1);
        assert_eq!(reagir(&mut etat, f1.clone(), true), (event::Status::Ignored, false), "F1 a la fenetre");
        assert_eq!(reagir(&mut etat, f1, false), (event::Status::Ignored, false), "son relache aussi");
        let m = keyboard::Key::Character("m".into());
        assert_eq!(reagir(&mut etat, m.clone(), true), (event::Status::Captured, true), "m a l'application");
        assert_eq!(reagir(&mut etat, m, false), (event::Status::Captured, true));
        crate::screens::prendre_les_touches(vec![]);
        assert_eq!(reagir(&mut etat, keyboard::Key::Named(Named::F1), true), (event::Status::Captured, true), "sans raccourci F1, a l'application");
    }

    /// La touche dit d'ou elle vient : le + du pave numerique n'est pas
    /// celui du clavier principal.
    #[test]
    fn touche_du_pave_numerique() {
        let mut vue = scene(Navigation::Default);
        vue.set_key_events(true);
        let mut etat = Etat3d::default();
        let plus = |location: keyboard::Location, appui: bool| {
            let key = keyboard::Key::Character("+".into());
            let physical_key = keyboard::key::Physical::Unidentified(keyboard::key::NativeCode::Unidentified);
            iced::Event::Keyboard(if appui {
                keyboard::Event::KeyPressed { key: key.clone(), modified_key: key, physical_key, location, repeat: false, modifiers: keyboard::Modifiers::empty(), text: None }
            } else {
                keyboard::Event::KeyReleased { key: key.clone(), modified_key: key, physical_key, location, modifiers: keyboard::Modifiers::empty() }
            })
        };
        let ou = |s: &[Sortie]| s.iter().find_map(|s| if let Sortie::Event(View3dEvent::Key { location, pressed, .. }) = s { Some((*location, *pressed)) } else { None });
        let c = Point::new(200.0, 150.0);
        assert_eq!(ou(&envoyer(&vue, &mut etat, plus(keyboard::Location::Numpad, true), c)), Some((keyboard::Location::Numpad, true)));
        assert_eq!(ou(&envoyer(&vue, &mut etat, plus(keyboard::Location::Numpad, false), c)), Some((keyboard::Location::Numpad, false)));
        assert_eq!(ou(&envoyer(&vue, &mut etat, plus(keyboard::Location::Standard, true), c)), Some((keyboard::Location::Standard, true)));
    }

    #[test]
    fn touches_pour_l_application() {
        use keyboard::key::Named;
        let mut vue = scene(Navigation::SketchUp);
        let mut etat = Etat3d::default();
        let c = Point::new(200.0, 150.0);
        let fleche = |vue: &View3d, etat: &mut Etat3d, mods: keyboard::Modifiers, ou: Point| {
            let key = keyboard::Key::Named(Named::ArrowRight);
            let ev = keyboard::Event::KeyPressed { key: key.clone(), modified_key: key, physical_key: keyboard::key::Physical::Unidentified(keyboard::key::NativeCode::Unidentified), location: keyboard::Location::Standard, repeat: false, modifiers: mods, text: None };
            envoyer(vue, etat, iced::Event::Keyboard(ev), ou)
        };
        let cle = |s: &[Sortie]| {
            s.iter().find_map(|s| match s {
                Sortie::Event(View3dEvent::Key { key, pressed, .. }) => Some((key.clone(), *pressed)),
                _ => None,
            })
        };
        assert!(fleche(&vue, &mut etat, keyboard::Modifiers::empty(), c).is_empty(), "non par defaut");
        vue.set_key_events(true);
        assert_eq!(cle(&fleche(&vue, &mut etat, keyboard::Modifiers::empty(), c)), Some((keyboard::Key::Named(Named::ArrowRight), true)));
        assert!(fleche(&vue, &mut etat, keyboard::Modifiers::CTRL, c).is_empty(), "Ctrl : aux raccourcis");
        assert!(fleche(&vue, &mut etat, keyboard::Modifiers::empty(), Point::new(500.0, 500.0)).is_empty(), "curseur hors de la vue");
        let key = keyboard::Key::Named(Named::ArrowRight);
        let lache = keyboard::Event::KeyReleased { key: key.clone(), modified_key: key.clone(), physical_key: keyboard::key::Physical::Unidentified(keyboard::key::NativeCode::Unidentified), location: keyboard::Location::Standard, modifiers: keyboard::Modifiers::empty() };
        assert_eq!(cle(&envoyer(&vue, &mut etat, iced::Event::Keyboard(lache), c)), Some((key, false)));
        // Un clic ailleurs (l'editeur) rend les touches ; un clic dans la vue les reprend.
        envoyer(&vue, &mut etat, iced::Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left)), Point::new(500.0, 500.0));
        assert!(fleche(&vue, &mut etat, keyboard::Modifiers::empty(), c).is_empty());
        // La barre d'outils choisit un outil et rend les touches : sans clic dans la vue.
        vue.claim_keys();
        assert!(cle(&fleche(&vue, &mut etat, keyboard::Modifiers::empty(), c)).is_some(), "claim_keys");
        envoyer(&vue, &mut etat, iced::Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left)), Point::new(500.0, 500.0));
        assert!(fleche(&vue, &mut etat, keyboard::Modifiers::empty(), c).is_empty(), "jusqu'au prochain clic ailleurs");
        geste(&vue, &mut etat, mouse::Button::Left, c, c);
        assert!(cle(&fleche(&vue, &mut etat, keyboard::Modifiers::empty(), c)).is_some());
        // Pendant un glisser aussi (blocage d'axe).
        envoyer(&vue, &mut etat, iced::Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left)), c);
        envoyer(&vue, &mut etat, iced::Event::Mouse(mouse::Event::CursorMoved { position: Point::new(230.0, 150.0) }), Point::new(230.0, 150.0));
        assert!(cle(&fleche(&vue, &mut etat, keyboard::Modifiers::empty(), c)).is_some());
        envoyer(&vue, &mut etat, iced::Event::Mouse(mouse::Event::ButtonReleased(mouse::Button::Left)), c);
        // O : un outil de navigation ; sans les touches de navigation, une touche pour l'application.
        assert!(matches!(touche(&vue, &mut etat, "o", keyboard::Modifiers::empty()).as_slice(), [Sortie::Outil(NavTool::Orbit)]));
        vue.set_nav_keys(false);
        assert!(cle(&touche(&vue, &mut etat, "o", keyboard::Modifiers::empty())).is_some());
        assert!(camera(&touche(&vue, &mut etat, "Z", keyboard::Modifiers::SHIFT)), "Maj + Z reste");
    }

    #[test]
    fn ctrl_molette_pour_l_application() {
        let mut vue = scene(Navigation::Default);
        let mut etat = Etat3d::default();
        let c = Point::new(200.0, 150.0);
        let molette = |vue: &View3d, etat: &mut Etat3d, delta: mouse::ScrollDelta| envoyer(vue, etat, iced::Event::Mouse(mouse::Event::WheelScrolled { delta }), c);
        let cran = mouse::ScrollDelta::Lines { x: 0.0, y: 1.0 };
        let ctrl = |etat: &mut Etat3d, m: keyboard::Modifiers| etat.touches = m;
        // Par defaut, Ctrl + molette zoome comme la molette seule.
        ctrl(&mut etat, keyboard::Modifiers::CTRL);
        assert!(camera(&molette(&vue, &mut etat, cran)));
        vue.set_wheel_events(true);
        let s = molette(&vue, &mut etat, mouse::ScrollDelta::Pixels { x: 0.0, y: -20.0 });
        assert!(!camera(&s), "Ctrl + molette : plus de zoom");
        let Some(Sortie::Event(View3dEvent::Wheel { delta, modifiers, ray, x, y })) = s.first() else { panic!("{s:?}") };
        assert_eq!((*delta, *x, *y), (-0.5, c.x, c.y));
        assert!(modifiers.control());
        assert_eq!(*ray, vue.ray(c.x, c.y, B.width, B.height));
        // Sans Ctrl, ou avec Maj seule : le zoom.
        ctrl(&mut etat, keyboard::Modifiers::empty());
        assert!(camera(&molette(&vue, &mut etat, cran)));
        ctrl(&mut etat, keyboard::Modifiers::SHIFT);
        assert!(camera(&molette(&vue, &mut etat, cran)));
    }

    #[test]
    fn maj_molette_pour_l_application() {
        let mut vue = scene(Navigation::Default);
        let mut etat = Etat3d::default();
        let c = Point::new(200.0, 150.0);
        let molette = |vue: &View3d, etat: &mut Etat3d, delta: mouse::ScrollDelta| envoyer(vue, etat, iced::Event::Mouse(mouse::Event::WheelScrolled { delta }), c);
        let roue = |s: &[Sortie]| match s.first() {
            Some(Sortie::Event(View3dEvent::Wheel { delta, modifiers, .. })) => Some((*delta, modifiers.control(), modifiers.shift())),
            _ => None,
        };
        let cran = mouse::ScrollDelta::Lines { x: 0.0, y: 1.0 };
        // Par defaut, Maj + molette zoome ; set_wheel_events (Ctrl) ne change rien a Maj.
        etat.touches = keyboard::Modifiers::SHIFT;
        assert!(camera(&molette(&vue, &mut etat, cran)));
        vue.set_wheel_events(true);
        assert!(camera(&molette(&vue, &mut etat, cran)), "Ctrl seulement");
        vue.set_wheel_events(false);
        vue.set_shift_wheel_events(true);
        assert_eq!(roue(&molette(&vue, &mut etat, cran)), Some((1.0, false, true)));
        // En defilement horizontal (Windows) : x, de meme signe ; en pixels aussi.
        assert_eq!(roue(&molette(&vue, &mut etat, mouse::ScrollDelta::Lines { x: 1.0, y: 0.0 })), Some((1.0, false, true)));
        assert_eq!(roue(&molette(&vue, &mut etat, mouse::ScrollDelta::Pixels { x: -20.0, y: 0.0 })), Some((-0.5, false, true)));
        // Ctrl seul zoome encore (set_wheel_events n'est pas mis) ; Ctrl + Maj va a l'application.
        etat.touches = keyboard::Modifiers::CTRL;
        assert!(camera(&molette(&vue, &mut etat, cran)));
        etat.touches = keyboard::Modifiers::CTRL | keyboard::Modifiers::SHIFT;
        assert_eq!(roue(&molette(&vue, &mut etat, cran)), Some((1.0, true, true)));
        // Les deux options : chacune ses touches, l'application les distingue.
        vue.set_wheel_events(true);
        etat.touches = keyboard::Modifiers::CTRL;
        assert_eq!(roue(&molette(&vue, &mut etat, cran)), Some((1.0, true, false)));
        // La molette seule zoome toujours ; un defilement horizontal sans Maj ne va pas a l'application.
        etat.touches = keyboard::Modifiers::empty();
        assert!(camera(&molette(&vue, &mut etat, cran)));
        assert!(roue(&molette(&vue, &mut etat, mouse::ScrollDelta::Lines { x: 1.0, y: 0.0 })).is_none());
    }

    #[test]
    fn alt_molette_pour_l_application() {
        let mut vue = scene(Navigation::Default);
        let mut etat = Etat3d::default();
        let c = Point::new(200.0, 150.0);
        let molette = |vue: &View3d, etat: &mut Etat3d| envoyer(vue, etat, iced::Event::Mouse(mouse::Event::WheelScrolled { delta: mouse::ScrollDelta::Lines { x: 0.0, y: -1.0 } }), c);
        let roue = |s: &[Sortie]| match s.first() {
            Some(Sortie::Event(View3dEvent::Wheel { delta, modifiers, .. })) => Some((*delta, modifiers.alt(), modifiers.shift())),
            _ => None,
        };
        // Par defaut, Alt + molette zoome, meme avec les options de Ctrl et de Maj.
        etat.touches = keyboard::Modifiers::ALT;
        assert!(camera(&molette(&vue, &mut etat)));
        vue.set_wheel_events(true);
        vue.set_shift_wheel_events(true);
        assert!(camera(&molette(&vue, &mut etat)), "ni Ctrl ni Maj");
        vue.set_alt_wheel_events(true);
        assert_eq!(roue(&molette(&vue, &mut etat)), Some((-1.0, true, false)));
        // Alt + Maj : l'application voit les deux.
        etat.touches = keyboard::Modifiers::ALT | keyboard::Modifiers::SHIFT;
        assert_eq!(roue(&molette(&vue, &mut etat)), Some((-1.0, true, true)));
        // Sans l'option de Maj, Alt + Maj va quand meme a l'application (Alt a la sienne).
        vue.set_shift_wheel_events(false);
        assert_eq!(roue(&molette(&vue, &mut etat)), Some((-1.0, true, true)));
        // La molette seule zoome toujours.
        etat.touches = keyboard::Modifiers::empty();
        assert!(camera(&molette(&vue, &mut etat)));
    }

    #[test]
    fn touches_de_modification_pour_l_application() {
        let mut vue = scene(Navigation::SketchUp);
        let mut etat = Etat3d::default();
        let (c, dehors) = (Point::new(200.0, 150.0), Point::new(900.0, 900.0));
        let mods = |vue: &View3d, etat: &mut Etat3d, m: keyboard::Modifiers, ou: Point| envoyer(vue, etat, iced::Event::Keyboard(keyboard::Event::ModifiersChanged(m)), ou);
        assert!(mods(&vue, &mut etat, keyboard::Modifiers::ALT, c).is_empty(), "non par defaut");
        assert!(etat.touches.alt());
        vue.set_key_events(true);
        let s = mods(&vue, &mut etat, keyboard::Modifiers::ALT | keyboard::Modifiers::SHIFT, c);
        assert!(matches!(s.as_slice(), [Sortie::Event(View3dEvent::ModifiersChanged(m))] if m.alt() && m.shift()), "{s:?}");
        let s = mods(&vue, &mut etat, keyboard::Modifiers::empty(), c);
        assert!(matches!(s.as_slice(), [Sortie::Event(View3dEvent::ModifiersChanged(m))] if m.is_empty()), "{s:?}");
        assert!(mods(&vue, &mut etat, keyboard::Modifiers::ALT, dehors).is_empty(), "hors de la vue");
    }

    #[test]
    fn le_curseur_de_l_outil_de_l_application() {
        let mut vue = scene(Navigation::SketchUp);
        let mut etat = Etat3d::default();
        let (c, loin) = (Point::new(200.0, 150.0), Point::new(260.0, 150.0));
        let curseur = |vue: &View3d, etat: &Etat3d, p: Point| Programme { vue: vue.clone() }.mouse_interaction(etat, B, mouse::Cursor::Available(p));
        vue.set_cursor(Cursor::Move);
        assert_eq!(curseur(&vue, &etat, c), mouse::Interaction::Move);
        assert_eq!(curseur(&vue, &etat, Point::new(500.0, 500.0)), mouse::Interaction::default(), "hors de la vue");
        // Pendant le glisser de l'outil, le meme ; pendant une orbite, la main fermee.
        envoyer(&vue, &mut etat, iced::Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left)), c);
        envoyer(&vue, &mut etat, iced::Event::Mouse(mouse::Event::CursorMoved { position: loin }), loin);
        assert_eq!(curseur(&vue, &etat, loin), mouse::Interaction::Move);
        envoyer(&vue, &mut etat, iced::Event::Mouse(mouse::Event::ButtonReleased(mouse::Button::Left)), loin);
        envoyer(&vue, &mut etat, iced::Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Middle)), c);
        envoyer(&vue, &mut etat, iced::Event::Mouse(mouse::Event::CursorMoved { position: loin }), loin);
        assert_eq!(curseur(&vue, &etat, loin), mouse::Interaction::Grabbing);
        envoyer(&vue, &mut etat, iced::Event::Mouse(mouse::Event::ButtonReleased(mouse::Button::Middle)), loin);
        vue.set_cursor(Cursor::Scale);
        assert_eq!(curseur(&vue, &etat, c), mouse::Interaction::ResizingDiagonallyDown);
    }

    fn centre(r: Rectangle) -> Point {
        Point::new(r.x + r.width * 0.5, r.y + r.height * 0.5)
    }

    fn icone(pl: &PlacesCoin, m: Menu) -> Rectangle {
        pl.icones.iter().find(|(k, _)| *k == m).map(|(_, r)| *r).expect("icone montree")
    }

    #[test]
    fn places_du_coin_et_reglages() {
        use crate::view3d::{BackgroundPreset, RenderStyle};
        // Le fond seul : en haut a droite.
        let pl = places_du_coin(B, true, false);
        let f = icone(&pl, Menu::Fond);
        assert_eq!((f.x + f.width, f.y), (B.width - MARGE_ICONE, MARGE_ICONE), "en haut a droite");
        assert_eq!(pl.pastilles.len(), 6);
        assert!(pl.pastilles.iter().all(|(_, r)| r.x >= pl.cadre_fond.x && r.x + r.width <= pl.cadre_fond.x + pl.cadre_fond.width && r.y >= pl.cadre_fond.y && r.y + r.height <= pl.cadre_fond.y + pl.cadre_fond.height));
        assert_eq!(cible_coin(&pl, None, centre(f)), Some(CibleCoin::Icone(Menu::Fond)));
        assert_eq!(cible_coin(&pl, None, centre(pl.pastilles[4].1)), None, "ferme : pas de pastilles");
        assert_eq!(cible_coin(&pl, Some(Menu::Fond), centre(pl.pastilles[4].1)), Some(CibleCoin::Pastille(BackgroundPreset::White)));
        assert_eq!(cible_coin(&pl, Some(Menu::Fond), Point::new(200.0, 150.0)), None);
        // Les deux : le style a gauche du fond, sans chevauchement ; sa liste dans la vue.
        let pl = places_du_coin(B, true, true);
        let (f, s) = (icone(&pl, Menu::Fond), icone(&pl, Menu::Style));
        assert_eq!((f.x + f.width, f.y), (B.width - MARGE_ICONE, MARGE_ICONE));
        assert_eq!((s.x + s.width + ECART_ICONES, s.y), (f.x, f.y), "a gauche du fond");
        assert!(pl.cadre_style.x >= 0.0 && pl.cadre_style.x + pl.cadre_style.width <= B.width);
        assert_eq!(pl.styles.iter().map(|(s, _)| *s).collect::<Vec<_>>(), RenderStyle::offerts());
        assert_eq!(pl.styles.iter().filter(|(s, _)| s.trace()).count(), 1, "un seul path tracing");
        assert_eq!(cible_coin(&pl, Some(Menu::Style), centre(pl.styles[3].1)), Some(CibleCoin::Style(RenderStyle::Sketch)));
        assert_eq!(cible_coin(&pl, Some(Menu::Style), centre(pl.styles[2].1)), Some(CibleCoin::Style(RenderStyle::Shadowed)));
        assert_eq!(cible_coin(&pl, Some(Menu::Fond), centre(pl.styles[1].1)), None, "la liste fermee");
        // Le style seul : en haut a droite.
        let pl = places_du_coin(B, false, true);
        assert_eq!(icone(&pl, Menu::Style).x + ICONE, B.width - MARGE_ICONE);

        // Les reglages.
        let mut v = View3d::new();
        assert_eq!(v.background_preset(), Some(BackgroundPreset::Black));
        v.set_background_preset(BackgroundPreset::Navy);
        assert_eq!(v.background(), BackgroundPreset::Navy.color());
        v.set_background([0.5, 0.2, 0.1, 1.0]);
        assert_eq!(v.background_preset(), None);
        assert!(!v.selecteur_fond && !v.selecteur_style, "pas d'icones par defaut");
        assert_eq!(v.render_style(), RenderStyle::Shaded);
        // Clair ou sombre, pour la grille et les lettres.
        let clairs: Vec<bool> = BackgroundPreset::ALL
            .into_iter()
            .map(|p| {
                v.set_background_preset(p);
                v.fond_clair()
            })
            .collect();
        assert_eq!(clairs, [false, false, false, true, true, false]);
        // La grille se detache de chaque fond (sa couleur melangee au fond).
        v.show_grid(Some(10.0));
        let ecart = |v: &View3d| {
            let c = v.tous_les_traits()[0].color;
            let f = v.fond_effectif();
            let vu = super::super::luminance([0, 1, 2, 3].map(|k| c[k] * c[3] + f[k] * (1.0 - c[3])));
            (vu - super::super::luminance(f)).abs()
        };
        for p in BackgroundPreset::ALL {
            v.set_background_preset(p);
            assert!(ecart(&v) > 0.12, "{p:?} : grille a {} du fond", ecart(&v));
        }
        // Croquis : le papier quel que soit le fond, une grille bleu clair.
        v.set_background_preset(BackgroundPreset::Black);
        v.set_render_style(RenderStyle::Sketch);
        assert_eq!(v.render_style(), RenderStyle::Sketch);
        assert_eq!(v.fond_effectif(), super::super::PAPIER);
        assert!(v.fond_clair());
        let c = v.tous_les_traits()[0].color;
        assert!(c[2] > c[0] + 0.3, "grille bleue : {c:?}");
        assert!(ecart(&v) > 0.12, "grille sur le papier : {}", ecart(&v));
        v.set_sketch_wash(3.0);
        assert_eq!(v.lavis, 1.0);
    }

    /// Par la vue entiere (le dessin, le coin par-dessus) : un clic sur une
    /// icone ou un choix n'atteint pas la vue ; un choix envoie le fond ou
    /// le style ; ouvert, un clic ailleurs ou Echap referme seulement.
    #[cfg(feature = "testing")]
    #[test]
    fn choix_du_fond_et_du_style_par_le_coin() {
        use crate::view3d::{BackgroundPreset, RenderStyle};
        use iced::advanced::widget::Tree;
        let mut vue = scene(Navigation::SketchUp);
        vue.set_background_picker(true);
        vue.set_render_style_picker(true);
        let mut element = Programme::element(&vue);
        let renderer = crate::testing::capture::moteur();
        let (mut arbre, racine) = crate::testing::capture::disposer(&mut element, &renderer, B.width as u32, B.height as u32);
        let mut element = element;
        let mut envoyer = |arbre: &mut Tree, ev: iced::Event, p: Point| {
            let mut sorties = vec![];
            let mut shell = Shell::new(&mut sorties);
            element.as_widget_mut().update(arbre, &ev, iced::advanced::Layout::new(&racine), mouse::Cursor::Available(p), &renderer, &mut iced::advanced::clipboard::Null, &mut shell, &B);
            sorties
        };
        let clic = |envoyer: &mut dyn FnMut(&mut Tree, iced::Event, Point) -> Vec<Sortie>, arbre: &mut Tree, p: Point| {
            let mut s = envoyer(arbre, iced::Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left)), p);
            s.extend(envoyer(arbre, iced::Event::Mouse(mouse::Event::ButtonReleased(mouse::Button::Left)), p));
            s
        };
        let pl = places_du_coin(B, true, true);
        let (sur_fond, sur_style) = (centre(icone(&pl, Menu::Fond)), centre(icone(&pl, Menu::Style)));
        let (blanc, croquis, milieu) = (centre(pl.pastilles[4].1), centre(pl.styles[3].1), Point::new(200.0, 150.0));
        // Ferme : un clic au milieu va a la vue ; l'emplacement du blanc aussi.
        assert!(designe(&clic(&mut envoyer, &mut arbre, milieu)));
        assert!(designe(&clic(&mut envoyer, &mut arbre, blanc)));
        // L'icone ouvre, sans que la vue le voie ; le blanc envoie le fond et referme.
        assert!(clic(&mut envoyer, &mut arbre, sur_fond).is_empty());
        let s = clic(&mut envoyer, &mut arbre, blanc);
        assert!(matches!(s.as_slice(), [Sortie::Fond(BackgroundPreset::White)]), "{s:?}");
        assert!(designe(&clic(&mut envoyer, &mut arbre, blanc)), "referme");
        // Le style : la liste s'ouvre, « Croquis » l'envoie.
        assert!(designe(&clic(&mut envoyer, &mut arbre, croquis)), "ferme : a la vue");
        assert!(clic(&mut envoyer, &mut arbre, sur_style).is_empty());
        let s = clic(&mut envoyer, &mut arbre, croquis);
        assert!(matches!(s.as_slice(), [Sortie::Style(RenderStyle::Sketch)]), "{s:?}");
        // Un menu ouvert, l'autre icone passe a l'autre menu.
        clic(&mut envoyer, &mut arbre, sur_style);
        assert!(clic(&mut envoyer, &mut arbre, sur_fond).is_empty());
        assert!(matches!(clic(&mut envoyer, &mut arbre, blanc).as_slice(), [Sortie::Fond(_)]));
        // Ouvert, un clic ailleurs referme seulement ; le suivant va a la vue.
        clic(&mut envoyer, &mut arbre, sur_fond);
        assert!(clic(&mut envoyer, &mut arbre, milieu).is_empty());
        assert!(designe(&clic(&mut envoyer, &mut arbre, milieu)));
        // Echap referme.
        clic(&mut envoyer, &mut arbre, sur_style);
        envoyer(&mut arbre, iced::Event::Keyboard(touche_nommee(keyboard::key::Named::Escape)), milieu);
        assert!(designe(&clic(&mut envoyer, &mut arbre, croquis)));
        // La main sur les icones ; ailleurs, le curseur de la vue.
        let main = |arbre: &Tree, p: Point| element_curseur(&Programme::element(&vue), arbre, &racine, &renderer, p);
        assert_eq!(main(&arbre, sur_fond), mouse::Interaction::Pointer);
        assert_eq!(main(&arbre, sur_style), mouse::Interaction::Pointer);
        assert_ne!(main(&arbre, milieu), mouse::Interaction::Pointer);
        // Sans les icones : rien au coin.
        vue.set_background_picker(false);
        vue.set_render_style_picker(false);
        let mut sans = Programme::element(&vue);
        let (arbre2, racine2) = crate::testing::capture::disposer(&mut sans, &renderer, B.width as u32, B.height as u32);
        assert_ne!(element_curseur(&sans, &arbre2, &racine2, &renderer, sur_fond), mouse::Interaction::Pointer);
    }

    #[cfg(feature = "testing")]
    fn element_curseur(e: &Element<'_, Sortie>, arbre: &iced::advanced::widget::Tree, racine: &iced::advanced::layout::Node, renderer: &iced::Renderer, p: Point) -> mouse::Interaction {
        e.as_widget().mouse_interaction(arbre, iced::advanced::Layout::new(racine), mouse::Cursor::Available(p), &B, renderer)
    }

    /// Les icones fermees, puis chaque menu ouvert : les pastilles de leur
    /// couleur, le fond actuel cerne de bleu ; les noms des styles, l'actuel
    /// sur fond bleu.
    #[cfg(feature = "testing")]
    #[test]
    fn dessin_du_coin() {
        use crate::view3d::{BackgroundPreset, RenderStyle};
        let mut coin: Element<'_, Sortie> = Element::new(Coin { fond: Some(BackgroundPreset::Charcoal.color()), style: Some(RenderStyle::Shaded) });
        let renderer = crate::testing::capture::moteur();
        let (mut arbre, racine) = crate::testing::capture::disposer(&mut coin, &renderer, B.width as u32, B.height as u32);
        let pl = places_du_coin(B, true, true);
        let (f, s) = (icone(&pl, Menu::Fond), icone(&pl, Menu::Style));
        let rendre = |coin: &Element<'_, Sortie>, arbre: &iced::advanced::widget::Tree| crate::testing::capture::rendre_arbre(coin, arbre, &racine, crate::testing::capture::moteur(), mouse::Cursor::Unavailable);
        let px = |image: &tiny_skia::Pixmap, p: Point| image.pixel(p.x as u32, p.y as u32).map(|c| [c.red(), c.green(), c.blue()]).unwrap_or_default();
        let ferme = rendre(&coin, &arbre);
        let vide = px(&ferme, Point::new(200.0, 150.0));
        assert_ne!(px(&ferme, Point::new(f.x + 13.0, f.y + 17.0)), vide, "l'icone du fond se voit");
        assert_ne!(px(&ferme, Point::new(s.x + 8.0, s.y + 16.0)), vide, "l'icone du style se voit");
        assert_eq!(px(&ferme, centre(pl.pastilles[4].1)), vide, "ferme : pas de pastilles");
        let mut coin = coin;
        let ouvrir = |coin: &mut Element<'_, Sortie>, arbre: &mut iced::advanced::widget::Tree, p: Point| {
            let mut sorties = vec![];
            let mut shell = Shell::new(&mut sorties);
            coin.as_widget_mut().update(arbre, &iced::Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left)), iced::advanced::Layout::new(&racine), mouse::Cursor::Available(p), &renderer, &mut iced::advanced::clipboard::Null, &mut shell, &B);
        };
        // Le fond.
        ouvrir(&mut coin, &mut arbre, centre(f));
        let image = rendre(&coin, &arbre);
        if let Some(d) = std::env::var_os("RUSTUI_CAPTURE") {
            image.save_png(std::path::Path::new(&d).join("coin_fond.png")).unwrap();
        }
        for (p, r) in &pl.pastilles {
            let [cr, cg, cb, _] = p.color();
            let attendu = [cr, cg, cb].map(|v| (v * 255.0).round() as i32);
            let vu = px(&image, centre(*r)).map(i32::from);
            assert!((0..3).all(|k| (vu[k] - attendu[k]).abs() <= 3), "{p:?} : {vu:?} au lieu de {attendu:?}");
        }
        let anneau = px(&image, Point::new(pl.pastilles[1].1.x + 1.0, pl.pastilles[1].1.y + PASTILLE * 0.5));
        assert!(anneau[2] > 200 && anneau[0] < 150, "anneau du fond actuel : {anneau:?}");
        // Le style : la liste remplace les pastilles.
        ouvrir(&mut coin, &mut arbre, centre(s));
        let image = rendre(&coin, &arbre);
        if let Some(d) = std::env::var_os("RUSTUI_CAPTURE") {
            image.save_png(std::path::Path::new(&d).join("coin_style.png")).unwrap();
        }
        assert_eq!(px(&image, centre(pl.pastilles[4].1)), vide, "plus de pastilles");
        for (st, r) in &pl.styles {
            let clairs = (0..r.width as u32).flat_map(|i| (0..r.height as u32).map(move |j| (i, j))).filter(|&(i, j)| px(&image, Point::new(r.x + i as f32, r.y + j as f32))[1] > 180).count();
            assert!(clairs > 15, "{st:?} : le nom s'ecrit ({clairs} pixels clairs)");
        }
        let actuel = px(&image, Point::new(pl.styles[1].1.x + 3.0, pl.styles[1].1.y + 3.0));
        assert!(actuel[2] > actuel[0] + 30, "le style actuel sur fond bleu : {actuel:?}");
    }

    /// Rendu : une image de plus est demandee tant que l'accumulation n'est
    /// pas finie (ni en Shaded, ni sur une carte sans rendu) ; le compteur.
    #[test]
    fn rendu_progressif_et_compteur() {
        use crate::view3d::RenderStyle;
        use std::sync::atomic::Ordering;
        let mut vue = scene(Navigation::SketchUp);
        let mut etat = Etat3d::default();
        let mut redemande = |vue: &View3d| {
            let (mut sorties, mut redessin) = (vec![], false);
            let _ = Programme { vue: vue.clone() }.reagir(&mut etat, iced::Event::Window(iced::window::Event::RedrawRequested(Instant::now())), B, mouse::Cursor::Unavailable, &mut sorties, &mut redessin);
            redessin
        };
        // iced 0.14 ne redessine que sur demande : une scene nouvelle (ou qui
        // change) redemande une image, pour que ses preparations se lancent.
        assert!(redemande(&vue), "scene nouvelle : une image de plus");
        assert!(!redemande(&vue), "Shaded : rien");
        let positions = vec![[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [0.0, 1.0, 0.0]];
        let piece = vue.add_mesh(MeshData { positions, indices: vec![0, 1, 2], ..Default::default() });
        assert!(redemande(&vue), "piece ajoutee : une image de plus");
        assert!(!redemande(&vue));
        vue.set_preload(piece, true);
        assert!(redemande(&vue), "preparation d'avance demandee : une image de plus");
        vue.preparations.store(2, Ordering::Relaxed);
        assert!(redemande(&vue), "preparations en cours : encore");
        vue.preparations.store(0, Ordering::Relaxed);
        assert!(!redemande(&vue));
        vue.set_render_style(RenderStyle::RayTraced);
        vue.set_raytrace_samples(64);
        assert!(redemande(&vue), "a zero : encore");
        assert_eq!(texte_du_compteur(&vue).as_deref(), Some("…"));
        // En cours : la vitesse (10 echantillons en 2 s).
        vue.rt_chrono.lock().unwrap().debut = Some(std::time::Instant::now() - std::time::Duration::from_secs(2));
        vue.rt_compteur.store(10, Ordering::Relaxed);
        assert!(redemande(&vue));
        assert_eq!(texte_du_compteur(&vue).as_deref(), Some("10 / 64 · 5,0 éch./s"));
        assert_eq!(vue.raytrace_progress(), 10);
        let s = vue.raytrace_stats();
        assert_eq!((s.samples, s.target, s.finished, s.rt_cores), (10, 64, false, false));
        assert!((s.samples_per_second - 5.0).abs() < 0.1, "{s:?}");
        // Fini : une image de plus (le dernier compte), puis la carte se repose ;
        // le temps qu'il a fallu, et RT avec les coeurs RT.
        vue.rt_compteur.store(64, Ordering::Relaxed);
        {
            let mut c = vue.rt_chrono.lock().unwrap();
            c.duree = Some(std::time::Duration::from_millis(1500));
            c.coeurs = true;
        }
        assert!(redemande(&vue), "le dernier compte s'affiche");
        assert!(!redemande(&vue), "fini : la carte se repose");
        assert_eq!(texte_du_compteur(&vue).as_deref(), Some("RT · 64 / 64 · 1,50 s"));
        let s = vue.raytrace_stats();
        assert!(s.finished && s.rt_cores && (s.samples_per_second - 64.0 / 1.5).abs() < 1e-6, "{s:?}");
        vue.rt_compteur.store(u32::MAX, Ordering::Relaxed);
        let _ = redemande(&vue);
        assert!(!redemande(&vue), "carte sans rendu");
        assert_eq!(texte_du_compteur(&vue), None);
        assert_eq!(vue.raytrace_progress(), 0);
        // La liste des styles n'en propose qu'un, selon les coeurs RT, sous un seul nom.
        use RenderStyle::*;
        assert_eq!(RenderStyle::offerts_selon(true), [Wireframe, Shaded, Shadowed, Sketch, RayTracedRt]);
        assert_eq!(RenderStyle::offerts_selon(false), [Wireframe, Shaded, Shadowed, Sketch, RayTraced]);
        let attendu = if View3d::rt_cores_available() { RayTracedRt } else { RayTraced };
        assert_eq!(RenderStyle::offerts().last(), Some(&attendu));
        let noms: Vec<_> = RenderStyle::offerts().iter().map(|s| s.label()).collect();
        assert_eq!(noms, ["Fil de fer", "Lissée", "Ombrée", "Croquis", "PathTracing"]);
        assert_eq!(RayTraced.label(), RayTracedRt.label());
    }
}
