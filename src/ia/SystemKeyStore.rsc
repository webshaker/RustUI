//! Ou garder la cle API : le coffre du systeme (gestionnaire d'identifiants
//! de Windows), jamais en clair sur le disque ni dans un journal.

#[cfg(feature = "ia")]
use super::Provider;

/// Un coffre de cles, une par fournisseur. `SystemKeyStore` par defaut ; un
/// autre pour les tests, ou pour une application qui range ses cles ailleurs.
#[cfg(feature = "ia")]
pub trait KeyStore {
    /// La cle enregistree, s'il y en a une.
    fn get(&self, provider: Provider) -> Result<Option<String>, String>;
    fn set(&self, provider: Provider, key: &str) -> Result<(), String>;
    fn delete(&self, provider: Provider) -> Result<(), String>;
}

/// Le coffre du systeme : service `rust_ui-ia`, une entree par fournisseur.
#[cfg(feature = "ia")]
pub class SystemKeyStore {
    pub fn new() -> Self {
        SystemKeyStore {}
    }

    fn entree(provider: Provider) -> Result<keyring::Entry, String> {
        keyring::Entry::new("rust_ui-ia", provider.id()).map_err(|e| format!("Coffre de clés inaccessible : {e}"))
    }

    impl KeyStore {
        fn get(&self, provider: Provider) -> Result<Option<String>, String> {
            match Self::entree(provider)?.get_password() {
                Ok(k) => Ok(Some(k)),
                Err(keyring::Error::NoEntry) => Ok(None),
                Err(e) => Err(format!("Coffre de clés illisible : {e}")),
            }
        }

        fn set(&self, provider: Provider, key: &str) -> Result<(), String> {
            Self::entree(provider)?.set_password(key).map_err(|e| format!("Clé non enregistrée : {e}"))
        }

        fn delete(&self, provider: Provider) -> Result<(), String> {
            match Self::entree(provider)?.delete_credential() {
                Ok(()) | Err(keyring::Error::NoEntry) => Ok(()),
                Err(e) => Err(format!("Clé non effacée : {e}")),
            }
        }
    }
}

#[cfg(feature = "ia")]
impl Default for SystemKeyStore {
    fn default() -> Self {
        SystemKeyStore::new()
    }
}
