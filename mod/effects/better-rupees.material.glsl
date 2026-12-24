#version 460
#extension GL_EXT_control_flow_attributes : require
// SPDX-License-Identifier: GPL-3.0-or-later
// Better Rupees on the game's original mesh. The only texture is the scene
// snapshot. A pickup's color comes from its draw tint or the mod's palette.
layout(set=1, binding=0) uniform sampler2D opaqueScene;
layout(set=1, binding=1, std140) uniform Cut {
    // The first eight vectors are mod parameters, packed in src/main.ts.
    vec4 transmissionIOR; // fallback tint, index of refraction
    vec4 controls; // distance at 1080p, optical depth, transmission, highlights
    vec4 facets;   // density, roughness, detail, outer edge glow
    vec4 focus;    // cut, polish, caustic gain, washout
    vec4 finish;   // bloom, stability, bend, flags
    vec4 reserved0;
    vec4 reserved1;
    vec4 reserved2;
    // Per-draw inputs. Axes are normalized with their lengths in w.
    vec4 tint;
    vec4 axisX;
    vec4 axisY;
    vec4 axisZ;
    vec4 camera;   // half field tangents and projection offsets
} cut;
layout(location=8) in vec4 localPosition;
layout(location=0) out vec4 glassColor;

#define IOR cut.transmissionIOR.w
#define scene opaqueScene
const float PI = 3.14159265359;
const vec3 KEY_LIGHT = vec3(-0.57, 0.76, 0.33);
vec3 profileInv;
bool puzzle;
bool shellFocus, tracing, deepRT, fresnelRT, echoFinish;
uint edgePolish, cutIndex, optionsRT;
float highlightStrength, glassRoughness, detail, density, glow, bloom, stability;
float refractionStrength, washout, insideGain;
bool feature(uint bit) { return (optionsRT & bit) != 0u; }
struct Hit {
    float enter;
    float leave;
    vec3 surface;
    vec3 exitSurface;
};

// The Blender shell is 0.38256 m tall. A slab clips two opposite
// faces with one division. These seven pairs describe all 32 triangles.
const vec4 SIDE = vec4(0.698741357, 0.0, 0.715374389, 0.071900486);
const vec4 TIP = vec4(0.448953309, 0.479324502, 0.754114678, 0.091685191);
const float TABLE_Z = 0.04537;

void clipPair(inout Hit h, vec3 origin, vec3 ray, vec4 plane) {
    float speed = dot(plane.xyz, ray);
    float pos = dot(plane.xyz, origin);
    if (abs(speed) < 1e-7) {
        if (abs(pos) > plane.w) h.enter = 1e8;
        return;
    }
    float inv = 1.0 / speed;
    float mid = -pos * inv;
    float span = plane.w * abs(inv);
    vec3 outNormal = sign(speed) * plane.xyz;
    if (mid - span > h.enter) {
        h.enter = mid - span;
        h.surface = -outNormal;
    }
    if (mid + span < h.leave) {
        h.leave = mid + span;
        h.exitSurface = outNormal;
    }
}

Hit traceCut(vec3 origin, vec3 ray, vec4 side, vec4 tip) {
    Hit h = Hit(-1e8, 1e8, vec3(0.0), vec3(0.0));
    vec4 mirrorX = vec4(-1.0, 1.0, 1.0, 1.0);
    vec4 mirrorY = vec4(1.0, -1.0, 1.0, 1.0);
    clipPair(h, origin, ray, side);
    clipPair(h, origin, ray, side * mirrorX);
    clipPair(h, origin, ray, tip);
    clipPair(h, origin, ray, tip * mirrorX);
    clipPair(h, origin, ray, tip * mirrorY);
    clipPair(h, origin, ray, tip * mirrorX * mirrorY);
    return h;
}

// The two diagonal ridges of Scissor cross. Clip their nonparallel
// faces individually, keeping the nearest valid entrance and exit.
void clipPanel(inout Hit h, vec3 origin, vec3 ray, vec4 plane) {
    float speed = dot(plane.xyz, ray);
    float gap = plane.w - dot(plane.xyz, origin);
    if (abs(speed) < 1e-7) {
        if (gap < 0.0) h.enter = 1e8;
        return;
    }
    float t = gap / speed;
    if (speed < 0.0 && t > h.enter) {
        h.enter = t;
        h.surface = plane.xyz;
    }
    if (speed > 0.0 && t < h.leave) {
        h.leave = t;
        h.exitSurface = plane.xyz;
    }
}

// The silver puzzle piece has a raised belt, broad upper panels and a
// longer lower point. Distances use the same height units as the pickup.
// The rasterized bevels supply their own entry normals.
const vec4 TOKEN_UP = vec4(0.515440,0.389223,0.763431,0.079063);
const vec4 TOKEN_DOWN = vec4(0.541928,-0.248516,0.802841,0.053057);
const vec4 TOKEN_BELT = vec4(0.558291,-0.076943,0.826070,0.061834);
void tokenPanels(inout Hit h,vec3 p,vec3 v,vec4 plane) {
    clipPanel(h,p,v,plane);
    clipPanel(h,p,v,plane*vec4(-1,1,1,1));
    clipPanel(h,p,v,plane*vec4(1,1,-1,1));
    clipPanel(h,p,v,plane*vec4(-1,1,-1,1));
}
Hit traceRupee(vec3 origin, vec3 ray) {
    if (puzzle) {
        Hit t = Hit(-1e8,1e8,vec3(0),vec3(0));
        tokenPanels(t,origin,ray,TOKEN_UP);
        tokenPanels(t,origin,ray,TOKEN_DOWN);
        tokenPanels(t,origin,ray,TOKEN_BELT);
        return t;
    }
    Hit h = traceCut(origin, ray, SIDE, TIP);
    clipPair(h, origin, ray, vec4(0.0, 0.0, 1.0, TABLE_Z));
    return h;
}

void scissorPlanes(inout Hit h,vec3 p,vec3 v,vec4 plane) {
    clipPanel(h,p,v,plane);
    clipPanel(h,p,v,plane*vec4(-1,1,-1,1));
    clipPanel(h,p,v,plane*vec4(-1,-1,1,1));
    clipPanel(h,p,v,plane*vec4(1,-1,-1,1));
}

void clipQuartet(inout Hit h,vec3 p,vec3 v,vec4 plane) {
    clipPair(h,p,v,plane);
    clipPair(h,p,v,plane*vec4(-1,1,1,1));
    clipPair(h,p,v,plane*vec4(-1,-1,1,1));
    clipPair(h,p,v,plane*vec4(1,-1,1,1));
}

