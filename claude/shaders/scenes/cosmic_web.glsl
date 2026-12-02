// =====================================================================================
//  ORIGIN — shot "web" : flight through the cosmic web              film 16.9–28.1 s
//
//  Large-scale structure = domain-warped Voronoi foam (filaments = edges where 3 cells
//  meet, clusters = vertices where 4 meet, gas sheets = cell walls), plus one planted hero
//  filament that leads to a planted hero cluster. Emission-only volumetrics, log-paced
//  march (every ray reaches the far plane: no truncation artefacts), near-field fibres
//  aligned with each filament's axis. Galaxies: world-anchored DDA populations with a
//  power-law luminosity function and real morphologies (web_lib.glsl).
// =====================================================================================
#include "web_lib.glsl"

#ifndef WEB_DEBUG
#define WEB_DEBUG 0
#endif
#ifndef WEB_PROF
#define WEB_PROF 0      // 1: gas only, 2: galaxies only (profiling)
#endif

// ---------------------------------------------------------------- per-pixel globals
mat3  gLat;            // world -> lattice rotation (hero vertex at lattice origin)
vec3  gHero;           // hero cluster node (world)
vec3  gTu, gTa, gTb;   // hero filament axis (pointing toward the hero) + perpendicular basis
vec3  gGate;           // galaxy group on the hero filament that we fly through at the impact
float gPulse;          // beat envelope
float gBreath;         // filament breathing factor
float gBeatId;         // beat counter (random twinkle subsets)

const float TUBE_LEN = 13.5;
const float LAT = 1.45;   // world size of one lattice cell (one void)

// ---------------------------------------------------------------- hero filament
vec3 tubeBend(float s) {
  float k = smoothstep(0.0, 3.0, s);
  return k * (gTa * 0.30 * sin(0.29 * s + 0.4) + gTb * 0.22 * sin(0.21 * s + 2.0));
}
vec3 tubePoint(float s) { return gHero - gTu * s + tubeBend(s); }
// unit tangent of the hero filament at s (pointing toward the hero)
vec3 tubeTangent(float s) {
  float x = clamp(s / 3.0, 0.0, 1.0);
  float k = x * x * (3.0 - 2.0 * x), kd = 2.0 * x * (1.0 - x);
  vec3 B  = gTa * 0.30 * sin(0.29 * s + 0.4) + gTb * 0.22 * sin(0.21 * s + 2.0);
  vec3 Bd = gTa * 0.087 * cos(0.29 * s + 0.4) + gTb * 0.0462 * cos(0.21 * s + 2.0);
  return normalize(gTu - (kd * B + k * Bd));
}
// galaxy groups strung along the hero filament: irregular spacing, slightly off-axis.
// xyz = centre, w = core radius; amplitude from the hash
const float BEAD_SP = 0.85;
vec4 beadAt(float c, out float amp) {
  vec3 h = hash33(vec3(c + 64.0, 17.0, 91.0));
  float s = (c + 0.15 + 0.7 * h.x) * BEAD_SP;
  amp = (0.25 + 0.75 * h.z * h.z) * smoothstep(0.5, 1.6, s);   // none inside the hero cluster
  vec3 P = tubePoint(s) + (gTa * (h.y - 0.5) + gTb * (h.z - 0.5)) * 0.03;
  return vec4(P, 0.009 + 0.012 * h.y);
}
// summed bead density at p (cuspy beta-like core, truncated wings)
float beads(vec3 p, float sT) {
  float cs = floor(sT / BEAD_SP), b = 0.0;
  for (int k = -1; k <= 1; k++) {
    float amp;
    vec4 B = beadAt(cs + float(k), amp);
    float r2 = dot(p - B.xyz, p - B.xyz) / (B.w * B.w);
    b += amp * pow(1.0 + r2, -1.5) * exp(-r2 * 0.04);
  }
  return b;
}

// ---------------------------------------------------------------- lattice / voronoi foam
vec3 latQ(vec3 p) { return gLat * (p - gHero) * (1.0 / LAT); }

