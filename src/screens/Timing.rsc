//! Le rapport de temps de l'interface (`Window::on_timing`), ce qui l'a
//! lance et ses etapes. La mesure elle-meme : `chrono.rsc`.

use std::fmt;
use std::time::Duration;

import { View3dTiming } from "./View3dTiming.rsc";

/// Ce qui a lance la mesure.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TimingKind {
    /// Une entree ponctuelle (clic, touche) ou un message sans entree
    /// (minuterie, dialogue de fichier) : jusqu'a la premiere image qui suit
    /// son action.
    Event,
    /// Un mouvement continu : glisser (bouton tenu), suite de crans de
    /// molette (moins de 300 ms entre deux). Un seul rapport pour tout le
    /// geste, a sa fin.
    Gesture,
    /// Une image sans entree ni message : redessin demande par un widget
    /// (survol, lancer de rayons qui s'accumule, pieces preparees qui
    /// arrivent).
    Frame,
}

/// Une etape du traitement.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Stage {
    /// Les actions de l'application (les closures appelees, `around_actions` compris).
    Update,
    /// La construction de la vue (les remplissages des panneaux).
    View,
    /// La mise en page de l'arbre des widgets.
    Layout,
    /// Le dessin de l'arbre des widgets (enregistrement des primitives).
    Draw,
    /// La preparation des View3d (envoi des maillages et des matrices, lancer de rayons).
    Prepare3d,
    /// L'encodage des passes des View3d.
    Render3d,
    /// Le reste : attente de la carte graphique et de la presentation,
    /// systeme, temps entre deux evenements pendant un geste.
    Other,
}

impl fmt::Display for Stage {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Stage::Update => "action",
            Stage::View => "vue",
            Stage::Layout => "mise en page",
            Stage::Draw => "dessin",
            Stage::Prepare3d => "preparation 3D",
            Stage::Render3d => "encodage 3D",
            Stage::Other => "reste (GPU, presentation, attente)",
        })
    }
}

/// Le rapport de temps d'une entree, d'un geste ou d'une image
/// (`Window::on_timing`). Les temps d'etape sont additionnes sur toutes les
/// images de la mesure.
#[derive(Debug, Clone, PartialEq)]
pub class Timing {
    pub kind: TimingKind,
    /// L'entree : « clic gauche », « touche F5 », « glisser milieu »,
    /// « molette » ; sans entree : « minuterie », « fichier », « message »,
    /// « redessin ».
    pub input: String,
    /// Ce que l'action visait, si connu : « bouton « Ouvrir » », « menu
    /// « Enregistrer » », « onglet « a.bool3d » », « vue 3D »...
    pub target: Option<String>,
    /// De la premiere entree (ou du debut du travail) a la derniere image.
    pub duration: Duration,
    /// De l'entree qui a lance l'action (ou de la premiere entree) a la
    /// premiere image qui suit ; `None` sans entree ou sans image.
    pub latency: Option<Duration>,
    /// Les images dessinees.
    pub frames: u32,
    /// `duration / frames`.
    pub mean_frame: Duration,
    /// Le plus long intervalle entre deux images (la premiere : depuis le debut).
    pub worst_frame: Duration,
    pub update: Duration,
    pub view: Duration,
    pub layout: Duration,
    pub draw: Duration,
    /// Chaque View3d dessinee, dans l'ordre de son premier dessin.
    pub views3d: Vec<View3dTiming>,

    /// Le temps d'une etape (`Other` : `duration` moins les etapes mesurees).
    pub fn stage(&self, s: Stage) -> Duration {
        let somme = |f: fn(&View3dTiming) -> Duration| self.views3d.iter().map(f).sum::<Duration>();
        match s {
            Stage::Update => self.update,
            Stage::View => self.view,
            Stage::Layout => self.layout,
            Stage::Draw => self.draw,
            Stage::Prepare3d => somme(|v| v.prepare),
            Stage::Render3d => somme(|v| v.render),
            Stage::Other => {
                let mesure: Duration = [Stage::Update, Stage::View, Stage::Layout, Stage::Draw, Stage::Prepare3d, Stage::Render3d].iter().map(|s| self.stage(*s)).sum();
                self.duration.saturating_sub(mesure)
            }
        }
    }

    /// L'etape la plus longue.
    pub fn dominant(&self) -> Stage {
        const TOUTES: [Stage; 7] = [Stage::Update, Stage::View, Stage::Layout, Stage::Draw, Stage::Prepare3d, Stage::Render3d, Stage::Other];
        TOUTES.into_iter().max_by_key(|s| self.stage(*s)).unwrap_or(Stage::Other)
    }

    /// Une ligne de journal : « clic gauche sur bouton « Ouvrir » : 182.0 ms,
    /// latence 35.2 ms, 2 images (moy. 91.0, pire 120.3 ms) ; action 20.1,
    /// vue 5.0, ... ; domine : preparation 3D ».
    impl fmt::Display {
        fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
            let ms = |d: Duration| d.as_secs_f64() * 1000.0;
            write!(f, "{}", self.input)?;
            if let Some(c) = &self.target {
                write!(f, " sur {c}")?;
            }
            write!(f, " : {:.1} ms", ms(self.duration))?;
            if let Some(l) = self.latency {
                write!(f, ", latence {:.1} ms", ms(l))?;
            }
            write!(f, ", {} image{}", self.frames, if self.frames > 1 { "s" } else { "" })?;
            if self.frames > 1 {
                write!(f, " (moy. {:.1}, pire {:.1} ms)", ms(self.mean_frame), ms(self.worst_frame))?;
            }
            write!(f, " ; action {:.1}, vue {:.1}, mise en page {:.1}, dessin {:.1}", ms(self.update), ms(self.view), ms(self.layout), ms(self.draw))?;
            for v in &self.views3d {
                write!(f, " ; 3D {} : preparation {:.1}, encodage {:.1}, {} triangles", v.style, ms(v.prepare), ms(v.render), v.triangles)?;
                if v.pending_preparations > 0 {
                    write!(f, ", {} preparations en cours", v.pending_preparations)?;
                }
                if v.raytrace_samples > 0 {
                    write!(f, ", {} echantillons", v.raytrace_samples)?;
                }
            }
            write!(f, " ; reste {:.1} ; domine : {}", ms(self.stage(Stage::Other)), self.dominant())
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn etape_dominante() {
        let mut t = Timing {
            kind: TimingKind::Event, input: "x".into(), target: None, duration: Duration::from_millis(100), latency: None, frames: 1,
            mean_frame: Duration::ZERO, worst_frame: Duration::ZERO, update: Duration::from_millis(10), view: Duration::from_millis(5),
            layout: Duration::ZERO, draw: Duration::ZERO, views3d: vec![View3dTiming { prepare: Duration::from_millis(60), ..Default::default() }],
        };
        assert_eq!((t.dominant(), t.stage(Stage::Other)), (Stage::Prepare3d, Duration::from_millis(25)));
        t.views3d.clear();
        assert_eq!(t.dominant(), Stage::Other);
    }
}
