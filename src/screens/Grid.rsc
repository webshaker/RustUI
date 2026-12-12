//! `Grid` : une grille en lecture (`Panel::add_grid`), facon tableur. Une
//! seule sorte de ligne : un titre de groupe ou un total n'est qu'une ligne
//! avec un style (`RowStyle`) et des cellules fusionnees (`TableCell::span`).
//! Chaque ligne porte une cle choisie par l'application (`GridRow::key`) ; un
//! clic rend la cle, la colonne, le bouton, le double clic et les touches
//! (`GridClick`). En-tete fixe, les lignes defilent dessous, le tout defile
//! de cote quand les colonnes ne tiennent pas (`Grid::min_width`).

use std::cell::Cell;
use std::rc::Rc;
use std::sync::Arc;

use iced::alignment::{Horizontal, Vertical};
use iced::keyboard::Modifiers;
use iced::widget::scrollable::{Direction, Scrollbar};
use iced::widget::{Space, checkbox, column, container, scrollable};
use iced::{Border, Color, Element, Font, Length};

use crate::colors::*;
import { Msg } from "./Panel.rsc";
import { TableColumn, Largeur } from "./TableColumn.rsc";
import { TableCell, Contenu } from "./TableCell.rsc";
import { GridRow } from "./GridRow.rsc";
import { LigneGrille } from "./LigneGrille.rsc";
import { TexteCoupe } from "./TexteCoupe.rsc";
import { LargeurPartagee } from "./LargeurPartagee.rsc";

/// Hauteur d'une ligne, en pixels.
pub(crate) const HAUTEUR_LIGNE: f32 = 24.0;
/// Marge de chaque cote d'une cellule.
pub(crate) const MARGE: f32 = 6.0;
/// La place laissee a droite de chaque ligne pour la barre de defilement
/// verticale, qui passe par-dessus : l'en-tete l'a aussi, les colonnes restent
/// alignees.
pub(crate) const BARRE: f32 = 10.0;
/// La marge par defaut d'un panneau en colonne (`Panel::into_element`), de chaque cote.
pub(crate) const MARGE_PANNEAU: u16 = 10;
/// La taille du texte par defaut.
const TAILLE: u16 = 12;

const ZEBRE: Color = Color::from_rgba(1.0, 1.0, 1.0, 0.03);
const FOND_GROUPE: Color = Color::from_rgba(1.0, 1.0, 1.0, 0.09);
const FOND_TOTAL: Color = Color::from_rgba(1.0, 1.0, 1.0, 0.05);
/// `plain_rows` : les lignes sur le fond du panneau (elles s'y fondent) ; les
/// titres et, plus clairs encore, les totaux ressortent.
const FOND_UNI: Color = PANEL_BG;
const FOND_GROUPE_UNI: Color = Color::from_rgb(0.2, 0.2, 0.215);
const FOND_TOTAL_UNI: Color = Color::from_rgb(0.29, 0.29, 0.31);

/// Le style du texte d'une cellule, une fois la cellule et sa ligne lues.
#[derive(Debug, Clone, Copy, PartialEq)]
pub(crate) struct StyleCase {
    pub(crate) encre: Color,
    pub(crate) fond: Option<Color>,
    pub(crate) gras: bool,
    pub(crate) italique: bool,
    pub(crate) souligne: bool,
    pub(crate) barre: bool,
    pub(crate) taille: u16,
}

impl StyleCase {
    /// Le style de la cellule `c` de la ligne `l` : ce que la cellule regle
    /// l'emporte ; le reste vient de la ligne (un titre ou un total est en
    /// gras), puis des valeurs par defaut.
    pub(crate) fn de<K>(c: &TableCell, l: &GridRow<K>) -> StyleCase {
        StyleCase {
            encre: c.couleur.or(l.encre).unwrap_or(TEXT),
            fond: c.fond,
            gras: c.gras.unwrap_or(l.gras || l.style != RowStyle::Normal),
            italique: c.italique.unwrap_or(l.italique),
            souligne: c.souligne.unwrap_or(l.souligne),
            barre: c.barre.unwrap_or(l.barre),
            taille: c.taille.or(l.taille).unwrap_or(TAILLE),
        }
    }
}

/// Le bouton d'un clic dans une grille.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GridButton {
    Left,
    Right,
}

/// Le style d'une ligne de grille.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum RowStyle {
    /// Une ligne de donnees : zebree, ou sur le fond du panneau (`plain_rows`).
    #[default]
    Normal,
    /// Un titre (de groupe) : en gras, sur un fond plus clair.
    Title,
    /// Un total : en gras, sur un fond plus clair encore.
    Total,
}

