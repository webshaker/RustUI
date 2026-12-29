//! `UiKind` : ce qu'est un noeud de l'arbre de l'interface (`UiNode`).

/// Ce qu'est un element de l'arbre de l'interface (`Window::add_automation`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum UiKind {
    /// La fenetre (libelle : son titre).
    Window,
    /// La barre de menus et ses boutons.
    MenuBar,
    /// Un menu de la barre.
    Menu,
    /// Une entree de menu (ses enfants : un sous-menu).
    MenuItem,
    /// L'ecran affiche (libelle : son nom).
    Screen,
    /// La barre d'outils de l'ecran.
    Toolbar,
    /// Un decoupage de l'ecran en parts.
    Split,
    /// Un panneau de l'ecran, ou le coin d'une vue (`add_overlay`).
    Panel,
    /// La barre d'etat de l'ecran.
    StatusBar,
    /// Une fenetre modale ouverte (valeur : son rang dans `add_modal`).
    Modal,
    /// Une ligne, une colonne, une zone qui defile.
    Group,
    /// Un texte.
    Text,
    /// Une ligne « libelle   valeur ».
    Line,
    /// Un bouton.
    Button,
    /// Un champ de saisie (libelle : son texte d'aide ; valeur : son texte).
    Input,
    /// Une case a cocher (`selected` : cochee).
    CheckBox,
    /// Un interrupteur entre deux choix (libelle : « gauche / droite » ;
    /// valeur : le texte choisi ; `selected` : a droite). Un cote sans texte :
    /// un marche / arret, sans valeur.
    Switch,
    /// Des onglets : un `Tab` par onglet, puis le contenu de l'onglet actif.
    Tabs,
    /// Un onglet (`selected` : l'onglet actif).
    Tab,
    /// Une vue 3D ou 2D : l'application la decrit elle-meme.
    View,
    /// Un autre widget (grille, arbre, curseur, editeur...) : sa sorte dans le libelle.
    Widget,
}

impl UiKind {
    /// Le nom affiche dans `UiNode::to_text`.
    pub fn name(self) -> &'static str {
        match self {
            UiKind::Window => "fenetre",
            UiKind::MenuBar => "barre de menus",
            UiKind::Menu => "menu",
            UiKind::MenuItem => "entree",
            UiKind::Screen => "ecran",
            UiKind::Toolbar => "barre d'outils",
            UiKind::Split => "decoupage",
            UiKind::Panel => "panneau",
            UiKind::StatusBar => "barre d'etat",
            UiKind::Modal => "modale",
            UiKind::Group => "groupe",
            UiKind::Text => "texte",
            UiKind::Line => "ligne",
            UiKind::Button => "bouton",
            UiKind::Input => "champ",
            UiKind::CheckBox => "case",
            UiKind::Switch => "interrupteur",
            UiKind::Tabs => "onglets",
            UiKind::Tab => "onglet",
            UiKind::View => "vue",
            UiKind::Widget => "widget",
        }
    }
}
