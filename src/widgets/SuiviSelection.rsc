//! Le defilement suit la ligne choisie d'un arbre.
//!
//! Un arbre (`tree`) enveloppe sa colonne de lignes dans `SuiviSelection`,
//! avec la cle et l'indice de la ligne choisie (`Node::selected`). Quand cette
//! cle change, la zone qui defile autour de l'arbre l'amene au milieu si elle
//! est cachee ; deja visible, rien ne bouge. Une seule fois par changement :
//! on defile ensuite librement.
//!
//! Un widget ne peut pas faire defiler son parent : c'est une operation
//! (`Reveler`) que la fenetre lance apres chaque mise a jour, donc apres la
//! nouvelle mise en page (un ancetre ouvert dans la meme mise a jour est deja
//! la). Elle parcourt les zones qui defilent ; l'arbre dont la cle a change
//! lui donne le rectangle de sa ligne ; la zone la plus proche qui le contient
//! defile ensuite (une seconde operation, enchainee).

use std::any::Any;
use std::cell::Cell;
use iced::advanced::layout::{self, Layout};
use iced::advanced::widget::operation::{Outcome, Scrollable};
use iced::advanced::widget::{Id, Operation, Tree, tree};
use iced::advanced::{Clipboard, Shell, Widget, overlay, renderer};
use iced::widget::scrollable::AbsoluteOffset;
use iced::{Element, Event, Length, Rectangle, Size, Vector, mouse};

thread_local! {
    /// Un arbre a ete construit depuis la derniere lecture : la fenetre lance
    /// alors `Reveler` apres une mise a jour.
    static ARBRE_VU: Cell<bool> = const { Cell::new(false) };
}

/// Vrai si un arbre a ete construit depuis le dernier appel (et remet a faux).
pub(crate) fn arbre_vu() -> bool {
    ARBRE_VU.with(|v| v.replace(false))
}

/// Ce que l'arbre passe a l'operation (`Operation::custom`) : elle dit si
/// elle l'a pris en charge.
struct Demande {
    faite: bool,
}

/// Le rectangle de la ligne d'un arbre, dans une zone qui defile.
#[derive(Clone, Copy)]
struct Zone {
    indice: usize,
    bounds: Rectangle,
    contenu: Rectangle,
    translation: Vector,
}

/// L'operation qui trouve les lignes a montrer, puis (`Defiler`) fait defiler.
#[derive(Default)]
pub(crate) struct Reveler {
    /// Les zones qui defilent autour de l'endroit parcouru.
    pile: Vec<Zone>,
    /// La zone annoncee par `scrollable`, avant que `traverse` n'y entre.
    annoncee: Option<Zone>,
    /// Combien de zones vues (leur rang dans le parcours).
    vues: usize,
    /// (rang de la zone, decalage vertical) a appliquer.
    defilements: Vec<(usize, f32)>,
}

impl<T: 'static> Operation<T> for Reveler {
    fn traverse(&mut self, operate: &mut dyn FnMut(&mut dyn Operation<T>)) {
        let zone = self.annoncee.take();
        if let Some(z) = zone {
            self.pile.push(z);
        }
        operate(self);
        if zone.is_some() {
            self.pile.pop();
        }
    }

    fn scrollable(&mut self, _id: Option<&Id>, bounds: Rectangle, contenu: Rectangle, translation: Vector, _state: &mut dyn Scrollable) {
        self.annoncee = Some(Zone { indice: self.vues, bounds, contenu, translation });
        self.vues += 1;
    }

    fn custom(&mut self, _id: Option<&Id>, ligne: Rectangle, state: &mut dyn Any) {
        let Some(demande) = state.downcast_mut::<Demande>() else { return };
        demande.faite = true;
        if let Some(z) = self.pile.last()
            && let Some(y) = decalage(z, ligne)
        {
            self.defilements.retain(|(i, _)| *i != z.indice);
            self.defilements.push((z.indice, y));
        }
    }

    fn finish(&self) -> Outcome<T> {
        if self.defilements.is_empty() {
            Outcome::None
        } else {
            Outcome::Chain(Box::new(Defiler { defilements: self.defilements.clone(), vues: 0 }))
        }
    }
}

/// Le decalage qui met `ligne` au milieu de la zone, ou `None` si elle s'y
/// voit deja en entier.
fn decalage(z: &Zone, ligne: Rectangle) -> Option<f32> {
    let y = ligne.y - z.contenu.y;
    let (haut, hauteur) = (z.translation.y, z.bounds.height);
    if y >= haut && y + ligne.height <= haut + hauteur {
        return None;
    }
    let max = (z.contenu.height - hauteur).max(0.0);
    Some((y + ligne.height / 2.0 - hauteur / 2.0).clamp(0.0, max))
}

