//! La surbrillance par identifiants de triangles (`View3d::set_id_highlight`) :
//! l'ensemble des identifiants choisis, et les aretes de la partie choisie
//! d'un maillage (ses aretes vives et son contour), comme celles d'une copie
//! de ces seuls triangles, sans la faire.

#[cfg(feature = "view3d")]
use std::collections::{BTreeSet, HashMap, HashSet};

#[cfg(feature = "view3d")]
use glam::Vec3;

#[cfg(feature = "view3d")]
use super::{MeshId, Style};
#[cfg(feature = "view3d")]
use super::Geometrie;

/// Au-dela de cet identifiant, l'ensemble est une table (sinon un tableau de bits).
#[cfg(feature = "view3d")]
const MAX_BITS: u32 = 1 << 26;

/// Des identifiants : un tableau de bits, ou une table s'ils sont tres grands.
#[cfg(feature = "view3d")]
#[derive(Debug)]
pub(crate) enum Ensemble {
    Bits(Vec<u64>),
    Table(HashSet<u32>),
}

#[cfg(feature = "view3d")]
impl Ensemble {
    pub(crate) fn de(ids: &[u32]) -> Self {
        let max = ids.iter().copied().max().unwrap_or(0);
        if max >= MAX_BITS {
            return Ensemble::Table(ids.iter().copied().collect());
        }
        let mut bits = vec![0u64; max as usize / 64 + 1];
        for &i in ids {
            bits[i as usize / 64] |= 1 << (i % 64);
        }
        Ensemble::Bits(bits)
    }

    pub(crate) fn contient(&self, id: u32) -> bool {
        match self {
            Ensemble::Bits(b) => b.get(id as usize / 64).is_some_and(|m| m & (1 << (id % 64)) != 0),
            Ensemble::Table(t) => t.contains(&id),
        }
    }
}

/// Ce que la vue surligne par identifiants, et son aspect.
#[cfg(feature = "view3d")]
#[derive(Debug)]
pub(crate) struct Surbrillance {
    pub(crate) maillages: BTreeSet<MeshId>,
    pub(crate) ensemble: Ensemble,
    pub(crate) couleur: [f32; 4],
    pub(crate) style: Style,
    pub(crate) aretes: bool,
    pub(crate) surbrillance: bool,
    /// Change a chaque `set_id_highlight`.
    pub(crate) version: u64,
}

/// Une arete (sommets soudes par position) et ses deux premieres faces.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy)]
pub(crate) struct Voisinage {
    /// Ses deux bouts (indices de sommets du maillage).
    pub(crate) a: u32,
    pub(crate) b: u32,
    /// Ses deux premieres faces (`u32::MAX` : pas de seconde).
    pub(crate) faces: [u32; 2],
    /// Le nombre de faces qui la partagent.
    pub(crate) nombre: u32,
    /// Vive entre ses deux premieres faces (plus de 30 degres).
    pub(crate) vive: bool,
    /// Ses deux premieres faces dans le meme plan (fil de fer polygonal).
    pub(crate) plate: bool,
}

/// Les aretes d'un maillage et leurs faces : le travail long (une fois par
/// geometrie), hors du fil de l'interface.
#[cfg(feature = "view3d")]
pub(crate) fn voisinages(g: &Geometrie, coplanaires: f32) -> Vec<Voisinage> {
    let mut soudure: HashMap<[u32; 3], u32> = HashMap::with_capacity(g.positions.len());
    let canonique: Vec<u32> = g.positions.iter().enumerate().map(|(i, p)| *soudure.entry(p.map(|v| (v + 0.0).to_bits())).or_insert(i as u32)).collect();
    drop(soudure);
    let point = |i: u32| Vec3::from(g.positions[i as usize]);
    // La normale de chaque triangle (zero s'il est degenere), comme le fil de fer.
    let normales: Vec<Vec3> = g
        .indices
        .chunks_exact(3)
        .map(|tri| {
            let [pa, pb, pc] = [tri[0], tri[1], tri[2]].map(point);
            let n = (pb - pa).cross(pc - pa);
            let cote = (pb - pa).length_squared().max((pc - pb).length_squared()).max((pa - pc).length_squared());
            if n.length_squared() <= 1e-14 * cote * cote { Vec3::ZERO } else { n.normalize() }
        })
        .collect();
    // (arete soudee, triangle), triees par arete.
    let mut cotes: Vec<(u64, u32)> = Vec::with_capacity(g.indices.len());
    for (t, tri) in g.indices.chunks_exact(3).enumerate() {
        let [a, b, c] = [tri[0], tri[1], tri[2]].map(|i| canonique[i as usize]);
        for (u, v) in [(a, b), (b, c), (c, a)] {
            if u != v {
                cotes.push(((u64::from(u.min(v)) << 32) | u64::from(u.max(v)), t as u32));
            }
        }
    }
    drop(canonique);
    cotes.sort_unstable();
    let mut sortie = Vec::with_capacity(cotes.len() / 2 + 1);
    let mut debut = 0;
    while debut < cotes.len() {
        let mut fin = debut + 1;
        while fin < cotes.len() && cotes[fin].0 == cotes[debut].0 {
            fin += 1;
        }
        let (cle, t0) = cotes[debut];
        let t1 = if fin - debut >= 2 { cotes[debut + 1].1 } else { u32::MAX };
        let (n0, n1) = (normales[t0 as usize], if t1 == u32::MAX { Vec3::ZERO } else { normales[t1 as usize] });
        sortie.push(Voisinage {
            a: (cle >> 32) as u32,
            b: cle as u32,
            faces: [t0, t1],
            nombre: (fin - debut) as u32,
            // Comme `Aretes::calculer` (normales non nulles seulement la).
            vive: t1 != u32::MAX && n0.dot(n1) < 0.866,
            plate: t1 != u32::MAX && (n0 == Vec3::ZERO || n1 == Vec3::ZERO || n0.dot(n1) > coplanaires),
        });
        debut = fin;
    }
    sortie
}

