// Rendu de RustUI (RenderStyle::RayTraced) : lancer de rayons progressif.
// Un compute shader ajoute des echantillons a une somme par pixel (radiance
// lineaire, sans plafond) ; une passe plein ecran l'affiche (somme / nombre,
// puis ACES une seule fois). Le fond et le sol sont rendus par l'inverse
// d'ACES : a l'ecran, exactement leur couleur.
// Ciel en degrade, soleil etendu (ombres douces), deux rebonds, plastique a
// rugosite (GGX, normales visibles tirees a la Heitz) ou metal (f0 = la
// couleur), miroirs (reflets nets, de miroir en miroir), verre (refraction,
// ombres claires) ; sol a z = fond.w qui ne
// recoit que les ombres.

struct Rt {
    // Du pixel (coordonnees normalisees, profondeur) a la scene.
    inv_view_proj: mat4x4<f32>,
    // La place dans la cible (pixels physiques) : x, y, largeur, hauteur.
    viewport: vec4<f32>,
    // Le fond (lineaire), la ou les rayons ne touchent rien ; w : la hauteur du sol.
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
    // w : 1 sol, 2 coupe, 4 cible sRGB ; bits 8 a 23 : l'opacite du sol (sur 65535).
    compte: vec4<u32>,
    // x : instances ; y : echantillons vises ; z : debruiteur (1 : oui).
    tailles: vec4<u32>,
    // La face de coupe : x son opacite (0 : la matiere coupee vue par l'envers
    // du fond ; 1 : la face pleine sur le plan ; entre les deux, au hasard).
    remplissage: vec4<f32>,
    // x : lumieres ; y : la graine de l'image (`set_raytrace_seed`), melangee ; 0 : la suite d'origine.
    reglages: vec4<u32>,
    // La lentille : x son rayon (0 : aucune) ; y la distance de mise au
    // point ; z celle du plan proche, d'ou partent les rayons (le long du regard).
    optique: vec4<f32>,
    // Le regard ; la droite et le haut de l'image, longs du rayon de la lentille.
    avant: vec4<f32>,
    lentille_u: vec4<f32>,
    lentille_v: vec4<f32>,
    lampes: array<Lampe, 32>,
};

// Une lumiere rectangulaire (`RectLight`).
struct Lampe {
    // w : son aire.
    centre: vec4<f32>,
    // Vers ce qu'elle eclaire ; w : 1, les deux cotes.
    normale: vec4<f32>,
    // Les demi-cotes, et de quoi trouver un point dessus : dot(q, du) et
    // dot(q, dv) vont de -1 a 1 sur la lumiere (q : depuis le centre).
    u: vec4<f32>,
    v: vec4<f32>,
    du: vec4<f32>,
    dv: vec4<f32>,
    // Sa radiance (lineaire, exposition comprise) ; w : sa luminance.
    couleur: vec4<f32>,
};

struct Noeud {
    min: vec3<f32>,
    premier: u32,
    max: vec3<f32>,
    nombre: u32,
};

struct Sommet {
    p: vec3<f32>,
    couleur: u32,
    n: vec3<f32>,
    rien: u32,
};

struct Instance {
    // De la scene au repere de l'objet.
    inv: mat4x4<f32>,
    teinte: vec4<f32>,
    // x : rugosite ; y : speculaire ; z : surbrillance ; w : hors coupe.
    materiau: vec4<f32>,
    // x : premier noeud ; y : premier triangle ; z : premier sommet.
    decalages: vec4<u32>,
    // x : metallic ; y : transmission ; z : indice de refraction ; w : la
    // clarte (1 - `Material::tint` ; 0 : le verre teinte par sa couleur).
    optique: vec4<f32>,
};

@group(0) @binding(0) var<uniform> rt: Rt;
@group(0) @binding(1) var<storage, read> noeuds: array<Noeud>;
@group(0) @binding(2) var<storage, read> triangles: array<vec4<u32>>;
@group(0) @binding(3) var<storage, read> sommets: array<Sommet>;
@group(0) @binding(4) var<storage, read> instances: array<Instance>;
@group(0) @binding(5) var<storage, read> dessus: array<Noeud>;
// Par pixel : la somme des echantillons (rgb) et celle de leur luminance
// comprimee (y / (1 + y), divisee par l'albedo) : pour le debruiteur.
@group(0) @binding(6) var<storage, read_write> somme: array<f32>;
// Par pixel : normale (pack2x16snorm de l'octaedre), distance (f32), albedo
// (pack4x8unorm), somme des carres de la luminance comprimee (f32) : pour le
// debruiteur.
@group(0) @binding(7) var<storage, read_write> guides: array<u32>;

const PI: f32 = 3.14159265;
const SURBRILLANCE: vec3<f32> = vec3<f32>(1.0, 0.55, 0.1);

fn lineaire(c: vec3<f32>) -> vec3<f32> {
    return pow(max(c, vec3<f32>(0.0)), vec3<f32>(2.2));
}

// Hasard : PCG.
var<private> graine: u32;
// Le premier impact du dernier echantillon (guides du debruiteur) : normale,
// distance (< 0 : rien touche, le fond), albedo.
var<private> g_n: vec3<f32>;
var<private> g_t: f32;
var<private> g_albedo: vec3<f32>;
// Ce que laisse passer un rayon d'ombre (verre traverse).
var<private> g_passe: vec3<f32>;
// La suite stratifiee du pixel (decalage fixe + indice de l'echantillon
// x nombre d'or) : le choix reflexion / refraction d'une vitre vue de l'oeil.
var<private> g_strate: f32;
// Les guides vus au travers de voiles : l'albedo des voiles traverses, et la
// part de ce qui est derriere (`guider`).
var<private> g_voile: vec3<f32>;
var<private> g_reste: f32;

// Ce que la lumiere garde a chaque passage d'une face : la racine de la
// teinte (la teinte entiere pour une piece traversee), jusqu'a rien de
// change pour une clarte de 1.
fn teinte_du_passage(teinte: vec3<f32>, clarte: f32) -> vec3<f32> {
    return mix(sqrt(teinte), vec3<f32>(1.0), clarte);
}

// Un voile : une clarte, et un indice de 1 ; on voit tout droit au travers.
fn voile(optique: vec4<f32>) -> bool {
    return optique.y > 0.0 && optique.w > 0.0 && optique.z == 1.0;
}

fn hasard() -> f32 {
    graine = graine * 747796405u + 2891336453u;
    var w = ((graine >> ((graine >> 28u) + 4u)) ^ graine) * 277803737u;
    w = (w >> 22u) ^ w;
    return f32(w) / 4294967296.0;
}