vec3 seedFast(ivec3 c) {
  uint n = (uint(c.x) * 73856093u) ^ (uint(c.y) * 19349663u) ^ (uint(c.z) * 83492791u);
  n ^= n >> 16u; n *= 0x85ebca6bu;
  n ^= n >> 13u; n *= 0xc2b2ae35u;
  n ^= n >> 16u;
  vec3 f = vec3(uvec3(n, n >> 10u, n >> 20u) & 1023u) * (0.84 / 1023.0) + 0.08;
  return vec3(c) + f;
}
// the 8 seeds around the hero vertex are planted (a tetrahedral cluster node); computed once per pixel
vec3 gPlant[8];
void initPlant() {
  for (int k = 0; k < 8; k++) {
    ivec3 c = ivec3(k & 1, (k >> 1) & 1, k >> 2) - 1;
    vec3 h = hash33(vec3(c) + vec3(31.0, 77.0, 129.0));
    vec3 s = vec3(c) * 2.0 + 1.0;
    bool tetra = s.x * s.y * s.z < 0.0;
    vec3 dir = normalize(s + (h - 0.5) * 0.7);
    gPlant[k] = dir * (tetra ? 0.40 : 0.95 + 0.15 * h.x);
  }
}
bool inPlant(ivec3 c) { return all(greaterThanEqual(c, ivec3(-1))) && all(lessThanEqual(c, ivec3(0))); }
vec3 plantAt(ivec3 c) { ivec3 k = c + 1; return gPlant[k.x + k.y * 2 + k.z * 4]; }
vec3 seedPlanted(ivec3 c) { return inPlant(c) ? plantAt(c) : seedFast(c); }

// distances to the 4 nearest seeds (F1..F4) + neighbour indices (0..26) of the 3 nearest
vec4 vor4(vec3 q, out vec3 ids) {
  ivec3 ic = ivec3(floor(q));
  vec4 d = vec4(1e9);
  vec4 id = vec4(0.0);
  bool nearHero = all(lessThanEqual(abs(ic), ivec3(2)));
  for (int z = -1; z <= 1; z++)
  for (int y = -1; y <= 1; y++)
  for (int x = -1; x <= 1; x++) {
    ivec3 c = ic + ivec3(x, y, z);
    vec3 sd = seedFast(c);
    if (nearHero && inPlant(c)) sd = plantAt(c);
    vec3 r = sd - q;
    float e = dot(r, r);
    float k = float((x + 1) + (y + 1) * 3 + (z + 1) * 9);
    bvec4 lt = lessThan(vec4(e), d);
    bvec4 up = bvec4(false, lt.xyz);
    vec4 ins  = mix(vec4(e), vec4(e, d.xyz), up);
    vec4 insk = mix(vec4(k), vec4(k, id.xyz), up);
    d  = mix(d, ins, lt);
    id = mix(id, insk, lt);
  }
  ids = id.xyz;
  return sqrt(d);
}
ivec3 idCell(ivec3 ic, float k) { int i = int(k + 0.5); return ic + ivec3(i % 3, (i / 3) % 3, i / 9) - 1; }
bool cellLess(ivec3 a, ivec3 b) { return a.z != b.z ? a.z < b.z : (a.y != b.y ? a.y < b.y : a.x < b.x); }
// Axis line of the filament made by the 3 nearest seeds (the Voronoi edge is the line through the
// circumcentre of the seed triangle, normal to it). Canonical (global) seed order -> stable sign.
// Returns T; cc = point on the axis; fid = per-filament id; ok = 0 for degenerate triangles.
vec3 filAxis(vec3 qw, vec3 ids, out vec3 cc, out float fid, out float ok) {
  ivec3 ic = ivec3(floor(qw));
  ivec3 a = idCell(ic, ids.x), b = idCell(ic, ids.y), c = idCell(ic, ids.z), tmp;
  if (cellLess(b, a)) { tmp = a; a = b; b = tmp; }
  if (cellLess(c, b)) { tmp = b; b = c; c = tmp; }
  if (cellLess(b, a)) { tmp = a; a = b; b = tmp; }
  vec3 sA = seedPlanted(a);
  vec3 u = seedPlanted(b) - sA, v = seedPlanted(c) - sA;
  vec3 T = cross(u, v);
  float TT = dot(T, T);
  ok = smoothstep(0.004, 0.02, TT);
  TT = max(TT, 1e-6);
  cc = sA + (dot(u, u) * cross(v, T) + dot(v, v) * cross(T, u)) / (2.0 * TT);
  uvec3 hc = pcg3d(uvec3(a + ivec3(4096)) ^ uvec3(b.zxy + ivec3(4096)) * 3u ^ uvec3(c.yzx + ivec3(4096)) * 7u);
  fid = float(hc.x & 1023u) * 0.37;
  return T * inversesqrt(TT);
}

