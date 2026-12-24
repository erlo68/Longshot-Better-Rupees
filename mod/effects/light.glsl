#version 450
#extension GL_EXT_control_flow_attributes : require
layout(set = 0, binding = 0) uniform sampler2D scene;
layout(set = 0, binding = 1) uniform sampler2D depth;
layout(location = 0) in vec2 uv;
layout(location = 0) out vec4 color;

layout(push_constant) uniform Params {
    vec4 depthModel;
    vec4 viewFrame;           // field of view, pitch/lighting, heading/roll, controls
    vec4 ax; vec4 ay; vec4 az;
    vec4 bx; vec4 by; vec4 bz;
} params;

float IOR;
const float PI = 3.14159265359;
float washout=0.0;
float refractionStrength, highlightStrength, glassRoughness, detail, density, glow;

bool echoFinish, innerLight, softLight;
uint cutIndex;
float bloom;
float stability=0.0;
vec3 lensLight = vec3(0.0);
float lensDepth = 1e8;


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

// Puzzle tokens have a wider, deeper profile for the same height.
// Transform the line without renormalizing it to keep hit distances
// in metres. Only the normals need the inverse transpose.
const vec3 TOKEN_INV = vec3(0.920025523, 1.000000000, 0.588727450);
vec3 profileInv = vec3(1.0);
Hit fitNormals(Hit h) {
    if (profileInv.x < 1.0 && h.enter < h.leave) {
        h.surface = normalize(h.surface * profileInv);
        h.exitSurface = normalize(h.exitSurface * profileInv);
    }
    return h;
}

Hit traceRupee(vec3 origin, vec3 ray) {
    origin *= profileInv;
    ray *= profileInv;
    Hit h = traceCut(origin, ray, SIDE, TIP);
    clipPair(h, origin, ray, vec4(0.0, 0.0, 1.0, TABLE_Z));
    return fitNormals(h);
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
    return fitNormals(traceInsert(origin*profileInv,ray*profileInv));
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
    float side = SIDE.w - dot(q, SIDE.xyz);
    float tip = TIP.w - dot(q, TIP.xyz);
    float table = TABLE_Z - q.z;
    float edge;
    if (abs(n.z) > 0.99) edge = min(side, tip);
    else if (abs(n.y) < 0.01) edge = min(min(tip, table), q.z);
    else edge = min(min(side, table), min(q.x, q.z));
    float width = 0.00115 + 0.62 * min(pixelWidth, 0.005);
    return 1.0 - smoothstep(0.0, width, max(0.0, edge));
}

mat3 pickupBasis(vec3 angles) {
    vec3 s = sin(angles);
    vec3 c = cos(angles);
    vec3 right = vec3(c.x, 0.0, -s.x);
    vec3 front = vec3(s.x * c.y, s.y, c.x * c.y);
    vec3 up = cross(front, right);
    return mat3(right * c.z + up * s.z, up * c.z - right * s.z, front);
}

float sceneDistance(vec2 point) {
    if (any(lessThan(point, vec2(0.0))) || any(greaterThan(point, vec2(1.0)))) return 0.0;
    float d = texture(depth, point * params.depthModel.zw).r;
    float delta = d - params.depthModel.x;
    float v = params.depthModel.y / delta;
    return abs(delta) < 1e-7 || !(v > 0.0) ? 1e8 : v;
}

