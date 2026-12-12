//! `ArbreRayons` : l'arbre de boites d'un maillage pour les rayons du
//! processeur (designer, survol, molette, lettres des axes), en coordonnees
//! du maillage : le deplacer ne le refait pas.
//!
//! Pas le `Bvh` du lancer de rayons : pour des millions de triangles, seule la
//! place compte ici (quelques rayons par image). Les triangles sont tries le
//! long d'une courbe de Morton, puis groupes par 8, et les groupes par 8 ; les
//! noeuds n'ont pas de liens, leur rang suffit. Environ 7,5 octets par triangle.

#[cfg(feature = "view3d")]
use glam::Vec3;

#[cfg(feature = "view3d")]
import { Geometrie, View3d } from "./View3d.rsc";

/// Les triangles d'une feuille, et les enfants d'un noeud.
#[cfg(feature = "view3d")]
const LARGEUR: usize = 8;

/// Une boite : le coin bas, le coin haut.
#[cfg(feature = "view3d")]
type Boite = [[f32; 3]; 2];

#[cfg(feature = "view3d")]
#[derive(Debug)]
pub(crate) class ArbreRayons {
    /// Les triangles, dans l'ordre des feuilles.
    ordre: Vec<u32>,
    /// Les feuilles, puis chaque etage au-dessus, jusqu'a une seule boite.
    etages: Vec<Vec<Boite>>,
    /// Chaque boite est elargie d'autant : l'arrondi du test d'un triangle
    /// peut toucher un peu a cote.
    marge: f32,

    pub(crate) fn construire(g: &Geometrie) -> Self {
        // Un triangle sans place (NaN, infini) ne se touche pas : il n'a pas de rang.
        let coins = |t: u32| -> Option<[Vec3; 3]> {
            let c = Self::triangle(g, t as usize);
            c.iter().all(|p| p.is_finite()).then_some(c)
        };
        let n = (g.indices.len() / 3) as u32;
        let (mut bas, mut haut) = (Vec3::MAX, Vec3::MIN);
        for [a, b, c] in (0..n).filter_map(coins) {
            let m = (a + b + c) / 3.0;
            (bas, haut) = (bas.min(m), haut.max(m));
        }
        let echelle = 1023.0 / (haut - bas).max(Vec3::splat(1e-30));
        // Le code de Morton en tete, le triangle ensuite.
        let mut cles: Vec<u64> = (0..n)
            .filter_map(|t| {
                let [a, b, c] = coins(t)?;
                let p = ((a + b + c) / 3.0 - bas) * echelle;
                let code = Self::ecarter(p.x as u32) | Self::ecarter(p.y as u32) << 1 | Self::ecarter(p.z as u32) << 2;
                Some(u64::from(code) << 32 | u64::from(t))
            })
            .collect();
        cles.sort_unstable();
        let ordre: Vec<u32> = cles.iter().map(|&c| c as u32).collect();
        drop(cles);
        let mut etages: Vec<Vec<Boite>> = vec![
            ordre.chunks(LARGEUR).map(|f| Self::englober(f.iter().flat_map(|&t| Self::triangle(g, t as usize)).map(|p| [p.into(); 2]))).collect(),
        ];
        while let Some(dernier) = etages.last()
            && dernier.len() > 1
        {
            let dessus = dernier.chunks(LARGEUR).map(|f| Self::englober(f.iter().copied())).collect();
            etages.push(dessus);
        }
        ArbreRayons { ordre, etages, marge: (g.max - g.min).max_element() * 1e-4 + 1e-6 }
    }

    pub(crate) fn triangle(g: &Geometrie, t: usize) -> [Vec3; 3] {
        std::array::from_fn(|k| Vec3::from(g.positions[g.indices[3 * t + k] as usize]))
    }

    /// Les 10 bits de `x`, deux zeros entre chacun.
    fn ecarter(x: u32) -> u32 {
        let x = x.min(1023);
        let x = (x | x << 16) & 0x0300_00ff;
        let x = (x | x << 8) & 0x0300_f00f;
        let x = (x | x << 4) & 0x030c_30c3;
        (x | x << 2) & 0x0924_9249
    }

    fn englober(boites: impl Iterator<Item = Boite>) -> Boite {
        let (mut bas, mut haut) = (Vec3::MAX, Vec3::MIN);
        for [a, b] in boites {
            (bas, haut) = (bas.min(a.into()), haut.max(b.into()));
        }
        [bas.into(), haut.into()]
    }

    /// La distance a laquelle le rayon entre dans la boite elargie.
    fn entree(&self, [bas, haut]: &Boite, o: Vec3, d: Vec3) -> Option<f32> {
        let (mut t0, mut t1) = (0.0f32, f32::MAX);
        for k in 0..3 {
            let (a, b) = (bas[k] - self.marge, haut[k] + self.marge);
            if d[k].abs() < 1e-12 {
                if o[k] < a || o[k] > b {
                    return None;
                }
            } else {
                let (a, b) = ((a - o[k]) / d[k], (b - o[k]) / d[k]);
                t0 = t0.max(a.min(b));
                t1 = t1.min(a.max(b));
            }
        }
        (t1 >= t0).then_some(t0)
    }

    /// Le triangle le plus proche a moins de `borne` et que `garder` retient
    /// (sa distance) ; a egalite, le premier du maillage, comme un parcours
    /// de tous les triangles.
    pub(crate) fn plus_proche(&self, g: &Geometrie, o: Vec3, d: Vec3, borne: f32, garder: impl Fn(f32) -> bool) -> Option<(usize, f32)> {
        let mut meilleur: Option<(usize, f32)> = None;
        let mut pile = vec![];
        if let Some(racine) = self.etages.last().and_then(|e| e.first())
            && let Some(t) = self.entree(racine, o, d)
        {
            pile.push((self.etages.len() - 1, 0usize, t));
        }
        while let Some((etage, rang, t)) = pile.pop() {
            // Plus loin que le meilleur ; a egalite, un triangle d'avant peut s'y trouver.
            if t > meilleur.map_or(borne, |(_, s)| s) {
                continue;
            }
            let debut = rang * LARGEUR;
            if etage == 0 {
                for &t in &self.ordre[debut..(debut + LARGEUR).min(self.ordre.len())] {
                    let t = t as usize;
                    let [a, b, c] = Self::triangle(g, t);
                    let Some(s) = View3d::touche_triangle(o, d, a, b, c) else { continue };
                    let mieux = meilleur.map_or(s < borne, |(u, r)| s < r || (s == r && t < u));
                    if mieux && garder(s) {
                        meilleur = Some((t, s));
                    }
                }
                continue;
            }
            let enfants = &self.etages[etage - 1];
            let premier = pile.len();
            for (k, boite) in enfants.iter().enumerate().skip(debut).take(LARGEUR) {
                if let Some(t) = self.entree(boite, o, d) {
                    pile.push((etage - 1, k, t));
                }
            }
            // Le plus proche au sommet de la pile : le premier visite.
            pile[premier..].sort_unstable_by(|a, b| b.2.total_cmp(&a.2));
        }
        meilleur
    }
}
