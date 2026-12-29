//! La description de ce qui est affiche (`Window::add_automation`) : les
//! panneaux remplis, parcourus avant d'etre changes en widgets.
//!
//! Pendant une description, un releve (propre au fil) numerote les elements
//! et garde pour chacun ce qui l'actionne (le message qu'enverrait son
//! widget). Les onglets, dont le contenu devient un widget des le
//! remplissage, le decrivent a ce moment-la (`en_description`).

use std::cell::RefCell;

import { Item, Msg, Panel } from "./Panel.rsc";
import { Button, Kind } from "./items.rsc";
import { UiKind } from "./UiKind.rsc";
import { UiNode } from "./UiNode.rsc";
import { rect_de } from "./reperes.rsc";

/// Ce qu'une action fait a un element.
#[derive(Clone)]
pub(crate) enum Agir {
    /// Le message de son clic.
    Clic(Msg),
    /// L'action (`Msg::Text`) d'un champ.
    Texte(usize),
    /// L'action (`Msg::Toggle`) d'une case ou d'un interrupteur.
    Coche(usize),
}

thread_local! {
    /// Pendant une description : ce qui actionne chaque element, par identifiant.
    static RELEVE: RefCell<Option<Vec<Option<Agir>>>> = const { RefCell::new(None) };
}

/// Commence une description.
pub(crate) fn commencer_description() {
    RELEVE.with(|r| *r.borrow_mut() = Some(vec![]));
}

/// Finit la description : ce qui actionne chaque element.
pub(crate) fn finir_description() -> Vec<Option<Agir>> {
    RELEVE.with(|r| r.borrow_mut().take()).unwrap_or_default()
}

/// Une description est en cours.
pub(crate) fn en_description() -> bool {
    RELEVE.with(|r| r.borrow().is_some())
}

/// Un element numerote ; `agir` : ce qui l'actionne.
pub(crate) fn noeud(kind: UiKind, label: impl Into<String>, agir: Option<Agir>) -> UiNode {
    let mut n = UiNode::new(kind, label);
    n.actionable = agir.is_some();
    n.id = RELEVE.with(|r| match r.borrow_mut().as_mut() {
        Some(v) => {
            v.push(agir);
            v.len() - 1
        }
        None => 0,
    });
    n
}

/// Un bouton (ou un onglet) : grise sans message.
pub(crate) fn bouton(b: &Button, kind: UiKind) -> UiNode {
    let libelle = if b.label.is_empty() { b.tooltip.as_deref().map(libelle_court).unwrap_or_default() } else { b.label.clone() };
    let mut n = noeud(kind, libelle, b.msg.clone().map(Agir::Clic));
    n.enabled = b.msg.is_some();
    n.selected = b.selected;
    n.primary = matches!(b.kind, Kind::Primary);
    n.tooltip = b.tooltip.clone();
    n
}

/// Un panneau et ses elements.
pub(crate) fn decrire_panneau<D>(p: &Panel<'_, D>, kind: UiKind, label: impl Into<String>) -> UiNode {
    let mut n = noeud(kind, label, None);
    n.children = decrire_elements(p);
    n.rect = rect_de(&p.chemin);
    n
}

