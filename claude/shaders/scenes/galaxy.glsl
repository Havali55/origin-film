// =====================================================================================
//  ORIGIN — shot "galaxy" (finale, film 54.4–65.0, local 0–10.6)
//  Out of the white flash we are inside the blazing core of a grand-design spiral (short bar,
//  two dominant logarithmic arms).  The camera pulls back (the film's only backward move),
//  skims low over the inner disc, then rises and keeps receding while orbiting, revealing the
//  whole galaxy, which settles into the upper part of the scope frame above the title.
//
//  Galaxy frame: disc in XZ, normal +Y, units ~kpc.  Material rotates differentially
//  (inner faster, arms trail); the bar region rotates rigidly.
//   * bulge + bar     : multi-Gaussian expansion integrated ANALYTICALLY (erf) per march segment
//   * old disc        : exponential, sech^2 thin + thick, weak density-wave modulation
//   * young disc      : 2 log arms (+ branches) with asymmetric profile, log-normal cluster field,
//                       spurs, flocculent inter-arm fragments; HII nebulae in the densest clumps
//   * dust            : lanes on the concave side of the arms (filamentary), feathers crossing the
//                       arms, inter-arm web, nuclear spirals; Beer–Lambert with RGB reddening
//   * point sources   : clusters / HII cores / supergiants on the mid-plane (flux-correct splats)
//   * resolved stars  : 3D DDA through hashed cells, motion-streaked splats
//   * satellites, globular clusters, distant galaxies, foreground Milky-Way stars
// =====================================================================================
#include "galaxy_lib.glsl"

#ifndef DBG
#define DBG 0          // 1: face-on debug camera, 2: fixed end-of-shot camera
#endif
const float SHOT_LEN = 10.6;
#ifndef STEPK
#define STEPK 0.30
#endif
#ifndef STEPMIN
#define STEPMIN 0.004
#endif
const float RB    = 1.55;          // bar radius, arms start at the bar ends
const float KARM  = 2.90;          // cot(pitch) -> pitch ~19 deg
const float SINP  = 0.326;         // sin(pitch)
const float WSP   = 0.30;          // softness of the bar -> spiral transition (in ln R)
const float RD    = 3.0;           // old disc scale length
const float HO    = 0.24;          // old thin-disc scale height
const float HY    = 0.070;         // young population scale height
const float HD    = 0.060;         // dust scale height
const vec3  KEXT  = vec3(0.74, 1.0, 1.32);   // extinction per channel relative to V (reddening)

float gT;
vec3 gColOld, gColYoung, gColHII, gColOB;

// ------------------------------------------------------------------ rotation
// angular speed (rad/s) of the material at radius R (flat-ish rotation curve). Inside the bar
// radius everything turns with the bar.
float omegaR(float R) { return 0.080 / sqrt(max(R, RB) * max(R, RB) + 4.0); }

// ------------------------------------------------------------------ spiral structure
float spiralF(float R) { return KARM * WSP * softplus(log(max(R, 1e-3) / RB) / WSP); }

struct Arms {
  float phi; float psi; float lam; float ws;
  float s; float amp; float sB; float ampB; float sC; float ampC;
  vec2 wn;
};

Arms arms(vec2 P, float R, float th) {
  Arms a;
  a.wn  = vec2(snoise(vec3(P * 0.105, 3.7)), snoise(vec3(P * 0.26, -8.1)));
  a.psi = log(R / RB);
  a.phi = th - spiralF(R) + 0.28 * a.wn.x + 0.10 * a.wn.y + 0.10 * sin(th + 0.9);
  a.lam = PI * SINP * max(R, 0.8 * RB);            // kpc between the two arms (perpendicular)
  a.ws  = 0.70 + 0.07 * R;                          // arm width scale (kpc)
  a.s   = fract(-a.phi * (1.0 / PI));
  // modulation along each arm at two scales (constant phi = along the arm)
  vec3 qa = vec3(1.3 * cos(a.phi), 1.3 * sin(a.phi), 1.6 * a.psi + 4.3);
  float along = snoise(qa) + 0.45 * snoise(qa * 2.6 + vec3(7.1, -2.3, 0.0));
  float env = smoothstep(0.85 * RB, 1.3 * RB, R) * (1.0 - 0.85 * smoothstep(8.0, 14.5, R));
  a.amp = env * clamp(0.80 + 0.50 * along, 0.10, 1.5);
  // branch peeling outward off arm A beyond R~5.5 (more open), inner-wound branch off arm B
  float phB = a.phi + 1.25 * 0.45 * softplus(log(R / 5.5) / 0.45);
  a.sB   = fract(-phB * (1.0 / PI));
  a.ampB = a.amp * 0.62 * smoothstep(-0.1, 0.8, cos(phB + 0.24)) * smoothstep(4.0, 7.5, R);
  float phC = a.phi - 0.85 * 0.5 * softplus(log(R / 7.0) / 0.5);
  a.sC   = fract(-phC * (1.0 / PI));
  a.ampC = a.amp * 0.50 * smoothstep(-0.1, 0.8, -cos(phC + 0.24)) * smoothstep(5.5, 9.0, R);
  return a;
}
// arm cross-section profile: x = perpendicular distance outward from the dust-lane ridge (kpc),
// periodic (nearest image) so there is no seam half-way between the arms
float aprof(float s, Arms a, float c, float si, float so) {
  return abump(wrapD(s * a.lam - c * a.ws, a.lam), si * a.ws, so * a.ws);
}
float armSum(Arms a, float c, float si, float so) {
  return a.amp * aprof(a.s, a, c, si, so) + a.ampB * aprof(a.sB, a, c, si, so) + a.ampC * aprof(a.sC, a, c, si, so);
}
// broad old-star density wave (two images, smooth)
float armOld(Arms a) {
  float x = wrapD(a.s * a.lam - 0.35 * a.ws, a.lam);
  float sg = 1.0 * a.ws;
  float w = exp(-sq(x / sg)) + exp(-sq((a.lam - abs(x)) / sg));
  float xb = wrapD(a.sB * a.lam - 0.35 * a.ws, a.lam);
  return a.amp * w + a.ampB * exp(-sq(xb / sg));
}
// region outward of an arm (spurs / feathers live here), x in kpc
float outward(float s, Arms a, float x0, float len) {
  float x = wrapD(s * a.lam, a.lam);
  return smoothstep(x0 * a.ws, (x0 + 0.25) * a.ws, x) * exp(-max(x, 0.0) / (len * a.ws));
}