/// La seconde operation : les zones retenues, dans le meme ordre de parcours.
struct Defiler {
    defilements: Vec<(usize, f32)>,
    vues: usize,
}

impl<T> Operation<T> for Defiler {
    fn traverse(&mut self, operate: &mut dyn FnMut(&mut dyn Operation<T>)) {
        operate(self);
    }

    fn scrollable(&mut self, _id: Option<&Id>, _bounds: Rectangle, _contenu: Rectangle, _translation: Vector, state: &mut dyn Scrollable) {
        if let Some((_, y)) = self.defilements.iter().find(|(i, _)| *i == self.vues) {
            state.scroll_to(AbsoluteOffset { x: None, y: Some(*y) });
        }
        self.vues += 1;
    }
}

/// La colonne des lignes d'un arbre, et la ligne choisie a montrer.
pub(crate) class SuiviSelection<'a, Message, Theme, Renderer> {
    contenu: Element<'a, Message, Theme, Renderer>,
    /// (cle, indice dans la colonne) de la ligne choisie.
    choisie: Option<(String, usize)>,

    pub(crate) fn new(contenu: impl Into<Element<'a, Message, Theme, Renderer>>, choisie: Option<(String, usize)>) -> Self {
        ARBRE_VU.with(|v| v.set(true));
        SuiviSelection { contenu: contenu.into(), choisie }
    }

    impl Widget<Message, Theme, Renderer>
    where
        Renderer: iced::advanced::Renderer,
    {
        /// La cle deja montree (ou `None`).
        fn tag(&self) -> tree::Tag {
            tree::Tag::of::<Option<String>>()
        }

        fn state(&self) -> tree::State {
            tree::State::new(None::<String>)
        }

        fn size(&self) -> Size<Length> {
            self.contenu.as_widget().size()
        }

        fn size_hint(&self) -> Size<Length> {
            self.contenu.as_widget().size_hint()
        }

        fn children(&self) -> Vec<Tree> {
            vec![Tree::new(&self.contenu)]
        }

        fn diff(&self, tree: &mut Tree) {
            tree.diff_children(std::slice::from_ref(&self.contenu));
        }

        fn layout(&mut self, tree: &mut Tree, renderer: &Renderer, limits: &layout::Limits) -> layout::Node {
            self.contenu.as_widget_mut().layout(&mut tree.children[0], renderer, limits)
        }

        fn operate(&mut self, tree: &mut Tree, layout: Layout<'_>, renderer: &Renderer, operation: &mut dyn Operation) {
            let montree = tree.state.downcast_mut::<Option<String>>();
            match &self.choisie {
                None => *montree = None,
                Some((cle, indice)) if montree.as_ref() != Some(cle) => {
                    if let Some(ligne) = layout.children().nth(*indice) {
                        let mut demande = Demande { faite: false };
                        operation.custom(None, ligne.bounds(), &mut demande);
                        if demande.faite {
                            *montree = Some(cle.clone());
                        }
                    }
                }
                Some(_) => {}
            }
            self.contenu.as_widget_mut().operate(&mut tree.children[0], layout, renderer, operation);
        }

        fn update(
            &mut self,
            tree: &mut Tree,
            event: &Event,
            layout: Layout<'_>,
            cursor: mouse::Cursor,
            renderer: &Renderer,
            clipboard: &mut dyn Clipboard,
            shell: &mut Shell<'_, Message>,
            viewport: &Rectangle,
        ) {
            self.contenu.as_widget_mut().update(&mut tree.children[0], event, layout, cursor, renderer, clipboard, shell, viewport)
        }

        fn draw(&self, tree: &Tree, renderer: &mut Renderer, theme: &Theme, style: &renderer::Style, layout: Layout<'_>, cursor: mouse::Cursor, viewport: &Rectangle) {
            self.contenu.as_widget().draw(&tree.children[0], renderer, theme, style, layout, cursor, viewport);
        }

        fn mouse_interaction(&self, tree: &Tree, layout: Layout<'_>, cursor: mouse::Cursor, viewport: &Rectangle, renderer: &Renderer) -> mouse::Interaction {
            self.contenu.as_widget().mouse_interaction(&tree.children[0], layout, cursor, viewport, renderer)
        }

        fn overlay<'b>(&'b mut self, tree: &'b mut Tree, layout: Layout<'b>, renderer: &Renderer, viewport: &Rectangle, translation: Vector) -> Option<overlay::Element<'b, Message, Theme, Renderer>> {
            self.contenu.as_widget_mut().overlay(&mut tree.children[0], layout, renderer, viewport, translation)
        }
    }
}

