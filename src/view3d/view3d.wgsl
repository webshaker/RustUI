// Vue 3D de RustUI : faces (opaques puis translucides) et traits.
// Profondeur en Z inverse : 1 tout pres, 0 au loin (comparaison GreaterEqual).
//
// Le groupe 0 (une seule uniforme, `Frame`) est le contrat d'une future
// extension : son WGSL pourra declarer la meme structure.
// Couleurs d'entree en sRGB ; calcul en lineaire ; la sortie est encodee par
// le materiel si la cible est *Srgb, sinon ici (flags.y).

struct Frame {
    view_proj: mat4x4<f32>,
    // xyz : l'oeil.
    eye: vec4<f32>,
    // xyz : la direction du regard.
    forward: vec4<f32>,
    // xyz : vers la lumiere (fixe par rapport a la camera : en haut a gauche de l oeil).
    light: vec4<f32>,
    // Coupe : xyz normale (vers ce qui disparait), w = -dot(normale, point).
    section: vec4<f32>,
    // Couleur des coupes ; a < 0 : la couleur du maillage assombrie.
    cap: vec4<f32>,
    // x : coupe active ; y : cible sRGB ; z : orthographique ; w : recul des
    // reperes (ortho ; les traits ne sont plus decales : les faces reculent
    // selon leur pente, RECUL_FACES de Gpu.rsc).
    flags: vec4<f32>,
    // xy : la place en pixels physiques ; z : pixels physiques par pixel logique.
    size: vec4<f32>,
    // Ajouts (une extension qui declare la structure sans eux lit toujours
    // le debut) : l'inverse de view_proj ;
    inv_view_proj: mat4x4<f32>,
    // croquis : x rendu Sketch ; y lavis (0 a 1) ; z ecart des hachures (pixels
    // logiques) ; w pas du tremblement des traits (unites du monde).
    sketch: vec4<f32>,
    // xy : le coin de la place dans la cible, en pixels physiques ; z : densite
    // du croquis (1 par defaut : hachures a frame.sketch.z, traits fins).
    origin: vec4<f32>,
    // Rendu Ombree (Shadowed) : du monde vers la carte des ombres (vue du
    // soleil, profondeur 0 pres du soleil, 1 au loin) ;
    sun_view_proj: mat4x4<f32>,
    // x : ombres actives ; y : taille d'un texel de la carte (unites du
    // monde) ; z : rayon du flou (en uv de la carte) ; w : force de l'ombre.
    shadow: vec4<f32>,
    // Sol qui recoit les ombres : xy son centre, z sa demi-largeur, w force (0 : pas de sol).
    ground: vec4<f32>,
    // xyz : vers le soleil ; w : la hauteur du sol.
    sun: vec4<f32>,
    // La face de coupe (`set_section_cap_opacity`) : x son opacite (0 : la
    // matiere coupee vue par l'envers du fond, 1 : la face pleine sur le plan).
    cap_fill: vec4<f32>,
};

@group(0) @binding(0) var<uniform> frame: Frame;

struct Instance {
    @location(3) m0: vec4<f32>,
    @location(4) m1: vec4<f32>,
    @location(5) m2: vec4<f32>,
    @location(6) m3: vec4<f32>,
    @location(7) n0: vec4<f32>,
    @location(8) n1: vec4<f32>,
    @location(9) n2: vec4<f32>,
    @location(10) tint: vec4<f32>,
    // x : hors coupe ; y : surbrillance ; z : opacite du style.
    @location(11) params: vec4<f32>,
};

const SURBRILLANCE: vec3<f32> = vec3<f32>(1.0, 0.55, 0.1);

fn lineaire(c: vec3<f32>) -> vec3<f32> {
    return pow(max(c, vec3<f32>(0.0)), vec3<f32>(2.2));
}

fn sortie(c: vec3<f32>, a: f32) -> vec4<f32> {
    if frame.flags.y > 0.5 {
        return vec4<f32>(c, a);
    }
    return vec4<f32>(pow(c, vec3<f32>(1.0 / 2.2)), a);
}

fn coupe(p: vec3<f32>, params: vec4<f32>) -> bool {
    return frame.flags.x > 0.5 && params.x < 0.5 && dot(frame.section.xyz, p) + frame.section.w > 0.0;
}


// Le point du plan de coupe sur le rayon de vue qui passe par `p`.
fn point_de_coupe(p: vec3<f32>) -> vec3<f32> {
    var d = p - frame.eye.xyz;
    if frame.flags.z > 0.5 {
        d = frame.forward.xyz;
    }
    let den = dot(frame.section.xyz, d);
    if abs(den) < 1e-12 {
        return p;
    }
    return p - d * ((dot(frame.section.xyz, p) + frame.section.w) / den);
}

// La normale de la face de coupe, tournee vers l'oeil.
fn normale_de_coupe(p: vec3<f32>) -> vec3<f32> {
    var n = normalize(frame.section.xyz);
    var vers_oeil = frame.eye.xyz - p;
    if frame.flags.z > 0.5 {
        vers_oeil = -frame.forward.xyz;
    }
    if dot(n, vers_oeil) < 0.0 {
        n = -n;
    }
    return n;
}
struct FaceOut {
    @builtin(position) clip: vec4<f32>,
    @location(0) world: vec3<f32>,
    @location(1) normal: vec3<f32>,
    @location(2) color: vec4<f32>,
    @location(3) params: vec4<f32>,
    // Dans le repere de l'objet (hachures du croquis, attachees a l'objet).
    @location(4) local: vec3<f32>,
    @location(5) local_normal: vec3<f32>,
};

