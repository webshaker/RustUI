// Debruiteur du rendu (RenderStyle::RayTraced) : filtre a-trous qui respecte
// les aretes (a la SVGF, sans le temporel). Guides du premier impact (rendu.wgsl) :
// normale, distance, albedo ; et la variance de la luminance par pixel.
// cs_preparer : la moyenne des echantillons divisee par l'albedo (les
// couleurs des pieces ne sont pas floutees), et sa variance ; puis cs_atrous
// cinq fois (pas de 1, 2, 4, 8, 16 pixels). L'affichage remultiplie par
// l'albedo. Meme uniforme que rendu.wgsl.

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

@group(0) @binding(0) var<uniform> rt: Rt;
@group(0) @binding(1) var<storage, read> somme: array<f32>;
@group(0) @binding(2) var<storage, read> guides: array<u32>;
@group(0) @binding(3) var<storage, read> entree: array<vec4<f32>>;
@group(0) @binding(4) var<storage, read_write> sortie: array<vec4<f32>>;
// x : le pas (pixels).
@group(0) @binding(5) var<uniform> pas: vec4<u32>;

fn luminance(c: vec3<f32>) -> f32 {
    return dot(c, vec3<f32>(0.2126, 0.7152, 0.0722));
}

fn normale(i: u32) -> vec3<f32> {
    let e = unpack2x16snorm(guides[4u * i]);
    var n = vec3<f32>(e, 1.0 - abs(e.x) - abs(e.y));
    if n.z < 0.0 {
        n = vec3<f32>((1.0 - abs(n.yx)) * select(vec2<f32>(-1.0), vec2<f32>(1.0), n.xy >= vec2<f32>(0.0)), n.z);
    }
    return normalize(n);
}

fn distance_(i: u32) -> f32 {
    return bitcast<f32>(guides[4u * i + 1u]);
}

fn albedo(i: u32) -> vec3<f32> {
    return max(unpack4x8unorm(guides[4u * i + 2u]).rgb, vec3<f32>(0.02));
}

// Le point de la scene vu au centre du pixel p, a la distance t.
fn monde(p: vec2<f32>, t: f32) -> vec3<f32> {
    let ndc = vec2<f32>((p.x + 0.5) / rt.viewport.z * 2.0 - 1.0, 1.0 - (p.y + 0.5) / rt.viewport.w * 2.0);
    let a = rt.inv_view_proj * vec4<f32>(ndc, 1.0, 1.0);
    let b = rt.inv_view_proj * vec4<f32>(ndc, 0.0, 1.0);
    let o = a.xyz / a.w;
    return o + normalize(b.xyz / b.w - o) * t;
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
    let moyenne = vec3<f32>(somme[3u * i], somme[3u * i + 1u], somme[3u * i + 2u]) / n;
    let a = albedo(i);
    // Variance de la moyenne (celle des echantillons divisee par leur nombre).
    let y = luminance(moyenne);
    var v = max(bitcast<f32>(guides[4u * i + 3u]) / n - y * y, 0.0) / n;
    // Avec peu d'echantillons, elle ne veut rien dire : celle des voisins (3 x 3).
    if n < 8.0 {
        var s1 = 0.0;
        var s2 = 0.0;
        var k = 0.0;
        for (var dy = -1; dy <= 1; dy = dy + 1) {
            for (var dx = -1; dx <= 1; dx = dx + 1) {
                let qx = clamp(i32(id.x) + dx, 0, i32(l) - 1);
                let qy = clamp(i32(id.y) + dy, 0, i32(h) - 1);
                let j = u32(qy) * l + u32(qx);
                let yq = luminance(vec3<f32>(somme[3u * j], somme[3u * j + 1u], somme[3u * j + 2u]) / n);
                s1 = s1 + yq;
                s2 = s2 + yq * yq;
                k = k + 1.0;
            }
        }
        let spatiale = max(s2 / k - (s1 / k) * (s1 / k), 0.0);
        v = mix(spatiale, v, n / 8.0);
    }
    let ya = max(luminance(a), 0.02);
    sortie[i] = vec4<f32>(moyenne / a, v / (ya * ya));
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