const mat3 WR1 = mat3(0.36, 0.48, -0.80, -0.80, 0.60, 0.00, 0.48, 0.64, 0.60);
const mat3 WR2 = mat3(0.00, 0.80, 0.60, -0.80, 0.36, -0.48, -0.60, -0.48, 0.64);
vec3 latWarp(vec3 q) {
  float wf = smoothstep(0.12, 1.3, length(q));
  vec3 a = WR1 * q * 0.83 + vec3(1.3, 2.9, 0.4);
  vec3 b = WR2 * q * 2.11 + vec3(0.7, 4.1, 2.3);
  vec3 w = 0.24 * sin(a + 0.6 * sin(a.yzx * 1.37)) + 0.07 * sin(b + sin(b.zxy * 0.71));
  return q + w * wf;
}
// smooth large-scale field in [-1,1]: which filaments are rich
float bigField(vec3 q) {
  return (sin(dot(q, vec3(0.31, 0.17, -0.22)) + 1.7) * 0.5
        + sin(dot(q, vec3(-0.13, 0.29, 0.19)) + 4.1) * 0.35
        + sin(dot(q, vec3(0.23, -0.21, 0.27)) + 2.6) * 0.35) / 1.2;
}

// filament richness: large-scale field, boosted around the hero so the cluster sits at the
// junction of several rich filaments (a node of the web, not the head of a lone streamer)
float webStrength(vec3 q) {
  float s = smoothstep(-0.25, 0.85, bigField(q));
  return max(s, 0.92 * exp(-dot(q, q) * 0.45));
}
// hero-filament density along its length: rich and poor stretches, fades out at the far end
float tubeDensity(float sT) {
  float d = smoothstep(-0.7, 0.5, snoise(vec3(sT * 0.42, 3.3, 1.1)));
  return (0.2 + 0.8 * d) * smoothstep(TUBE_LEN, TUBE_LEN - 1.5, sT) * (0.55 + 0.45 * smoothstep(4.0, 0.5, sT));
}