fn melanger(x: u32) -> u32 {
    var v = x * 747796405u + 2891336453u;
    v = ((v >> ((v >> 28u) + 4u)) ^ v) * 277803737u;
    return (v >> 22u) ^ v;
}

// Une base autour de n.
fn base(n: vec3<f32>) -> mat3x3<f32> {
    let s = select(-1.0, 1.0, n.z >= 0.0);
    let a = -1.0 / (s + n.z);
    let b = n.x * n.y * a;
    return mat3x3<f32>(vec3<f32>(1.0 + s * n.x * n.x * a, s * b, -s * n.x), vec3<f32>(b, s + n.y * n.y * a, -n.y), n);
}

fn cosinus_hemisphere(n: vec3<f32>) -> vec3<f32> {
    let u = hasard();
    let v = hasard();
    let r = sqrt(u);
    let phi = 2.0 * PI * v;
    return base(n) * vec3<f32>(r * cos(phi), r * sin(phi), sqrt(max(0.0, 1.0 - u)));
}

// Une direction dans le cone de demi-angle de cosinus c autour de d.
fn dans_le_cone(d: vec3<f32>, c: f32) -> vec3<f32> {
    let u = hasard();
    let v = hasard();
    let z = 1.0 - u * (1.0 - c);
    let r = sqrt(max(0.0, 1.0 - z * z));
    let phi = 2.0 * PI * v;
    return base(d) * vec3<f32>(r * cos(phi), r * sin(phi), z);
}

fn ciel(d: vec3<f32>) -> vec3<f32> {
    let h = d.z;
    if h < 0.0 {
        return vec3<f32>(0.32, 0.31, 0.3) * rt.scene.w;
    }
    let zenith = vec3<f32>(0.42, 0.56, 0.85);
    let horizon = vec3<f32>(0.9, 0.92, 0.95);
    return mix(horizon, zenith, sqrt(h)) * rt.scene.w;
}

fn coupe(p: vec3<f32>, hors_coupe: f32) -> bool {
    return (rt.compte.w & 2u) != 0u && hors_coupe < 0.5 && dot(rt.section.xyz, p) + rt.section.w > 0.0;
}

// Boite contre rayon (inverse de la direction) : distance d'entree, ou -1.
fn boite(n: Noeud, o: vec3<f32>, inv: vec3<f32>, tmax: f32) -> f32 {
    let t0 = (n.min - o) * inv;
    let t1 = (n.max - o) * inv;
    let a = min(t0, t1);
    let b = max(t0, t1);
    let entree = max(max(a.x, a.y), max(a.z, 0.0));
    let sortie = min(min(b.x, b.y), min(b.z, tmax));
    if entree <= sortie {
        return entree;
    }
    return -1.0;
}

struct Touche {
    t: f32,
    instance: u32,
    triangle: u32,
    u: f32,
    v: f32,
};

// Les triangles d'une instance. `ow`, `dw` : le rayon dans la scene (pour la coupe).
fn dans_l_instance(k: u32, ow: vec3<f32>, dw: vec3<f32>, meilleur: ptr<function, Touche>, ombre: bool) -> bool {
    let inst = instances[k];
    let o = (inst.inv * vec4<f32>(ow, 1.0)).xyz;
    let d = (inst.inv * vec4<f32>(dw, 0.0)).xyz;
    let inv = 1.0 / d;
    var pile: array<u32, 40>;
    var haut = 1u;
    pile[0] = inst.decalages.x;
    var trouve = false;
    loop {
        if haut == 0u {
            break;
        }
        haut = haut - 1u;
        let n = noeuds[pile[haut]];
        if boite(n, o, inv, (*meilleur).t) < 0.0 {
            continue;
        }
        if n.nombre == 0u {
            let a = inst.decalages.x + n.premier;
            let ea = boite(noeuds[a], o, inv, (*meilleur).t);
            let eb = boite(noeuds[a + 1u], o, inv, (*meilleur).t);
            // Le plus proche en dernier : depile le premier.
            if ea >= 0.0 && eb >= 0.0 {
                if ea < eb {
                    pile[haut] = a + 1u;
                    pile[haut + 1u] = a;
                } else {
                    pile[haut] = a;
                    pile[haut + 1u] = a + 1u;
                }
                haut = min(haut + 2u, 39u);
            } else if ea >= 0.0 {
                pile[haut] = a;
                haut = haut + 1u;
            } else if eb >= 0.0 {
                pile[haut] = a + 1u;
                haut = haut + 1u;
            }
            continue;
        }
        for (var j = 0u; j < n.nombre; j = j + 1u) {
            let it = inst.decalages.y + n.premier + j;
            let tri = triangles[it];
            let p0 = sommets[inst.decalages.z + tri.x].p;
            let p1 = sommets[inst.decalages.z + tri.y].p;
            let p2 = sommets[inst.decalages.z + tri.z].p;
            let e1 = p1 - p0;
            let e2 = p2 - p0;
            let q = cross(d, e2);
            let det = dot(e1, q);
            if abs(det) < 1e-20 {
                continue;
            }
            let f = 1.0 / det;
            let s = o - p0;
            let u = f * dot(s, q);
            if u < 0.0 || u > 1.0 {
                continue;
            }
            let r = cross(s, e1);
            let v = f * dot(d, r);
            if v < 0.0 || u + v > 1.0 {
                continue;
            }
            let t = f * dot(e2, r);
            if t <= rt.scene.x || t >= (*meilleur).t {
                continue;
            }
            if coupe(ow + dw * t, inst.materiau.w) {
                continue;
            }
            // Un rayon d'ombre traverse le verre, attenue (sans s'arreter) :
            // a chaque passage, transmission x racine de la teinte (la teinte
            // entiere pour une piece traversee) x (1 - Fresnel). Chaque
            // triangle du chemin n'est vu qu'une fois : l'ordre est indifferent.
            if ombre && inst.optique.y > 0.0 {
                let cn = abs(dot(normalize(cross(e1, e2)), normalize(d)));
                let r0 = (inst.optique.z - 1.0) / (inst.optique.z + 1.0);
                var fr = r0 * r0 + (1.0 - r0 * r0) * pow(1.0 - cn, 5.0);
                if voile(inst.optique) {
                    fr = 0.0;
                }
                let w = 1.0 - u - v;
                let c0 = sommets[inst.decalages.z + tri.x].couleur;
                let c1 = sommets[inst.decalages.z + tri.y].couleur;
                let c2 = sommets[inst.decalages.z + tri.z].couleur;
                let teinte = lineaire(deballer(c0) * w + deballer(c1) * u + deballer(c2) * v) * lineaire(inst.teinte.rgb);
                g_passe = g_passe * inst.optique.y * teinte_du_passage(teinte, inst.optique.w) * (1.0 - fr);
                if max(g_passe.x, max(g_passe.y, g_passe.z)) < 1e-3 {
                    *meilleur = Touche(t, k, it, u, v);
                    return true;
                }
                continue;
            }
            *meilleur = Touche(t, k, it, u, v);
            trouve = true;
            if ombre {
                return true;
            }
        }
    }
    return trouve;
}

