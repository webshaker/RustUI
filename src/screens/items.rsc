//! Les elements d'un panneau, reglables en chaine juste apres leur ajout :
//!
//! ```ignore
//! p.add_text("GRILLÉ").color(rust_ui::RED).size(12);
//! p.add_button("Pause   (F8)", Document::pause).small();
//! p.add_input("100", &tick, Document::changer_tick).width(60.0);
//! ```
//!
//! Ils ne deviennent des widgets iced qu'a la fin du remplissage : c'est ce
//! qui permet de les regler apres coup.

use iced::widget::{Space, button, checkbox, column, container, text, text_input, tooltip};
use iced::{Border, Color, Element, Font, Length};

use crate::colors::*;
import { Msg } from "./Panel.rsc";
import { ElementImage } from "./ImageMenu.rsc";
import { TexteCoupe } from "./TexteCoupe.rsc";
import { BulleSiCoupe } from "./BulleSiCoupe.rsc";
#[cfg(feature = "image")]
import { EntreeImage } from "./ImageMenu.rsc";
import { nommer_cible } from "./chrono.rsc";

/// Un texte.
pub struct Text {
    pub(crate) content: String,
    pub(crate) size: u16,
    pub(crate) color: Color,
    pub(crate) mono: bool,
    pub(crate) single_line: bool,
    pub(crate) truncate: bool,
    pub(crate) width: Option<f32>,
    pub(crate) tooltip: Option<String>,
}

impl Text {
    pub(crate) fn new(content: String, size: u16, color: Color) -> Self {
        Text { content, size, color, mono: false, single_line: false, truncate: false, width: None, tooltip: None }
    }

    /// Taille des caracteres, en pixels.
    pub fn size(&mut self, size: u16) -> &mut Self {
        self.size = size;
        self
    }

    pub fn color(&mut self, color: Color) -> &mut Self {
        self.color = color;
        self
    }

    /// Police a chasse fixe (code, colonnes alignees).
    pub fn mono(&mut self) -> &mut Self {
        self.mono = true;
        self
    }

    /// Une seule ligne, coupee a la largeur disponible : un long texte ne
    /// deforme pas ce qui l'entoure (barre d'etat).
    pub fn single_line(&mut self) -> &mut Self {
        self.single_line = true;
        self
    }

    /// Une seule ligne, coupee a la largeur disponible et finie par « … »
    /// quand elle depasse (a chaque largeur, redimensionnement compris) ; le
    /// texte complet en bulle au survol quand il est coupe (sauf `tooltip`
    /// donne, montre toujours). Prend la largeur restante d'une rangee ; avec
    /// `width`, cette largeur. Les retours a la ligne deviennent des espaces.
    pub fn truncate(&mut self) -> &mut Self {
        self.truncate = true;
        self
    }

    /// Largeur fixe, en pixels (une colonne de libelles).
    pub fn width(&mut self, pixels: f32) -> &mut Self {
        self.width = Some(pixels);
        self
    }

    /// Une bulle au survol.
    pub fn tooltip(&mut self, t: impl Into<String>) -> &mut Self {
        self.tooltip = Some(t.into());
        self
    }

    pub(crate) fn view<'a>(self) -> Element<'a, Msg> {
        if self.truncate {
            let coupe = std::rc::Rc::new(std::cell::Cell::new(false));
            let police = self.mono.then_some(Font::MONOSPACE);
            let e: Element<'a, Msg> = TexteCoupe::new(&self.content, self.size, self.color, police, self.width, coupe.clone()).into();
            let (bulle, toujours) = match self.tooltip {
                Some(t) => (t, true),
                None => (self.content, false),
            };
            let bulle = bulle_style(bulle);
            let bulle: Element<'a, Msg> = if toujours { bulle } else { BulleSiCoupe::new(bulle, coupe).into() };
            return tooltip(e, bulle, tooltip::Position::Top).into();
        }
        let mut t = text(self.content).size(u32::from(self.size)).color(self.color);
        if self.mono {
            t = t.font(Font::MONOSPACE);
        }
        if let Some(w) = self.width {
            t = t.width(w);
        }
        let mut e: Element<'a, Msg> = if self.single_line {
            let t = t.wrapping(iced::advanced::text::Wrapping::None).width(Length::Fill);
            crate::layer(container(t).width(Length::Fill).height(20))
        } else {
            t.into()
        };
        if let Some(bulle) = self.tooltip {
            e = tooltip(e, bulle_style(bulle), tooltip::Position::Top).into();
        }
        e
    }
}

