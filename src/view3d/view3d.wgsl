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
    // x : coupe active ; y : cible sRGB ; z : orthographique ; w : recul des traits (ortho).
    flags: vec4<f32>,
    // xy : la place en pixels physiques ; z : pixels physiques par pixel logique.
    size: vec4<f32>,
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

struct FaceOut {
    @builtin(position) clip: vec4<f32>,
    @location(0) world: vec3<f32>,
    @location(1) normal: vec3<f32>,
    @location(2) color: vec4<f32>,
    @location(3) params: vec4<f32>,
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
    return o;
}

@vertex
fn vs_face(@location(0) pos: vec3<f32>, @location(1) normal: vec3<f32>, @location(2) color: vec4<f32>, inst: Instance) -> FaceOut {
    return face(pos, normal, color, inst);
}

// Faces translucides (Ghost) : un peu vers l'oeil, pour gagner contre la face
// opaque sur laquelle elles sont posees (moins que les traits, qui restent devant).
@vertex
fn vs_face_translucide(@location(0) pos: vec3<f32>, @location(1) normal: vec3<f32>, @location(2) color: vec4<f32>, inst: Instance) -> FaceOut {
    var o = face(pos, normal, color, inst);
    var w = o.world;
    if frame.flags.z > 0.5 {
        w = w - frame.forward.xyz * frame.flags.w * 0.5;
    } else {
        w = w + (frame.eye.xyz - w) * 0.001;
    }
    o.clip = frame.view_proj * vec4<f32>(w, 1.0);
    return o;
}

@fragment
fn fs_face(v: FaceOut, @builtin(front_facing) devant: bool) -> @location(0) vec4<f32> {
    if coupe(v.world, v.params) {
        discard;
    }
    var base = lineaire(v.color.rgb);
    if v.params.y > 0.5 {
        base = mix(base, lineaire(SURBRILLANCE), 0.45);
    }
    let alpha = v.color.a * v.params.z;
    // Vu par l'arriere a travers la coupe : la matiere coupee, en aplat.
    if !devant && frame.flags.x > 0.5 && v.params.x < 0.5 {
        if frame.cap.a < 0.0 {
            return sortie(base * 0.45, alpha);
        }
        return sortie(lineaire(frame.cap.rgb), alpha * frame.cap.a);
    }
    // Lumiere liee a la camera, un peu en haut a gauche : les faces d un
    // cube vu en iso ne se confondent pas. Des deux cotes de la face.
    let d = abs(dot(normalize(v.normal), frame.light.xyz));
    return sortie(base * (0.28 + 0.72 * d), alpha);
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
    let m = mat4x4<f32>(inst.m0, inst.m1, inst.m2, inst.m3);
    let monde = (m * vec4<f32>(pos, 1.0)).xyz;
    // Avance un peu le trait vers l'oeil : il passe devant sa face (pas de z-fighting).
    var w = monde;
    if frame.flags.z > 0.5 {
        w = w - frame.forward.xyz * frame.flags.w;
    } else {
        w = w + (frame.eye.xyz - w) * 0.002;
    }
    var o: TraitOut;
    o.clip = frame.view_proj * vec4<f32>(w, 1.0);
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
    // Comme les traits : un peu vers l'oeil, pour passer devant la face qui le porte.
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
    var w = pos;
    if frame.flags.z > 0.5 {
        w = w - frame.forward.xyz * frame.flags.w;
    } else {
        w = w + (frame.eye.xyz - w) * 0.002;
    }
    let c = frame.view_proj * vec4<f32>(w, 1.0);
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