// ---------------------------------------------------------------- gas emission
// dq: ray direction in lattice space (for projected, alias-free fibres)
vec3 gasEmission(vec3 p, vec3 rd, vec3 dq, float tcam, out float dEst) {
  vec3 q = latQ(p);
  vec3 qw = latWarp(q);
  vec3 ids;
  vec4 F = vor4(qw, ids);
  float fil  = F.z - F.x;      // 0 on filaments
  float node = F.w - F.x;      // 0 on cluster vertices
  float wall = F.y - F.x;      // 0 on sheets
  float str = webStrength(q);
  float s2 = str * str;
  float sT = clamp(dot(gHero - p, gTu), 0.0, TUBE_LEN);
  vec3 tv = p - tubePoint(sT);
  float tube = length(tv);
  float tubeK = tubeDensity(sT);

  float lod = 1.0 - smoothstep(0.45, 2.6, tcam);     // near-field detail weight
  float wfil = 0.010 + 0.024 * str;

  // mid-scale knots along filaments
  float det = 0.0;
  if (fil < 0.45 || tube < 0.16) {
    det = snoise(qw * 7.0);
    if (lod > 0.0) det = mix(det, det * 0.75 + 0.35 * snoise(qw * 19.0 + 3.0), lod);
  }
  float knots = max(0.0, 0.7 + 0.9 * det);

  // near field: turbulent edges + fibres running along each filament's own axis.
  // Fibres are evaluated in the ray's impact parameter b about the local axis (b is constant
  // along the ray through one filament), i.e. the exact projection of axis-parallel fibres:
  // they can never alias against the march step.
  float filD = fil, fib = 1.0;
  if (lod > 0.0 && fil < 0.11) {
    vec3 cc; float fid, ok;
    vec3 T = filAxis(qw, ids, cc, fid, ok);
    vec3 dqw = latWarp(q + dq * 0.01) - qw;          // ray direction in the warped domain
    vec3 nb = cross(T, dqw / max(length(dqw), 1e-6));
    float sn = length(nb);
    nb /= max(sn, 1e-5);
    vec3 dv = qw - cc;
    float b = dot(dv, nb), ax = clamp(dot(dv, T), -60.0, 60.0);
    float fn = snoise(vec3(b * 70.0, ax * 6.5, fid));
    float fn2 = snoise(vec3(b * 165.0, ax * 15.0, fid + 5.3));
    float fr = 1.0 - abs(fn), fr2 = 1.0 - abs(fn2);
    float k = lod * ok * smoothstep(0.0, 0.07, F.w - F.z) * smoothstep(0.12, 0.35, sn);
    fib = mix(1.0, (0.22 + 1.7 * fr * fr * fr) * (0.55 + 0.75 * fr2 * fr2), k);
    filD = fil + wfil * 0.75 * lod * snoise(qw * 27.0 + 7.0);
  }
  // hero filament: width varies along its length, fibrous core (projected about the true curved
  // axis), beaded with galaxy groups
  float tubeA = 0.0, beadA = 0.0;
  if (tube < 0.3) {
    float wT = 0.022 * (0.78 + 0.32 * snoise(vec3(sT * 0.9, 1.7, 4.2)));
    float tubeD = tube, fibT = 1.0;
    if (lod > 0.0 && tube < 0.12) {
      vec3 nb = cross(tubeTangent(sT), rd);
      float sn = length(nb);
      float b = dot(tv, nb / max(sn, 1e-5));
      float fn = snoise(vec3(b * 170.0, sT * 7.0, 3.1));
      float fn2 = snoise(vec3(b * 420.0, sT * 16.0, 8.4));
      float fr = 1.0 - abs(fn), fr2 = 1.0 - abs(fn2);
      fibT = mix(1.0, (0.22 + 1.7 * fr * fr * fr) * (0.55 + 0.75 * fr2 * fr2), lod * smoothstep(0.12, 0.35, sn));
      tubeD = tube + 0.45 * wT * lod * snoise(p * 37.0 + 3.0);
    }
    float tc = exp(-sq(tubeD / wT)) * fibT;
    float th = exp(-sq(tube / (3.6 * wT)));
    tubeA = (tc * knots + th * 0.05) * tubeK;
    beadA = beads(p, sT) * tubeK;
  }

  float core = exp(-sq(filD / wfil)) * fib;
  float halo = exp(-sq(fil / (3.0 * wfil)));
  float filA = (core * knots + halo * 0.03) * (0.03 + 0.97 * s2);
  float nd = exp(-sq(node / 0.040));
  float ndh = exp(-sq(node / 0.12));
  float nodeA = (nd * (0.5 + 0.5 * knots) + ndh * 0.04) * (0.05 + 0.95 * s2);
  // gas sheets: cell walls, densest where they meet filaments, broken into wisps
  float sheet = 0.0;
  if (fil < 0.45) {
    float wp = smoothstep(-0.15, 0.75, det + 0.6 * snoise(qw * 2.3 + 17.0));
    sheet = exp(-sq(wall / 0.03)) * exp(-fil / 0.12) * wp * (0.15 + 0.85 * str);
  }

  float teal = clamp(0.15 + 0.5 * str + 0.35 * det, 0.0, 1.0);
  vec3 cFil = mix(vec3(0.24, 0.18, 1.00), vec3(0.08, 0.50, 1.00), teal);
  vec3 cSheet = vec3(0.30, 0.24, 1.00);
  vec3 cNode = vec3(1.00, 0.74, 0.46);

  vec3 cTube = mix(cFil, vec3(0.95, 0.86, 0.80), 0.22);
  vec3 e = (cFil * filA + cTube * tubeA * 1.2) * 3.0 * gBreath
         + cSheet * sheet * 0.45
         + cNode * (nodeA * 9.0 + beadA * 7.0) * gBreath;

  dEst = min(0.5 * LAT * max(fil - 0.10, 0.0), 0.8 * max(tube - 0.17, 0.0));
  return e;
}

// ---------------------------------------------------------------- galaxy placement
// (probability of a galaxy at p, environment density)
vec2 galaxyProb(vec3 p) {
  vec3 q = latQ(p);
  vec3 qw = latWarp(q);
  vec3 ids;
  vec4 F = vor4(qw, ids);
  float fil = F.z - F.x, node = F.w - F.x;
  float str = webStrength(q);
  float sT = clamp(dot(gHero - p, gTu), 0.0, TUBE_LEN);
  float tube = length(p - tubePoint(sT));
  float tubeK = tubeDensity(sT);
  float f = exp(-sq(fil / (0.02 + 0.03 * str))) * (0.03 + 0.97 * str * str);
  float n = exp(-sq(node / 0.07)) * (0.1 + 0.9 * str);
  float t = exp(-sq(tube / 0.06)) * tubeK;
  return vec2(saturate(0.002 + 0.8 * f + 1.0 * n + 0.9 * t), saturate(1.3 * n + 0.25 * f));
}

