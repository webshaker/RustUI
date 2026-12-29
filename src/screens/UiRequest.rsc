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
    /// Un clic a la position (x, y) de la fenetre, en pixels : joue a la
    /// prochaine image par le meme chemin que la vraie souris (survol,
    /// appui, relache ; deux fois pour `double`), avec ces touches enfoncees.
    /// N'importe quel widget le recoit : menu, decoupage, vue 3D... La
    /// reponse (`UiReply::Clicked`) dit ce qui est sous le point.
    Click { x: f32, y: f32, button: iced::mouse::Button, double: bool, modifiers: iced::keyboard::Modifiers },
}

/// Ce que l'on fait a un element.
#[derive(Debug, Clone, PartialEq)]
pub enum UiAction {
    /// Cliquer un bouton, un onglet, une entree de menu ; basculer une case,
    /// un interrupteur.
    Click,
    /// Cocher (vrai) ou decocher une case ; choisir la droite (vrai) ou la
    /// gauche d'un interrupteur.
    Check(bool),
    /// Remplacer le texte d'un champ.
    SetText(String),
}