// Un point de l'objet, dans la scene : l'inverse de `inv` (affine), par les
// cofacteurs.
fn vers_la_scene(inv: mat4x4<f32>, p: vec3<f32>) -> vec3<f32> {
    let a = mat3x3<f32>(inv[0].xyz, inv[1].xyz, inv[2].xyz);
    let c = transpose(mat3x3<f32>(cross(a[1], a[2]), cross(a[2], a[0]), cross(a[0], a[1])));
    return c * (p - inv[3].xyz) / dot(a[0], cross(a[1], a[2]));
}

// Le plus proche le long du rayon (ou le premier, pour une ombre).
fn lancer(o: vec3<f32>, d: vec3<f32>, tmax: f32, ombre: bool) -> Touche {
    var meilleur = Touche(tmax, 0xffffffffu, 0u, 0.0, 0.0);
    if rt.tailles.x == 0u {
        return meilleur;
    }
    let inv = 1.0 / d;
    var pile: array<u32, 32>;
    var haut = 1u;
    pile[0] = 0u;
    loop {
        if haut == 0u {
            break;
        }
        haut = haut - 1u;
        let n = dessus[pile[haut]];
        if boite(n, o, inv, meilleur.t) < 0.0 {
            continue;
        }
        if n.nombre == 0u {
            pile[haut] = n.premier;
            pile[haut + 1u] = n.premier + 1u;
            haut = min(haut + 2u, 31u);
            continue;
        }
        for (var j = 0u; j < n.nombre; j = j + 1u) {
            if dans_l_instance(n.premier + j, o, d, &meilleur, ombre) && ombre {
                return meilleur;
            }
        }
    }
    return meilleur;
}

// Ce qu'un rayon d'ombre laisse passer : 0 s'il rencontre une piece opaque,
// sinon ce que les verres traverses laissent passer (1 sans verre).
fn passe(o: vec3<f32>, d: vec3<f32>) -> vec3<f32> {
    g_passe = vec3<f32>(1.0);
    if lancer(o, d, 1e30, true).instance != 0xffffffffu {
        return vec3<f32>(0.0);
    }
    return g_passe;
}

// Le poids d'une lumiere dans le tirage, pour un point `p` de normale `n` :
// sa puissance, attenuee par la distance a son point le plus proche. Jamais 0
// si un de ses points peut eclairer p (sinon l'image serait trop sombre) : 0
// seulement derriere elle, ou si elle est entiere sous l'horizon de p.
fn poids_lampe(k: u32, p: vec3<f32>, n: vec3<f32>) -> f32 {
    let q = p - rt.lampes[k].centre.xyz;
    let aire = rt.lampes[k].centre.w;
    let u = rt.lampes[k].u.xyz;
    let v = rt.lampes[k].v.xyz;
    if rt.lampes[k].normale.w < 0.5 && dot(q, rt.lampes[k].normale.xyz) <= 0.0 {
        return 0.0;
    }
    if abs(dot(n, u)) + abs(dot(n, v)) - dot(n, q) <= 0.0 {
        return 0.0;
    }
    let r = q - u * clamp(dot(q, rt.lampes[k].du.xyz), -1.0, 1.0) - v * clamp(dot(q, rt.lampes[k].dv.xyz), -1.0, 1.0);
    return rt.lampes[k].couleur.w * aire / (dot(r, r) + aire);
}

struct Choix {
    // 0xffffffff : aucune.
    lampe: u32,
    // La densite du tirage de la direction (par angle solide).
    densite: f32,
    distance: f32,
    d: vec3<f32>,
};

// La densite par angle solide d'un point de la lumiere k, a la distance t
// dans la direction d, la lumiere etant tiree avec la probabilite prob.
fn densite_lampe(k: u32, prob: f32, d: vec3<f32>, t: f32) -> f32 {
    return prob * t * t / (rt.lampes[k].centre.w * max(abs(dot(d, rt.lampes[k].normale.xyz)), 1e-9));
}

// Une seule lumiere par impact, tiree selon son poids, puis un point dessus :
// le cout ne grandit presque pas avec leur nombre.
fn tirer_lampe(p: vec3<f32>, n: vec3<f32>) -> Choix {
    var c = Choix(0xffffffffu, 0.0, 0.0, n);
    var total = 0.0;
    var poids = 0.0;
    var x = hasard();
    let s = hasard() * 2.0 - 1.0;
    let r = hasard() * 2.0 - 1.0;
    for (var k = 0u; k < rt.reglages.x; k = k + 1u) {
        let w = poids_lampe(k, p, n);
        if w <= 0.0 {
            continue;
        }
        total = total + w;
        let part = w / total;
        if x < part {
            c.lampe = k;
            poids = w;
            x = x / part;
        } else {
            x = (x - part) / (1.0 - part);
        }
    }
    if c.lampe == 0xffffffffu {
        return c;
    }
    let q = rt.lampes[c.lampe].centre.xyz + rt.lampes[c.lampe].u.xyz * s + rt.lampes[c.lampe].v.xyz * r - p;
    c.distance = length(q);
    c.d = q / max(c.distance, 1e-20);
    if rt.lampes[c.lampe].normale.w < 0.5 && dot(c.d, rt.lampes[c.lampe].normale.xyz) >= 0.0 {
        c.lampe = 0xffffffffu;
        return c;
    }
    c.densite = densite_lampe(c.lampe, poids / total, c.d, c.distance);
    return c;
}

// La densite qu'aurait donnee tirer_lampe(p, n) a la direction d, qui
// rencontre la lumiere k a la distance t.
fn densite_du_tirage(k: u32, p: vec3<f32>, n: vec3<f32>, d: vec3<f32>, t: f32) -> f32 {
    var total = 0.0;
    for (var j = 0u; j < rt.reglages.x; j = j + 1u) {
        total = total + poids_lampe(j, p, n);
    }
    return densite_lampe(k, poids_lampe(k, p, n) / max(total, 1e-30), d, t);
}

struct Vue {
    t: f32,
    lampe: u32,
};

