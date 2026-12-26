//! `UiReply` : la reponse de l'interface a une `UiRequest`.

import { UiNode } from "./UiNode.rsc";

/// La reponse a une `UiRequest` (`Window::add_automation`).
#[derive(Debug, Clone, PartialEq)]
pub enum UiReply {
    /// L'arbre de ce qui est affiche.
    Tree(UiNode),
    /// Le clic est demande (il se joue a la prochaine image) ; l'element
    /// sous le point, le plus profond (`None` : rien de connu, ou le fond
    /// d'une modale, qui prend le clic).
    Clicked(Option<UiNode>),
    /// L'action est faite (par `around_actions`).
    Done,
    /// L'element est grise.
    Disabled,
    /// L'element est sous une modale : l'utilisateur ne pourrait pas l'atteindre.
    Covered,
    /// Pas d'element `id` (l'interface a change depuis `Describe`).
    NotFound,
    /// Cette action ne s'applique pas a cet element (cocher un bouton...).
    WrongAction,
}
