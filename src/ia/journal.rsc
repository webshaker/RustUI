//! Le journal des echanges d'une discussion (`Chat::with_log_dir`) : un
//! fichier JSONL par jour (`AAAA-MM-JJ.jsonl`), une ligne par evenement,
//! ecrite en ajout aussitot (un plantage ne perd rien). Jamais la cle ni un
//! en-tete d'authentification : les lignes sont faites champ par champ.
//!
//! L'heure locale vient du systeme (Windows : `GetLocalTime`), sans
//! dependance ; ailleurs, l'heure UTC.

#[cfg(feature = "ia")]
use std::io::Write;
#[cfg(feature = "ia")]
use std::path::Path;

#[cfg(feature = "ia")]
use serde_json::Value;

/// `SYSTEMTIME` de Windows.
#[cfg(all(feature = "ia", windows))]
#[repr(C)]
#[derive(Default)]
struct HeureSysteme {
    annee: u16,
    mois: u16,
    jour_semaine: u16,
    jour: u16,
    heure: u16,
    minute: u16,
    seconde: u16,
    milli: u16,
}

#[cfg(all(feature = "ia", windows))]
#[link(name = "kernel32")]
unsafe extern "system" {
    fn GetLocalTime(t: *mut HeureSysteme);
    fn GetSystemTime(t: *mut HeureSysteme);
}

/// Les jours depuis le 1970-01-01 d'une date civile (algorithme de Howard Hinnant).
#[cfg_attr(not(windows), allow(dead_code))]
#[cfg(feature = "ia")]
fn jours(annee: i64, mois: i64, jour: i64) -> i64 {
    let a = if mois <= 2 { annee - 1 } else { annee };
    let ere = a.div_euclid(400);
    let ae = a - ere * 400;
    let m = if mois > 2 { mois - 3 } else { mois + 9 };
    let jda = (153 * m + 2) / 5 + jour - 1;
    let jde = ae * 365 + ae / 4 - ae / 100 + jda;
    ere * 146_097 + jde - 719_468
}

/// La date civile d'un nombre de jours depuis le 1970-01-01.
#[cfg(all(feature = "ia", not(windows)))]
fn date(j: i64) -> (i64, i64, i64) {
    let z = j + 719_468;
    let ere = z.div_euclid(146_097);
    let jde = z - ere * 146_097;
    let ae = (jde - jde / 1460 + jde / 36_524 - jde / 146_096) / 365;
    let jda = jde - (365 * ae + ae / 4 - ae / 100);
    let m = (5 * jda + 2) / 153;
    let jour = jda - (153 * m + 2) / 5 + 1;
    let mois = if m < 10 { m + 3 } else { m - 9 };
    (ae + ere * 400 + i64::from(mois <= 2), mois, jour)
}

/// Maintenant, heure locale : (date `AAAA-MM-JJ`, heure ISO 8601 avec le
/// decalage, par exemple `2026-11-19T14:03:22.125+01:00`).
#[cfg(feature = "ia")]
pub(crate) fn maintenant() -> (String, String) {
    #[cfg(windows)]
    let (l, decalage) = {
        let (mut l, mut u) = (HeureSysteme::default(), HeureSysteme::default());
        // SAFETY : deux structures SYSTEMTIME valides, remplies par le systeme.
        unsafe {
            GetLocalTime(&mut l);
            GetSystemTime(&mut u);
        }
        let minutes = |t: &HeureSysteme| jours(t.annee.into(), t.mois.into(), t.jour.into()) * 1440 + i64::from(t.heure) * 60 + i64::from(t.minute);
        let decalage = minutes(&l) - minutes(&u);
        (l, decalage)
    };
    #[cfg(not(windows))]
    let (l, decalage) = {
        let d = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap_or_default();
        let s = d.as_secs() as i64;
        let (annee, mois, jour) = date(s.div_euclid(86_400));
        let r = s.rem_euclid(86_400);
        let n = |x: i64| x as u16;
        (HeureLocale { annee: n(annee), mois: n(mois), jour: n(jour), heure: n(r / 3600), minute: n(r / 60 % 60), seconde: n(r % 60), milli: d.subsec_millis() as u16 }, 0)
    };
    let jour = format!("{:04}-{:02}-{:02}", l.annee, l.mois, l.jour);
    let signe = if decalage < 0 { '-' } else { '+' };
    let iso = format!("{jour}T{:02}:{:02}:{:02}.{:03}{signe}{:02}:{:02}", l.heure, l.minute, l.seconde, l.milli, decalage.abs() / 60, decalage.abs() % 60);
    (jour, iso)
}

/// Hors Windows : l'heure UTC, dans la meme forme.
#[cfg(all(feature = "ia", not(windows)))]
struct HeureLocale {
    annee: u16,
    mois: u16,
    jour: u16,
    heure: u16,
    minute: u16,
    seconde: u16,
    milli: u16,
}

/// Ajoute `ligne` au journal du jour `jour` (`AAAA-MM-JJ`) dans `dossier`.
#[cfg(feature = "ia")]
pub(crate) fn ecrire(dossier: &Path, jour: &str, ligne: &Value) -> std::io::Result<()> {
    std::fs::create_dir_all(dossier)?;
    let mut f = std::fs::OpenOptions::new().create(true).append(true).open(dossier.join(format!("{jour}.jsonl")))?;
    // Une seule ecriture par ligne : deux sessions qui ecrivent ensemble ne
    // melangent pas leurs lignes.
    f.write_all(format!("{ligne}\n").as_bytes())?;
    f.flush()
}
