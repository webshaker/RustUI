//! `Table` : un tableau en lecture (`Panel::add_table`). En-tete fixe en
//! haut, les lignes defilent dessous ; le tout defile de cote quand les
//! colonnes ne tiennent pas dans la largeur (leurs minimums). Lignes zebrees,
//! traits fins, la ligne choisie surlignee ; lignes de groupe sur toute la
//! largeur et lignes de total en gras, ni l'une ni l'autre cliquable.

use std::cell::Cell;
use std::rc::Rc;

use iced::alignment::{Horizontal, Vertical};
use iced::widget::scrollable::{Direction, Scrollbar};
use iced::widget::{Space, checkbox, column, container, row, scrollable};
use iced::{Border, Color, Element, Font, Length};

use crate::colors::*;
import { Msg } from "./Panel.rsc";
import { TableColumn, Largeur } from "./TableColumn.rsc";
import { TableCell, Contenu } from "./TableCell.rsc";
import { TableRow } from "./TableRow.rsc";
import { TexteCoupe } from "./TexteCoupe.rsc";
import { LigneTableau, ActionsDesLignes } from "./LigneTableau.rsc";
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

pub(crate) const ZEBRE: Color = Color::from_rgba(1.0, 1.0, 1.0, 0.03);
pub(crate) const FOND_GROUPE: Color = Color::from_rgba(1.0, 1.0, 1.0, 0.09);
pub(crate) const FOND_TOTAL: Color = Color::from_rgba(1.0, 1.0, 1.0, 0.05);
/// `plain_rows` : les lignes de donnees sur le fond du panneau (elles s'y
/// fondent) ; les groupes et, plus clairs encore, les totaux ressortent.
pub(crate) const FOND_UNI: Color = PANEL_BG;
pub(crate) const FOND_GROUPE_UNI: Color = Color::from_rgb(0.2, 0.2, 0.215);
pub(crate) const FOND_TOTAL_UNI: Color = Color::from_rgb(0.29, 0.29, 0.31);

/// Une ligne du tableau.
#[derive(Debug, Clone)]
pub(crate) enum Ligne {
    Donnee(TableRow),
    Groupe(String),
    Total(TableRow),
}

/// Les lignes d'un tableau, ajoutees de haut en bas.
#[derive(Debug, Clone, Default)]
pub class Table {
    pub(crate) lignes: Vec<Ligne>,
    /// `plain_rows` : lignes de donnees unies (sans zebrure), totaux contrastes.
    pub(crate) uni: bool,

    /// Une ligne de donnees : `fill` y met les cellules. Les lignes de
    /// donnees sont numerotees dans l'ordre (0, 1, ...), sans compter les
    /// groupes ni les totaux : c'est ce rang que recoit l'action du clic.
    pub fn row(&mut self, fill: impl FnOnce(&mut TableRow)) -> &mut TableRow {
        let mut r = TableRow::default();
        fill(&mut r);
        self.lignes.push(Ligne::Donnee(r));
        match self.lignes.last_mut() {
            Some(Ligne::Donnee(r)) => r,
            _ => unreachable!(),
        }
    }

    /// Les lignes de donnees toutes sur le fond du panneau (sans zebrure),
    /// les groupes sur un gris plus clair et les totaux plus clairs encore :
    /// un total ressort de ses lignes. La ligne choisie et le survol restent
    /// visibles. Sans cet appel, le tableau est zebre.
    pub fn plain_rows(&mut self) -> &mut Self {
        self.uni = true;
        self
    }

    /// Une ligne de groupe : un texte en gras sur toute la largeur.
    /// Les groupes sont numerotes dans l'ordre (0, 1, ...) parmi les groupes
    /// seuls : c'est ce rang que recoivent `on_group_click` et
    /// `on_group_right_click`.
    pub fn group(&mut self, title: impl Into<String>) {
        self.lignes.push(Ligne::Groupe(title.into()));
    }

    /// Une ligne de total : des cellules en gras, sur un fond a part.
    pub fn total(&mut self, fill: impl FnOnce(&mut TableRow)) {
        let mut r = TableRow::default();
        fill(&mut r);
        self.lignes.push(Ligne::Total(r));
    }

    /// Le nombre de lignes de donnees.
    pub fn row_count(&self) -> usize {
        self.lignes.iter().filter(|l| matches!(l, Ligne::Donnee(_))).count()
    }