/// Un clic sur une ligne de grille qui a une cle.
#[derive(Debug, Clone, PartialEq)]
pub struct GridClick<K> {
    /// La cle de la ligne (`GridRow::key`).
    pub key: K,
    /// La colonne sous le curseur (la premiere d'une cellule fusionnee).
    pub column: usize,
    pub button: GridButton,
    /// Le second clic d'un double clic (le premier est arrive seul, juste avant).
    pub double: bool,
    /// Les touches tenues (`modifiers.control()` : Ctrl+clic).
    pub modifiers: Modifiers,
}

/// Les lignes d'une grille, de haut en bas, et ses reglages.
#[derive(Debug, Clone)]
pub class Grid<K> {
    pub(crate) lignes: Vec<GridRow<K>>,
    pub(crate) uni: bool,
    pub(crate) choisies: Vec<K>,

    pub(crate) fn new() -> Self {
        Grid { lignes: vec![], uni: false, choisies: vec![] }
    }

    /// Une ligne : `fill` y met les cellules (et sa cle, son style...).
    pub fn row(&mut self, fill: impl FnOnce(&mut GridRow<K>)) -> &mut GridRow<K> {
        let mut r = GridRow::new();
        fill(&mut r);
        self.lignes.push(r);
        self.lignes.last_mut().unwrap()
    }

    /// Les lignes `Normal` toutes sur le fond du panneau, sans zebrure ; les
    /// titres et les totaux ressortent. Sans cet appel, elles sont zebrees.
    pub fn plain_rows(&mut self) -> &mut Self {
        self.uni = true;
        self
    }

    /// La ligne de cette cle est choisie (surlignee) ; a appeler pour
    /// chacune si plusieurs le sont.
    pub fn select(&mut self, key: K) -> &mut Self {
        self.choisies.push(key);
        self
    }

    /// Le nombre de lignes.
    pub fn row_count(&self) -> usize {
        self.lignes.len()
    }

    /// La largeur, en pixels, sous laquelle une grille de ces colonnes defile
    /// de cote : les colonnes fixes, assez de place pour que chaque colonne a
    /// parts ait son minimum, et la place de la barre de defilement verticale.
    pub fn min_width(columns: &[TableColumn]) -> f32 {
        let mut fixe = BARRE;
        let mut parts = 0u32;
        for c in columns {
            match c.largeur {
                Largeur::Fixe(px) => fixe += px,
                Largeur::Part { part, .. } => parts += u32::from(part),
            }
        }
        let reste = columns
            .iter()
            .filter_map(|c| match c.largeur {
                Largeur::Part { part, min } => Some(min * parts as f32 / f32::from(part)),
                Largeur::Fixe(_) => None,
            })
            .fold(0.0, f32::max);
        fixe + reste
    }

    /// La largeur minimale d'un panneau qui ne contient que cette grille :
    /// `min_width` et la marge du panneau de chaque cote, `padding` s'il a
    /// `Panel::set_padding(padding)`, sinon (`None`) sa marge par defaut
    /// (10 px). Pour un panneau en colonne qui ne defile pas (la grille
    /// defile elle-meme).
    pub fn min_panel_width(columns: &[TableColumn], padding: Option<u16>) -> f32 {
        Self::min_width(columns) + 2.0 * f32::from(padding.unwrap_or(MARGE_PANNEAU))
    }

