// =====================================================================================
//  ORIGIN - shot 5 "EMERGENCE"   (life becomes mind)                      wave 3
//
//  A forward flight through a dense 3D forest of bioluminescent neurons toward a great hub
//  neuron at the vanishing point. The network fires on the 8th-note grid (synaptic sparks at
//  the dendrite tips ON the beat, inward pulses, soma flash one 8th later, action potentials
//  racing out); nerve-fibre bundles stream pulses toward the hub; the riser implodes rings of
//  firing onto the hub and the whole forest lights up into a white flash (cut to the galaxy).
//
//  Rendering: emission-only participating medium, no ray marching. Every element is an
//  analytic primitive (tapered gaussian tube segment, ellipsoidal soma with membrane /
//  cytoplasm / nucleus / nucleolus shells, gaussian point emitter) integrated in closed form
//  along the whole camera ray (erf), attenuated by homogeneous extinction.
//  Primitives are enumerated by a dilated slab traversal of a 3D cell grid (each cell holds at
//  most one procedural neuron; every cell whose dilated box meets the ray is visited exactly
//  once) and each neuron's dendritic tree is walked explicitly with hierarchical bounding-
//  sphere culling. Kernel width of every primitive = quadrature sum of its physical radius,
//  the pixel footprint and the thin-lens circle of confusion at its depth -> analytic AA and
//  depth of field, energy conserving, no Monte-Carlo noise, world-anchored (stable).
// =====================================================================================

#define DBG 0

const float B8    = 0.3125;       // 8th note at 96 BPM
const float TB0   = 0.6;          // first 8th (cut / impact), local
const float THIT  = 8.1;          // white flash into the finale
const float SQPI  = 1.7724539;
const float ISQPI = 0.5641896;
const int   NB    = 4;            // remembered 8th-note events per neuron
const float TMAX  = 38.0;         // forest traversal range (world units)
const vec3  GC    = vec3(3.4, 4.8, 3.4);   // forest cell size
const vec3  GM    = vec3(1.4, 2.2, 1.4);   // allowed neuron overhang beyond its own cell

// palette (linear Rec.709)
const vec3 C_TEAL  = vec3(0.020, 0.330, 0.380);
const vec3 C_DEEP  = vec3(0.008, 0.110, 0.200);
const vec3 C_CYAN  = vec3(0.070, 0.600, 1.000);
const vec3 C_WHITE = vec3(0.780, 0.950, 1.000);
const vec3 C_SOMA  = vec3(0.230, 0.780, 0.960);
const vec3 C_NUC   = vec3(0.600, 0.920, 1.000);
const vec3 C_MAG   = vec3(1.000, 0.080, 0.450);
const vec3 C_GOLD  = vec3(1.000, 0.550, 0.120);
const vec3 C_HAZE  = vec3(0.004, 0.085, 0.105);

const uint ID_H0  = 0xA1B2C3D4u;   // first neuron (cut-in, warm)
const uint ID_H1  = 0x51E2F3A4u;   // right hero
const uint ID_H2  = 0x7C8D9EAFu;   // left hero
const uint ID_HUB = 0x0B0E1F2Du;   // the great hub

// ---------------------------------------------------------------- per-sample globals
float gT, gFin, gHit, gPost, gBuild, gCalm, gBaseL, gSig;
float gPixK, gAper, gFocus;
vec3  gRo, gRd;
vec3  gH0, gH1, gH2, gHub;
float gZHub;
float gKb, gWE0;
vec3  gWO[3];
vec3  gEm;
int   gCnt;
// current neuron (local frame; local length = world length / gSc)
vec3  gO, gD;
float gSc, gNb, gSTip, gKind;
vec3  gTint;
float gAI[NB];
float gFl;

// ---------------------------------------------------------------- small helpers
float erfA(float x) {   // Abramowitz-Stegun 7.1.26, |err| < 1.5e-7
  float ax = abs(x);
  float t = 1.0 / (1.0 + 0.3275911 * ax);
  float y = 1.0 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * exp(-ax * ax);
  return x < 0.0 ? -y : y;
}
// gaussian kernel width (world) at world distance t: pixel footprint (+) thin-lens CoC
float kernW(float t) {
  float px = gPixK * t;
  float c = 0.71 * gAper * (1.0 - t / gFocus);
  return sqrt(px * px + c * c);
}
float att(float t)   { return exp(-gSig * t) * smoothstep(TMAX, TMAX - 10.0, t); }
float nearF(float t) { return smoothstep(0.10, 0.50, t); }

// ---------------------------------------------------------------- camera path
float camZ(float t) {
  float u = max(t - 5.6, 0.0);
  return 2.5 * t + 2.8 * (1.0 - exp(-t / 0.45)) + 0.62 * u * u * u;
}
vec2 camXY(float t) {
  return vec2(0.26 * sin(0.55 * t + 0.4) + 0.08 * sin(1.30 * t + 2.0),
              0.14 * sin(0.70 * t + 1.1) + 0.05 * sin(1.70 * t));
}