// Each plane pair is calculated from the same internal triangles
// as its GLB. The outer 32 triangles are common to all eight cuts.
Hit traceInsert(vec3 origin, vec3 ray) {
    if (cutIndex == 0u) return traceCut(origin, ray,
        vec4(0.338171110, 0.0, 0.941084640, 0.028360212),
        vec4(0.173065012, 0.189617869, 0.966485160, 0.029125674));
    Hit h = Hit(-1e8, 1e8, vec3(0.0), vec3(0.0));
    if (cutIndex == 1u) { // lozenge
        clipQuartet(h,origin,ray,vec4(0.361221670, 0.196250186, 0.911594630, 0.032761967));
        return h;
    }
    if (cutIndex == 2u) { // step
        clipPair(h, origin, ray, vec4(0.374860664, 0.323524545, 0.868798798, 0.055361557));
        clipPair(h, origin, ray, vec4(0.0, 0.416852491, 0.908974147, 0.057921611));
        clipPair(h, origin, ray, vec4(-0.374860678, 0.323524557, 0.868798788, 0.055361559));
        clipPair(h, origin, ray, vec4(-0.629434884, 0.0, 0.777053233, 0.049515350));
        clipPair(h, origin, ray, vec4(-0.374860664, -0.323524545, 0.868798798, 0.055361557));
        clipPair(h, origin, ray, vec4(0.0, -0.416852491, 0.908974147, 0.057921611));
        clipPair(h, origin, ray, vec4(0.374860678, -0.323524557, 0.868798788, 0.055361559));
        clipPair(h, origin, ray, vec4(0.629434884, 0.0, 0.777053233, 0.049515350));
        clipPair(h, origin, ray, vec4(0.0, 0.0, 1.000000000, 0.029949319));
        return h;
    }
    if (cutIndex == 3u) { // sunburst
        clipQuartet(h,origin,ray,vec4(0.370884251, 0.054722673, 0.927065424, 0.031235603));
        clipQuartet(h,origin,ray,vec4(0.277753934, 0.152945574, 0.948398863, 0.031954390));
        clipQuartet(h,origin,ray,vec4(0.104117375, 0.213967306, 0.971276255, 0.032725197));
        return h;
    }
    if (cutIndex == 4u) { // Spoke
        h = traceCut(origin, ray, vec4(0.353883999, 0.0, 0.935289322, 0.036414663),
            vec4(0.183640215, 0.196063272, 0.963242163, 0.037502983));
        return h;
    }
    if (cutIndex == 5u) { // Keel
        h = traceCut(origin, ray, vec4(0.323587397, 0.0, 0.946198286, 0.033297143),
            vec4(0.291419113, 0.311133292, 0.904583316, 0.059513576));
        return h;
    }
    if (cutIndex == 6u) { // Crosscut
        h = traceCut(origin, ray, vec4(0.576507782, 0.0, 0.817091658, 0.059322651),
            vec4(0.225855313, 0.241134174, 0.943845161, 0.046124145));
        clipPair(h,origin,ray,vec4(0.0, 0.188368588, 0.982098404, 0.036031144));
        clipPair(h,origin,ray,vec4(0.0, -0.188368588, 0.982098404, 0.036031144));
        return h;
    }
    if (cutIndex == 7u) { // Scissor
        scissorPlanes(h, origin, ray, vec4(0.346399383, 0.369832916, 0.862108509, 0.070741640));
        scissorPlanes(h, origin, ray, vec4(0.201181279, 0.214790969, -0.955714880, 0.041085217));
        clipPair(h, origin, ray, vec4(0.487044997, 0.0, 0.873376878, 0.050116930));
        scissorPlanes(h, origin, ray, vec4(0.219266975, 0.121237199, -0.968103060, 0.034067982));
        clipPair(h, origin, ray, vec4(-0.487044997, 0.0, 0.873376878, 0.050116930));
        return h;
    }
    return h;
}

Hit traceCore(vec3 origin, vec3 ray) {
    return traceInsert(origin,ray);
}

// The transmitted ray retains 1-F of the energy. Only internal surfaces
// can launch extra rays. The front sheen and the six edge lights run once.
struct Branch {
    vec3 origin;
    vec3 direction;
    float lengthSoFar;
    float weight;
};

// Unpolarized dielectric reflectance, eta = incident IOR / transmitted IOR.
// A zero transmission vector is handled as total reflection by the caller.
float dielectric(vec3 dir, vec3 normal, vec3 transmitted, float eta) {
    float ci = clamp(abs(dot(dir, normal)), 0.0, 1.0);
    float ct = clamp(abs(dot(transmitted, normal)), 0.0, 1.0);
    float rs = (eta * ci - ct) / max(eta * ci + ct, 0.000001);
    float rp = (ci - eta * ct) / max(ci + eta * ct, 0.000001);
    return clamp(0.5 * (rs * rs + rp * rp), 0.0, 1.0);
}

// Squared distance to a finite mesh crease. Only physical folds are
// included, never the triangulation diagonals of a flat panel.
float foldDistance(vec3 p, vec3 a, vec3 b) {
    vec3 e = b - a;
    vec3 q = p - a;
    q -= e * clamp(dot(q, e) / dot(e, e), 0.0, 1.0);
    return dot(q,q);
}

float foldMask(vec3 p, float pixelWidth) {
    const vec3 shoulder = vec3(0.1029, 0.0949, 0.0);
    const vec3 tip = vec3(0.0, 0.19128, 0.0);
    vec3 q = abs(p);
    float d;
    if (cutIndex != 7u) {
        vec3 end = (cutIndex == 4u) ? vec3(0.0, 0.0, 0.038934116) :
            (cutIndex == 5u ? vec3(0.0, 0.088967921, 0.035190451) : vec3(0.050901760, 0.0, 0.036687917));
        d = min(foldDistance(q, shoulder, end), foldDistance(q, tip, end));
        if (cutIndex != 4u) d = min(d, foldDistance(q,vec3(0.0,0.0,end.z),end));
    } else {
        // The rear ridge slants the other way. Fold by a half turn in xy.
        if (p.z < 0.0) p.xz *= -1.0;
        if (p.y < 0.0) p.xy *= -1.0;
        vec3 end = vec3(0.039795922, 0.071974048, 0.035190451);
        vec3 left = vec3(-shoulder.x,shoulder.y,0.0);
        d = min(foldDistance(p, end, tip), foldDistance(p, end, shoulder));
        d = min(d, foldDistance(p, end, left));
        d = min(d, foldDistance(p, vec3(-end.xy,end.z), left));
        d = min(d, foldDistance(p, vec3(-end.xy,end.z), end));
    }
    float w = 0.0011 + 0.76 * min(pixelWidth, 0.005);
    return 1.0 - smoothstep(0.0, w*w, d);
}

// Follow a physical crossing of the low-index core. Gradually match its
// index to the shell as the gem shrinks. Return the optical path in glass.
float throughCore(inout vec3 start, inout vec3 ray, float amount, inout float flash, vec3 keyDir, vec3 fillDir, inout float caustic, bool collect, float traveled, inout Branch core, bool firstRay, float px, inout float fold) {
    Hit a = traceCore(start, ray);
    if (a.enter <= 0.00001 || a.enter >= a.leave) return 0.0;
    amount *= smoothstep(0.0, 0.006, a.leave - a.enter);
    if (amount < 0.001) return 0.0;
    vec3 p = start + ray * a.enter;
    if (firstRay && cutIndex >= 4u) {
        // Modulate transmitted light once at the first refracted hit.
        // Adjacent faces catch different portions of the directional light.
        // No extra emission, including at the ridge ends.
        vec3 d = normalize(keyDir - fillDir);
        float tilt = dot(a.surface.xy, d.xy);
        float edge = foldMask(p * profileInv, px);
        float response = clamp(2.75 * tilt, -1.0, 1.0);
        float gain = 0.58 * response + edge * (0.15 * response + 0.11);
        fold = 1.0 + amount * gain * (1.0 - 0.72 * glassRoughness);
    }
    float ratio = mix(1.0, 0.72, amount);
    vec3 inner = refract(ray, a.surface, 1.0 / ratio);
    // A broad directional source, seen through the insert. This is
    // evaluated from the actual facet normals, with no reflection map.
    float lit = clamp(0.5 + 0.66 * dot(a.surface, keyDir), 0.0, 1.0);
    float line = max(0.0, dot(reflect(ray, a.surface), keyDir));
    float glint = max(0.0, dot(reflect(ray, a.surface),
        fillDir));
    caustic += amount * (0.26 * lit * lit + 0.26 * pow(line, 12.0) + 0.18 * pow(glint, 14.0));
    if (dot(inner, inner) < 0.01) {
        ray = reflect(ray, a.surface);
        start = p + 0.00002 * ray;
        flash += 0.34;
        return a.enter;
    }
    Hit b = traceCore(p, inner);
    if (b.leave <= 0.00001 || b.leave > 0.4) return 0.0;
    if (collect) {
        float f = dielectric(ray, a.surface, inner, 1.0 / ratio);
        if (f > core.weight)
            core = Branch(p, reflect(ray, a.surface), traveled + a.enter, f);
    }
    float focus = max(0.0, dot(reflect(inner, b.exitSurface), keyDir));
    caustic += amount * (0.16 * pow(focus, 5.0));
    ray = refract(inner, -b.exitSurface, ratio);
    start = p + b.leave * inner + 0.00002 * ray;
    flash += amount * 0.38 * (1.0 - abs(dot(inner, b.exitSurface)));
    return a.enter + b.leave * ratio;
}

