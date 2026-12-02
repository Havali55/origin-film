// =====================================================================================
//  ORIGIN - shot "world" - FIRST LIGHT
//  Orbital sunrise over a living ocean world.  Units: kilometres, planet centred at the origin.
//  The camera sits on +y of a local frame looking toward +z (the sun's azimuth); orbital motion
//  rotates the planet-fixed lookup frame (gM), which keeps float precision high everywhere.
//
//  Light transport
//    atmosphere : Rayleigh + boundary-layer aerosol + background haze single scattering, ozone,
//                 analytic Chapman (erfcx) optical depths for view & sun paths incl. the planet's
//                 shadow (twilight layering), refraction-flattened sun, diffraction starburst
//    clouds     : 2.5D cloud deck (heightfield march + bisection): cyclone with eye and spiral
//                 bands, fronts, closed/open-cell stratocumulus, trade cumulus; optical-thickness
//                 albedo, heightfield self-shadowing, cast shadows on the sea
//    ocean      : Cox-Munk microfacet glint (Beckmann + Smith + Fresnel) on a spatially varying
//                 wind field (slicks, internal waves, swell tilt), deep-water body colour, sky reflection
//    night      : thin OI airglow layer, aurora curtains, lightning inside storm cells, starfield
// =====================================================================================
#include "world_lib.glsl"
#ifndef WORLD_DEBUG
#define WORLD_DEBUG 0
#endif

#ifndef SPK_GAIN
#define SPK_GAIN 10.0
#endif
#ifndef SPK_FALL
#define SPK_FALL 3.2
#endif
#ifndef FAIR_LO
#define FAIR_LO -0.32
#endif
#ifndef LAND_BIAS
#define LAND_BIAS 0.78
#endif
#ifndef CLOUD_BIAS
#define CLOUD_BIAS 0.55
#endif
const float SUN_E = 5.0;                  // solar irradiance (scene units)
const float SUN_L = 3000.0;               // sun disc radiance (before atmospheric extinction)
const float CB    = 0.7;                  // cloud base (km)
const float CT    = 14.5;                 // highest cloud tops (km)
const float CLOW  = 1.6;                  // reference altitude of the low (fair-weather) cloud fields

// ---------------------------------------------------------------- shot timeline (local seconds)
// 0.6 cut-in | 3.1 sun crests the limb (impact) | 4.1-8.4 title | 8.6-10.6 riser + dive | 10.6 cut
float sunDelta(float t)     { return -3.25 + 1.10 * t + 5.6 * rampInt(t, 3.4, 8.2); }   // deg, sun centre above the geometric limb
float camAlt(float t)       { return 560.0 - 10.0 * t - 70.0 * rampInt(t, 7.5, 11.0); }
float camFov(float t)       { return 32.0 - 2.0 * smoothstep(3.0, 8.0, t) - 5.0 * smootherstep(8.4, 11.4, t); }
float orbitPhi(float t)     { return 0.45 * t + 1.1 * rampInt(t, 7.0, 10.6); }       // deg of ground travel
float pitchScript(float t)  { return 0.35 - 6.5 * smootherstep(4.2, 9.0, t); }      // deg, frame centre vs limb
float glintTrack(float t)   { return smootherstep(7.4, 9.6, t); }
float exposureGain(float t) { return mix(3.0, 1.0, smootherstep(3.15, 5.4, t)); }   // lagging auto-exposure

mat3 planetM(float t) {                   // local frame -> planet-fixed frame
  const float lat = 0.80;
  vec3 up = vec3(cos(lat), sin(lat), 0.0);
  vec3 north = vec3(-sin(lat), cos(lat), 0.0);
  return mat3(north, up, vec3(0.0, 0.0, -1.0)) * rotX(radians(orbitPhi(t)));
}
// planet-fixed unit vector of the ground point that, at time t, lies aFwd deg ahead of the nadir and bLeft deg left
vec3 groundAt(float t, float aFwd, float bLeft) {
  float a = radians(aFwd), b = radians(bLeft);
  return planetM(t) * vec3(sin(b), cos(b) * cos(a), cos(b) * sin(a));
}

// ---------------------------------------------------------------- per-pixel globals
mat3  gM;                 // local -> planet
vec3  gSd;                // sun direction (local)
vec3  gW;                 // low-frequency weather warp at the pixel
vec3  gCyc, gCE1, gCE2;   // cyclone centre + tangent frame (planet-fixed)
vec3  gSC0, gSC1, gSC2;   // thunderstorm cells (planet-fixed)
float gT;

float octFor(float freq, float fp) { return clamp(log2(RP / (freq * 3.0 * fp)) + 1.0, 0.0, 9.0); }