/// Les elements d'un panneau, dans l'ordre.
pub(crate) fn decrire_elements<D>(p: &Panel<'_, D>) -> Vec<UiNode> {
    let mut tous = vec![];
    for (k, item) in p.items.iter().enumerate() {
        let n = match item {
            Item::Text(t) => {
                let mut n = noeud(UiKind::Text, t.content.clone(), None);
                n.tooltip = t.tooltip.clone();
                n
            }
            Item::Line(libelle, t) => {
                let mut n = noeud(UiKind::Line, libelle.clone(), None);
                n.value = Some(t.content.clone());
                n
            }
            Item::Button(b) => bouton(b, UiKind::Button),
            Item::Input(i) => {
                let mut n = noeud(UiKind::Input, i.placeholder.clone(), i.actif.then_some(Agir::Texte(i.action)));
                n.value = Some(i.value.clone());
                n.enabled = i.actif;
                n
            }
            Item::Check(c) => {
                let mut n = noeud(UiKind::CheckBox, c.label.clone(), Some(Agir::Coche(c.action)));
                n.selected = c.checked;
                n
            }
            Item::Switch(s) => {
                let mut n = noeud(UiKind::Switch, s.libelle(), s.actif.then_some(Agir::Coche(s.action)));
                n.value = s.choisi();
                n.selected = s.on_right;
                n.enabled = s.actif;
                n.tooltip = s.tooltip.clone();
                n
            }
            Item::Group(g) => {
                let mut n = noeud(UiKind::Group, "", None);
                n.children = decrire_elements(&g.panel);
                n
            }
            Item::Tabs(t) => {
                let mut n = noeud(UiKind::Tabs, "", None);
                n.children = t.onglets.iter().map(|b| bouton(b, UiKind::Tab)).collect();
                n.children.extend(t.decrit.iter().cloned());
                n
            }
            Item::Element(_) => match p.genres.iter().find(|(i, _)| *i == k) {
                Some((_, genre)) => noeud(UiKind::Widget, *genre, None),
                // Separateur, espace, carre de couleur : rien a decrire.
                None => continue,
            },
            #[cfg(any(feature = "view3d", feature = "view2d"))]
            Item::Vue(v) => {
                let mut n = noeud(UiKind::View, "", None);
                n.children = v.coins_poses().map(|p| decrire_panneau(p, UiKind::Panel, "")).collect();
                n
            }
        };
        let mut n = n;
        n.rect = rect_de(&p.chemin_de(k, ""));
        tous.push(n);
    }
    tous
}

/// Le premier texte d'un panneau (le titre d'une modale).
pub(crate) fn premier_texte(n: &UiNode) -> String {
    n.find(&|c| c.kind == UiKind::Text && !c.label.is_empty()).map(|c| c.label.clone()).unwrap_or_default()
}

/// Renumerote l'arbre dans l'ordre de lecture (en profondeur), le contenu
/// d'un onglet, decrit des son remplissage, compris ; rend ce qui actionne
/// chaque element sous son nouveau numero.
pub(crate) fn renumeroter(arbre: &mut UiNode, mut agir: Vec<Option<Agir>>) -> Vec<Option<Agir>> {
    fn parcourir(n: &mut UiNode, ancien: &mut [Option<Agir>], nouveau: &mut Vec<Option<Agir>>) {
        nouveau.push(ancien.get_mut(n.id).and_then(Option::take));
        n.id = nouveau.len() - 1;
        for c in n.children.iter_mut() {
            parcourir(c, ancien, nouveau);
        }
    }
    let mut nouveau = Vec::with_capacity(agir.len());
    parcourir(arbre, &mut agir, &mut nouveau);
    nouveau
}

/// Le libelle d'un bouton sans texte, tire de son infobulle : ce qui precede
/// le raccourci (« Arreter (retour au debut)   Echap » -> « Arreter (retour
/// au debut) »), c'est-a-dire le premier retour a la ligne, tabulation ou
/// double espace ; la bulle entiere reste dans `tooltip`.
pub(crate) fn libelle_court(bulle: &str) -> String {
    let fin = [bulle.find("  "), bulle.find('\t'), bulle.find('\n')].into_iter().flatten().min().unwrap_or(bulle.len());
    bulle[..fin].trim().to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn libelle_court_d_une_bulle() {
        assert_eq!(libelle_court("Arreter (retour au debut)   Echap"), "Arreter (retour au debut)");
        assert_eq!(libelle_court("Lecture\tEspace"), "Lecture");
        assert_eq!(libelle_court("Zoom"), "Zoom");
    }
}