// Decode four lanes at once. The shader never has to clip a ray
// against the crystal planes outside these conservative screen bounds.
uvec4 unpack4(vec4 words) {
    return (floatBitsToUint(abs(words)) - uvec4(0x30000000u)) & 0x1fffffffu;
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

// The casting model is still in the opaque scene. Reconstruct only
// the small part of the background its depth obscures. Sample just past
// its silhouette, in camera space, to avoid refracting its painted face.
vec3 casterView;
vec2 casterLens;
vec3 cameraUp;
float casterScale;
bool onCaster(vec2 st,float z) {
    if (abs(z-casterView.z)>0.21*casterScale) return false;
    vec3 q = (vec3((st-0.5)*casterLens,1.0)*z-casterView)/casterScale;
    float h = abs(dot(q,cameraUp));
    float w = min(0.114,0.216-1.04*h);
    return h < 0.201 && dot(q,q)-h*h < w*w;
}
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
// Diffuse spill around illuminated facet centers. This branch is
// reserved for Lens bloom and never generates streaks or pin lights.
void facetBloom(vec3 center, mat3 basis, float scale, uint kind, mat3 viewAxes,
               vec2 lens, vec2 screen, float z, inout vec3 light, inout float lightZ) {
    float h = 0.19128 * scale * screen.y / (z * lens.y);
    float gain = bloom * highlightStrength * (1.0 - glassRoughness) * smoothstep(13.0,58.0,h);
    if (gain < 0.001) return;
    mat3 local = transpose(basis);
    vec3 eye = normalize(local * -center);
    vec3 tint = sqrt(mix(vec3(1.0),echoFinish ? echoHue(kind) : gemstone(kind), min(1.0,1.38*density)));
    for (int i=0; i<4; i++) {
        vec3 lamp = i==0 ? vec3(-0.48,0.78,0.40) : i==1 ? vec3(0.70,0.40,-0.55) :
                    i==2 ? vec3(0.43,-0.46,-0.78) : vec3(-0.68,0.32,-0.66);
        vec3 l = local * normalize(lamp);
        vec3 bisect = eye+l;
        if (dot(bisect,bisect)<0.003) continue;
        vec3 halfN = normalize(bisect);
        vec3 signs = mix(vec3(-1.0), vec3(1.0), greaterThanEqual(halfN, vec3(0.0)));
        for (int j=0; j<2; j++) {
            vec3 n = signs * normalize(profileInv * (j==0 ? TIP.xyz : SIDE.xyz));
            float vis = smoothstep(0.04,0.46,min(dot(eye,n),dot(l,n)));
            float weight = vis * pow(max(0.0,dot(n,halfN)),32.0);
            if (weight < 0.012) continue;
            vec3 source = signs * (j==0 ? vec3(0.039837500, 0.118276703, 0.022685000)
                                         : vec3(0.079675000, 0.0, 0.022685000));
            vec3 view = transpose(viewAxes) * (center + basis*(source/profileInv)*scale);
            if (view.z <= 0.01) continue;
            vec2 at = vec2(0.5,-0.5)*view.xy/(lens*view.z)+0.5;
            vec2 delta = (uv-at)*screen;
            float reach = clamp(0.176*h,9.0,105.0);
            float q = dot(delta,delta)/(reach*reach);
            if (q>=1.0 || sceneDistance(at)<view.z-0.006) continue;
            vec3 response = gain * weight * pow(tint,vec3(1.28)) * (0.139*exp2(-4.4*q))
                            * (1.0-smoothstep(0.65,1.0,q));
            if (max(response.r,max(response.g,response.b)) < 0.0002) continue;
            light = max(light,response);
            lightZ = min(lightZ,view.z);
        }
    }
}

// Ground lighting is reconstructed from the visible scene, in metres relative
// to the camera. It shares the glass key light and never needs a second pass.
const vec3 KEY_LIGHT = vec3(-0.57, 0.76, 0.33);
float causticGain = 0.0;

bool traceGround = false;
vec3 receiver, groundN, toSun;
float receiverZ, groundWeight;
vec3 groundLight = vec3(0.0);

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
    float insert = innerLight ? detail * (1.0-smoothstep(0.0095,0.029,footprint)) : 0.0;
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
            if (softLight && footprint<0.0038) blur += 0.0105*travel;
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

// On the ground keep only the narrow, high-energy beam intersections.
// Only add light here. The actual caster stays in the game's shadow passes.
void groundFocus(vec3 delta, mat3 toLocal, float scale, uint kind, float px, float radial2) {
    float height = -delta.y / scale;
    float strength = groundWeight * smoothstep(0.02,0.15,height)
        * (1.0-smoothstep(0.78,1.36,height)) * (1.0-smoothstep(0.021,0.049,px));
    if (strength < 0.001) return;
    // Near the camera, skip the very wide outer tail of the ground
    // caustic projection. Keep the centre and the fast estimate intact.
    float limit2 = mix(0.076,0.145,smoothstep(0.00135,0.0033,px));
    if (radial2>=limit2) return;
    vec3 p = toLocal * (delta / scale);
    vec3 sun = toLocal * toSun;
    vec3 pigment = echoFinish ? echoHue(kind) : gemstone(kind);
    vec3 tint = pow(pigment,vec3(min(1.0,density*1.72)));
    float sharp = traceGround ? 1.0-smoothstep(0.008,0.018,px) : 0.0;
    float pool = 0.0;
    if (causticGain<=0.0) return;
    if (sharp < 1.0 && radial2 < 0.038) {
        // Approximate light folded by the front and back faces. Suppress
        // the edges of the aperture and all unfocused transmission.
        Hit h = traceRupee(p,sun);
        if (h.enter > 0.0 && h.leave > h.enter) {
            float chord = h.leave-h.enter;
            vec3 mid = (p+sun*(h.enter+0.5*chord))*profileInv;
            vec3 axis = normalize(sun * profileInv);
            vec3 projected = mid-axis*dot(mid,axis);
            float waist = dot(projected,projected);
            float bend = smoothstep(0.035,0.18,chord);
            float line = mid.x + 0.34*mid.y - 0.29*mid.z;
            float fold = mid.z + 0.22*mid.y - 0.24*mid.x;
            if (innerLight && detail>0.0) {
                Hit cut = traceCore(p,sun);
                if (cut.enter>0.0 && cut.enter<cut.leave) {
                    vec3 difference = cut.exitSurface-cut.surface;
                    float weight = detail*smoothstep(0.0,0.057,cut.leave-cut.enter);
                    line += weight*0.024*dot(difference,vec3(0.8,0.1,-0.4));
                    fold += weight*0.018*dot(difference,vec3(0.2,0.8,0.25));
                }
            }
            float w = (softLight ? 0.011 : 0.007) + 0.63*px + 0.015*glassRoughness;
            // The endpoints move continuously across seams, even when the
            // intersected face changes. Taper along the projected light path.
            line += 0.21*dot((p+sun*h.enter)*profileInv,vec3(0.51,0.22,0.80));
            fold -= 0.17*dot((p+sun*h.leave)*profileInv,vec3(0.71,0.35,0.53));
            float a = exp2(-1.32*line*line/(w*w));
            float b = exp2(-1.58*fold*fold/(w*w));
            float focus = exp2(-395.0*waist);
            float mask = smoothstep(0.014,0.091+px,chord);
            pool = mask * focus * (0.06 + (1.20+0.77*bend)*a + 0.98*b);
        }
    }
    if (sharp > 0.0) {
        vec3 surface = toLocal*groundN;
        float spread = (softLight && px>=0.0038) ? 1.0-smoothstep(0.006,0.012,px) : 0.0;
        float focus = 0.0;
        [[dont_unroll]] for (int tap=0;tap<3;tap++) {
            if (tap>0 && spread<=0.0) break;
            vec3 d = tap==0 ? sun : normalize(sun+(tap==1 ? -1.0 : 1.0)*(toLocal*vec3(0.027,0.0,0.034)));
            float weight = tap==0 ? 1.0-0.5*spread : 0.25*spread;
            focus += weight*refractedLight(p,d,surface,px,false);
        }
        float envelope = 1.0-smoothstep(0.56*limit2,limit2,radial2);
        pool = mix(pool,2.75*focus*envelope,sharp);
    }
    float gain = causticGain*strength*(1.0-0.60*glassRoughness);
    float bright = pool*smoothstep(0.105,0.57,pool);
    float peak = 1.0-exp2(-1.13*bright);
    vec3 beam = mix(tint,sqrt(tint),0.47*smoothstep(0.62,1.0,peak));
    peak *= 1.0 + (1.70-1.30*stability)*peak*peak;
    groundLight = max(groundLight,beam*(gain*peak));
}

void pickFour(vec4 px, vec4 py, vec4 pz, vec2 slope, vec3 ray, mat3 viewAxes, vec2 lens, vec2 screen) {
    if (pz.x == 0.0) return;
    uvec4 a = unpack4(px), b = unpack4(py), c = unpack4(pz);
    vec4 sx = (vec4(a & 65535u) - 32768.0) / 8192.0;
    vec4 sy = (vec4(b & 65535u) - 32768.0) / 8192.0;
    vec4 d = vec4(c & 8191u) / 1024.0;
    vec4 z = 0.5 * d * d;
    // Two low bits in the other signs keep animated scales accurate.
    vec4 scale = vec4((c >> 13u) & 63u) / 16.0
        + vec4(lessThan(py,vec4(0.0))) / 32.0 + vec4(lessThan(pz,vec4(0.0))) / 64.0;
    vec2 spread = sqrt(1.0 + slope * slope);
    vec4 dx = abs(sx - slope.x) * z - 0.192 * spread.x * scale;
    vec4 dy = abs(sy - slope.y) * z - 0.192 * spread.y * scale;
    vec4 gap = max(max(dx, dy), 0.001 - scale);
    bool useLens = bloom > 0.0 && highlightStrength > 0.0 && glassRoughness < 1.0;
    vec4 bounds = useLens ? max(gap - 0.068 * scale, 0.001 - scale) : gap;
    // Cull four caustic volumes at a time in the light's perpendicular
    // plane. Their silhouettes may be completely outside the gem bounds.
    vec4 r2 = vec4(1.0);
    float radius2 = causticGain>0.0 ? (traceGround ? 0.145 : 0.038) : 0.0;
    if (causticGain > 0.0 && groundWeight > 0.0) {
        vec3 axis = transpose(viewAxes)*toSun;
        vec4 dz = receiverZ-z;
        vec4 rx = slope.x*receiverZ-sx*z;
        vec4 ry = slope.y*receiverZ-sy*z;
        vec4 h = -viewAxes[0].y*rx-viewAxes[1].y*ry-viewAxes[2].y*dz;
        vec4 scale2 = max(vec4(1e-6),scale*scale);
        vec4 t = rx*axis.x+ry*axis.y+dz*axis.z;
        rx -= t*axis.x; ry -= t*axis.y; dz -= t*axis.z;
        vec4 d2 = (rx*rx+ry*ry+dz*dz)/scale2;
        r2 = mix(vec4(1.0),d2,lessThan(abs(h-0.69*scale),0.67*scale));
    }
    if (all(greaterThan(min(bounds,r2-radius2),vec4(0.0)))) return;
    [[dont_unroll]] for (int i = 0; i < 4; i++) {
        if (bounds[i] > 0.0 && r2[i] >= radius2) continue;
        if (scale[i] <= 0.0) continue;
        vec3 center = viewAxes * (vec3(sx[i], sy[i], 1.0) * z[i]);
        vec3 angles = vec3(float(a[i] >> 16u) * (2.0 * PI / 8192.0),
                (float((b[i] >> 16u) & 1023u) - 512.0) * (PI / 1022.0),
                float(c[i] >> 19u) * (PI / 1024.0));
        mat3 toLocal = transpose(pickupBasis(angles));
        profileInv = px[i] < 0.0 ? TOKEN_INV : vec3(1.0);
        casterView=vec3(sx[i],sy[i],1.0)*z[i];
        casterScale=scale[i];
        casterLens=vec2(2.0,-2.0)*lens;
        cameraUp=vec3(viewAxes[0].y,viewAxes[1].y,viewAxes[2].y);
        // Keep the effect on the casting pickup when the camera reverses.
        vec2 anchor = 0.5+vec2(sx[i],sy[i])/casterLens;
        if (!onCaster(anchor,sceneDistance(anchor))) continue;
        if (r2[i] < radius2) {
            float px = 2.0*lens.y*receiverZ/(scale[i]*screen.y);
            if (!onCaster(uv,receiverZ)) groundFocus(receiver-center,toLocal,scale[i],b[i] >> 26u,px,r2[i]);
        }
        if (bounds[i] > 0.0) continue;
        if (useLens && z[i] < lensDepth + 0.192*scale[i]) {
            vec3 localLight = vec3(0.0);
            float localDepth = 1e8;
            facetBloom(center,transpose(toLocal),scale[i],b[i] >> 26u,viewAxes,lens,screen,z[i],localLight,localDepth);
            if (localDepth < lensDepth) {
                lensLight = localLight;
                lensDepth = localDepth;

            }
        }
    }
}

void main() {
    vec3 original = texture(scene, uv).rgb;
    color = vec4(original, 1.0);
    vec2 size = vec2(textureSize(scene, 0));
    float aspect = size.x / size.y;



    uint ctrl = floatBitsToUint(abs(params.viewFrame.w)) - 0x30000000u;

    highlightStrength = float(ctrl % 41u) / 20.0; ctrl /= 41u;
    glassRoughness = float(ctrl % 21u) / 20.0; ctrl /= 21u;
    detail = float(ctrl % 21u) / 20.0; ctrl /= 21u;
    density = float(ctrl % 101u) / 100.0;
    IOR = 1.0 + float(ctrl / 101u) * 0.01;
    // See elevation() and lightOrientation(). The sign flags are
    // independent of the magnitudes, which are always normal floats.
    softLight = params.viewFrame.y < 0.0;
    innerLight = params.viewFrame.z < 0.0;
    uint pitch = floatBitsToUint(abs(params.viewFrame.y)) - 0x30000000u;
    float up = sin((float(pitch & 65535u)-32768.0)*(PI/65534.0));
    cutIndex = (pitch >> 16u) & 7u;
    echoFinish = (pitch & 0x80000u) != 0u;
    uint lighting = pitch >> 20u;
    uint ground = lighting % 34u;
    causticGain = float(ground % 17u)*0.1;
    traceGround = ground >= 17u;
    bloom = float(lighting / 34u)*0.1;
    uint angles = floatBitsToUint(abs(params.viewFrame.z)) - 0x30000000u;
    float theta = float(angles & 65535u)*(2.0*PI/65536.0);
    float roll = float(angles >> 16u)*(2.0*PI/16384.0);
    float halfY = abs(params.viewFrame.x);
    if (halfY>=32.0) {
        uint optical=floatBitsToUint(halfY)-0x42000000u;
        uint stepCode=optical >> 18u;
        washout = float(stepCode%21u)*0.05;
        if (stepCode>=21u) aspect=float(119u+stepCode/21u)/90.0;
        stability = float(optical & 7u)/7.0;
        halfY = tan(float(optical & 262136u)*(PI/518400.0));
        bloom *= 1.0-0.42*stability;
        washout = max(washout,0.55*stability);
    }
    halfY *= max(1.0,(16.0/9.0)/aspect);
    vec2 lens = vec2(halfY * aspect,halfY);
    vec2 slope = vec2(2.0,-2.0)*(uv-0.5)*lens;
    vec2 heading = vec2(cos(theta), sin(theta));
    vec3 levelRight = vec3(-heading.y, 0.0, heading.x);
    float horizontal = sqrt(max(0.0, 1.0 - up * up));
    vec3 forward = vec3(horizontal * heading.x, up, horizontal * heading.y);
    vec3 right = cos(roll)*levelRight + sin(roll)*cross(levelRight,forward);
    mat3 viewAxes = mat3(right, cross(right, forward), forward);
    vec3 ray = normalize(viewAxes * vec3(slope, 1.0));
    {
        // Only nearby upward-facing surfaces receive light. Scene depth
        // places it on steps and slopes and rejects sky and vertical walls.
        toSun = normalize(KEY_LIGHT);
        receiverZ = min(64.0,sceneDistance(uv));
        receiver = viewAxes * (vec3(slope,1.0)*receiverZ);
        vec3 n = cross(dFdy(receiver),dFdx(receiver));
        groundN = n * inversesqrt(max(1e-20,dot(n,n)));
        groundWeight = smoothstep(0.22,0.68,groundN.y)
            * smoothstep(0.03,0.6,dot(groundN,toSun))
            * (1.0-smoothstep(29.0,32.0,receiverZ));
    }
    pickFour(params.ax, params.ay, params.az, slope, ray, viewAxes, lens, size);
    pickFour(params.bx, params.by, params.bz, slope, ray, viewAxes, lens, size);
    if (causticGain > 0.0 && groundWeight > 0.0) {
        // Bound overlaps and keep detail in the ground texture. The ground
        // keeps its original shadows and receives only positive light.
        float diffuse = dot(original,vec3(0.2126,0.7152,0.0722));
        vec3 bounce = 0.31 + 0.175*smoothstep(0.0,0.075,diffuse)
            + 0.74*min(original,vec3(0.78));
        color.rgb += bounce * groundLight;
    }
    if (lensDepth < 1e7 && lensDepth <= sceneDistance(uv) + 0.006) color.rgb += lensLight;
}
