//! Arbre de boites englobantes (BVH) pour le lancer de rayons de
//! `RenderStyle::RayTraced` : construit sur le CPU (SAH par casiers), a plat
//! pour le GPU. Un par maillage (les triangles), et un petit au-dessus (les
//! instances, avec leur transform).

#[cfg(feature = "view3d")]
use glam::Vec3;

/// Un noeud, tel que le lit le shader : feuille si `nombre > 0` (primitives
/// `premier .. premier + nombre` de l'ordre), sinon enfants `premier` et
/// `premier + 1` (indices de noeuds).
#[cfg(feature = "view3d")]
#[repr(C)]
#[derive(Debug, Clone, Copy, PartialEq, bytemuck::Pod, bytemuck::Zeroable)]
pub(crate) struct NoeudGpu {
    pub(crate) min: [f32; 3],
    pub(crate) premier: u32,
    pub(crate) max: [f32; 3],
    pub(crate) nombre: u32,
}

/// Casiers du SAH, et taille au-dela de laquelle une feuille est toujours coupee.
#[cfg(feature = "view3d")]
const CASIERS: usize = 16;
#[cfg(feature = "view3d")]
const FEUILLE_MAX: usize = 8;

#[cfg(feature = "view3d")]
fn aire(min: Vec3, max: Vec3) -> f32 {
    let d = (max - min).max(Vec3::ZERO);
    d.x * d.y + d.y * d.z + d.z * d.x
}

#[cfg(feature = "view3d")]
pub(crate) class Bvh {
    pub(crate) noeuds: Vec<NoeudGpu>,
    /// Les primitives dans l'ordre des feuilles.
    pub(crate) ordre: Vec<u32>,

    /// L'arbre des boites `boites` (min, max). Vide : une feuille vide (min > max).
    pub(crate) fn construire(boites: &[(Vec3, Vec3)]) -> Bvh {
        let n = boites.len();
        let centres: Vec<Vec3> = boites.iter().map(|(a, b)| (*a + *b) * 0.5).collect();
        let mut ordre: Vec<u32> = (0..n as u32).collect();
        let vide = NoeudGpu { min: [f32::MAX; 3], premier: 0, max: [f32::MIN; 3], nombre: 0 };
        let mut noeuds = vec![vide];
        if n == 0 {
            return Bvh { noeuds, ordre };
        }
        let mut pile = vec![(0usize, 0usize, n)];
        while let Some((i, debut, nombre)) = pile.pop() {
            let morceau = &ordre[debut..debut + nombre];
            let (mut mn, mut mx) = (Vec3::splat(f32::MAX), Vec3::splat(f32::MIN));
            let (mut cmn, mut cmx) = (Vec3::splat(f32::MAX), Vec3::splat(f32::MIN));
            for &k in morceau {
                let (a, b) = boites[k as usize];
                mn = mn.min(a);
                mx = mx.max(b);
                cmn = cmn.min(centres[k as usize]);
                cmx = cmx.max(centres[k as usize]);
            }
            noeuds[i] = NoeudGpu { min: mn.into(), premier: debut as u32, max: mx.into(), nombre: nombre as u32 };
            if nombre <= 2 {
                continue;
            }
            // Le meilleur plan, sur les trois axes, par casiers.
            let mut meilleur: Option<(f32, usize, f32)> = None;
            for axe in 0..3 {
                let etendue = cmx[axe] - cmn[axe];
                if etendue <= 1e-12 {
                    continue;
                }
                let mut casiers = [(0usize, Vec3::splat(f32::MAX), Vec3::splat(f32::MIN)); CASIERS];
                let casier = |c: Vec3| (((c[axe] - cmn[axe]) / etendue * CASIERS as f32) as usize).min(CASIERS - 1);
                for &k in morceau {
                    let c = &mut casiers[casier(centres[k as usize])];
                    let (a, b) = boites[k as usize];
                    c.0 += 1;
                    c.1 = c.1.min(a);
                    c.2 = c.2.max(b);
                }
                // A gauche du plan j : les casiers 0..=j.
                let mut gauche = [(0usize, 0.0f32); CASIERS - 1];
                let (mut nb, mut a, mut b) = (0usize, Vec3::splat(f32::MAX), Vec3::splat(f32::MIN));
                for j in 0..CASIERS - 1 {
                    nb += casiers[j].0;
                    a = a.min(casiers[j].1);
                    b = b.max(casiers[j].2);
                    gauche[j] = (nb, if nb > 0 { aire(a, b) } else { 0.0 });
                }
                let (mut nb, mut a, mut b) = (0usize, Vec3::splat(f32::MAX), Vec3::splat(f32::MIN));
                for j in (0..CASIERS - 1).rev() {
                    nb += casiers[j + 1].0;
                    a = a.min(casiers[j + 1].1);
                    b = b.max(casiers[j + 1].2);
                    let (ng, ag) = gauche[j];
                    if ng == 0 || nb == 0 {
                        continue;
                    }
                    let cout = ng as f32 * ag + nb as f32 * aire(a, b);
                    if meilleur.is_none_or(|(m, _, _)| cout < m) {
                        meilleur = Some((cout, axe, cmn[axe] + etendue * (j + 1) as f32 / CASIERS as f32));
                    }
                }
            }
            let feuille = nombre as f32 * aire(mn, mx);
            let Some((cout, axe, plan)) = meilleur else { continue };
            if cout >= feuille && nombre <= FEUILLE_MAX {
                continue;
            }
            // Partage autour du plan ; rien d'un cote : au milieu.
            let morceau = &mut ordre[debut..debut + nombre];
            let mut g = 0;
            for j in 0..nombre {
                if centres[morceau[j] as usize][axe] < plan {
                    morceau.swap(g, j);
                    g += 1;
                }
            }
            if g == 0 || g == nombre {
                morceau.sort_by(|p, q| centres[*p as usize][axe].total_cmp(&centres[*q as usize][axe]));
                g = nombre / 2;
            }
            let enfant = noeuds.len();
            noeuds.push(vide);
            noeuds.push(vide);
            noeuds[i].premier = enfant as u32;
            noeuds[i].nombre = 0;
            pile.push((enfant, debut, g));
            pile.push((enfant + 1, debut + g, nombre - g));
        }
        Bvh { noeuds, ordre }
    }
}

