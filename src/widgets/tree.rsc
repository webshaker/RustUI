//! Un arbre repliable, **generique** : des noeuds, des enfants, un chevron.
//!
//! # Il ne connait pas l'application, et c'est ce qui le rend partageable
//!
//! `Message` est un **parametre**, jamais le type d'une application donnee.
//! Le widget manipule les messages sans jamais regarder dedans : il les
//! duplique pour les donner aux boutons, et c'est tout — d'ou la seule
//! contrainte, `Message: Clone`.
//!
//! ```ignore
//! let noeuds = vec![
//!     Node::new("apiacees", "apiacees")
//!         .detail("famille")
//!         .on_click(MonMessage::Regarder("apiacees".into()))
//!         .children(vec![Node::new("daucus", "daucus")]),
//! ];
//! tree(noeuds, &ouverts, |cle| MonMessage::Deplier(cle.to_string()))
//! ```
//!
//! # Ou vit l'etat d'ouverture
//!
//! Pas dans l'arbre : chez l'appelant, sous forme d'un ensemble de **cles**
//! ([`Expanded`]). C'est ce qui fait qu'un noeud reste ouvert quand l'arbre est
//! reconstruit — et il l'est a chaque image, puisque `view` repart de zero.
//! Une cle est un chemin stable (`champ:sablons/allee:1`) : elle survit a
//! l'ajout d'un voisin, contrairement a un indice.
//!
//! Un noeud sans enfant n'a pas de chevron et ne se replie pas : montrer une
//! fleche qui n'ouvre rien apprend a ne plus les regarder.

use std::collections::HashSet;
use iced::widget::{button, column, container, row, text};
use iced::{Alignment, Border, Color, Element, Length};
use crate::colors::*;

/// Les cles des noeuds deplies. Vit chez l'appelant, pas dans l'arbre.
pub type Expanded = HashSet<String>;

/// Retrait de chaque niveau, en pixels.
const RETRAIT: f32 = 14.0;

/// L'etat de la case a cocher d'un noeud.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Check {
    Unchecked,
    Checked,
    /// Une partie des enfants seulement (un trait dans la case).
    Mixed,
}

/// Un noeud de l'arbre.
///
/// Se construit en chaine : `Node::new(cle, libelle).detail(..).on_click(..)`.
/// Les champs restent publics — un widget n'a rien a cacher a qui l'utilise.
#[derive(Clone)]
pub class Node<Message> {
    /// Chemin stable, unique dans l'arbre : c'est lui qui porte l'ouverture.
    pub key: String,
    pub label: String,
    /// A droite, en gris : un compte, une culture, un age.
    pub detail: Option<String>,
    /// Ce que le clic sur la ligne envoie. `None` : la ligne ne fait que
    /// deplier — et alors elle est cliquable en entier, chevron compris.
    pub on_click: Option<Message>,
    /// Vrai si la ligne est celle qu'on regarde.
    pub selected: bool,
    /// Une barre fine sous la ligne, entre 0 et 1 : un calcul en cours.
    ///
    /// Elle est **dans le noeud** et non dans un panneau a part parce que
    /// c'est la que l'oeil est : « il ne se passe rien » a ete dit d'un daemon
    /// qui travaillait depuis dix minutes, dont l'avancement s'affichait tout
    /// en bas de la colonne, loin de l'allee qu'on venait d'importer.
    pub progress: Option<f32>,
    /// Une case a cocher devant le libelle. `None` : pas de case.
    pub check: Option<Check>,
    /// Ce que le clic sur la case envoie (`None` : case inerte).
    pub on_check: Option<Message>,
    pub children: Vec<Node<Message>>,

    pub fn new(key: impl Into<String>, label: impl Into<String>) -> Self {
        Self {
            key: key.into(),
            label: label.into(),
            detail: None,
            on_click: None,
            selected: false,
            progress: None,
            check: None,
            on_check: None,
            children: Vec::new(),
        }
    }

