//! Les preparations longues de la vue 3D (arbres de boites, sommets des
//! faces, aretes) faites hors du fil de l'interface : un petit groupe de fils
//! de travail (std seulement), partage par toutes les vues. Le fil de
//! l'interface ne fait que les envois au GPU, une fois le travail pret ; en
//! attendant, la vue garde l'ancienne version d'une piece (ou ne la montre
//! pas si elle est nouvelle).

#[cfg(feature = "view3d")]
use std::collections::HashMap;
#[cfg(feature = "view3d")]
use std::hash::Hash;
#[cfg(feature = "view3d")]
use std::sync::mpsc;
#[cfg(feature = "view3d")]
use std::sync::OnceLock;

#[cfg(feature = "view3d")]
type Travail = Box<dyn FnOnce() + Send>;

/// Confie `travail` au groupe de fils (lance au premier appel).
#[cfg(feature = "view3d")]
pub(crate) fn confier(travail: Travail) {
    static FILE: OnceLock<mpsc::Sender<Travail>> = OnceLock::new();
    let file = FILE.get_or_init(|| {
        let (envoi, reception) = mpsc::channel::<Travail>();
        let reception = std::sync::Arc::new(std::sync::Mutex::new(reception));
        // Laisser un coeur a l'interface (et au pilote).
        let fils = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(2).saturating_sub(1).clamp(1, 8);
        for k in 0..fils {
            let reception = reception.clone();
            let _ = std::thread::Builder::new().name(format!("rust_ui view3d {k}")).spawn(move || {
                loop {
                    let travail = match reception.lock() {
                        Ok(r) => r.recv(),
                        Err(_) => return,
                    };
                    match travail {
                        // Un travail qui panique ne fait pas tomber le fil.
                        Ok(t) => {
                            let _ = std::panic::catch_unwind(std::panic::AssertUnwindSafe(t));
                        }
                        Err(_) => return,
                    }
                }
            });
        }
        envoi
    });
    if let Err(mpsc::SendError(t)) = file.send(travail) {
        // Plus de fils : le travail se fait ici.
        t();
    }
}

/// Les travaux en cours d'un genre (une cle par piece), chacun pour une
/// version.
#[cfg(feature = "view3d")]
pub(crate) class Atelier<K, T> {
    /// La reception sous verrou : iced 0.14 veut un pipeline `Sync`, ce qu'un
    /// `Receiver` seul n'est pas.
    taches: HashMap<K, (u64, std::sync::Mutex<mpsc::Receiver<T>>)>,

    pub(crate) fn new() -> Self {
        Atelier { taches: HashMap::new() }
    }
}

#[cfg(feature = "view3d")]
impl<K: Hash + Eq + Clone, T: Send + 'static> Atelier<K, T> {
    /// Le resultat de `travail` pour `cle` a `version`, s'il est pret ; sinon
    /// le travail est lance (une fois par version : une version plus recente
    /// remplace l'ancienne) et rien n'est rendu. `ici` : le faire tout de
    /// suite, sur ce fil (rendu hors fenetre).
    pub(crate) fn obtenir(&mut self, cle: K, version: u64, ici: bool, travail: impl FnOnce() -> T + Send + 'static) -> Option<T> {
        if ici {
            self.taches.remove(&cle);
            return Some(travail());
        }
        if let Some((v, reception)) = self.taches.get(&cle)
            && *v == version
        {
            let recu = reception.lock().unwrap_or_else(|e| e.into_inner()).try_recv();
            return match recu {
                Ok(t) => {
                    self.taches.remove(&cle);
                    Some(t)
                }
                Err(mpsc::TryRecvError::Empty) => None,
                // Le travail a panique : le refaire ici (l'erreur se verra).
                Err(mpsc::TryRecvError::Disconnected) => {
                    self.taches.remove(&cle);
                    Some(travail())
                }
            };
        }
        let (envoi, reception) = mpsc::channel();
        confier(Box::new(move || {
            let _ = envoi.send(travail());
        }));
        self.taches.insert(cle, (version, std::sync::Mutex::new(reception)));
        None
    }

    /// Le nombre de travaux en cours dont la cle plait a `filtre`.
    pub(crate) fn en_cours(&self, filtre: impl Fn(&K) -> bool) -> usize {
        self.taches.keys().filter(|k| filtre(k)).count()
    }

    /// Oublie les travaux des cles qui ne plaisent plus a `garder` (pieces
    /// retirees) : leur resultat sera jete.
    pub(crate) fn oublier(&mut self, garder: impl Fn(&K) -> bool) {
        self.taches.retain(|k, _| garder(k));
    }
}