// ---------------------------------------------------------------- weather
vec3 weatherWarp(vec3 q) {
  vec3 p = q * 1.7;
  return vec3(fbmL(p + vec3(3.3, 1.1, 7.7), 2.0), fbmL(p + vec3(5.1, 8.8, 2.2), 2.0), fbmL(p + vec3(9.4, 4.4, 6.1), 2.0));
}
// synoptic cloud potential (> 0 = cloud) + convective factor; qs = cyclone-swirled coordinates
float cloudPot(vec3 q, out vec3 qs, out float storm) {
  vec3 dq = q - gCyc;
  float dc = length(dq);
  float ang = 5.5 * exp(-dc / 0.028) + 2.0 * exp(-dc / 0.09);     // differential rotation -> spiral
  qs = rotAround(q, gCyc, ang);
  vec3 w = gW;
  float sys = fbmL(qs * 2.3 + w * 0.8, 3.0);
  float fr = 1.0 - abs(snoise(qs * 1.2 + w * 1.3 + vec3(4.0, 1.0, 2.0)));
  fr = fr * fr * fr; fr *= fr;                                     // narrow frontal bands
  float meso = fbmL(qs * 9.0 + w * 2.0 + vec3(sys), 2.0);
  float pot = 0.9 * sys + 0.62 * fr + 0.42 * meso - CLOUD_BIAS;
  // cyclone: central dense overcast, log-spiral rain bands, eye
  float x = dot(dq, gCE1), y = dot(dq, gCE2);
  float th = atan(y, x + 1e-7);
  float arms = 0.5 + 0.5 * sin(2.0 * th + 5.0 * log(dc + 0.004) + 5.0 * meso + 2.5 * sys);
  float env = exp(-dc / 0.06);
  float cdo = smoothstep(0.035, 0.008, dc);
  float cyc = 0.9 * cdo + env * (arms * arms * 0.95 - 0.12) + 0.35 * meso * env;
  pot = mix(pot, cyc, smoothstep(0.17, 0.06, dc));
  pot -= 1.6 * exp(-sq(dc / 0.0042));
  storm = saturate(smoothstep(0.1, 0.5, 0.9 * fr + 0.5 * meso) + 0.95 * exp(-dc / 0.03));
  float sc = exp(-sq(length(q - gSC0) / 0.010)) + exp(-sq(length(q - gSC1) / 0.012)) + exp(-sq(length(q - gSC2) / 0.009));
  pot += 0.75 * sc;
  storm = max(storm, saturate(1.2 * sc));
  return pot;
}
float topH(float c, float storm) {
  float th = smoothstep(0.0, 0.5, c);
  return CB + th * (0.7 + 2.0 * th + 10.0 * storm * th * th);
}
// conservative (dilated) top altitude used by the march
float cloudTopBound(vec3 q) {
  vec3 qs; float storm;
  float c = cloudPot(q, qs, storm);
  return topH(c + 0.14, storm) + 0.5 * storm;
}
// fair-weather boundary-layer clouds: trade cumulus / closed & open-cell stratocumulus
// returns (alpha, top altitude, optical thickness)
vec3 fairField(vec3 q, vec3 qs, float c, float fp) {
  float zone = smoothstep(FAIR_LO, FAIR_LO + 0.3, c) * (1.0 - smoothstep(0.05, 0.3, c));
  if (zone <= 0.001) return vec3(0.0, CB, 0.0);
  float cov = smoothstep(FAIR_LO, 0.1, c);
  float reg = snoise(q * 4.0 + 20.0);                     // regime: stratocumulus decks vs trade cumulus
  float a = 0.0, h = 0.0;
  // trade cumulus (popcorn, ~4 km)
  float fc = 900.0;
  float lodA = 1.0 - smoothstep(0.12, 0.4, fp * fc / RP);
  float thr = mix(0.5, -0.3, cov);
  float cu = cov * 0.75;
  float hc = 0.5;
  if (lodA > 0.0) {
    float n = 0.66 * snoise(qs * fc + gW * 20.0) + 0.34 * snoise(qs * fc * 2.27 + 3.0);
    float puff = smoothstep(thr, thr + 0.16, n);
    cu = mix(cu, puff, lodA);
    hc = mix(hc, saturate((n - thr) * 2.2), lodA);
  }
  a = cu; h = 0.6 + 1.6 * hc * cu;
  // stratocumulus cells (~18 km)
  float wsc = smoothstep(0.1, 0.45, reg);
  if (wsc > 0.0) {
    float lodS = 1.0 - smoothstep(0.15, 0.45, fp * 230.0 / RP);
    float sc = 0.85 * cov;
    if (lodS > 0.0) {
      vec2 F = cells3(qs * 230.0 + gW * 6.0 + 0.3 * snoise(qs * 700.0));
      float edge = F.y - F.x;
      float closed = smoothstep(0.02, 0.2, edge) * (0.75 + 0.25 * smoothstep(0.9, 0.2, F.x));
      float open = 1.0 - smoothstep(0.04, 0.24, edge);
      sc = mix(sc, mix(open, closed, smoothstep(0.35, 0.75, cov)) * smoothstep(0.0, 0.3, cov), lodS);
    }
    a = mix(a, sc, wsc);
    h = mix(h, 0.9 + 0.6 * sc, wsc);
  }
  a *= zone;
  return vec3(a, CB + h, (3.0 + 12.0 * a) * a);
}
// full detail: x = opacity, y = top altitude (km), z = optical thickness, w = storm factor
vec4 cloudFine(vec3 q, float fp) {
  vec3 qs; float storm;
  float c = cloudPot(q, qs, storm);
  float det = fbmL(qs * 46.0 + gW * 4.0, octFor(46.0, fp));
  c += 0.32 * det;
  float alpha = smoothstep(0.0, 0.28, c);
  float top = topH(c, storm);
  float bil = fbmB(qs * 160.0 + gW * 8.0, octFor(160.0, fp));
  top += (0.3 + 2.0 * storm) * (bil - 0.45) * alpha;
  float tau = alpha * (8.0 + 70.0 * smoothstep(0.0, 0.6, c));
  vec3 ff = fairField(q, qs, c, fp);
  if (ff.x > alpha) { alpha = max(alpha, ff.x); tau = max(tau, ff.z); }
  top = max(top, ff.y);
  return vec4(alpha, top, tau, storm);
}

