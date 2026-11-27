//! Passage de la forme 0.13 de `canvas::Program::update` et `shader::Program::update`
//! (statut, message) a celle d'iced 0.14 (`Option<Action>`), pour les programmes
//! internes dont la logique n'a pas a changer.

#[cfg(any(feature = "canvas", feature = "view3d"))]
use iced::event;
#[cfg(any(feature = "canvas", feature = "view3d"))]
use iced::widget::Action;

/// `(Captured, Some(m))` : publie et capture ; `(Ignored, Some(m))` : publie
/// sans capturer ; `(Captured, None)` : capture seulement ; sinon rien.
#[cfg(any(feature = "canvas", feature = "view3d"))]
pub(crate) fn action<M>(statut: event::Status, message: Option<M>) -> Option<Action<M>> {
    let capture = statut == event::Status::Captured;
    match (message, capture) {
        (Some(m), true) => Some(Action::publish(m).and_capture()),
        (Some(m), false) => Some(Action::publish(m)),
        (None, true) => Some(Action::capture()),
        (None, false) => None,
    }
}