// ------------------------------------------------------------------ the medium (galaxy frame)
// em: emitted radiance per unit length (rgb); dust: V-band extinction per unit length
void medium(vec3 p, float fp, out vec3 em, out float dust) {
  float R  = length(p.xz);
  float Rs = max(R, 0.03);
  float ay = abs(p.y);
  float sOld = 0.21 * exp(-R / RD) * (1.0 - smoothstep(16.0, 22.0, R));
  float vThick = sech2(p.y / 0.85) / 1.7;
  float vThin  = sech2(p.y / HO) / (2.0 * HO);
  em = gColOld * (sOld * 0.14 * vThick);
  dust = 0.0;
  if (ay > 0.55 || R > 21.0) { em += gColOld * (sOld * 0.86 * vThin); return; }

  float th = atan(p.z, p.x) + omegaR(Rs) * gT;            // material angle
  vec2 P = Rs * vec2(cos(th), sin(th));
  Arms a = arms(P, Rs, th);
  float wave = 1.0 - smoothstep(0.3, 0.55, ay);
  em += gColOld * (sOld * 0.86 * vThin * (0.62 + 0.65 * wave * armOld(a)));
  if (ay > 0.30) return;

  // ---- young population
  float vY = sech2(p.y / HY) / (2.0 * HY);
  float sY = 1.4 * exp(-Rs / 4.6) * smoothstep(0.9 * RB, 1.6 * RB, Rs) * (1.0 - smoothstep(15.0, 20.0, Rs));
  // star-forming complexes (~1 kpc) + clusters: isotropic, mildly warped, in the material frame
  vec3 qC = vec3(P.x, p.y * 2.5, P.y) * 2.6 + 0.6 * vec3(a.wn.y, 0.0, a.wn.x);
  float nLow = snoise(qC * 0.42 + vec3(5.2, 0.0, 1.3));
  float nC = 0.30 * nLow + fbmG(qC + vec3(0.0, 0.0, 3.1), octN(2.6, fp, 7.0), 0.55);
  float clump = exp(3.6 * nC);
  float yArm = armSum(a, 0.30, 0.30, 0.60);
  float hArm = armSum(a, 0.30, 0.25, 0.45);
  // spurs: streaks of young stars leaving the arms outward at a large pitch (~55 deg):
  // a periodic comb in the spur coordinate with wandering phase (parallel streaks, no loops)
  float phS = th - 0.70 * a.psi + 0.45 * a.wn.y;
  float mS = a.amp * outward(a.s, a, 0.20, 1.5) + a.ampB * outward(a.sB, a, 0.20, 1.5);
  float spur = 0.0;
  // (the warp enters the comb phase only weakly: a steep phase field would curl the streaks into loops)
  float phS0 = th - 0.70 * a.psi;
  float phase = 36.0 * phS0 + 3.0 * a.wn.y + 1.6 * snoise(vec3(1.6 * cos(phS0), 1.6 * sin(phS0), 1.4 * a.psi + 11.0));
  float combAA = 1.0 - smoothstep(0.25, 0.6, fp * 36.0 / (Rs * 0.8));   // fade the comb before it aliases
  if (mS > 0.02) {
    float pres = smoothstep(-0.2, 0.5, snoise(vec3(3.0 * cos(phS), 3.0 * sin(phS), 1.2 * a.psi + 2.0)));
    spur = mS * pres * combAA * pow(saturate(0.5 + 0.5 * cos(phase)), 6.0);
  }
  float floc = 0.012 * smoothstep(0.22, 0.45, nC) * clump * smoothstep(1.2 * RB, 2.6 * RB, Rs) * (1.0 - smoothstep(10.0, 16.0, Rs));
#ifdef NOSPUR
  spur = 0.0;
#endif
#ifdef NOFLOC
  floc = 0.0;
#endif
  em += gColYoung * (sY * vY * (yArm * (0.10 + 0.40 * clump) + 0.5 * spur * clump + floc));
  // HII nebulae: the densest young clumps, mostly in the inner half of the arm
  float hk = smoothstep(0.26, 0.50, nC);
  em += gColHII * (sY * vY * 0.38 * hArm * hk * clump);
  // nuclear star-forming ring
  float ringR = exp(-sq((Rs - 0.55) / 0.08));
  if (ringR > 0.01) {
    float rn = fbmL(vec3(P.x, p.y * 0.5, P.y) * 9.0 + 4.0, octN(9.0, fp, 4.0));
    float rc = exp(3.0 * rn);
    em += (gColYoung * 0.7 + gColHII * 0.4) * (0.30 * ringR * rc * vY);
  }

  // ---- dust
  float yd = p.y - 0.025 * a.wn.x;
  float vD = sech2(yd / HD) / (2.0 * HD);
  if (vD < 0.003) return;
  float tau = 0.0;
  float lane  = armSum(a, 0.0, 0.24, 0.18);
  float laneW = armSum(a, -0.10, 0.45, 0.30);
  float inArm = armSum(a, 0.35, 0.30, 0.55);
  if (lane + laneW + inArm > 0.01) {
    // fully unwound coordinates -> filaments ~10:1 along the arms
    float fF = 22.0 / (Rs * SINP);
    float fil = ridgeL(vec3(22.0 * cos(a.phi), 22.0 * sin(a.phi), 14.0 * a.psi + yd * 9.0), octN(fF, fp, 5.0), 0.55);
    float f3 = fil * fil * fil;
    float gap = smoothstep(-0.55, 0.25, snoise(vec3(2.2 * cos(a.phi), 2.2 * sin(a.phi), 3.5 * a.psi + 9.0)));
    tau += lane * (0.60 + 5.0 * f3) * (0.30 + 0.70 * gap) + laneW * 0.5 * (0.2 + 2.0 * f3) + inArm * 2.5 * f3 * fil;
  }
  // feathers: dust filaments crossing the arm outward from the lane, just upstream of the spurs
  float mF = a.amp * outward(a.s, a, -0.05, 1.0) + a.ampB * outward(a.sB, a, -0.05, 1.0);
  if (mF > 0.02 && combAA > 0.0) {
    float pres = smoothstep(-0.3, 0.4, snoise(vec3(3.0 * cos(phS), 3.0 * sin(phS), 1.2 * a.psi + 7.0)));
    tau += mF * pres * combAA * 2.4 * pow(saturate(0.5 + 0.5 * cos(phase + 1.1)), 10.0);
  }
  // inter-arm flocculent web (partially unwound, domain-warped)
  float F = spiralF(Rs);
  float thW = th - 0.7 * F + 0.5 * a.wn.y;
  vec2 PW = Rs * vec2(cos(thW), sin(thW));
  float web = ridgeL(vec3(PW.x * 1.3, yd * 8.0, PW.y * 1.3) + vec3(0.8 * a.wn.x, 0.0, 0.8 * a.wn.y), octN(1.3 * 2.5, fp, 5.0), 0.55);
  tau += 0.9 * pow(web, 4.0) * smoothstep(0.5 * RB, 1.3 * RB, Rs);
  // nuclear dust spirals feeding the ring / bar lanes
#ifndef NONUC
  if (Rs < 1.35 * RB) {
#else
  if (false) {
#endif
    // two tightly wound, broken lanes + a few flocculent patches (not a dense ridge network)
    float phN = th - 2.0 * log(Rs / RB) + 0.8 * a.wn.y + 0.35 * sin(th + 2.0);
    float sN = wrapD(phN / PI, 1.0);
    float laneN = exp(-sq(sN / 0.075)) + 0.5 * exp(-sq((sN - 0.16) / 0.04));
    float brk = smoothstep(-0.45, 0.35, snoise(vec3(P * 2.6, 1.7)));
    float pn = fbmL(vec3(P.x, yd * 2.0, P.y) * 4.5 + 2.3, octN(4.5, fp, 4.0));
    float nm = (1.0 - smoothstep(0.85 * RB, 1.35 * RB, Rs)) * smoothstep(0.12, 0.35, Rs);
    // only smooth, broken lanes (the patchy pn term made a field of dark specks on the bulge)
    tau += nm * smoothstep(0.18, 0.45, Rs) * (1.5 * laneN * brk * (0.75 + 0.25 * pn) + 0.3 * lane);
  }
  tau *= exp(-Rs / 6.5) * (1.0 - smoothstep(13.0, 19.0, Rs));
  dust = 2.4 * tau * vD;
}

// ------------------------------------------------------------------ analytic bulge + bar
const int NG = 8;
GLine gG[NG];
void setupBulge(vec3 o, vec3 d, float boost) {
  //            sigma_R   q     S0(face-on SB)  T(K)
  const vec4 MGE[6] = vec4[6](
    vec4(0.020, 0.95, 60.0, 6200.0),
    vec4(0.060, 0.90, 22.0, 5700.0),
    vec4(0.150, 0.82,  8.0, 5200.0),
    vec4(0.330, 0.74,  2.8, 4800.0),
    vec4(0.650, 0.66,  0.85, 4550.0),
    vec4(1.200, 0.58,  0.22, 4450.0));
  for (int k = 0; k < 6; k++) {
    vec4 m = MGE[k];
    vec3 sig = vec3(m.x, m.x * m.y, m.x);
    float rho0 = m.z / (sig.y * 2.5066283) * (k < 2 ? boost : 1.0);
    gG[k] = gaussLine(o, d, vec3(0.0), sig, 0.0, rho0, blackbody(m.w));
  }
  // bar (rotates rigidly with the inner disc), aligned with the arm roots at R ~ RB
  float bang = -0.12 * PI - omegaR(0.0) * gT;
  gG[6] = gaussLine(o, d, vec3(0.0), vec3(1.30, 0.15, 0.36), bang, 0.22 / (0.15 * 2.5066283), blackbody(4600.0));
  gG[7] = gaussLine(o, d, vec3(0.0), vec3(0.70, 0.12, 0.26), bang, 0.32 / (0.12 * 2.5066283), blackbody(4800.0));
}
vec3 bulgeTo(float t) {
  vec3 s = vec3(0.0);
  for (int k = 0; k < NG; k++) { float e1 = erfA(gG[k].s * (t - gG[k].tc)); s += gG[k].K * (e1 - gG[k].e); gG[k].e = e1; }
  return s;
}
vec3 bulgeRest() { vec3 s = vec3(0.0); for (int k = 0; k < NG; k++) s += gG[k].K * (1.0 - gG[k].e); return s; }

// ------------------------------------------------------------------ camera rig
struct Rig { vec3 ro; mat3 cam; float fov; };
const float KT[NK]  = float[NK](0.0, 0.6, 1.2, 2.0, 3.0, 4.0, 5.0, 7.0, 10.6);
const float KLD[NK] = float[NK](-1.77, -0.92, 0.05, 1.16, 2.20, 2.78, 3.10, 3.40, 3.68);   // ln distance
const float MLD[NK] = float[NK](1.40, 1.50, 1.55, 1.30, 0.80, 0.45, 0.25, 0.12, 0.075);
const float KEL[NK] = float[NK](32.0, 30.0, 24.0, 15.5, 18.0, 22.5, 26.0, 29.0, 31.5);       // elevation (deg)
const float MEL[NK] = float[NK](-3.0, -6.0, -12.0, -2.0, 3.5, 4.5, 3.0, 1.2, 0.6);
const float KAZ[NK] = float[NK](-40.0, -34.0, -24.0, -10.0, 3.0, 12.0, 18.0, 25.0, 34.0);    // azimuth (deg)
const float MAZ[NK] = float[NK](10.0, 14.0, 17.0, 16.0, 11.0, 7.5, 4.3, 3.0, 2.3);
const float KFV[NK] = float[NK](74.0, 72.0, 66.0, 56.0, 45.0, 38.0, 34.0, 31.5, 29.5);       // vertical fov (deg)
const float MFV[NK] = float[NK](-2.0, -6.0, -10.0, -11.0, -8.5, -5.5, -2.5, -0.9, -0.5);
const float KRL[NK] = float[NK](8.0, 9.0, 11.0, 12.0, 6.0, 0.0, -3.0, -5.0, -7.0);           // roll (deg)
const float MRL[NK] = float[NK](1.0, 2.5, 2.5, -2.0, -6.0, -4.5, -2.0, -1.0, -0.5);

Rig makeRig(float t) {
  Rig r;
#if DBG == 1
  r.ro = vec3(0.0, 44.0, 0.001); r.fov = 34.0; r.cam = cameraBasis(r.ro, vec3(0.0), 0.0); return r;
#elif DBG == 3
  r.ro = vec3(3.5, 12.0, 0.001); r.fov = 34.0; r.cam = cameraBasis(r.ro, vec3(3.5, 0.0, 0.0), 0.0); return r;
#elif DBG == 2
  t = 10.0;
#endif
  float dist = exp(hermite9(t, KT, KLD, MLD));
  float el   = radians(hermite9(t, KT, KEL, MEL));
  float az   = radians(hermite9(t, KT, KAZ, MAZ));
  r.fov      = hermite9(t, KT, KFV, MFV);
  float roll = radians(hermite9(t, KT, KRL, MRL));
  roll += 0.010 * iImpact * sin(57.0 * t);
  r.ro  = dist * vec3(cos(el) * cos(az), sin(el), cos(el) * sin(az));
  mat3 c = cameraBasis(r.ro, vec3(0.0), roll);
  // composition: the galaxy rides high in the frame (title below)
  float off = 0.24 * smootherstep(1.6, 4.6, t) + 0.05 * smoothstep(4.6, 10.6, t);
  float dl = atan(off * tan(radians(r.fov) * 0.5));
  r.cam = mat3(c[0], c[1] * cos(dl) + c[2] * sin(dl), c[2] * cos(dl) - c[1] * sin(dl));
  return r;
}

// ------------------------------------------------------------------ point-source splats
// camera at the sample time (A) and one sub-frame later (B), galaxy frame
vec3 gRoA, gRoB; mat3 gCamA, gCamB; float gTanA, gTanB, gSig; vec2 gPixS;
// PSF weight (1/sr) of a point at sp incl. its motion streak; extra2 = intrinsic angular size^2
float splatW(vec3 sp, float extra2, out float dist) {
  vec3 v = sp - gRoA;
  vec3 c = v * gCamA;
  dist = length(v);
  if (c.z < 1e-4) return 0.0;
  vec2 sa = c.xy / c.z;
  vec3 c2 = (sp - gRoB) * gCamB;
  vec2 sb = c2.z > 1e-4 ? c2.xy / c2.z * (gTanA / gTanB) : sa;
  vec2 m = sb - sa;
  vec2 pa = gPixS - (sa - 0.5 * m);
  float l2 = dot(m, m);
  float h = l2 > 1e-20 ? saturate(dot(pa, m) / l2) : 0.0;
  vec2 dv = pa - m * h;
  float s2 = gSig * gSig + extra2;
  float r2 = dot(dv, dv);
  if (r2 > 16.0 * s2) return 0.0;
  return exp(-r2 / (2.0 * s2)) / (TAU * s2 + 2.5066283 * sqrt(s2 * l2));
}

// ------------------------------------------------------------------ mid-plane point sources
// kind 0: giant HII complexes, 1: young clusters + small HII knots, 2: blue/red supergiants
vec3 pointLayer(vec2 xm, float g, uint seed, int kind) {
  vec2 id = floor(xm / g);
  vec3 acc = vec3(0.0);
  for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
    vec2 c = id + vec2(i, j);
    uvec3 h = pcg3d(uvec3(ivec2(c) + ivec2(32768), seed));
    vec2 sm = (c + 0.15 + 0.7 * vec2(u2f(h.x), u2f(h.y))) * g;     // material frame
    float Rs = max(length(sm), 0.02);
    float env = exp(-max(Rs - 3.0, 0.0) / 4.0) * smoothstep(0.95 * RB, 1.5 * RB, Rs) * (1.0 - smoothstep(13.0, 18.0, Rs));
    float ring = exp(-sq((Rs - 0.55) / 0.07));
    float pmax = kind == 2 ? 0.6 : 0.85;
    float r0 = u2f(h.z);
    if (r0 > pmax * max(env, ring)) continue;
    float th = atan(sm.y, sm.x);
    Arms a = arms(sm, Rs, th);
    // clustering: complexes of clusters (cheap noise in the material frame)
    float cl = smoothstep(-0.25, 0.55, snoise(vec3(sm * 1.9, 7.7 + float(kind))));
    float dens;
    if (kind == 2) dens = 0.85 * armSum(a, 0.30, 0.30, 0.75) * (0.3 + 0.7 * cl);
    else if (kind == 1) dens = armSum(a, 0.25, 0.25, 0.65) * cl;
    else dens = armSum(a, 0.15, 0.15, 0.35) * cl * cl;
    dens = max(dens * env, ring * (kind == 2 ? 0.5 : 0.8));
    if (r0 > pmax * dens) continue;
    // back to the galaxy frame (each source turns with its own ring)
    vec2 sr = rotv(sm, omegaR(Rs) * gT);
    vec3 sp = vec3(sr.x, 0.0, sr.y);
    uint h2 = pcg(h.x ^ (h.z * 7919u) ^ seed);
    float rl = max(u2f(h2), 0.004);
    float r3 = u2f(pcg(h2 ^ 0x5bd1e995u));
    float dist;
    if (kind == 0) {
      float size = mix(0.03, 0.09, r3 * r3);
      float wN = splatW(sp, sq(size / max(length(sp - gRoA), 1e-3)), dist);
      float wC = splatW(sp, sq(0.25 * size / max(dist, 1e-3)), dist);
      float L = 0.0065 * min(pow(rl, -0.9), 40.0);
      acc += (gColHII * wN + gColOB * 0.35 * wC) * (L / (dist * dist + 1e-4));
    } else if (kind == 1) {
      float isH = step(0.75, r3);
      float size = mix(0.008, 0.03, fract(r3 * 7.31));
      float w = splatW(sp, sq(size / max(length(sp - gRoA), 1e-3)), dist);
      float L = 0.0022 * min(pow(rl, -1.0), 120.0);
      acc += mix(gColOB, gColHII * 0.8, isH) * (w * L / (dist * dist + 1e-4));
    } else {
      float w = splatW(sp, 0.0, dist);
      float L = 0.00022 * min(pow(rl, -1.25), 200.0) * (1.0 - smoothstep(9.0, 18.0, dist));
      vec3 col = r3 > 0.93 ? blackbody(3500.0) * 1.2 : mix(gColOB, vec3(1.0), 0.35);
      acc += col * (w * L / (dist * dist + 2e-4));
    }
  }
  return acc;
}