// ---------------------------------------------------------------- firing (8th-note grid)
float beatT(float k) { return TB0 + k * B8; }
float pBase(float k) {
  if (k < -0.5) return 0.04;
  if (k > 23.5) return 1.0;
  float tb = beatT(k);
  float p = 0.10 + 0.08 * smoothstep(0.6, 5.6, tb) + 0.80 * sq(smoothstep(5.4, 8.05, tb));
  float km = mod(k, 8.0);
  if (km < 0.5) p += 0.16;                    // downbeat
  else if (mod(k, 2.0) < 0.5) p += 0.06;      // beats
  return p;
}
vec3 waveOrigin(float e) {
  if (e < 0.5) return gH0;                     // the impact cascade starts at the first neuron
  vec3 h = hash33(vec3(e + 50.0, 7.0, 3.0));
  return vec3((h.x - 0.5) * 9.0, (h.y - 0.5) * 5.0, camZ(beatT(e * 4.0)) + 6.0 + 9.0 * h.z);
}
float waveP(float k, vec3 P) {
  float p = 0.0;
  for (int c = 0; c < 2; c++) {
    float e = floor(k / 4.0) - float(c);
    int ci = int(gWE0 - e);
    if (e < 0.0 || ci < 0 || ci > 2) continue;
    float age = k - e * 4.0;
    float vw = 2.4 + 3.0 * smoothstep(4.5, 8.0, beatT(k));
    float dd = length(P - gWO[ci]) - (age + 0.4) * vw;
    p += 0.9 * exp(-dd * dd * 0.30) * exp(-age * 0.12);
  }
  // riser: shells of firing imploding onto the hub, one per 8th, arriving at the hit
  float bi = smoothstep(5.3, 6.0, beatT(k)) * step(k, 23.5);
  if (bi > 0.0) {
    float dh = length(P - gHub) - 3.1 * (24.0 - k);
    p += bi * 0.9 * exp(-dh * dh * 0.25);
  }
  return p;
}
// input events (synaptic, ON the beat) of the last NB 8ths; the soma fires one 8th later
void fireSetup(uint id, vec3 P, float exc) {
  gFl = 0.0;
  for (int j = 0; j < NB; j++) {
    float k = gKb - float(j);
    float aI = gT - beatT(k);
    gAI[j] = -1.0;
    if (aI < 0.0) continue;
    bool f;
    if (id == ID_H0) f = (k > -1.5 && k < -0.5) || (k > 0.0 && k < 12.0 && mod(k, 4.0) > 2.5) || k > 22.5;
    else if (id == ID_HUB) f = (k > -0.5 && mod(k, 8.0) > 6.5) || (k > 13.5 && mod(k, 2.0) > 0.5) || k > 18.5;
    else f = u2f(pcg(id ^ (uint(int(k) + 977) * 0x2C1B3C6Du))) < (pBase(k) + waveP(k, P)) * exc;
    if (!f) continue;
    gAI[j] = aI;
    float aF = aI - B8;
    if (aF >= 0.0) gFl += exp(-aF * 13.0) + 0.2 * exp(-aF * 2.8);
  }
}

// membrane radiance at path distance s (local units) from the soma
vec3 memb(float s) {
  vec3 L = C_TEAL * (gBaseL * gNb);
  vec3 P = vec3(0.0);
  for (int j = 0; j < NB; j++) {
    float aI = gAI[j];
    if (aI < 0.0) continue;
    if (gKind < 0.5 && aI < B8) {                       // synaptic input converging on the soma
      float sh = gSTip * (1.0 - aI / B8);
      float f = s - sh;
      float amp = smoothstep(0.0, 0.04, aI) * (0.5 + 0.5 * aI / B8);
      P += C_CYAN * ((1.8 * exp(-f * f * 60.0) + (f > 0.0 ? 0.35 * exp(-f * 2.5) : 0.0)) * amp);
    }
    float aF = aI - B8;
    if (aF >= 0.0) {                                    // action potential / back-propagation
      float v = gKind > 0.5 ? 9.0 : 26.0;
      float f = v * aF - s;
      float amp = exp(-aF * (gKind > 0.5 ? 1.2 : 3.0));
      P += (C_WHITE * (7.0 * exp(-f * f * 25.0)) + C_CYAN * (f > 0.0 ? 1.4 * exp(-f * 1.2) : 0.0)) * amp;
    }
  }
  return (L + P * gCalm) * gTint;
}

// ---------------------------------------------------------------- analytic primitives
// Integrated emission weight of a tapered gaussian tube A->B (radii r0->r1, frame units) along
// the ray o + d*t (|d| = 1, world = frame * scl). Exact closed form (erf) over the ray interval
// whose foot lies on the segment. hE: along-segment fraction at the closest approach, tE: its
// ray distance (frame units). Viewed side-on and resolved, the result ~ 1 per unit radiance.
float tubeI(vec3 o, vec3 d, float scl, vec3 A, vec3 B, float r0, float r1, out float hE, out float tE) {
  hE = 0.0; tE = 0.0;
  vec3 ab = B - A;
  float L = length(ab);
  vec3 u = ab / L;
  vec3 w0 = o - A;
  float b = dot(d, u), dd = dot(d, w0), ee = dot(u, w0);
  float den = max(1.0 - b * b, 1e-6);
  float tc = (b * ee - dd) / den;
  float sc = ee + tc * b;
  vec3 dv = w0 + d * tc - u * sc;
  float dm2 = dot(dv, dv);
  float rmax = max(r0, r1);
  float wq = kernW(max(tc, 0.0) * scl) / scl;
  if (dm2 > 9.0 * (rmax * rmax + wq * wq)) return 0.0;
  float t1, t2;
  if (abs(b) > 1e-5) { t1 = -ee / b; t2 = (L - ee) / b; if (t1 > t2) { float x = t1; t1 = t2; t2 = x; } }
  else { if (sc < 0.0 || sc > L) return 0.0; t1 = -1e5; t2 = 1e5; }
  t1 = max(t1, 0.06 / scl);
  if (t2 <= t1) return 0.0;
  float te = clamp(tc, t1, t2);
  float h = clamp((ee + te * b) / L, 0.0, 1.0);
  float r = mix(r0, r1, h);
  float wk = kernW(te * scl) / scl;
  float w2 = r * r + wk * wk;
  if (dm2 > 9.0 * w2) return 0.0;
  float w = sqrt(w2);
  float st = sqrt(den);
  float share = (st * (t2 - t1) > 1e-3 * w) ? (erfA(st * (t2 - tc) / w) - erfA(st * (t1 - tc) / w)) / (2.0 * st)
                                            : (t2 - t1) * exp(-sq(st * (te - tc) / w)) / (SQPI * w);
  hE = h; tE = te;
  return 2.0 * r * exp(-dm2 / w2) * ISQPI / w * share;
}
// dendrite / axon segment of the current neuron (local frame)
void segE(vec3 A, vec3 B, float r0, float r1, float s0) {
  float h, te;
  float wgt = tubeI(gO, gD, gSc, A, B, r0, r1, h, te);
  if (wgt <= 0.0) return;
  float tw = te * gSc;
  gEm += memb(s0 + h * length(B - A)) * (wgt * att(tw) * nearF(tw));
}
// gaussian point emitter (local frame), radius R, resolved peak radiance Lc (flux conserved)
void pointE(vec3 P, float R, vec3 Lc) {
  vec3 op = P - gO;
  float tc = dot(op, gD);
  float tw = tc * gSc;
  if (tw < 0.06) return;
  float d2 = max(dot(op, op) - tc * tc, 0.0);
  float wk = kernW(tw) / gSc;
  float w2 = R * R + wk * wk;
  if (d2 > 9.0 * w2) return;
  gEm += Lc * (R * R / w2 * exp(-d2 / w2) * att(tw) * nearF(tw));
}
// synaptic bouton at a dendrite tip: sparks ON the 8th when this neuron receives input
void tipSpark(vec3 P, uint h) {
  float e = 0.0;
  for (int j = 0; j < NB; j++) {
    float aI = gAI[j];
    if (aI < 0.0 || aI > 0.6) continue;
    if (u2f(pcg(h ^ (uint(int(gKb) - j + 333) * 0x9E3779B9u))) > 0.42) continue;
    e += exp(-aI * 9.0) * smoothstep(0.0, 0.012, aI);
  }
  if (e < 0.002) return;
  vec3 c = u2f(pcg(h ^ 0xF00Du)) < 0.55 ? C_MAG : C_GOLD;
  pointE(P, 0.016, c * (110.0 * e * gCalm));
}
// does the (local) ray pass within R (+ blur) of C ?
bool hitB(vec3 C, float R) {
  vec3 oc = C - gO;
  float tc = dot(oc, gD);
  float d2 = dot(oc, oc) - (tc > 0.0 ? tc * tc : 0.0);
  float tw = max(tc, 0.0) * gSc;
  float wk = max(kernW(max(tw - R * gSc, 0.0)), kernW(tw + R * gSc)) / gSc;
  float rr = R + 3.0 * wk;
  return d2 < rr * rr;
}