fn face(pos: vec3<f32>, normal: vec3<f32>, color: vec4<f32>, inst: Instance) -> FaceOut {
    let m = mat4x4<f32>(inst.m0, inst.m1, inst.m2, inst.m3);
    let n = mat3x3<f32>(inst.n0.xyz, inst.n1.xyz, inst.n2.xyz);
    let w = m * vec4<f32>(pos, 1.0);
    var o: FaceOut;
    o.clip = frame.view_proj * w;
    o.world = w.xyz;
    o.normal = n * normal;
    o.color = color * inst.tint;
    o.params = inst.params;
    o.local = pos;
    o.local_normal = normal;
    return o;
}

@vertex
fn vs_face(@location(0) pos: vec3<f32>, @location(1) normal: vec3<f32>, @location(2) color: vec4<f32>, inst: Instance) -> FaceOut {
    return face(pos, normal, color, inst);
}

// Faces translucides (Ghost) : a leur place. Elles gagnent contre la face
// opaque sur laquelle elles sont posees et perdent contre leurs traits par le
// biais de profondeur de leur pipeline (RECUL_TRANSLUCIDES, moitie de RECUL_FACES).
@vertex
fn vs_face_translucide(@location(0) pos: vec3<f32>, @location(1) normal: vec3<f32>, @location(2) color: vec4<f32>, inst: Instance) -> FaceOut {
    return face(pos, normal, color, inst);
}

@fragment
fn fs_face(v: FaceOut, @builtin(front_facing) devant: bool) -> @location(0) vec4<f32> {
    if coupe(v.world, v.params) {
        discard;
    }
    return teinte_face(v, devant, 1.0);
}

// Le monde reflete dans la direction r : un ciel et un sol en degrade (les
// couleurs du ciel du rendu RayTraced), la transition d'autant plus douce
// que la surface est rugueuse.
fn environnement(r: vec3<f32>, rugosite: f32) -> vec3<f32> {
    let large = 0.04 + 0.5 * rugosite;
    let ciel = mix(vec3<f32>(0.9, 0.92, 0.95), vec3<f32>(0.42, 0.56, 0.85), sqrt(max(r.z, 0.0)));
    let sol = vec3<f32>(0.32, 0.31, 0.3);
    return mix(sol, ciel, smoothstep(-large, large, r.z)) * 0.9;
}

// La couleur d'une face ; `soleil` : la part du soleil qui l'atteint (1 en Shaded).
fn teinte_face(v: FaceOut, devant: bool, soleil: f32) -> vec4<f32> {
    var base = lineaire(v.color.rgb);
    if v.params.y > 0.5 {
        base = mix(base, lineaire(SURBRILLANCE), 0.45);
    }
    let alpha = v.color.a * v.params.z;
    // Vu par l'arriere a travers la coupe : la matiere coupee, en aplat ;
    // melangee (frame.cap_fill.x) a la face de coupe pleine : le point du plan
    // sur le rayon de vue, eclaire avec la normale du plan, dans la couleur
    // de la piece (ou celle des coupes) ; `soleil` : la part du soleil qui
    // atteint ce point (rendu Ombree).
    if !devant && frame.flags.x > 0.5 && v.params.x < 0.5 {
        var fond = base * 0.45;
        var a = alpha;
        var plein = base;
        if frame.cap.a >= 0.0 {
            fond = lineaire(frame.cap.rgb);
            a = alpha * frame.cap.a;
            plein = fond;
        }
        let op = clamp(frame.cap_fill.x, 0.0, 1.0);
        if op > 0.0 {
            let n = normale_de_coupe(point_de_coupe(v.world));
            let ombre = mix(1.0 - frame.shadow.w, 1.0, soleil);
            let face = plein * (0.28 + 0.72 * abs(dot(n, frame.light.xyz))) * ombre;
            return sortie(mix(fond, face, op), a);
        }
        return sortie(fond, a);
    }
    // Lumiere liee a la camera, un peu en haut a gauche : les faces d un
    // cube vu en iso ne se confondent pas. Des deux cotes de la face.
    let d = abs(dot(normalize(v.normal), frame.light.xyz));
    let ombre = mix(1.0 - frame.shadow.w, 1.0, soleil);
    let plastique = base * (0.28 + 0.72 * d) * ombre;
    if v.params.w > -1e-6 && v.params.w < 1.0 {
        return sortie(plastique, alpha);
    }
    var vers_oeil = normalize(frame.eye.xyz - v.world);
    if frame.flags.z > 0.5 {
        vers_oeil = -frame.forward.xyz;
    }
    var n = normalize(v.normal);
    if dot(n, vers_oeil) < 0.0 {
        n = -n;
    }
    let r = reflect(-vers_oeil, n);
    // Verre (params.w : -transmission) : la couleur attenuee (l'opacite du
    // style est deja reduite), et le reflet du ciel selon Fresnel, fort aux
    // bords rasants.
    if v.params.w < 0.0 {
        let f = (0.04 + 0.96 * pow(1.0 - max(dot(n, vers_oeil), 0.0), 5.0)) * -v.params.w;
        let reflet = environnement(r, 0.0);
        return sortie(mix(plastique, reflet, f / max(mix(alpha, 1.0, f), 1e-3)), mix(alpha, 1.0, f));
    }
    // Metal (params.w : part en centiemes + rugosite) : le reflet d'un ciel
    // et d'un sol en degrade (comme le fond du rendu RayTraced), f0 = la
    // couleur, sans diffus ; un reflet de la lumiere, d'autant plus large que
    // la piece est rugueuse.
    let part = floor(v.params.w) / 100.0;
    let rugosite = fract(v.params.w);
    let monde = environnement(r, rugosite);
    let brillance = 2.0 / max(rugosite * rugosite, 0.002);
    let eclat = pow(max(dot(r, frame.light.xyz), 0.0), brillance) * (brillance + 2.0) / 8.0;
    let f = base + (vec3<f32>(1.0) - base) * pow(1.0 - max(dot(n, vers_oeil), 0.0), 5.0);
    let metal = f * (monde * mix(0.6, 1.0, ombre) + vec3<f32>(min(eclat, 4.0)) * ombre);
    return sortie(mix(plastique, metal, part), alpha);
}