vec3 diskPoints(vec3 pc) {
  float R = length(pc.xz);
  if (R > 18.0) return vec3(0.0);
  vec2 xm = rotv(pc.xz, -omegaR(R) * gT);       // material frame of the crossing ring
  vec3 c = pointLayer(xm, 0.50, 11u, 0);
  c += pointLayer(xm, 0.17, 23u, 1);
  c += pointLayer(xm, 0.12, 37u, 2);
  return c;
}

// ------------------------------------------------------------------ transmittance record (for 3D stars)
const int NTB = 12;
float gTb[NTB];
float gTa, gTw, gTend;
float transAt(float tq) {
  if (tq <= gTa) return 1.0;
  float x = (tq - gTa) / gTw - 0.5;
  if (x >= float(NTB - 1)) return gTend;
  if (x <= 0.0) return mix(1.0, gTb[0], saturate((x + 0.5) * 2.0));
  int i = int(floor(x));
  return mix(gTb[i], gTb[i + 1], x - float(i));
}

// ------------------------------------------------------------------ resolved stars (3D DDA)
float starDens(vec3 p, out float fb) {
  float R = length(p.xz);
  float rb = length(p * vec3(1.0, 1.0 / 0.65, 1.0));
  float bul = 2.0 * exp(-rb / 0.40);
  float dsk = 0.45 * exp(-R / 3.1) * sech2(p.y / 0.22) * (1.0 - smoothstep(12.0, 16.0, R));
  float hal = 0.02 / (1.0 + sq(sq(rb / 2.5)));
  fb = (bul + hal) / max(bul + hal + dsk, 1e-6);
  return bul + dsk + hal;
}

