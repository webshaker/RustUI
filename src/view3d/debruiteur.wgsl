// Debruiteur du rendu (RenderStyle::RayTraced) : filtre a-trous qui respecte
// les aretes (a la SVGF). Guides du premier impact (rendu.wgsl) : normale,
// distance, albedo ; et la variance de la luminance par pixel.
// cs_preparer : la moyenne des echantillons divisee par l'albedo (les
// couleurs des pieces ne sont pas floutees), comprimee (c / (1 + y) : la
// radiance est lineaire, sans plafond ; une luciole ne pese pas plus que 1
// dans les poids et la variance), et sa variance ; pendant un
// geste, melangee a l'historique de l'image precedente, reprojete (la partie
// temporelle de SVGF) ; puis cs_atrous cinq fois (pas de 1, 2, 4, 8, 16
// pixels). L'affichage decomprime et remultiplie par l'albedo. Meme uniforme
// que rendu.wgsl.

struct Rt {
    inv_view_proj: mat4x4<f32>,
    viewport: vec4<f32>,
    fond: vec4<f32>,
    section: vec4<f32>,
    cap: vec4<f32>,
    soleil: vec4<f32>,
    scene: vec4<f32>,
    // x : echantillons deja faits ; y : a faire maintenant ; z : total apres.
    compte: vec4<u32>,
    tailles: vec4<u32>,
};

// L'image d'ou vient l'historique.
struct Ancien {
    vue_proj: mat4x4<f32>,
    inv_vue_proj: mat4x4<f32>,
    // x : historique valable ; y : image d'un geste (l'historique se met a
    // jour ; sinon, a l'arret, il ne fait que s'effacer devant la somme).
    etat: vec4<u32>,
};

@group(0) @binding(0) var<uniform> rt: Rt;
@group(0) @binding(1) var<storage, read> somme: array<f32>;
@group(0) @binding(2) var<storage, read> guides: array<u32>;
@group(0) @binding(3) var<storage, read> entree: array<vec4<f32>>;
@group(0) @binding(4) var<storage, read_write> sortie: array<vec4<f32>>;
// x : le pas (pixels).
@group(0) @binding(5) var<uniform> pas: vec4<u32>;
// L'historique par pixel : couleur (divisee par l'albedo, en demi-flottants),
// moments de la luminance, nombre d'echantillons ; celui de l'image
// precedente, et le nouveau ; les guides de l'image precedente.
@group(0) @binding(6) var<storage, read> histoire: array<vec4<u32>>;
@group(0) @binding(7) var<storage, read_write> histoire_neuve: array<vec4<u32>>;
@group(0) @binding(8) var<storage, read> guides_avant: array<u32>;
@group(0) @binding(9) var<uniform> ancien: Ancien;

fn luminance(c: vec3<f32>) -> f32 {
    return dot(c, vec3<f32>(0.2126, 0.7152, 0.0722));
}

fn octaedre(e: vec2<f32>) -> vec3<f32> {
    var n = vec3<f32>(e, 1.0 - abs(e.x) - abs(e.y));
    if n.z < 0.0 {
        n = vec3<f32>((1.0 - abs(n.yx)) * select(vec2<f32>(-1.0), vec2<f32>(1.0), n.xy >= vec2<f32>(0.0)), n.z);
    }
    return normalize(n);
}

fn normale(i: u32) -> vec3<f32> {
    return octaedre(unpack2x16snorm(guides[4u * i]));
}

fn distance_(i: u32) -> f32 {
    return bitcast<f32>(guides[4u * i + 1u]);
}

fn albedo(i: u32) -> vec3<f32> {
    return max(unpack4x8unorm(guides[4u * i + 2u]).rgb, vec3<f32>(0.02));
}

// Le point de la scene vu au centre du pixel p, a la distance t (inv : du
// pixel a la scene).
fn monde_par(inv: mat4x4<f32>, p: vec2<f32>, t: f32) -> vec3<f32> {
    let ndc = vec2<f32>((p.x + 0.5) / rt.viewport.z * 2.0 - 1.0, 1.0 - (p.y + 0.5) / rt.viewport.w * 2.0);
    let a = inv * vec4<f32>(ndc, 1.0, 1.0);
    let b = inv * vec4<f32>(ndc, 0.0, 1.0);
    let o = a.xyz / a.w;
    return o + normalize(b.xyz / b.w - o) * t;
}