// Distance to the nearest adjacent facet on the visible surface. Folding
// the signs makes every highlight identical on the opposite side.
float polishedEdge(vec3 p, vec3 n, float pixelWidth) {
    vec3 q = abs(p);
    if (puzzle) {
        float distance = min(abs(p.y-0.04568),min(q.x,q.z));
        return 1.0 - smoothstep(0.0,0.00115+0.62*min(pixelWidth,0.005),distance);
    }
    float side = SIDE.w - dot(q, SIDE.xyz);
    float tip = TIP.w - dot(q, TIP.xyz);
    float table = TABLE_Z - q.z;
    float edge;
    if (abs(n.z) > 0.99) edge = min(side, tip);
    else if (abs(n.y) < 0.05) edge = min(min(tip, table), q.z);
    else edge = min(min(side, table), min(q.x, q.z));
    float width = 0.00115 + 0.62 * min(pixelWidth, 0.005);
    return 1.0 - smoothstep(0.0, width, max(0.0, edge));
}

// Ease the studio light colors out near clear glass. Background light always
// keeps its own RGB. Only the artist's tint is removed.
vec3 lightTint(vec3 rgb) {
    return mix(vec3(1.0), rgb, min(1.0, 4.0*density));
}
vec3 facetShine(vec3 normal, vec3 eye) {
    if (highlightStrength <= 0.0) return vec3(0.0);
    vec3 key = normalize(vec3(-0.48, 0.78, 0.40));
    vec3 fill = normalize(vec3(0.70, 0.40, -0.55));
    float roughness = max(glassRoughness,0.32*stability);
    float glint = pow(max(0.0, dot(normal, normalize(eye + key))), mix(68.0, 9.0, roughness));
    float softGlint = pow(max(0.0, dot(normal, normalize(eye + fill))), mix(32.0, 5.0, roughness));
    float peak = mix(1.0, 0.32, roughness);
    float facing = clamp(dot(eye, normal), 0.0, 1.0);
    float fresnel = 0.038 + 0.962 * pow(1.0 - facing, 5.0);
    vec3 shine = lightTint(vec3(1.00, 0.97, 0.86)) * (0.30 * glint * peak * max(dot(normal, key), 0.0))
        + lightTint(vec3(0.70, 0.86, 1.00)) * (0.14 * softGlint * peak * max(dot(normal, fill), 0.0) + 0.078 * fresnel);
    return shine * highlightStrength;
}

// Linear channel transmission per unit of optical thickness. The order
// follows main.ts (green, blue, red, purple, two ambers, silver, gold).
vec3 gemstone(uint id) {
    if (id == 0u) return vec3(0.018, 1.0, 0.23);
    if (id == 1u) return vec3(0.045, 0.27, 1.0);
    if (id == 2u) return vec3(1.0, 0.024, 0.054);
    if (id == 3u) return vec3(0.52, 0.042, 1.0);
    if (id == 6u) return vec3(0.74, 0.87, 1.0);
    if (id == 7u) return vec3(1.0, 0.68, 0.025);
    return vec3(1.0, 0.32, 0.022);
}

// The six edges of the GLB's outer hexagon meet at z = 0. Folding
// x and y maps those edges to one half-side and one slope. The minimum
// distance makes one continuous light field, including at the joints.
vec2 outerEdgeLight(vec3 point) {
    if (puzzle) {
        float d = min(abs(point.y-0.04568), min(abs(point.x),abs(point.z)));
        return exp2(-d*d*vec2(14800.0,1830.0));
    }
    const vec2 shoulder = vec2(0.1029, 0.0949);
    const vec2 apex = vec2(0.0, 0.19128);
    const vec2 slope = shoulder - apex;
    vec2 p = abs(point.xy);
    vec2 sideDelta = p - vec2(shoulder.x, min(p.y, shoulder.y));
    float t = clamp(dot(p - apex, slope) / dot(slope, slope), 0.0, 1.0);
    vec2 slopeDelta = p - (apex + t * slope);
    float d2 = point.z * point.z + min(dot(sideDelta, sideDelta), dot(slopeDelta, slopeDelta));
    // Both falloffs end before reaching the central hexagon (z = +/-0.04537).
    float cutoff = 1.0 - smoothstep(0.022 * 0.022, 0.039 * 0.039, d2);
    return cutoff * exp2(-d2 * vec2(14800.0, 1830.0));
}

// Original cut-glass finish based on the green crystal in the reference.
// Choose one gem hue per pickup. No metal, mount, or environment map.
vec3 echoHue(uint kind) {
    if (kind == 0u) return vec3(0.232, 0.95, 0.008);
    if (kind == 1u) return vec3(0.028, 0.205, 1.0);
    if (kind == 2u) return vec3(1.0, 0.016, 0.032);
    if (kind == 3u) return vec3(0.52, 0.024, 1.0);
    if (kind == 6u) return vec3(0.84, 0.93, 1.0);
    if (kind == 7u) return vec3(1.0, 0.69, 0.012);
    return vec3(1.0, 0.265, 0.018);
}

// The first two core intersections provide broad, stable facets. The
// exit normal darkens opposing faces as they turn away from the light.
vec3 echoBody(vec3 entry, vec3 incoming, vec3 localN, mat3 basis, vec3 hue,
              float amount, vec3 traced, float facing) {
    vec3 n = basis * localN;
    vec3 key = normalize(vec3(0.74, 0.54, -0.39));
    vec3 side = normalize(vec3(-0.74, -0.49, -0.46));
    float facingKey = max(0.0, dot(n, key));
    float sideLight = max(0.0, dot(n, side));
    float cutLight = 0.0;
    float depth = 0.0;
    if (tracing && amount > 0.001) {
        vec3 dir = refract(incoming, localN, 1.0 / IOR);
        Hit core = traceCore(entry, dir);
        if (core.enter > 0.0 && core.enter < core.leave) {
            vec3 first = basis * core.surface;
            vec3 last = basis * core.exitSurface;
            float returnKey = max(0.0, dot(reflect(basis * dir, first), key));
            float secondary = max(0.0, dot(last, -side));
            float lit = max(0.0, dot(first, key));
            cutLight = 0.26 * pow(lit, 4.0) + 0.45 * pow(returnKey, 8.0)
                + 0.38 * pow(secondary, 9.0) + 0.072 * pow(max(0.0, dot(first, side)), 4.0);
            float span = core.leave - core.enter;
            cutLight *= smoothstep(0.0, 0.006, span);
            depth = amount * smoothstep(0.0, 0.082, span);
        }
    }
    float crown = 1.0 - smoothstep(0.80, 0.99, abs(localN.z));
    float light = 0.003 + 0.032 * facingKey + 0.016 * sideLight;
    light += crown * (0.49 * pow(facingKey, 3.6) + 0.88 * pow(sideLight, 3.0));
    light += cutLight * amount;
    light *= 1.0 - 0.60 * depth;
    float tint = min(1.0, density * 1.45);
    vec3 filterColor = pow(hue, vec3(tint * (1.07 + 0.72 * depth)));
    vec3 pigment = filterColor * light;
    // Keep fine reflected shapes visible through a denser gemstone body.
    float transmission = 0.119 + 0.18 * crown + 0.045 * (1.0 - facing);
    return mix(traced, pigment + traced * transmission * mix(vec3(1.0), sqrt(filterColor), 0.68), tint);
}

// Only the diffuse lens component
// can extend outside the crystal. It has no sharp point source.
vec3 scatterLight(vec2 dist, float height, float peak, vec3 tint, float radius) {
    float size = clamp(0.081 * height, 5.0, 52.0);
    // Integrate a finite angular light source on small rotating faces.
    float width = max(size, 0.026 * radius);
    float radial = dot(dist,dist) / (width*width);
    float veil = 0.158 * bloom * peak * (size/width) * (2.5 * exp2(-20.0*radial) + exp2(-3.8*radial));
    return veil * mix(vec3(1.0),tint,0.61);
}

// Caustic and spectral rays use the same physical entry, TIR, exit,
// and optical distance as the primary ray. No secondary sheen or splits.
float crossInsert(inout vec3 at, inout vec3 dir, float amount) {
    if (amount<0.001) return 0.0;
    float unused=0.0, flash=0.0, fold=1.0;
    Branch branch = Branch(vec3(0),vec3(0),0.0,0.0);
    return throughCore(at,dir,amount,flash,vec3(0),vec3(0),unused,false,0.0,branch,false,0.0,fold);
}

