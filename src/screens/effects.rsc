//! Ce qu'une action peut demander a l'interface, en plus de modifier les
//! donnees : choisir un fichier, changer d'ecran, copier du texte, quitter.
//!
//! Une action reste un simple `|doc| ...` : elle appelle ces fonctions, et
//! RustUI les execute juste apres elle.
//!
//! ```ignore
//! fn ouvrir(&mut self) {
//!     rust_ui::open_file("Ouvrir un banc", &[("Banc", &["banc"])], |doc: &mut Document, chemin| doc.charger(chemin));
//! }
//! ```

use std::any::Any;
use std::cell::RefCell;
use std::path::PathBuf;

/// Un effet en attente.
pub(crate) enum Effet {
    Fichier {
        titre: String,
        filtres: Vec<(String, Vec<String>)>,
        /// Ouvrir, enregistrer (avec un nom propose) ou choisir un dossier.
        choix: Choix,
        dossier: Option<PathBuf>,
        /// La liste de choix ajoutee a la fenetre d'ouverture
        /// (`open_file_with_choice`) : libelle, lignes, rang par defaut.
        liste: Option<Liste>,
        /// `Box<dyn Fn(&mut D, PathBuf)>`, ou `Box<dyn Fn(&mut D, PathBuf,
        /// usize)>` avec une liste, le type des donnees n'etant connu que du
        /// moteur.
        suite: Box<dyn Any>,
    },
    Ecran(String),
    Copier(String),
    /// Le focus au champ nomme (`Input::id`).
    Focus(String),
    Quitter,
}

/// Ce que la boite de dialogue fait choisir.
pub(crate) enum Choix {
    Ouvrir,
    /// Avec le nom propose.
    Enregistrer(String),
    Dossier,
}

thread_local! {
    static EN_ATTENTE: RefCell<Vec<Effet>> = const { RefCell::new(Vec::new()) };
}

fn demander(e: Effet) {
    EN_ATTENTE.with(|f| f.borrow_mut().push(e));
}

/// Les effets demandes depuis le dernier appel (le moteur les execute).
pub(crate) fn prendre() -> Vec<Effet> {
    EN_ATTENTE.with(|f| std::mem::take(&mut *f.borrow_mut()))
}

type Suite<D> = Box<dyn Fn(&mut D, PathBuf)>;
/// La suite d'une ouverture avec liste : le chemin et le rang choisi.
pub(crate) type SuiteRang<D> = Box<dyn Fn(&mut D, PathBuf, usize)>;
/// Libelle, lignes et rang par defaut d'une liste de choix.
pub(crate) type Liste = (String, Vec<String>, usize);

fn filtres(f: &[(&str, &[&str])]) -> Vec<(String, Vec<String>)> {
    f.iter().map(|(n, e)| (n.to_string(), e.iter().map(|x| x.to_string()).collect())).collect()
}

/// Fait choisir un fichier a ouvrir ; `then` le recoit (rien si l'on annule).
/// `filters` : `[("Banc", &["banc"])]`.
pub fn open_file<D: 'static>(title: &str, filters: &[(&str, &[&str])], then: impl Fn(&mut D, PathBuf) + 'static) {
    open_file_in(title, filters, None, then);
}

/// `open_file`, le dialogue ouvert dans `folder` (`None` : celui que choisit
/// le systeme, comme `open_file`).
pub fn open_file_in<D: 'static>(title: &str, filters: &[(&str, &[&str])], folder: Option<PathBuf>, then: impl Fn(&mut D, PathBuf) + 'static) {
    let suite: Suite<D> = Box::new(then);
    demander(Effet::Fichier { titre: title.into(), filtres: filtres(filters), choix: Choix::Ouvrir, dossier: folder, liste: None, suite: Box::new(suite) });
}

/// `open_file_in`, avec une liste deroulante libellee dans la fenetre
/// d'ouverture : `choice` = `("Qualite", &["Basse", "Standard", "Step"], 1)`,
/// le dernier nombre etant le rang choisi a l'ouverture de la fenetre. `then`
/// recoit le chemin et le rang choisi (rien si l'on annule).
///
/// Sous Windows, la liste est dans la fenetre du systeme, a cote du bouton
/// Ouvrir. Ailleurs, ou si Windows refuse de l'ajouter : la fenetre
/// habituelle, et `then` recoit le rang par defaut.
pub fn open_file_with_choice<D: 'static>(
    title: &str,
    filters: &[(&str, &[&str])],
    folder: Option<PathBuf>,
    choice: (&str, &[&str], usize),
    then: impl Fn(&mut D, PathBuf, usize) + 'static,
) {
    let (libelle, lignes, defaut) = choice;
    let lignes: Vec<String> = lignes.iter().map(|l| l.to_string()).collect();
    // Un rang hors de la liste : la premiere ligne.
    let defaut = if defaut < lignes.len() { defaut } else { 0 };
    let suite: SuiteRang<D> = Box::new(then);
    demander(Effet::Fichier {
        titre: title.into(),
        filtres: filtres(filters),
        choix: Choix::Ouvrir,
        dossier: folder,
        liste: Some((libelle.into(), lignes, defaut)),
        suite: Box::new(suite),
    });
}