/// La bulle d'un texte : 500 px au plus, a la ligne aux mots.
pub(crate) fn bulle_style<'a>(t: String) -> Element<'a, Msg> {
    cadre_bulle(text(t).size(12).width(500))
}

/// La meme bulle, pas plus large que son texte : pour une bulle alignee sur
/// le bord de ce qu'elle decrit (un onglet de document).
pub(crate) fn bulle_ajustee<'a>(t: String) -> Element<'a, Msg> {
    container(cadre_bulle(text(t).size(12))).max_width(516).into()
}

fn cadre_bulle<'a>(t: iced::widget::Text<'a>) -> Element<'a, Msg> {
    container(t.wrapping(iced::advanced::text::Wrapping::WordOrGlyph))
        .padding(8)
        .style(|_| container::Style { background: Some(POPUP_BG.into()), border: Border { color: BORDER, width: 1.0, radius: 4.0.into() }, ..Default::default() })
        .into()
}

/// L'allure d'un bouton.
#[derive(Debug, Clone, Copy, PartialEq)]
pub(crate) enum Kind {
    Normal,
    Primary,
    Secondary,
    Small,
    Accent(Color),
    Tab,
    Flat,
    Link,
    Swatch(Color),
}

/// Un bouton.
pub struct Button {
    pub(crate) label: String,
    pub(crate) detail: Option<(String, Color)>,
    pub(crate) msg: Option<Msg>,
    pub(crate) kind: Kind,
    pub(crate) selected: bool,
    pub(crate) text_color: Option<Color>,
    pub(crate) mono: bool,
    pub(crate) fill: bool,
    pub(crate) size: Option<u16>,
    pub(crate) padding: Option<[u16; 2]>,
    pub(crate) image: Option<std::path::PathBuf>,
    pub(crate) tooltip: Option<String>,
    /// `add_image_menu` : colonnes et entrees du panneau deroule.
    #[cfg_attr(not(feature = "image"), allow(dead_code))]
    pub(crate) menu: Option<(usize, Vec<ElementImage>)>,
}

impl Button {
    pub(crate) fn new(label: String, msg: Option<Msg>) -> Self {
        Button { label, detail: None, msg, kind: Kind::Normal, selected: false, text_color: None, mono: false, fill: false, size: None, padding: None, image: None, tooltip: None, menu: None }
    }

    /// Grise et inerte quand `enabled` est faux.
    pub fn enabled(&mut self, enabled: bool) -> &mut Self {
        if !enabled {
            self.msg = None;
        }
        self
    }

    /// Marque le bouton choisi (onglet actif, ligne selectionnee).
    pub fn selected(&mut self, selected: bool) -> &mut Self {
        self.selected = selected;
        self
    }

    /// L'action principale (bleue), dans une modale par exemple.
    pub fn primary(&mut self) -> &mut Self {
        self.kind = Kind::Primary;
        self
    }

    /// Une action secondaire (grise).
    pub fn secondary(&mut self) -> &mut Self {
        self.kind = Kind::Secondary;
        self
    }

    /// Un petit bouton gris.
    pub fn small(&mut self) -> &mut Self {
        self.kind = Kind::Small;
        self
    }

    /// Un bouton de cette couleur (texte blanc).
    pub fn accent(&mut self, color: Color) -> &mut Self {
        self.kind = Kind::Accent(color);
        self
    }

    /// Un onglet : en couleur quand il est `selected`.
    pub fn tab(&mut self) -> &mut Self {
        self.kind = Kind::Tab;
        self
    }

    /// Sans fond : une ligne cliquable, surlignee au survol ou quand elle est `selected`.
    pub fn flat(&mut self) -> &mut Self {
        self.kind = Kind::Flat;
        self
    }

    /// Un lien : texte bleu, blanc au survol.
    pub fn link(&mut self) -> &mut Self {
        self.kind = Kind::Link;
        self
    }

    /// Un carre de couleur (nuancier), entoure quand il est `selected`.
    pub fn swatch(&mut self, color: Color) -> &mut Self {
        self.kind = Kind::Swatch(color);
        self
    }