    /// Une case a cocher, cochee ou non.
    pub fn checked(self, oui: bool) -> Self {
        self.check(if oui { Check::Checked } else { Check::Unchecked })
    }

    /// Une case a cocher, dans l'etat donne (`Mixed` compris).
    pub fn check(mut self, c: Check) -> Self {
        self.check = Some(c);
        self
    }

    /// Ce que le clic sur la case envoie.
    pub fn on_check(mut self, m: Message) -> Self {
        self.on_check = Some(m);
        self
    }

    pub fn detail(mut self, d: impl Into<String>) -> Self {
        self.detail = Some(d.into());
        self
    }

    /// Ce que le clic sur la ligne envoie.
    pub fn on_click(mut self, m: Message) -> Self {
        self.on_click = Some(m);
        self
    }

    /// Marque la ligne qu'on regarde.
    pub fn selected(mut self, oui: bool) -> Self {
        self.selected = oui;
        self
    }

    /// Une barre de progression sous la ligne. `None` : aucune.
    pub fn progress(mut self, p: Option<f32>) -> Self {
        self.progress = p;
        self
    }

    pub fn children(mut self, e: Vec<Node<Message>>) -> Self {
        self.children = e;
        self
    }
}

/// L'arbre entier, a plat dans une colonne.
///
/// `bascule` dit **ce que deplier veut dire pour cet arbre-la** : on l'appelle
/// avec la cle du noeud, elle rend le message a envoyer. Un seul argument a
/// l'appel plutot qu'un champ sur chaque noeud — et surtout, il est
/// impossible de l'oublier.
///
/// C'est la correction d'un defaut trouve a l'ecran : le chevron etait cable
/// sur un message d'une application precise, donc le `+` d'un second arbre
/// depliait le premier, **en silence**.
pub fn tree<'a, Message: Clone + 'a>(
    noeuds: Vec<Node<Message>>,
    ouverts: &Expanded,
    bascule: impl Fn(&str) -> Message,
) -> Element<'a, Message> {
    let mut lignes = Vec::new();
    let mut choisie = None;
    for n in noeuds {
        empiler(&mut lignes, &mut choisie, n, ouverts, 0, &bascule);
    }
    // Le defilement suit la ligne choisie quand elle change.
    crate::widgets::SuiviSelection::new(column(lignes).spacing(1), choisie).into()
}

/// Aplatit le sous-arbre en lignes, en n'y faisant descendre que ce qui est
/// ouvert : un arbre profond ne coute rien tant qu'il est replie.
fn empiler<'a, Message: Clone + 'a>(
    lignes: &mut Vec<Element<'a, Message>>,
    choisie: &mut Option<(String, usize)>,
    n: Node<Message>,
    ouverts: &Expanded,
    niveau: u16,
    bascule: &impl Fn(&str) -> Message,
) {
    if n.selected && choisie.is_none() {
        *choisie = Some((n.key.clone(), lignes.len()));
    }
    let ouvert = ouverts.contains(&n.key);
    let a_des_enfants = !n.children.is_empty();
    lignes.push(ligne(&n, ouvert, a_des_enfants, niveau, bascule));
    if ouvert {
        for enfant in n.children {
            empiler(lignes, choisie, enfant, ouverts, niveau + 1, bascule);
        }
    }
}

/// L'etat affiche et la taille du sous-arbre de chaque noeud, dans l'ordre
/// du parcours (le noeud, puis ses enfants) : les cases derivees d'un arbre
/// partage, sans le recopier.
pub(crate) type Derivees = Vec<(Option<Check>, usize)>;