// ---------------------------------------------------------------------------
// Rendu Ombree (frame.shadow.x) : une carte des ombres vue du soleil (passe
// de profondeur seule, vs_ombre), lue avec un flou (PCF) par les faces
// opaques (fs_face_ombre) et par le sol a z = frame.sun.w (vs_sol / fs_sol).

@group(1) @binding(2) var carte_ombres: texture_depth_2d;
@group(1) @binding(3) var comparaison: sampler_comparison;

struct OmbreOut {
    @builtin(position) clip: vec4<f32>,
    @location(0) world: vec3<f32>,
    @location(1) params: vec4<f32>,
};

@vertex
fn vs_ombre(@location(0) pos: vec3<f32>, @location(1) normal: vec3<f32>, @location(2) color: vec4<f32>, inst: Instance) -> OmbreOut {
    let m = mat4x4<f32>(inst.m0, inst.m1, inst.m2, inst.m3);
    let w = m * vec4<f32>(pos, 1.0);
    var o: OmbreOut;
    o.clip = frame.sun_view_proj * w;
    o.world = w.xyz;
    o.params = inst.params;
    return o;
}

// Ce que la coupe enleve ne porte pas d'ombre.
@fragment
fn fs_ombre(v: OmbreOut) {
    if coupe(v.world, v.params) {
        discard;
    }
}

const DISQUE: array<vec2<f32>, 16> = array<vec2<f32>, 16>(
    vec2<f32>(-0.942, -0.399), vec2<f32>(0.946, -0.769), vec2<f32>(-0.094, -0.929), vec2<f32>(0.345, 0.294),
    vec2<f32>(-0.916, 0.458), vec2<f32>(-0.815, -0.879), vec2<f32>(-0.383, 0.277), vec2<f32>(0.975, 0.756),
    vec2<f32>(0.443, -0.975), vec2<f32>(0.537, -0.474), vec2<f32>(-0.265, -0.419), vec2<f32>(0.792, 0.191),
    vec2<f32>(-0.242, 0.997), vec2<f32>(-0.814, 0.914), vec2<f32>(0.200, 0.786), vec2<f32>(0.144, -0.141),
);

// La part du soleil qui atteint `p` (0 : a l'ombre), `n` tournee vers l'observateur.
fn visibilite_soleil(p: vec3<f32>, n: vec3<f32>) -> f32 {
    let face = smoothstep(0.0, 0.12, dot(n, frame.sun.xyz));
    if face <= 0.0 {
        return 0.0;
    }
    // Decalage le long de la normale (plus le texel est grand, plus loin) : pas d'acne.
    let q = p + n * frame.shadow.y * 1.5;
    let c = frame.sun_view_proj * vec4<f32>(q, 1.0);
    let uv = c.xy * vec2<f32>(0.5, -0.5) + 0.5;
    if any(uv < vec2<f32>(0.0)) || any(uv > vec2<f32>(1.0)) || c.z > 1.0 {
        return face;
    }
    let z = c.z - 0.0005;
    var disque = DISQUE;
    var s = 0.0;
    for (var i = 0; i < 16; i = i + 1) {
        s = s + textureSampleCompareLevel(carte_ombres, comparaison, uv + disque[i] * frame.shadow.z, z);
    }
    return face * s / 16.0;
}

@fragment
fn fs_face_ombre(v: FaceOut, @builtin(front_facing) devant: bool) -> @location(0) vec4<f32> {
    if coupe(v.world, v.params) {
        discard;
    }
    var n = normalize(v.normal);
    var ici = v.world;
    if !devant {
        n = -n;
        // La matiere coupee : l'ombre recue sur le plan (face de coupe).
        if frame.flags.x > 0.5 && v.params.x < 0.5 && frame.cap_fill.x > 0.0 {
            ici = point_de_coupe(v.world);
            n = normale_de_coupe(ici);
        }
    }
    return teinte_face(v, devant, visibilite_soleil(ici, n));
}

struct SolOut {
    @builtin(position) clip: vec4<f32>,
    @location(0) world: vec3<f32>,
};

// Le sol : un carre a z = 0 autour des pieces (deux triangles).
@vertex
fn vs_sol(@builtin(vertex_index) i: u32) -> SolOut {
    var coins = array<vec2<f32>, 6>(vec2<f32>(-1.0, -1.0), vec2<f32>(1.0, -1.0), vec2<f32>(1.0, 1.0), vec2<f32>(-1.0, -1.0), vec2<f32>(1.0, 1.0), vec2<f32>(-1.0, 1.0));
    let w = vec3<f32>(frame.ground.xy + coins[i] * frame.ground.z, frame.sun.w);
    var o: SolOut;
    o.clip = frame.view_proj * vec4<f32>(w, 1.0);
    o.world = w;
    return o;
}

// Le sol ne montre que l'ombre : du noir, plus ou moins transparent.
@fragment
fn fs_sol(v: SolOut) -> @location(0) vec4<f32> {
    let ombre = 1.0 - visibilite_soleil(v.world, vec3<f32>(0.0, 0.0, 1.0));
    if ombre <= 0.002 {
        discard;
    }
    return vec4<f32>(0.0, 0.0, 0.0, ombre * frame.ground.w);
}