// ---------------------------------------------------------------- dendritic trees (explicit, culled)
void forkChild(vec3 dir, vec3 side, uint h, int c, float spread, vec3 trop, out vec3 nd, out vec3 ns) {
  float tw = (u2f(h) - 0.5) * 2.6;
  vec3 bin = cross(dir, side);
  vec3 sp = side * cos(tw) + bin * sin(tw);
  float a = spread * (0.55 + 0.6 * u2f(pcg(h ^ 0x51u)));
  if (c == 1) a = -a * (0.7 + 0.3 * u2f(pcg(h ^ 0x52u)));
  nd = normalize(dir * cos(a) + sp * sin(a) + trop);
  ns = normalize(sp - nd * dot(sp, nd));
}
// one gently bent branch (two tapered sub-segments). Returns end point and end tangent.
void limb(vec3 A, vec3 dir, vec3 side, float L, float r0, float r1, float s0, uint h, out vec3 B, out vec3 ed) {
  vec3 bin = cross(dir, side);
  float b1 = u2f(pcg(h ^ 0x71u)) - 0.5, b2 = u2f(pcg(h ^ 0x72u)) - 0.5;
  vec3 M = A + dir * (0.5 * L) + (side * b1 + bin * b2) * (0.30 * L);
  B = A + dir * L + (side * b2 - bin * b1) * (0.12 * L);
  float rm = 0.5 * (r0 + r1);
  segE(A, M, r0, rm, s0);
  segE(M, B, rm, r1, s0 + 0.5 * L);
  ed = normalize(B - M);
}
void br1(vec3 A, vec3 dir, vec3 side, float L, float r, float s0, uint h) {
  vec3 B, ed;
  limb(A, dir, side, L, r, r * 0.45, s0, h, B, ed);
  tipSpark(B, h);
}
void br2(vec3 A, vec3 dir, vec3 side, float L, float r, float s0, uint h, float spread, vec3 trop) {
  vec3 B, ed;
  limb(A, dir, side, L, r, r * 0.82, s0, h, B, ed);
  for (int c = 0; c < 2; c++) {
    uint hc = pcg(h * 2u + uint(c) + 7u);
    vec3 nd, ns;
    forkChild(ed, side, hc, c, spread, trop, nd, ns);
    float Lc = L * (0.62 + 0.28 * u2f(pcg(hc ^ 0x33u)));
    if (!hitB(B + nd * (0.5 * Lc), 0.68 * Lc + r)) continue;
    br1(B, nd, ns, Lc, r * 0.62, s0 + L, hc);
  }
}
void br3(vec3 A, vec3 dir, vec3 side, float L, float r, float s0, uint h, float spread, vec3 trop) {
  vec3 B, ed;
  limb(A, dir, side, L, r, r * 0.82, s0, h, B, ed);
  for (int c = 0; c < 2; c++) {
    uint hc = pcg(h * 2u + uint(c) + 3u);
    vec3 nd, ns;
    forkChild(ed, side, hc, c, spread, trop, nd, ns);
    float Lc = L * (0.66 + 0.26 * u2f(pcg(hc ^ 0x33u)));
    if (!hitB(B + nd * Lc, 1.12 * Lc + r)) continue;
    br2(B, nd, ns, Lc, r * 0.66, s0 + L, hc, spread, trop);
  }
}
vec3 perpTo(vec3 d) { return normalize(cross(d, abs(d.y) < 0.92 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0))); }

// ---------------------------------------------------------------- soma
// Translucent ellipsoidal cell body (local frame): bright limb-brightened membrane shell,
// dim cytoplasm, nucleus (offset) with nucleolus, all integrated as exact chords. Defocus /
// sub-pixel size blends (flux-conserving) into a soft gaussian - never a flat disc.
// L* are radiance-like densities; Lg = soft medium glow around the cell (firing).
void soma(vec3 C, vec3 rad, vec3 nOff, vec3 Lm, vec3 Lc, vec3 Ln, vec3 Lh, vec3 Lg) {
  vec3 q = (gO - C) / rad, v = gD / rad;
  float vv = dot(v, v);
  float tN = -dot(q, v) / vv;
  float tw = tN * gSc;
  if (tw < 0.08) return;
  vec3 qc = q + v * tN;
  float r2 = dot(qc, qc);
  float Rm = (rad.x + rad.y + rad.z) / 3.0;
  float wn = kernW(tw) / (gSc * Rm);
  float W2 = 0.4 + wn * wn;
  float G2 = 7.0 + wn * wn;
  if (r2 > 9.0 * G2) return;
  float iv = inversesqrt(vv) / Rm;
  const float KM = 0.80, KN = 0.42, KH = 0.13;
  float c1 = sqrt(max(1.0 - r2, 0.0));
  float c2 = sqrt(max(KM * KM - r2, 0.0));
  vec3 qn = q - nOff;
  float tn = -dot(qn, v) / vv;
  vec3 qnc = qn + v * tn;
  float rn2 = dot(qnc, qnc);
  float c3 = sqrt(max(KN * KN - rn2, 0.0));
  float c4 = sqrt(max(KH * KH - dot(qnc - vec3(0.12, 0.06, -0.05), qnc - vec3(0.12, 0.06, -0.05)), 0.0));
  c4 = min(c4, c3);
  vec3 Ires = 2.0 * iv * (Lm * (c1 - c2) + Lc * (c2 - c3) + Ln * (c3 - c4) + Lh * c4);
  vec3 F = iv * 4.18879 * (Lm * (1.0 - KM * KM * KM) + Lc * (KM * KM * KM - KN * KN * KN)
                           + Ln * (KN * KN * KN - KH * KH * KH) + Lh * (KH * KH * KH));
  vec3 Ibl = F / (PI * W2) * exp(-r2 / W2);
  float m = 0.4 / W2;
  vec3 I = mix(Ibl, Ires, m * m);
  I += Lg * (7.0 / G2) * exp(-r2 / G2);
  gEm += I * (att(tw) * nearF(tw));
}