// La premiere lumiere le long du rayon, entre tmin et tmax.
fn toucher_lampes(o: vec3<f32>, d: vec3<f32>, tmin: f32, tmax: f32) -> Vue {
    var vue = Vue(tmax, 0xffffffffu);
    for (var k = 0u; k < rt.reglages.x; k = k + 1u) {
        let nl = rt.lampes[k].normale;
        let c = dot(d, nl.xyz);
        if abs(c) < 1e-9 || (nl.w < 0.5 && c > 0.0) {
            continue;
        }
        let t = dot(rt.lampes[k].centre.xyz - o, nl.xyz) / c;
        if t <= tmin || t >= vue.t {
            continue;
        }
        let q = o + d * t - rt.lampes[k].centre.xyz;
        if abs(dot(q, rt.lampes[k].du.xyz)) <= 1.0 && abs(dot(q, rt.lampes[k].dv.xyz)) <= 1.0 {
            vue = Vue(t, k);
        }
    }
    return vue;
}

// Ce qui arrive en p de la lumiere tiree : 0 si une piece ou une autre
// lumiere la cache, attenue par les verres traverses.
fn passe_lampe(p: vec3<f32>, c: Choix) -> vec3<f32> {
    // Une lumiere posee contre une paroi n'est pas cachee par elle.
    let tmax = c.distance - 2.0 * rt.scene.x;
    if toucher_lampes(p, c.d, rt.scene.x, tmax).lampe != 0xffffffffu {
        return vec3<f32>(0.0);
    }
    g_passe = vec3<f32>(1.0);
    if lancer(p, c.d, tmax, true).instance != 0xffffffffu {
        return vec3<f32>(0.0);
    }
    return g_passe;
}

// La densite (par angle solide) du reflet tire par vndf, de normale h.
fn densite_reflet(n: vec3<f32>, v: vec3<f32>, h: vec3<f32>, a: f32) -> f32 {
    let nh = max(dot(n, h), 0.0);
    let nv = max(dot(n, v), 1e-4);
    let a2 = a * a;
    let dd = nh * nh * (a2 - 1.0) + 1.0;
    return a2 / (PI * dd * dd) / ((1.0 + lambda_(nv, a)) * 4.0 * nv);
}

// Deux tirages peuvent trouver une lumiere : celui des lumieres et celui du
// rebond. La part de celui de densite x quand l'autre a la densite y (les
// deux parts font 1 : rien n'est compte deux fois).
fn part_du_tirage(x: f32, y: f32) -> f32 {
    let r = y / max(x, 1e-30);
    return 1.0 / (1.0 + min(r * r, 1e30));
}

// Smith (GGX) : Lambda pour une direction de cosinus c a la normale.
fn lambda_(c: f32, a: f32) -> f32 {
    let c2 = max(c * c, 1e-8);
    return 0.5 * (sqrt(1.0 + a * a * (1.0 - c2) / c2) - 1.0);
}

// Microfacettes (GGX, Smith correle en hauteur) : le terme speculaire pour l.
fn ggx(n: vec3<f32>, v: vec3<f32>, l: vec3<f32>, a: f32, f0: f32) -> f32 {
    let h = normalize(v + l);
    let nh = max(dot(n, h), 0.0);
    let nv = max(dot(n, v), 1e-4);
    let nl = max(dot(n, l), 1e-4);
    let a2 = a * a;
    let dd = nh * nh * (a2 - 1.0) + 1.0;
    let dist = a2 / (PI * dd * dd);
    let g = 1.0 / (1.0 + lambda_(nv, a) + lambda_(nl, a));
    let f = f0 + (1.0 - f0) * pow(1.0 - max(dot(v, h), 0.0), 5.0);
    return dist * g * f / (4.0 * nv * nl);
}

// Une normale de microfacette visible depuis ve (repere local, normale z),
// GGX de parametre a (Heitz 2018, « Sampling the GGX Distribution of
// Visible Normals »).
fn vndf(ve: vec3<f32>, a: f32) -> vec3<f32> {
    let vh = normalize(vec3<f32>(a * ve.x, a * ve.y, ve.z));
    let l2 = vh.x * vh.x + vh.y * vh.y;
    var t1 = vec3<f32>(1.0, 0.0, 0.0);
    if l2 > 0.0 {
        t1 = vec3<f32>(-vh.y, vh.x, 0.0) * inverseSqrt(l2);
    }
    let t2 = cross(vh, t1);
    let r = sqrt(hasard());
    let phi = 2.0 * PI * hasard();
    let p1 = r * cos(phi);
    let s = 0.5 * (1.0 + vh.z);
    let p2 = (1.0 - s) * sqrt(max(0.0, 1.0 - p1 * p1)) + s * r * sin(phi);
    let nh = p1 * t1 + p2 * t2 + sqrt(max(0.0, 1.0 - p1 * p1 - p2 * p2)) * vh;
    return normalize(vec3<f32>(a * nh.x, a * nh.y, max(1e-6, nh.z)));
}

// ACES (ajustement de Narkowicz), et son inverse sur 0 a 1.
fn aces(x: vec3<f32>) -> vec3<f32> {
    return clamp(x * (2.51 * x + 0.03) / (x * (2.43 * x + 0.59) + 0.14), vec3<f32>(0.0), vec3<f32>(1.0));
}

fn aces_inverse(y0: vec3<f32>) -> vec3<f32> {
    let y = clamp(y0, vec3<f32>(0.0), vec3<f32>(0.999));
    let a = 2.43 * y - 2.51;
    let b = 0.59 * y - 0.03;
    let c = 0.14 * y;
    return (-b - sqrt(max(b * b - 4.0 * a * c, vec3<f32>(0.0)))) / (2.0 * a);
}

fn luminance(c: vec3<f32>) -> f32 {
    return dot(c, vec3<f32>(0.2126, 0.7152, 0.0722));
}

fn deballer(c: u32) -> vec3<f32> {
    return vec3<f32>(f32(c & 255u), f32((c >> 8u) & 255u), f32((c >> 16u) & 255u)) / 255.0;
}

// Au-dela du premier impact, une contribution d'un echantillon est plafonnee
// (luminance PLAFOND : quelques fois un blanc eclaire par le soleil) : les
// rares chemins enormes (diffus, puis speculaire etroit, puis soleil) ne
// font plus de lucioles. Le premier impact (direct) n'est pas plafonne.
const PLAFOND: f32 = 4.0;

fn plafond(c: vec3<f32>, rebond: i32) -> vec3<f32> {
    let y = luminance(c);
    if rebond == 0 || y <= PLAFOND {
        return c;
    }
    return c * (PLAFOND / y);
}