impl<'a, Message: 'a, Theme: 'a, Renderer: iced::advanced::Renderer + 'a> From<SuiviSelection<'a, Message, Theme, Renderer>> for Element<'a, Message, Theme, Renderer> {
    fn from(s: SuiviSelection<'a, Message, Theme, Renderer>) -> Self {
        Element::new(s)
    }
}

#[cfg(all(test, feature = "testing"))]
mod essais {
    use super::*;
    use crate::tree::{Expanded, Node, tree};
    use iced::widget::scrollable;

    /// Lit le decalage vertical de la premiere zone qui defile.
    #[derive(Default)]
    struct Sonde(Option<f32>);
    impl Operation for Sonde {
        fn traverse(&mut self, operate: &mut dyn FnMut(&mut dyn Operation)) {
            operate(self);
        }
        fn scrollable(&mut self, _id: Option<&Id>, _b: Rectangle, _c: Rectangle, t: Vector, _s: &mut dyn Scrollable) {
            self.0.get_or_insert(t.y);
        }
    }

    /// 100 lignes (la 50 a 10 enfants), la ligne `choisie`, dans une zone
    /// de 200 px qui defile ; `Reveler` (et ce qu'il enchaine) passe dessus,
    /// puis la sonde rend le decalage.
    struct Banc {
        arbre: Option<widget_tree::Tree>,
    }
    use iced::advanced::widget as widget_tree;

    impl Banc {
        fn passer(&mut self, choisie: &str, ouverts: &Expanded, op: Option<Box<dyn Operation>>) -> f32 {
            let noeuds: Vec<Node<()>> = (0..100)
                .map(|i| {
                    let n = Node::new(format!("n{i}"), format!("ligne {i}")).selected(format!("n{i}") == choisie);
                    if i == 50 { n.children((0..10).map(|j| Node::new(format!("n50/{j}"), "enfant").selected(format!("n50/{j}") == choisie)).collect()) } else { n }
                })
                .collect();
            let mut e: Element<'_, ()> = scrollable(tree(noeuds, ouverts, |_| ())).height(200).into();
            let renderer = crate::testing::capture::moteur();
            let t = self.arbre.get_or_insert_with(|| widget_tree::Tree::new(&e));
            t.diff(&e);
            let n = e.as_widget_mut().layout(t, &renderer, &layout::Limits::new(Size::ZERO, Size::new(300.0, 200.0)));
            let mut op: Box<dyn Operation> = op.unwrap_or_else(|| Box::new(Reveler::default()));
            loop {
                e.as_widget_mut().operate(t, Layout::new(&n), &renderer, op.as_mut());
                match op.finish() {
                    Outcome::Chain(suite) => op = suite,
                    _ => break,
                }
            }
            let mut sonde = Sonde::default();
            e.as_widget_mut().operate(t, Layout::new(&n), &renderer, &mut sonde);
            sonde.0.unwrap()
        }
    }

    /// La ligne choisie cachee vient au milieu ; deja visible, rien ne
    /// bouge ; une fois montree, on defile librement ; une ligne dont
    /// l'ancetre s'ouvre dans la meme mise a jour tombe juste aussi.
    #[test]
    fn le_defilement_suit_la_ligne_choisie() {
        let mut banc = Banc { arbre: None };
        let mut ouverts = Expanded::new();
        assert_eq!(banc.passer("n2", &ouverts, None), 0.0, "visible : rien");
        // Une ligne fait environ 22 px : la 80 est vers 1760, au milieu d'une vue de 200.
        let y = banc.passer("n80", &ouverts, None);
        assert!((y + 100.0 - 80.5 * 22.0).abs() < 80.0, "au milieu : {y}");

        // L'utilisateur remonte : la meme ligne choisie ne le ramene pas.
        let haut = Box::new(Defiler { defilements: vec![(0, 0.0)], vues: 0 });
        assert_eq!(banc.passer("n80", &ouverts, Some(haut)), 0.0);
        assert_eq!(banc.passer("n80", &ouverts, None), 0.0, "deja montree");

        // Un enfant de la 50, l'ancetre ouvert en meme temps.
        ouverts.insert("n50".into());
        let y = banc.passer("n50/7", &ouverts, None);
        assert!((y + 100.0 - 58.5 * 22.0).abs() < 80.0, "au milieu : {y}");

        // Deselectionner puis rechoisir la meme : montree de nouveau.
        let haut = Box::new(Defiler { defilements: vec![(0, 0.0)], vues: 0 });
        assert_eq!(banc.passer("", &ouverts, Some(haut)), 0.0);
        assert!(banc.passer("n50/7", &ouverts, None) > 1000.0);
    }
}
