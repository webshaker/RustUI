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
use iced::widget::{column, container, scrollable};
use iced::{Color, Element, Length};

use crate::colors::*;
import { Msg } from "./Panel.rsc";
import { TableColumn, Largeur } from "./TableColumn.rsc";
import { TableCell, Contenu } from "./TableCell.rsc";
import { Table, MARGE, HAUTEUR_LIGNE, ZEBRE, FOND_GROUPE, FOND_TOTAL, FOND_UNI, FOND_GROUPE_UNI, FOND_TOTAL_UNI } from "./Table.rsc";
import { GridRow } from "./GridRow.rsc";
import { LigneGrille } from "./LigneGrille.rsc";
import { TexteCoupe } from "./TexteCoupe.rsc";
import { LargeurPartagee } from "./LargeurPartagee.rsc";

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
    /// de cote (la meme que `Table::min_width`).
    pub fn min_width(columns: &[TableColumn]) -> f32 {
        Table::min_width(columns)
    }

    /// La largeur minimale d'un panneau qui ne contient que cette grille (la
    /// meme que `Table::min_panel_width`).
    pub fn min_panel_width(columns: &[TableColumn], padding: Option<u16>) -> f32 {
        Table::min_panel_width(columns, padding)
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

    /// La grille ; `action` : celle du clic (`Msg::Event`, `ClicGrille`).
    pub(crate) fn view<'a>(self, colonnes: &[TableColumn], action: usize) -> Element<'a, Msg>
    where
        K: PartialEq,
    {
        let largeurs: Arc<[Largeur]> = colonnes.iter().map(|c| c.largeur).collect();
        let n = colonnes.len();
        let titres = colonnes
            .iter()
            .map(|c| {
                let t: Element<'a, Msg> = TexteCoupe::new(&c.titre, 12, TEXT_SECONDARY, None, None, Rc::default()).align(c.align).into();
                container(t).width(Length::Fill).height(HAUTEUR_LIGNE).padding([0.0, MARGE]).align_x(c.align).align_y(Vertical::Center).into()
            })
            .collect();
        let entete = LigneGrille::new(titres, (0..n).map(|k| (k, 1)).collect(), largeurs.clone(), MENU_BG, None);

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
                let gras = l.gras || l.style != RowStyle::Normal;
                let encre = l.encre.unwrap_or(TEXT);
                let vide = TableCell::new(Contenu::Vide);
                let mut cellules = vec![];
                let mut places = vec![];
                for (c, debut, couvre) in Self::placer(&l.cellules, n) {
                    let c = c.unwrap_or(&vide);
                    // Une cellule fusionnee : a gauche, sauf alignement a elle.
                    let align = c.align.unwrap_or(if couvre > 1 { Horizontal::Left } else { colonnes[debut].align });
                    cellules.push(Table::case(c, align, gras, encre, Length::Fill));
                    places.push((debut, couvre));
                }
                LigneGrille::new(cellules, places, largeurs.clone(), fond, l.cle.is_some().then_some((action, rang))).into()
            })
            .collect();
        let lignes = scrollable(column(lignes).width(Length::Fill)).direction(Direction::Vertical(Scrollbar::new())).width(Length::Fill).height(Length::Fill);
        let grille = column![Element::from(entete), lignes].width(Length::Fill).height(Length::Fill);
        let largeur = Rc::new(Cell::new(0.0));
        let de_cote = scrollable(LargeurPartagee::au_moins(grille, largeur.clone(), Table::min_width(colonnes)))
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
        }
    }
}