vec3 starDDA(vec3 o, vec3 d, float t0, float t1, float cs, uint seed, float lum, float pscale, int maxN,
             float fade0, float fade1) {
  vec3 col = vec3(0.0);
  if (t1 <= t0) return col;
  vec3 p = (o + d * t0) / cs;
  vec3 cell = floor(p);
  vec3 sd = vec3(d.x >= 0.0 ? 1.0 : -1.0, d.y >= 0.0 ? 1.0 : -1.0, d.z >= 0.0 ? 1.0 : -1.0);
  vec3 inv = 1.0 / max(abs(d), vec3(1e-6));
  vec3 tMax = (sd * (cell - p) + sd * 0.5 + 0.5) * inv;
  float tl = (t1 - t0) / cs;
  for (int i = 0; i < maxN; i++) {
    uvec3 h = pcg3d(uvec3(ivec3(cell) + ivec3(1 << 20)) ^ uvec3(seed, seed * 3u, seed * 7u));
    vec3 sp = (cell + 0.2 + 0.6 * vec3(u2f(h.x), u2f(h.y), u2f(h.z))) * cs;
    uint h2 = pcg(h.x ^ (h.y >> 3u) ^ (h.z << 5u) ^ 0x9E3779B9u);
    float fb;
    float pr = starDens(sp, fb) * pscale;
    if (u2f(h2) < pr) {
      float dist;
      float w = splatW(sp, 0.0, dist);
      if (w > 0.0) {
        // fade when the PSF (+streak) would spill out of the cell's margin (DDA only visits pierced cells)
        float spill = 4.0 * gSig * dist / (0.2 * cs);
        float fade = (1.0 - smoothstep(0.5, 1.0, spill)) * (1.0 - smoothstep(fade0, fade1, dist)) * smoothstep(0.02, 0.06, dist);
        uint h3 = pcg(h2);
        float L = lum * min(pow(max(u2f(h3), 0.002), -1.25), 400.0);
        float tr = u2f(pcg(h3));
        float T = mix(mix(7500.0, 22000.0, tr * tr), mix(3300.0, 5600.0, tr), fb);
        if (fb < 0.5 && tr > 0.93) T = 3500.0;
        col += mix(vec3(1.0), blackbody(T), 0.85) * (L * w * fade * transAt(dot(sp - o, d)) / (dist * dist + 1e-4));
      }
    }
    if (tMax.x < tMax.y) {
      if (tMax.x < tMax.z) { if (tMax.x > tl) break; cell.x += sd.x; tMax.x += inv.x; }
      else                 { if (tMax.z > tl) break; cell.z += sd.z; tMax.z += inv.z; }
    } else {
      if (tMax.y < tMax.z) { if (tMax.y > tl) break; cell.y += sd.y; tMax.y += inv.y; }
      else                 { if (tMax.z > tl) break; cell.z += sd.z; tMax.z += inv.z; }
    }
  }
  return col;
}