fn monde(p: vec2<f32>, t: f32) -> vec3<f32> {
    return monde_par(rt.inv_view_proj, p, t);
}

@compute @workgroup_size(8, 8)
fn cs_preparer(@builtin(global_invocation_id) id: vec3<u32>) {
    let l = u32(rt.viewport.z);
    let h = u32(rt.viewport.w);
    if id.x >= l || id.y >= h {
        return;
    }
    let i = id.y * l + id.x;
    let n = f32(max(rt.compte.z, 1u));
    let moyenne = vec3<f32>(somme[4u * i], somme[4u * i + 1u], somme[4u * i + 2u]) / n;
    let a = albedo(i);
    // Couleur divisee par l'albedo, comprimee ; moments de la luminance
    // comprimee de chaque echantillon (rendu.wgsl).
    let lin = moyenne / a;
    let c = lin / (1.0 + max(luminance(lin), 0.0));
    let m1 = somme[4u * i + 3u] / n;
    let m2 = bitcast<f32>(guides[4u * i + 3u]) / n;

    // L'historique : le meme point de la scene dans l'image precedente
    // (bilineaire), sauf la ou la surface n'y est plus la meme (normale, plan).
    var hc = vec3<f32>(0.0);
    var hm = vec2<f32>(0.0);
    var hn = 0.0;
    let tp = distance_(i);
    if ancien.etat.x != 0u && tp >= 0.0 {
        let p = vec2<f32>(f32(id.x), f32(id.y));
        let x = monde(p, tp);
        let np = normale(i);
        let tol = max(length(monde(p + vec2<f32>(1.0, 0.0), tp) - x) * 3.0, 1e-7);
        let q = ancien.vue_proj * vec4<f32>(x, 1.0);
        if q.w > 0.0 {
            let ndc = q.xy / q.w;
            let pa = vec2<f32>((ndc.x * 0.5 + 0.5) * rt.viewport.z - 0.5, (0.5 - ndc.y * 0.5) * rt.viewport.w - 0.5);
            let base = floor(pa);
            let f = pa - base;
            var poids = 0.0;
            for (var k = 0u; k < 4u; k = k + 1u) {
                let o = vec2<i32>(i32(k & 1u), i32(k >> 1u));
                let qx = i32(base.x) + o.x;
                let qy = i32(base.y) + o.y;
                if qx < 0 || qy < 0 || qx >= i32(l) || qy >= i32(h) {
                    continue;
                }
                let j = u32(qy) * l + u32(qx);
                let tq = bitcast<f32>(guides_avant[4u * j + 1u]);
                if tq < 0.0 {
                    continue;
                }
                let nq = octaedre(unpack2x16snorm(guides_avant[4u * j]));
                if dot(np, nq) < 0.9 {
                    continue;
                }
                let xq = monde_par(ancien.inv_vue_proj, vec2<f32>(f32(qx), f32(qy)), tq);
                if abs(dot(np, xq - x)) > tol {
                    continue;
                }
                let w = select(1.0 - f.x, f.x, o.x == 1) * select(1.0 - f.y, f.y, o.y == 1);
                let e = histoire[j];
                let rg = unpack2x16float(e.x);
                let bm = unpack2x16float(e.y);
                hc = hc + vec3<f32>(rg, bm.x) * w;
                hm = hm + vec2<f32>(bm.y, bitcast<f32>(e.z)) * w;
                hn = hn + bitcast<f32>(e.w) * w;
                poids = poids + w;
            }
            if poids > 0.01 {
                hc = hc / poids;
                hm = hm / poids;
                hn = hn / poids;
            } else {
                hn = 0.0;
            }
        }
    }
    let geste = ancien.etat.y != 0u;
    // Pendant un geste, l'historique compte au plus pour 50 % (la lumiere
    // tourne avec la camera : il ne doit pas trainer).
    if geste {
        hn = min(hn, n);
    }
    let total = hn + n;
    let cc = (hc * hn + c * n) / total;
    let mm = (hm * hn + vec2<f32>(m1, m2) * n) / total;
    if geste {
        histoire_neuve[i] = vec4<u32>(pack2x16float(cc.rg), pack2x16float(vec2<f32>(cc.b, mm.x)), bitcast<u32>(mm.y), bitcast<u32>(total));
    }
    // Variance de la moyenne (celle des echantillons divisee par leur nombre).
    var v = max(mm.y - mm.x * mm.x, 0.0) / total;
    // Avec peu d'echantillons, elle ne veut rien dire : celle des voisins (3 x 3).
    if total < 8.0 {
        var s1 = 0.0;
        var s2 = 0.0;
        var k = 0.0;
        for (var dy = -1; dy <= 1; dy = dy + 1) {
            for (var dx = -1; dx <= 1; dx = dx + 1) {
                let qx = clamp(i32(id.x) + dx, 0, i32(l) - 1);
                let qy = clamp(i32(id.y) + dy, 0, i32(h) - 1);
                let j = u32(qy) * l + u32(qx);
                let yq = somme[4u * j + 3u] / n;
                s1 = s1 + yq;
                s2 = s2 + yq * yq;
                k = k + 1.0;
            }
        }
        let spatiale = max(s2 / k - (s1 / k) * (s1 / k), 0.0);
        v = mix(spatiale, v, total / 8.0);
    }
    sortie[i] = vec4<f32>(cc, v);
}