struct TraitOut {
    @builtin(position) clip: vec4<f32>,
    @location(0) world: vec3<f32>,
    @location(1) color: vec4<f32>,
    @location(2) params: vec4<f32>,
    // xy : direction du trait a l'ecran (pixels) ; w : pointille (0 pour les aretes :
    // leur n0 est une vraie ligne de matrice, de w nul).
    @location(3) @interpolate(flat) motif: vec4<f32>,
};

// Axes infinis (params.w) : 1 au fond, 2 devant tout. Z inverse : 1 tout
// pres, 0 au loin.
const FOND: f32 = 0.000001;

@vertex
fn vs_trait(@location(0) pos: vec3<f32>, @location(1) color: vec4<f32>, inst: Instance) -> TraitOut {
    return sommet_trait(pos, color, inst);
}

// Fil de fer (RenderStyle::Wireframe) : les cotes des triangles, lus dans les
// tampons des faces (sommets, couleurs), en traits sans motif.
@vertex
fn vs_fil(@location(0) pos: vec3<f32>, @location(1) normal: vec3<f32>, @location(2) color: vec4<f32>, inst: Instance) -> TraitOut {
    var o = sommet_trait(pos, color, inst);
    o.motif = vec4<f32>(0.0);
    return o;
}

fn sommet_trait(pos: vec3<f32>, color: vec4<f32>, inst: Instance) -> TraitOut {
    let m = mat4x4<f32>(inst.m0, inst.m1, inst.m2, inst.m3);
    let monde = (m * vec4<f32>(pos, 1.0)).xyz;
    // A sa place exacte : il passe devant sa face parce que les faces reculent
    // selon leur pente (RECUL_FACES de Gpu.rsc), et se cache sous une face
    // devant lui, meme de tres pres.
    var o: TraitOut;
    o.clip = frame.view_proj * vec4<f32>(monde, 1.0);
    if inst.params.w > 1.5 {
        o.clip.z = o.clip.w;
    } else if inst.params.w > 0.5 {
        o.clip.z = o.clip.w * FOND;
    }
    o.world = monde;
    var c = color * inst.tint;
    if inst.params.y > 0.5 {
        c = vec4<f32>(SURBRILLANCE, c.a);
    }
    o.color = c;
    o.params = inst.params;
    o.motif = inst.n0;
    return o;
}

@fragment
fn fs_trait(v: TraitOut) -> @location(0) vec4<f32> {
    return couleur_trait(v);
}

// Croquis : un trait devant la couche des fantomes (sa profondeur, en groupe
// 1), redessine net par-dessus elle ; ailleurs, rien (deja dessine).
@fragment
fn fs_trait_devant(v: TraitOut) -> @location(0) vec4<f32> {
    let z = textureLoad(profondeurs, vec2<i32>(floor(v.clip.xy)), 0);
    if z <= 0.0 || v.clip.z < z {
        discard;
    }
    return couleur_trait(v);
}

fn couleur_trait(v: TraitOut) -> vec4<f32> {
    if coupe(v.world, v.params) {
        discard;
    }
    // Pointille : 4 pixels sur 8, le long du trait.
    if v.motif.w > 0.5 && fract(dot(v.clip.xy, v.motif.xy) / 8.0) >= 0.5 {
        discard;
    }
    return sortie(lineaire(v.color.rgb), v.color.a * v.params.z);
}

// Reperes (poignees) : un carre ou un rond de taille fixe a l'ecran.
struct RepereOut {
    @builtin(position) clip: vec4<f32>,
    @location(0) coin: vec2<f32>,
    @location(1) color: vec4<f32>,
    // x : taille (pixels logiques) ; y : rond ; z : devant tout.
    @location(2) @interpolate(flat) params: vec4<f32>,
};

@vertex
fn vs_repere(@location(0) centre: vec3<f32>, @location(1) coin: vec2<f32>, @location(2) color: vec4<f32>, @location(3) params: vec4<f32>) -> RepereOut {
    // Un peu vers l'oeil, pour passer devant la face qui le porte sur toute sa
    // taille a l'ecran, meme penchee (les traits, eux, restent a leur place).
    var w = centre;
    if frame.flags.z > 0.5 {
        w = w - frame.forward.xyz * frame.flags.w;
    } else {
        w = w + (frame.eye.xyz - w) * 0.002;
    }
    var c = frame.view_proj * vec4<f32>(w, 1.0);
    let demi = params.x * frame.size.z / frame.size.xy;
    c = vec4<f32>(c.xy + coin * demi * c.w, c.z, c.w);
    if params.z > 0.5 {
        c.z = c.w;
    }
    var o: RepereOut;
    o.clip = c;
    o.coin = coin;
    o.color = color;
    o.params = params;
    return o;
}

@fragment
fn fs_repere(v: RepereOut) -> @location(0) vec4<f32> {
    var d = max(abs(v.coin.x), abs(v.coin.y));
    if v.params.y > 0.5 {
        d = length(v.coin);
    }
    if d > 1.0 {
        discard;
    }
    // Un liseré sombre d'un pixel, pour se voir sur toutes les faces.
    let bord = 1.0 - 2.0 / max(v.params.x * frame.size.z, 2.0);
    var c = lineaire(v.color.rgb);
    if d > bord {
        c = c * 0.2;
    }
    return sortie(c, v.color.a);
}

// Traits par-dessus (cadre, rapporteur, guide) : hors coupe, d'un pixel.
struct DessusOut {
    @builtin(position) clip: vec4<f32>,
    @location(0) color: vec4<f32>,
    // xy : direction du trait a l'ecran (pixels physiques) ; z : motif (0
    // plein, 1 pointille, 2 pointille seulement cache).
    @location(1) @interpolate(flat) motif: vec4<f32>,
};