vec3 drawGalaxy(vec3 P, vec3 ro, vec3 rd, mat3 cam, float pixA, vec3 vcam, float slice,
                uint sd, float lum, float R, float env, float faint, int ftype) {
  vec3 rel = P - ro;
  float d = length(rel);
  vec3 dir = rel / d;
  float cd = dot(rd, dir);
  if (cd < 0.2) return vec3(0.0);
  vec3 dl = rd / cd - dir;
  vec2 o = vec2(dot(dl, cam[0]), dot(dl, cam[1]));
  float Ra = R / d;
  float sp = 0.62 * pixA;
  vec3 mw = -(vcam - dir * dot(dir, vcam)) * (slice / d);
  vec2 m = vec2(dot(mw, cam[0]), dot(mw, cam[1]));
  float ext = 4.0 * Ra + 5.0 * sp + 0.6 * length(m);
  if (dot(o, o) > ext * ext) return vec3(0.0);
  Gal g = makeGal(sd, dir, cam, env, faint);
  if (ftype == 0) { g.type = 0; g.fb = 1.0; g.rb = 0.15; g.qb = 0.82; g.cB = mix(vec3(1.0), blackbody(4300.0), 0.9); }
  float flux = lum * 5.0e-6 / (d * d);
  float mt = length(m) * float(max(iSamples, 1));
  float res = smoothstep(2.0, 5.0, Ra / sp) * (1.0 - smoothstep(0.3, 1.0, mt / Ra));
  vec3 c = vec3(0.0);
  if (res < 0.999) c += (1.0 - res) * galGauss(g, o, Ra, sp, m);
  if (res > 0.001) {
    vec2 os = o - m * (rand() - 0.5);
    vec2 xy = vec2(dot(os, g.e1), dot(os, g.e2)) / Ra;
    c += res * galSB(g, xy, sp / Ra) / (Ra * Ra);
  }
  return c * flux;
}

// DDA through a world-anchored grid of cell size g (rotated by Rm), at most one galaxy per cell.
// mode 0: web galaxies (probability from the structure); 1: cluster members around ctr (beta model)
vec3 galaxyPop(vec3 ro, vec3 rd, mat3 cam, mat3 Rm, float g, float t0, float t1, float prior,
               float lumScale, float Rbase, uint seed, float pixA, vec3 vcam, float slice,
               int mode, vec3 ctr, float rc) {
  vec3 col = vec3(0.0);
  vec3 o = Rm * ro / g, dr = Rm * rd;
  vec3 p = o + dr * (t0 / g);
  ivec3 cell = ivec3(floor(p));
  vec3 sgn = sign(dr);
  ivec3 st = ivec3(sgn);
  vec3 tDel = abs(1.0 / max(abs(dr), 1e-6));
  vec3 tNext = (sgn * (vec3(cell) - p) + sgn * 0.5 + 0.5) * tDel + t0 / g;
  float tEnd = t1 / g;
  float sp = 0.62 * pixA;
  float vs = length(vcam) * slice * 0.55;
  float Rcap = 0.055 * g;
  for (int i = 0; i < 220; i++) {
    uvec3 h = pcg3d(uvec3(cell) + uvec3(seed * 7919u, seed * 104729u, seed * 1299709u));
    if (u2f(h.x) < prior) {
      vec3 Pg = vec3(cell) + 0.25 + 0.5 * vec3(u2f(h.y), u2f(h.z), u2f(pcg(h.x)));
      vec3 rel = Pg - o;
      float tc = dot(rel, dr);
      float dW = tc * g;
      if (dW > 0.002) {
        float dist = length(rel - dr * tc);
        float u1 = u2f(pcg(h.x ^ 0x9E3779B9u));
        float lr = min(pow(max(u1, 1e-3), -1.15), 120.0);           // power-law luminosity function
        float Rg = min(Rbase * pow(lr, 0.3) * (0.6 + 0.7 * u2f(pcg(h.z ^ 0xC2B2AE35u))), Rcap);
        float rad = (4.0 * sp * dW + 4.0 * Rg + vs) / g;
        if (dist < rad) {
          vec3 Pw = transpose(Rm) * (Pg * g);
          vec2 pr;
          if (mode == 0) pr = galaxyProb(Pw);
          else {
            float r = length(Pw - ctr);
            float b = pow(1.0 + sq(r / rc), -1.5);
            pr = vec2(b * smoothstep(rc * 5.8, rc * 3.0, r), saturate(0.62 + 0.8 * b) * (1.0 - 0.3 * smoothstep(1.5, 4.0, r / rc)));
          }
          if (u2f(pcg(h.y ^ h.z)) < pr.x) {
            float fade = smoothstep(0.002, 0.012, dW);
            if (mode == 0) fade *= smoothstep(t1, t1 * 0.6, dW);
            uint gs = h.x ^ (h.y * 0x27d4eb2du) ^ (h.z * 0x165667b1u);
            float tw = 1.0;
            if (mode == 0) tw += 2.0 * gPulse * step(0.8, hrnd(gs, uint(gBeatId) + 101u));
            col += fade * tw * drawGalaxy(Pw, ro, rd, cam, pixA, vcam, slice, gs, lumScale * lr, Rg,
                                          pr.y, 1.0 - saturate(lr / 6.0), -1);
          }
        }
      }
    }
    if (tNext.x < tNext.y) {
      if (tNext.x < tNext.z) { if (tNext.x > tEnd) break; cell.x += st.x; tNext.x += tDel.x; }
      else                   { if (tNext.z > tEnd) break; cell.z += st.z; tNext.z += tDel.z; }
    } else {
      if (tNext.y < tNext.z) { if (tNext.y > tEnd) break; cell.y += st.y; tNext.y += tDel.y; }
      else                   { if (tNext.z > tEnd) break; cell.z += st.z; tNext.z += tDel.z; }
    }
  }
  return col;
}

