//! Une image RGBA (rendu hors fenetre d'une `View3d` ou d'une `View2d`), et
//! son ecriture en PNG.
//! Les legendes des planches (`render_sheet`) sont ecrites avec une petite
//! police 5 x 7 integree ; celle de `set_caption`, avec la police de
//! l'interface, par le moteur de texte d'iced (`iced_graphics`, deja la).

#[cfg(any(feature = "view3d", feature = "view2d"))]
use std::path::Path;

/// Pixels RGBA, 4 octets par pixel, ligne par ligne depuis le haut.
#[cfg(any(feature = "view3d", feature = "view2d"))]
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
}

/// Le dessin dans l'image, pour les rendus de la `View3d` (legendes,
/// etiquettes, banniere).
#[cfg(feature = "view3d")]
impl Image {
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

    /// Melange `c` (alpha compris) dans le pixel (`x`, `y`), s'il est dans l'image.
    fn melanger(&mut self, x: i32, y: i32, c: [u8; 4]) {
        if x < 0 || y < 0 || x >= self.width as i32 || y >= self.height as i32 {
            return;
        }
        let k = ((y as u32 * self.width + x as u32) * 4) as usize;
        let a = c[3] as f32 / 255.0;
        for (p, v) in self.rgba[k..k + 3].iter_mut().zip(c) {
            *p = (*p as f32 * (1.0 - a) + v as f32 * a).round() as u8;
        }
        self.rgba[k + 3] = self.rgba[k + 3].max(c[3]);
    }

    /// La legende (`View3d::set_caption`) avec son coin haut gauche en
    /// (`x`, `y`) : la police de l'interface, `echelle` pixels par pixel
    /// logique, sur un fond translucide clair ou sombre selon `clair`.
    pub(crate) fn legende(&mut self, texte: &str, x: f32, y: f32, echelle: f32, clair: bool) {
        use iced_graphics::text::cosmic_text as ct;
        let (fond, encre) = couleurs_legende(clair);
        let mut verrou = iced_graphics::text::font_system().write().expect("view3d : police");
        let fs = verrou.raw();
        let (tampon, l, h) = tampon_legende(texte, echelle, fs);
        let m = LEGENDE_MARGE * echelle;
        for j in y.round() as i32..(y + h).round() as i32 {
            for i in x.round() as i32..(x + l).round() as i32 {
                self.melanger(i, j, fond);
            }
        }
        let mut cache = ct::SwashCache::new();
        let (ox, oy) = ((x + m).round() as i32, (y + m).round() as i32);
        tampon.draw(fs, &mut cache, ct::Color::rgba(encre[0], encre[1], encre[2], encre[3]), |gx, gy, gl, gh, c| {
            for j in 0..gh as i32 {
                for i in 0..gl as i32 {
                    self.melanger(ox + gx + i, oy + gy + j, [c.r(), c.g(), c.b(), c.a()]);
                }
            }
        });
    }

    /// Une etiquette (`View3d::set_overlay_labels`) centree en (`cx`, `cy`) :
    /// la police de l'interface, `echelle` pixels par pixel logique, sur son
    /// fond arrondi s'il en a un.
    pub(crate) fn etiquette(&mut self, e: &super::OverlayLabel, cx: f32, cy: f32, echelle: f32) {
        use iced_graphics::text::cosmic_text as ct;
        let octet = |v: f32| (v.clamp(0.0, 1.0) * 255.0).round() as u8;
        let mut verrou = iced_graphics::text::font_system().write().expect("view3d : police");
        let fs = verrou.raw();
        let (tampon, l, h) = tampon_etiquette(&e.text, e.size_px, echelle, fs);
        let (x, y) = (cx - l * 0.5, cy - h * 0.5);
        if let Some(f) = e.background {
            // Le rectangle arrondi, ses bords adoucis (couverture d'un demi-pixel).
            let r = (ETIQUETTE_COIN * echelle).min(l * 0.5).min(h * 0.5);
            let (mx, my) = (cx, cy);
            let (dx0, dy0) = (l * 0.5 - r, h * 0.5 - r);
            for j in y.floor() as i32..(y + h).ceil() as i32 {
                for i in x.floor() as i32..(x + l).ceil() as i32 {
                    let (px, py) = (i as f32 + 0.5 - mx, j as f32 + 0.5 - my);
                    let (qx, qy) = (px.abs() - dx0, py.abs() - dy0);
                    let d = (qx.max(0.0).hypot(qy.max(0.0)) + qx.max(qy).min(0.0)) - r;
                    let couverture = (0.5 - d).clamp(0.0, 1.0);
                    if couverture > 0.0 {
                        self.melanger(i, j, [octet(f[0]), octet(f[1]), octet(f[2]), octet(f[3] * couverture)]);
                    }
                }
            }
        }
        let mut cache = ct::SwashCache::new();
        let (ox, oy) = ((x + ETIQUETTE_MARGE_X * echelle).round() as i32, (y + ETIQUETTE_MARGE_Y * echelle).round() as i32);
        let c = e.color;
        tampon.draw(fs, &mut cache, ct::Color::rgba(octet(c[0]), octet(c[1]), octet(c[2]), octet(c[3])), |gx, gy, gl, gh, c| {
            for j in 0..gh as i32 {
                for i in 0..gl as i32 {
                    self.melanger(ox + gx + i, oy + gy + j, [c.r(), c.g(), c.b(), c.a()]);
                }
            }
        });
    }

