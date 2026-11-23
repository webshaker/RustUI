// Affichage du rendu (RenderStyle::RayTraced) : la moyenne des echantillons
// (radiance lineaire), debruitee ou non, puis ACES,
// sur toute la place. Meme uniforme que rendu.wgsl.

struct Rt {
    // Du pixel (coordonnees normalisees, profondeur) a la scene.
    inv_view_proj: mat4x4<f32>,
    // La place dans la cible (pixels physiques) : x, y, largeur, hauteur.
    viewport: vec4<f32>,
    // Le fond (lineaire), la ou les rayons ne touchent rien.
    fond: vec4<f32>,
    // Coupe : normale (vers ce qui disparait), w = -dot(normale, point).
    section: vec4<f32>,
    // Couleur des coupes ; a < 0 : la couleur de la piece assombrie.
    cap: vec4<f32>,
    // Vers le soleil (xyz) ; w : cosinus de son demi-angle.
    soleil: vec4<f32>,
    // x : decalage des rayons ; y : force de l'ombre au sol ; z : eclairement du soleil ; w : ciel.
    scene: vec4<f32>,
    // x : echantillons deja faits ; y : a faire maintenant ; z : total apres ;
    // w : 1 sol, 2 coupe, 4 cible sRGB.
    compte: vec4<u32>,
    // x : instances ; y : echantillons vises ; z : debruiteur (1 : oui).
    tailles: vec4<u32>,
};

@group(0) @binding(0) var<uniform> rt: Rt;
@group(0) @binding(1) var<storage, read> somme: array<f32>;
// Le debruiteur : son image (couleur divisee par l'albedo) et les guides.
@group(0) @binding(2) var<storage, read> filtre: array<vec4<f32>>;
@group(0) @binding(3) var<storage, read> guides: array<u32>;

struct PleinOut {
    @builtin(position) clip: vec4<f32>,
};

@vertex
fn vs_plein(@builtin(vertex_index) i: u32) -> PleinOut {
    let p = vec2<f32>(f32((i << 1u) & 2u), f32(i & 2u));
    var o: PleinOut;
    o.clip = vec4<f32>(p * 2.0 - 1.0, 0.0, 1.0);
    return o;
}

@fragment
fn fs_afficher(v: PleinOut) -> @location(0) vec4<f32> {
    let l = u32(rt.viewport.z);
    let h = u32(rt.viewport.w);
    let x = min(u32(max(v.clip.x - rt.viewport.x, 0.0)), l - 1u);
    let y = min(u32(max(v.clip.y - rt.viewport.y, 0.0)), h - 1u);
    let i = y * l + x;
    // La moyenne de la radiance lineaire.
    var c = vec3<f32>(somme[4u * i], somme[4u * i + 1u], somme[4u * i + 2u]) / f32(max(rt.compte.z, 1u));
    // Debruite tant que les echantillons sont peu nombreux, puis l'image
    // brute a l'approche du nombre vise ; pas sur le fond. Le debruiteur
    // rend une couleur comprimee (c / (1 + y)) : decomprimee ici.
    if rt.tailles.z != 0u && bitcast<f32>(guides[4u * i + 1u]) >= 0.0 {
        let part = 1.0 - smoothstep(0.25, 1.0, f32(rt.compte.z) / f32(max(rt.tailles.y, 1u)));
        let a = max(unpack4x8unorm(guides[4u * i + 2u]).rgb, vec3<f32>(0.02));
        let f = max(filtre[i].rgb, vec3<f32>(0.0));
        let y = dot(f, vec3<f32>(0.2126, 0.7152, 0.0722));
        c = mix(c, f / max(1.0 - y, 1e-3) * a, part);
    }
    // ACES, une seule fois, sur la moyenne.
    c = clamp(c * (2.51 * c + 0.03) / (c * (2.43 * c + 0.59) + 0.14), vec3<f32>(0.0), vec3<f32>(1.0));
    if (rt.compte.w & 4u) != 0u {
        return vec4<f32>(c, 1.0);
    }
    return vec4<f32>(pow(c, vec3<f32>(1.0 / 2.2)), 1.0);
}