// ---------------------------------------------------------------- planet surface
float terrain(vec3 q, float fp) {
  float cont = fbmL(q * 1.6 + gW * 1.1, 3.0);
  float det = fbmL(q * 9.0 + gW * 2.0, octFor(9.0, fp));
  float arc = 1.0 - abs(snoise(q * 3.1 + gW * 1.4 + 7.0));
  arc = pow(arc, 14.0) * smoothstep(0.0, 0.35, fbmL(q * 7.0 + 3.0, 2.0));
  return cont * 0.9 + det * 0.32 + arc * 0.55 * (0.5 + det) - LAND_BIAS;
}
// wind speed (m/s) controlling the sea-surface slope variance: slicks, internal waves, gust fronts
float windField(vec3 q, float fp) {
  float U = 6.5 + 5.0 * fbmL(q * 16.0 + gW * 2.5, 3.0);
  float lodS = 1.0 - smoothstep(0.25, 0.7, fp * 120.0 / RP);
  if (lodS > 0.0) {
    vec3 p = q * 120.0 + gW * 8.0;
    float sl = 1.0 - abs(snoise(p + 2.0 * vec3(snoise(p * 0.31), snoise(p * 0.31 + 7.0), 0.0)));
    U *= 1.0 - 0.35 * lodS * pow(sl, 9.0);                                 // calm surfactant slicks
  }
  float lodW = 1.0 - smoothstep(0.25, 0.7, fp * 1400.0 / RP);
  if (lodW > 0.0) {
    float u = dot(q, normalize(vec3(0.3, 0.2, 1.0))) * 1400.0 + 25.0 * snoise(q * 22.0);
    float env = smoothstep(0.1, 0.5, fbmL(q * 30.0 + 5.0, 2.0));
    U *= 1.0 - 0.32 * lodW * env * (0.5 + 0.5 * sin(u));                   // internal-wave packets
  }
  return max(U, 0.6);
}

// ---------------------------------------------------------------- lighting helpers
vec3 skyIrr(float mu) {                     // diffuse skylight on a horizontal surface (approx.)
  float s = smoothstep(-0.12, 0.35, mu);
  vec3 tint = mix(vec3(0.16, 0.10, 0.20), vec3(0.055, 0.095, 0.19), smoothstep(-0.05, 0.25, mu));
  return SUN_E * tint * s * s;
}
// cloud shadow on the surface: sample the deck where the sun ray crosses it
float groundShadow(vec3 pg, float jit, float fp) {
  float od = 0.0;
  float cLow = -1.0;
  vec3 qLow = vec3(0.0), qsLow = vec3(0.0);
  for (int k = 0; k < 4; k++) {
    float hk = CB + (CT - CB) * pow((float(k) + jit) / 4.0, 1.7);
    float d = sphere(pg, gSd, RP + hk).y;
    vec3 ps = pg + gSd * d;
    vec3 q = gM * normalize(ps);
    vec3 qs; float storm;
    float c = cloudPot(q, qs, storm);
    if (k == 0) { cLow = c; qLow = q; qsLow = qs; }
    float top = topH(c + 0.05, storm);
    od += smoothstep(-0.05, 0.25, c) * smoothstep(hk - 0.8, hk + 0.8, top) * 1.6;
  }
  vec3 ff = fairField(qLow, qsLow, cLow, max(fp, 0.5));
  od += ff.x * min(ff.z, 6.0) * 0.45;
  return exp(-od);
}

// ---------------------------------------------------------------- night: lightning
const int NLT = 9;
const vec4 LTN[NLT] = vec4[NLT](        // (local time, deg ahead, deg left, intensity), positions frozen at t = 2
  vec4(0.95, 17.6, 8.3, 0.55), vec4(1.225, 13.1, -6.2, 1.0), vec4(1.55, 11.0, 3.2, 0.6),
  vec4(1.85, 17.3, 7.7, 0.85), vec4(2.15, 12.8, -5.7, 0.5), vec4(2.475, 11.2, 2.8, 1.0),
  vec4(2.72, 13.3, -6.4, 0.45), vec4(2.96, 17.8, 8.1, 0.6), vec4(3.35, 10.8, 3.1, 0.4));