    /// Couleur du texte.
    pub fn color(&mut self, color: Color) -> &mut Self {
        self.text_color = Some(color);
        self
    }

    /// Police a chasse fixe.
    pub fn mono(&mut self) -> &mut Self {
        self.mono = true;
        self
    }

    /// Toute la largeur disponible.
    pub fn fill(&mut self) -> &mut Self {
        self.fill = true;
        self
    }

    /// Une seconde ligne, plus petite, sous le libelle.
    pub fn detail(&mut self, t: impl Into<String>, color: Color) -> &mut Self {
        self.detail = Some((t.into(), color));
        self
    }

    /// Taille du texte, en pixels.
    pub fn size(&mut self, size: u16) -> &mut Self {
        self.size = Some(size);
        self
    }

    /// Une bulle au survol.
    pub fn tooltip(&mut self, t: impl Into<String>) -> &mut Self {
        self.tooltip = Some(t.into());
        self
    }

    /// Marges interieures (verticale, horizontale), en pixels.
    pub fn padding(&mut self, vertical: u16, horizontal: u16) -> &mut Self {
        self.padding = Some([vertical, horizontal]);
        self
    }

    pub(crate) fn view<'a>(self) -> Element<'a, Msg> {
        if let Some(Msg::Action(i)) = &self.msg {
            nommer_cible(*i, || {
                // L'infobulle (une icone de barre d'outils), le libelle, sinon l'image.
                let nom = match (&self.tooltip, &self.image) {
                    (Some(t), _) => t.clone(),
                    (None, Some(p)) if self.label.is_empty() => p.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default(),
                    _ => self.label.clone(),
                };
                if self.kind == Kind::Tab { format!("onglet « {nom} »") } else { format!("bouton « {nom} »") }
            });
        }
        let kind = self.kind;
        let taille = self.size.unwrap_or(match kind {
            Kind::Small | Kind::Flat | Kind::Link => 12,
            _ => 13,
        });
        let marge = self.padding.unwrap_or(match kind {
            Kind::Normal => [5, 10],
            Kind::Primary | Kind::Secondary => [6, 16],
            Kind::Small => [3, 8],
            Kind::Accent(_) | Kind::Tab => [5, 14],
            Kind::Flat => [1, 4],
            Kind::Link | Kind::Swatch(_) => [0, 0],
        });
        let mut libelle = text(self.label).size(u32::from(taille));
        if self.mono {
            libelle = libelle.font(Font::MONOSPACE);
        }
        if let Some(c) = self.text_color {
            libelle = libelle.color(c);
        }
        let image = self.image;
        #[cfg(not(feature = "image"))]
        let _ = image;
        let contenu: Element<'a, Msg> = match (kind, self.detail) {
            #[cfg(feature = "image")]
            _ if image.is_some() => {
                let cote = self.size.unwrap_or(32);
                // Inactif : l'image a 35 %, pour que l'outil se lise grise.
                icone(image.unwrap_or_default(), u32::from(cote), if self.msg.is_some() { 1.0 } else { 0.35 })
            }
            (Kind::Swatch(_), _) => Space::new().width(18).height(18).into(),
            (_, Some((d, c))) => column![libelle, text(d).size(u32::from(taille.saturating_sub(2))).color(c)].spacing(1).into(),
            (_, None) => libelle.into(),
        };
        let choisi = self.selected;
        let actif = self.msg.is_some();
        let mut b = button(contenu).padding(marge).style(move |theme, statut| style(kind, choisi, actif, theme, statut));
        if self.fill {
            b = b.width(Length::Fill);
        }
        if let Some(m) = self.msg {
            b = b.on_press(m);
        }
        let e: Element<'a, Msg> = match self.tooltip {
            Some(t) => {
                let bulle = container(text(t).size(12))
                    .padding(6)
                    .style(|_| container::Style { background: Some(POPUP_BG.into()), border: Border { color: BORDER, width: 1.0, radius: 4.0.into() }, ..Default::default() });
                tooltip(b, bulle, tooltip::Position::Bottom).into()
            }
            None => b.into(),
        };
        #[cfg(feature = "image")]
        if let Some((colonnes, entrees)) = self.menu {
            return crate::widgets::Deroulant::new(e, panneau_d_images(colonnes, entrees)).into();
        }
        e
    }
}