/// Les cases derivees (`deriver_coches`) de tout l'arbre, a plat, sans le
/// modifier.
pub(crate) fn deriver_a_plat<M>(racines: &[Node<M>]) -> Derivees {
    fn un<M>(n: &Node<M>, sortie: &mut Derivees) -> Option<Check> {
        let ici = sortie.len();
        sortie.push((None, 1));
        let mut tous = true;
        let mut aucun = true;
        let mut un_enfant = false;
        for e in &n.children {
            if let Some(c) = un(e, sortie) {
                un_enfant = true;
                tous &= c == Check::Checked;
                aucun &= c == Check::Unchecked;
            }
        }
        let etat = match n.check {
            Some(_) if un_enfant => Some(if tous {
                Check::Checked
            } else if aucun {
                Check::Unchecked
            } else {
                Check::Mixed
            }),
            c => c,
        };
        sortie[ici] = (etat, sortie.len() - ici);
        etat
    }
    let mut sortie = Vec::new();
    for n in racines {
        un(n, &mut sortie);
    }
    sortie
}

/// Comme [`tree`], mais sur un arbre emprunte : seules les lignes ouvertes
/// sont parcourues et converties (`convertir` rend le noeud de la ligne, sans
/// ses enfants, avec l'etat de case donne). `derivees` : les cases derivees
/// (`deriver_a_plat`), ou `None` pour celles des noeuds.
pub(crate) fn tree_emprunte<'a, K, Message: Clone + 'a>(
    noeuds: &[Node<K>],
    ouverts: &Expanded,
    derivees: Option<&Derivees>,
    convertir: &impl Fn(&Node<K>, Option<Check>) -> Node<Message>,
    bascule: impl Fn(&str) -> Message,
) -> Element<'a, Message> {
    let mut lignes = Vec::new();
    let mut choisie = None;
    let mut rang = 0;
    for n in noeuds {
        empiler_emprunte(&mut lignes, &mut choisie, &mut rang, n, ouverts, derivees, 0, convertir, &bascule);
    }
    crate::widgets::SuiviSelection::new(column(lignes).spacing(1), choisie).into()
}

#[allow(clippy::too_many_arguments)]
fn empiler_emprunte<'a, K, Message: Clone + 'a>(
    lignes: &mut Vec<Element<'a, Message>>,
    choisie: &mut Option<(String, usize)>,
    rang: &mut usize,
    n: &Node<K>,
    ouverts: &Expanded,
    derivees: Option<&Derivees>,
    niveau: u16,
    convertir: &impl Fn(&Node<K>, Option<Check>) -> Node<Message>,
    bascule: &impl Fn(&str) -> Message,
) {
    let ici = *rang;
    let (etat, taille) = derivees.and_then(|d| d.get(ici).copied()).unwrap_or((n.check, 1));
    if n.selected && choisie.is_none() {
        *choisie = Some((n.key.clone(), lignes.len()));
    }
    let ouvert = ouverts.contains(&n.key);
    let a_des_enfants = !n.children.is_empty();
    lignes.push(ligne(&convertir(n, etat), ouvert, a_des_enfants, niveau, bascule));
    *rang += 1;
    if ouvert {
        for enfant in &n.children {
            empiler_emprunte(lignes, choisie, rang, enfant, ouverts, derivees, niveau + 1, convertir, bascule);
        }
    } else if derivees.is_some() {
        // Le sous-arbre replie n'est pas parcouru : on saute ses rangs.
        *rang = ici + taille;
    }
}

/// Ce que la ligne envoie, et ce que le chevron envoie.
///
/// Extrait de la construction du widget **parce que c'est la seule partie qui
/// peut etre fausse en silence**, et qu'elle l'a ete : le chevron etait cable
/// sur le message d'une application, donc le `+` d'un autre arbre depliait le
/// sien. Rien ne bougeait, rien ne se plaignait.
fn messages<Message: Clone>(
    n: &Node<Message>,
    a_des_enfants: bool,
    bascule: &impl Fn(&str) -> Message,
) -> (Option<Message>, Message) {
    let chevron = bascule(&n.key);
    // Sans action propre, le clic vaut pour toute la ligne : viser un chevron
    // de 12 pixels a la souris est une corvee. Sans enfant NI action, la ligne
    // n'envoie rien — `None`, et le bouton reste inerte.
    let ligne = match (&n.on_click, a_des_enfants) {
        (Some(m), _) => Some(m.clone()),
        (None, true) => Some(chevron.clone()),
        (None, false) => None,
    };
    (ligne, chevron)
}

