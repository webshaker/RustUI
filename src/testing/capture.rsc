//! Outils de test d'interface, sans ouvrir de fenetre (option `testing`) :
//! mise en page d'une vue a une taille donnee, et capture PNG par le moteur
//! logiciel. Pour verifier qu'une vue tient dans la fenetre, ou la regarder.
//!
//! ```ignore
//! let mut vue = app.view();
//! let racine = rust_ui::testing::layout_of(&mut vue, 1280, 800);
//! assert_eq!(racine.size(), rust_ui::Size::new(1280.0, 800.0));
//! rust_ui::testing::capture_png(&mut vue, 1280, 800, "capture.png".as_ref());
//! ```

#[cfg(feature = "testing")]
use iced::advanced::layout::{self, Layout};
#[cfg(feature = "testing")]
use iced::advanced::renderer::Style;
#[cfg(feature = "testing")]
use iced::advanced::widget::Tree;
#[cfg(feature = "testing")]
use iced::{Color, Element, Font, Pixels, Rectangle, Renderer, Size, Theme, mouse};

#[cfg(feature = "testing")]
pub(crate) fn moteur() -> Renderer {
    Renderer::Secondary(iced_tiny_skia::Renderer::new(Font::DEFAULT, Pixels(16.0)))
}

#[cfg(feature = "testing")]
pub(crate) fn disposer<M>(vue: &mut Element<'_, M>, renderer: &Renderer, largeur: u32, hauteur: u32) -> (Tree, layout::Node) {
    let mut arbre = Tree::new(&*vue);
    let taille = Size::new(largeur as f32, hauteur as f32);
    let racine = vue.as_widget_mut().layout(&mut arbre, renderer, &layout::Limits::new(Size::ZERO, taille));
    (arbre, racine)
}

/// La mise en page de `vue` dans une fenetre de `largeur` x `hauteur` pixels.
#[cfg(feature = "testing")]
pub fn layout_of<M>(vue: &mut Element<'_, M>, largeur: u32, hauteur: u32) -> layout::Node {
    disposer(vue, &moteur(), largeur, hauteur).1
}

/// Dessine `vue` (theme sombre, fond `VIEW_BG`) et l'enregistre en PNG.
#[cfg(feature = "testing")]
pub fn capture_png<M>(vue: &mut Element<'_, M>, largeur: u32, hauteur: u32, chemin: &std::path::Path) {
    let pixels = rendre(vue, largeur, hauteur);
    if let Some(dossier) = chemin.parent() {
        std::fs::create_dir_all(dossier).ok();
    }
    pixels.save_png(chemin).expect("ecriture de la capture PNG");
}

/// Dessine `vue` comme `capture_png`, en pixels RGBA.
#[cfg(feature = "testing")]
pub(crate) fn rendre<M>(vue: &mut Element<'_, M>, largeur: u32, hauteur: u32) -> tiny_skia::Pixmap {
    let renderer = moteur();
    let (arbre, racine) = disposer(vue, &renderer, largeur, hauteur);
    rendre_arbre(vue, &arbre, &racine, renderer, mouse::Cursor::Unavailable)
}

/// Comme `rendre`, avec l'etat des widgets (`arbre`, apres des evenements) et le curseur.
#[cfg(feature = "testing")]
pub(crate) fn rendre_arbre<M>(vue: &Element<'_, M>, arbre: &Tree, racine: &layout::Node, mut renderer: Renderer, curseur: mouse::Cursor) -> tiny_skia::Pixmap {
    let taille = racine.size();
    let (largeur, hauteur) = (taille.width as u32, taille.height as u32);
    let zone = Rectangle::with_size(Size::new(largeur as f32, hauteur as f32));
    vue.as_widget().draw(arbre, &mut renderer, &Theme::Dark, &Style { text_color: Color::WHITE }, Layout::new(racine), curseur, &zone);
    let mut pixels = tiny_skia::Pixmap::new(largeur, hauteur).expect("taille de capture non nulle");
    let mut masque = tiny_skia::Mask::new(largeur, hauteur).expect("taille de capture non nulle");
    if let Renderer::Secondary(r) = &mut renderer {
        r.draw(
            &mut pixels.as_mut(),
            &mut masque,
            &iced_graphics::Viewport::with_physical_size(Size::new(largeur, hauteur), 1.0),
            &[zone],
            crate::VIEW_BG,
        );
    }
    // Le moteur logiciel produit du BGRA (pour softbuffer) ; le PNG attend du RGBA.
    for pixel in pixels.data_mut().chunks_exact_mut(4) {
        pixel.swap(0, 2);
    }
    pixels
}

/// Comme `rendre_arbre`, avec par-dessus les calques des widgets (un panneau
/// deroule, une bulle), comme dans la fenetre.
#[cfg(all(test, feature = "testing"))]
pub(crate) fn rendre_avec_calques<M>(vue: &mut Element<'_, M>, arbre: &mut Tree, racine: &layout::Node, curseur: mouse::Cursor) -> tiny_skia::Pixmap {
    use iced::advanced::Renderer as _;
    let mut renderer = moteur();
    let taille = racine.size();
    let zone = Rectangle::with_size(taille);
    let style = Style { text_color: Color::WHITE };
    vue.as_widget().draw(arbre, &mut renderer, &Theme::Dark, &style, Layout::new(racine), curseur, &zone);
    if let Some(mut calque) = vue.as_widget_mut().overlay(arbre, Layout::new(racine), &renderer, &zone, iced::Vector::ZERO) {
        let noeud = calque.as_overlay_mut().layout(&renderer, taille);
        renderer.with_layer(zone, |r| calque.as_overlay().draw(r, &Theme::Dark, &style, Layout::new(&noeud), curseur));
    }
    let (largeur, hauteur) = (taille.width as u32, taille.height as u32);
    let mut pixels = tiny_skia::Pixmap::new(largeur, hauteur).expect("taille de capture non nulle");
    let mut masque = tiny_skia::Mask::new(largeur, hauteur).expect("taille de capture non nulle");
    if let Renderer::Secondary(r) = &mut renderer {
        r.draw(&mut pixels.as_mut(), &mut masque, &iced_graphics::Viewport::with_physical_size(Size::new(largeur, hauteur), 1.0), &[zone], crate::VIEW_BG);
    }
    for pixel in pixels.data_mut().chunks_exact_mut(4) {
        pixel.swap(0, 2);
    }
    pixels
}