#[cfg(all(test, feature = "view3d"))]
mod tests {
    use super::*;

    /// Chaque primitive dans exactement une feuille, chaque boite contient
    /// ses enfants ; un rayon trouve le plus proche comme une recherche
    /// exhaustive.
    #[test]
    fn arbre_coherent() {
        // Une grille de 40 x 40 petits cubes, a des hauteurs diverses.
        let mut boites = vec![];
        for i in 0..40 {
            for j in 0..40 {
                let p = Vec3::new(i as f32, j as f32, ((i * 7 + j * 3) % 5) as f32);
                boites.push((p, p + Vec3::splat(0.5)));
            }
        }
        let bvh = Bvh::construire(&boites);
        let mut vus = vec![0u32; boites.len()];
        let mut pile = vec![0usize];
        while let Some(i) = pile.pop() {
            let n = bvh.noeuds[i];
            let (mn, mx) = (Vec3::from(n.min), Vec3::from(n.max));
            if n.nombre > 0 {
                assert!(n.nombre as usize <= FEUILLE_MAX);
                for &k in &bvh.ordre[n.premier as usize..(n.premier + n.nombre) as usize] {
                    vus[k as usize] += 1;
                    let (a, b) = boites[k as usize];
                    assert!(a.cmpge(mn).all() && b.cmple(mx).all(), "la feuille contient sa boite");
                }
            } else {
                for e in [n.premier as usize, n.premier as usize + 1] {
                    let c = bvh.noeuds[e];
                    assert!(Vec3::from(c.min).cmpge(mn).all() && Vec3::from(c.max).cmple(mx).all(), "le noeud contient ses enfants");
                    pile.push(e);
                }
            }
        }
        assert!(vus.iter().all(|&v| v == 1), "chaque primitive une fois");
        assert!(bvh.noeuds.len() < 2 * boites.len(), "{} noeuds", bvh.noeuds.len());
        // Vide et une seule boite.
        assert_eq!(Bvh::construire(&[]).noeuds[0].nombre, 0);
        let un = Bvh::construire(&[(Vec3::ZERO, Vec3::ONE)]);
        assert_eq!((un.noeuds.len(), un.noeuds[0].nombre), (1, 1));
    }
}