fn ligne<'a, Message: Clone + 'a>(
    n: &Node<Message>,
    ouvert: bool,
    a_des_enfants: bool,
    niveau: u16,
    bascule: &impl Fn(&str) -> Message,
) -> Element<'a, Message> {
    // `+` / `-` et pas des triangles : la police d'iced n'a pas les chevrons
    // pleins, qui sortaient en carres vides — vu a l'ecran. Le signe est de
    // toute facon la convention la plus lue pour deplier.
    let chevron = if a_des_enfants {
        if ouvert { "-" } else { "+" }
    } else {
        // Un espace, pas rien : sans lui, les libelles des feuilles ne
        // s'alignent pas sur ceux de leurs voisins repliables.
        " "
    };
    let choisi = n.selected;
    // Un noeud qui a une action **et** des enfants a deux gestes a offrir :
    // le chevron deplie, le reste de la ligne agit. C'est la convention de
    // tous les explorateurs de fichiers, et c'est le seul cas ou l'on renonce
    // a la ligne entiere cliquable.
    let chevron_separe = n.on_click.is_some() && a_des_enfants;
    let (msg_ligne, msg_chevron) = messages(n, a_des_enfants, bascule);

    let mut contenu = row![].spacing(2).align_y(Alignment::Center);
    if !chevron_separe {
        contenu = contenu.push(text(chevron).size(11).color(TEXT_SECONDARY).width(12));
    }
    if let Some(etat) = n.check {
        contenu = contenu.push(case(etat, n.on_check.clone()));
    }
    contenu = contenu.push(
        text(n.label.clone())
            .size(12)
            .color(if choisi { Color::WHITE } else { TEXT }),
    );
    if let Some(d) = &n.detail {
        contenu = contenu
            .push(iced::widget::Space::new().width(Length::Fill))
            .push(text(d.clone()).size(11).color(TEXT_SECONDARY));
    }

    let mut bouton = button(contenu)
        .padding([3, 6])
        .width(Length::Fill)
        .style(move |_theme, statut| {
            let fond = if choisi {
                SELECTION
            } else {
                match statut {
                    button::Status::Hovered => Color::from_rgb(0.22, 0.22, 0.22),
                    _ => Color::TRANSPARENT,
                }
            };
            button::Style {
                background: Some(fond.into()),
                text_color: Color::WHITE,
                border: Border {
                    radius: 3.0.into(),
                    ..Default::default()
                },
                ..Default::default()
            }
        });
    if let Some(m) = msg_ligne {
        bouton = bouton.on_press(m);
    }

    let corps: Element<'a, Message> = if chevron_separe {
        // Le chevron sort de la ligne : il devient sa propre cible.
        row![
            button(text(chevron).size(11).color(TEXT_SECONDARY))
                .padding([3, 2])
                .style(|_theme, statut| button::Style {
                    background: match statut {
                        button::Status::Hovered => Some(Color::from_rgb(0.22, 0.22, 0.22).into()),
                        _ => None,
                    },
                    text_color: Color::WHITE,
                    border: Border {
                        radius: 3.0.into(),
                        ..Default::default()
                    },
                    ..Default::default()
                })
                .on_press(msg_chevron),
            bouton,
        ]
        .spacing(2)
        .align_y(Alignment::Center)
        .into()
    } else {
        bouton.into()
    };

    // La barre passe **sous** la ligne, pleine largeur : elle ne dispute pas
    // sa place au libelle ni au detail, et elle se lit d'un coup d'oeil sans
    // qu'on ait a la chercher.
    let corps: Element<'a, Message> = match n.progress {
        Some(p) => column![
            corps,
            // Style explicite : a zero, la barre par defaut est une piste
            // sombre sur fond sombre — invisible, donc prise pour une barre en
            // panne. La piste doit se voir **avant** que le calcul n'avance,
            // c'est tout l'interet de l'afficher des le depot.
            iced::widget::progress_bar(0.0..=1.0, p.clamp(0.0, 1.0))
                .girth(4)
                .style(|_theme| iced::widget::progress_bar::Style {
                    background: Color::from_rgb(0.30, 0.30, 0.30).into(),
                    bar: GREEN.into(),
                    border: Border {
                        radius: 2.0.into(),
                        ..Default::default()
                    },
                })
        ]
        .spacing(2)
        .into(),
        None => corps,
    };

    container(corps)
        .padding(iced::Padding {
            left: niveau as f32 * RETRAIT,
            ..iced::Padding::ZERO
        })
        .into()
}