    /// Une case : le contenu de `c`, aligne, dans le style `s`, sur toute sa
    /// place, a la hauteur d'une ligne.
    pub(crate) fn case<'a>(c: &TableCell, align: Horizontal, s: StyleCase) -> Element<'a, Msg> {
        let dedans: Element<'a, Msg> = match &c.contenu {
            Contenu::Texte(t) => {
                let police = (s.gras || s.italique).then_some(Font {
                    weight: if s.gras { iced::font::Weight::Bold } else { iced::font::Weight::Normal },
                    style: if s.italique { iced::font::Style::Italic } else { iced::font::Style::Normal },
                    ..Font::DEFAULT
                });
                TexteCoupe::new(t, s.taille, s.encre, police, None, Rc::default()).align(align).decor(s.souligne, s.barre).into()
            }
            Contenu::Pastille(couleur) => {
                let couleur = *couleur;
                container(Space::new().width(12).height(12))
                    .style(move |_| container::Style {
                        background: Some(couleur.into()),
                        border: Border { color: Color::from_rgba(1.0, 1.0, 1.0, 0.3), width: 1.0, radius: 6.0.into() },
                        ..Default::default()
                    })
                    .into()
            }
            Contenu::Case(oui) => {
                let oui = *oui;
                checkbox(oui).size(13).style(move |theme, _| checkbox::primary(theme, checkbox::Status::Active { is_checked: oui })).into()
            }
            Contenu::Vide => Space::new().into(),
        };
        let fond = s.fond;
        container(dedans)
            .width(Length::Fill)
            .height(HAUTEUR_LIGNE)
            .padding([0.0, MARGE])
            .align_x(align)
            .align_y(Vertical::Center)
            .style(move |_| container::Style { background: fond.map(Into::into), ..Default::default() })
            .into()
    }

    /// Les cles des lignes, dans l'ordre : ce que l'action du clic relit.
    pub(crate) fn cles(&self) -> Vec<Option<K>>
    where
        K: Clone,
    {
        self.lignes.iter().map(|l| l.cle.clone()).collect()
    }

    /// Les cellules d'une ligne et leurs places : de gauche a droite, chacune
    /// sur ses colonnes (fusionnees), les colonnes qui restent vides ; les
    /// cellules au-dela de la derniere colonne sont ignorees.
    pub(crate) fn placer(cellules: &[TableCell], n: usize) -> Vec<(Option<&TableCell>, usize, usize)> {
        let mut places = vec![];
        let mut col = 0;
        for c in cellules {
            if col >= n {
                break;
            }
            let couvre = if c.colonnes == 0 { n - col } else { c.colonnes.min(n - col) };
            places.push((Some(c), col, couvre));
            col += couvre;
        }
        while col < n {
            places.push((None, col, 1));
            col += 1;
        }
        places
    }

    /// Les places des titres (premiere colonne, nombre de colonnes) : un titre
    /// fusionne (`TableColumn::title_span`) couvre les suivantes.
    pub(crate) fn placer_titres(colonnes: &[TableColumn]) -> Vec<(usize, usize)> {
        let mut places = vec![];
        let mut col = 0;
        while col < colonnes.len() {
            let couvre = colonnes[col].titre_couvre.clamp(1, colonnes.len() - col);
            places.push((col, couvre));
            col += couvre;
        }
        places
    }

    /// La grille ; `action` : celle du clic (`Msg::Event`, `ClicGrille`).
    pub(crate) fn view<'a>(self, colonnes: &[TableColumn], action: usize) -> Element<'a, Msg>
    where
        K: PartialEq,
    {
        let largeurs: Arc<[Largeur]> = colonnes.iter().map(|c| c.largeur).collect();
        let n = colonnes.len();
        let places = Self::placer_titres(colonnes);
        let titres = places
            .iter()
            .map(|&(k, _)| {
                let c = &colonnes[k];
                let align = c.titre_align.unwrap_or(c.align);
                let t: Element<'a, Msg> = TexteCoupe::new(&c.titre, 12, TEXT_SECONDARY, None, None, Rc::default()).align(align).into();
                container(t).width(Length::Fill).height(HAUTEUR_LIGNE).padding([0.0, MARGE]).align_x(align).align_y(Vertical::Center).into()
            })
            .collect();
        let entete = LigneGrille::new(titres, places, largeurs.clone(), MENU_BG, None);

        let uni = self.uni;
        let choisies = self.choisies;
        let mut normales = 0;
        let lignes: Vec<Element<'a, Msg>> = self
            .lignes
            .into_iter()
            .enumerate()
            .map(|(rang, l)| {
                let choisie = l.choisie || l.cle.as_ref().is_some_and(|k| choisies.contains(k));
                let fond_du_style = match (l.style, uni) {
                    (RowStyle::Normal, true) => FOND_UNI,
                    (RowStyle::Normal, false) => {
                        normales += 1;
                        if normales % 2 == 0 { ZEBRE } else { Color::TRANSPARENT }
                    }
                    (RowStyle::Title, true) => FOND_GROUPE_UNI,
                    (RowStyle::Title, false) => FOND_GROUPE,
                    (RowStyle::Total, true) => FOND_TOTAL_UNI,
                    (RowStyle::Total, false) => FOND_TOTAL,
                };
                let fond = if choisie { SELECTION } else { l.fond.unwrap_or(fond_du_style) };
                let vide = TableCell::new(Contenu::Vide);
                let mut cellules = vec![];
                let mut places = vec![];
                for (c, debut, couvre) in Self::placer(&l.cellules, n) {
                    let c = c.unwrap_or(&vide);
                    // Une cellule fusionnee : a gauche, sauf alignement a elle.
                    let align = c.align.unwrap_or(if couvre > 1 { Horizontal::Left } else { colonnes[debut].align });
                    cellules.push(Self::case(c, align, StyleCase::de(c, &l)));
                    places.push((debut, couvre));
                }
                LigneGrille::new(cellules, places, largeurs.clone(), fond, l.cle.is_some().then_some((action, rang))).into()
            })
            .collect();
        let lignes = scrollable(column(lignes).width(Length::Fill)).direction(Direction::Vertical(Scrollbar::new())).width(Length::Fill).height(Length::Fill);
        let grille = column![Element::from(entete), lignes].width(Length::Fill).height(Length::Fill);
        let largeur = Rc::new(Cell::new(0.0));
        let de_cote = scrollable(LargeurPartagee::au_moins(grille, largeur.clone(), Self::min_width(colonnes)))
            .direction(Direction::Horizontal(Scrollbar::new().spacing(2)))
            .width(Length::Fill)
            .height(Length::Fill);
        LargeurPartagee::mesure(de_cote, largeur).into()
    }
}