// ------------------------------------------------------------------ globular clusters (galaxy frame)
vec3 globulars(vec3 o, vec3 d) {
  vec3 col = vec3(0.0);
  for (int i = 0; i < 36; i++) {
    vec3 h = hash33(vec3(float(i), 7.0, 191.0));
    vec3 h2 = hash33(vec3(float(i), 13.0, 57.0));
    float r = 2.4 + 11.0 * pow(h.x, 1.3);
    float ct = h.y * 2.0 - 1.0, ph = TAU * h.z;
    vec3 gp = r * vec3(sqrt(1.0 - ct * ct) * cos(ph), ct * 0.8, sqrt(1.0 - ct * ct) * sin(ph));
    float dist;
    float rc = mix(0.004, 0.010, h2.x);
    float w = splatW(gp, sq(rc / max(length(gp - gRoA), 1e-3)), dist);
    col += blackbody(mix(4400.0, 5600.0, h2.z)) * (mix(0.4, 1.0, h2.y) * 0.008 * w * transAt(dot(gp - o, d)) / (dist * dist + 0.3));
  }
  return col;
}

// ------------------------------------------------------------------ satellites (galaxy frame)
vec3 satellites(vec3 ro, vec3 rd) {
  vec3 col = vec3(0.0);
  // compact dwarf elliptical (M32-like): smooth, gold, Sersic-ish via 3 gaussians
  {
    vec3 c = vec3(-13.0, 6.5, 15.0);
    for (int k = 0; k < 3; k++) {
      float s = 0.06 * pow(2.8, float(k));
      float S0 = 0.55 * pow(0.22, float(k));
      GLine g = gaussLine(ro, rd, c, vec3(s, s * 0.75, s * 0.85), 0.6, S0 / (s * 0.75 * 2.5066), blackbody(4900.0 - 300.0 * float(k)));
      col += g.K * (1.0 - g.e);
    }
  }
  // faint dwarf spheroidal / dIrr further out: diffuse, slightly blue, low surface brightness
  {
    vec3 c = vec3(21.0, 11.0, -9.0);
    GLine g = gaussLine(ro, rd, c, vec3(0.9, 0.5, 0.6), 0.4, 0.010 / 0.5, mix(blackbody(6800.0), vec3(0.75, 0.85, 1.15), 0.3));
    col += g.K * (1.0 - g.e);
    for (int k = 0; k < 8; k++) {
      vec3 h = hash33(vec3(float(k), 3.0, 77.0));
      vec3 off = (h - 0.5) * vec3(1.6, 0.7, 1.0);
      float s = mix(0.03, 0.10, h.y * h.y);
      vec3 cc = k < 2 ? gColHII : mix(gColYoung, vec3(1.0), 0.4);
      GLine q = gaussLine(ro, rd, c + off, vec3(s), 0.0, (k < 2 ? 0.05 : 0.04) * (0.4 + h.z) / (s * 2.5066), cc);
      col += q.K * (1.0 - q.e);
    }
  }
  return col;
}