/// La case a cocher : dessinee (la police d'iced n'a pas les glyphes de case,
/// comme pour les chevrons), son propre bouton pour ne pas declencher la ligne.
fn case<'a, Message: Clone + 'a>(etat: Check, message: Option<Message>) -> Element<'a, Message> {
    const COTE: f32 = 12.0;
    let marque: Element<'a, Message> = match etat {
        Check::Unchecked => iced::widget::Space::new().width(0).height(0).into(),
        Check::Checked => container(iced::widget::Space::new().width(COTE - 6.0).height(COTE - 6.0))
            .style(|_| container::Style { background: Some(GREEN.into()), border: Border { radius: 1.5.into(), ..Default::default() }, ..Default::default() })
            .into(),
        Check::Mixed => container(iced::widget::Space::new().width(COTE - 6.0).height(2.0)).style(|_| container::Style { background: Some(TEXT.into()), ..Default::default() }).into(),
    };
    let boite = container(marque)
        .width(COTE)
        .height(COTE)
        .center_x(COTE)
        .center_y(COTE)
        .style(|_| container::Style { border: Border { color: TEXT_SECONDARY, width: 1.0, radius: 2.0.into() }, ..Default::default() });
    let mut b = button(boite).padding([0, 3]).style(|_theme, statut| button::Style {
        background: match statut {
            button::Status::Hovered => Some(Color::from_rgb(0.28, 0.28, 0.28).into()),
            _ => None,
        },
        border: Border { radius: 3.0.into(), ..Default::default() },
        ..Default::default()
    });
    if let Some(m) = message {
        b = b.on_press(m);
    }
    b.into()
}

/// Avec propagation : l'etat affiche de chaque parent qui a une case vient
/// de ses enfants qui en ont une (tous coches, aucun, ou `Mixed`).
pub(crate) fn deriver_coches<M>(n: &mut Node<M>) -> Option<Check> {
    let enfants: Vec<Check> = n.children.iter_mut().filter_map(deriver_coches).collect();
    if n.check.is_some() && !enfants.is_empty() {
        n.check = Some(if enfants.iter().all(|c| *c == Check::Checked) {
            Check::Checked
        } else if enfants.iter().all(|c| *c == Check::Unchecked) {
            Check::Unchecked
        } else {
            Check::Mixed
        });
    }
    n.check
}