// A directional beam starts on one illuminated face of each opposing
// pair. Refract at the entrance and exit, redirecting a trapped ray twice.
// Evaluate its footprint perpendicular to the outgoing direction. The
// width represents the finite facet and a small source, not a point spark.
float castBeam(vec3 p, vec3 sun, vec3 floorN, vec3 center, vec3 n, float width, float footprint, bool inside) {
    n = normalize(n * profileInv);
    float incidence = dot(n,sun);
    float facing = abs(incidence);
    if (facing < 0.035) return 0.0;
    n *= sign(incidence);
    vec3 at = center * sign(incidence) / profileInv;
    vec3 dir = refract(-sun,n,1.0/IOR);
    float path = 0.0;
    float power = facing * smoothstep(0.035,0.22,facing);
    float insert = detail * (1.0-smoothstep(0.0095,0.029,footprint));
    [[dont_unroll]] for (int stepNo=0; stepNo<3; stepNo++) {
        if (insert>0.0) path += crossInsert(at,dir,insert);
        Hit h = traceRupee(at,dir);
        if (h.leave < 0.00001 || h.leave > 0.41 || h.enter > h.leave) return 0.0;
        at += h.leave * dir;
        path += h.leave;
        vec3 outRay = refract(dir,-h.exitSurface,IOR);
        // Inside receivers lie on the struck shell, before a possible TIR.
        // Match both the hit position and the receiving hemisphere.
        if (inside) {
            vec3 diff = p-at;
            vec3 axis = cross(dir,abs(dir.y)<0.95 ? vec3(0,1,0) : vec3(1,0,0));
            float side = dot(diff,normalize(axis));
            float w = 0.012*washout + 0.32*width + 0.54*footprint + (0.008+0.050*glassRoughness)*path;
            float radius = (0.16*dot(diff,diff)+0.84*side*side)/(w*w);
            float capture = max(dot(dir,floorN),0.0);
            float hit = capture * power * exp2(-1.65*radius-2.7*path*density);
            if (hit>0.002 || dot(outRay,outRay)>0.5) return hit;
        } else if (dot(outRay,outRay)>0.5) {
            float facingGround = -dot(outRay,floorN);
            vec3 diff = p-at;
            float travel = dot(diff,outRay);
            if (travel < 0.0 || facingGround < 0.03) return 0.0;
            vec3 radial = diff - travel*outRay;
            // Keep the ribbon aligned to the facet rather than the camera.
            vec3 tangent = abs(n.y) < 0.1 ? vec3(0.0,1.0,0.0) : normalize(cross(n,vec3(0.0,0.0,1.0)));
            vec3 axis = tangent-outRay*dot(outRay,tangent);
            float along = dot(radial,axis) * inversesqrt(max(0.0001,dot(axis,axis)));
            float along2 = along*along;
            float cross2 = max(0.0,dot(radial,radial)-along2);
            float blur = 0.5*footprint + (0.008 + 0.057*glassRoughness)*travel;
            if (feature(128u) && footprint<0.0038) blur += 0.0105*travel;
            float w = 0.76*width+blur, l = width*2.10+blur;
            float u2 = cross2/(w*w), v2 = along2/(l*l);
            // A narrow focus within a wider penumbra, softened by roughness.
            float profile = 0.22*exp2(-1.85*(u2+v2))
                + 0.89*exp2(-1.85*(4.2*u2+1.8*v2));
            // Concentrate the brightest return toward the exit bevel.
            float tip = along/l - 0.29*dot(h.exitSurface,tangent);
            profile += 0.94*exp2(-10.0*(2.30*u2+1.80*tip*tip));
            float fresnel = smoothstep(0.0,0.42,dot(outRay,h.exitSurface));
            return profile * power * fresnel * sqrt(facingGround)
                * (width/w) * exp2(-3.0*path*density);
        }
        dir = reflect(dir,h.exitSurface);
        power *= 0.80;
    }
    return 0.0;
}

float refractedLight(vec3 p, vec3 sun, vec3 floorN, float px, bool inside) {
    float sum = 0.0;
    [[dont_unroll]] for (int i=0; i<7; ++i) {
        vec3 s = vec3((i&1)==0 ? 1.0 : -1.0,i<5 ? 1.0 : -1.0,1.0);
        vec3 center = i==0 ? vec3(0,0,TABLE_Z) : (i<3 ? vec3(0.079675,0,0.022685) : vec3(0.0398375,0.1182767,0.022685));
        vec3 n = i==0 ? vec3(0,0,1) : (i<3 ? SIDE.xyz : TIP.xyz);
        sum += castBeam(p,sun,floorN,s*center,s*n,i==0 ? 0.034 : (i<3 ? 0.022 : 0.019),px,inside);
    }
    return sum;
}

// Gather incoming light on a back facet, through the glass. Project the
// point toward each illuminated entry plane along its refracted direction.
// Clipping the projected aperture against its neighbours gives moving
// seams and regions where several facets concentrate light on one spot.
vec2 facetFlux(vec3 p, vec3 back, vec3 sun, vec4 plane, float px) {
    vec3 n = plane.xyz * profileInv;
    float inv = inversesqrt(dot(n,n));
    n *= inv;
    float c = dot(n,sun);
    float power = abs(c);
    if (power < 0.045) return vec2(0.0);
    n *= sign(c);
    vec3 beam = refract(-sun,n,1.0/IOR);
    float capture = dot(beam,back);
    if (capture <= 0.0) return vec2(0.0);
    float t = (plane.w*inv - dot(p,n)) / max(0.65,-dot(n,beam));
    if (t <= 0.0001) return vec2(0.0);
    vec3 footprint = (p-beam*t)*profileInv;
    vec3 local = footprint*sign(plane.xyz)*sign(c);
    vec3 q = abs(footprint);
    float side = SIDE.w-dot(q,SIDE.xyz);
    float tip  = TIP.w-dot(q,TIP.xyz);
    float table = TABLE_Z-q.z;
    float margin;
    if (plane.z == 1.0) margin = min(side,tip);
    else if (plane.y == 0.0) margin = min(min(tip,table),min(local.x,local.z));
    else margin = min(min(table,side),min(local.z,min(local.x,local.y)));
    float w = 0.010*washout + (feature(128u) ? 0.0032 : 0.0012) + 0.62*px + (0.007 + 0.055*glassRoughness)*t;
    float coverage = smoothstep(-w,w,margin);
    float energy = power * capture * smoothstep(0.002,0.024,t) * exp2(-2.7*t*density);
    // Only the side of the beam compressed by refraction should flash.
    // The projected incident direction singles out that edge of the aperture.
    vec3 center = plane.z==1.0 ? vec3(0.0,0.0,TABLE_Z) :
        (plane.y==0.0 ? vec3(0.079675,0.0,0.022685) : vec3(0.0398375,0.1182767,0.022685));
    vec3 offset = (footprint-center*sign(plane.xyz)*sign(c))/profileInv;
    float taper = smoothstep(-0.006,0.022,dot(offset,sun));
    float seam = 1.0-smoothstep(0.0,1.85*w,abs(margin-1.10*w));
    return vec2(coverage,coverage*seam*taper)*energy;
}

float internalFocus(vec3 point, vec3 normal, vec3 sun, float px) {
    vec2 flux = vec2(0);
    for (int i=0;i<7;i++) {
        vec4 signFlip=vec4((i&1)==0?1:-1,i<5?1:-1,1,1);
        vec4 plane=i==0?vec4(0,0,1,TABLE_Z):(i<3?SIDE:TIP);
        flux += facetFlux(point,normal,sun,signFlip*plane,px);
    }
    float fold = smoothstep(0.61,1.55,flux.x);
    float line = smoothstep(0.04,0.75,flux.y);
    return (0.15*fold+0.85*line)*(0.54+0.46*fold);
}