// ------------------------------------------------------------------ distant galaxies (at infinity)
vec3 bgGalaxies(vec3 rd, float pixA) {
  vec3 a = abs(rd);
  int face; vec2 uv;
  if (a.x >= a.y && a.x >= a.z)  { face = rd.x > 0.0 ? 0 : 1; uv = rd.yz / a.x; }
  else if (a.y >= a.z)           { face = rd.y > 0.0 ? 2 : 3; uv = rd.xz / a.y; }
  else                           { face = rd.z > 0.0 ? 4 : 5; uv = rd.xy / a.z; }
  const float N = 48.0;
  vec2 id = floor((uv * 0.5 + 0.5) * N);
  float sp2 = sq(0.62 * pixA);
  vec3 col = vec3(0.0);
  for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
    vec2 c = id + vec2(i, j);
    if (c.x < 0.0 || c.y < 0.0 || c.x >= N || c.y >= N) continue;
    uvec3 h = pcg3d(uvec3(uint(c.x), uint(c.y), uint(face) + 977u));
    if (u2f(h.x) > 0.30) continue;
    vec2 spp = (c + 0.2 + 0.6 * vec2(u2f(h.y), u2f(h.z))) / N * 2.0 - 1.0;
    vec3 sd = _faceDir(face, spp);
    vec3 e1 = normalize(cross(sd, abs(sd.y) < 0.9 ? vec3(0, 1, 0) : vec3(1, 0, 0)));
    vec3 e2 = cross(sd, e1);
    vec3 dv = rd - sd;
    vec2 q = vec2(dot(dv, e1), dot(dv, e2));
    uvec3 g = pcg3d(h ^ uvec3(0x51ED27u, 0x2C1B3Cu, 0x9E37u));
    q = rot2(TAU * u2f(g.x)) * q;
    uint g2 = pcg(g.x ^ g.z);
    float typ = u2f(g2);
    float size = 0.0003 + 0.0016 * pow(u2f(g.y), 4.0);                // radians (scale length)
    float ax = typ < 0.35 ? mix(0.55, 1.0, u2f(g.z)) : mix(0.12, 1.0, u2f(g.z));
    float sx2 = size * size + sp2, sy2 = sq(size * ax) + sp2;
    float rr = q.x * q.x / sx2 + q.y * q.y / sy2;
    if (rr > 60.0) continue;
    float flux = (1.2e-7 * pow(u2f(pcg(g2)), 2.5) + 1.0e-8) * (size / 0.0006);
    vec3 cE = blackbody(4200.0), cS = vec3(0.72, 0.84, 1.15);
    vec3 cc;
    float prof;
    if (typ < 0.35) {          // elliptical: de Vaucouleurs-like core + halo
      float r = sqrt(rr);
      prof = exp(-2.6 * pow(r, 0.5)) * 6.0;
      cc = cE;
    } else {                   // disc galaxy: exponential disc + small bulge
      float r = sqrt(rr);
      prof = exp(-1.6 * r) + 1.4 * exp(-rr * 6.0);
      cc = mix(cS, cE, exp(-rr * 4.0));
      if (ax < 0.3) prof *= 1.0 - 0.6 * exp(-sq(q.y / max(sqrt(sy2) * 0.35, 1e-7))) * smoothstep(0.1, 0.5, abs(q.x) / sqrt(sx2));
    }
    col += cc * flux * prof / (TAU * sqrt(sx2 * sy2));
  }
  return col;
}