    /// La banniere (`View3d::set_banner`) centree en haut de l'image (les
    /// tailles de `place_banniere` pour l'image entiere), sur un fond
    /// translucide arrondi, clair ou sombre selon `clair` (comme la legende).
    pub(crate) fn banniere(&mut self, texte: &str, p: &PlaceBanniere, clair: bool) {
        use iced_graphics::text::cosmic_text as ct;
        let (fond, encre) = couleurs_legende(clair);
        let mut verrou = iced_graphics::text::font_system().write().expect("view3d : police");
        let fs = verrou.raw();
        let (tampon, l, h) = tampon_banniere(texte, p, 1.0, fs);
        let cx = self.width as f32 * 0.5;
        let (bl, bh) = (l + 2.0 * p.marge_x, h + 2.0 * p.marge_y);
        let (x, y) = (cx - bl * 0.5, p.haut);
        // Le rectangle arrondi, ses bords adoucis (couverture d'un demi-pixel).
        let r = p.coin.min(bl * 0.5).min(bh * 0.5);
        let (mx, my) = (cx, y + bh * 0.5);
        let (dx0, dy0) = (bl * 0.5 - r, bh * 0.5 - r);
        for j in y.floor() as i32..(y + bh).ceil() as i32 {
            for i in x.floor() as i32..(x + bl).ceil() as i32 {
                let (px, py) = (i as f32 + 0.5 - mx, j as f32 + 0.5 - my);
                let (qx, qy) = (px.abs() - dx0, py.abs() - dy0);
                let d = qx.max(0.0).hypot(qy.max(0.0)) + qx.max(qy).min(0.0) - r;
                let couverture = (0.5 - d).clamp(0.0, 1.0);
                if couverture > 0.0 {
                    self.melanger(i, j, [fond[0], fond[1], fond[2], (fond[3] as f32 * couverture).round() as u8]);
                }
            }
        }
        // Les lignes sont centrees dans la largeur du tampon, centree dans l'image.
        let mut cache = ct::SwashCache::new();
        let (ox, oy) = ((cx - p.largeur_max * 0.5).round() as i32, (y + p.marge_y).round() as i32);
        tampon.draw(fs, &mut cache, ct::Color::rgba(encre[0], encre[1], encre[2], encre[3]), |gx, gy, gl, gh, c| {
            for j in 0..gh as i32 {
                for i in 0..gl as i32 {
                    self.melanger(ox + gx + i, oy + gy + j, [c.r(), c.g(), c.b(), c.a()]);
                }
            }
        });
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

/// La legende (`View3d::set_caption`) : taille du texte et interligne,
/// marge interieure, marge au coin (pixels logiques).
#[cfg(feature = "view3d")]
pub(crate) const LEGENDE_TAILLE: f32 = 14.0;
#[cfg(feature = "view3d")]
pub(crate) const LEGENDE_LIGNE: f32 = 18.0;
#[cfg(feature = "view3d")]
pub(crate) const LEGENDE_MARGE: f32 = 6.0;
#[cfg(feature = "view3d")]
pub(crate) const LEGENDE_COIN: f32 = 8.0;

/// Le fond et l'encre de la legende (sRGB, alpha), sur un fond clair ou sombre.
#[cfg(feature = "view3d")]
pub(crate) fn couleurs_legende(clair: bool) -> ([u8; 4], [u8; 4]) {
    if clair { ([255, 255, 255, 170], [40, 40, 48, 255]) } else { ([20, 20, 24, 150], [232, 232, 236, 255]) }
}

/// La legende mise en page a `echelle` pixels par pixel logique (police de
/// l'interface), et la taille de sa boite, marges comprises.
#[cfg(feature = "view3d")]
fn tampon_legende(texte: &str, echelle: f32, fs: &mut iced_graphics::text::cosmic_text::FontSystem) -> (iced_graphics::text::cosmic_text::Buffer, f32, f32) {
    use iced_graphics::text::cosmic_text as ct;
    let mut b = ct::Buffer::new(fs, ct::Metrics::new(LEGENDE_TAILLE * echelle, LEGENDE_LIGNE * echelle));
    b.set_size(fs, None, None);
    b.set_text(fs, texte, &ct::Attrs::new().family(ct::Family::SansSerif), ct::Shaping::Advanced, None);
    b.shape_until_scroll(fs, false);
    let (mut l, mut n) = (0.0f32, 0);
    for run in b.layout_runs() {
        l = l.max(run.line_w);
        n += 1;
    }
    let m = 2.0 * LEGENDE_MARGE * echelle;
    (b, l.ceil() + m, n.max(1) as f32 * LEGENDE_LIGNE * echelle + m)
}

/// La taille de la boite de la legende (pixels logiques, marges comprises).
#[cfg(feature = "view3d")]
pub(crate) fn taille_legende(texte: &str) -> (f32, f32) {
    let mut verrou = iced_graphics::text::font_system().write().expect("view3d : police");
    let (_, l, h) = tampon_legende(texte, 1.0, verrou.raw());
    (l, h)
}

/// Une etiquette (`View3d::set_overlay_labels`) : marges interieures,
/// rayon des coins (pixels logiques), interligne (en tailles de texte).
#[cfg(feature = "view3d")]
pub(crate) const ETIQUETTE_MARGE_X: f32 = 5.0;
#[cfg(feature = "view3d")]
pub(crate) const ETIQUETTE_MARGE_Y: f32 = 2.0;
#[cfg(feature = "view3d")]
pub(crate) const ETIQUETTE_COIN: f32 = 4.0;
#[cfg(feature = "view3d")]
pub(crate) const ETIQUETTE_LIGNE: f32 = 1.3;

/// Une etiquette mise en page a `echelle` pixels par pixel logique (police
/// de l'interface, `taille` pixels logiques), et la taille de sa boite,
/// marges comprises.
#[cfg(feature = "view3d")]
fn tampon_etiquette(texte: &str, taille: f32, echelle: f32, fs: &mut iced_graphics::text::cosmic_text::FontSystem) -> (iced_graphics::text::cosmic_text::Buffer, f32, f32) {
    use iced_graphics::text::cosmic_text as ct;
    let taille = taille.max(1.0);
    let ligne = taille * ETIQUETTE_LIGNE * echelle;
    let mut b = ct::Buffer::new(fs, ct::Metrics::new(taille * echelle, ligne));
    b.set_size(fs, None, None);
    b.set_text(fs, texte, &ct::Attrs::new().family(ct::Family::SansSerif), ct::Shaping::Advanced, None);
    b.shape_until_scroll(fs, false);
    let (mut l, mut n) = (0.0f32, 0);
    for run in b.layout_runs() {
        l = l.max(run.line_w);
        n += 1;
    }
    (b, l.ceil() + 2.0 * ETIQUETTE_MARGE_X * echelle, n.max(1) as f32 * ligne + 2.0 * ETIQUETTE_MARGE_Y * echelle)
}

/// La taille de la boite d'une etiquette (pixels logiques, marges comprises).
#[cfg(feature = "view3d")]
pub(crate) fn taille_etiquette(texte: &str, taille: f32) -> (f32, f32) {
    let mut verrou = iced_graphics::text::font_system().write().expect("view3d : police");
    let (_, l, h) = tampon_etiquette(texte, taille, 1.0, verrou.raw());
    (l, h)
}

/// La banniere (`View3d::set_banner`) dans une vue de `l` x `h` pixels
/// logiques : taille du texte et marge au haut de la vue (4 % du plus petit
/// cote, 18 au moins : 43 en 1080 x 1920 comme en 1920 x 1080), largeur ou le texte passe a la ligne
/// (80 % de la vue), marges interieures, rayon des coins. `haut` et
/// `largeur` (`set_banner_top`, `set_banner_max_width`), en parts de la
/// hauteur et de la largeur, remplacent la marge du haut et les 80 %.
#[cfg(feature = "view3d")]
pub(crate) struct PlaceBanniere {
    pub(crate) taille: f32,
    pub(crate) ligne: f32,
    pub(crate) haut: f32,
    pub(crate) largeur_max: f32,
    pub(crate) marge_x: f32,
    pub(crate) marge_y: f32,
    pub(crate) coin: f32,
}

#[cfg(feature = "view3d")]
pub(crate) fn place_banniere(l: f32, h: f32, haut: Option<f32>, largeur: Option<f32>) -> PlaceBanniere {
    let cote = l.min(h);
    let taille = (0.04 * cote).max(18.0);
    let haut = haut.map_or(taille, |f| f * h);
    let largeur_max = (largeur.unwrap_or(0.8) * l).max(taille * 4.0).min(l);
    PlaceBanniere { taille, ligne: taille * 1.3, haut, largeur_max, marge_x: taille * 0.6, marge_y: taille * 0.3, coin: taille * 0.35 }
}

/// La banniere mise en page (police de l'interface, lignes centrees dans
/// `p.largeur_max`, a la ligne aux mots), `echelle` pixels par pixel
/// logique ; et la taille du texte (sans marges) : la plus longue ligne,
/// les lignes.
#[cfg(feature = "view3d")]
fn tampon_banniere(texte: &str, p: &PlaceBanniere, echelle: f32, fs: &mut iced_graphics::text::cosmic_text::FontSystem) -> (iced_graphics::text::cosmic_text::Buffer, f32, f32) {
    use iced_graphics::text::cosmic_text as ct;
    let mut b = ct::Buffer::new(fs, ct::Metrics::new(p.taille * echelle, p.ligne * echelle));
    b.set_wrap(fs, ct::Wrap::WordOrGlyph);
    b.set_size(fs, Some(p.largeur_max * echelle), None);
    b.set_text(fs, texte, &ct::Attrs::new().family(ct::Family::SansSerif), ct::Shaping::Advanced, None);
    for ligne in b.lines.iter_mut() {
        ligne.set_align(Some(ct::Align::Center));
    }
    b.shape_until_scroll(fs, false);
    let (mut l, mut n) = (0.0f32, 0);
    for run in b.layout_runs() {
        l = l.max(run.line_w);
        n += 1;
    }
    (b, l.ceil(), n.max(1) as f32 * p.ligne * echelle)
}

/// La taille du texte de la banniere (pixels logiques, sans marges).
#[cfg(feature = "view3d")]
pub(crate) fn taille_banniere(texte: &str, p: &PlaceBanniere) -> (f32, f32) {
    let mut verrou = iced_graphics::text::font_system().write().expect("view3d : police");
    let (_, l, h) = tampon_banniere(texte, p, 1.0, verrou.raw());
    (l, h)
}

/// Les lignes de la banniere telles que la mise en page les coupe (pour les
/// ecrire une a une, centrees, a l'ecran).
#[cfg(feature = "view3d")]
pub(crate) fn lignes_banniere(texte: &str, p: &PlaceBanniere) -> Vec<String> {
    let mut verrou = iced_graphics::text::font_system().write().expect("view3d : police");
    let (tampon, _, _) = tampon_banniere(texte, p, 1.0, verrou.raw());
    tampon
        .layout_runs()
        .map(|run| match (run.glyphs.iter().map(|g| g.start).min(), run.glyphs.iter().map(|g| g.end).max()) {
            (Some(a), Some(b)) => run.text[a..b].trim().to_string(),
            _ => String::new(),
        })
        .collect()
}