/// Fait choisir ou enregistrer, avec un nom propose et un dossier de depart.
pub fn save_file<D: 'static>(
    title: &str,
    filters: &[(&str, &[&str])],
    proposed_name: &str,
    folder: Option<PathBuf>,
    then: impl Fn(&mut D, PathBuf) + 'static,
) {
    let suite: Suite<D> = Box::new(then);
    demander(Effet::Fichier { titre: title.into(), filtres: filtres(filters), choix: Choix::Enregistrer(proposed_name.into()), dossier: folder, liste: None, suite: Box::new(suite) });
}

/// Fait choisir un dossier, en partant de `folder` ; `then` le recoit (rien
/// si l'on annule).
pub fn pick_folder<D: 'static>(title: &str, folder: Option<PathBuf>, then: impl Fn(&mut D, PathBuf) + 'static) {
    let suite: Suite<D> = Box::new(then);
    demander(Effet::Fichier { titre: title.into(), filtres: vec![], choix: Choix::Dossier, dossier: folder, liste: None, suite: Box::new(suite) });
}

/// Affiche l'ecran `name`.
pub fn show_screen(name: &str) {
    demander(Effet::Ecran(name.into()));
}

/// Copie `text` dans le presse-papiers.
pub fn copy_to_clipboard(text: impl Into<String>) {
    demander(Effet::Copier(text.into()));
}

/// Donne le focus au champ de saisie nomme `id` (`Input::id`), le curseur a
/// la fin du texte : `Ctrl+F` qui ouvre une barre de recherche.
pub fn focus_input(id: &str) {
    demander(Effet::Focus(id.into()));
}

/// Ferme l'application.
pub fn quit() {
    demander(Effet::Quitter);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pick_folder_demande_un_dossier() {
        prendre();
        pick_folder("Exporter", Some(PathBuf::from("C:/stl")), |d: &mut Vec<PathBuf>, p| d.push(p));
        let mut effets = prendre();
        assert_eq!(effets.len(), 1);
        let Some(Effet::Fichier { titre, filtres, choix: Choix::Dossier, dossier, liste: None, suite }) = effets.pop() else { panic!("pas un dossier") };
        assert_eq!((titre.as_str(), filtres.len(), dossier), ("Exporter", 0, Some(PathBuf::from("C:/stl"))));
        let suite = suite.downcast::<Suite<Vec<PathBuf>>>().expect("suite typee");
        let mut doc = vec![];
        suite(&mut doc, PathBuf::from("C:/stl/sortie"));
        assert_eq!(doc, [PathBuf::from("C:/stl/sortie")]);
    }

    #[test]
    fn open_file_in_part_du_dossier_donne() {
        prendre();
        open_file_in("Ouvrir une piece", &[("STL", &["stl"])], Some(PathBuf::from("C:/pieces")), |d: &mut Vec<PathBuf>, p| d.push(p));
        open_file("Ouvrir", &[("STL", &["stl"])], |d: &mut Vec<PathBuf>, p| d.push(p));
        let effets = prendre();
        let dossiers: Vec<_> = effets
            .into_iter()
            .map(|e| match e {
                Effet::Fichier { choix: Choix::Ouvrir, dossier, filtres, .. } => (dossier, filtres.len()),
                _ => panic!("pas une ouverture"),
            })
            .collect();
        assert_eq!(dossiers, [(Some(PathBuf::from("C:/pieces")), 1), (None, 1)]);
    }

    #[test]
    fn open_file_with_choice_porte_la_liste() {
        prendre();
        let qualites: &[&str] = &["Basse (0,02 mm)", "Standard (0,015 mm)", "Step (0,01 mm)"];
        open_file_with_choice("Ouvrir une piece", &[("Bool3D", &["bool3d"])], None, ("Qualite", qualites, 1), |d: &mut Vec<(PathBuf, usize)>, p, r| d.push((p, r)));
        // Un rang hors de la liste devient 0.
        open_file_with_choice("Ouvrir", &[], None, ("Qualite", qualites, 7), |d: &mut Vec<(PathBuf, usize)>, p, r| d.push((p, r)));
        let mut effets = prendre();
        let Some(Effet::Fichier { liste: Some((_, _, 0)), .. }) = effets.pop() else { panic!("rang par defaut non ramene a 0") };
        let Some(Effet::Fichier { choix: Choix::Ouvrir, liste: Some((libelle, lignes, 1)), suite, .. }) = effets.pop() else { panic!("pas une ouverture avec liste") };
        assert_eq!((libelle.as_str(), lignes.len(), lignes[2].as_str()), ("Qualite", 3, "Step (0,01 mm)"));
        let suite = suite.downcast::<SuiteRang<Vec<(PathBuf, usize)>>>().expect("suite avec rang");
        let mut doc = vec![];
        suite(&mut doc, PathBuf::from("C:/pieces/robot.bool3d"), 2);
        assert_eq!(doc, [(PathBuf::from("C:/pieces/robot.bool3d"), 2)]);
    }
}
