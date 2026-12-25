//! La fenetre d'ouverture avec une liste de choix (`open_file_with_choice`).
//!
//! rfd n'ajoute pas de controle aux fenetres du systeme : sous Windows, la
//! fenetre est construite ici par IFileOpenDialog et IFileDialogCustomize
//! (une liste deroulante libellee, a cote du bouton Ouvrir). Ailleurs, la
//! fenetre de rfd, et le rang par defaut.

use std::path::PathBuf;

import { Liste } from "./effects.rsc";

/// Fait choisir un fichier et une ligne de la liste ; `None` si l'on annule.
/// Rend la main quand la fenetre se ferme : a appeler hors du fil de
/// l'interface (`attendre_ouverture`).
#[cfg(windows)]
fn ouvrir_bloquant(titre: &str, filtres: &[(String, Vec<String>)], dossier: Option<PathBuf>, liste: &Liste) -> Option<(PathBuf, usize)> {
    use windows::Win32::System::Com::{CoInitializeEx, CoUninitialize, COINIT_APARTMENTTHREADED, COINIT_DISABLE_OLE1DDE};
    // SAFETY : COM ouvert pour ce fil, referme apres la fenetre.
    unsafe {
        let ouvert = CoInitializeEx(None, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE).is_ok();
        let r = fenetre_windows(titre, filtres, dossier, liste);
        if ouvert {
            CoUninitialize();
        }
        r.ok().flatten()
    }
}

/// Le texte d'un filtre pour Windows : `*.stl;*.step`.
fn motif(extensions: &[String]) -> String {
    extensions.iter().map(|e| format!("*.{e}")).collect::<Vec<_>>().join(";")
}

/// Identifiants des controles ajoutes (propres a cette fenetre).
#[cfg(windows)]
const GROUPE: u32 = 1;
#[cfg(windows)]
const LISTE: u32 = 2;

#[cfg(windows)]
unsafe fn fenetre_windows(titre: &str, filtres: &[(String, Vec<String>)], dossier: Option<PathBuf>, liste: &Liste) -> windows::core::Result<Option<(PathBuf, usize)>> {
    use windows::Win32::System::Com::{CoCreateInstance, CoTaskMemFree, CLSCTX_INPROC_SERVER};
    use windows::Win32::UI::Shell::Common::COMDLG_FILTERSPEC;
    use windows::Win32::UI::Shell::{FileOpenDialog, IFileDialogCustomize, IFileOpenDialog, IShellItem, SHCreateItemFromParsingName, SIGDN_FILESYSPATH};
    use windows::core::{HSTRING, Interface, PCWSTR};

    unsafe {
        let d: IFileOpenDialog = CoCreateInstance(&FileOpenDialog, None, CLSCTX_INPROC_SERVER)?;
        d.SetTitle(&HSTRING::from(titre))?;

        // Les filtres, comme rfd : « Tous les fichiers » s'il n'y en a pas.
        let mut textes: Vec<(HSTRING, HSTRING)> = filtres.iter().map(|(n, e)| (HSTRING::from(n.as_str()), HSTRING::from(motif(e)))).collect();
        if textes.is_empty() {
            textes.push((HSTRING::from("All Files"), HSTRING::from("*.*")));
        }
        let specs: Vec<COMDLG_FILTERSPEC> = textes.iter().map(|(n, s)| COMDLG_FILTERSPEC { pszName: PCWSTR(n.as_ptr()), pszSpec: PCWSTR(s.as_ptr()) }).collect();
        d.SetFileTypes(&specs)?;

        // Le dossier de depart, comme rfd (SetFolder : SetDefaultFolder ne
        // l'impose pas toujours) ; un dossier introuvable est ignore.
        if let Some(dossier) = dossier.as_ref().and_then(|p| p.to_str()) {
            let dossier = dossier.strip_prefix(r"\\?\").unwrap_or(dossier);
            if let Ok(item) = SHCreateItemFromParsingName::<_, _, IShellItem>(&HSTRING::from(dossier), None) {
                let _ = d.SetFolder(&item);
            }
        }

        // La liste. Si Windows la refuse, la fenetre s'ouvre sans elle et le
        // rang reste celui par defaut.
        let (libelle, lignes, defaut) = liste;
        let perso: Option<IFileDialogCustomize> = d.cast().ok().filter(|c: &IFileDialogCustomize| {
            let ajout = || -> windows::core::Result<()> {
                c.StartVisualGroup(GROUPE, &HSTRING::from(libelle.as_str()))?;
                c.AddComboBox(LISTE)?;
                for (i, l) in lignes.iter().enumerate() {
                    c.AddControlItem(LISTE, i as u32, &HSTRING::from(l.as_str()))?;
                }
                c.SetSelectedControlItem(LISTE, *defaut as u32)?;
                c.EndVisualGroup()?;
                // A cote du bouton Ouvrir, plutot qu'en bas de la fenetre.
                let _ = c.MakeProminent(GROUPE);
                Ok(())
            };
            ajout().is_ok()
        });

        // Annuler rend une erreur (ERROR_CANCELLED).
        if d.Show(None).is_err() {
            return Ok(None);
        }
        let item = d.GetResult()?;
        let texte = item.GetDisplayName(SIGDN_FILESYSPATH)?;
        let chemin = texte.to_string();
        CoTaskMemFree(Some(texte.0 as *const _));
        let rang = perso.and_then(|c| c.GetSelectedControlItem(LISTE).ok()).map_or(*defaut, |r| r as usize);
        Ok(chemin.ok().map(|c| (PathBuf::from(c), rang.min(lignes.len().saturating_sub(1)))))
    }
}

/// Ouvre la fenetre hors du fil de l'interface ; le futur rend le chemin et
/// le rang choisis, `None` si l'on annule.
pub(crate) async fn attendre_ouverture(titre: String, filtres: Vec<(String, Vec<String>)>, dossier: Option<PathBuf>, liste: Liste) -> Option<(PathBuf, usize)> {
    #[cfg(windows)]
    {
        let (envoi, reception) = iced::futures::channel::oneshot::channel();
        std::thread::spawn(move || {
            let _ = envoi.send(ouvrir_bloquant(&titre, &filtres, dossier, &liste));
        });
        reception.await.ok().flatten()
    }
    #[cfg(not(windows))]
    {
        let mut d = rfd::AsyncFileDialog::new().set_title(&titre);
        for (nom, ext) in &filtres {
            d = d.add_filter(nom, ext);
        }
        if let Some(dossier) = dossier {
            d = d.set_directory(dossier);
        }
        d.pick_file().await.map(|h| (h.path().to_path_buf(), liste.2))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn motif_des_extensions() {
        assert_eq!(motif(&["stl".into(), "step".into()]), "*.stl;*.step");
        assert_eq!(motif(&["bool3d".into()]), "*.bool3d");
    }

    /// Ouvre la vraie fenetre (a la main) : `cargo crust test --lib
    /// fenetre_avec_liste -- --ignored --nocapture`, puis choisir un fichier.
    #[cfg(windows)]
    #[test]
    #[ignore]
    fn fenetre_avec_liste() {
        let liste: Liste = ("Qualite".into(), vec!["Basse (0,02 mm)".into(), "Standard (0,015 mm)".into(), "Step (0,01 mm)".into()], 1);
        let filtres = vec![("Cargo".to_string(), vec!["toml".to_string()])];
        let r = ouvrir_bloquant("Essai liste RustUI", &filtres, Some(PathBuf::from(env!("CARGO_MANIFEST_DIR"))), &liste);
        println!("RESULTAT {r:?}");
    }
}
