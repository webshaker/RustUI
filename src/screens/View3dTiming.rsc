//! Le temps d'une View3d dans un rapport de temps (`Timing::views3d`).

use std::time::Duration;

/// Une View3d dessinee pendant la mesure (temps additionnes sur les images).
#[derive(Debug, Clone, Default, PartialEq)]
pub class View3dTiming {
    /// Son style de rendu a la derniere image (`Shaded`, `RayTraced`...).
    pub style: String,
    /// Temps CPU de preparation (`prepare` : maillages, matrices, lancer de
    /// rayons), sur toutes les images.
    pub prepare: Duration,
    /// Temps CPU d'encodage de ses passes, sur toutes les images.
    pub render: Duration,
    /// Triangles dessines a la derniere image (ombres comprises).
    pub triangles: u64,
    /// Les preparations de pieces en cours hors du fil de l'interface, au plus.
    pub pending_preparations: u32,
    /// Lancer de rayons : echantillons par pixel accumules a la derniere image.
    pub raytrace_samples: u32,
}