// line-of-sight integral of a beta model (1 + r^2/rc^2)^-1.5 from the camera to infinity
float betaLOS(vec3 ro, vec3 rd, vec3 c, float rc, out float s0) {
  vec3 oc = c - ro;
  s0 = dot(oc, rd);
  float b2 = max(dot(oc, oc) - s0 * s0, 0.0);
  float A2 = rc * rc + b2;
  return rc * rc * rc / A2 * (1.0 + s0 / sqrt(A2 + s0 * s0));
}

// ---------------------------------------------------------------- camera path
// distance to the hero along the hero filament: fast exit from the zoom-through decelerating to a
// cruise, then an exponential approach whose rate ramps up with the riser
float camS(float t) {
  const float v0 = 0.85, dv = 1.9, tau = 0.9, tB = 8.0, T = 2.6;
  if (t <= tB) return 12.9 - (v0 * t + dv * tau * (1.0 - exp(-t / tau)));
  float sB = 12.9 - (v0 * tB + dv * tau * (1.0 - exp(-tB / tau)));
  float k0 = (v0 + dv * exp(-tB / tau)) / sB;
  float dk = (log(sB / 0.6) - k0 * T) / (0.5 * T);
  float u = clamp((t - tB) / T, 0.0, 1.0);
  float I = t > tB + T ? (0.5 * T + (t - tB - T)) : T * (u * u * u - 0.5 * u * u * u * u);
  return sB * exp(-(k0 * (t - tB) + dk * I));
}
const int NK = 11;
const float KT[NK] = float[NK](0.0, 0.7, 2.0, 3.5, 5.0, 6.5, 8.0, 9.0, 10.0, 10.6, 11.2);
// lateral offset from the hero filament (right, up)
const vec2 KO[NK] = vec2[NK](
  vec2(0.05, -0.030), vec2(0.075, -0.050), vec2(0.24, -0.18), vec2(0.42, -0.33), vec2(0.50, -0.40),
  vec2(0.46, -0.38),  vec2(0.34, -0.28),   vec2(0.22, -0.18), vec2(0.09, -0.07), vec2(0.045, -0.03),
  vec2(0.02, -0.012));
vec2 camOff(float t) {
  int i = 0;
  for (int k = 1; k < NK - 1; k++) if (t >= KT[k]) i = k;
  float t0 = KT[i], t1 = KT[i + 1];
  vec2 p0 = KO[i], p1 = KO[i + 1];
  vec2 m0 = (i > 0) ? (KO[i + 1] - KO[i - 1]) / (KT[i + 1] - KT[i - 1]) : (p1 - p0) / (t1 - t0);
  vec2 m1 = (i < NK - 2) ? (KO[i + 2] - KO[i]) / (KT[i + 2] - KT[i]) : (p1 - p0) / (t1 - t0);
  float hh = t1 - t0, u = (t - t0) / hh;
  float u2 = u * u, u3 = u2 * u;
  return (2.0 * u3 - 3.0 * u2 + 1.0) * p0 + (u3 - 2.0 * u2 + u) * hh * m0
       + (-2.0 * u3 + 3.0 * u2) * p1 + (u3 - u2) * hh * m1;
}
vec3 camPos(float t) {
  vec2 k = camOff(t);
  return tubePoint(camS(t)) + gTa * k.x + gTb * k.y;
}
vec3 lookDir(float t) {
  vec3 p = camPos(t);
  vec3 tang = normalize(camPos(t + 0.3) - p);
  vec3 toH = normalize(gHero - p);
  return normalize(mix(tang, toH, 0.62 + 0.38 * smoothstep(7.0, 10.2, t)));
}