@vertex
fn vs_dessus(@location(0) pos: vec3<f32>, @location(1) autre: vec3<f32>, @location(2) color: vec4<f32>, @location(3) params: vec4<f32>) -> DessusOut {
    return dessus_sommet(pos, autre, color, params);
}

fn dessus_sommet(pos: vec3<f32>, autre: vec3<f32>, color: vec4<f32>, params: vec4<f32>) -> DessusOut {
    // A sa place, comme les traits (les faces reculent selon leur pente).
    let c = frame.view_proj * vec4<f32>(pos, 1.0);
    let k = frame.view_proj * vec4<f32>(autre, 1.0);
    var dir = vec2<f32>(1.0, 0.0);
    if c.w > 0.0 && k.w > 0.0 {
        let d = (k.xy / k.w - c.xy / c.w) * vec2<f32>(frame.size.x, -frame.size.y);
        if length(d) > 1e-6 {
            dir = normalize(d);
        }
    }
    var o: DessusOut;
    o.clip = c;
    o.color = color;
    o.motif = vec4<f32>(dir, params.y, 0.0);
    return o;
}

// Trait epais : deux triangles par segment. Chaque sommet s'ecarte du trait
// d'une demi-epaisseur (params.z, pixels logiques) du cote params.x (-1 ou
// 1), et recule d'autant au-dela de son bout (les traits qui se suivent se
// rejoignent sans trou aux coins). Epaisseur constante a l'ecran.
@vertex
fn vs_dessus_epais(@location(0) pos: vec3<f32>, @location(1) autre: vec3<f32>, @location(2) color: vec4<f32>, @location(3) params: vec4<f32>) -> DessusOut {
    var o = dessus_sommet(pos, autre, color, params);
    if o.clip.w > 0.0 {
        // Direction a l'ecran en pixels physiques, Y vers le bas.
        let dir = o.motif.xy;
        let demi = params.z * frame.size.z * 0.5;
        let ecart = (vec2<f32>(-dir.y, dir.x) * params.x - dir) * demi;
        // Pixels (Y vers le bas) vers coordonnees normalisees (Y vers le haut).
        let ndc = vec2<f32>(ecart.x, -ecart.y) * 2.0 / frame.size.xy;
        o.clip = vec4<f32>(o.clip.xy + ndc * o.clip.w, o.clip.z, o.clip.w);
    }
    return o;
}

fn tiret(v: DessusOut) -> bool {
    return fract(dot(v.clip.xy, v.motif.xy) / 8.0) >= 0.5;
}

@fragment
fn fs_dessus(v: DessusOut) -> @location(0) vec4<f32> {
    if v.motif.z > 0.5 && v.motif.z < 1.5 && tiret(v) {
        discard;
    }
    return sortie(lineaire(v.color.rgb), v.color.a);
}

@fragment
fn fs_dessus_cache(v: DessusOut) -> @location(0) vec4<f32> {
    if tiret(v) {
        discard;
    }
    return sortie(lineaire(v.color.rgb), v.color.a);
}

// ---------------------------------------------------------------------------
// Rendu Croquis (frame.sketch.x) : les faces opaques ecrivent la couleur
// (papier, lavis, hachures) et leur normale (cible 1) ; puis une passe plein
// ecran trace silhouettes et aretes vives d'apres la profondeur et les
// normales, et met le papier la ou il n'y a rien.

const PAPIER: vec3<f32> = vec3<f32>(0.965, 0.955, 0.925);
const CRAYON_BLEU: vec3<f32> = vec3<f32>(0.16, 0.25, 0.52);
const ENCRE: vec3<f32> = vec3<f32>(0.08, 0.08, 0.1);

fn hachage2(p: vec2<f32>) -> f32 {
    var q = fract(vec3<f32>(p.x, p.y, p.x) * 0.1031);
    q = q + dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z);
}

fn hachage3(p: vec3<f32>) -> f32 {
    var q = fract(p * 0.1031);
    q = q + dot(q, q.zyx + 31.32);
    return fract((q.x + q.y) * q.z);
}