@compute @workgroup_size(8, 8)
fn cs_atrous(@builtin(global_invocation_id) id: vec3<u32>) {
    let l = u32(rt.viewport.z);
    let h = u32(rt.viewport.w);
    if id.x >= l || id.y >= h {
        return;
    }
    let i = id.y * l + id.x;
    let centre = entree[i];
    let tp = distance_(i);
    // Le fond : tel quel.
    if tp < 0.0 {
        sortie[i] = centre;
        return;
    }
    let np = normale(i);
    let p = vec2<f32>(f32(id.x), f32(id.y));
    let xp = monde(p, tp);
    // La taille d'un pixel a cette distance : la tolerance au plan.
    let tol = max(length(monde(p + vec2<f32>(1.0, 0.0), tp) - xp) * 1.5, 1e-7);
    let yp = luminance(centre.rgb);
    // La variance adoucie (3 x 3) : la tolerance en luminance.
    var vf = 0.0;
    var kf = 0.0;
    for (var dy = -1; dy <= 1; dy = dy + 1) {
        for (var dx = -1; dx <= 1; dx = dx + 1) {
            let qx = clamp(i32(id.x) + dx, 0, i32(l) - 1);
            let qy = clamp(i32(id.y) + dy, 0, i32(h) - 1);
            let g = select(1.0, 0.5, dx != 0) * select(1.0, 0.5, dy != 0);
            vf = vf + entree[u32(qy) * l + u32(qx)].w * g;
            kf = kf + g;
        }
    }
    let sl = 4.0 * sqrt(vf / kf) + 1e-4;
    let s = i32(pas.x);
    var noyau = array<f32, 5>(0.0625, 0.25, 0.375, 0.25, 0.0625);
    var total = vec3<f32>(0.0);
    var variance = 0.0;
    var poids = 0.0;
    for (var dy = -2; dy <= 2; dy = dy + 1) {
        for (var dx = -2; dx <= 2; dx = dx + 1) {
            let qx = i32(id.x) + dx * s;
            let qy = i32(id.y) + dy * s;
            if qx < 0 || qy < 0 || qx >= i32(l) || qy >= i32(h) {
                continue;
            }
            let j = u32(qy) * l + u32(qx);
            let tq = distance_(j);
            if tq < 0.0 {
                continue;
            }
            let q = entree[j];
            let wn = pow(max(dot(np, normale(j)), 0.0), 64.0);
            let xq = monde(vec2<f32>(f32(qx), f32(qy)), tq);
            let wp = exp(-abs(dot(np, xq - xp)) / tol);
            let wl = exp(-abs(luminance(q.rgb) - yp) / sl);
            let w = noyau[dx + 2] * noyau[dy + 2] * wn * wp * wl;
            total = total + q.rgb * w;
            variance = variance + q.w * w * w;
            poids = poids + w;
        }
    }
    if poids <= 1e-8 {
        sortie[i] = centre;
        return;
    }
    sortie[i] = vec4<f32>(total / poids, variance / (poids * poids));
}