float flashProfile(float tau) {
  if (tau < 0.0 || tau > 0.6) return 0.0;
  float f = exp(-tau / 0.05);
  f += 0.65 * step(0.105, tau) * exp(-(tau - 0.105) / 0.04);
  f += 0.40 * step(0.24, tau) * exp(-(tau - 0.24) / 0.06);
  return f;
}
// lightning light leaving the cloud tops at q (planet unit vector); dens = cloud opacity
vec3 lightning(vec3 q, float dens) {
  float L = 0.0;
  for (int i = 0; i < NLT; i++) {
    float fl = flashProfile(gT - LTN[i].x);
    if (fl <= 0.0) continue;
    vec3 qi = groundAt(2.0, LTN[i].y, LTN[i].z);
    float d = length(q - qi) * RP;
    L += LTN[i].w * fl * (exp(-sq(d / 9.0)) + 0.2 * exp(-d / 26.0));
  }
  return L * vec3(0.80, 0.86, 1.0) * 1.6 * (0.2 + 0.8 * dens);
}
bool flashNear(vec3 q) {
  for (int i = 0; i < NLT; i++) {
    if (gT - LTN[i].x < 0.0 || gT - LTN[i].x > 0.6) continue;
    if (length(q - groundAt(2.0, LTN[i].y, LTN[i].z)) * RP < 140.0) return true;
  }
  return false;
}

// ---------------------------------------------------------------- night: airglow (OI 557.7 nm layer)
vec3 airglow(vec3 ro, vec3 rd, float tMax, float jit) {
  const float H0 = 95.0, S = 2.6;
  vec2 o = sphere(ro, rd, RP + H0 + 4.0 * S);
  if (o.y <= 0.0) return vec3(0.0);
  vec2 inr = sphere(ro, rd, RP + H0 - 4.0 * S);
  float acc = 0.0;
  for (int seg = 0; seg < 2; seg++) {
    float a, b;
    if (inr.x > 0.0) { a = seg == 0 ? o.x : inr.y; b = seg == 0 ? inr.x : o.y; }
    else { if (seg == 1) break; a = o.x; b = o.y; }
    a = max(a, 0.0);
    b = min(b, tMax);
    if (b <= a) continue;
    const int NS = 8;
    float dt = (b - a) / float(NS);
    for (int i = 0; i < NS; i++) {
      vec3 p = ro + rd * (a + (float(i) + jit) * dt);
      float r = length(p);
      vec3 q = gM * (p / r);
      float wv = 1.0 + 0.3 * snoise(q * vec3(140.0, 60.0, 140.0)) + 0.25 * snoise(q * 9.0);
      acc += exp(-0.5 * sq((r - RP - H0) / S)) * wv * dt;
    }
  }
  return acc * vec3(0.30, 1.0, 0.42) * 1.6e-5;
}

// ---------------------------------------------------------------- night: aurora (northern oval, screen left)
vec3 aurora(vec3 ro, vec3 rd, float tMax, float jit) {
  const float HB = 100.0, HT = 330.0;
  vec2 o = sphere(ro, rd, RP + HT);
  if (o.y <= 0.0) return vec3(0.0);
  vec3 M = normalize(groundAt(1.5, 40.0, 52.0));          // geomagnetic pole (planet-fixed)
  const float RHO = 0.33;                                  // oval angular radius (rad)
  vec2 inr = sphere(ro, rd, RP + HB);
  vec3 acc = vec3(0.0);
  for (int seg = 0; seg < 2; seg++) {
    float a, b;
    if (inr.x > 0.0) { a = seg == 0 ? o.x : inr.y; b = seg == 0 ? inr.x : o.y; }
    else { if (seg == 1) break; a = o.x; b = o.y; }
    a = max(a, 0.0);
    b = min(b, tMax);
    if (b <= a) continue;
    // cheap reject: angular distance to the oval at 5 points along the chord
    float dmin = 1e9, dmax = -1e9;
    for (int k = 0; k < 5; k++) {
      vec3 p = ro + rd * mix(a, b, float(k) / 4.0);
      float dd = acos(clamp(dot(gM * normalize(p), M), -1.0, 1.0)) - RHO;
      dmin = min(dmin, dd); dmax = max(dmax, dd);
    }
    if (dmin > 0.05 || dmax < -0.05) continue;
    const int NS = 28;
    float dt = (b - a) / float(NS);
    for (int i = 0; i < NS; i++) {
      vec3 p = ro + rd * (a + (float(i) + jit) * dt);
      float r = length(p);
      float h = r - RP;
      vec3 q = gM * (p / r);
      float ang = acos(clamp(dot(q, M), -1.0, 1.0));
      vec3 tq = normalize(cross(M, q) + 1e-6);             // along-oval direction
      float along = dot(q, normalize(cross(M, vec3(0.0, 0.0, 1.0)))) * 0.5 + atan(dot(q, tq), 1.0) * 0.0;
      float fold = 0.010 * snoise(q * 22.0 + vec3(0.0, 0.0, gT * 0.06)) + 0.004 * snoise(q * 70.0 + 3.0);
      float dd = ang - RHO - fold;
      float cur = exp(-sq(dd / 0.0022)) + 0.55 * exp(-sq((dd - 0.016) / 0.003)) + 0.3 * exp(-sq((dd + 0.03) / 0.005));
      if (cur < 1e-3) continue;
      float rays = 0.55 + 0.45 * snoise(q * 900.0 + vec3(0.0, gT * 0.3, 0.0)) * 0.5 + 0.25 * snoise(q * 260.0);
      float hb = HB + 6.0 * snoise(q * 40.0);
      float bot = smoothstep(hb - 2.0, hb + 3.0, h);
      float grn = bot * exp(-max(h - hb, 0.0) / 32.0);
      float red = smoothstep(150.0, 210.0, h) * exp(-max(h - 210.0, 0.0) / 60.0);
      acc += cur * max(rays, 0.0) * (grn * vec3(0.12, 1.0, 0.32) + red * vec3(0.55, 0.08, 0.22) * 0.25) * dt;
    }
  }
  return acc * 3.0e-4;
}