    /// La largeur, en pixels, sous laquelle un tableau de ces colonnes defile
    /// de cote (`Panel::add_table`) : les colonnes fixes, assez de place pour
    /// que chaque colonne a parts ait son minimum, et la place de la barre de
    /// defilement verticale. A partir d'elle, tout tient.
    pub fn min_width(columns: &[TableColumn]) -> f32 {
        Self::largeur_min(columns)
    }

    /// La largeur minimale d'un panneau qui ne contient que ce tableau :
    /// `min_width` et la marge du panneau de chaque cote, `padding` s'il a
    /// `Panel::set_padding(padding)`, sinon (`None`) sa marge par defaut
    /// (10 px). Pour un panneau en colonne qui ne defile pas, le cas d'un
    /// tableau (il defile lui-meme).
    pub fn min_panel_width(columns: &[TableColumn], padding: Option<u16>) -> f32 {
        Self::largeur_min(columns) + 2.0 * f32::from(padding.unwrap_or(MARGE_PANNEAU))
    }

    /// La largeur sous laquelle les colonnes ne tiennent plus : les fixes, et
    /// assez de place pour que chaque colonne a parts ait son minimum.
    pub(crate) fn largeur_min(colonnes: &[TableColumn]) -> f32 {
        let mut fixe = BARRE;
        let mut parts = 0u32;
        for c in colonnes {
            match c.largeur {
                Largeur::Fixe(px) => fixe += px,
                Largeur::Part { part, .. } => parts += u32::from(part),
            }
        }
        let reste = colonnes
            .iter()
            .filter_map(|c| match c.largeur {
                Largeur::Part { part, min } => Some(min * parts as f32 / f32::from(part)),
                Largeur::Fixe(_) => None,
            })
            .fold(0.0, f32::max);
        fixe + reste
    }

    fn longueur(c: &TableColumn) -> Length {
        match c.largeur {
            Largeur::Fixe(px) => Length::Fixed(px),
            Largeur::Part { part, .. } => Length::FillPortion(part),
        }
    }

    pub(crate) fn police(gras: bool) -> Option<Font> {
        gras.then_some(Font { weight: iced::font::Weight::Bold, ..Font::DEFAULT })
    }

    fn cellule<'a>(c: Option<&TableCell>, col: &TableColumn, gras: bool) -> Element<'a, Msg> {
        let vide = TableCell::new(Contenu::Vide);
        let c = c.unwrap_or(&vide);
        Self::case(c, c.align.unwrap_or(col.align), gras, TEXT, Self::longueur(col))
    }

    /// Une case : le contenu de `c`, aligne, en gras si `gras` ou si la
    /// cellule l'est, dans sa couleur ou `encre`, de cette largeur, a la
    /// hauteur d'une ligne.
    pub(crate) fn case<'a>(c: &TableCell, align: Horizontal, gras: bool, encre: Color, largeur: Length) -> Element<'a, Msg> {
        let dedans: Element<'a, Msg> = match &c.contenu {
            Contenu::Texte(t) => TexteCoupe::new(t, 12, c.couleur.unwrap_or(encre), Self::police(gras || c.gras), None, Rc::default()).align(align).into(),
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
        container(dedans)
            .width(largeur)
            .height(HAUTEUR_LIGNE)
            .padding([0.0, MARGE])
            .align_x(align)
            .align_y(Vertical::Center)
            .into()
    }