/// L'image `chemin` en carre de `cote` pixels ; une place vide si le fichier
/// n'existe pas. Le moteur logiciel d'iced 0.14 (tiny-skia : tests, machine
/// sans GPU) panique au second dessin d'une image qu'il n'a pas pu lire.
#[cfg(feature = "image")]
fn icone<'a>(chemin: std::path::PathBuf, cote: u32, opacite: f32) -> Element<'a, Msg> {
    if chemin.is_file() {
        iced::widget::image(chemin).width(cote).height(cote).opacity(opacite).into()
    } else {
        Space::new().width(cote).height(cote).into()
    }
}

/// Largeur d'une entree du panneau d'un `add_image_menu`.
#[cfg(feature = "image")]
const LARGEUR_ENTREE: f32 = 150.0;
/// Hauteur d'une entree : l'icone de 24 et ses marges.
#[cfg(feature = "image")]
const HAUTEUR_ENTREE: f32 = 40.0;

/// Hauteur d'un titre de section du panneau.
#[cfg(feature = "image")]
const HAUTEUR_SECTION: f32 = 24.0;

/// Le panneau d'un `add_image_menu` : les entrees en grille de `colonnes`,
/// icone a gauche et libelle a droite, surlignees au survol.
#[cfg(feature = "image")]
fn panneau_d_images<'a>(colonnes: usize, elements: Vec<ElementImage>) -> Element<'a, Msg> {
    use iced::widget::{Row, row};
    use iced::Alignment;
    // Les lignes de la grille (`Ok`) et les titres (`Err`) : une section
    // coupe la ligne en cours.
    let mut blocs: Vec<Result<Vec<EntreeImage>, String>> = vec![];
    for el in elements {
        match (el, blocs.last_mut()) {
            (ElementImage::Entree(e), Some(Ok(l))) if l.len() < colonnes => l.push(e),
            (ElementImage::Entree(e), _) => blocs.push(Ok(vec![e])),
            (ElementImage::Section(t), _) => blocs.push(Err(t)),
        }
    }
    let largeur = colonnes as f32 * (LARGEUR_ENTREE + 2.0) - 2.0;
    let mut lignes = column![].spacing(2);
    for (i, bloc) in blocs.into_iter().enumerate() {
        let entrees = match bloc {
            Ok(entrees) => entrees,
            Err(titre) => {
                // Un trait fin apres ce qui precede, puis le titre.
                if i > 0 {
                    lignes = lignes.push(container(Space::new().width(largeur).height(1)).style(|_| container::Style { background: Some(BORDER.into()), ..Default::default() }));
                }
                lignes = lignes.push(
                    container(text(titre).size(13).color(TEXT_SECONDARY))
                        .width(largeur)
                        .height(HAUTEUR_SECTION)
                        .padding([0, 10])
                        .align_y(Alignment::Center),
                );
                continue;
            }
        };
        let mut ligne = Row::new().spacing(2);
        for e in entrees {
            let contenu = row![icone(e.icone, 24, 1.0), text(e.libelle).size(13).color(TEXT)].spacing(10).align_y(Alignment::Center);
            let b = button(contenu)
                .padding([0, 10])
                .width(LARGEUR_ENTREE)
                .height(HAUTEUR_ENTREE)
                .on_press(e.message)
                .style(|_, statut| button::Style {
                    background: Some(if statut == button::Status::Hovered || statut == button::Status::Pressed { MENU_BG_HOVER } else { Color::TRANSPARENT }.into()),
                    text_color: TEXT,
                    border: Border { radius: 3.0.into(), ..Default::default() },
                    ..Default::default()
                });
            ligne = ligne.push(container(b).height(HAUTEUR_ENTREE).align_y(Alignment::Center));
        }
        lignes = lignes.push(ligne);
    }
    container(lignes)
        .padding(4)
        .style(|_| container::Style { background: Some(MENU_BG.into()), border: Border { color: BORDER, width: 1.0, radius: 4.0.into() }, ..Default::default() })
        .into()
}

fn eclairci(c: Color) -> Color {
    Color { r: (c.r * 1.25).min(1.0), g: (c.g * 1.25).min(1.0), b: (c.b * 1.25).min(1.0), a: c.a }
}