// Internal caustics are evaluated entirely in the convex insert. Follow
// a reverse light path through an inner panel and measure the illuminated
// fold on the opposing panel. No shell planes or shell-hit light samples.
float panelFocus(vec3 point, vec3 normal, vec3 sun, float ratio, float px) {
    float receiving = -dot(sun,normal);
    if (receiving <= 0.0) return 0.0;
    vec3 beam = refract(sun,normal,ratio);
    Hit source = traceCore(point,beam);
    if (source.leave<=0.0001 || source.leave>0.4) return 0.0;
    vec3 q = point+source.leave*beam;
    vec3 n = source.exitSurface;
    vec3 outside = refract(beam,-n,ratio);
    float alignment = smoothstep(0.35,0.98,dot(outside,sun));
    // The projected incident direction selects the converging side of a
    // fold. Intersect along that panel to find its actual shared edge.
    vec3 slope = sun-n*dot(n,sun);
    float tilt = length(slope);
    if (tilt<0.005) return 0.0;
    vec3 tangent = -slope/tilt;
    Hit span = traceCore(q-0.000025*n,tangent);
    if (span.leave<0.0 || span.leave>0.4) return 0.0;
    float bend = length(n-span.exitSurface);
    vec3 ridge = q+tangent*span.leave;
    // The connected cuts share the six outside edges. Reject these edges
    // even if the ray samples the bright side of their internal neighbour.
    float rim = smoothstep(0.0015,0.013,abs(ridge.z*profileInv.z));
    // Suppress grazing slivers. The footprint broadens with travel and
    // tapers before the ends of the crease instead of outlining a panel.
    float across = dot(tangent,span.exitSurface);
    if (rim<=0.0 || across<0.035) return 0.0;
    vec3 along = normalize(cross(n,span.exitSurface));
    Hit edge = traceCore(ridge-0.000035*(n+span.exitSurface),along);
    float reach = clamp(-edge.enter/max(0.001,edge.leave-edge.enter),0.0,1.0);
    float taper = 4.0*reach*(1.0-reach)*smoothstep(0.035,0.28,across);
    float path = source.leave;
    float width = 0.019*washout + (feature(128u) ? 0.0105 : 0.0062)+0.82*px+path*(0.030+0.070*glassRoughness);
    float d = (span.leave - 0.16*path*tilt)/width;
    float focus = taper*(0.70*exp2(-1.75*d*d)+0.22*exp2(-0.38*d*d));
    float power = sqrt(receiving)*smoothstep(0.03,0.40,tilt)*smoothstep(0.025,0.48,bend);
    return rim*alignment*power*focus*smoothstep(0.004,0.033,path)*exp2(-2.7*path*density);
}

// Only the first transmitted camera segment is eligible. A shell reflection
// cannot create a second caustic, and a missed insert contributes zero.
float insertFocus(vec3 at, vec3 dir, float amount, vec3 key, vec3 fill, float px) {
    if (amount<=0.001) return 0.0;
    Hit a = traceCore(at,dir);
    if (a.enter<=0.00001 || a.enter>=a.leave) return 0.0;
    float weight = amount*smoothstep(0.0,0.006,a.leave-a.enter);
    float ratio = mix(1.0,0.72,weight);
    vec3 p = at+a.enter*dir;
    vec3 n = a.surface;
    float peak = 0.0;
    [[dont_unroll]] for (int face=0; face<2; face++) {
        float focus = max(panelFocus(p,n,key,ratio,px),0.60*panelFocus(p,n,fill,ratio,px));
        float rim = smoothstep(0.002,0.014,abs(p.z*profileInv.z));
        peak = max(peak,rim*focus*(face==0 ? 1.0 : 0.80));
        if (face==1) break;
        vec3 inner = refract(dir,n,1.0/ratio);
        if (dot(inner,inner)<0.01) break;
        Hit b = traceCore(p,inner);
        if (b.leave<=0.00001 || b.leave>0.4) break;
        p += b.leave*inner;
        n = b.exitSurface;
    }
    return weight*peak;
}

// Dispersion uses two extra direct paths. Bound their displacement
// from the main path, including where a band enters total reflection.
vec2 spectralOffset(vec3 pos, vec3 ray, vec3 normal, float index, float amount, mat3 toView, vec2 lens) {
    vec3 dir = refract(ray,normal,1.0/index);
    crossInsert(pos,dir,amount);
    Hit h = traceRupee(pos,dir);
    if (h.leave<0.00001 || h.leave>0.4) return vec2(0.0);
    vec3 outDir = toView * refract(dir,-h.exitSurface,index);
    return vec2(0.5,-0.5)*outDir.xy/(lens*max(outDir.z,0.35));
}

// Blend the normals only near seams. Mirrored signs merge at the
// narrow waist and the tip. This changes optical rays, not the outline.
vec3 softened(vec3 p,vec3 n,float px) {
    if(edgePolish==0u || px>0.014) return n;
    vec3 q=abs(p*profileInv);
    float r=edgePolish==1u ? 0.0012 : (edgePolish==2u ? 0.0032 : 0.0065);
    if (puzzle) {
        vec3 smoothN=n*smoothstep(vec3(0),vec3(3.0*r),q);
        smoothN.y=n.y;
        if (dot(smoothN,smoothN)<0.00001) return n;
        return normalize(mix(n,normalize(smoothN),1.0-smoothstep(0.004,0.014,px)));
    }
    vec3 d=vec3(SIDE.w-dot(q,SIDE.xyz),TIP.w-dot(q,TIP.xyz),TABLE_Z-q.z);
    float limit=min(d.x,min(d.y,d.z));
    vec3 w=exp2((limit-d)/r);
    vec3 sum=w.x*SIDE.xyz+w.y*TIP.xyz+vec3(0,0,w.z);
    vec3 v=sum*sign(p)*smoothstep(vec3(0),vec3(3.0*r),q)*profileInv;
    if(dot(v,v)<0.00001) return n;
    vec3 m=normalize(v);
    return normalize(mix(n,m,1.0-smoothstep(0.004,0.014,px)));
}


// Read only from the background snapshot. The game's own depth and the native
// vertex shader decide which fragments belong to this crystal.
vec3 backgroundTap(vec2 point) {
    vec2 h = 0.5/vec2(textureSize(scene,0));
    return max(vec3(0),textureLod(scene, clamp(point,h,1.0-h),0.0).rgb);
}
vec3 sampleGlass(vec2 at, vec2 size, float height) {
    vec3 center = backgroundTap(at);
    float blur = max(glassRoughness,stability*0.09) * min(0.025*size.y,0.16*height);
    if (blur < 0.25) return center;
    vec2 h = vec2(blur/size.x,0.0), v = vec2(0.0,blur/size.y);
    return 0.36*center + 0.16*(backgroundTap(at-h)+backgroundTap(at+h)+backgroundTap(at-v)+backgroundTap(at+v));
}

vec2 glassUV(vec2 uv, vec2 size, vec3 ray, vec3 outgoing, vec2 travel, float height) {
    vec2 bend = outgoing.xy / max(-outgoing.z,0.35) - ray.xy / max(-ray.z,0.35);
    float reach = min(cut.controls.x * (size.y / 1080.0),0.31*height);
    vec2 offset = travel * min(1.0,reach/max(height*0.17,0.01)) + bend*reach;
    offset *= min(1.0,1.65*reach/max(length(offset),0.001));
    return uv + vec2(1,-1)*offset*refractionStrength/size;
}

vec3 drawTint() {
    vec3 dye = cut.tint.xyz;
    float peak = max(dye.r,max(dye.g,dye.b));
    if (cut.tint.w > 0.0 && peak >= 0.001) return dye / peak;
    return cut.transmissionIOR.rgb;
}

uint pigment() {
    // Opaque and fading metals both carry the same explicit palette bits.
    if (feature(4096u)) return feature(8192u) ? 7u : 6u;
    vec3 t = drawTint();
    if (min(t.r,min(t.g,t.b)) > 0.58) return 6u;
    if (t.g >= max(t.r,t.b)) return 0u;
    if (min(t.r,t.b) > max(0.085,t.g*1.35)) return 3u;
    if (t.b > t.r) return 1u;
    return t.g>0.095 ? 7u : 2u;
}

// Transmission controls incident light from behind the crystal. The remaining
// energy uses the crystal's own pigment and the light on this facet.
vec3 crystalBody(vec3 tint, vec3 normal) {
    float key = max(0.0,dot(normal,normalize(KEY_LIGHT)));
    float fill = max(0.0,dot(normal,normalize(vec3(0.65,-0.36,0.52))));
    return tint * (0.10 + 0.30*key + 0.11*fill);
}

