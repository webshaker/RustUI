//! `UiNode` : un element de l'arbre de ce qui est affiche
//! (`Window::add_automation`), comme un arbre d'accessibilite.

import { UiKind } from "./UiKind.rsc";

/// Un element affiche, et ce qu'il contient.
#[derive(Debug, Clone, PartialEq)]
pub struct UiNode {
    /// Son identifiant dans cet arbre, pour `UiRequest::Act`. Le meme d'un
    /// arbre a l'autre tant que l'interface garde la meme forme.
    pub id: usize,
    pub kind: UiKind,
    /// Le texte affiche (le texte d'aide d'un champ, le titre d'un menu,
    /// l'infobulle d'un bouton a image ou a icone sans texte).
    pub label: String,
    /// La valeur : le texte d'un champ, la valeur d'une ligne, le rang d'une modale.
    pub value: Option<String>,
    /// Faux : grise, refuse les actions.
    pub enabled: bool,
    /// Coche, onglet actif, outil choisi.
    pub selected: bool,
    /// Le bouton principal (`Button::primary`).
    pub primary: bool,
    pub tooltip: Option<String>,
    /// Sous une modale : l'utilisateur ne peut pas l'atteindre.
    pub covered: bool,
    /// Il recoit une action (`UiAction`).
    pub actionable: bool,
    pub children: Vec<UiNode>,
}

impl UiNode {
    pub(crate) fn new(kind: UiKind, label: impl Into<String>) -> Self {
        UiNode { id: 0, kind, label: label.into(), value: None, enabled: true, selected: false, primary: false, tooltip: None, covered: false, actionable: false, children: vec![] }
    }

    /// Le premier element (lui compris, en profondeur) qui verifie `pred`.
    pub fn find(&self, pred: &dyn Fn(&UiNode) -> bool) -> Option<&UiNode> {
        if pred(self) {
            return Some(self);
        }
        self.children.iter().find_map(|c| c.find(pred))
    }

    /// Tous les elements (lui compris, en profondeur) qui verifient `pred`.
    pub fn find_all(&self, pred: &dyn Fn(&UiNode) -> bool) -> Vec<&UiNode> {
        let mut tous = vec![];
        self.chercher(pred, &mut tous);
        tous
    }

    fn chercher<'s>(&'s self, pred: &dyn Fn(&UiNode) -> bool, tous: &mut Vec<&'s UiNode>) {
        if pred(self) {
            tous.push(self);
        }
        for c in &self.children {
            c.chercher(pred, tous);
        }
    }

    /// L'element `id`.
    pub fn get(&self, id: usize) -> Option<&UiNode> {
        self.find(&|n| n.id == id)
    }

    /// Les boutons atteignables (hors modale recouverte) dont le libelle est
    /// `label` : d'abord a l'identique, sinon sans casse, espaces ni « ... »
    /// final.
    pub fn buttons_named(&self, label: &str) -> Vec<&UiNode> {
        let boutons = |pareil: &dyn Fn(&str) -> bool| self.find_all(&|n| matches!(n.kind, UiKind::Button | UiKind::Tab | UiKind::MenuItem) && !n.covered && pareil(&n.label));
        let exacts = boutons(&|l| l == label);
        if !exacts.is_empty() {
            return exacts;
        }
        let cherche = simplifier(label);
        boutons(&|l| simplifier(l) == cherche)
    }

    /// L'arbre en texte, une ligne par element, en retrait selon la
    /// profondeur : `[12] bouton « Preparer... » primary`.
    pub fn to_text(&self) -> String {
        let mut s = String::new();
        self.ecrire(0, &mut s);
        s
    }

    fn ecrire(&self, profondeur: usize, s: &mut String) {
        use std::fmt::Write;
        let _ = write!(s, "{}[{}] {}", "  ".repeat(profondeur), self.id, self.kind.name());
        if !self.label.is_empty() {
            let _ = write!(s, " « {} »", self.label.replace('\n', " "));
        }
        if let Some(v) = &self.value {
            let _ = write!(s, " = « {} »", v.replace('\n', " "));
        }
        for (oui, mot) in [(!self.enabled, "grise"), (self.selected, "choisi"), (self.primary, "primary"), (self.covered, "recouvert")] {
            if oui {
                let _ = write!(s, " {mot}");
            }
        }
        if let Some(t) = &self.tooltip {
            let _ = write!(s, " (bulle : {})", t.replace('\n', " "));
        }
        s.push('\n');
        for c in &self.children {
            c.ecrire(profondeur + 1, s);
        }
    }
}

/// Un libelle sans casse, sans espaces au bord ni points de suspension a la fin.
fn simplifier(l: &str) -> String {
    l.trim().trim_end_matches("...").trim_end_matches('…').trim().to_lowercase()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn texte_et_recherche() {
        let mut modale = UiNode::new(UiKind::Modal, "Exporter pour impression");
        modale.id = 1;
        let mut b = UiNode::new(UiKind::Button, "Preparer...");
        (b.id, b.primary, b.actionable) = (2, true, true);
        let mut a = UiNode::new(UiKind::Button, "Annuler");
        (a.id, a.enabled) = (3, false);
        modale.children = vec![b, a];
        assert_eq!(modale.to_text(), "[1] modale « Exporter pour impression »\n  [2] bouton « Preparer... » primary\n  [3] bouton « Annuler » grise\n");
        assert_eq!(modale.buttons_named("preparer").iter().map(|n| n.id).collect::<Vec<_>>(), [2]);
        assert_eq!(modale.buttons_named("Preparer...")[0].id, 2);
        assert!(modale.buttons_named("Fermer").is_empty());
        assert_eq!(modale.get(3).map(|n| n.label.as_str()), Some("Annuler"));
    }
}