// ---------------------------------------------------------------- neuron types (local frame)
vec3 trunkAt(float f, vec3 P0, vec3 P1, vec3 P2, vec3 P3) {
  float g = f * 3.0;
  if (g < 1.0) return mix(P0, P1, g);
  if (g < 2.0) return mix(P1, P2, g - 1.0);
  return mix(P2, P3, min(g - 2.0, 1.0));
}
void somaStd(float Rs, vec3 rad, uint id) {
  float fl = gFl * gCalm;
  float bl = gBaseL * gNb;
  vec3 nOff = (vec3(u2f(pcg(id ^ 0x91u)), u2f(pcg(id ^ 0x92u)), u2f(pcg(id ^ 0x93u))) - 0.5) * 0.22;
  soma(vec3(0.0, 0.1 * Rs, 0.0), rad, nOff,
       gTint * C_SOMA * (0.30 * bl + 5.0 * fl),                     // membrane: only a faint limb
       gTint * mix(C_DEEP, C_SOMA, 0.55) * (0.32 * bl + 4.0 * fl),  // glowing cytoplasm (SSS-like body)
       gTint * C_NUC  * (0.30 * bl + 16.0 * fl),
       gTint * vec3(0.85, 1.0, 1.0) * (0.7 * bl + 30.0 * fl),
       gTint * C_CYAN * (0.04 * fl));
}
void pyramidal(uint id, float H, float Rs, float hero) {
  somaStd(Rs, vec3(Rs, 1.3 * Rs, Rs), id);
  // apical trunk: gently bowed 3-segment polyline
  uint th = pcg(id ^ 0x85EBCA6Bu);
  vec3 bw = vec3(u2f(th) - 0.5, 0.0, u2f(pcg(th)) - 0.5) * 0.9;
  vec3 w1 = vec3(u2f(pcg(th ^ 1u)) - 0.5, 0.0, u2f(pcg(th ^ 2u)) - 0.5) * 0.22;
  vec3 w2 = vec3(u2f(pcg(th ^ 3u)) - 0.5, 0.0, u2f(pcg(th ^ 4u)) - 0.5) * 0.22;
  vec3 P0 = vec3(0.0, 0.5 * Rs, 0.0);
  vec3 P1 = vec3(0.0, 0.34 * H, 0.0) + bw * 0.45 + w1;
  vec3 P2 = vec3(0.0, 0.68 * H, 0.0) + bw * 0.80 + w2;
  vec3 P3 = vec3(0.0, H, 0.0) + bw * 0.65 - w1;
  float s1 = length(P1 - P0), s2 = s1 + length(P2 - P1), s3 = s2 + length(P3 - P2);
  gKind = 0.0;
  gSTip = s3 + 2.0;
  if (hitB(0.5 * (P0 + P3), 0.5 * H + 0.4)) {
    segE(P0, P1, 0.080, 0.052, 0.0);
    segE(P1, P2, 0.052, 0.040, s1);
    segE(P2, P3, 0.040, 0.030, s2);
  }
  // oblique dendrites off the trunk
  int nob = hero > 0.5 ? 6 : 4;
  for (int k = 0; k < 6; k++) {
    if (k >= nob) break;
    uint ok = pcg(id + uint(k + 1) * 0x68E31DA4u);
    float f = 0.18 + 0.68 * (float(k) + 0.3 + 0.4 * u2f(ok)) / float(nob);
    vec3 base = trunkAt(f, P0, P1, P2, P3);
    float az = TAU * (u2f(pcg(ok)) + float(k) * 0.381966);
    vec3 hd = vec3(cos(az), 0.0, sin(az));
    vec3 dir = normalize(hd + vec3(0.0, 0.35 + 0.4 * u2f(pcg(ok ^ 3u)), 0.0));
    vec3 side = perpTo(dir);
    float L = (1.0 - 0.35 * f) * (0.75 + 0.4 * u2f(pcg(ok ^ 7u)));
    if (!hitB(base + dir * L, 1.12 * L + 0.05)) continue;
    br2(base, dir, side, L, 0.027, f * s3, ok, 0.62, vec3(0.0, 0.10, 0.0));
  }
  // apical tuft
  int ntu = hero > 0.5 ? 4 : 3;
  for (int k = 0; k < 4; k++) {
    if (k >= ntu) break;
    uint tk = pcg(id ^ (uint(k + 9) * 0x9E3779B1u));
    float az = TAU * (u2f(tk) * 0.3 + float(k) / float(ntu));
    vec3 hd = vec3(cos(az), 0.0, sin(az));
    vec3 dir = normalize(vec3(0.0, 1.0, 0.0) + hd * (0.55 + 0.5 * u2f(pcg(tk ^ 5u))));
    vec3 side = perpTo(dir);
    float L = 0.72 + 0.25 * u2f(pcg(tk ^ 6u));
    if (!hitB(P3 + dir * L, 1.85 * L + 0.05)) continue;
    br3(P3, dir, side, L, 0.030, s3, tk, 0.58, vec3(0.0, 0.12, 0.0));
  }
  // basal skirt
  gSTip = 1.9;
  int nba = hero > 0.5 ? 6 : 5;
  for (int k = 0; k < 6; k++) {
    if (k >= nba) break;
    uint bk = pcg(id ^ (uint(k + 17) * 0x2545F491u));
    float az = TAU * (u2f(bk) * 0.35 + float(k) / float(nba));
    vec3 hd = vec3(cos(az), 0.0, sin(az));
    vec3 dir = normalize(hd - vec3(0.0, 0.35 + 0.45 * u2f(pcg(bk ^ 5u)), 0.0));
    vec3 side = perpTo(dir);
    vec3 base = hd * (0.7 * Rs) - vec3(0.0, 0.3 * Rs, 0.0);
    float L = 0.45 + 0.2 * u2f(pcg(bk ^ 6u));
    if (!hitB(base + dir * L, 1.85 * L + 0.05)) continue;
    br3(base, dir, side, L, 0.034, 0.0, bk, 0.66, vec3(0.0, -0.08, 0.0));
  }
  // axon: thin, descending, slightly meandering
  gKind = 1.0;
  uint ah = pcg(id ^ 0x165667B1u);
  vec3 X0 = vec3(0.0, -1.1 * Rs, 0.0);
  vec3 X1 = vec3((u2f(ah) - 0.5) * 0.35, -0.95, (u2f(pcg(ah)) - 0.5) * 0.35);
  vec3 X2 = X1 + vec3((u2f(pcg(ah ^ 1u)) - 0.5) * 0.6, -0.95, (u2f(pcg(ah ^ 2u)) - 0.5) * 0.6);
  if (hitB(0.5 * (X0 + X2), 1.2)) {
    segE(X0, X1, 0.020, 0.014, 0.0);
    segE(X1, X2, 0.014, 0.010, length(X1 - X0));
  }
  gKind = 0.0;
}
void stellate(uint id, float Rs) {
  somaStd(Rs, vec3(1.05 * Rs, 0.95 * Rs, Rs), id);
  gKind = 0.0;
  gSTip = 2.1;
  float a0 = TAU * u2f(pcg(id ^ 0x44u));
  for (int k = 0; k < 7; k++) {
    uint sk = pcg(id ^ (uint(k + 31) * 0x9E3779B1u));
    float zz = 1.0 - (float(k) + 0.5) * (2.0 / 7.0);
    float rr = sqrt(max(1.0 - zz * zz, 0.0));
    float az = float(k) * 2.39996 + a0;
    vec3 dir = normalize(vec3(rr * cos(az), zz, rr * sin(az)) + 0.35 * (vec3(u2f(sk), u2f(pcg(sk)), u2f(pcg(sk ^ 1u))) - 0.5));
    vec3 side = perpTo(dir);
    vec3 base = dir * (0.8 * Rs);
    float L = 0.55 + 0.25 * u2f(pcg(sk ^ 6u));
    if (!hitB(base + dir * L, 1.85 * L + 0.05)) continue;
    br3(base, dir, side, L, 0.030, 0.0, sk, 0.62, vec3(0.0));
  }
}
void bipolar(uint id, float H, float Rs) {
  somaStd(Rs, vec3(0.9 * Rs, 1.6 * Rs, 0.9 * Rs), id);
  gKind = 0.0;
  for (int e = 0; e < 2; e++) {
    float sg = e == 0 ? 1.0 : -1.0;
    uint eh = pcg(id ^ (uint(e + 3) * 0x27D4EB2Fu));
    vec3 wv = vec3(u2f(eh) - 0.5, 0.0, u2f(pcg(eh)) - 0.5) * 0.5;
    vec3 Q0 = vec3(0.0, sg * 1.3 * Rs, 0.0);
    vec3 Q1 = vec3(0.0, sg * 0.3 * H, 0.0) + wv;
    vec3 Q2 = vec3(0.0, sg * 0.6 * H, 0.0) + wv * 0.4;
    float s1 = length(Q1 - Q0), s2 = s1 + length(Q2 - Q1);
    gSTip = s2 + 1.4;
    if (hitB(0.5 * (Q0 + Q2), 0.35 * H + 0.3)) {
      segE(Q0, Q1, 0.055, 0.040, 0.0);
      segE(Q1, Q2, 0.040, 0.030, s1);
    }
    for (int k = 0; k < 3; k++) {
      uint tk = pcg(eh ^ (uint(k + 5) * 0x85EBCA6Bu));
      float az = TAU * (float(k) / 3.0 + 0.2 * u2f(tk));
      vec3 dir = normalize(vec3(0.0, sg, 0.0) + vec3(cos(az), 0.0, sin(az)) * 0.75);
      vec3 side = perpTo(dir);
      float L = 0.6 + 0.2 * u2f(pcg(tk ^ 6u));
      if (!hitB(Q2 + dir * L, 1.12 * L + 0.05)) continue;
      br2(Q2, dir, side, L, 0.028, s2, tk, 0.6, vec3(0.0, sg * 0.1, 0.0));
    }
  }
}