// ---------------------------------------------------------------- atmosphere integration
// single scattering along [t0,t1], samples clustered around tf (lowest point); split at tSplit
void integrateAtm(vec3 ro, vec3 rd, float t0, float t1, float tf, float tSplit, int N, float jit,
                  out vec3 Lnear, out vec3 Lfar) {
  Lnear = vec3(0.0); Lfar = vec3(0.0);
  if (t1 <= t0) return;
  tf = clamp(tf, t0, t1);
  float La = tf - t0, Lb = t1 - tf;
  int NA = int(float(N) * La / (La + Lb) + 0.5);
  if (La > 1e-3) NA = max(NA, 1);
  if (Lb > 1e-3) NA = min(NA, N - 1);
  int NB = N - NA;
  float nu = dot(rd, gSd);
  float pR = phaseR(nu), pM = phaseM(nu), pH = 0.7 * phaseHG(nu, 0.72) + 0.3 * phaseHG(nu, 0.96);
  for (int i = 0; i < N; i++) {
    float t, w;
    if (i < NA) {
      float v = (float(NA - 1 - i) + jit) / float(NA);
      t = tf - La * v * v; w = 2.0 * La * v / float(NA);
    } else {
      float v = (float(i - NA) + jit) / float(NB);
      t = tf + Lb * v * v; w = 2.0 * Lb * v / float(NB);
    }
    vec3 p = ro + rd * t;
    float r = length(p);
    vec3 up = p / r;
    float h = max(r - RP, 0.0);
    vec3 Ts = transAtm(r, dot(up, gSd));
    vec3 Tv = transAtm(r, -dot(up, rd));
    vec3 s = Tv * Ts * (BR * (exp(-h / HR) * pR) + BMS * (exp(-h / HM) * pM) + BHS * (exp(-h / HH) * pH)) * w;
    if (t < tSplit) Lnear += s; else Lfar += s;
  }
  Lnear *= SUN_E * SUN_COL;
  Lfar  *= SUN_E * SUN_COL;
}
vec3 viewTrans(vec3 ro, vec3 rd, float t) {
  vec3 p = ro + rd * t;
  float r = length(p);
  return transAtm(r, -dot(p / r, rd));
}

// ---------------------------------------------------------------- cloud deck march
float marchClouds(vec3 ro, vec3 rd, float t0, float t1, float jit) {
  float len = t1 - t0;
  int N = int(clamp(len / 6.0, 5.0, 18.0));
  float dt = len / float(N);
  float tPrev = t0;
  for (int i = 0; i < 18; i++) {
    if (i >= N) break;
    float tt = t0 + (float(i) + jit) * dt;
    vec3 p = ro + rd * tt;
    float r = length(p);
    if (r - RP < cloudTopBound(gM * (p / r))) {
      float a = tPrev, b = tt;
      for (int k = 0; k < 5; k++) {
        float m = 0.5 * (a + b);
        vec3 pm = ro + rd * m;
        float rm = length(pm);
        if (rm - RP < cloudTopBound(gM * (pm / rm))) b = m; else a = m;
      }
      return b;
    }
    tPrev = tt;
  }
  return -1.0;
}