#[cfg(all(test, feature = "testing"))]
mod tests {
    use super::*;
    use std::cell::RefCell;
    use iced::advanced::layout::Layout;
    use iced::advanced::widget::Tree;
    use iced::advanced::{Shell, clipboard};
    use iced::{Event, Point, Rectangle, Size, mouse};
    import { Panel, Item, Action, Payload } from "./Panel.rsc";
    import { ClicGrille, largeurs_colonnes } from "./LigneGrille.rsc";

    #[derive(Debug, Clone, PartialEq)]
    enum Cle {
        Matiere(u32),
        Piece(u32),
        Plateau(u32),
    }

    fn colonnes() -> Vec<TableColumn> {
        vec![TableColumn::new("Plateau").width(50.0).right(), TableColumn::new("Pièce").min_width(100.0), TableColumn::new("Matériau").portion(2), TableColumn::new("Supports").width(70.0).center()]
    }

    /// Un titre sur toute la largeur, deux pieces, un total fusionne, une ligne sans cle.
    fn atelier(g: &mut Grid<Cle>) {
        g.row(|r| {
            r.style(RowStyle::Title).key(Cle::Matiere(1));
            r.text("ASA Jaune — 1 plateau — ≈ 1,68 kg").span_rest();
        });
        for k in 0..2 {
            g.row(|r| {
                r.key(Cle::Piece(10 + k));
                r.text("1");
                r.text(format!("piece_{k}"));
                r.text("ASA").color(ORANGE);
                r.check(k == 0);
            });
        }
        g.row(|r| {
            r.style(RowStyle::Total).key(Cle::Plateau(0));
            r.text("1");
            r.text("plateau 1, buse 0,6 mm, ≈ 1,68 kg, un texte qui tient sur trois colonnes").span(3);
        });
        g.row(|r| {
            r.text("note sans cle").span_rest();
        });
    }

    /// Les places : une cellule par colonne, les fusionnees sur leurs
    /// colonnes, les manquantes vides, les cellules en trop ignorees.
    #[test]
    fn places_des_cellules() {
        let mut r: GridRow<u32> = GridRow::new();
        r.text("a");
        r.text("b").span(2);
        let p: Vec<(usize, usize)> = Grid::<u32>::placer(&r.cellules, 4).into_iter().map(|(_, d, n)| (d, n)).collect();
        assert_eq!(p, [(0, 1), (1, 2), (3, 1)], "la derniere colonne, vide");
        let mut r: GridRow<u32> = GridRow::new();
        r.text("a").span_rest();
        r.text("en trop");
        assert_eq!(Grid::<u32>::placer(&r.cellules, 4).into_iter().map(|(_, d, n)| (d, n)).collect::<Vec<_>>(), [(0, 4)]);
        let mut r: GridRow<u32> = GridRow::new();
        r.text("a").span(9);
        assert_eq!(Grid::<u32>::placer(&r.cellules, 3).into_iter().map(|(_, d, n)| (d, n)).collect::<Vec<_>>(), [(0, 3)], "au plus jusqu'a la derniere");
        // Les largeurs : les fixes, le reste (moins la barre) selon les parts.
        let l = largeurs_colonnes(&colonnes().iter().map(|c| c.largeur).collect::<Vec<_>>(), 700.0);
        assert_eq!(l[0], 50.0);
        assert_eq!(l[3], 70.0);
        assert!((l[1] - 190.0).abs() < 1e-3 && (l[2] - 380.0).abs() < 1e-3, "{l:?}");
    }