// Fresnel de Schlick, f0 colore (metal).
fn fresnel3(f0: vec3<f32>, c: f32) -> vec3<f32> {
    return f0 + (vec3<f32>(1.0) - f0) * pow(1.0 - max(c, 0.0), 5.0);
}

// Un miroir : metal (metallic au moins 0,99) presque poli (rugosite sous
// SEUIL_MIROIR). Le long d'une chaine de miroirs depuis l'oeil, l'image vue
// reste celle d'un premier impact : ni regularisation, ni plafond, et le
// soleil se voit (disque) au lieu d'etre echantillonne (son lobe serait trop
// etroit : des lucioles).
const SEUIL_MIROIR: f32 = 0.1;
// Les reflets de miroir en miroir et les passages par le verre, en plus des
// trois rebonds.
const MIROIRS_MAX: i32 = 12;

// Une reflexion de Householder (le miroir de normale n) : x - 2 (n.x) n.
fn symetrie(n: vec3<f32>) -> mat3x3<f32> {
    return mat3x3<f32>(vec3<f32>(1.0, 0.0, 0.0) - 2.0 * n.x * n, vec3<f32>(0.0, 1.0, 0.0) - 2.0 * n.y * n, vec3<f32>(0.0, 0.0, 1.0) - 2.0 * n.z * n);
}