// Opaque native draws are in linear light, before exposure and the game's
// night grading. A constant "white" fill here can light an entire dark gem.
// In clear glass concentrate the light already passing through the cut.
// A scalar gain preserves the sampled RGB ratios, with no emission floor.
vec3 finishTransmission(vec3 incidentLight, float contrast, float sparkle, vec3 styled) {
    float clear = cut.controls.z * (1.0 - smoothstep(0.0, 0.30, density));
    if (clear <= 0.0) return styled;
    float focus = clamp(sparkle, 0.0, 1.0);
    float gain = clamp(1.0 + 0.35 * (contrast - 1.0), 0.84, 1.16)
               + 0.42 * focus / (0.25 + focus);
    vec3 transmitted = incidentLight * gain;
    if (clear >= 1.0) return transmitted;
    return mix(styled, transmitted, clear);
}

vec3 shade(vec3 entry, vec3 facet, mat3 basis, vec3 ray, vec2 lens, float px, uint kind) {
    vec2 size = vec2(textureSize(scene,0));
    vec2 uv = gl_FragCoord.xy / size;
    float transmissionWeight = cut.controls.z;
    mat3 toLocal = transpose(basis);
    mat3 viewAxes = mat3(1,0,0, 0,1,0, 0,0,-1);
    vec3 incident = toLocal*ray;
    vec3 localN = softened(entry,facet,px);
    localN = normalize(mix(facet,localN,smoothstep(0.0,0.06,-dot(incident,localN))));
    vec3 normal = basis * localN;
    float height = 0.38256 / max(1e-6, px);
    // Stabilize thin, high-contrast features before the temporal resolve.
    // Use this frame only, with stronger filtering on subpixel details.
    float fine = stability*(1.0-smoothstep(24.0,138.0,height));
    float resolution = smoothstep(13.0, 40.0, height)*(1.0-0.66*fine);
    float amount = detail * resolution;
    refractionStrength *= 1.0-0.36*fine;
    float facing = clamp(-dot(incident, localN), 0.0, 1.0);
    // The polish is on the outside and survives an empty interior.
    float rim = polishedEdge(entry * profileInv, facet, px) * cut.facets.z * resolution;
    rim *= 1.0 - 0.82 * smoothstep(0.035, TABLE_Z, abs(entry.z * profileInv.z));
    float resolved = smoothstep(20.0,64.0,height);
    vec3 polish = normal;
    if (feature(16u) && resolved>0.0) {
        // Object-space slopes stay attached to the cut as it spins.
        vec3 slopes = sin(137.0*entry.yzx + 53.0*entry.zxy)*cos(98.0*entry);
        polish = normalize(normal + basis*slopes*((0.037+0.085*glassRoughness)*resolved*(1.0-0.90*stability)));
    }
    vec3 gloss = facetShine(polish,-ray);
    gloss += lightTint(vec3(0.85, 0.95, 1.0)) * (rim * (0.25 - 0.12 * facing)
        * (1.0 - 0.8 * glassRoughness) * highlightStrength);

    vec3 hue = density <= 0.0 ? vec3(1.0) : (echoFinish ? echoHue(kind) : gemstone(kind));
    vec3 fillDir = toLocal * normalize(vec3(0.43, -0.46, -0.78));
    vec3 keyDir = toLocal * normalize(KEY_LIGHT);
    // The glass boundary can reflect even without an insert. Only the
    // optional inner faces use the cut amount, including on secondary rays.
    float splitAmount = fresnelRT ? smoothstep(20.0, 52.0, height) : 0.0;
    int lastBounce = height < 16.0 ? 1 : (deepRT ? 8 : 3);
    Branch core = Branch(vec3(0.0), vec3(0.0), 0.0, 0.0);
    Branch shell = core;
    vec3 body = vec3(0.0);
    vec3 incidentLight = vec3(0.0);
    float flashes = 0.0;
    float accents = 0.0;
    float fold = 1.0;
    float lensGain = highlightStrength * (1.0-glassRoughness) * smoothstep(25.0,87.0,height);
    bool focusLens = (bloom > 0.0) && lensGain > 0.001;
    vec3 causticLight = vec3(0.0);
    float innerPeak = 0.0;
    float innerStrength = insideGain * smoothstep(12.0,41.0,height)
        * (1.0-0.74*glassRoughness);

    if (!tracing) {
        // Tint the reconstructed background and light the front
        // facet. Echo's surface response, polish and outer glow are shared.
        vec3 behind = transmissionWeight > 0.0 ? backgroundTap(uv) : vec3(0);
        incidentLight = behind;
        float luma = dot(behind,vec3(0.2126,0.7152,0.0722));
        float key = max(0.0,dot(normal,normalize(KEY_LIGHT)));
        vec3 pigment = pow(hue,vec3(density*(1.16+0.69*(1.0-facing))));
        vec3 transmitted = mix(behind,vec3(luma),density)*pigment*(1.0-0.44*density);
        body = mix(crystalBody(pigment,normal),transmitted,transmissionWeight)
            + hue*density*(0.11+0.24*key+0.09*(1.0-facing));
    } else {
        float litCut = amount;
        if (shellFocus && innerStrength>0.0 && litCut>0.001) {
            vec3 dir = refract(incident,localN,1.0/IOR);
            Hit cut = traceCore(entry,dir);
            if (cut.enter>0.00001 && cut.enter<cut.leave) {
                vec3 hit = entry+dir*cut.enter;
                float focus = internalFocus(hit,-cut.surface,keyDir,px);
                innerPeak = min(1.0,2.1*focus) * litCut * smoothstep(0.0,0.006,cut.leave-cut.enter);
            }
        } else if (!shellFocus && innerStrength>0.0)
            innerPeak = insertFocus(entry,refract(incident,localN,1.0/IOR),amount,keyDir,fillDir,px);

        // One main path, one reflected branch at the most reflective core
        // entry, and one at the shell's transmitting exit. Secondary rays
        // can undergo total reflection but never recursively split.
        [[dont_unroll]] for (int pathIndex = 0; pathIndex < 3; pathIndex++) {
            if (pathIndex > 0 && splitAmount == 0.0) break;
            bool primary = pathIndex == 0;
            bool collect = primary && splitAmount > 0.0;
            vec3 inside = refract(incident, localN, 1.0 / IOR);
            vec3 pos = entry + 0.00002 * inside;
            float path = 0.0;
            if (!primary) {
                Branch branch = pathIndex == 1 ? core : shell;
                if (branch.weight <= 0.0) continue;
                inside = branch.direction;
                pos = branch.origin + 0.00002 * inside;
                path = branch.lengthSoFar;
            }
            vec3 outside = vec3(0.0);
            float flash = 0.0;
            float backLight = 0.0;
            float caustic = 0.0;
            vec3 reflection = vec3(0.0);
            float exitMix = 0.0;
            vec3 exitLight = vec3(0.0);
            vec4 exitState = vec4(0.0);
            float exitFocus = 0.0;
            [[dont_unroll]] for (int stepIndex = 0; stepIndex < 9; stepIndex++) {
                if (amount > 0.001) {
                    float segment = throughCore(pos, inside, amount, flash, keyDir, fillDir,
                                                caustic, collect, path, core, primary && stepIndex == 0, px, fold);
                    path += segment;
                }
                Hit back = traceRupee(pos, inside);
                if (back.leave <= 0.0 || back.leave > 0.40) break;
                pos += back.leave * inside;
                path += back.leave;
                vec3 n = back.exitSurface;
                // Use the better of the direct and once-reflected paths.
                // Fresnel branches and deeper reflections never stack this light.
                if (shellFocus && primary && stepIndex<2 && innerStrength>0.0) {
                    float focus = internalFocus(pos,n,keyDir,px);
                    if (litCut>0.001) {
                        float blur = feature(128u) ? 0.005 : 0.0;
                        float bent = refractedLight(pos,keyDir,n,px+blur,true);
                        focus = mix(focus,max(0.40*focus,1.0-exp2(-4.2*bent)),litCut);
                    }
                    innerPeak = max(innerPeak,focus * (stepIndex==0 ? 1.0 : 0.68));
                }
                backLight = max(0.0, dot(basis * n, normalize(vec3(0.58, 0.67, -0.46))));
                outside = refract(inside, -n, IOR);
                if (dot(outside, outside) > 0.01) {
                    if (collect) {
                        float f = dielectric(inside, n, outside, IOR);
                        shell = Branch(pos, reflect(inside,n), path, f);
                        break;
                    }
                    // A planar face can cross the critical angle all at once.
                    // For a grazing exit, retain its sample and follow the
                    // reflection in the remaining bounce budget. Blend the
                    // endpoints once. Explicit Fresnel already splits them.
                    float cosine = dot(n,outside);
                    float band = 0.085 * sqrt(max(IOR*IOR-1.0,0.0));
                    if (!primary || exitMix>0.0 || cosine*cosine>=band || band<0.001) break;
                    exitMix = smoothstep(0.0,band,cosine*cosine);
                    if (transmissionWeight>0.0) {
                        vec2 travel = (basis*(pos-entry)).xy/max(px,0.00001);
                        exitLight = sampleGlass(glassUV(uv,size,ray,basis*outside,travel,height),size,height);
                    }
                    exitState = vec4(path,flash,backLight,caustic);
                    exitFocus = innerPeak;
                    outside = vec3(0);
                }
                flash += 0.21 + 0.36 * backLight;
                vec3 reflected = reflect(inside,n);
                float focus = max(0.0, dot(reflected,keyDir));
                if (focusLens) {
                    // Reflected images of the two small studio lights in a
                    // trapped optical path. Match their angular miss distance.
                    float other = dot(reflected, fillDir);
                    if (max(focus,other) > 0.975) {
                        vec3 lamp = focus > other ? keyDir : fillDir;
                        // Resolve angular separation on the plane normal
                        // to the source, also for lights near the horizon.
                        vec3 L = basis * lamp;
                        vec3 dir = basis * reflected;
                        vec3 tangent = normalize(cross(L,vec3(0.0,1.0,0.0)));
                        vec2 miss = vec2(dot(dir,tangent),dot(dir,cross(L,tangent)));
                        float radius = 0.5 * float(textureSize(scene,0).y)/lens.y;
                        vec2 offset = miss * radius;
                        vec3 peak = scatterLight(offset,height*0.68,0.72,lightTint(sqrt(hue)),radius) * 0.58;
                        reflection = max(reflection,peak);
                    }
                }
                caustic += 0.17 * pow(focus, 5.0);
                if (stepIndex >= lastBounce) break;
                inside = reflect(inside, n);
                pos += 0.00002 * inside;
            }

            bool escaped = dot(outside, outside) > 0.01;
            // A secondary ray returning toward the camera has no scene behind
            // it in this pass. Use the local facet response without a mirror lookup.
            bool returnsToEye = !primary && dot(basis * outside, ray) <= 0.0;
            vec2 sampleAt = uv;
            if (escaped && !returnsToEye && refractionStrength > 0.0) {

                vec2 insideTravel = (basis*(pos-entry)).xy/max(px,0.00001);
                sampleAt = glassUV(uv,size,ray,basis*outside,insideTravel,height);
            }

            // Tint the sampled light itself. Keep its luminance detail on warm
            // surfaces. Facet-dependent fill preserves the hue in deep shadows.
            vec3 light = returnsToEye || transmissionWeight<=0.0 ? vec3(0.0) : sampleGlass(sampleAt,size,height);
            if (primary && transmissionWeight>0.0 && feature(2u) && cut.controls.x>0.0 && escaped && resolved*refractionStrength>0.0) {
                mat3 toView = transpose(viewAxes)*basis;
                vec2 red = spectralOffset(entry,incident,localN,max(1.0,IOR-0.009),amount,toView,lens);
                vec2 blue = spectralOffset(entry,incident,localN,IOR+0.013,amount,toView,lens);
                vec2 limit = vec2(0.0045*lens.y/lens.x,0.0045);
                vec2 shift = clamp(0.42*(blue-red),-limit,limit)*resolved*refractionStrength*(1.0-glassRoughness);
                light.r = backgroundTap(sampleAt-shift).r;
                light.b = backgroundTap(sampleAt+shift).b;
            }
            if (exitMix>0.0) {
                light = mix(light,exitLight,exitMix);
                path = mix(path,exitState.x,exitMix);
                flash = mix(flash,exitState.y,exitMix);
                backLight = mix(backLight,exitState.z,exitMix);
                caustic = mix(caustic,exitState.w,exitMix);
                innerPeak = mix(innerPeak,exitFocus,exitMix);
                reflection *= 1.0-exitMix;
            }
            float luma = dot(light, vec3(0.2126, 0.7152, 0.0722));
            float thickness = clamp(path / 0.09074, 0.0, 3.2);
            vec3 transmission = pow(hue, vec3(density * (0.63 + 0.70 * thickness)));
            vec3 beam = mix(light, vec3(luma), clamp(1.05 * density, 0.0, 1.0));
            // Lift dark transmitted detail before the colored fill dominates it.
            beam *= 1.0 + 3.6 * density * (1.0 - smoothstep(0.0, 0.18, luma));
            float key = max(0.0, dot(normal, normalize(vec3(-0.54, 0.78, 0.31))));
            float gain = 0.77 + 0.30 * key + 0.22 * backLight + 0.13 * min(flash, 1.6);
            float returnLight = 0.062 + 0.095 * key + 0.071 * backLight + 0.068 * min(flash, 1.6);
            float accent = min(caustic, 0.38) * (1.0 - 0.58 * glassRoughness);
            returnLight += accent * (1.65 - 0.70 * smoothstep(0.03, 0.5, luma));
            returnLight += 0.044 * min(thickness,1.8);
            vec3 transmitted = beam * transmission * mix(1.0, gain, density);
            if (!escaped) transmitted *= mix(0.42,1.0,exitMix);
            vec3 pathColor = mix(crystalBody(transmission,normal),transmitted,transmissionWeight);
            pathColor += hue * (density * returnLight);
            if (feature(4u)) pathColor *= exp2(-density*thickness*(vec3(2.6)-2.36*hue));
            if (feature(8u)) {
                float scatter = 1.0-exp2(-0.74*thickness);
                float forward = max(0.0,dot(inside,-keyDir));
                pathColor += mix(vec3(1.0),sqrt(hue),min(1.0,density*2.0))
                    * scatter * (0.12+0.23*forward*forward);
            }
            // Split the energy in path order, retaining the original glass
            // brightness at normal incidence. The three weights sum to one.
            float fc = splitAmount * core.weight;
            float fs = splitAmount * shell.weight * (1.0 - fc);
            float weight = primary ? 1.0 - fc - fs : (pathIndex == 1 ? fc : fs);
            incidentLight += weight * light * (escaped ? 1.0 : mix(0.82,1.0,exitMix));
            body += weight * pathColor;
            causticLight += weight * reflection;
            flashes += weight * min(flash, 1.6);
            accents += weight * accent;
        }
    }
    gloss += mix(vec3(1.0), hue, 0.58 * density) * (flashes * 0.047 * highlightStrength);
    float strip = pow(max(0.0, dot(reflect(ray,polish),basis*keyDir)), 8.0);
    gloss += lightTint(vec3(0.91,0.98,1.0)) * (0.52 * strip + 0.28 * accents) *
        (highlightStrength * (1.0 - 0.68 * glassRoughness));
    if (echoFinish) {
        body = echoBody(entry, incident, localN, basis, hue, amount, body, facing);
        // Colored rim with a narrow neutral sheen over the polish.
        vec3 sheen = reflect(ray,polish);
        float glint = pow(max(0.0, dot(sheen, normalize(vec3(0.68,0.32,-0.66)))),
                          mix(86.0, 19.0, glassRoughness));
        vec3 glintColor = mix(vec3(1.0), sqrt(hue), min(0.92, density * 1.29));
        gloss = gloss * 0.35 * glintColor + lightTint(vec3(0.86,0.98,1.0))
            * (0.67 * glint * highlightStrength * (1.0 - 0.7 * glassRoughness));
    }
    if (focusLens) {
        // Base the soft scatter on the surface and ray highlights alone.
        // The scene behind the glass and outer edge glow cannot trigger it.
        float high = max(gloss.r,max(gloss.g,gloss.b));
        vec3 halo = 0.158 * bloom * smoothstep(0.08,0.48,high+accents*0.28)
            * mix(vec3(1.0),lightTint(sqrt(hue)),0.46);
        gloss += causticLight * lensGain + halo * min(1.0,lensGain);
    }
    body *= fold;
    float focusLight = 0.0;
    if (innerPeak > 0.0) {
        // Conserve a softer glow as the source widens. Only the focused
        // internal contribution is compressed. Keep surface glints crisp.
        innerPeak /= 1.0 + washout*(0.78 + 2.75*innerPeak);
        vec3 pigment = pow(hue,vec3(min(1.0,1.52*density)));
        vec3 light = mix(pigment,sqrt(pigment),0.56*innerPeak);
        focusLight = 1.65*innerStrength*innerPeak;
        body += light * focusLight;
    }
    if (glow > 0.0) {
        // Evaluate once on the visible surface, independent of the ray path.
        vec2 lightAt = outerEdgeLight(entry * profileInv);
        vec3 tint = pow(hue, vec3(min(1.0, density * 1.65)));
        vec3 coreColor = mix(sqrt(tint), vec3(1.0), 0.08);
        body += glow * (0.40 * lightAt.x * coreColor + 0.31 * lightAt.y * tint);
        focusLight += glow * (0.40 * lightAt.x + 0.31 * lightAt.y);
    }
    gloss /= 1.0+2.8*stability*max(gloss.r,max(gloss.g,gloss.b));
    return finishTransmission(incidentLight, fold, focusLight + max(gloss.r,max(gloss.g,gloss.b)), body + gloss);
}


