//! La lentille des rendus traces (`RayTraced`, `RayTracedRt`) : la profondeur
//! de champ (`View3d::set_lens`).

/// Une lentille mince : net a `focus_distance`, de plus en plus flou devant
/// et derriere. Un point a la distance `d` s'etale, sur le plan de mise au
/// point, en un disque de rayon `radius * |focus_distance - d| / d`.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq)]
pub class Lens {
    /// Le rayon de l'ouverture, en unites de la scene (0 : tout est net). Un
    /// objectif de focale f ouvert a f/N : f / (2 N).
    pub radius: f32,
    /// La distance de mise au point, de l'oeil (`Camera::eye`) le long du
    /// regard. `Camera::distance` : net au point vise.
    pub focus_distance: f32,
}