// ---------------------------------------------------------------- the forest
struct Nrn {
  vec3 P; vec3 up; float sc; float H; float Rs; uint id; int type; float nb; float exc;
  float ya; float yb; float rad;
};
void evalNeuron(Nrn n, float hero) {
  vec3 X0 = normalize(cross(n.up, vec3(0.0, 0.0, 1.0)));
  vec3 Z0 = cross(X0, n.up);
  float ra = TAU * u2f(pcg(n.id ^ 0x15u));
  vec3 X = X0 * cos(ra) + Z0 * sin(ra);
  vec3 Z = cross(X, n.up);
  vec3 rel = gRo - n.P;
  gO = vec3(dot(rel, X), dot(rel, n.up), dot(rel, Z)) / n.sc;
  gD = vec3(dot(gRd, X), dot(gRd, n.up), dot(gRd, Z));
  gSc = n.sc;
  gNb = n.nb;
  gTint = vec3(1.0);
  if (n.id == ID_H0) gTint = mix(vec3(1.0, 0.62, 0.34) / C_SOMA * 0.75, vec3(1.0), smoothstep(0.4, 1.7, gT));
  fireSetup(n.id, n.P, n.exc);
  gCnt++;
  if (n.type == 0) pyramidal(n.id, n.H, n.Rs, hero);
  else if (n.type == 1) stellate(n.id, n.Rs);
  else bipolar(n.id, n.H, n.Rs);
}
// conservative ray vs capsule (world)
bool rayCapsule(vec3 A, vec3 B, float R) {
  vec3 ab = B - A;
  float L = length(ab);
  vec3 u = ab / L;
  vec3 w0 = gRo - A;
  float b = dot(gRd, u), dd = dot(gRd, w0), ee = dot(u, w0);
  float den = max(1.0 - b * b, 1e-6);
  float tc = (b * ee - dd) / den;
  float s = clamp(ee + tc * b, 0.0, L);
  float tq = max(dot(A + u * s - gRo, gRd), 0.0);
  s = clamp(dot(gRo + gRd * tq - A, u), 0.0, L);
  tq = max(dot(A + u * s - gRo, gRd), 0.0);
  vec3 dv = gRo + gRd * tq - (A + u * s);
  float rr = R * 1.04 + 0.08 + 3.0 * kernW(tq);
  return dot(dv, dv) < rr * rr;
}
bool cellNeuron(ivec3 c, out Nrn n) {
  n.P = vec3(0.0); n.up = vec3(0.0, 1.0, 0.0); n.sc = 1.0; n.H = 3.0; n.Rs = 0.2; n.id = 0u; n.type = 0;
  n.nb = 1.0; n.exc = 1.0; n.ya = 0.0; n.yb = 1.0; n.rad = 1.0;
  uvec3 hc = pcg3d(uvec3(c + 4096));
  if (u2f(hc.x) > 0.84) return false;
  uint id = pcg(hc.x ^ pcg(hc.y ^ pcg(hc.z + 0x9E37u)));
  n.id = id;
  vec3 cc = (vec3(c) + 0.5) * GC;
  vec3 jit = (vec3(u2f(hc.y), u2f(hc.z), u2f(pcg(id))) - 0.5) * 0.36 * GC;
  float ht = u2f(pcg(id ^ 0x3u));
  n.type = ht < 0.70 ? 0 : (ht < 0.88 ? 1 : 2);
  vec2 lean = 0.40 * vec2(sin(0.13 * cc.z + 0.07 * cc.x + 1.0), sin(0.11 * cc.x - 0.09 * cc.z + 2.0))
            + 0.34 * (vec2(u2f(pcg(id ^ 0x11u)), u2f(pcg(id ^ 0x12u))) - 0.5);
  n.up = normalize(vec3(lean.x, 1.0, lean.y));
  if (n.type == 0 && u2f(pcg(id ^ 0x13u)) < 0.14) n.up = -n.up;
  n.H = 2.6 + 0.7 * u2f(pcg(id ^ 0x14u));
  if (n.type == 0)      { n.ya = -2.0;             n.yb = n.H + 2.3;        n.rad = 2.1; }
  else if (n.type == 1) { n.ya = -1.9;             n.yb = 1.9;              n.rad = 1.9; }
  else                  { n.ya = -0.6 * n.H - 1.4; n.yb = 0.6 * n.H + 1.4;  n.rad = 1.3; }
  float hm = 0.5 * (n.yb - n.ya);
  vec3 ext = abs(n.up) * hm + n.rad;
  vec3 lim = 0.5 * GC + GM - abs(jit);
  float scMax = min(min(lim.x / ext.x, lim.y / ext.y), lim.z / ext.z);
  n.sc = min(0.78 + 0.30 * u2f(pcg(id ^ 0x16u)), scMax);
  n.P = cc + jit - n.up * ((n.ya + hm) * n.sc);
  // keep the flight corridor, the heroes and the hub clear
  if (length(n.P.xy) < 1.3) return false;
  if (length(n.P - gH1) < 2.8 || length(n.P - gH2) < 2.8 || length(n.P - gH0) < 2.0 || length(n.P - gHub) < 5.0) return false;
  n.Rs = (n.type == 1 ? 0.15 : 0.19) + 0.05 * u2f(pcg(id ^ 0x17u));
  n.nb = 0.45 + 1.0 * u2f(pcg(id ^ 0x18u));
  n.exc = 0.55 + 0.9 * u2f(pcg(id ^ 0x19u));
  return true;
}
// dilated slab traversal along +z: every cell whose box grown by GM (+ blur) meets the ray,
// exactly once (z slabs once each, x/y ranges unique within a slab)
void forest() {
  float iz = 1.0 / max(gRd.z, 0.2);
  int k0 = int(floor((gRo.z - GM.z - 0.3) / GC.z));
  int k1 = int(floor((gRo.z + gRd.z * TMAX + GM.z + 0.3) / GC.z));
  k1 = min(k1, k0 + 16);
  for (int kz = k0; kz <= k1; kz++) {
    float za = float(kz) * GC.z - GM.z - 0.3, zb = float(kz + 1) * GC.z + GM.z + 0.3;
    float ta = max((za - gRo.z) * iz, 0.0), tb = min((zb - gRo.z) * iz, TMAX);
    if (tb <= ta) continue;
    vec3 pa = gRo + gRd * ta, pb = gRo + gRd * tb;
    float mw = 3.0 * kernW(tb) + 0.1;
    vec2 lo = min(pa.xy, pb.xy) - GM.xy - mw, hi = max(pa.xy, pb.xy) + GM.xy + mw;
    ivec2 c0 = ivec2(floor(lo / GC.xy)), c1 = ivec2(floor(hi / GC.xy));
    c1 = min(c1, c0 + 3);
    for (int iy = c0.y; iy <= c1.y; iy++)
    for (int ix = c0.x; ix <= c1.x; ix++) {
      Nrn n;
      if (!cellNeuron(ivec3(ix, iy, kz), n)) continue;
      if (!rayCapsule(n.P + n.up * (n.ya * n.sc), n.P + n.up * (n.yb * n.sc), n.rad * n.sc)) continue;
#ifndef SKIP_EVAL
      evalNeuron(n, 0.0);
#endif
    }
  }
}
void heroN(vec3 P, uint id, float sc, vec3 up, float H, float Rs) {
  Nrn n;
  n.P = P; n.up = normalize(up); n.sc = sc; n.H = H; n.Rs = Rs; n.id = id; n.type = 0;
  n.nb = 1.0; n.exc = 1.4; n.ya = -2.2; n.yb = H + 2.6; n.rad = 2.4;
  if (!rayCapsule(P + n.up * (n.ya * sc), P + n.up * (n.yb * sc), n.rad * sc)) return;
  evalNeuron(n, 1.0);
}