void setupWorld() {
  initPlant();
  gHero = vec3(0.0);
  gTu = normalize(vec3(0.45, 0.30, 0.84));
  gTa = normalize(cross(gTu, vec3(0.0, 1.0, 0.0)));
  gTb = cross(gTa, gTu);
  gLat = rotAxis(vec3(0.3, 0.8, 0.5), 0.9) * rotZ(0.35);
  gGate = tubePoint(camS(0.72));
}

// ---------------------------------------------------------------- render
vec4 renderScene(vec2 fragCoord) {
  setupWorld();
  float t = iTime;
  gPulse = iBeat;
  gBeatId = floor(iFilmTime / 0.625);
  gBreath = 1.0 + 0.32 * gPulse + 0.10 * iRiser;
#if WEB_DEBUG == 1
  {
    vec2 uv = (fragCoord - 0.5 * iResolution) / iResolution.y * 6.0;
    vec3 p = gHero + gTa * uv.x - gTu * (uv.y + 3.0);
    vec3 q = latWarp(latQ(p)); vec3 ids; vec4 F = vor4(q, ids);
    return vec4(smoothstep(0.06, 0.0, F.z - F.x), smoothstep(0.1, 0.0, F.w - F.x), smoothstep(0.05, 0.0, F.y - F.x), 1.0);
  }
#endif

  // ---- camera: eased path, look-ahead with inertia, drift, bank, impact shake, FOV punch
  vec3 ro = camPos(t);
  vec3 vcam = (camPos(t + 0.004) - camPos(t - 0.004)) / 0.008;
  vec3 fwd = normalize(0.5 * lookDir(t) + 0.3 * lookDir(t - 0.15) + 0.2 * lookDir(t - 0.3));
  vec3 rg = normalize(cross(fwd, vec3(0.0, 1.0, 0.0)));
  vec3 upv = cross(rg, fwd);
  vec3 acc = (camPos(t + 0.35) - 2.0 * ro + camPos(t - 0.35)) / (0.35 * 0.35);
  vec2 drift = vec2(0.006 * sin(0.43 * t + 0.7) + 0.003 * sin(1.13 * t + 2.0),
                    0.005 * sin(0.37 * t + 1.9) + 0.0025 * sin(0.97 * t + 0.3))
             + iImpact * 0.004 * vec2(sin(t * 63.0), sin(t * 49.0 + 1.3));
  fwd = normalize(fwd + rg * drift.x + upv * drift.y);
  float roll = -0.05 * dot(acc, rg) + 0.045 * sin(0.29 * t + 0.6) + 0.015 * sin(0.83 * t + 2.1)
             + iImpact * 0.005 * sin(t * 57.0);
  mat3 cam = cameraBasis(ro, ro + fwd, roll);
  float fov = 54.0 - 7.0 * smoothstep(0.0, 2.8, t) + 9.0 * smoothstep(8.3, 10.9, t) + 2.5 * iImpact;
  vec3 rd = cameraRay(fragCoord, cam, fov);
  float pixA = pixelAngle(fov);
  float slice = (0.5 / 60.0) / float(max(iSamples, 1));

  // ---- volumetric emission, log-paced (never runs out of steps before the far plane)
  vec3 col = vec3(0.0);
  const int NSTEP = 96;
  const float tMax = 13.0, a0 = 0.06;
  // Each interval [tm, tm+dt] is sampled at a jittered point whose phase changes every step
  // (golden-ratio sequence on top of the per-pixel/sub-sample IGN offset): stratified over the
  // engine's sub-samples, but never anchored to the distance-estimate isosurfaces (that anchoring
  // produced wood-grain moire on thin sheets and fibres).
  float jit = ignoise(fragCoord);
  vec3 dq = gLat * rd;
  float tm = 0.004, safe = 0.0;
  int used = 0;
  for (int i = 0; i < NSTEP * int(WEB_PROF != 2); i++) {
    float rem = log((tMax + a0) / (tm + a0)) / float(NSTEP - i);
    float pace = (tm + a0) * (exp(rem) - 1.0);
    float dt = max(max(min(safe, 0.10 + 0.12 * tm), 0.004 + 0.008 * tm), pace);
    float u = fract(jit + float(i) * 0.61803399);
    float s = tm + u * dt;
    float dEst;
    vec3 e = gasEmission(ro + rd * s, rd, dq, s, dEst);
    float fog = exp(-s * 0.20) * smoothstep(tMax, tMax - 2.5, s);
    vec3 tint = mix(vec3(1.0), vec3(0.50, 0.70, 1.30), 1.0 - exp(-s * 0.15));
    col += e * tint * (fog * dt);
    safe = dEst - (1.0 - u) * dt;
    tm += dt;
    used = i;
    if (tm > tMax) break;
  }
#if WEB_DEBUG == 2
  return vec4(float(used) / float(NSTEP) * 2.0, tm / tMax * 2.0, 0.0, 1.0);
#endif

  // ---- hero cluster: intracluster light + hot halo (analytic line-of-sight integrals)
  vec3 cWarm = vec3(1.00, 0.74, 0.46), cICL = vec3(1.0, 0.86, 0.66);
  {
    float s0;
    float halo = betaLOS(ro, rd, gHero, 0.05, s0);
    float icl = betaLOS(ro, rd, gHero, 0.014, s0);
    float sc = max(s0, 0.0);
    float fog = exp(-sc * 0.20);
    vec3 tint = mix(vec3(1.0), vec3(0.50, 0.70, 1.30), 1.0 - exp(-sc * 0.15));
    col += (cWarm * halo * 9.0 * gBreath + cICL * icl * 26.0 * (1.0 + 0.5 * iRiser)) * tint * fog;
  }
  // gateway group glow
  {
    float s0;
    float gg = betaLOS(ro, rd, gGate, 0.022, s0);
    col += cICL * gg * 22.0 * exp(-max(s0, 0.0) * 0.2);
  }

  // ---- galaxies
  vec3 gal = vec3(0.0);
#if WEB_PROF == 1
  return vec4(col, 1.0);
#endif
  gal += galaxyPop(ro, rd, cam, rotY(0.7) * rotX(0.4), 0.035, 0.0, 1.6, 0.30, 1.0, 0.0009, 1u, pixA, vcam, slice, 0, gHero, 1.0);
  gal += galaxyPop(ro, rd, cam, rotZ(1.1) * rotY(2.1), 0.09, 0.0, 4.5, 0.40, 5.0, 0.0022, 2u, pixA, vcam, slice, 0, gHero, 1.0);
  gal += galaxyPop(ro, rd, cam, rotX(2.3) * rotZ(0.6), 0.22, 0.0, 12.0, 0.50, 25.0, 0.0050, 3u, pixA, vcam, slice, 0, gHero, 1.0);
  // hero cluster members (beta-model number density): faint dwarf dust, two interleaved grids of
  // resolved E/S0-dominated members, a handful of giant ellipticals around the cD
  vec2 hs = raySphere(ro, rd, gHero, 0.27);
  if (hs.y > 0.0) {
    float a = max(hs.x, 0.0);
    gal += galaxyPop(ro, rd, cam, rotY(0.3), 0.012, a, hs.y, 0.35, 0.10, 0.00028, 4u, pixA, vcam, slice, 1, gHero, 0.05);
    gal += galaxyPop(ro, rd, cam, rotX(0.9) * rotZ(0.4), 0.045, a, hs.y, 0.95, 2.0, 0.0011, 5u, pixA, vcam, slice, 1, gHero, 0.05);
    gal += galaxyPop(ro, rd, cam, rotY(2.6) * rotX(1.7), 0.045, a, hs.y, 0.95, 2.0, 0.0011, 8u, pixA, vcam, slice, 1, gHero, 0.05);
    gal += galaxyPop(ro, rd, cam, rotX(2.9) * rotY(0.8), 0.045, a, hs.y, 0.95, 2.0, 0.0011, 9u, pixA, vcam, slice, 1, gHero, 0.04);
    gal += galaxyPop(ro, rd, cam, rotZ(2.2) * rotY(1.2), 0.09, a, hs.y, 0.7, 10.0, 0.0026, 6u, pixA, vcam, slice, 1, gHero, 0.04);
  }
  // brightest cluster galaxy (cD) at the hero node
  gal += drawGalaxy(gHero, ro, rd, cam, pixA, vcam, slice, 77u, 1800.0, 0.017, 1.0, 0.0, 0);
  vec2 gs = raySphere(ro, rd, gGate, 0.17);
  if (gs.y > 0.0) {
    float a = max(gs.x, 0.0);
    gal += galaxyPop(ro, rd, cam, rotY(1.9), 0.012, a, gs.y, 0.9, 0.6, 0.0003, 7u, pixA, vcam, slice, 1, gGate, 0.028);
    gal += drawGalaxy(gGate + gTa * 0.004, ro, rd, cam, pixA, vcam, slice, 91u, 300.0, 0.0035, 1.0, 0.0, 0);
  }
  col += gal;

  col *= 1.0 + 0.5 * iImpact;
  return vec4(col, 1.0);
}