// Optical space is centered at the spinning pivot. The face plane maps the
// untransformed position onto the analytic shell, also handling uniformly
// scaled vertex positions. No projection of another silhouette is involved.
float extent(vec3 p) {
    vec3 a=abs(p);
    if (puzzle) {
        a.y=p.y;
        return max(dot(a,TOKEN_BELT.xyz)/TOKEN_BELT.w,
            max(dot(a,TOKEN_UP.xyz)/TOKEN_UP.w,dot(a,TOKEN_DOWN.xyz)/TOKEN_DOWN.w));
    }
    return max(a.z/TABLE_Z,max(dot(a,SIDE.xyz)/SIDE.w,dot(a,TIP.xyz)/TIP.w));
}
vec3 simpleGlass(vec3 n, uint kind) {
    float ior = cut.transmissionIOR.w;
    vec3 ray = refract(vec3(0,0,-1),n,1.0/ior);
    float path = 1.0 / max(-ray.z,0.2);
    vec2 size = vec2(textureSize(opaqueScene,0));
    // A flat or invalid projection must respect the same controls as the
    // traced path. Keep the unshifted scene sample for surface-only glass.
    vec2 shift = vec2(0.0);
    if (tracing && refractionStrength > 0.0)
        shift = ray.xy * vec2(1,-1) * path * cut.controls.x * refractionStrength * (size.y / 1080.0);
    vec3 through = cut.controls.z > 0.0 ? backgroundTap((gl_FragCoord.xy+shift)/size) : vec3(0);
    if (density == 0.0 && cut.controls.z == 1.0 && highlightStrength == 0.0) return through;
    // This path is also used for degenerate projections and non-finite
    // results from the full shader. Respect the same Glass color setting.
    vec3 tint = feature(4096u) ? gemstone(kind) : drawTint();
    vec3 trans = density <= 0.0 ? vec3(1.0)
        : pow(max(tint,vec3(0.012)),vec3(path * cut.controls.y * density));
    float f0 = (ior - 1.0)/(ior + 1.0);
    float fresnel = mix(f0*f0,1.0,pow(1.0-n.z,5.0));
    vec3 edge = lightTint(tint) * (0.014 + 0.035*pow(1.0-n.z,2.0));
    vec3 shine = facetShine(n,vec3(0,0,1)) + edge;
    vec3 styled = mix(crystalBody(trans,n),through*trans,(1.0-fresnel)*cut.controls.z) + shine;
    return finishTransmission(through, 1.0, max(shine.r,max(shine.g,shine.b)), styled);
}