// ---------------------------------------------------------------- the hub (great neuron)
float hubL() {
  float L = 1.2 + 6.0 * gBuild + 40.0 * sq(gFin) + 300.0 * gHit;
  return L * (1.0 - 0.5 * smoothstep(THIT + 0.15, THIT + 0.6, gT));
}
void hubN() {
  const float HS = 2.4;
  vec3 oc = gHub - gRo;
  float tc = dot(oc, gRd);
  float d2 = dot(oc, oc) - tc * tc;
  if (tc < -7.0 || d2 > sq(7.2 + 3.0 * kernW(max(tc, 0.0)))) return;
  gO = (gRo - gHub) / HS;
  gD = gRd;
  gSc = HS;
  gNb = 1.0 + 2.0 * gFin;
  gTint = vec3(1.0);
  fireSetup(ID_HUB, gHub, 1.0);
  float Lh = hubL();
  vec3 hc = mix(vec3(0.45, 0.88, 1.0), vec3(1.0, 0.97, 0.92), smoothstep(0.2, 1.0, gFin * 0.6 + gHit));
  float fl = gFl;
  soma(vec3(0.0), vec3(0.42, 0.40, 0.42), vec3(0.05, 0.03, -0.04),
       hc * (0.5 * Lh + 10.0 * fl), C_DEEP * (0.3 * Lh + 2.0 * fl) + hc * 0.15 * Lh, mix(C_NUC, hc, 0.5) * (0.8 * Lh + 25.0 * fl),
       vec3(1.0) * (1.5 * Lh + 40.0 * fl), hc * (0.02 * Lh + 0.05 * fl));
  gKind = 0.0;
  gSTip = 3.4;
  for (int k = 0; k < 12; k++) {
    uint sk = pcg(ID_HUB ^ (uint(k + 31) * 0x9E3779B1u));
    float zz = 1.0 - (float(k) + 0.5) * (2.0 / 12.0);
    float rr = sqrt(max(1.0 - zz * zz, 0.0));
    float az = float(k) * 2.39996 + 0.7;
    vec3 dir = normalize(vec3(rr * cos(az), zz, rr * sin(az)) + 0.3 * (vec3(u2f(sk), u2f(pcg(sk)), u2f(pcg(sk ^ 1u))) - 0.5));
    vec3 side = perpTo(dir);
    vec3 base = dir * 0.36;
    float L = 0.85 + 0.3 * u2f(pcg(sk ^ 6u));
    if (!hitB(base + dir * L, 1.85 * L + 0.05)) continue;
    br3(base, dir, side, L, 0.05, 0.0, sk, 0.55, vec3(0.0));
  }
}
vec3 hubGlow() {
  vec3 oc = gHub - gRo;
  float tc = dot(oc, gRd);
  float hh = max(sqrt(max(dot(oc, oc) - tc * tc, 0.0)), 1e-3);
  vec3 hc = mix(vec3(0.30, 0.80, 1.0), vec3(1.0, 0.97, 0.92), smoothstep(0.2, 1.0, gFin * 0.6 + gHit));
  float ha = (atan(tc / hh) + PI * 0.5) / hh;
  return hc * (hubL() * 0.006) * ha * exp(-gSig * max(length(oc) - 1.0, 0.0));
}

