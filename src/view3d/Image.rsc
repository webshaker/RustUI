//! Une image RGBA (rendu hors fenetre d'une `View3d`), et son ecriture en PNG.
//! Les legendes des planches (`render_sheet`) sont ecrites avec une petite
//! police 5 x 7 integree : pas de dependance a un moteur de texte.

#[cfg(feature = "view3d")]
use std::path::Path;

/// Pixels RGBA, 4 octets par pixel, ligne par ligne depuis le haut.
#[cfg(feature = "view3d")]
#[derive(Debug, Clone, PartialEq)]
pub class Image {
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,

    pub fn new(width: u32, height: u32, color: [u8; 4]) -> Self {
        Image { width, height, rgba: color.repeat((width * height) as usize) }
    }

    /// Le pixel (`x`, `y`).
    pub fn pixel(&self, x: u32, y: u32) -> [u8; 4] {
        let i = ((y * self.width + x) * 4) as usize;
        [self.rgba[i], self.rgba[i + 1], self.rgba[i + 2], self.rgba[i + 3]]
    }

    /// Enregistre en PNG (les dossiers manquants sont crees).
    pub fn save_png(&self, path: impl AsRef<Path>) -> Result<(), String> {
        let chemin = path.as_ref();
        if let Some(dossier) = chemin.parent().filter(|d| !d.as_os_str().is_empty()) {
            std::fs::create_dir_all(dossier).map_err(|e| format!("{} : {e}", dossier.display()))?;
        }
        let fichier = std::fs::File::create(chemin).map_err(|e| format!("{} : {e}", chemin.display()))?;
        let mut encodeur = png::Encoder::new(std::io::BufWriter::new(fichier), self.width, self.height);
        encodeur.set_color(png::ColorType::Rgba);
        encodeur.set_depth(png::BitDepth::Eight);
        let mut ecrivain = encodeur.write_header().map_err(|e| e.to_string())?;
        ecrivain.write_image_data(&self.rgba).map_err(|e| e.to_string())
    }

    /// Une couleur sRGB (0 a 1) en octets.
    pub(crate) fn octets(c: [f32; 4]) -> [u8; 4] {
        c.map(|v| (v.clamp(0.0, 1.0) * 255.0).round() as u8)
    }

    /// Copie `autre` avec son coin haut gauche en (`x`, `y`).
    pub(crate) fn coller(&mut self, autre: &Image, x: u32, y: u32) {
        for j in 0..autre.height.min(self.height.saturating_sub(y)) {
            let n = autre.width.min(self.width.saturating_sub(x)) as usize * 4;
            let de = (j * autre.width) as usize * 4;
            let vers = ((y + j) * self.width + x) as usize * 4;
            self.rgba[vers..vers + n].copy_from_slice(&autre.rgba[de..de + n]);
        }
    }

    pub(crate) fn rectangle(&mut self, x: u32, y: u32, l: u32, h: u32, c: [u8; 4]) {
        for j in y..(y + h).min(self.height) {
            for i in x..(x + l).min(self.width) {
                let k = ((j * self.width + i) * 4) as usize;
                self.rgba[k..k + 4].copy_from_slice(&c);
            }
        }
    }

    /// Ecrit `texte` (majuscules, chiffres, `. - + =`), agrandi `echelle` fois,
    /// sur un bandeau sombre pour rester lisible sur n'importe quel fond.
    pub(crate) fn texte(&mut self, x: u32, y: u32, texte: &str, echelle: u32, c: [u8; 4]) {
        let n = texte.chars().count() as u32;
        let (pas, e) = (6 * echelle, echelle);
        self.rectangle(x.saturating_sub(2 * e), y.saturating_sub(2 * e), n * pas + 3 * e, 11 * e, [16, 16, 16, 255]);
        for (k, ch) in texte.chars().enumerate() {
            let g = Self::glyphe(ch.to_ascii_uppercase());
            for (ligne, bits) in g.iter().enumerate() {
                for colonne in 0..5 {
                    if bits & (0b10000 >> colonne) != 0 {
                        self.rectangle(x + k as u32 * pas + colonne * e, y + ligne as u32 * e, e, e, c);
                    }
                }
            }
        }
    }

