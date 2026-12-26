//! `UiRequest`, `UiAction` : ce que l'application demande a
//! `Window::add_automation`.

/// Une demande de l'application a l'interface (`Window::add_automation`).
#[derive(Debug, Clone, PartialEq)]
pub enum UiRequest {
    /// L'arbre de ce qui est affiche : `UiReply::Tree`.
    Describe,
    /// Agir sur l'element `id` de l'arbre (tel que `Describe` vient de le
    /// rendre), comme l'utilisateur : par `Window::around_actions`.
    Act { id: usize, action: UiAction },
}

/// Ce que l'on fait a un element.
#[derive(Debug, Clone, PartialEq)]
pub enum UiAction {
    /// Cliquer un bouton, un onglet, une entree de menu.
    Click,
    /// Cocher (vrai) ou decocher une case.
    Check(bool),
    /// Remplacer le texte d'un champ.
    SetText(String),
}