// ---------------------------------------------------------------- nerve-fibre bundles (tract)
const int NBUN = 6;
const int NFPB = 4;
const float FDZ = 2.0;
float funnel(float z) { return mix(1.0, 0.16, smoothstep(gZHub - 26.0, gZHub - 0.8, z)); }
vec3 bundleAt(float z, vec4 h) {
  float f = funnel(z);
  float r = h.x * f;
  float a = h.y + 0.030 * z + 0.12 * sin(0.21 * z + TAU * h.w);
  vec2 wob = 0.30 * vec2(sin(0.37 * z + 6.0 * h.z), sin(0.29 * z + 4.0 * h.w)) * f;
  return vec3(r * cos(a) + wob.x, gHub.y + 0.78 * r * sin(a) + wob.y, z);
}
vec3 fibreOff(float z, float i, vec4 h) {
  float f = funnel(z);
  float ph = TAU * (i / float(NFPB)) + h.z * 3.0 + 0.22 * z * (h.w > 0.5 ? 1.0 : -1.0);
  float rr = (0.10 + 0.05 * i) * (0.4 + 0.6 * f);
  return vec3(cos(ph), sin(ph), 0.0) * rr;
}
float fibrePulse(float z, uint fi) {
  float e = 0.0;
  for (int j = 0; j < 6; j++) {
    float k = gKb - float(j);
    if (k < -2.5) break;
    float tb = beatT(k);
    float pf = (k > 23.5) ? 1.0 : 0.12 + 0.22 * (mod(k, 2.0) < 0.5 ? 1.0 : 0.0) + 0.30 * (mod(k, 8.0) < 0.5 ? 1.0 : 0.0)
             + 0.6 * smoothstep(5.0, 8.0, tb);
    if (u2f(pcg(fi * 0x9E3779B9u ^ (uint(int(k) + 300) * 0x85EBCA6Bu))) > pf) continue;
    float a = gT - tb;
    if (a < 0.0) continue;
    float vp = 16.0 + 24.0 * sq(smoothstep(5.0, 8.0, tb));
    float zp = camZ(tb) - 3.0 + vp * a;
    float f = zp - z;
    e += (exp(-f * f * 5.0) + (f > 0.0 ? 0.25 * exp(-f * 0.8) : 0.0)) * exp(-a * 0.6) * step(z, gZHub);
  }
  return e;
}
void tract() {
  float z0 = floor((gRo.z - 1.0) / FDZ) * FDZ;
  for (int b = 0; b < NBUN; b++) {
    vec4 h = hash44(vec4(float(b), 3.0, 7.0, 11.0));
    h.x = 1.7 + 2.3 * h.x;
    h.y = TAU * (float(b) + 0.45 * h.y) / float(NBUN);
    vec3 A = bundleAt(z0, h);
    for (int k = 0; k < 20; k++) {
      float za = z0 + FDZ * float(k);
      if (za > gZHub - 0.4) break;
      float zb = za + FDZ;
      vec3 B = bundleAt(zb, h);
      // bundle-level cull: capsule around the segment
      vec3 m = 0.5 * (A + B) - gRo;
      float tm = max(dot(m, gRd), 0.0);
      float dm = length(m - gRd * tm);
      if (dm < 0.5 * FDZ + 0.6 + 3.0 * kernW(tm + FDZ)) {
        for (int i = 0; i < NFPB; i++) {
          float fi = float(i);
          vec3 Af = A + fibreOff(za, fi, h), Bf = B + fibreOff(zb, fi, h);
          float hE, tE;
          float rw = 0.010 + 0.004 * fi;
          float wgt = tubeI(gRo, gRd, 1.0, Af, Bf, rw, rw, hE, tE);
          if (wgt <= 0.0) continue;
          float zf = mix(Af.z, Bf.z, hE);
          uint fid = uint(b * NFPB + i) + 1u;
          float pul = fibrePulse(zf, fid) * gCalm;
          // varicosities: beads along the fibre, flaring gold when a pulse passes
          // irregularly spaced varicosities (noise-warped phase, varying size), not a dashed line
          float ph = zf / 0.42 + u2f(pcg(fid ^ 0x77u)) * 6.0 + 0.9 * snoise(vec3(zf * 0.9, float(fid) * 1.7, 0.0));
          float bead = pow(max(cos(TAU * ph), 0.0), 24.0) * smoothstep(-0.3, 0.5, snoise(vec3(zf * 1.3, float(fid) * 3.1, 5.0)));
          float nh = exp((zf - gZHub) * 0.15);
          vec3 Lf = C_DEEP * (gBaseL * (0.35 + 1.5 * nh)) * (1.0 + 1.5 * bead)
                  + C_WHITE * (6.0 * pul) + C_CYAN * (1.5 * pul) + C_GOLD * (10.0 * bead * pul);
          gEm += Lf * (wgt * exp(-gSig * tE) * smoothstep(0.6, 2.5, tE));
        }
      }
      A = B;
    }
  }
}