// Bruit de valeur, de 0 a 1.
fn bruit2(p: vec2<f32>) -> f32 {
    let i = floor(p);
    let f = fract(p);
    let u = f * f * (3.0 - 2.0 * f);
    let a = hachage2(i);
    let b = hachage2(i + vec2<f32>(1.0, 0.0));
    let c = hachage2(i + vec2<f32>(0.0, 1.0));
    let d = hachage2(i + vec2<f32>(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

fn bruit3(p: vec3<f32>) -> f32 {
    let i = floor(p);
    let f = fract(p);
    let u = f * f * (3.0 - 2.0 * f);
    let x0 = mix(hachage3(i), hachage3(i + vec3<f32>(1.0, 0.0, 0.0)), u.x);
    let x1 = mix(hachage3(i + vec3<f32>(0.0, 1.0, 0.0)), hachage3(i + vec3<f32>(1.0, 1.0, 0.0)), u.x);
    let x2 = mix(hachage3(i + vec3<f32>(0.0, 0.0, 1.0)), hachage3(i + vec3<f32>(1.0, 0.0, 1.0)), u.x);
    let x3 = mix(hachage3(i + vec3<f32>(0.0, 1.0, 1.0)), hachage3(i + vec3<f32>(1.0, 1.0, 1.0)), u.x);
    return mix(mix(x0, x1, u.y), mix(x2, x3, u.y), u.z);
}

// Le papier sous un pixel (lineaire) : grain fin, taches larges, fibres.
fn papier(px: vec2<f32>) -> vec3<f32> {
    let p = px / max(frame.size.z, 1.0);
    let grain = bruit2(p / 1.7) * 0.45 + bruit2(p / 9.0) * 0.35 + bruit2(p * vec2<f32>(0.06, 0.7)) * 0.2;
    return lineaire(PAPIER) * (0.955 + 0.045 * grain);
}

// La densite du croquis (set_sketch_density), 1 par defaut.
fn densite() -> f32 {
    return select(1.0, frame.origin.z, frame.origin.z > 0.0);
}

// Un jeu de hachures le long de la coordonnee c (unites de l'objet) : des
// droites c = k * s, s une puissance de 2 choisie pour un ecart d'environ
// frame.sketch.z * ecart pixels logiques. Entre deux octaves, une droite sur
// deux s'efface en fondu : rien ne saute au zoom, et les droites restent
// attachees a l'objet. Trait fin (0,6 pixel / densite) : un grise au crayon.
fn hachure(c: f32, ecart: f32) -> f32 {
    let fw = max(fwidth(c), 1e-12);
    let l = log2(fw * frame.sketch.z * ecart * frame.size.z);
    let s = exp2(floor(l));
    let u = c / s;
    let n = round(u);
    let d = abs(u - n) * s / fw;
    let demi = max(0.3 / densite(), 0.15) * frame.size.z;
    let net = 1.0 - smoothstep(demi - 0.5, demi + 0.5, d);
    let impair = fract(n * 0.5) > 0.25;
    return net * select(1.0, 1.0 - fract(l), impair);
}

struct CroquisOut {
    @location(0) color: vec4<f32>,
    @location(1) normal: vec4<f32>,
};

@fragment
fn fs_face_croquis(v: FaceOut, @builtin(front_facing) devant: bool) -> CroquisOut {
    var o = face_croquis(v, devant);
    o.color = sortie(o.color.rgb, 1.0);
    return o;
}

// Fantomes en croquis (Ghost, ou teinte translucide) : le meme croquis, dans
// une couche a part (couleur lineaire et opacite, normale, profondeur propre),
// derriere ce qui est deja dessine (faces opaques, traits) : la profondeur
// principale est lue. La couche est ensuite posee sur l'image (fs_fantomes).
@fragment
fn fs_face_fantome(v: FaceOut, @builtin(front_facing) devant: bool) -> CroquisOut {
    var o = face_croquis(v, devant);
    if v.clip.z < textureLoad(profondeurs, vec2<i32>(floor(v.clip.xy)), 0) {
        discard;
    }
    o.color = vec4<f32>(o.color.rgb, v.color.a * v.params.z);
    return o;
}

// Le croquis d'une face : couleur lineaire (alpha 1) et normale.
fn face_croquis(v: FaceOut, devant: bool) -> CroquisOut {
    // Les hachures d'abord (derivees : avant tout discard). Projection
    // triplanaire dans le repere de l'objet : elles le suivent.
    // Trois directions : une diagonale, l'autre, puis une troisieme (plus
    // sombre) ; puis les deux premieres resserrees (deux fois plus de droites).
    let q = v.local * 0.7071;
    var w = pow(abs(v.local_normal), vec3<f32>(4.0));
    w = w / max(w.x + w.y + w.z, 1e-6);
    let h1 = w.x * hachure(q.y + q.z, 1.0) + w.y * hachure(q.x + q.z, 1.0) + w.z * hachure(q.x + q.y, 1.0);
    let h2 = w.x * hachure(q.y - q.z, 1.0) + w.y * hachure(q.x - q.z, 1.0) + w.z * hachure(q.x - q.y, 1.0);
    let h3 = w.x * hachure(v.local.z, 1.0) + w.y * hachure(v.local.x, 1.0) + w.z * hachure(v.local.y, 1.0);
    let h4 = w.x * hachure(q.y + q.z, 0.5) + w.y * hachure(q.x + q.z, 0.5) + w.z * hachure(q.x + q.y, 0.5);
    let h5 = w.x * hachure(q.y - q.z, 0.5) + w.y * hachure(q.x - q.z, 0.5) + w.z * hachure(q.x - q.y, 0.5);
    // Les hachures de la face de coupe pleine (`cap_fill`) : sur le plan, au
    // point du rayon de vue (branche uniforme : les derivees restent valables).
    var hc = vec4<f32>(0.0);
    var hc5 = 0.0;
    if frame.flags.x > 0.5 && frame.cap_fill.x > 0.0 {
        let pc = point_de_coupe(v.world);
        let qc = pc * 0.7071;
        var wc = pow(abs(frame.section.xyz / max(length(frame.section.xyz), 1e-6)), vec3<f32>(4.0));
        wc = wc / max(wc.x + wc.y + wc.z, 1e-6);
        hc.x = wc.x * hachure(qc.y + qc.z, 1.0) + wc.y * hachure(qc.x + qc.z, 1.0) + wc.z * hachure(qc.x + qc.y, 1.0);
        hc.y = wc.x * hachure(qc.y - qc.z, 1.0) + wc.y * hachure(qc.x - qc.z, 1.0) + wc.z * hachure(qc.x - qc.y, 1.0);
        hc.z = wc.x * hachure(pc.z, 1.0) + wc.y * hachure(pc.x, 1.0) + wc.z * hachure(pc.y, 1.0);
        hc.w = wc.x * hachure(qc.y + qc.z, 0.5) + wc.y * hachure(qc.x + qc.z, 0.5) + wc.z * hachure(qc.x + qc.y, 0.5);
        hc5 = wc.x * hachure(qc.y - qc.z, 0.5) + wc.y * hachure(qc.x - qc.z, 0.5) + wc.z * hachure(qc.x - qc.y, 0.5);
    }
    if coupe(v.world, v.params) {
        discard;
    }
    let n = normalize(v.normal);
    var o: CroquisOut;
    o.normal = vec4<f32>(select(-n, n, devant) * 0.5 + 0.5, 1.0);
    var teinte = lineaire(v.color.rgb);
    // Le metal : gris clair (params.w : part en centiemes + rugosite).
    if v.params.w >= 1.0 {
        teinte = mix(teinte, lineaire(vec3<f32>(0.8)), floor(v.params.w) / 100.0);
    }
    let fond = papier(v.clip.xy);
    // La matiere coupee : un aplat lave, d'une normale a soi (un trait la cerne).
    // Melangee (frame.cap_fill.x) a la face de coupe pleine, dessinee comme
    // une face du croquis (lavis et hachures) dans la couleur de la piece.
    if !devant && frame.flags.x > 0.5 && v.params.x < 0.5 {
        var c = teinte * 0.45;
        var plein = teinte;
        if frame.cap.a >= 0.0 {
            c = lineaire(frame.cap.rgb);
            plein = c;
        }
        o.normal = vec4<f32>(normalize(frame.section.xyz) * 0.5 + 0.5, 1.0);
        var couleur = mix(fond, c, 0.5);
        let op = clamp(frame.cap_fill.x, 0.0, 1.0);
        if op > 0.0 {
            let nc = normale_de_coupe(point_de_coupe(v.world));
            let ombre_c = 1.0 - (0.28 + 0.72 * abs(dot(nc, frame.light.xyz)));
            let pp = smoothstep(vec4<f32>(0.14, 0.26, 0.38, 0.5), vec4<f32>(0.17, 0.29, 0.41, 0.53), vec4<f32>(ombre_c));
            let hh = max(max(max(hc.x * pp.x, hc.y * pp.y), max(hc.z * pp.z, hc.w * pp.w)), hc5 * smoothstep(0.62, 0.65, ombre_c));
            var face = mix(fond * mix(vec3<f32>(1.0), plein, frame.sketch.y), lineaire(CRAYON_BLEU), hh * 0.5);
            if v.params.y > 0.5 {
                face = mix(face, lineaire(SURBRILLANCE), 0.45);
            }
            couleur = mix(couleur, face, op);
        }
        o.color = vec4<f32>(couleur, 1.0);
        return o;
    }
    // Cinq paliers d'ombre : un jeu, deux croises, trois, puis les deux
    // premiers resserres ; un arrondi s'assombrit peu a peu.
    let ombre = 1.0 - (0.28 + 0.72 * abs(dot(n, frame.light.xyz)));
    let p = smoothstep(vec4<f32>(0.14, 0.26, 0.38, 0.5), vec4<f32>(0.17, 0.29, 0.41, 0.53), vec4<f32>(ombre));
    let p5 = smoothstep(0.62, 0.65, ombre);
    let h = max(max(max(h1 * p.x, h2 * p.y), max(h3 * p.z, h4 * p.w)), h5 * p5);
    let surface = fond * mix(vec3<f32>(1.0), teinte, frame.sketch.y);
    var c = mix(surface, lineaire(CRAYON_BLEU), h * 0.5);
    // La surbrillance par-dessus le lavis : franche, comme en Shaded.
    if v.params.y > 0.5 {
        c = mix(c, lineaire(SURBRILLANCE), 0.45);
    }
    o.color = vec4<f32>(c, 1.0);
    return o;
}

// Pour les contours : la profondeur et les normales du croquis, ou celles de
// la couche des fantomes (avec sa couleur, binding 2).
@group(1) @binding(0) var profondeurs: texture_depth_2d;
@group(1) @binding(1) var normales: texture_2d<f32>;
@group(1) @binding(2) var couleurs_fantomes: texture_2d<f32>;

struct PleinOut {
    @builtin(position) clip: vec4<f32>,
};

// Un triangle qui couvre toute la place.
@vertex
fn vs_plein(@builtin(vertex_index) i: u32) -> PleinOut {
    let p = vec2<f32>(f32((i << 1u) & 2u), f32(i & 2u));
    var o: PleinOut;
    o.clip = vec4<f32>(p * 2.0 - 1.0, 0.0, 1.0);
    return o;
}

fn charger_z(p: vec2<i32>) -> f32 {
    let t = vec2<i32>(textureDimensions(profondeurs));
    return textureLoad(profondeurs, clamp(p, vec2<i32>(0), t - 1), 0);
}

fn charger_n(p: vec2<i32>) -> vec3<f32> {
    let t = vec2<i32>(textureDimensions(normales));
    return textureLoad(normales, clamp(p, vec2<i32>(0), t - 1), 0).xyz * 2.0 - 1.0;
}

// Le point de la scene sous le centre du pixel p, a la profondeur z.
fn monde(p: vec2<i32>, z: f32) -> vec3<f32> {
    let c = vec2<f32>(p) + 0.5;
    let ndc = vec2<f32>((c.x - frame.origin.x) / frame.size.x * 2.0 - 1.0, 1.0 - (c.y - frame.origin.y) / frame.size.y * 2.0);
    let w = frame.inv_view_proj * vec4<f32>(ndc, z, 1.0);
    return w.xyz / w.w;
}

// Une grandeur qui varie lineairement a l'ecran sur un plan : l'eloignement
// en orthographique, son inverse en perspective.
fn eloignement(p: vec2<i32>, z: f32) -> f32 {
    let d = dot(monde(p, z) - frame.eye.xyz, frame.forward.xyz);
    if frame.flags.z > 0.5 {
        return d;
    }
    return 1.0 / max(d, 1e-9);
}

// Force d'un trait en c (pixels) : bord de la piece sur le papier, saut de
// profondeur (laplacien), pli (saut des normales), sur quatre directions a r
// pixels. D'un seul cote du saut (le trait fait r pixels, pas 2 r) : sur la
// piece au bord du papier ; ailleurs, la ou le saut est vers +o.
fn arete(c: vec2<f32>, r: f32) -> f32 {
    var axes = array<vec2<f32>, 4>(vec2<f32>(1.0, 0.0), vec2<f32>(0.0, 1.0), vec2<f32>(0.7071, 0.7071), vec2<f32>(0.7071, -0.7071));
    let pc = vec2<i32>(floor(c));
    let zc = charger_z(pc);
    let vide = zc <= 0.0;
    var dc = 0.0;
    var nc = vec3<f32>(0.0);
    if !vide {
        dc = eloignement(pc, zc);
        nc = charger_n(pc);
    }
    var e = 0.0;
    for (var k = 0; k < 4; k = k + 1) {
        let o = axes[k] * r;
        let pa = vec2<i32>(floor(c + o));
        let pb = vec2<i32>(floor(c - o));
        let za = charger_z(pa);
        let zb = charger_z(pb);
        if vide {
            continue;
        }
        if za <= 0.0 || zb <= 0.0 {
            e = 1.0;
            continue;
        }
        let da = eloignement(pa, za);
        let db = eloignement(pb, zb);
        if abs(da - dc) > abs(db - dc) {
            let lap = abs(da + db - 2.0 * dc) / max(abs(dc), 1e-12);
            e = max(e, smoothstep(0.015, 0.04, lap));
        }
        // Pli : un saut de la normale (sa derivee seconde), pas une normale
        // qui tourne vite sur une surface courbe vue en rasant. A partir
        // d'environ 14 degres (plein a 23) : les facettes d'un cylindre a 30
        // cotes (12 degres) ne ressortent pas.
        let na = charger_n(pa);
        let nb = charger_n(pb);
        if length(na - nc) > length(nb - nc) {
            let pli = length(na + nb - 2.0 * nc);
            e = max(e, smoothstep(0.24, 0.4, pli));
        }
    }
    return e;
}

// Le trait sous un pixel : sa force, la profondeur sous le pixel, et l'ancre
// (le pixel de la piece qui le porte : lui-meme, ou un voisin au bord).
struct TraitCroquis {
    e: f32,
    z: f32,
    ancre: vec2<i32>,
};

fn trait_croquis(px: vec2<f32>) -> TraitCroquis {
    var voisins = array<vec2<f32>, 8>(
        vec2<f32>(1.0, 0.0), vec2<f32>(-1.0, 0.0), vec2<f32>(0.0, 1.0), vec2<f32>(0.0, -1.0),
        vec2<f32>(1.0, 1.0), vec2<f32>(-1.0, -1.0), vec2<f32>(1.0, -1.0), vec2<f32>(-1.0, 1.0)
    );
    // Contours d'environ un pixel logique / densite (au moins un physique).
    let r = max(1.0, round(frame.size.z / densite()));
    let ici = vec2<i32>(floor(px));
    let z = charger_z(ici);
    // L'ancre du tremblement : le point de la scene sous le pixel, ou sous un
    // voisin (au bord d'une piece) ; rien sur le papier loin des pieces.
    var ancre = ici;
    var za = z;
    if za <= 0.0 {
        for (var k = 0; k < 8; k = k + 1) {
            let p = vec2<i32>(floor(px + voisins[k] * 2.0 * r));
            let zp = charger_z(p);
            if zp > 0.0 {
                ancre = p;
                za = zp;
                break;
            }
        }
    }
    var e = 0.0;
    if za > 0.0 {
        let a = monde(ancre, za) / max(frame.sketch.w, 1e-9);
        let j = vec2<f32>(bruit3(a), bruit3(a + vec3<f32>(17.3, 5.1, 9.7))) - 0.5;
        let pression = 0.65 + 0.35 * bruit3(a * 2.3 + vec3<f32>(3.1, 7.7, 1.3));
        e = arete(px + j * 0.7 * frame.size.z, r) * pression;
    }
    return TraitCroquis(e, z, ancre);
}

@fragment
fn fs_contours(v: PleinOut) -> @location(0) vec4<f32> {
    let t = trait_croquis(v.clip.xy);
    let encre = lineaire(ENCRE);
    if t.z <= 0.0 {
        return sortie(mix(papier(v.clip.xy), encre, t.e), 1.0);
    }
    return sortie(encre, t.e);
}

// La couche des fantomes posee sur l'image : son croquis et ses contours (sur
// sa propre profondeur), attenues par l'opacite de la piece. Ghost(1) : comme
// une piece pleine, Ghost(0) : rien.
@fragment
fn fs_fantomes(v: PleinOut) -> @location(0) vec4<f32> {
    let t = trait_croquis(v.clip.xy);
    let taille = vec2<i32>(textureDimensions(couleurs_fantomes));
    let ici = textureLoad(couleurs_fantomes, clamp(vec2<i32>(floor(v.clip.xy)), vec2<i32>(0), taille - 1), 0);
    let encre = lineaire(ENCRE);
    if t.z <= 0.0 {
        // Autour de la piece : son contour seul, a son opacite.
        let a = textureLoad(couleurs_fantomes, clamp(t.ancre, vec2<i32>(0), taille - 1), 0).a;
        return sortie(encre, t.e * a);
    }
    return sortie(mix(ici.rgb, encre, t.e), ici.a);
}