/// Les cases qui changent quand on clique celle de `cle` : (cle, cochee).
/// Sans propagation, elle seule. Avec, toute sa descendance prend la meme
/// valeur et les parents suivent leurs enfants (un parent `Mixed` est rendu
/// comme non coche). Un clic sur une case `Mixed` la coche.
pub(crate) fn changements_coches<M: Clone>(racines: &[Node<M>], cle: &str, propagation: bool) -> Vec<(String, bool)> {
    fn trouver<'n, M>(noeuds: &'n [Node<M>], cle: &str) -> Option<&'n Node<M>> {
        noeuds.iter().find_map(|n| if n.key == cle { Some(n) } else { trouver(&n.children, cle) })
    }
    fn etats<M>(noeuds: &[Node<M>], sortie: &mut Vec<(String, bool)>) {
        for n in noeuds {
            if let Some(c) = n.check {
                sortie.push((n.key.clone(), c == Check::Checked));
            }
            etats(&n.children, sortie);
        }
    }
    fn imposer<M>(noeuds: &mut [Node<M>], cle: &str, valeur: bool, dedans: bool) {
        for n in noeuds {
            let ici = dedans || n.key == cle;
            if ici && n.check.is_some() {
                n.check = Some(if valeur { Check::Checked } else { Check::Unchecked });
            }
            imposer(&mut n.children, cle, valeur, ici);
        }
    }
    let Some(noeud) = trouver(racines, cle) else { return vec![] };
    let mut avant: Vec<Node<M>> = racines.to_vec();
    if propagation {
        avant.iter_mut().for_each(|n| {
            deriver_coches(n);
        });
    }
    let actuel = if propagation { trouver(&avant, cle).and_then(|n| n.check) } else { noeud.check };
    let valeur = actuel != Some(Check::Checked);
    if !propagation {
        return vec![(cle.to_string(), valeur)];
    }
    let mut apres = avant.clone();
    imposer(&mut apres, cle, valeur, false);
    apres.iter_mut().for_each(|n| {
        deriver_coches(n);
    });
    let (mut a, mut b) = (vec![], vec![]);
    etats(&avant, &mut a);
    etats(&apres, &mut b);
    // La case cliquee toujours, puis tout ce qui a change.
    let mut sortie = vec![(cle.to_string(), valeur)];
    sortie.extend(a.into_iter().zip(b).filter(|(x, y)| x.1 != y.1 && y.0 != cle).map(|(_, y)| y));
    sortie
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Un message d'essai : le widget n'en connait aucun, donc le test se
    /// donne le sien. C'est la preuve que la genericite tient.
    #[derive(Debug, Clone, PartialEq)]
    enum Essai {
        Deplier(String),
        Regarder(String),
    }

    fn feuille(cle: &str) -> Node<Essai> {
        Node::new(cle, cle)
    }

    fn deplier(cle: &str) -> Essai {
        Essai::Deplier(cle.to_string())
    }

    /// **Le chevron doit deplier l'arbre qu'on regarde, pas un autre.**
    ///
    /// Avant que `bascule` ne soit un parametre, le chevron envoyait le
    /// message d'une application precise : le `+` d'un second arbre depliait
    /// donc le premier, absent de l'ecran. Un clic sans effet et sans erreur.
    #[test]
    fn le_chevron_envoie_toujours_la_bascule_de_son_arbre() {
        let n = feuille("apiacees").children(vec![feuille("daucus")]);

        // Sans action propre : la ligne entiere deplie, chevron compris.
        let (ligne, chevron) = messages(&n, true, &deplier);
        assert_eq!(chevron, Essai::Deplier("apiacees".into()));
        assert_eq!(ligne, Some(Essai::Deplier("apiacees".into())));

        // Avec : la ligne agit, le chevron deplie. Deux gestes distincts.
        let n = n.on_click(Essai::Regarder("apiacees".into()));
        let (ligne, chevron) = messages(&n, true, &deplier);
        assert_eq!(chevron, Essai::Deplier("apiacees".into()));
        assert_eq!(ligne, Some(Essai::Regarder("apiacees".into())));

        // Une feuille sans action n'envoie RIEN : un clic qui n'ouvre rien ne
        // doit pas non plus faire semblant.
        let (ligne, _) = messages(&feuille("nantaise"), false, &deplier);
        assert_eq!(ligne, None);
    }

    /// Une cle est un chemin : elle doit survivre a l'arrivee d'un voisin,
    /// ce qu'un indice ne ferait pas.
    #[test]
    fn les_cles_sont_des_chemins_stables() {
        let a = Node::<Essai>::new("champ:sablons", "Les Sablons")
            .children(vec![feuille("champ:sablons/allee:1")]);
        assert_eq!(a.children[0].key, "champ:sablons/allee:1");
        // Un voisin insere avant ne change pas la cle du noeud existant.
        let b = Node::<Essai>::new("champ:sablons", "Les Sablons").children(vec![
            feuille("champ:sablons/allee:0"),
            feuille("champ:sablons/allee:1"),
        ]);
        assert_eq!(b.children[1].key, a.children[0].key);
    }

    /// Ce qui est replie n'est pas parcouru : un arbre profond ne coute que
    /// ce qu'on en a ouvert.
    #[test]
    fn un_sous_arbre_replie_ne_produit_aucune_ligne() {
        let racine = feuille("a").children(vec![feuille("b").children(vec![feuille("c")])]);
        let mut lignes = Vec::new();
        empiler(&mut lignes, &mut None, racine, &Expanded::new(), 0, &deplier);
        assert_eq!(lignes.len(), 1, "seule la racine est rendue");

        let racine = feuille("a").children(vec![feuille("b").children(vec![feuille("c")])]);
        let ouverts: Expanded = ["a".to_string()].into_iter().collect();
        let mut lignes = Vec::new();
        empiler(&mut lignes, &mut None, racine, &ouverts, 0, &deplier);
        assert_eq!(lignes.len(), 2, "« a » ouvert montre « b », pas « c »");
    }
}