    fn glyphe(c: char) -> [u8; 7] {
        match c {
            '0' => [0b01110, 0b10001, 0b10011, 0b10101, 0b11001, 0b10001, 0b01110],
            '1' => [0b00100, 0b01100, 0b00100, 0b00100, 0b00100, 0b00100, 0b01110],
            '2' => [0b01110, 0b10001, 0b00001, 0b00010, 0b00100, 0b01000, 0b11111],
            '3' => [0b11110, 0b00001, 0b00001, 0b01110, 0b00001, 0b00001, 0b11110],
            '4' => [0b00010, 0b00110, 0b01010, 0b10010, 0b11111, 0b00010, 0b00010],
            '5' => [0b11111, 0b10000, 0b11110, 0b00001, 0b00001, 0b10001, 0b01110],
            '6' => [0b00110, 0b01000, 0b10000, 0b11110, 0b10001, 0b10001, 0b01110],
            '7' => [0b11111, 0b00001, 0b00010, 0b00100, 0b01000, 0b01000, 0b01000],
            '8' => [0b01110, 0b10001, 0b10001, 0b01110, 0b10001, 0b10001, 0b01110],
            '9' => [0b01110, 0b10001, 0b10001, 0b01111, 0b00001, 0b00010, 0b01100],
            '.' => [0, 0, 0, 0, 0, 0b01100, 0b01100],
            '-' => [0, 0, 0, 0b11111, 0, 0, 0],
            '+' => [0, 0b00100, 0b00100, 0b11111, 0b00100, 0b00100, 0],
            '=' => [0, 0, 0b11111, 0, 0b11111, 0, 0],
            'A' => [0b01110, 0b10001, 0b10001, 0b11111, 0b10001, 0b10001, 0b10001],
            'B' => [0b11110, 0b10001, 0b10001, 0b11110, 0b10001, 0b10001, 0b11110],
            'C' => [0b01110, 0b10001, 0b10000, 0b10000, 0b10000, 0b10001, 0b01110],
            'D' => [0b11110, 0b10001, 0b10001, 0b10001, 0b10001, 0b10001, 0b11110],
            'E' => [0b11111, 0b10000, 0b10000, 0b11110, 0b10000, 0b10000, 0b11111],
            'F' => [0b11111, 0b10000, 0b10000, 0b11110, 0b10000, 0b10000, 0b10000],
            'G' => [0b01110, 0b10001, 0b10000, 0b10111, 0b10001, 0b10001, 0b01111],
            'H' => [0b10001, 0b10001, 0b10001, 0b11111, 0b10001, 0b10001, 0b10001],
            'I' => [0b01110, 0b00100, 0b00100, 0b00100, 0b00100, 0b00100, 0b01110],
            'K' => [0b10001, 0b10010, 0b10100, 0b11000, 0b10100, 0b10010, 0b10001],
            'L' => [0b10000, 0b10000, 0b10000, 0b10000, 0b10000, 0b10000, 0b11111],
            'M' => [0b10001, 0b11011, 0b10101, 0b10101, 0b10001, 0b10001, 0b10001],
            'N' => [0b10001, 0b11001, 0b10101, 0b10011, 0b10001, 0b10001, 0b10001],
            'O' => [0b01110, 0b10001, 0b10001, 0b10001, 0b10001, 0b10001, 0b01110],
            'P' => [0b11110, 0b10001, 0b10001, 0b11110, 0b10000, 0b10000, 0b10000],
            'R' => [0b11110, 0b10001, 0b10001, 0b11110, 0b10100, 0b10010, 0b10001],
            'S' => [0b01111, 0b10000, 0b10000, 0b01110, 0b00001, 0b00001, 0b11110],
            'T' => [0b11111, 0b00100, 0b00100, 0b00100, 0b00100, 0b00100, 0b00100],
            'U' => [0b10001, 0b10001, 0b10001, 0b10001, 0b10001, 0b10001, 0b01110],
            'V' => [0b10001, 0b10001, 0b10001, 0b10001, 0b10001, 0b01010, 0b00100],
            'W' => [0b10001, 0b10001, 0b10001, 0b10101, 0b10101, 0b10101, 0b01010],
            'X' => [0b10001, 0b10001, 0b01010, 0b00100, 0b01010, 0b10001, 0b10001],
            'Y' => [0b10001, 0b10001, 0b01010, 0b00100, 0b00100, 0b00100, 0b00100],
            'Z' => [0b11111, 0b00001, 0b00010, 0b00100, 0b01000, 0b10000, 0b11111],
            _ => [0; 7],
        }
    }
}
