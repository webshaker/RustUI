//! `VuePosee` : une vue 3D ou 2D d'un panneau, en attente de ce que
//! `Panel::add_overlay` y pose ; changee en widget a la fin du remplissage.

#[cfg(any(feature = "view3d", feature = "view2d"))]
use iced::{Element, Vector};

#[cfg(any(feature = "view3d", feature = "view2d"))]
import { Msg, Panel } from "./Panel.rsc";
#[cfg(any(feature = "view3d", feature = "view2d"))]
import { Corner } from "./Corner.rsc";
#[cfg(any(feature = "view3d", feature = "view2d"))]
import { Habillage } from "./Habillage.rsc";

#[cfg(any(feature = "view3d", feature = "view2d"))]
pub(crate) class VuePosee<'a, D> {
    vue: Element<'a, Msg>,
    icones: Option<Element<'a, Msg>>,
    reserves: [Vector; 4],
    /// Ce qui est pose dans chaque coin, dans l'ordre de `Corner`.
    coins: [Option<Panel<'a, D>>; 4],

    /// `icones` : celles du coin haut droit de la vue ; `reserves` : la place
    /// que la vue prend deja dans chaque coin.
    pub(crate) fn new(vue: Element<'a, Msg>, icones: Option<Element<'a, Msg>>, reserves: [Vector; 4]) -> Self {
        VuePosee { vue, icones, reserves, coins: [None, None, None, None] }
    }

    /// Le panneau de ce coin (cree au premier appel).
    pub(crate) fn coin(&mut self, corner: Corner, nouveau: impl FnOnce() -> Panel<'a, D>) -> &mut Panel<'a, D> {
        self.coins[corner as usize].get_or_insert_with(nouveau)
    }

    /// Les panneaux poses dans les coins, dans l'ordre de `Corner`.
    pub(crate) fn coins_poses(&self) -> impl Iterator<Item = &Panel<'a, D>> {
        self.coins.iter().flatten()
    }

    pub(crate) fn view(self) -> Element<'a, Msg> {
        let mut rang = 0;
        let coins = self.coins.map(|p| {
            let a_droite = rang % 2 == 1;
            rang += 1;
            p.and_then(|p| p.into_pose(a_droite))
        });
        Habillage::new(self.vue, self.icones, coins, self.reserves).into()
    }
}