// =====================================================================================
vec4 renderScene(vec2 fc) {
  gT = iTime;
  float hsub = (0.5 / 60.0) / float(max(iSamples, 1));      // one sub-frame of the 180° shutter
  Rig rg  = makeRig(gT);
  Rig rg2 = makeRig(gT + hsub);
  vec3 rd = cameraRay(fc, rg.cam, rg.fov);
  vec3 o = rg.ro, d = rd;
  float pixA = pixelAngle(rg.fov);

  gColOld   = blackbody(5000.0);
  gColYoung = vec3(0.50, 0.76, 1.38);
  gColHII   = vec3(1.0, 0.30, 0.48);
  gColOB    = mix(blackbody(16000.0), vec3(0.72, 0.85, 1.25), 0.3);

  gRoA = o; gRoB = rg2.ro;
  gCamA = rg.cam; gCamB = rg2.cam;
  gTanA = tan(radians(rg.fov) * 0.5); gTanB = tan(radians(rg2.fov) * 0.5);
  gPixS = (2.0 * fc - iResolution) / iResolution.y * gTanA;
  gSig  = 0.62 * pixA;

  setupBulge(o, d, 1.0 + 1.0 * iImpact);

  vec3 L = vec3(0.0), T = vec3(1.0);
  vec2 tb = slabCyl(o, d, 1.3, 22.0);
  float tA = max(tb.x, 0.0), tB = tb.y;
  gTa = tA; gTw = max(tB - tA, 1e-3) / float(NTB); gTend = 1.0;

  if (tB > tA) {
    L += bulgeTo(tA);
    float jit = ignoise(fc);
    float tt = tA;
    int nb = 0;
    bool crossed = false;
    float aniso = inversesqrt(max(abs(d.y), 0.2));
    for (int i = 0; i < 160; i++) {
      float y0 = o.y + d.y * tt;
      float dt = clamp(STEPK * (abs(y0) + 0.03) / max(abs(d.y), 0.015), 0.006 + STEPMIN * tt, 0.05 + 0.05 * tt);
      dt = min(dt, tB - tt);
      float ts = tt + dt * jit;
      vec3 em; float dust;
      medium(o + d * ts, pixA * ts * aniso, em, dust);
      vec3 tau = KEXT * (dust * dt);
      vec3 att = exp(-tau);
      vec3 w = dust * dt > 1e-4 ? (1.0 - att) / (KEXT * dust) : vec3(dt);
      float t1 = tt + dt;
      vec3 bs = bulgeTo(t1);
      L += T * (em * w + bs * sqrt(att));
      float y1 = o.y + d.y * t1;
      if (!crossed && y0 * y1 <= 0.0 && abs(d.y) > 1e-5) {
        crossed = true;
        float tCross = -o.y / d.y;
        vec3 Tm = T * exp(-tau * saturate((tCross - tt) / dt));
#ifndef NOSTARS
        L += Tm * diskPoints(o + d * tCross);
#endif
      }
      T *= att;
      tt = t1;
      while (nb < NTB && gTa + (float(nb) + 0.5) * gTw < tt) { gTb[nb] = T.g; nb++; }
      if (tt >= tB - 1e-5 || max3(T) < 0.002) break;
    }
    for (int k = nb; k < NTB; k++) gTb[k] = T.g;
    gTend = T.g;
    L += T * bulgeRest();
  } else {
    L += bulgeRest();
    for (int k = 0; k < NTB; k++) gTb[k] = 1.0;
  }

#ifdef NOSTARS
  return vec4(L, 1.0);
#endif
  // ---------------- resolved stars
  L += starDDA(o, d, 0.02, 1.4, 0.045, 101u, 2.2e-7, 0.9, 44, 0.8, 1.4);
  vec2 sb = slabCyl(o, d, 1.3, 13.0);
  L += starDDA(o, d, max(sb.x, 0.0), sb.y, 0.22, 202u, 2.5e-6, 0.25, 48, 5.0, 12.0);
  L += globulars(o, d);

  // ---------------- satellites + background
  L += satellites(o, d);
  vec3 bg = starfield(rd, pixA, 0.07, 0.18) + bgGalaxies(rd, pixA);
  L += bg * T;
  // eye/iris adaptation out of the white flash: the core is ~6 mean radiance at 0.7 s -> pure white for
  // 0.4 s; open the iris over 0.55-2.2 s so the bulge structure reads right after the hit
  L *= mix(0.32, 1.0, smoothstep(0.55, 2.2, gT));
  return vec4(L, 1.0);
}