    /// La mise en page : chaque ligne sous l'en-tete, colonnes alignees ; une
    /// cellule fusionnee couvre exactement ses colonnes.
    #[test]
    fn colonnes_alignees_et_cellules_fusionnees() {
        let renderer = crate::testing::capture::moteur();
        let mut g = Grid::new();
        atelier(&mut g);
        let mut e = g.view(&colonnes(), 0);
        let (_, racine) = crate::testing::capture::disposer(&mut e, &renderer, 700, 400);
        let de_cote = Layout::new(&racine).children().next().unwrap();
        let grille = de_cote.children().next().unwrap().children().next().unwrap();
        let mut parties = grille.children();
        let entete: Vec<Rectangle> = parties.next().unwrap().children().map(|l| l.bounds()).collect();
        let lignes: Vec<Layout<'_>> = parties.next().unwrap().children().next().unwrap().children().collect();
        assert_eq!(lignes.len(), 5);
        assert_eq!(entete.len(), 4);
        let piece: Vec<Rectangle> = lignes[1].children().map(|l| l.bounds()).collect();
        for (h, c) in entete.iter().zip(&piece) {
            assert_eq!((h.x, h.width), (c.x, c.width), "colonnes alignees");
        }
        let titre: Vec<Rectangle> = lignes[0].children().map(|l| l.bounds()).collect();
        assert_eq!(titre.len(), 1);
        assert!((titre[0].width - (700.0 - 10.0)).abs() < 0.5, "toute la largeur, moins la barre : {titre:?}");
        let total: Vec<Rectangle> = lignes[3].children().map(|l| l.bounds()).collect();
        assert_eq!(total.len(), 2, "1, puis le texte sur trois colonnes");
        assert!((total[1].x - entete[1].x).abs() < 0.5 && (total[1].width - (entete[1].width + entete[2].width + entete[3].width)).abs() < 0.5, "{total:?}");
        assert!(lignes.iter().all(|l| l.bounds().height == HAUTEUR_LIGNE));
    }

