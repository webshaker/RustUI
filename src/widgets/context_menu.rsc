//! Le menu contextuel du clic droit : un calque du `stack!` avec une zone
//! cliquable qui le ferme, et la boite posee au point du clic.
//!
//! **Generique** : il ne connait ni l'application ni ses messages. Ce qu'il
//! faut lui dire, c'est ou le poser, quoi y mettre, et ce que « fermer » veut
//! dire.
//!
//! ```ignore
//! context_menu(position, taille_fenetre, items, MonMessage::Fermer)
//! ```
//!
//! Le bouton d'un item est celui de [`super::menu`] : les deux rendaient le
//! meme, a un padding pres, et une divergence de style entre le menu et le
//! clic droit se serait vue sans qu'on sache pourquoi.

use iced::widget::container::Style;
use iced::widget::{Space, column, container, mouse_area};
use iced::{Border, Element, Length, Padding, Point};
use crate::colors::*;
use crate::menu::{HAUTEUR_SEPARATEUR, COTE_ICONE, ECART_ICONE, MenuItem, colonne_icones, item_button, largeur_texte, trait_separateur};

/// Largeur de la boite ; plus, pour loger une entree a raccourci.
pub(crate) const LARGEUR: f32 = 250.0;

/// La largeur de la boite pour des entrees dont le texte (sans padding) a
/// cette largeur `texte` : 250, ou plus. `marges` : le padding des entrees.
pub(crate) fn largeur_boite(texte: f32, marges: f32) -> f32 {
    // 4 de padding de la boite et 1 de bordure, de chaque cote.
    (texte + marges + 10.0).max(LARGEUR)
}

/// Hauteur d'un item : padding 7 + texte 13 + padding 7, plus l'espacement.
const HAUTEUR_ITEM: f32 = 31.0;

/// Le calque a empiler par-dessus l'application.
///
/// `position` : coin haut-gauche, en coordonnees fenetre. On le **rabat** pour
/// que la boite reste visible — un menu ouvert au bord de l'ecran sortirait
/// sinon a moitie, et ses derniers items seraient inatteignables.
pub fn context_menu<'a, Message: Clone + 'a>(
    position: Point,
    taille_fenetre: iced::Size,
    items: Vec<MenuItem<Message>>,
    fermer: Message,
) -> Element<'a, Message> {
    let hauteur = items.iter().map(|i| if i.is_separator() { HAUTEUR_SEPARATEUR } else { HAUTEUR_ITEM }).sum();
    let icones = colonne_icones(&items);
    let boutons: Vec<Element<'a, Message>> =
        items.iter().map(|item| if item.is_separator() { trait_separateur() } else { item_button(item, icones, [7, 16]) }).collect();
    // Sans icones, les entrees sans tabulation n'elargissent pas la boite (comme avant).
    let texte = items.iter().filter(|i| (icones || i.label.contains('\t')) && !i.is_separator()).map(|i| largeur_texte(&i.label)).fold(0.0, f32::max);
    poser(position, taille_fenetre, boutons, hauteur, largeur_boite(texte, 32.0 + if icones { COTE_ICONE + ECART_ICONE } else { 0.0 }), fermer, None)
}

/// La boite des `lignes` (hauteur totale `hauteur`, sans les marges ; large
/// de `largeur`) posee
/// en `position`, rabattue dans la fenetre, et le fond qui ferme. Partage avec
/// le menu contextuel des ecrans (`Window::add_context_menu`).
pub(crate) fn poser<'a, Message: Clone + 'a>(
    position: Point,
    taille_fenetre: iced::Size,
    lignes: Vec<Element<'a, Message>>,
    hauteur: f32,
    largeur: f32,
    fermer: Message,
    // Un clic dans la boite hors des entrees actives (grisee, separateur,
    // marge) : ce message, au lieu de fermer. `None` : il ferme.
    rien: Option<Message>,
) -> Element<'a, Message> {
    let hauteur = 8.0 + hauteur;
    let x = position.x.min((taille_fenetre.width - largeur - 4.0).max(0.0)).max(0.0);
    let y = position.y.min((taille_fenetre.height - hauteur - 4.0).max(0.0)).max(0.0);

    let boite = container(column(lignes).padding(4))
        .width(largeur)
        .style(|_| Style {
            background: Some(MENU_BG.into()),
            border: Border {
                color: BORDER,
                width: 1.0,
                radius: 4.0.into(),
            },
            ..Default::default()
        });

    let boite: Element<'a, Message> = match rien {
        Some(rien) => mouse_area(boite).on_press(rien.clone()).on_right_press(rien).into(),
        None => boite.into(),
    };
    let positionne = container(boite).padding(Padding {
        top: y,
        left: x,
        right: 0.0,
        bottom: 0.0,
    });

    // Cliquer n'importe ou ailleurs ferme le menu — au clic gauche comme au
    // droit : rouvrir ailleurs est le geste le plus frequent.
    let fond = mouse_area(container(Space::new().width(0).height(0)).width(Length::Fill).height(Length::Fill))
        .on_press(fermer.clone())
        .on_right_press(fermer);

    iced::widget::stack![fond, positionne].into()
}