    /// Une rangee de cellules, et la place de la barre.
    fn rangee<'a>(cellules: Vec<Element<'a, Msg>>) -> Element<'a, Msg> {
        row(cellules).push(Space::new().width(BARRE)).width(Length::Fill).into()
    }

    /// Le tableau ; `clics` : les actions des lignes de donnees et des totaux
    /// (`Msg::Event`, rang et touches), lues au moment du clic.
    pub(crate) fn view<'a>(self, colonnes: &[TableColumn], clics: &ActionsDesLignes) -> Element<'a, Msg> {
        let titres = colonnes.iter().map(|c| {
            let t: Element<'a, Msg> = TexteCoupe::new(&c.titre, 12, TEXT_SECONDARY, None, None, Rc::default()).align(c.align).into();
            container(t).width(Self::longueur(c)).height(HAUTEUR_LIGNE).padding([0.0, MARGE]).align_y(Vertical::Center).into()
        });
        let entete = LigneTableau::new(Self::rangee(titres.collect()), MENU_BG);

        let (mut rang, mut total, mut groupe) = (0, 0, 0);
        let uni = self.uni;
        let (fond_total, fond_groupe) = if uni { (FOND_TOTAL_UNI, FOND_GROUPE_UNI) } else { (FOND_TOTAL, FOND_GROUPE) };
        let lignes = self.lignes.into_iter().map(|l| -> Element<'a, Msg> {
            match l {
                Ligne::Donnee(r) => {
                    let fond = if r.choisie {
                        SELECTION
                    } else if uni {
                        FOND_UNI
                    } else if rang % 2 == 1 {
                        ZEBRE
                    } else {
                        Color::TRANSPARENT
                    };
                    let cellules = colonnes.iter().enumerate().map(|(i, col)| Self::cellule(r.cellules.get(i), col, false)).collect();
                    let e = LigneTableau::new(Self::rangee(cellules), fond).clics(rang, &clics.donnees).into();
                    rang += 1;
                    e
                }
                Ligne::Total(r) => {
                    let cellules = colonnes.iter().enumerate().map(|(i, col)| Self::cellule(r.cellules.get(i), col, true)).collect();
                    let e = LigneTableau::new(Self::rangee(cellules), fond_total).clics(total, &clics.totaux).into();
                    total += 1;
                    e
                }
                Ligne::Groupe(t) => {
                    let texte: Element<'a, Msg> = TexteCoupe::new(&t, 12, TEXT, Self::police(true), None, Rc::default()).into();
                    let ligne = container(texte).width(Length::Fill).height(HAUTEUR_LIGNE).padding([0.0, MARGE]).align_y(Vertical::Center);
                    let e = LigneTableau::new(Self::rangee(vec![ligne.into()]), fond_groupe).clics(groupe, &clics.groupes).into();
                    groupe += 1;
                    e
                }
            }
        });
        let lignes = scrollable(column(lignes.collect::<Vec<_>>()).width(Length::Fill))
            .direction(Direction::Vertical(Scrollbar::new()))
            .width(Length::Fill)
            .height(Length::Fill);
        let tableau = column![entete, lignes].width(Length::Fill).height(Length::Fill);
        let largeur = Rc::new(Cell::new(0.0));
        let de_cote = scrollable(LargeurPartagee::au_moins(tableau, largeur.clone(), Self::largeur_min(colonnes)))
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
    use iced::keyboard::Modifiers;
    use iced::Rectangle;
    import { Panel, Item, Action, Payload } from "./Panel.rsc";

    fn colonnes() -> Vec<TableColumn> {
        vec![TableColumn::new("Plateau").width(50.0).right(), TableColumn::new("Pièce").min_width(100.0), TableColumn::new("Matériau").portion(2), TableColumn::new("Supports").width(70.0).center()]
    }

    fn tableau() -> Table {
        let mut t = Table::default();
        t.group("ASA Jaune — 3 plateaux — ≈ 5,68 kg");
        for k in 0..30 {
            t.row(|r| {
                r.text(format!("{}", k / 10 + 1));
                r.text(format!("piece_{k}_avec_un_nom_bien_trop_long_pour_sa_colonne"));
                r.text("ASA").color(ORANGE);
                r.check(k % 2 == 0);
            })
            .selected(k == 3);
        }
        t.total(|r| {
            r.empty();
            r.text("Total").bold();
        });
        t
    }

    /// Les minimums : les fixes, la barre, et assez pour chaque part.
    #[test]
    fn largeur_minimale() {
        // 50 + 70 + 10, puis max(100 × 3 / 1, 60 × 3 / 2) = 300.
        assert_eq!(Table::largeur_min(&colonnes()), 430.0);
        assert_eq!(Table::largeur_min(&[TableColumn::new("a").width(40.0)]), 50.0);
        assert_eq!(tableau().row_count(), 30);
    }

    /// En-tete et lignes : memes colonnes, alignees ; 24 px par ligne ; a
    /// 300 px le tableau prend sa largeur minimale (il defile de cote), a
    /// 700 px toute la largeur, les parts partagees 1 pour 2.
    #[test]
    fn colonnes_alignees_et_defilement_de_cote() {
        let renderer = crate::testing::capture::moteur();
        for (largeur, attendue) in [(300u32, 430.0f32), (700, 700.0)] {
            let mut e = tableau().view(&colonnes(), &ActionsDesLignes::default());
            let (_, racine) = crate::testing::capture::disposer(&mut e, &renderer, largeur, 400);
            let racine = Layout::new(&racine);
            assert_eq!(racine.bounds().width, largeur as f32);
            let de_cote = racine.children().next().unwrap();
            assert_eq!(de_cote.bounds().width, largeur as f32, "la vue reste dans le panneau");
            let contenu = de_cote.children().next().unwrap();
            assert_eq!(contenu.bounds().width, attendue, "{largeur} px");
            let tableau = contenu.children().next().unwrap();
            let mut parties = tableau.children();
            let entete: Vec<Rectangle> = parties.next().unwrap().children().map(|l| l.bounds()).collect();
            let lignes = parties.next().unwrap().children().next().unwrap();
            let lignes: Vec<Layout<'_>> = lignes.children().collect();
            assert_eq!(lignes.len(), 32, "un groupe, 30 lignes, un total");
            let premiere: Vec<Rectangle> = lignes[1].children().map(|l| l.bounds()).collect();
            assert_eq!(entete.len(), 5, "4 colonnes et la place de la barre");
            for (h, l) in entete.iter().zip(&premiere) {
                assert_eq!((h.x, h.width), (l.x, l.width), "{largeur} px : colonnes alignees");
            }
            assert_eq!(premiere[0].width, 50.0);
            assert_eq!(premiere[3].width, 70.0);
            assert!((premiere[2].width - 2.0 * premiere[1].width).abs() < 1.5, "{premiere:?}");
            assert!(premiere[1].width >= 100.0 - 0.5);
            assert!(lignes.iter().all(|l| l.bounds().height == HAUTEUR_LIGNE));
            assert_eq!(lignes[0].bounds().width, attendue, "le groupe sur toute la largeur");
        }
    }

    /// Le clic : le rang des lignes de donnees (sans groupes ni totaux) et
    /// les touches tenues vont a l'action.
    #[test]
    fn clic_sur_une_ligne() {
        let actions = RefCell::new(vec![]);
        let mut p: Panel<'_, Vec<(usize, bool)>> = Panel::new(&actions, false);
        let mut lignes = 0;
        p.add_table(&colonnes(), |d: &mut Vec<(usize, bool)>, k, m| d.push((k, m.control())), |t| {
            *t = tableau();
            lignes = t.row_count();
        });
        assert_eq!(lignes, 30);
        assert!(matches!(p.items.first(), Some(Item::Element(_))));
        let mut d = vec![];
        if let Action::Event(f) = &actions.borrow()[0] {
            f(&mut d, &Payload(std::sync::Arc::new((4usize, Modifiers::CTRL))));
            f(&mut d, &Payload(std::sync::Arc::new((0usize, Modifiers::empty()))));
        }
        assert_eq!(d, [(4, true), (0, false)]);
    }

    /// Le clic droit : `on_right_click` enregistre sa propre action, appelee
    /// avec le rang et les touches.
    #[test]
    fn on_right_click_appelle_son_action() {
        let actions = RefCell::new(vec![]);
        let mut p: Panel<'_, Vec<(&str, usize, bool)>> = Panel::new(&actions, false);
        let clics = p.add_table(&colonnes(), |d: &mut Vec<(&str, usize, bool)>, k, m| d.push(("gauche", k, m.control())), |t| *t = tableau());
        assert_eq!(clics.lignes.donnees[1].get(), None, "pas de clic droit tant qu'il n'est pas demande");
        assert_eq!(clics.lignes.donnees[0].get(), Some(0), "le clic gauche, toujours");
        clics.on_right_click(|d, k, m| d.push(("droit", k, m.control())));
        let droit = clics.lignes.donnees[1].get().expect("l'action du clic droit");
        assert_ne!(droit, 0);
        let mut d = vec![];
        if let Action::Event(f) = &actions.borrow()[droit] {
            f(&mut d, &Payload(std::sync::Arc::new((7usize, Modifiers::CTRL))));
        }
        assert_eq!(d, [("droit", 7, true)]);
    }

    /// De vrais clics sur les lignes : le gauche publie l'action du tableau ;
    /// le droit, celle de `on_right_click` une fois posee, sinon il n'est pas
    /// pris (il reste au menu contextuel de la fenetre) ; rien sur un groupe,
    /// ni pour le bouton du milieu.
    #[test]
    fn clic_droit_sur_une_ligne() {
        use iced::advanced::widget::Tree;
        use iced::advanced::{Shell, clipboard};
        use iced::{Event, Point, Size, mouse};
        let renderer = crate::testing::capture::moteur();
        let vue = Rectangle::with_size(Size::new(500.0, 400.0));
        let clics = ActionsDesLignes::default();
        clics.donnees[0].set(Some(7));
        let droit = clics.donnees[1].clone();
        let mut e = tableau().view(&colonnes(), &clics);
        let mut t = Tree::new(&e);
        let n = e.as_widget_mut().layout(&mut t, &renderer, &iced::advanced::layout::Limits::new(Size::ZERO, vue.size()));
        // En-tete (0 a 24), groupe (24 a 48), puis les lignes 0 (48 a 72), 1, 2...
        let mut cliquer = |bouton: mouse::Button, y: f32| -> (Vec<(usize, usize)>, bool) {
            let mut messages = vec![];
            let mut shell = Shell::new(&mut messages);
            let souris = mouse::Cursor::Available(Point::new(150.0, y));
            e.as_widget_mut().update(&mut t, &Event::Mouse(mouse::Event::ButtonPressed(bouton)), Layout::new(&n), souris, &renderer, &mut clipboard::Null, &mut shell, &vue);
            let pris = shell.is_event_captured();
            let lus = messages
                .into_iter()
                .map(|m| match m {
                    Msg::Event(a, p) => (a, p.0.downcast_ref::<(usize, Modifiers)>().expect("rang et touches").0),
                    m => panic!("{m:?}"),
                })
                .collect();
            (lus, pris)
        };
        assert_eq!(cliquer(mouse::Button::Left, 84.0), (vec![(7, 1)], true));
        assert_eq!(cliquer(mouse::Button::Right, 84.0), (vec![], false), "clic droit non demande : il passe");
        droit.set(Some(9));
        assert_eq!(cliquer(mouse::Button::Right, 108.0), (vec![(9, 2)], true));
        assert_eq!(cliquer(mouse::Button::Right, 36.0), (vec![], false), "sur le groupe : rien");
        assert_eq!(cliquer(mouse::Button::Middle, 108.0), (vec![], false));
    }

    /// Les totaux : inertes tant qu'aucune action n'est posee (aucun clic
    /// pris) ; avec `on_total_click` / `on_total_right_click`, leur rang parmi
    /// les totaux seuls va a leur action. Les lignes de donnees gardent les
    /// leurs.
    #[test]
    fn clics_sur_les_totaux() {
        use iced::advanced::widget::Tree;
        use iced::advanced::{Shell, clipboard};
        use iced::{Event, Point, Size, mouse};
        let actions = RefCell::new(vec![]);
        let mut p: Panel<'_, Vec<(&str, usize, bool)>> = Panel::new(&actions, false);
        let plateaux = |t: &mut Table| {
            t.group("ASA");
            t.row(|r| { r.text("a"); });
            t.row(|r| { r.text("b"); });
            t.total(|r| { r.text("plateau 1"); });
            t.group("PLA");
            t.row(|r| { r.text("c"); });
            t.total(|r| { r.text("plateau 2"); });
        };
        let clics = p.add_table(&colonnes(), |d: &mut Vec<(&str, usize, bool)>, k, m| d.push(("ligne", k, m.control())), plateaux);
        assert_eq!(clics.lignes.totaux.clone().map(|c| c.get()), [None, None], "inertes par defaut");
        clics.on_total_click(|d, k, m| d.push(("total", k, m.control()))).on_total_right_click(|d, k, m| d.push(("total droit", k, m.control())));
        let [gauche, droit] = clics.lignes.totaux.clone().map(|c| c.get().expect("posee"));
        let mut d = vec![];
        for (a, k) in [(gauche, 1usize), (droit, 0)] {
            if let Action::Event(f) = &actions.borrow()[a] {
                f(&mut d, &Payload(std::sync::Arc::new((k, Modifiers::empty()))));
            }
        }
        assert_eq!(d, [("total", 1, false), ("total droit", 0, false)]);
        // Les groupes : leur propre rang.
        assert_eq!(clics.lignes.groupes.clone().map(|c| c.get()), [None, None], "groupes inertes par defaut");
        clics.on_group_click(|d, k, m| d.push(("groupe", k, m.control()))).on_group_right_click(|d, k, m| d.push(("groupe droit", k, m.control())));
        let [gauche, droit] = clics.lignes.groupes.clone().map(|c| c.get().expect("posee"));
        let mut d = vec![];
        for (a, k) in [(gauche, 0usize), (droit, 1)] {
            if let Action::Event(f) = &actions.borrow()[a] {
                f(&mut d, &Payload(std::sync::Arc::new((k, Modifiers::SHIFT))));
            }
        }
        assert_eq!(d, [("groupe", 0, false), ("groupe droit", 1, false)]);

        // De vrais clics : en-tete 0-24, groupe 24-48, a 48-72, b 72-96,
        // total 1 96-120, groupe 120-144, c 144-168, total 2 168-192.
        let renderer = crate::testing::capture::moteur();
        let vue = Rectangle::with_size(Size::new(500.0, 400.0));
        let lignes = ActionsDesLignes::default();
        lignes.donnees[0].set(Some(3));
        let mut t = Table::default();
        plateaux(&mut t);
        let mut e = t.view(&colonnes(), &lignes);
        let mut arbre = Tree::new(&e);
        let n = e.as_widget_mut().layout(&mut arbre, &renderer, &iced::advanced::layout::Limits::new(Size::ZERO, vue.size()));
        let mut cliquer = |bouton: mouse::Button, y: f32| -> (Vec<(usize, usize)>, bool) {
            let mut messages = vec![];
            let mut shell = Shell::new(&mut messages);
            let souris = mouse::Cursor::Available(Point::new(150.0, y));
            e.as_widget_mut().update(&mut arbre, &Event::Mouse(mouse::Event::ButtonPressed(bouton)), Layout::new(&n), souris, &renderer, &mut clipboard::Null, &mut shell, &vue);
            let pris = shell.is_event_captured();
            let lus = messages
                .into_iter()
                .map(|m| match m {
                    Msg::Event(a, p) => (a, p.0.downcast_ref::<(usize, Modifiers)>().expect("rang et touches").0),
                    m => panic!("{m:?}"),
                })
                .collect();
            (lus, pris)
        };
        assert_eq!(cliquer(mouse::Button::Left, 108.0), (vec![], false), "total inerte");
        assert_eq!(cliquer(mouse::Button::Left, 156.0), (vec![(3, 2)], true), "la ligne c : rang 2 sans groupes ni totaux");
        lignes.totaux[0].set(Some(5));
        assert_eq!(cliquer(mouse::Button::Left, 180.0), (vec![(5, 1)], true), "le second total");
        assert_eq!(cliquer(mouse::Button::Right, 108.0), (vec![], false), "pas de clic droit sur les totaux");
        lignes.totaux[1].set(Some(6));
        assert_eq!(cliquer(mouse::Button::Right, 108.0), (vec![(6, 0)], true));
        assert_eq!(cliquer(mouse::Button::Left, 132.0), (vec![], false), "groupe : rien");
        lignes.groupes[1].set(Some(8));
        assert_eq!(cliquer(mouse::Button::Right, 132.0), (vec![(8, 1)], true), "le second groupe, clic droit");
        assert_eq!(cliquer(mouse::Button::Left, 36.0), (vec![], false), "pas de clic gauche sur les groupes");
        lignes.groupes[0].set(Some(4));
        assert_eq!(cliquer(mouse::Button::Left, 36.0), (vec![(4, 0)], true), "le premier groupe");
        assert_eq!(cliquer(mouse::Button::Left, 156.0), (vec![(3, 2)], true), "les donnees gardent leur rang");
    }

    /// La largeur minimale, publique : a `min_panel_width`, un panneau qui ne
    /// contient que le tableau le montre sans defilement de cote ; un pixel de
    /// moins, il defile. Avec la marge par defaut et avec `set_padding`.
    #[test]
    fn largeur_minimale_d_un_panneau() {
        assert_eq!(Table::min_width(&colonnes()), 430.0);
        assert_eq!(Table::min_panel_width(&colonnes(), None), 450.0);
        assert_eq!(Table::min_panel_width(&colonnes(), Some(4)), 438.0);
        let renderer = crate::testing::capture::moteur();
        for padding in [None, Some(4u16), Some(0)] {
            let l = Table::min_panel_width(&colonnes(), padding);
            for (largeur, defile) in [(l, false), (l - 1.0, true)] {
                let actions = RefCell::new(vec![]);
                let mut p: Panel<'_, ()> = Panel::new(&actions, false);
                if let Some(m) = padding {
                    p.set_padding(m);
                }
                p.add_table(&colonnes(), |_, _, _| {}, |t| *t = tableau());
                let mut e = p.into_element(PANEL_BG);
                let (_, racine) = crate::testing::capture::disposer(&mut e, &renderer, largeur as u32, 400);
                // Panneau -> colonne -> tableau -> defilement de cote -> son contenu.
                let tableau = Layout::new(&racine).children().next().unwrap().children().next().unwrap();
                let de_cote = tableau.children().next().unwrap();
                let contenu = de_cote.children().next().unwrap();
                let (vu, tout) = (de_cote.bounds().width, contenu.bounds().width);
                assert_eq!(tout > vu + 0.5, defile, "{padding:?} a {largeur} px : {tout} dans {vu}");
            }
        }
    }

    /// `plain_rows` : les lignes de donnees unies sur le fond du panneau, le total
    /// sur un gris net, la ligne choisie visible ; sans lui, la zebrure.
    #[test]
    fn lignes_unies_et_totaux_contrastes() {
        let plateaux = |uni: bool| {
            let mut t = Table::default();
            if uni {
                t.plain_rows();
            }
            t.group("ASA");
            for k in 0..4 {
                t.row(|r| {
                    r.text(format!("piece {k}"));
                })
                .selected(k == 2);
            }
            t.total(|r| {
                r.text("plateau 1");
            });
            t
        };
        // En-tete 0-24, groupe 24-48, lignes 48-72, 72-96, 96-120 (choisie), 120-144, total 144-168.
        let fond = |uni: bool, y: u32| {
            let mut e: Element<'_, Msg> = container(plateaux(uni).view(&colonnes(), &ActionsDesLignes::default())).style(|_| container::Style { background: Some(PANEL_BG.into()), ..Default::default() }).into();
            let image = crate::testing::capture::rendre(&mut e, 500, 300);
            let p = image.pixel(480, y).unwrap();
            [p.red(), p.green(), p.blue()]
        };
        let octet = |c: Color| [c.r, c.g, c.b].map(|v| (v * 255.0).round() as u8);
        let proche = |a: [u8; 3], b: [u8; 3]| a.iter().zip(b).all(|(x, y)| (*x as i32 - y as i32).abs() <= 2);
        // Unies : les deux premieres lignes au fond du panneau.
        assert!(proche(fond(true, 60), octet(FOND_UNI)) && proche(fond(true, 84), octet(FOND_UNI)), "{:?} {:?}", fond(true, 60), fond(true, 84));
        assert!(proche(fond(true, 156), octet(FOND_TOTAL_UNI)), "le total : {:?}", fond(true, 156));
        assert!(fond(true, 156)[0] >= fond(true, 60)[0] + 40, "le total ressort");
        assert!(proche(fond(true, 108), octet(SELECTION)), "la ligne choisie : {:?}", fond(true, 108));
        // Zebre (par defaut) : deux lignes voisines different.
        assert_ne!(fond(false, 60), fond(false, 84), "zebrure");
    }

    /// RUSTUI_CAPTURE=dossier : le tableau en PNG, pour le regarder.
    #[test]
    fn capture_du_tableau() {
        if let Some(dossier) = std::env::var_os("RUSTUI_CAPTURE") {
            let mut e: Element<'_, Msg> = container(tableau().view(&colonnes(), &ActionsDesLignes::default())).style(|_| container::Style { background: Some(PANEL_BG.into()), ..Default::default() }).into();
            crate::testing::capture_png(&mut e, 500, 300, &std::path::PathBuf::from(&dossier).join("tableau.png"));
            let mut uni = tableau();
            uni.plain_rows();
            let mut e: Element<'_, Msg> = container(uni.view(&colonnes(), &ActionsDesLignes::default())).style(|_| container::Style { background: Some(PANEL_BG.into()), ..Default::default() }).into();
            crate::testing::capture_png(&mut e, 500, 300, &std::path::PathBuf::from(&dossier).join("tableau_uni.png"));
        }
    }
}