fn style(kind: Kind, choisi: bool, actif: bool, theme: &iced::Theme, statut: button::Status) -> button::Style {
    let survol = statut == button::Status::Hovered;
    let arrondi = |r: f32| Border { radius: r.into(), ..Default::default() };
    let gris = |normal: f32, dessus: f32| Color::from_rgb(if survol { dessus } else { normal }, if survol { dessus } else { normal }, if survol { dessus } else { normal });
    match kind {
        Kind::Normal => button::primary(theme, statut),
        Kind::Primary | Kind::Secondary => {
            let fond = match (kind == Kind::Primary, survol) {
                (true, true) => Color::from_rgb(0.3, 0.55, 0.85),
                (true, false) => SELECTION,
                (false, _) => gris(0.25, 0.32),
            };
            button::Style {
                background: Some(if actif { fond } else { Color::from_rgb(0.2, 0.2, 0.2) }.into()),
                text_color: if actif { Color::WHITE } else { TEXT_MUTED },
                border: arrondi(4.0),
                ..Default::default()
            }
        }
        Kind::Small => button::Style {
            background: Some(if survol { Color::from_rgb(0.28, 0.28, 0.31) } else { Color::from_rgb(0.2, 0.2, 0.22) }.into()),
            text_color: if actif { TEXT } else { TEXT_MUTED },
            border: arrondi(3.0),
            ..Default::default()
        },
        Kind::Accent(c) => button::Style {
            background: Some(if !actif { Color::from_rgb(0.2, 0.2, 0.2) } else if survol { eclairci(c) } else { c }.into()),
            text_color: if actif { Color::WHITE } else { TEXT_MUTED },
            border: arrondi(4.0),
            ..Default::default()
        },
        Kind::Tab => button::Style {
            background: Some(if choisi { SELECTION } else if survol && actif { Color::from_rgb(0.25, 0.25, 0.28) } else { Color::from_rgb(0.18, 0.18, 0.2) }.into()),
            text_color: if actif || choisi { Color::WHITE } else { TEXT_MUTED },
            border: arrondi(4.0),
            ..Default::default()
        },
        Kind::Flat => button::Style {
            background: Some(if choisi { SELECTION } else if survol && actif { Color::from_rgb(0.22, 0.22, 0.24) } else { Color::TRANSPARENT }.into()),
            text_color: if actif { TEXT } else { TEXT_MUTED },
            border: arrondi(3.0),
            ..Default::default()
        },
        Kind::Link => button::Style { text_color: if survol { Color::WHITE } else { LINK }, ..Default::default() },
        Kind::Swatch(c) => button::Style {
            background: Some(c.into()),
            border: Border { color: if choisi { Color::WHITE } else { Color::TRANSPARENT }, width: 2.0, radius: 3.0.into() },
            ..Default::default()
        },
    }
}

/// Un champ de saisie.
pub struct Input {
    pub(crate) placeholder: String,
    pub(crate) value: String,
    pub(crate) action: usize,
    pub(crate) width: Option<f32>,
    pub(crate) size: u16,
    /// `on_submit` : un `Box<dyn Fn(&mut D)>`, le type des donnees n'etant
    /// connu que du panneau, qui l'enregistre a l'affichage (`sur_entree`).
    pub(crate) soumettre: Option<Box<dyn std::any::Any>>,
    pub(crate) sur_entree: Option<usize>,
    /// `id` : le nom donne au champ, pour `focus_input`.
    pub(crate) nom: Option<String>,
    /// `enabled(false)` : grise, sans saisie.
    pub(crate) actif: bool,
}