/// Ce que rend `aretes_choisies`.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, Copy, PartialEq)]
pub(crate) enum Genre {
    /// Les aretes vives de la copie (bord de la partie compris).
    Vives,
    /// Les vives en tete, puis toutes les autres (`Style::Wire`).
    Toutes,
    /// Les cotes du fil de fer polygonal de la copie.
    Fil,
}

/// Les aretes de la partie choisie (deux indices de sommets par segment),
/// celles d'une copie de ces seuls triangles, et le nombre d'indices des
/// vives (en tete).
#[cfg(feature = "view3d")]
pub(crate) fn aretes_choisies(voisins: &[Voisinage], choisi: impl Fn(u32) -> bool, genre: Genre) -> (Vec<u32>, usize) {
    let (mut vives, mut autres) = (vec![], vec![]);
    for v in voisins {
        let [t0, t1] = v.faces;
        let s = u32::from(choisi(t0)) + u32::from(t1 != u32::MAX && choisi(t1));
        if s == 0 {
            continue;
        }
        // Dans la copie, l'arete a `s` faces (au plus deux comptees).
        let seule = s == 1 || v.nombre > 2;
        let garder = if genre == Genre::Fil { seule || !v.plate } else { seule || v.vive };
        if garder {
            vives.extend_from_slice(&[v.a, v.b]);
        } else if genre == Genre::Toutes {
            autres.extend_from_slice(&[v.a, v.b]);
        }
    }
    let n = vives.len();
    vives.extend(autres);
    (vives, n)
}

#[cfg(all(test, feature = "view3d"))]
mod tests {
    use super::*;

    #[test]
    fn ensemble_de_bits_et_table() {
        let e = Ensemble::de(&[3, 64, 200_000]);
        assert!(matches!(e, Ensemble::Bits(_)));
        assert!(e.contient(3) && e.contient(64) && e.contient(200_000));
        assert!(!e.contient(4) && !e.contient(63) && !e.contient(1 << 30));
        let t = Ensemble::de(&[1, u32::MAX]);
        assert!(matches!(t, Ensemble::Table(_)));
        assert!(t.contient(u32::MAX) && t.contient(1) && !t.contient(2));
        assert!(!Ensemble::de(&[]).contient(0));
    }

    /// Deux carres cote a cote dans le plan (quatre triangles), plies au
    /// milieu : choisir le premier carre donne son contour (bord + pli),
    /// sans sa diagonale.
    #[test]
    fn contour_de_la_partie_choisie() {
        let positions = vec![[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [1.0, 1.0, 0.0], [0.0, 1.0, 0.0], [2.0, 0.0, 1.0], [2.0, 1.0, 1.0]];
        let indices = vec![0, 1, 2, 0, 2, 3, 1, 4, 5, 1, 5, 2];
        let mut vue = super::super::View3d::new();
        let id = vue.add_mesh(super::super::MeshData { positions, indices, ..Default::default() });
        let g = vue.maillages[&id].geometrie.clone();
        let v = voisinages(&g, 1.0 - 1e-5);
        assert_eq!(v.len(), 9, "4 + 4 bords, 1 diagonale x 2, 1 pli");
        let premier = |t: u32| t < 2;
        let (aretes, vives) = aretes_choisies(&v, premier, Genre::Toutes);
        let mut cotes: Vec<(u32, u32)> = aretes[..vives].chunks(2).map(|s| (s[0].min(s[1]), s[0].max(s[1]))).collect();
        cotes.sort();
        assert_eq!(cotes, vec![(0, 1), (0, 3), (1, 2), (2, 3)]);
        assert_eq!(aretes.len() - vives, 2, "la diagonale, parmi les autres");
        let (fil, _) = aretes_choisies(&v, premier, Genre::Fil);
        assert_eq!(fil.len(), 8, "le fil de fer : le carre sans diagonale");
        let (rien, _) = aretes_choisies(&v, |_| false, Genre::Toutes);
        assert!(rien.is_empty());
    }
}
