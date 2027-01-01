// RenderStyle::RayTracedRt : le parcours de la scene par les coeurs RT (ray
// query). Ce texte remplace la fonction `lancer` de rendu.wgsl (le reste du
// shader est le meme : memes matieres, memes tirages). Les instances du TLAS
// portent leur rang dans `instances` (custom data) ; les triangles d'un BLAS
// sont ceux du maillage, dans l'ordre de `triangles` : le triangle touche est
// `decalages.y + primitive_index`, comme avec l'arbre du shader.

@group(0) @binding(8) var acc: acceleration_structure;

// Le plus proche le long du rayon (ou le premier, pour une ombre).
fn lancer(o: vec3<f32>, d: vec3<f32>, tmax: f32, ombre: bool) -> Touche {
    var meilleur = Touche(tmax, 0xffffffffu, 0u, 0.0, 0.0);
    if rt.tailles.x == 0u {
        return meilleur;
    }
    // Sans coupe, et sans verre pour une ombre, tout est opaque : le materiel
    // trouve seul le plus proche. Sinon, chaque candidat passe par ici.
    let coupe_active = (rt.compte.w & 2u) != 0u;
    let verre = rt.tailles.w != 0u;
    var drapeaux = 0u;
    if !coupe_active && !(ombre && verre) {
        drapeaux = RAY_FLAG_FORCE_OPAQUE;
        if ombre {
            drapeaux = drapeaux | RAY_FLAG_TERMINATE_ON_FIRST_HIT;
        }
    }
    var rq: ray_query;
    rayQueryInitialize(&rq, acc, RayDesc(drapeaux, 0xffu, rt.scene.x, tmax, o, d));
    loop {
        if !rayQueryProceed(&rq) {
            break;
        }
        let c = rayQueryGetCandidateIntersection(&rq);
        if c.kind != RAY_QUERY_INTERSECTION_TRIANGLE {
            continue;
        }
        let k = c.instance_custom_data;
        let inst = instances[k];
        let it = inst.decalages.y + c.primitive_index;
        if coupe(o + d * c.t, inst.materiau.w) {
            continue;
        }
        // Un rayon d'ombre traverse le verre, attenue (comme dans le shader).
        if ombre && inst.optique.y > 0.0 {
            let tri = triangles[it];
            let p0 = sommets[inst.decalages.z + tri.x].p;
            let p1 = sommets[inst.decalages.z + tri.y].p;
            let p2 = sommets[inst.decalages.z + tri.z].p;
            let dl = (inst.inv * vec4<f32>(d, 0.0)).xyz;
            let cn = abs(dot(normalize(cross(p1 - p0, p2 - p0)), normalize(dl)));
            let r0 = (inst.optique.z - 1.0) / (inst.optique.z + 1.0);
            var fr = r0 * r0 + (1.0 - r0 * r0) * pow(1.0 - cn, 5.0);
            if voile(inst.optique) {
                fr = 0.0;
            }
            let u = c.barycentrics.x;
            let v = c.barycentrics.y;
            let w = 1.0 - u - v;
            let c0 = sommets[inst.decalages.z + tri.x].couleur;
            let c1 = sommets[inst.decalages.z + tri.y].couleur;
            let c2 = sommets[inst.decalages.z + tri.z].couleur;
            let teinte = lineaire(deballer(c0) * w + deballer(c1) * u + deballer(c2) * v) * lineaire(inst.teinte.rgb);
            g_passe = g_passe * inst.optique.y * teinte_du_passage(teinte, inst.optique.w) * (1.0 - fr);
            if max(g_passe.x, max(g_passe.y, g_passe.z)) < 1e-3 {
                rayQueryTerminate(&rq);
                return Touche(c.t, k, it, u, v);
            }
            continue;
        }
        rayQueryConfirmIntersection(&rq);
        if ombre {
            rayQueryTerminate(&rq);
        }
    }
    let h = rayQueryGetCommittedIntersection(&rq);
    if h.kind == RAY_QUERY_INTERSECTION_TRIANGLE {
        let k = h.instance_custom_data;
        meilleur = Touche(h.t, k, instances[k].decalages.y + h.primitive_index, h.barycentrics.x, h.barycentrics.y);
    }
    return meilleur;
}