#[cfg(test)]
mod coches {
    use super::*;

    /// fruits ( pommes ( reinette, gala ), poires ), legumes
    fn arbre(reinette: bool, gala: bool, poires: bool) -> Vec<Node<()>> {
        vec![
            Node::new("fruits", "Fruits").checked(false).children(vec![
                Node::new("pommes", "Pommes").checked(false).children(vec![
                    Node::new("reinette", "Reinette").checked(reinette),
                    Node::new("gala", "Gala").checked(gala),
                ]),
                Node::new("poires", "Poires").checked(poires),
            ]),
            Node::new("legumes", "Legumes").checked(false),
        ]
    }

    fn trier(mut v: Vec<(String, bool)>) -> Vec<(String, bool)> {
        v.sort();
        v
    }

    fn paires(v: &[(&str, bool)]) -> Vec<(String, bool)> {
        trier(v.iter().map(|(k, b)| (k.to_string(), *b)).collect())
    }

    #[test]
    fn sans_propagation_seule_la_case_cliquee_change() {
        let a = arbre(false, false, false);
        assert_eq!(changements_coches(&a, "pommes", false), paires(&[("pommes", true)]));
        assert_eq!(changements_coches(&a, "gala", false), paires(&[("gala", true)]));
        let a = arbre(true, false, false);
        assert_eq!(changements_coches(&a, "reinette", false), paires(&[("reinette", false)]));
        assert!(changements_coches(&a, "inconnue", false).is_empty());
    }

    #[test]
    fn avec_propagation_les_enfants_suivent_et_les_parents_en_decoulent() {
        // Les parents affichent l'etat de leurs enfants.
        let mut a = arbre(true, false, false);
        a.iter_mut().for_each(|n| {
            deriver_coches(n);
        });
        assert_eq!(a[0].check, Some(Check::Mixed));
        assert_eq!(a[0].children[0].check, Some(Check::Mixed));
        assert_eq!(a[1].check, Some(Check::Unchecked));

        // Cocher « fruits » coche tout dessous.
        let a = arbre(false, false, false);
        assert_eq!(
            trier(changements_coches(&a, "fruits", true)),
            paires(&[("fruits", true), ("gala", true), ("poires", true), ("pommes", true), ("reinette", true)])
        );
        // Cocher « gala » quand « reinette » l'est : « pommes » devient coche,
        // « fruits » reste mixte (rendu non coche, donc inchange).
        let a = arbre(true, false, false);
        assert_eq!(trier(changements_coches(&a, "gala", true)), paires(&[("gala", true), ("pommes", true)]));
        // Et si « poires » l'etait aussi, « fruits » se coche.
        let a = arbre(true, false, true);
        assert_eq!(trier(changements_coches(&a, "gala", true)), paires(&[("fruits", true), ("gala", true), ("pommes", true)]));
        // Un parent mixte se coche au clic, avec ses enfants.
        let a = arbre(true, false, false);
        assert_eq!(trier(changements_coches(&a, "pommes", true)), paires(&[("gala", true), ("pommes", true)]));
        // Decocher un parent tout coche decoche tout dessous.
        let a = arbre(true, true, true);
        assert_eq!(
            trier(changements_coches(&a, "fruits", true)),
            paires(&[("fruits", false), ("gala", false), ("poires", false), ("pommes", false), ("reinette", false)])
        );
        // Un noeud sans case n'est pas touche, ses enfants si.
        let a = vec![Node::<()>::new("groupe", "Groupe").children(vec![Node::new("x", "x").checked(false), Node::new("y", "y").checked(true)])];
        assert_eq!(trier(changements_coches(&a, "x", true)), paires(&[("x", true)]));
    }