impl Input {
    /// Appelee a l'appui sur Entree dans le champ.
    pub fn on_submit<D: 'static>(&mut self, action: impl Fn(&mut D) + 'static) -> &mut Self {
        let f: Box<dyn Fn(&mut D)> = Box::new(action);
        self.soumettre = Some(Box::new(f));
        self
    }

    /// Nomme le champ : `rust_ui::focus_input(name)` lui donne le focus.
    pub fn id(&mut self, name: impl Into<String>) -> &mut Self {
        self.nom = Some(name.into());
        self
    }

    /// Largeur fixe, en pixels.
    pub fn width(&mut self, pixels: f32) -> &mut Self {
        self.width = Some(pixels);
        self
    }

    /// Taille du texte, en pixels.
    pub fn size(&mut self, size: u16) -> &mut Self {
        self.size = size;
        self
    }

    /// Faux : le champ est grise et ne se modifie pas (Entree non plus).
    pub fn enabled(&mut self, enabled: bool) -> &mut Self {
        self.actif = enabled;
        self
    }

    pub(crate) fn view<'a>(self) -> Element<'a, Msg> {
        let i = self.action;
        let mut t = text_input(&self.placeholder, &self.value).size(u32::from(self.size)).padding(4).on_input_maybe(self.actif.then_some(move |t| Msg::Text(i, t)));
        if let Some(w) = self.width {
            t = t.width(w);
        }
        if let Some(k) = self.sur_entree.filter(|_| self.actif) {
            t = t.on_submit(Msg::Action(k));
        }
        if let Some(nom) = self.nom {
            t = t.id(iced::widget::Id::from(nom));
        }
        t.into()
    }
}

/// Une case a cocher.
pub struct CheckBox {
    pub(crate) label: String,
    pub(crate) checked: bool,
    pub(crate) action: usize,
    pub(crate) text_size: u16,
}

impl CheckBox {
    /// Taille du libelle, en pixels.
    pub fn text_size(&mut self, size: u16) -> &mut Self {
        self.text_size = size;
        self
    }

    pub(crate) fn view<'a>(self) -> Element<'a, Msg> {
        let i = self.action;
        checkbox(self.checked).label(self.label).size(14).text_size(u32::from(self.text_size)).on_toggle(move |v| Msg::Toggle(i, v)).into()
    }
}

#[cfg(all(test, feature = "testing"))]
mod essais {
    use super::*;
    use iced::advanced::widget::Tree;
    use iced::advanced::{Shell, clipboard, layout, Layout};
    use iced::{Event, Rectangle, Size, keyboard, mouse};

    /// Un bouton plat (celui d'`add_image_button`) inactif : pas de fond au
    /// survol, texte attenue (son image est a 35 %, voir `icone`).
    #[test]
    fn un_bouton_plat_inactif_est_grise() {
        let theme = iced::Theme::Dark;
        let inactif = style(Kind::Flat, false, false, &theme, button::Status::Hovered);
        assert_eq!(inactif.background, Some(Color::TRANSPARENT.into()));
        assert_eq!(inactif.text_color, TEXT_MUTED);
        let actif = style(Kind::Flat, false, true, &theme, button::Status::Hovered);
        assert_ne!(actif.background, Some(Color::TRANSPARENT.into()));
    }

    /// `Input::enabled(false)` : un clic puis une frappe ne changent rien.
    #[test]
    fn un_champ_inactif_ne_se_modifie_pas() {
        let renderer = crate::testing::capture::moteur();
        let vue = Rectangle::with_size(Size::new(200.0, 30.0));
        let frappe = Event::Keyboard(keyboard::Event::KeyPressed {
            key: keyboard::Key::Character("a".into()),
            modified_key: keyboard::Key::Character("a".into()),
            physical_key: keyboard::key::Physical::Code(keyboard::key::Code::KeyA),
            location: keyboard::Location::Standard,
            modifiers: keyboard::Modifiers::default(),
            text: Some("a".into()),
            repeat: false,
        });
        let clic = Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left));
        for actif in [true, false] {
            let champ = Input { placeholder: String::new(), value: "2".into(), action: 0, width: Some(200.0), size: 13, soumettre: None, sur_entree: None, nom: None, actif };
            let mut e = champ.view();
            let mut t = Tree::new(&e);
            let n = e.as_widget_mut().layout(&mut t, &renderer, &layout::Limits::new(Size::ZERO, vue.size()));
            let mut messages = vec![];
            for ev in [&clic, &frappe] {
                let mut shell = Shell::new(&mut messages);
                e.as_widget_mut().update(&mut t, ev, Layout::new(&n), mouse::Cursor::Available(iced::Point::new(50.0, 12.0)), &renderer, &mut clipboard::Null, &mut shell, &vue);
            }
            assert_eq!(messages.iter().any(|m| matches!(m, Msg::Text(..))), actif, "actif {actif}");
        }
    }
}