// ---------------------------------------------------------------- surface shading
vec3 shadeSurface(vec3 pg, vec3 rd, float tg, float pa, float jit) {
  vec3 ng = pg / RP;
  float mus = dot(ng, gSd);
  if (mus < -0.12) return vec3(0.0);
  vec3 q = gM * ng;
  vec3 v = -rd;
  float nv = max(dot(ng, v), 1e-3);
  float fp = tg * pa / sqrt(max(nv, 0.03));
  float sh = groundShadow(pg, jit, fp);
  vec3 Esun = SUN_E * SUN_COL * transAtm(RP + 0.02, mus) * sh;
  vec3 Esky = skyIrr(mus) * (0.65 + 0.35 * sh);
  float e = terrain(q, fp);
  vec3 col;
  if (e < 0.0) {
    // ---- ocean
    float U = windField(q, fp);
    float sig2 = 0.003 + 0.00512 * U;
    vec3 sw = vec3(snoise(q * 260.0 + 3.0), snoise(q * 260.0 + 9.0), snoise(q * 260.0 + 17.0));
    float lodN = 1.0 - smoothstep(0.25, 0.7, fp * 260.0 / RP);
    vec3 n = normalize(ng + 0.022 * lodN * (sw - ng * dot(sw, ng)));
    float spec = glintBRDF(n, v, gSd, sig2);
    // body colour: deep open ocean, turquoise shelves, faint plankton eddies
    vec3 qb = q * 22.0;
    qb += 1.6 * vec3(snoise(qb * 0.5 + 1.0), snoise(qb * 0.5 + 5.0), snoise(qb * 0.5 + 9.0));
    float bloom = smoothstep(0.15, 0.55, fbmL(qb, 3.0)) * smoothstep(0.15, 0.55, fbmL(q * 4.0 + 2.0, 2.0));
    vec3 water = mix(vec3(0.0030, 0.0125, 0.040), vec3(0.006, 0.030, 0.040), bloom);
    water = mix(water, vec3(0.02, 0.10, 0.10), smoothstep(-0.06, 0.0, e));
    float Fv = 0.021 + 0.979 * pow(1.0 - nv, 5.0);
    vec3 body = water * (Esun * max(mus, 0.0) + Esky) / PI * (1.0 - Fv);
    float hz = 1.0 - nv;
    vec3 skyRefl = Fv * Esky / PI * vec3(0.8, 0.9, 1.0) * (1.0 + 1.5 * hz * hz);
    col = Esun * spec + body + skyRefl;
  } else {
    // ---- land: young volcanic islands, green lowlands, ochre dry slopes
    float n1 = fbmL(q * 40.0 + 2.0, octFor(40.0, fp));
    float dry = smoothstep(-0.1, 0.3, n1 + e * 1.2);
    vec3 alb = mix(vec3(0.018, 0.040, 0.016), vec3(0.11, 0.085, 0.05), dry);
    alb = mix(alb, vec3(0.04, 0.038, 0.036), smoothstep(0.15, 0.35, e + 0.12 * n1));
    alb = mix(vec3(0.30, 0.28, 0.22), alb, smoothstep(0.0, 0.01, e));
    col = alb * (Esun * max(mus, 0.0) + Esky) / PI;
  }
  return col;
}

// ---------------------------------------------------------------- sun visible flux (for the starburst)
// average transmitted fraction of the solar disc incl. refraction lift; also returns the apparent lift
vec3 sunVisible(float rc, out float lift) {
  vec3 upP = normalize(vec3(0.0, 1.0, 0.0) - gSd * gSd.y);
  vec3 acc = vec3(0.0);
  float wsum = 0.0;
  lift = 0.0;
  for (int k = 0; k < 7; k++) {
    float x = (float(k) + 0.5) / 7.0 * 2.0 - 1.0;
    float w = sqrt(max(1.0 - x * x, 0.0));
    vec3 s = normalize(gSd + upP * (x * SUN_RAD));
    vec3 d = s;
    float b = 0.0;
    for (int it = 0; it < 2; it++) {
      float mu = d.y;                                   // camera at +y
      float ht = rc * sqrt(max(1.0 - mu * mu, 0.0)) - RP;
      b = mu < 0.0 ? 0.015 * exp(-max(ht, -5.0) / HR) : 0.0;
      d = normalize(s + upP * b);
    }
    if (k == 3) lift = b;
    acc += w * transAtm(rc, d.y);
    wsum += w;
  }
  return acc / wsum;
}

// ---------------------------------------------------------------- render
vec4 renderScene(vec2 fragCoord) {
  float t = iTime;
  gT = t;
  float alt = camAlt(t);
  float rc = RP + alt;
  vec3 ro = vec3(0.0, rc, 0.0);
  float dip = acos(RP / rc);
  float el = -dip + radians(sunDelta(t));
  gSd = vec3(0.0, sin(el), cos(el));
  gM = planetM(t);
  gCyc = normalize(groundAt(9.5, 12.0, 5.0));
  gCE1 = normalize(cross(gCyc, vec3(0.0, 0.0, 1.0)));
  gCE2 = cross(gCyc, gCE1);
  gSC0 = normalize(groundAt(2.0, 13.0, -6.0));
  gSC1 = normalize(groundAt(2.0, 17.5, 8.0));
  gSC2 = normalize(groundAt(2.0, 11.0, 3.0));

  // ---- camera: hold on the sunrise point, tilt down to the day side, then track the glint and dive
  float pitchS = -dip + radians(pitchScript(t));
  float pitch = pitchS;
  float wg = glintTrack(t);
  if (wg > 0.0) {
    vec2 S = vec2(cos(el), sin(el));                     // (fwd, up)
    float a0 = 0.0, a1 = dip;
    for (int i = 0; i < 22; i++) {
      float a = 0.5 * (a0 + a1);
      vec2 N = vec2(sin(a), cos(a));
      vec2 V = normalize(vec2(0.0, rc) - RP * N);
      if (dot(N, V) - dot(N, S) > 0.0) a0 = a; else a1 = a;
    }
    float a = 0.5 * (a0 + a1);
    vec2 D = normalize(RP * vec2(sin(a), cos(a)) - vec2(0.0, rc));
    pitch = mix(pitchS, asin(D.y), wg);
  }
  float yaw = radians(1.1 * (1.0 - smootherstep(1.0, 9.0, t)));
  float shake = iImpact * 0.0006;
  vec3 fwd = vec3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch));
  fwd.x += shake * snoise(vec3(t * 21.0, 1.0, 0.0));
  fwd.y += shake * snoise(vec3(t * 21.0, 7.0, 0.0));
  fwd = normalize(fwd);
  float fov = camFov(t);
  float roll = radians(-1.8 + 2.2 * smootherstep(0.5, 10.5, t));
  mat3 cam = cameraBasis(ro, ro + fwd, roll);