// Un echantillon du pixel : la radiance lineaire. `guide` : celui qui donne
// les guides du debruiteur.
fn echantillon(px: vec2<f32>, guide: bool) -> vec3<f32> {
    let ndc = vec2<f32>(px.x / rt.viewport.z * 2.0 - 1.0, 1.0 - px.y / rt.viewport.w * 2.0);
    let a = rt.inv_view_proj * vec4<f32>(ndc, 1.0, 1.0);
    let b = rt.inv_view_proj * vec4<f32>(ndc, 0.0, 1.0);
    var o = a.xyz / a.w;
    var d = normalize(b.xyz / b.w - o);
    // Le recul du plan proche a l'oeil, le long du rayon.
    var recul = 0.0;
    if rt.reglages.x > 0u {
        recul = rt.optique.z / dot(d, rt.avant.xyz);
    }
    // La lentille : le rayon part d'un point de son disque et passe la ou
    // celui du centre traverse le plan de mise au point. Celui des guides du
    // debruiteur passe par le centre (des guides nets).
    if rt.optique.x > 0.0 && !guide {
        let ca = dot(d, rt.avant.xyz);
        let foyer = o + d * ((rt.optique.y - rt.optique.z) / ca);
        let r = sqrt(hasard());
        let phi = 2.0 * PI * hasard();
        let oeil = o - d * (rt.optique.z / ca) + rt.lentille_u.xyz * (r * cos(phi)) + rt.lentille_v.xyz * (r * sin(phi));
        d = normalize(foyer - oeil);
        recul = rt.optique.z / dot(d, rt.avant.xyz);
        o = oeil + d * recul;
    }
    // Les lumieres : la densite du dernier rebond, s'il part d'un point ou
    // une lumiere a deja ete tiree (celle qu'il touche se partage alors
    // entre les deux tirages) ; -1 : aucune ne l'a ete depuis l'oeil (elle
    // compte entiere) ; 0 : deja comptee, au travers du verre. Et la normale
    // de ce point.
    var densite = -1.0;
    var n_depart = vec3<f32>(0.0, 0.0, 1.0);
    var lumiere = vec3<f32>(0.0);
    var poids = vec3<f32>(1.0);
    // La rugosite minimale du chemin (regularisation) : elle ne fait que
    // croitre ; 0,3 des le premier rebond, 0,5 apres un rebond diffus,
    // et au moins celle du lobe speculaire precedent. Les miroirs du debut du
    // chemin n'y comptent pas.
    var rugosite_min = 0.0;
    let eps = rt.scene.x;
    g_t = -1.0;
    g_n = vec3<f32>(0.0, 0.0, 1.0);
    g_albedo = rt.fond.rgb;
    // Les miroirs traverses depuis l'oeil : leur nombre, la longueur du
    // chemin, et la symetrie qui envoie l'image vue sur sa place virtuelle,
    // derriere le miroir (les guides du debruiteur : l'image reste nette).
    var miroirs = 0;
    var parcours = 0.0;
    var virtuel = mat3x3<f32>(vec3<f32>(1.0, 0.0, 0.0), vec3<f32>(0.0, 1.0, 0.0), vec3<f32>(0.0, 0.0, 1.0));
    // Les passages par le verre plus loin dans le chemin : pas des rebonds.
    var passages = 0;
    // Rien que des voiles depuis l'oeil : le rayon va tout droit.
    var droit = true;
    g_voile = vec3<f32>(0.0);
    g_reste = 1.0;
    for (var rebond = 0; rebond - miroirs - passages < 3 && rebond < 3 + MIROIRS_MAX; rebond = rebond + 1) {
        // Le rebond compte a partir du premier impact qui n'est ni un miroir
        // ni une vitre ; les passages par le verre n'y comptent pas.
        let apparent = rebond - miroirs - passages;
        let t = lancer(o, d, 1e30, false);
        var vue = Vue(1e30, 0xffffffffu);
        if rt.reglages.x > 0u {
            var tmin = eps;
            if rebond == 0 {
                // Depuis l'oeil : le plan proche ne serre que les pieces.
                tmin = min(eps, eps - recul);
            }
            vue = toucher_lampes(o, d, tmin, min(t.t + 2.0 * eps, 1e30));
        }
        // Le sol (premier rayon, ou vu dans un miroir) : il ne recoit que les
        // ombres. Translucide (en fondu) : le rayon s'y arrete avec la
        // probabilite de son opacite, sinon il passe ; l'accumulation donne
        // le melange de la scene avec et sans sol. Opaque : pas de tirage.
        // Le tirage seulement s'il est translucide : opaque, la suite des
        // nombres du hasard (et l'image) reste celle d'avant.
        let opacite_sol = (rt.compte.w >> 8u) & 0xffffu;
        var au_sol = apparent == 0 && (rt.compte.w & 1u) != 0u && d.z < 0.0 && o.z > rt.fond.w;
        if au_sol && opacite_sol < 65535u {
            au_sol = hasard() * 65535.0 < f32(opacite_sol);
        }
        if au_sol {
            let ts = (rt.fond.w - o.z) / d.z;
            if ts < t.t && ts < vue.t {
                let p = o + d * ts;
                let z = vec3<f32>(0.0, 0.0, 1.0);
                let ls = dans_le_cone(rt.soleil.xyz, rt.soleil.w);
                let ws = rt.scene.z * max(ls.z, 0.0);
                let vu_s = passe(p + z * eps, ls);
                let soleil_vu = max(vu_s.x, max(vu_s.y, vu_s.z));
                let lc = cosinus_hemisphere(z);
                let vu_c = passe(p + z * eps, lc);
                let ciel_vu = max(vu_c.x, max(vu_c.y, vu_c.z));
                let wc = rt.scene.w * 1.2;
                var eclaire = ws * soleil_vu + wc * ciel_vu;
                var possible = ws + wc;
                if rt.reglages.x > 0u {
                    let c = tirer_lampe(p + z * eps, z);
                    if c.lampe != 0xffffffffu && c.d.z > 0.0 {
                        let wl = rt.lampes[c.lampe].couleur.w * c.d.z / c.densite;
                        let vu_l = passe_lampe(p + z * eps, c);
                        eclaire = eclaire + wl * max(vu_l.x, max(vu_l.y, vu_l.z));
                        possible = possible + wl;
                    }
                }
                let part = eclaire / max(possible, 1e-6);
                let sol = aces_inverse(rt.fond.rgb * mix(1.0, part, rt.scene.y));
                if miroirs == 0 {
                    g_t = ts;
                    return sol;
                }
                g_t = parcours + ts;
                g_n = virtuel * z;
                g_albedo = poids * rt.fond.rgb;
                return lumiere + poids * sol;
            }
        }
        if vue.lampe != 0xffffffffu {
            // Une lumiere : le chemin s'arrete. C'est l'eclairage direct du
            // point d'avant : plafonne comme lui.
            var part = 1.0;
            if densite == 0.0 {
                part = 0.0;
            } else if densite > 0.0 {
                part = part_du_tirage(densite, densite_du_tirage(vue.lampe, o, n_depart, d, vue.t));
            }
            return lumiere + plafond(poids * rt.lampes[vue.lampe].couleur.rgb * part, max(apparent - 1, 0));
        }
        if t.instance == 0xffffffffu {
            if rebond == 0 {
                return aces_inverse(rt.fond.rgb);
            }
            if apparent == 0 {
                // Vu dans un miroir : le fond, et le disque du soleil
                // (eclairement / angle solide du disque) ; au travers de
                // voiles seuls, le fond tel quel.
                var vu = aces_inverse(rt.fond.rgb);
                if !droit && dot(d, rt.soleil.xyz) >= rt.soleil.w {
                    vu = vu + vec3<f32>(rt.scene.z / (2.0 * PI * (1.0 - rt.soleil.w)));
                }
                g_albedo = poids * rt.fond.rgb;
                return lumiere + poids * vu;
            }
            lumiere = lumiere + plafond(poids * ciel(d), apparent);
            break;
        }
        let inst = instances[t.instance];
        let tri = triangles[t.triangle];
        let s0 = sommets[inst.decalages.z + tri.x];
        let s1 = sommets[inst.decalages.z + tri.y];
        let s2 = sommets[inst.decalages.z + tri.z];
        let w = 1.0 - t.u - t.v;
        // Vers la scene : la transposee de l'inverse.
        let m = mat3x3<f32>(inst.inv[0].xyz, inst.inv[1].xyz, inst.inv[2].xyz);
        let ng = normalize(cross(s1.p - s0.p, s2.p - s0.p) * m);
        var n = s0.n * w + s1.n * t.u + s2.n * t.v;
        if dot(n, n) < 1e-12 {
            n = ng;
        } else {
            n = normalize(n * m);
        }
        var albedo = lineaire(deballer(s0.couleur) * w + deballer(s1.couleur) * t.u + deballer(s2.couleur) * t.v) * lineaire(inst.teinte.rgb);
        if inst.materiau.z > 0.5 {
            albedo = mix(albedo, lineaire(SURBRILLANCE), 0.45);
        }
        // Le point d'impact par les barycentriques (dans l'objet, puis dans la
        // scene), pas par o + t d : sur un triangle long et fin, le t de
        // Moller-Trumbore se trompe de bien plus que le decalage des rayons
        // (0,2 mm sur une plaque de 78 mm), le point tombait sous la face et
        // les rayons suivants la recoupaient (des traits sombres). Le point
        // barycentrique, lui, est sur le plan du triangle.
        var p = vers_la_scene(inst.inv, s0.p * w + s1.p * t.u + s2.p * t.v);
        // La distance de l'impact (sur le plan pour la face de coupe pleine).
        var distance = t.t;
        // Vu par l'arriere : a travers la coupe, la matiere coupee ; sinon la face retournee.
        var coupee = false;
        // Touchee par l'arriere : un rayon qui sort de la piece.
        let dos = dot(ng, d) > 0.0;
        if dos {
            n = -n;
            if (rt.compte.w & 2u) != 0u && inst.materiau.w < 0.5 {
                n = normalize(rt.section.xyz);
                coupee = true;
                // La face de coupe pleine (rt.remplissage.x) : le rayon s'arrete
                // sur le plan, avec cette probabilite (l'accumulation donne le
                // melange) ; la couleur de la piece, non assombrie. Sinon, la
                // matiere coupee vue par l'envers du fond.
                let op = clamp(rt.remplissage.x, 0.0, 1.0);
                var plein = op >= 1.0;
                if op > 0.0 && op < 1.0 {
                    plein = hasard() < op;
                }
                let den = dot(rt.section.xyz, d);
                let tp = -(dot(rt.section.xyz, o) + rt.section.w) / den;
                if plein && abs(den) > 1e-12 && tp > 0.0 && tp < t.t {
                    p = o + d * tp;
                    distance = tp;
                    if rt.cap.a >= 0.0 {
                        albedo = lineaire(rt.cap.rgb);
                    }
                } else if rt.cap.a >= 0.0 {
                    albedo = lineaire(rt.cap.rgb);
                } else {
                    albedo = albedo * 0.45;
                }
            }
        }
        if dot(n, -d) < 0.0 {
            n = n - 2.0 * dot(n, -d) * -d;
            n = normalize(n);
        }
        let v = -d;
        let rugosite = max(clamp(inst.materiau.x, 0.03, 1.0), rugosite_min);
        let a = rugosite * rugosite;
        let f0 = 0.08 * clamp(inst.materiau.y, 0.0, 1.0);
        // Metal : f0 = albedo, sans diffus ; un melange lineaire selon metallic.
        // La matiere coupee n'est pas du metal.
        var metal = inst.optique.x;
        if coupee {
            metal = 0.0;
        }
        let miroir = metal >= 0.99 && rugosite < SEUIL_MIROIR;
        // Le verre : transmission (pas la matiere coupee) ; une vitre presque
        // polie se traverse comme un miroir se reflete (chaine depuis l'oeil).
        var verre = inst.optique.y;
        if coupee {
            verre = 0.0;
        }
        // Un voile, lui, se traverse tout droit quelle que soit sa part :
        // ce qu'on voit derriere reste un premier impact.
        let droite = verre > 0.0 && voile(inst.optique);
        let traversant = verre >= 0.99 && rugosite < SEUIL_MIROIR && !droite;
        if apparent == 0 && !miroir && !traversant {
            if miroirs == 0 {
                g_t = distance;
                g_n = n;
                g_albedo = albedo;
            } else {
                g_t = parcours + distance;
                g_n = virtuel * n;
                g_albedo = poids * albedo;
            }
        }
        let po = p + n * eps;
        // Le verre (avec la probabilite transmission) : reflexion ou
        // refraction selon Fresnel (dielectrique exact), autour d'une normale
        // visible (VNDF). Entrant ou sortant : la normale geometrique le dit
        // (les maillages sont fermes). La teinte : sa racine a chaque passage
        // (la teinte entiere pour une piece traversee, quelle que soit son
        // epaisseur). Pas de soleil echantillonne : il arrive par les ombres,
        // qui traversent le verre. Un passage ne compte pas comme un rebond.
        // (hasard() seulement pour le verre : le tirage des autres pieces ne change pas.)
        var traverse = false;
        if verre > 0.0 {
            if droite && apparent == 0 {
                // Stratifie, comme les reflets d'une vitre ; le tirage est
                // ramene a 0..1 pour le verre suivant, qui en reste independant.
                let u = fract(g_strate);
                traverse = u < verre;
                g_strate = select((u - verre) / max(1.0 - verre, 1e-6), u / verre, traverse);
                if guide {
                    // Les guides : ce qui compte le plus, le voile ou ce qui
                    // est derriere ; l'albedo est celui du melange.
                    traverse = verre >= 0.5;
                    if traverse {
                        g_voile = g_voile + g_reste * (1.0 - verre) * poids * albedo;
                        g_reste = g_reste * verre;
                    } else {
                        g_voile = g_voile + g_reste * verre * vec3<f32>(0.5);
                        g_reste = g_reste * (1.0 - verre);
                    }
                }
            } else {
                traverse = hasard() < verre;
            }
        }
        if traverse && droite {
            poids = poids * teinte_du_passage(albedo, inst.optique.w);
            o = p - n * eps;
            if apparent == 0 {
                miroirs = miroirs + 1;
                parcours = parcours + distance;
            } else {
                passages = passages + 1;
                if densite > 0.0 {
                    densite = 0.0;
                }
            }
            continue;
        }
        if traverse {
            let eta = select(1.0 / inst.optique.z, inst.optique.z, dos);
            let repere = base(n);
            let h = repere * vndf(transpose(repere) * v, a);
            let ci = clamp(dot(v, h), 1e-4, 1.0);
            let s2 = eta * eta * (1.0 - ci * ci);
            var fr = 1.0;
            if s2 < 1.0 {
                let ct = sqrt(1.0 - s2);
                let rs = (eta * ci - ct) / (eta * ci + ct);
                let rp = (ci - eta * ct) / (ci + eta * ct);
                fr = 0.5 * (rs * rs + rp * rp);
            }
            // L'echantillon qui donne les guides du debruiteur traverse une
            // vitre vue de l'oeil : les guides sont ce qu'on voit au travers
            // (sinon, un pixel sur douze serait pris pour du fond, non filtre).
            var reflechi = hasard() < fr;
            if apparent == 0 && traversant {
                // Stratifie : sur N echantillons, la part des reflets est
                // presque exactement fr (au hasard, un bruit visible : le
                // reflet gris contre ce qu'on voit au travers).
                reflechi = fract(g_strate + f32(miroirs) * 0.414214) < fr && !guide;
            }
            if reflechi {
                d = reflect(-v, h);
                if dot(d, n) <= 0.0 {
                    break;
                }
                o = po;
            } else {
                d = refract(-v, h, eta);
                if dot(d, n) >= 0.0 {
                    break;
                }
                poids = poids * teinte_du_passage(albedo, inst.optique.w);
                o = p - n * eps;
            }
            droit = false;
            if apparent == 0 && traversant {
                miroirs = miroirs + 1;
                parcours = parcours + distance;
                if reflechi {
                    virtuel = virtuel * symetrie(n);
                }
            } else if apparent == 0 {
                // Un verre depoli vu de l'oeil : un premier impact (guides,
                // puis regularisation), un rebond.
                rugosite_min = max(rugosite_min, max(rugosite, 0.3));
            } else {
                passages = passages + 1;
            }
            if densite > 0.0 {
                // Les ombres traversent le verre : la lumiere tiree au point
                // d'avant est deja comptee.
                densite = 0.0;
            }
            continue;
        }
        // Le soleil (pas sur un miroir : il s'y voit en disque).
        let l = dans_le_cone(rt.soleil.xyz, rt.soleil.w);
        let nl = dot(n, l);
        var vu = vec3<f32>(0.0);
        if !miroir && !traversant && nl > 0.0 && rt.scene.z > 0.0 {
            vu = passe(po, l);
        }
        if vu.x > 0.0 || vu.y > 0.0 || vu.z > 0.0 {
            let fv = f0 + (1.0 - f0) * pow(1.0 - max(dot(n, v), 0.0), 5.0);
            var brdf = albedo * (1.0 - fv) / PI + vec3<f32>(ggx(n, v, l, a, f0));
            if metal > 0.0 {
                let fm = fresnel3(albedo, dot(v, normalize(v + l)));
                brdf = mix(brdf, ggx(n, v, l, a, 1.0) * fm, metal);
            }
            // Le soleil passe par le verre (vu : ce qu'il en laisse passer).
            lumiere = lumiere + plafond(poids * brdf * vu * rt.scene.z * nl, apparent);
        }
        // Le rebond : speculaire avec la probabilite fv (Fresnel vu de v),
        // sinon diffus (dont le poids, albedo, porte deja le 1 - fv du soleil).
        // Metal : speculaire avec la probabilite fv + metallic (1 - fv).
        let fv = f0 + (1.0 - f0) * pow(1.0 - max(dot(n, v), 0.0), 5.0);
        var ps = fv;
        if metal > 0.0 {
            ps = mix(fv, 1.0, metal);
        }
        // Les lumieres : une seule, tiree pour ce point.
        let tirage = rt.reglages.x > 0u && !miroir && !traversant;
        if tirage {
            let c = tirer_lampe(po, n);
            let nc = dot(n, c.d);
            if c.lampe != 0xffffffffu && nc > 0.0 {
                let vu_l = passe_lampe(po, c);
                if vu_l.x > 0.0 || vu_l.y > 0.0 || vu_l.z > 0.0 {
                    let h = normalize(v + c.d);
                    var speculaire = vec3<f32>(ggx(n, v, c.d, a, f0));
                    if metal > 0.0 {
                        speculaire = mix(speculaire, ggx(n, v, c.d, a, 1.0) * fresnel3(albedo, dot(v, h)), metal);
                    }
                    var diffus = albedo * ((1.0 - ps) / PI);
                    // Le rebond pourrait aussi la trouver : chacun sa part
                    // (sauf au dernier impact, sans rebond, et au travers du verre).
                    if apparent < 2 && rebond + 1 < 3 + MIROIRS_MAX && vu_l.x >= 1.0 && vu_l.y >= 1.0 && vu_l.z >= 1.0 {
                        speculaire = speculaire * part_du_tirage(c.densite, ps * densite_reflet(n, v, h, a));
                        diffus = diffus * part_du_tirage(c.densite, (1.0 - ps) * nc / PI);
                    }
                    lumiere = lumiere + plafond(poids * (speculaire + diffus) * vu_l * rt.lampes[c.lampe].couleur.rgb * (nc / c.densite), apparent);
                }
            }
            n_depart = n;
        }
        if hasard() < ps {
            // Une normale visible (VNDF) : f cos / pdf = F G2 / G1 ; divise
            // par la probabilite du choix.
            let repere = base(n);
            let h = repere * vndf(transpose(repere) * v, a);
            d = reflect(-v, h);
            let nl2 = dot(d, n);
            // Sous la surface : G2 = 0, le chemin ne porte plus rien.
            if nl2 <= 0.0 {
                break;
            }
            if tirage {
                densite = max(ps * densite_reflet(n, v, h, a), 1e-20);
            }
            let nv = max(dot(n, v), 1e-4);
            let f = f0 + (1.0 - f0) * pow(1.0 - max(dot(v, h), 0.0), 5.0);
            let l_v = lambda_(nv, a);
            if metal > 0.0 {
                let g = (1.0 + l_v) / (1.0 + l_v + lambda_(nl2, a));
                poids = poids * mix(vec3<f32>(f), fresnel3(albedo, dot(v, h)), metal) / ps * g;
            } else {
                poids = poids * (f / fv) * (1.0 + l_v) / (1.0 + l_v + lambda_(nl2, a));
            }
            droit = false;
            if miroir {
                miroirs = miroirs + 1;
                parcours = parcours + distance;
                virtuel = virtuel * symetrie(n);
            } else {
                rugosite_min = max(rugosite_min, max(rugosite, 0.3));
            }
        } else {
            d = cosinus_hemisphere(n);
            if tirage {
                densite = max((1.0 - ps) * dot(n, d) / PI, 1e-20);
            }
            poids = poids * albedo;
            rugosite_min = max(rugosite_min, 0.5);
        }
        o = po;
    }
    return lumiere;
}

