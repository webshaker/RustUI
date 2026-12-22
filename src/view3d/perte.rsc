//! La perte d'un device wgpu (celui de la fenetre, du pont RT, du rendu hors
//! fenetre) : sa raison, donnee par wgpu, passee a l'application
//! (`View3d::on_device_lost`). Un device perdu ne panique pas tout de suite :
//! wgpu-core le marque perdu en silence (par exemple sur un « Out of memory »
//! a la soumission), et c'est une creation plus tard qui panique, sans dire
//! pourquoi. Sans rappel, la raison va sur la sortie d'erreur.

#[cfg(feature = "view3d")]
use std::sync::{Arc, Mutex};

#[cfg(feature = "view3d")]
use iced::wgpu;

#[cfg(feature = "view3d")]
type Rappel = Arc<dyn Fn(&str) + Send + Sync>;

#[cfg(feature = "view3d")]
static RAPPEL: Mutex<Option<Rappel>> = Mutex::new(None);

/// Le rappel de l'application (remplace le precedent).
#[cfg(feature = "view3d")]
pub(crate) fn sur_perte(rappel: Rappel) {
    *RAPPEL.lock().unwrap_or_else(|e| e.into_inner()) = Some(rappel);
}

/// Le texte d'une perte : le device, la raison, le message de wgpu.
#[cfg(feature = "view3d")]
pub(crate) fn texte_perte(nom: &str, raison: wgpu::DeviceLostReason, message: &str) -> String {
    let raison = match raison {
        wgpu::DeviceLostReason::Destroyed => "detruit",
        _ => "perdu",
    };
    if message.is_empty() { format!("view3d : device {nom} {raison}") } else { format!("view3d : device {nom} {raison} : {message}") }
}

/// Surveille `device` : sa perte ira au rappel (lu a ce moment-la, il peut
/// donc etre donne apres la creation du device).
#[cfg(feature = "view3d")]
pub(crate) fn surveiller(device: &wgpu::Device, nom: &'static str) {
    device.set_device_lost_callback(move |raison, message| {
        let texte = texte_perte(nom, raison, &message);
        let rappel = RAPPEL.lock().unwrap_or_else(|e| e.into_inner()).clone();
        match rappel {
            Some(f) => f(&texte),
            None => eprintln!("{texte}"),
        }
    });
}

#[cfg(all(test, feature = "view3d"))]
mod tests {
    use super::*;

    #[test]
    fn texte_d_une_perte() {
        assert_eq!(texte_perte("fenetre", wgpu::DeviceLostReason::Unknown, "Out of memory"), "view3d : device fenetre perdu : Out of memory");
        assert_eq!(texte_perte("pont RT", wgpu::DeviceLostReason::Destroyed, ""), "view3d : device pont RT detruit");
    }

    /// Un device detruit passe par le rappel, avec son nom.
    #[test]
    fn la_perte_va_au_rappel() {
        let instance = wgpu::Instance::new(&wgpu::InstanceDescriptor::default());
        let Ok(adaptateur) = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions::default())) else {
            return;
        };
        let Ok((device, _queue)) = pollster::block_on(adaptateur.request_device(&wgpu::DeviceDescriptor::default())) else {
            return;
        };
        let recu = Arc::new(Mutex::new(Vec::<String>::new()));
        let r = recu.clone();
        sur_perte(Arc::new(move |t: &str| r.lock().unwrap().push(t.to_string())));
        surveiller(&device, "essai perte");
        device.destroy();
        let _ = device.poll(wgpu::PollType::wait_indefinitely());
        assert!(recu.lock().unwrap().iter().any(|t| t == "view3d : device essai perte detruit"), "{:?}", recu.lock().unwrap());
    }
}