void main() {
    // Background check must reproduce the exact attachment texel, bypassing
    // all refraction, filtering, palette reads and other lighting.
    if (cut.finish.w == 0.0 && cut.controls.x == 0.0 && cut.facets.x == 0.0
        && cut.controls.z == 1.0 && cut.controls.w == 0.0) {
        glassColor = vec4(texelFetch(opaqueScene, ivec2(gl_FragCoord.xy), 0).rgb, 1.0);
        return;
    }
    optionsRT = uint(cut.finish.w);
    puzzle = feature(16384u);
    profileInv = puzzle ? vec3(0.920025523,1.0,0.588727450) : vec3(1);
    vec3 p = localPosition.xyz;
    if (puzzle) p.y -= 0.35194;
    vec3 dx = dFdx(p), dy = -dFdy(p);
    vec3 crossXY = cross(dx,dy);
    float area2 = dot(crossXY,crossXY);
    // Reconstruct the camera ray at this pixel, including off-axis views.
    vec2 canvas = vec2(textureSize(opaqueScene,0));
    bool nativeView = cut.axisX.w > 0.0;
    vec2 lens = nativeView ? cut.camera.xy : vec2(canvas.x/canvas.y,1.0)*0.46;
    vec2 ndc = (2.0*gl_FragCoord.xy/canvas-1.0)*vec2(1,-1);
    vec3 eyePos = vec3((ndc+cut.camera.zw)*lens,-1.0)/max(gl_FragCoord.w,1e-8);
    vec3 ray = normalize(eyePos);
    vec3 eyeDx = dFdx(eyePos), eyeDy = -dFdy(eyePos);
    vec3 geometric = cross(eyeDx,eyeDy);
    float g2 = dot(geometric,geometric);
    vec3 face = g2>1e-24 && !isinf(g2) ? geometric*inversesqrt(g2) : vec3(0,0,1);
    if (dot(face,ray)>0.0) face = -face;
    density = cut.facets.x;
    glassRoughness = cut.facets.y;
    // Both switches govern the same optical insert. Zero removes it from
    // transmission, Fresnel branches, dispersion, Echo and caustics together.
    detail = feature(2048u) && feature(1u) ? cut.facets.z : 0.0;
    glow = cut.facets.w;
    cutIndex = uint(cut.focus.x);
    edgePolish = uint(cut.focus.y);
    insideGain = cut.focus.z;
    stability = cut.finish.y;
    washout = max(cut.focus.w,0.55*stability);
    bloom = cut.finish.x*(1.0-0.42*stability);
    refractionStrength = cut.finish.z;
    highlightStrength = cut.controls.w;
    deepRT = feature(32u);
    fresnelRT = feature(64u);
    shellFocus = feature(256u);
    echoFinish = feature(512u);
    tracing = feature(1024u);
    uint kind = pigment();
    float scale = extent(p);
    if (!(area2>1e-24 && scale>1e-6 && scale<1e6)) {
        glassColor = vec4(simpleGlass(face,kind),1.0);
        return;
    }
    vec3 entry = p / scale;
    vec3 facet = crossXY*inversesqrt(area2);
    if (dot(facet,p)<0.0) facet = -facet;
    mat3 basis;
    float pixel;
    if (nativeView) {
        basis = mat3(cut.axisX.xyz,cut.axisY.xyz,cut.axisZ.xyz);
        pixel = 2.0 * lens.y * (-eyePos.z) / (canvas.y * cut.axisY.w * scale);
    } else {
        // Same screen tangent in both spaces. Switching axes as the face
        // turns introduces a discontinuous rotation under perspective.
        vec3 t = normalize(dx), u = normalize(eyeDx);
        basis = mat3(u,cross(face,u),face) * transpose(mat3(t,cross(facet,t),facet));
        float trace = dot(dx,dx) + dot(dy,dy);
        float largest = 0.5 * (trace + sqrt(max(0.0,trace*trace - 4.0*area2)));
        pixel = sqrt(area2 / largest) / scale;
    }
    // The two native triangles of a broad facet differ by up to two
    // degrees. Keep one optical plane per facet without rounding its edges.
    vec3 n = abs(facet);
    vec3 plane = dot(n,TIP.xyz)>dot(n,SIDE.xyz) ? TIP.xyz : SIDE.xyz;
    if (n.z > dot(n,plane)) plane = vec3(0,0,1);
    if (!puzzle && dot(n,plane)>0.998) facet = normalize(plane*sign(facet));
    vec3 glass = shade(entry,facet,basis,ray,lens,clamp(pixel,1e-6,0.1),kind);
    if (any(isnan(glass)) || any(isinf(glass))) glass = simpleGlass(face,kind);
    glassColor = vec4(max(glass,vec3(0.0)),1.0);
}