#if WORLD_DEBUG
  {
    gM = planetM(9.5);
    vec3 c0 = vec3(0.0, cos(radians(10.0)), sin(radians(10.0)));
    ro = c0 * (RP + 2600.0);
    rc = length(ro);
    vec3 f = -c0;
    vec3 r = vec3(-1.0, 0.0, 0.0);
    cam = mat3(r, cross(r, f), f);
    gSd = normalize(c0 + vec3(0.0, 0.0, 0.45));
    fov = 70.0;
  }
#endif
  vec3 rd = cameraRay(fragCoord, cam, fov);
  float pa = pixelAngle(fov);
  float jit = ignoise(fragCoord);

  vec2 hg = sphere(ro, rd, RP);
  vec2 ha = sphere(ro, rd, RA);
  bool hitG = hg.x > 0.0;
  float tp = -dot(ro, rd);
  vec3 pp = ro + rd * tp;
  float ht = length(pp) - RP;                      // tangent (perigee) altitude of the ray

  vec3 pRef = hitG ? ro + rd * hg.x : (tp > 0.0 ? pp : ro);
  vec3 upRef = normalize(pRef);
  gW = weatherWarp(gM * upRef);
  float muRef = dot(upRef, gSd);
  bool lit = muRef > -0.13;
  bool fl = t < 3.9 && (hitG || ht < CT) && flashNear(gM * upRef);

  // ---- cloud deck
  float tc = -1.0;
  float cloudA = 0.0;
  vec3 cloudC = vec3(0.0);
  if ((hitG || (tp > 0.0 && ht < CT)) && (lit || fl)) {
    vec2 hs = sphere(ro, rd, RP + CT);
    if (hs.x > 0.0) {
      tc = marchClouds(ro, rd, hs.x, hitG ? hg.x : hs.y, jit);
      if (tc < 0.0 && hitG) tc = sphere(ro, rd, RP + CLOW).x;
    }
    if (tc > 0.0) {
      vec3 pc = ro + rd * tc;
      float rcl = length(pc);
      vec3 upc = pc / rcl;
      vec3 qc = gM * upc;
      float nvc = max(dot(upc, -rd), 1e-3);
      float fpc = tc * pa / sqrt(max(nvc, 0.03));
      vec4 c0 = cloudFine(qc, fpc);
      cloudA = hitG ? c0.x : 1.0 - sq(1.0 - c0.x);
      if (cloudA > 0.002) {
        vec3 e1 = normalize(cross(upc, vec3(0.0, 0.0, 1.0)));
        vec3 e2 = cross(upc, e1);
        float dk = max(1.5 * fpc, 0.3);
        float hx = cloudFine(gM * normalize(upc + e1 * (dk / RP)), fpc * 2.0).y;
        float hy = cloudFine(gM * normalize(upc + e2 * (dk / RP)), fpc * 2.0).y;
        vec3 nrm = normalize(upc * dk - e1 * (hx - c0.y) - e2 * (hy - c0.y));
        float mu = dot(upc, gSd);
        if (mu > -0.13) {
          // heightfield self-shadow toward the sun (long shadows near the terminator)
          float od = 0.0;
          float stretch = 1.0 + 4.0 * (1.0 - smoothstep(0.0, 0.4, mu));
          for (int k = 0; k < 5; k++) {
            float d = (0.6 + 1.8 * sq(float(k) + 0.5 + 0.6 * (jit - 0.5))) * stretch;
            vec3 ps = pc + gSd * d;
            float rs = length(ps);
            od += max(cloudTopBound(gM * (ps / rs)) - 0.3 - (rs - RP), 0.0) * 0.5;
          }
          float sh = exp(-od);
          vec3 Ts = transAtm(rcl, mu);
          float R = 0.15 * c0.z / (2.0 + 0.15 * c0.z);               // two-stream albedo, g = 0.85
          float ndl = dot(nrm, gSd);
          float lam = mix(max(ndl, 0.0), saturate((ndl + 0.4) / 1.4), 0.45);
          float fwdS = (1.0 - R) * phaseHG(dot(rd, gSd), 0.65) * 2.0;
          vec3 Esun = SUN_E * SUN_COL * Ts;
          vec3 Esky = skyIrr(mu);
          cloudC = Esun * (R * lam * (0.15 + 0.85 * sh) + fwdS * sh * 0.25) / PI
                 + Esky * R * (0.6 + 0.4 * dot(nrm, upc)) / PI;
        }
        if (fl) cloudC += lightning(qc, c0.x) * (0.55 + 0.45 * fbmB(qc * 900.0, 2.0));
      }
    }
  }

  vec3 col = vec3(0.0);
  vec3 Lnear, Lfar;
  if (hitG) {
    float tg = hg.x;
    vec3 surf = vec3(0.0);
    if (cloudA < 0.999) surf = shadeSurface(ro + rd * tg, rd, tg, pa, jit);
    float tA = max(ha.x, 0.0);
    integrateAtm(ro, rd, tA, tg, tg, tc > 0.0 ? tc : 1e9, 20, jit, Lnear, Lfar);
    vec3 Tg = viewTrans(ro, rd, tg);
    if (tc > 0.0) {
      vec3 Tc = viewTrans(ro, rd, tc);
      col = Lnear + Tc * cloudA * cloudC + (1.0 - cloudA) * (Lfar + Tg * surf);
    } else {
      col = Lnear + Lfar + Tg * surf;
    }
    if (t < 4.5) col += airglow(ro, rd, tg, jit);
    if (t < 4.8) col += aurora(ro, rd, tg, jit);
  } else {
    // ---- sky: stars, sun (refracted, extinguished), starburst, atmosphere limb
    vec3 rs = rd;
    if (tp > 0.0 && ht < 90.0) rs = normalize(rd - 0.015 * exp(-max(ht, 0.0) / HR) * (pp / (RP + ht)));
    vec3 bg = starfield(rs, pa, 0.14, 0.4) * (1.0 - 0.7 * smoothstep(3.2, 6.0, t));
    float ang = 2.0 * asin(clamp(0.5 * length(rs - gSd), 0.0, 1.0));
    float cov = smoothstep(SUN_RAD + 0.7 * pa, SUN_RAD - 0.7 * pa, ang);
    if (cov > 0.0) {
      float mu = sqrt(max(1.0 - sq(min(ang / SUN_RAD, 1.0)), 0.0));
      vec3 limbD = vec3(1.0) - vec3(0.40, 0.50, 0.64) * (1.0 - pow(mu, 0.8));
      bg += SUN_L * SUN_COL * limbD * cov;
    }
    if (ha.x > 0.0) {
      float tEnd = tc > 0.0 ? tc : ha.y;
      integrateAtm(ro, rd, ha.x, tEnd, tp, 1e9, 28, jit, Lnear, Lfar);
      vec3 Te = viewTrans(ro, rd, tEnd);
      col = Lnear + Lfar + Te * (tc > 0.0 ? cloudA * cloudC + (1.0 - cloudA) * bg : bg);
      if (t < 4.5) col += airglow(ro, rd, tEnd, jit);
      if (t < 4.8) col += aurora(ro, rd, tEnd, jit);
    } else {
      col = bg;
    }
  }

  // ---- diffraction starburst of the (partially occulted) sun: 6-blade aperture
  {
    float lift;
    vec3 Fs = sunVisible(rc, lift);
    float fl6 = luma(Fs);
    if (fl6 > 1e-4) {
      vec3 upP = normalize(vec3(0.0, 1.0, 0.0) - gSd * gSd.y);
      vec3 sApp = normalize(gSd + upP * lift);
      // image-plane offset (radians) of this pixel from the apparent sun
      vec3 cr = transpose(cam) * rd, cs = transpose(cam) * sApp;
      if (cs.z > 0.0) {
        vec2 dv = cr.xy / cr.z - cs.xy / cs.z;
        float r = length(dv);
        float x = r / SUN_RAD;
        float w = max(0.75 * pa, 1e-5);
        float spk = 0.0;
        for (int k = 0; k < 3; k++) {
          float a = radians(30.0 + 60.0 * float(k));
          vec2 dir = vec2(cos(a), sin(a));
          float dp = abs(dv.x * dir.y - dv.y * dir.x);
          spk += exp(-0.5 * sq(dp / (w * (1.0 + 0.004 * x))));
        }
        float fall = pow(2.0 / (x + 2.0), SPK_FALL) * smoothstep(1.0, 2.5, x);
        float burst = (1.0 + 1.2 * exp(-sq((t - 3.2) / 0.45))) * (1.0 - smoothstep(5.0, 6.5, t));   // spikes gone before the sun leaves frame
        col += Fs * SUN_COL * spk * fall * SPK_GAIN * burst;
      }
    }
  }

  col *= exposureGain(t);
  return vec4(col, 1.0);
}