    /// Un titre sur deux colonnes : un seul titre, aligne a part, sur la
    /// largeur des deux ; les cellules, la largeur minimale et les colonnes
    /// des clics ne changent pas.
    #[test]
    fn un_titre_sur_deux_colonnes() {
        let deux = |c: TableColumn| vec![c, TableColumn::new("ignore").width(32.0).right(), TableColumn::new("Pièce")];
        let (simples, fusion) = (deux(TableColumn::new("Plateau").width(24.0).center()), deux(TableColumn::new("Plateau").width(24.0).center().title_span(2).title_left()));
        assert_eq!(Grid::<u32>::placer_titres(&simples), [(0, 1), (1, 1), (2, 1)]);
        assert_eq!(Grid::<u32>::placer_titres(&fusion), [(0, 2), (2, 1)]);
        assert_eq!(Grid::<u32>::placer_titres(&[TableColumn::new("a").title_span(0), TableColumn::new("b").title_span(9)]), [(0, 1), (1, 1)], "bornes");
        assert_eq!(Grid::<u32>::min_width(&simples), Grid::<u32>::min_width(&fusion));
        let renderer = crate::testing::capture::moteur();
        let vue = Rectangle::with_size(Size::new(300.0, 100.0));
        let remplir = |g: &mut Grid<Cle>| {
            g.row(|r| {
                r.key(Cle::Piece(1));
                r.check(true);
                r.text("1");
                r.text("support");
            });
        };
        let mut g = Grid::new();
        remplir(&mut g);
        let mut e = g.view(&fusion, 7);
        let (mut arbre, racine) = crate::testing::capture::disposer(&mut e, &renderer, 300, 100);
        let grille = Layout::new(&racine).children().next().unwrap().children().next().unwrap().children().next().unwrap();
        let entete: Vec<(f32, f32)> = grille.children().next().unwrap().children().map(|l| (l.bounds().x, l.bounds().width)).collect();
        assert_eq!(entete, [(0.0, 56.0), (56.0, 234.0)]);
        let mut colonne = |x: f32, y: f32| {
            let mut messages = vec![];
            let mut shell = Shell::new(&mut messages);
            e.as_widget_mut().update(&mut arbre, &Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left)), Layout::new(&racine), mouse::Cursor::Available(Point::new(x, y)), &renderer, &mut clipboard::Null, &mut shell, &vue);
            messages.into_iter().map(|m| if let Msg::Event(7, p) = m { p.0.downcast_ref::<ClicGrille>().unwrap().1 } else { panic!("{m:?}") }).collect::<Vec<_>>()
        };
        assert_eq!((colonne(12.0, 36.0), colonne(40.0, 36.0), colonne(100.0, 36.0)), (vec![0], vec![1], vec![2]), "la case, le numero, la piece");
        assert!(colonne(40.0, 12.0).is_empty(), "l'en-tete ne se clique pas");
        if let Some(dossier) = std::env::var_os("RUSTUI_CAPTURE") {
            for (nom, c) in [("titre_simple.png", &simples), ("titre_fusionne.png", &fusion)] {
                let mut g = Grid::new();
                remplir(&mut g);
                crate::testing::capture_png(&mut g.view(c, 0), 300, 60, &std::path::PathBuf::from(&dossier).join(nom));
            }
        }
    }

    /// De vrais clics : la ligne et la colonne sous le curseur (la premiere
    /// d'une cellule fusionnee), le bouton, le double clic ; rien sur une
    /// ligne sans cle, ni sur l'en-tete, ni pour le bouton du milieu.
    #[test]
    fn clics_ligne_colonne_bouton_double() {
        let renderer = crate::testing::capture::moteur();
        let vue = Rectangle::with_size(Size::new(700.0, 400.0));
        let mut g = Grid::new();
        atelier(&mut g);
        let mut e = g.view(&colonnes(), 7);
        let mut arbre = Tree::new(&e);
        let n = e.as_widget_mut().layout(&mut arbre, &renderer, &iced::advanced::layout::Limits::new(Size::ZERO, vue.size()));
        // En-tete 0-24, titre 24-48, pieces 48-72 et 72-96, total 96-120, note 120-144.
        // Colonnes a 700 px : 0-50, 50-240, 240-620, 620-690.
        let mut cliquer = |bouton: mouse::Button, x: f32, y: f32| -> (Vec<ClicGrille>, bool) {
            let mut messages = vec![];
            let mut shell = Shell::new(&mut messages);
            let souris = mouse::Cursor::Available(Point::new(x, y));
            e.as_widget_mut().update(&mut arbre, &Event::Mouse(mouse::Event::ButtonPressed(bouton)), Layout::new(&n), souris, &renderer, &mut clipboard::Null, &mut shell, &vue);
            let pris = shell.is_event_captured();
            let lus = messages
                .into_iter()
                .map(|m| match m {
                    Msg::Event(7, p) => *p.0.downcast_ref::<ClicGrille>().expect("un clic de grille"),
                    m => panic!("{m:?}"),
                })
                .collect();
            (lus, pris)
        };
        let m = Modifiers::empty();
        assert_eq!(cliquer(mouse::Button::Left, 300.0, 84.0), (vec![(2, 2, GridButton::Left, false, m)], true), "seconde piece, colonne Materiau");
        assert_eq!(cliquer(mouse::Button::Left, 300.0, 84.0), (vec![(2, 2, GridButton::Left, true, m)], true), "le double clic");
        assert_eq!(cliquer(mouse::Button::Left, 300.0, 84.0), (vec![(2, 2, GridButton::Left, false, m)], true), "puis on recommence a un");
        assert_eq!(cliquer(mouse::Button::Right, 400.0, 108.0), (vec![(3, 1, GridButton::Right, false, m)], true), "le total : la premiere colonne de sa cellule fusionnee");
        assert_eq!(cliquer(mouse::Button::Right, 20.0, 108.0), (vec![(3, 0, GridButton::Right, false, m)], true));
        assert_eq!(cliquer(mouse::Button::Left, 695.0, 36.0), (vec![(0, 0, GridButton::Left, false, m)], true), "le titre, meme sur la barre");
        assert_eq!(cliquer(mouse::Button::Left, 300.0, 132.0), (vec![], false), "sans cle : rien, le clic passe");
        assert_eq!(cliquer(mouse::Button::Left, 300.0, 12.0), (vec![], false), "l'en-tete");
        assert_eq!(cliquer(mouse::Button::Middle, 300.0, 60.0), (vec![], false));
    }

    /// Par le panneau : l'action relit la cle de la ligne et donne un `GridClick`.
    #[test]
    fn le_clic_rend_la_cle() {
        let actions = RefCell::new(vec![]);
        let mut p: Panel<'_, Vec<GridClick<Cle>>> = Panel::new(&actions, false);
        p.add_grid(&colonnes(), |d: &mut Vec<GridClick<Cle>>, c| d.push(c), atelier);
        assert!(matches!(p.items.first(), Some(Item::Element(_))));
        let mut d = vec![];
        if let Action::Event(f) = &actions.borrow()[0] {
            f(&mut d, &Payload(Arc::new((3usize, 1usize, GridButton::Right, false, Modifiers::CTRL))));
            f(&mut d, &Payload(Arc::new((1usize, 2usize, GridButton::Left, true, Modifiers::empty()))));
            f(&mut d, &Payload(Arc::new((4usize, 0usize, GridButton::Left, false, Modifiers::empty()))));
        }
        assert_eq!(d.len(), 2, "la ligne sans cle ne rend rien");
        assert_eq!(d[0], GridClick { key: Cle::Plateau(0), column: 1, button: GridButton::Right, double: false, modifiers: Modifiers::CTRL });
        assert_eq!((d[1].key.clone(), d[1].column, d[1].double), (Cle::Piece(10), 2, true));
    }

    /// Les fonds : par defaut zebres, titre et total plus clairs ; avec
    /// `plain_rows`, les lignes sur le fond du panneau ; la ligne choisie par
    /// sa cle ; un fond a soi.
    #[test]
    fn fonds_des_lignes() {
        let fond = |g: Grid<Cle>, y: u32| {
            let mut e: Element<'_, Msg> = container(g.view(&colonnes(), 0)).style(|_| container::Style { background: Some(PANEL_BG.into()), ..Default::default() }).into();
            let image = crate::testing::capture::rendre(&mut e, 700, 300);
            let p = image.pixel(690, y).unwrap();
            [p.red(), p.green(), p.blue()]
        };
        let octet = |c: Color| [c.r, c.g, c.b].map(|v| (v * 255.0).round() as u8);
        let proche = |a: [u8; 3], b: [u8; 3]| a.iter().zip(b).all(|(x, y)| (*x as i32 - y as i32).abs() <= 2);
        let grille = |uni: bool, choisie: Option<Cle>| {
            let mut g = Grid::new();
            atelier(&mut g);
            if uni {
                g.plain_rows();
            }
            if let Some(k) = choisie {
                g.select(k);
            }
            g
        };
        // Unies : pieces au fond du panneau, titre et total plus clairs, le total le plus.
        let (titre, piece, total) = (fond(grille(true, None), 36), fond(grille(true, None), 60), fond(grille(true, None), 108));
        assert!(proche(piece, octet(PANEL_BG)), "{piece:?}");
        assert!(proche(titre, octet(FOND_GROUPE_UNI)) && proche(total, octet(FOND_TOTAL_UNI)), "{titre:?} {total:?}");
        assert!(total[0] > titre[0] + 15 && titre[0] > piece[0] + 15);
        // Zebrees par defaut : deux pieces voisines different.
        assert_ne!(fond(grille(false, None), 60), fond(grille(false, None), 84));
        // La ligne choisie par sa cle.
        assert!(proche(fond(grille(true, Some(Cle::Piece(11))), 84), octet(SELECTION)));
        // Un fond a soi.
        let mut g = Grid::new();
        g.row(|r| {
            r.key(Cle::Piece(1)).background(Color::from_rgb(0.5, 0.0, 0.0));
            r.text("rouge");
        });
        assert!(proche(fond(g, 36), [128, 0, 0]));
    }

    /// La largeur minimale vaut pour la grille : a `min_panel_width`, pas de
    /// defilement de cote ; un pixel de moins, si.
    #[test]
    fn largeur_minimale_de_la_grille() {
        let renderer = crate::testing::capture::moteur();
        let l = Grid::<Cle>::min_panel_width(&colonnes(), Some(8));
        for (largeur, defile) in [(l, false), (l - 1.0, true)] {
            let actions = RefCell::new(vec![]);
            let mut p: Panel<'_, ()> = Panel::new(&actions, false);
            p.set_padding(8);
            p.add_grid(&colonnes(), |_, _: GridClick<Cle>| {}, atelier);
            let mut e = p.into_element(PANEL_BG);
            let (_, racine) = crate::testing::capture::disposer(&mut e, &renderer, largeur as u32, 400);
            let grille = Layout::new(&racine).children().next().unwrap().children().next().unwrap();
            let de_cote = grille.children().next().unwrap();
            let contenu = de_cote.children().next().unwrap();
            assert_eq!(contenu.bounds().width > de_cote.bounds().width + 0.5, defile, "{largeur} px");
        }
    }

    /// Le style : la cellule l'emporte sur sa ligne, la ligne sur les valeurs
    /// par defaut ; un titre ou un total est en gras, sauf `regular`.
    #[test]
    fn la_cellule_l_emporte_sur_sa_ligne() {
        let mut l: GridRow<u32> = GridRow::new();
        l.color(ORANGE).italic().underline().size(14);
        l.text("de la ligne");
        l.text("a soi").color(SELECTION).bold().background(Color::BLACK).size(9);
        let (a, b) = (StyleCase::de(&l.cellules[0], &l), StyleCase::de(&l.cellules[1], &l));
        assert_eq!((a.encre, a.italique, a.souligne, a.barre, a.gras, a.taille, a.fond), (ORANGE, true, true, false, false, 14, None));
        assert_eq!((b.encre, b.gras, b.italique, b.taille, b.fond), (SELECTION, true, true, 9, Some(Color::BLACK)));
        let mut t: GridRow<u32> = GridRow::new();
        t.style(RowStyle::Total).strikethrough();
        t.text("total");
        t.text("ordinaire").regular();
        let (a, b) = (StyleCase::de(&t.cellules[0], &t), StyleCase::de(&t.cellules[1], &t));
        assert!(a.gras && a.barre && a.taille == 12 && a.encre == TEXT);
        assert!(!b.gras && !b.barre && !b.italique && !b.souligne, "regular : rien de la ligne");
        // Les tailles sont tenues dans la ligne.
        let mut r: GridRow<u32> = GridRow::new();
        r.size(40);
        r.text("x").size(2);
        assert_eq!((r.taille, r.cellules[0].taille), (Some(16), Some(8)));
    }

    /// A l'image : le fond d'une cellule (meme sur la ligne choisie), le trait
    /// du souligne et du barre, l'italique qui change le dessin.
    #[test]
    fn styles_a_l_image() {
        let rendre = |fill: &dyn Fn(&mut GridRow<Cle>)| {
            let mut g = Grid::new();
            g.plain_rows();
            g.row(|r| {
                r.key(Cle::Piece(1));
                fill(r);
            });
            g.select(Cle::Piece(1));
            let mut e: Element<'_, Msg> = container(g.view(&colonnes(), 0)).style(|_| container::Style { background: Some(PANEL_BG.into()), ..Default::default() }).into();
            crate::testing::capture::rendre(&mut e, 700, 60)
        };
        let px = |i: &tiny_skia::Pixmap, x: u32, y: u32| {
            let p = i.pixel(x, y).unwrap();
            [p.red(), p.green(), p.blue()]
        };
        // Ligne de donnees : 24 a 48 ; colonne Piece : 50 a 240.
        let fond = rendre(&|r| {
            r.text("1");
            r.text("rouge").background(Color::from_rgb(0.6, 0.0, 0.0));
        });
        assert_eq!(px(&fond, 230, 30), [153, 0, 0], "le fond de la cellule, sur la ligne choisie");
        assert_ne!(px(&fond, 30, 30), [153, 0, 0], "pas sur sa voisine");
        // Un texte blanc, long, souligne puis barre : une rangee de pixels clairs sous et a travers le texte.
        let rangee_claire = |i: &tiny_skia::Pixmap| (24..48).filter(|&y| (60..200).all(|x| px(i, x, y)[1] > 200)).collect::<Vec<u32>>();
        let texte = "MMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMMM";
        let simple = rendre(&|r| {
            r.empty();
            r.text(texte).color(Color::WHITE);
        });
        let souligne = rendre(&|r| {
            r.empty();
            r.text(texte).color(Color::WHITE).underline();
        });
        let barre = rendre(&|r| {
            r.empty();
            r.text(texte).color(Color::WHITE).strikethrough();
        });
        assert!(rangee_claire(&simple).is_empty(), "{:?}", rangee_claire(&simple));
        let (s, b) = (rangee_claire(&souligne), rangee_claire(&barre));
        assert_eq!((s.len(), b.len()), (1, 1), "un trait d'un pixel : {s:?} {b:?}");
        assert!(s[0] > b[0], "le souligne sous le barre : {s:?} {b:?}");
        // L'italique et la taille changent le dessin.
        let droit = rendre(&|r| {
            r.empty();
            r.text("Abc def").color(Color::WHITE);
        });
        for (nom, autre) in [("italique", rendre(&|r| {
            r.empty();
            r.text("Abc def").color(Color::WHITE).italic();
        })), ("taille", rendre(&|r| {
            r.empty();
            r.text("Abc def").color(Color::WHITE).size(16);
        }))] {
            assert_ne!(droit.data(), autre.data(), "{nom}");
        }
    }

    /// RUSTUI_CAPTURE=dossier : la grille en PNG, zebree et unie.
    #[test]
    fn capture_de_la_grille() {
        if let Some(dossier) = std::env::var_os("RUSTUI_CAPTURE") {
            for uni in [false, true] {
                let mut g = Grid::new();
                atelier(&mut g);
                g.select(Cle::Piece(11));
                if uni {
                    g.plain_rows();
                }
                let mut e: Element<'_, Msg> = container(g.view(&colonnes(), 0)).style(|_| container::Style { background: Some(PANEL_BG.into()), ..Default::default() }).into();
                crate::testing::capture_png(&mut e, 520, 170, &std::path::PathBuf::from(&dossier).join(if uni { "grille_unie.png" } else { "grille.png" }));
            }
            // Les styles : italique, souligne, barre, taille, fonds de cellule.
            let mut g: Grid<Cle> = Grid::new();
            g.plain_rows();
            g.row(|r| { r.style(RowStyle::Title); r.text("Titre en gras").span(2); r.text("italique").italic(); r.text("16 px").size(16); });
            g.row(|r| { r.key(Cle::Piece(1)).italic(); r.text("1"); r.text("ligne en italique"); r.text("souligne").underline(); r.text("x").background(Color::from_rgb(0.5, 0.1, 0.1)); });
            g.row(|r| { r.key(Cle::Piece(2)).strikethrough().color(TEXT_MUTED); r.text("2"); r.text("piece retiree, barree"); r.text("droit").regular(); r.empty(); });
            g.row(|r| { r.style(RowStyle::Total); r.text("3"); r.text("total, une cellule ordinaire :"); r.text("ordinaire").regular().color(ORANGE); r.check(true); });
            let mut e: Element<'_, Msg> = container(g.view(&colonnes(), 0)).style(|_| container::Style { background: Some(PANEL_BG.into()), ..Default::default() }).into();
            crate::testing::capture_png(&mut e, 520, 130, &std::path::PathBuf::from(&dossier).join("grille_styles.png"));
        }
    }
}