// ---------------------------------------------------------------- medium
vec3 haze(vec2 fc) {
  // emission of the deep network beyond: ramps up with distance (near camera stays black)
  float lam = 10.0;
  float I = 1.0 / gSig - 1.0 / (gSig + 1.0 / lam);
  // world-anchored large-scale structure (stochastic depth samples converge over sub-frames)
  float j = ignoise(fc + 17.0);
  float n = 0.0;
  for (int i = 0; i < 3; i++) {
    vec3 p = gRo + gRd * (10.0 + 9.0 * (float(i) + j));
    n += snoise(p * 0.08 + vec3(0.0, 0.0, 3.0)) + 0.5 * snoise(p * 0.19 + 11.0);
  }
  n = clamp(0.75 + 0.35 * n / 3.0, 0.2, 1.6);
  float hl = 0.00035 * (1.0 + 2.0 * gBuild + 14.0 * sq(gFin) + 80.0 * gHit) * (1.0 + 0.12 * iBeat);
  return C_HAZE * (hl * I * n);
}

// ---------------------------------------------------------------- main
vec4 renderScene(vec2 fragCoord) {
  gT = iTime;
  float t = gT;
  gFin   = smoothstep(5.6, 8.05, t) * (1.0 - 0.9 * smoothstep(8.12, 8.4, t));
  // the hit peaks at the cut and collapses right after it: A is HDR (x100) and is still mixed in at ~20 %
  // around 55.2 by the flash transition, so a lingering hub kept the frame pure white for 0.4 s
  gHit   = smoothstep(7.93, 8.12, t) * (1.0 - 0.96 * smoothstep(8.12, 8.35, t));
  gPost  = smoothstep(THIT, THIT + 0.3, t);
  gBuild = smoothstep(0.6, 8.05, t);
  gSig   = 0.050;
  gBaseL = (1.0 + 0.5 * gBuild + 3.0 * sq(gFin) + 14.0 * gHit) * (1.0 + 0.10 * iBeat);
  float vy = fragCoord.y / iResolution.y;
  gCalm = 1.0 - 0.5 * window4(t, 1.9, 2.3, 5.8, 6.2) * smoothstep(0.36, 0.12, vy);
  gKb = floor((t - TB0) / B8);
  gCnt = 0;

  // heroes and hub
  gH0 = vec3(0.45, 0.12, 6.2);
  gH1 = vec3(1.95, -0.55, camZ(4.95));
  gH2 = vec3(-2.15, 0.35, camZ(7.05));
  gZHub = camZ(THIT) + 3.3;
  gHub = vec3(0.0, 0.2, gZHub);
  gWE0 = floor(gKb / 4.0);
  for (int c = 0; c < 3; c++) gWO[c] = waveOrigin(gWE0 - float(c));

  // camera
  float zc = camZ(t);
  vec2 cxy = camXY(t);
  vec3 ro = vec3(cxy, zc);
  vec3 look = vec3(0.35 * camXY(t + 1.3) + vec2(0.0, 0.1), zc + 6.0);
  look = mix(look, gHub, smoothstep(5.0, 7.6, t));
  float roll = 0.045 * sin(0.42 * t + 0.6) + 0.02 * sin(1.13 * t);
  vec3 shake = (0.035 * iImpact + 0.006 * iBeat * gBuild) * vec3(sin(t * 61.0), sin(t * 47.0 + 1.0), 0.0);
  mat3 cam = cameraBasis(ro, look + shake, roll);
  float fov = 44.0 + 7.0 * sq(gFin) - 4.0 * exp(-t / 0.5);
  gPixK = 0.75 * pixelAngle(fov);
  vec3 rd = cameraRay(fragCoord, cam, fov);
  gRo = ro; gRd = rd;

  // focus pulls: first neuron -> forest -> hero 1 -> hero 2 -> hub
  float f0 = max(dot(gH0 - ro, cam[2]), 0.6);
  float f1 = max(dot(gH1 + vec3(0.0, 1.2, 0.0) - ro, cam[2]), 0.8);
  float f2 = max(dot(gH2 + vec3(0.0, 1.2, 0.0) - ro, cam[2]), 0.8);
  float fh = max(dot(gHub - ro, cam[2]) - 1.0, 1.0);
  gFocus = mix(f0, 4.5, smoothstep(0.9, 1.5, t));
  gFocus = mix(gFocus, f1, smoothstep(2.6, 3.4, t));
  gFocus = mix(gFocus, f2, smoothstep(4.5, 5.4, t));
  gFocus = mix(gFocus, fh, smoothstep(6.4, 7.3, t));
  gAper = 0.055;

  gEm = vec3(0.0);
  forest();
  if (t < 2.2) heroN(gH0, ID_H0, 1.05, vec3(0.06, 1.0, -0.10), 3.0, 0.22);
  if (t > 1.6 && t < 5.8) heroN(gH1, ID_H1, 1.25, vec3(-0.08, 1.0, 0.06), 3.1, 0.22);
  if (t > 3.6) heroN(gH2, ID_H2, 1.20, vec3(0.10, 1.0, -0.05), 3.2, 0.21);
  hubN();
  tract();
#if DBG == 1
  return vec4(vec3(float(gCnt) / 12.0), 1.0);
#endif
  vec3 col = gEm + haze(fragCoord) + hubGlow();
  return vec4(col, 1.0);
}