// Range les guides du debruiteur du pixel `i`. Rend la luminance de leur
// albedo.
fn guider(i: u32) -> f32 {
    let n = g_n / (abs(g_n.x) + abs(g_n.y) + abs(g_n.z));
    var oct = n.xy;
    if n.z < 0.0 {
        oct = (1.0 - abs(n.yx)) * select(vec2<f32>(-1.0), vec2<f32>(1.0), n.xy >= vec2<f32>(0.0));
    }
    let a = clamp(g_albedo, vec3<f32>(0.0), vec3<f32>(1.0));
    guides[4u * i] = pack2x16snorm(oct);
    guides[4u * i + 1u] = bitcast<u32>(g_t);
    guides[4u * i + 2u] = pack4x8unorm(vec4<f32>(a, 1.0));
    return max(luminance(max(a, vec3<f32>(0.02))), 0.02);
}

@compute @workgroup_size(8, 8)
fn cs_rendu(@builtin(global_invocation_id) id: vec3<u32>) {
    let l = u32(rt.viewport.z);
    let h = u32(rt.viewport.w);
    if id.x >= l || id.y >= h {
        return;
    }
    let i = id.y * l + id.x;
    var c = vec3<f32>(0.0);
    var comprimee = 0.0;
    var carres = 0.0;
    // La luminance de l'albedo du premier impact (celle du debruiteur).
    var ya = 1.0;
    if rt.compte.x > 0u {
        ya = max(luminance(max(unpack4x8unorm(guides[4u * i + 2u]).rgb, vec3<f32>(0.02))), 0.02);
    }
    for (var k = 0u; k < rt.compte.y; k = k + 1u) {
        graine = melanger(i ^ melanger(rt.compte.x + k + 1u));
        if rt.reglages.y != 0u {
            graine = melanger(graine ^ rt.reglages.y);
        }
        g_strate = f32(melanger((i * 7919u + 17u) ^ rt.reglages.y) & 0xffffffu) / 16777216.0 + f32(rt.compte.x + k) * 0.618034;
        let px = vec2<f32>(f32(id.x) + hasard(), f32(id.y) + hasard());
        // Les guides : ceux du tout premier echantillon. Avec des voiles,
        // leur chemin est force (`traverse`) : un echantillon a part, qui ne
        // compte pas dans l'image.
        let premier = rt.compte.x == 0u && k == 0u;
        let voiles = (rt.tailles.w & 2u) != 0u;
        if premier && voiles {
            let suite = graine;
            let strate = g_strate;
            _ = echantillon(px, true);
            g_albedo = g_voile + g_reste * g_albedo;
            ya = guider(i);
            graine = suite;
            g_strate = strate;
        }
        let e = echantillon(px, premier && !voiles);
        if premier && !voiles {
            ya = guider(i);
        }
        c = c + e;
        // Comprimee (y / (1 + y)) : une luciole ne pese pas plus que 1 dans
        // la variance du debruiteur.
        let y = max(luminance(e), 0.0) / ya;
        let yc = y / (1.0 + y);
        comprimee = comprimee + yc;
        carres = carres + yc * yc;
    }
    if rt.compte.x > 0u {
        c = c + vec3<f32>(somme[4u * i], somme[4u * i + 1u], somme[4u * i + 2u]);
        comprimee = comprimee + somme[4u * i + 3u];
        carres = carres + bitcast<f32>(guides[4u * i + 3u]);
    }
    guides[4u * i + 3u] = bitcast<u32>(carres);
    somme[4u * i] = c.x;
    somme[4u * i + 1u] = c.y;
    somme[4u * i + 2u] = c.z;
    somme[4u * i + 3u] = comprimee;
}