    /// Les cases derivees a plat sont celles de `deriver_coches`, et les
    /// tailles permettent de sauter un sous-arbre replie.
    #[test]
    fn derivees_a_plat_comme_deriver_coches() {
        for (r, g, p) in [(true, false, false), (true, true, true), (false, false, true), (false, false, false)] {
            let a = arbre(r, g, p);
            let plat = deriver_a_plat(&a);
            let mut b = a.clone();
            b.iter_mut().for_each(|n| {
                deriver_coches(n);
            });
            fn preordre(n: &[Node<()>], s: &mut Vec<Option<Check>>) {
                for x in n {
                    s.push(x.check);
                    preordre(&x.children, s);
                }
            }
            let mut attendu = vec![];
            preordre(&b, &mut attendu);
            assert_eq!(plat.iter().map(|d| d.0).collect::<Vec<_>>(), attendu);
        }
        let tailles: Vec<usize> = deriver_a_plat(&arbre(false, false, false)).iter().map(|d| d.1).collect();
        assert_eq!(tailles, vec![5, 3, 1, 1, 1, 1]);
    }

    /// L'arbre emprunte ne convertit que les lignes ouvertes, et retrouve
    /// l'etat derive des noeuds apres un sous-arbre replie.
    #[test]
    fn l_arbre_emprunte_ne_convertit_que_l_ouvert() {
        use std::cell::RefCell;
        let a = arbre(true, false, true);
        let derivees = deriver_a_plat(&a);
        let vus = RefCell::new(vec![]);
        let convertir = |n: &Node<()>, c: Option<Check>| {
            vus.borrow_mut().push((n.key.clone(), c));
            Node::<()> { check: c, children: vec![], ..n.clone() }
        };
        // « fruits » ouvert, « pommes » replie : fruits, pommes, poires, legumes.
        let ouverts: Expanded = ["fruits".to_string()].into_iter().collect();
        let _ = tree_emprunte(&a, &ouverts, Some(&derivees), &convertir, |_| ());
        assert_eq!(
            *vus.borrow(),
            vec![
                ("fruits".to_string(), Some(Check::Mixed)),
                ("pommes".to_string(), Some(Check::Mixed)),
                ("poires".to_string(), Some(Check::Checked)),
                ("legumes".to_string(), Some(Check::Unchecked)),
            ]
        );
        // Sans derivees : l'etat des noeuds tel quel.
        vus.borrow_mut().clear();
        let _ = tree_emprunte(&a, &Expanded::new(), None, &convertir, |_| ());
        assert_eq!(*vus.borrow(), vec![("fruits".to_string(), Some(Check::Unchecked)), ("legumes".to_string(), Some(Check::Unchecked))]);
    }

    #[test]
    fn la_case_envoie_son_message_et_la_ligne_le_sien() {
        #[derive(Debug, Clone, PartialEq)]
        enum M {
            Voir,
            Cocher,
            Deplier,
        }
        let n = Node::new("a", "A").checked(true).on_click(M::Voir).on_check(M::Cocher);
        assert_eq!(n.check, Some(Check::Checked));
        let (ligne, _) = messages(&n, false, &|_: &str| M::Deplier);
        assert_eq!(ligne, Some(M::Voir));
        assert_eq!(n.on_check, Some(M::Cocher));
        // La ligne se construit avec sa case.
        let _ = tree(vec![n, Node::new("b", "B").check(Check::Mixed)], &Expanded::new(), |_| M::Deplier);
    }
}
