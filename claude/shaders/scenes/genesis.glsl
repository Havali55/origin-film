// =====================================================================================
//  ORIGIN — shot 1 "genesis"   (local 0.0 – 18.1 s; local time == film time)
//
//  0.0 – 3.7   the true void: a faint, boiling Planck foam + virtual-pair sparks popping in
//              and out; a single point of light is born at the centre and slowly grows
//  3.75 – 7.35 heartbeat (lub-dub on every beat): the point throbs, space bends around it
//              (soft point-lens), the foam is lit by it and drawn inward in gulps;
//              riser 4.5 – 7.4 builds to unbearable intensity
//  7.4 – 7.5   the vacuum: everything collapses into the point, near darkness
//  7.5         THE BANG: a few frames of white-out, then an omnidirectional, filamentary,
//              fingered shock front erupts from a white-hot core and engulfs the camera
//  8 – 14.5    flight through expanding, cooling primordial plasma (emission/absorption,
//              cooling blackbody source, domain-warped multi-scale turbulence)
//  14 – 17     recombination: Balmer glow on the ionisation fronts (crimson -> magenta ->
//              indigo), the fog turns transparent: deep space, first sparkles, proto-web
//  16.9 – 18.1 transition handle: a luminous proto-cluster at frame centre (cut at 17.5)
// =====================================================================================
#include "genesis_lib.glsl"

const float T_BANG  = 7.5;
const float D_BANG  = 7.0;       // camera distance to the singularity at the bang
const float BEAT0   = 3.75;
const float BEATLEN = 0.625;
// plasma tuning
#ifndef LS_A
#define LS_A 2.4
#endif
#ifndef LS_B
#define LS_B 2.0
#endif
#ifndef KAP
#define KAP 1.2
#endif
#ifndef KSMOKE
#define KSMOKE 1.6
#endif
#ifndef THR0
#define THR0 0.0
#endif
#ifndef SHEETW
#define SHEETW 0.07
#endif
#ifndef EJK
#define EJK 0.12
#endif
#ifndef KVOID
#define KVOID 0.22
#endif

// =====================================================================================
//  PART 1 — THE VOID   (t < 7.5)
// =====================================================================================

// heartbeat: analytic twin of iBeat with the score's 'lub-dub' (2nd thump +0.17 s, 0.42)
float heartEnv(float t) {
  if (t < BEAT0 || t >= T_BANG) return 0.0;
  float u = t - BEAT0;
  float k = floor(u / BEATLEN);
  float ph = u - k * BEATLEN;
  float vel = 0.55 + 0.09 * k;
  float lub = exp(-ph * 9.0) * smoothstep(0.0, 0.012, ph);
  float dub = 0.42 * exp(-(ph - 0.17) * 9.0) * smoothstep(0.17, 0.182, ph);
  return vel * (lub + dub);
}
// cumulative heartbeats, each one a smooth 'gulp' (drives the inflow)
float gulps(float t) {
  if (t < BEAT0) return 0.0;
  float u = min(t, 7.49) - BEAT0;
  float k = floor(u / BEATLEN);
  float ph = u - k * BEATLEN;
  return k + smoothstep(0.0, 0.28, ph);
}
float collapseK(float t) { return smoothstep(7.36, 7.44, t); }

float pointBase(float t) {
  float g = 0.04 * smoothstep(0.5, 1.7, t) + 0.5 * smootherstep(1.5, 5.0, t);
  return g * exp(sq(max(t - 4.7, 0.0)));
}
float pointLum(float t) {
  return pointBase(t) * (1.0 + 2.4 * heartEnv(t)) * (1.0 - 0.998 * collapseK(t));
}

// incompressible radial inflow into the point (r^3 + A = r_src^3) + differential swirl
float inflowA(float t) {
  return 0.8 * easeInCubic(lin01(t, 4.3, 7.36))
       + 0.012 * gulps(t) * (1.0 + 0.8 * lin01(t, 3.75, 7.0))
       + 60.0 * sq(lin01(t, 7.33, 7.45));
}
float swirlS(float t) { return 0.10 * easeInCubic(lin01(t, 4.5, 7.36)) + 0.25 * sq(lin01(t, 7.33, 7.45)); }
float lensK(float t)  { return (0.002 + 0.02 * sq(lin01(t, 3.5, 7.36))) * (1.0 + 1.2 * heartEnv(t)); }

vec3 inflowSrc(vec3 p, float A, float S) {
  float r = length(p);
  float rs = pow(r * r * r + A, 1.0 / 3.0);
  vec3 q = p * (rs / max(r, 1e-4));
  q.xy = rot2(-S / (r * r + 0.15)) * q.xy;
  return q;
}
// 2D (in-plane) version for the sparks: area-preserving, invertible
vec2 inflowInv2(vec2 q, float A, float S) {
  float r = length(q);
  vec2 u = q * (sqrt(r * r + A) / max(r, 1e-5));
  return rot2(-S / (r * r + 0.15)) * u;
}
vec2 inflowFwd2(vec2 u, float A, float S, out float alive) {
  float rs = length(u);
  float r2 = rs * rs - A;
  alive = smoothstep(0.0, 0.05, r2);
  float r = sqrt(max(r2, 1e-6));
  vec2 q = u * (r / max(rs, 1e-5));
  return rot2(S / (r * r + 0.15)) * q;
}

// soft (extended-mass) point lens at the plane z = 0: deflect toward the axis
vec3 lensBend(vec3 rd, vec3 P0, float K) {
  float b = length(P0.xy);
  float alpha = K * b / (b * b + 0.09);
  vec3 toC = normalize(vec3(-P0.xy, 0.0) + 1e-6);
  vec3 ax = normalize(cross(rd, toC) + 1e-7);
  return normalize(rd * cos(alpha) + cross(ax, rd) * sin(alpha) + ax * dot(ax, rd) * (1.0 - cos(alpha)));
}

// Planck foam on a world-anchored slice: a web of membranes boiling in place
// (time runs along the slice normal, so the pattern morphs instead of sliding)
float foamField(vec3 p, float t) {
  // fine froth
  vec3 q = p * 5.0;
  float a = snoise(vec3(q.xy, q.z + 0.55 * t));
  float b = snoise(vec3(q.xy * 2.2 + vec2(5.2, 1.3), q.z * 2.2 - 0.9 * t));
  float m = 1.0 - abs(0.7 * a + 0.3 * b);
  float m2 = m * m, m4 = m2 * m2;
  float fine = 0.7 * m4 * m4 + 0.3 * m4;
  // large soft cells the froth lives on
  vec3 Q = p * 1.6;
  float c = snoise(vec3(Q.xy + vec2(-2.0, 4.0), Q.z + 0.2 * t));
  float big = 1.0 - abs(c); big *= big; big *= big;
  // regions of the vacuum boil up and calm down again
  float act = smoothstep(-0.3, 0.8, snoise(vec3(p.xy * 0.45 + vec2(3.1, -7.7), p.z * 0.45 + 0.12 * t)));
  // shimmer
  float fl = 0.55 + 0.45 * snoise(vec3(p.xy * 1.2 + vec2(-4.0, 9.0), p.z * 1.2 + 1.4 * t));
  return (fine * (0.35 + 0.65 * big) + 0.25 * big) * (0.12 + act) * fl;
}

float titleCalm(vec2 fc, float t) {
  vec2 uv = fc / iResolution;
  float w = window4(t, 0.9, 1.6, 5.0, 5.7);
  float m = exp(-sq((uv.x - 0.5) / 0.3) - sq((uv.y - 0.28) / 0.11));
  return 1.0 - 0.5 * w * m;
}

const float SP_DZ   = 0.5;
const float SP_CELL = 0.7;

// virtual pairs: pop out of the vacuum, separate, fall back together and annihilate
vec3 voidSparks(vec3 ro, vec3 rd, vec3 P0, vec3 rdB, float sL, float pixAng, float t, float A2, float S) {
  vec3 col = vec3(0.0);
  float k0 = ceil((ro.z + 0.4) / SP_DZ);
  float sig0 = pixAng * 0.62;
  for (int i = 0; i < 30; i++) {
    float k = k0 + float(i);
    float zk = k * SP_DZ;
    vec3 P; float sP;
    if (zk <= 0.0) { sP = (zk - ro.z) / rd.z; P = ro + rd * sP; }
    else           { float s2 = zk / max(rdB.z, 0.05); P = P0 + rdB * s2; sP = sL + s2; }
    float df = smoothstep(0.5, 1.8, sP) * (1.0 - smoothstep(12.0, 16.0, sP)) / (1.0 + sq(sP / 7.0));
    if (df <= 0.0) continue;
    int ki = int(k);
    vec2 q = P.xy;
    vec2 u = inflowInv2(q, A2, S);
    ivec2 c = ivec2(floor(u / SP_CELL));
    vec4 h0 = h4(ivec4(c, ki, 7));
    float per = mix(1.0, 2.6, h0.x);
    float tt = t + h0.y * per;
    float ep = floor(tt / per);
    float lt = tt - ep * per;
    vec4 h1 = h4(ivec4(c, ki * 3 + 1, int(ep) + 4096));
    if (h1.x > 0.11) continue;
    float dur = mix(0.10, 0.42, h1.y * h1.y);
    float st = h1.z * (per - dur);
    float ph = (lt - st) / dur;
    if (ph <= 0.0 || ph >= 1.0) continue;
    vec4 h2 = h4(ivec4(c, ki * 3 + 2, int(ep) + 8192));
    vec2 us = (vec2(c) + 0.22 + 0.56 * h2.xy) * SP_CELL;
    float alive;
    vec2 qs = inflowFwd2(us, A2, S, alive);
    float ang = h2.z * TAU;
    float sep = mix(0.006, 0.04, h2.w) * pow(sin(PI * ph), 0.7);
    vec2 ax = vec2(cos(ang), sin(ang)) * sep;
    float env = smoothstep(0.0, 0.1, ph) * (0.35 + 0.65 * (1.0 - ph));
    float flash = 2.2 * exp(-sq((ph - 0.94) / 0.035));
    float sigW = sig0 * sP;
    float ia = 1.0 / (2.0 * sigW * sigW);
    vec2 dq = q - qs;
    float g1 = exp(-dot(dq - ax, dq - ax) * ia);
    float g2 = exp(-dot(dq + ax, dq + ax) * ia);
    float gf = exp(-dot(dq, dq) * ia);
    float F = mix(0.08, 1.2, h1.w * h1.w * h1.w) * alive * df;
    vec3 pc = mix(vec3(0.62, 0.68, 1.0), vec3(1.0, 0.86, 0.74), step(0.8, h2.y));
    col += F * (pc * env * (g1 + g2) + vec3(0.9, 0.93, 1.0) * flash * gf);
  }
  return col;
}

vec3 voidScene(vec2 fc, float t) {
  float tt = min(t, 7.44);
  float D = D_BANG + 0.32 * (7.44 - tt) + 1.24 * (1.0 - easeInCubic((tt - 4.5) / 2.94));
  float riser = sq(lin01(t, 4.5, 7.4));
  vec3 ro = vec3(0.10 * sin(0.23 * t + 1.0), 0.07 * sin(0.17 * t + 2.0), -D);
  mat3 cam = cameraBasis(ro, vec3(0.0), 0.012 * sin(0.13 * t + 0.4));
  float rum = 0.0018 * riser * (1.0 - collapseK(t));
  cam = cam * rotX(rum * snoise(vec3(t * 13.0, 1.0, 0.0))) * rotY(rum * snoise(vec3(t * 13.0, 7.0, 0.0)));
  float fov = 38.0 - 6.0 * easeInOutSine((tt - 4.0) / 3.4);
  vec3 rd = cameraRay(fc, cam, fov);
  float pixAng = pixelAngle(fov);

  float A = inflowA(t), S = swirlS(t);
  float K = lensK(t);
  float sL = -ro.z / rd.z;
  vec3 P0 = ro + rd * sL;
  vec3 rdB = lensBend(rd, P0, K);
  float calm = titleCalm(fc, t);
  float vac = 1.0 - collapseK(t);
  float Lp = pointLum(t);

  vec3 col = vec3(0.0);
  // ---------------- the foam on world-anchored depth slices, self-glowing + lit by the point
  {
    const float FZ = 0.8;
    float k0 = ceil((ro.z + 0.6) / FZ);
    vec3 amb = vec3(0.0), lit = vec3(0.0);
    for (int i = 0; i < 16; i++) {
      float zk = (k0 + float(i)) * FZ;
      vec3 P; float sP;
      if (zk <= 0.0) { sP = (zk - ro.z) / rd.z; P = ro + rd * sP; }
      else           { float s2 = zk / max(rdB.z, 0.05); P = P0 + rdB * s2; sP = sL + s2; }
      float df = smoothstep(0.6, 2.2, sP) * (1.0 - smoothstep(10.5, 14.0, sP));
      if (df <= 0.0) continue;
      vec3 X = vec3(P.xy, zk);
      vec3 xs = inflowSrc(X, A, S);
      float f = foamField(xs, t) * df;
      float r2 = dot(X, X);
      amb += f * vec3(0.55, 0.6, 1.0);
      lit += f * vec3(0.92, 0.95, 1.0) * exp(-sqrt(r2) / 1.3) / (r2 + 0.03);
    }
    col += amb * 0.0065 * smoothstep(0.2, 2.0, t) * calm * vac;
    col += lit * Lp * 0.010 * vac;
  }
  // ---------------- virtual-pair sparks
  col += voidSparks(ro, rd, P0, rdB, sL, pixAng, t, A * 0.9, S) * smoothstep(0.2, 1.0, t) * vac * calm;

  // ---------------- the point
  float c0 = clamp(dot(rd, normalize(-ro)), -1.0, 1.0);
  float th = acos(c0);
  float hb = heartEnv(t);
  float sig = pixAng * (0.62 + 0.4 * smoothstep(1.0, 5.0, t) + 0.5 * hb + 2.6 * sq(lin01(t, 6.3, 7.36)));
  sig *= mix(1.0, 0.7, collapseK(t));
  vec3 pc = vec3(0.88, 0.92, 1.0);
  col += pc * Lp * exp(-th * th / (2.0 * sig * sig));
  col += pc * Lp * 0.003 / (1.0 + sq(th / (pixAng * 7.0)));
  return col;
}

// =====================================================================================
//  PART 2 — THE BANG and the primordial plasma (t >= 7.5)
// =====================================================================================
float aExp(float tau)     { return 1.0 - 0.88 * exp(-tau / 0.25) + 0.04 * tau; }       // scale factor
float frontR(float tau)   { return 16.0 * (1.0 - exp(-tau / 0.25)) + 2.5 * tau; }       // shock radius
// cooling: 31 kK at the bang, 15 kK @0.5, 8.5 kK @1, 4.2 kK @2, 2.9 kK @3, 2.4 kK @4, 2.0 kK @6
float temp0(float tau)    { return 1900.0 * exp(2.8 * exp(-tau / 1.6)); }
float ionG(float tau)     { return 1.0 - smoothstep(5.0, 8.5, tau); }                   // ionisation fraction
float lumScale(float tau) { return LS_A * exp(-tau / 4.0) + LS_B * exp(-tau / 0.45) + 200.0 * exp(-tau / 0.03); }

float camZ(float tau)  { return -D_BANG + 1.6 * tau + 5.0 * (1.0 - exp(-tau)); }
vec2  camXY(float tau) {
  float w = smoothstep(0.0, 3.0, tau);
  return w * vec2(0.9 * sin(0.21 * tau + 0.3) - 0.9 * sin(0.3), 0.6 * sin(0.16 * tau + 2.1) - 0.6 * sin(2.1));
}
vec3 camPos(float tau) { return vec3(camXY(tau), camZ(tau)); }
const float TAU_KNOT = 13.0;   // the proto-cluster sits on the flight path at this time

// ---------------------------------------------------------------- the ejecta (first second)
// radial streamers that bend and branch with radius, dense toward the core (no surface, no limb),
// ending in a ragged, fingered shock front
void ejecta(vec3 x, float R, out float rho, out float tip) {
  float r = length(x);
  vec3 d = x / max(r, 1e-4);
  float u = r / R;
  float lu = log(u + 0.03);
  vec3 wd = d * 2.0 + vec3(0.0, 0.0, 0.5 * lu);
  vec3 dw = normalize(d + 0.2 * vec3(snoise(wd + 1.7), snoise(wd + 9.2), snoise(wd + 17.5)));
  float lobes = 0.6 * snoise(dw * 1.7 + 4.0) + 0.4 * snoise(dw * 3.4 + 1.0);
  float n1 = snoise(dw * 10.0 + vec3(0.0, 0.0, 0.8 * lu));
  float n2 = snoise(dw * 16.0 + vec3(3.0, 0.0, 1.5 * lu));
  float s1 = 1.0 - abs(n1); s1 *= s1; s1 = s1 * s1 * s1;
  float s2 = 1.0 - abs(n2); s2 *= s2; s2 *= s2; s2 *= s2;
  float lw = smoothstep(-0.6, 0.7, lobes);
  float fil = s1 * (0.15 + 0.85 * lw) * (0.3 + 0.7 * s2) + 0.4 * s2 * s1;
  float Rf = R * (0.5 + 0.5 * lw + 0.25 * s1);
  float inner = 1.0 - smoothstep(Rf * 0.7, Rf, r);
  tip = exp(-sq((r - Rf * 0.86) / (0.07 * Rf + 0.02))) * s1;
  rho = fil * inner * (0.05 / (u * u + 0.01)) + 1.2 * tip * fil;
}

// ---------------------------------------------------------------- the plasma (comoving coords)
void plasmaField(vec3 x, float lod, float thr, float tw,
                 out float rho, out float heat, out float cool, out float wv) {
  vec3 q = x * 0.12;
  vec3 W = vec3(snoise(q + vec3(0.0, 0.0, tw)),
                snoise(q + vec3(31.4, 7.1, 3.3 - tw)),
                snoise(q + vec3(-11.9, 23.5, 17.0 + tw)));
  vec3 pb = x * 0.34 + W * 1.3;
  float B = 0.62 * snoise(pb) + 0.38 * snoise(pb * 2.11 + vec3(7.7, 1.3, -4.2));
  // early out: no matter can form here (bound uses |0.2 * fine| <= 0.2)
  if (B + 0.25 * W.x + 0.2 < thr - 0.15) { rho = 0.0; heat = 0.0; cool = 0.0; wv = W.y; return; }
  vec3 ps = x * 0.85 + W * 1.7 + vec3(B * 0.9);
  float n1 = snoise(ps);
  float n2 = snoise(ps * 2.03 + vec3(4.1, -2.3, 1.7));
  // thin shock sheets: a narrow gaussian around the zero set; the width follows the pixel
  // footprint (lod 4 = near, sharp; lod 0 = far, broad and dim -> no aliasing, natural haze)
  float foot = 1.2 / exp2(lod - 0.3);                   // world footprint of one march step / pixel
  float sw = max(SHEETW, 0.6 * foot);
  float nn = n1 + 0.4 * n2;
  float sheet = exp(-nn * nn / (sw * sw)) * (SHEETW * 2.5 / sw);
  float fine = 0.0, wisp = 0.0;
  float fw = saturate(lod - 1.5);
  if (fw > 0.0) {
    vec3 pf = x * 2.6 + W * 2.4 + vec3(n1 * 0.7);
    float f1 = snoise(pf);
    float ww = max(0.12, 1.5 * foot);
    wisp = exp(-f1 * f1 / (ww * ww));
    fine = f1 * 0.6;
    float fw2 = saturate(lod - 2.5);
    if (fw2 > 0.0) {
      float f2 = snoise(pf * 2.3 + 3.3);
      fine += f2 * 0.4 * fw2;
    }
    fine *= fw; wisp *= fw;
  }
  float mass = smoothstep(thr - 0.15, thr + 0.15, B + 0.25 * W.x + 0.2 * fine);
  // large-scale hot and cold regions (composition: bright walls vs. dark cavities)
  float G = snoise(x * 0.075 + vec3(5.3, -2.1, 9.7) + 0.6 * W);
  float hot = smoothstep(-0.55, 0.55, G);
  // 'cool' = dense, cooler knots inside the billows: they absorb (dark smoke) far more than they glow
  cool = smoothstep(0.3, 0.75, B + 0.25 * fine) * mass * (1.0 - saturate(sheet)) * (0.5 + 0.8 * (1.0 - hot));
  rho = mass * (0.02 + 1.6 * sheet * (0.35 + 0.65 * wisp + 0.4 * (1.0 - fw))) * (1.0 + 0.5 * fine);
  heat = saturate(0.25 + 0.75 * hot) * saturate(0.35 + 0.65 * saturate(sheet) * (0.8 + 0.5 * wisp) + 0.12 * fine);
  wv = W.y;
}

// Balmer line brightness of the recombination fronts
float balmerL(float tau) { return 0.5 * smoothstep(4.5, 6.0, tau) * (1.0 - 0.75 * smoothstep(7.5, 9.5, tau)); }

vec3 balmerCol(float tau) {
  vec3 crimson = vec3(1.0, 0.035, 0.09);
  vec3 magenta = vec3(0.85, 0.08, 0.75);
  vec3 indigo  = vec3(0.22, 0.12, 1.0);
  return mix(mix(crimson, magenta, smoothstep(6.6, 8.2, tau)), indigo, smoothstep(8.0, 9.6, tau));
}

// proto cosmic web: filaments = intersections of two ridged sheet families
float webField(vec3 x) {
  vec3 q = x * 0.1;
  float a = 1.0 - abs(snoise(q));
  float b = 1.0 - abs(snoise(q * 1.07 + vec3(17.0, 5.0, -9.0)));
  float f = a * b;
  f *= f; f *= f; f *= f; f *= f;
  return f;
}

// first-light proto-stars on world-anchored slices, clustered along the web
vec3 protoStars(vec3 ro, vec3 rd, float pixAng, float t, float trC[6]) {
  vec3 col = vec3(0.0);
  if (rd.z < 0.2) return col;
  const float DZ = 0.75, CELL = 0.9;
  float k0 = ceil((ro.z + 0.6) / DZ);
  float sig0 = pixAng * 0.62;
  for (int i = 0; i < 34; i++) {
    float zk = (k0 + float(i)) * DZ;
    float sP = (zk - ro.z) / rd.z;
    vec3 P = ro + rd * sP;
    ivec2 c = ivec2(floor(P.xy / CELL));
    vec4 h = h4(ivec4(c, int(k0) + i, 31));
    if (h.x > 0.2) continue;
    vec3 sp = vec3((vec2(c) + 0.2 + 0.6 * h.yz) * CELL, zk);
    float wf = webField(sp);
    if (h.x > 0.012 + 0.3 * wf) continue;
    float tign = 14.7 + 3.0 * h.w;
    float age = t - tign;
    if (age <= 0.0) continue;
    vec4 h2 = h4(ivec4(c, int(k0) + i, 57));
    float F = mix(0.25, 3.0, h2.x * h2.x * h2.x);
    float flash = 1.0 + 5.0 * exp(-age / 0.1);
    float on = smoothstep(0.0, 0.03, age);
    float tw = 1.0 + 0.15 * sin(t * (7.0 + 9.0 * h2.z) + 6.28 * h2.w);
    float sigW = sig0 * sP;
    vec2 dq = P.xy - sp.xy;
    float g = exp(-dot(dq, dq) / (2.0 * sigW * sigW));
    float df = smoothstep(0.4, 1.5, sP) / (1.0 + sq(sP / 12.0));
    // transmittance at that depth (log2-spaced checkpoints 1,2,4,...)
    float lg = clamp(log2(max(sP, 1.0)), 0.0, 4.999);
    int li = int(lg);
    float tr = mix(trC[li], trC[min(li + 1, 5)], fract(lg));
    vec3 pc = mix(vec3(0.72, 0.82, 1.0), vec3(1.0, 0.9, 0.8), step(0.85, h2.y));
    col += pc * F * flash * on * tw * g * df * tr;
  }
  return col;
}

vec3 cosmosScene(vec2 fc, float t) {
  float tau = t - T_BANG;
  float a = aExp(tau);
  float R = frontR(tau);
  float T0 = temp0(tau);
  float Ls = lumScale(tau);
  float xeG = ionG(tau);
  float ejW = 1.0 - smoothstep(0.3, 0.9, tau);
  float plW = smoothstep(0.08, 0.35, tau);
  float Rp = R * mix(0.55, 1.0, smoothstep(0.3, 1.2, tau));     // the plasma 'piston' behind the shock
  float thr = mix(-0.25, THR0, smoothstep(0.08, 0.5, tau)) + 0.25 * smoothstep(1.0, 4.5, tau)
            + 0.35 * smoothstep(6.5, 9.5, tau);
  float tw = 0.025 * tau;
  float kap = KAP;
  float corr = smoothstep(0.8, 2.5, tau);
  float webW = smoothstep(6.5, 9.0, tau);
  float remW = smoothstep(7.0, 9.0, tau);
  float LB = balmerL(tau);

  // ---------------- camera
  vec3 ro = camPos(tau);
  vec3 fwd = normalize(camPos(tau + 0.5) - ro + vec3(0.0, 0.0, 1e-3));
  vec3 Kp = camPos(TAU_KNOT);
  float aim = smoothstep(5.5, 9.0, tau);
  vec3 dir = normalize(mix(fwd, normalize(Kp - ro), aim));
  float shk = 0.03 * iImpact * (1.0 - 0.7 * smoothstep(3.0, 6.0, tau));
  float roll = 0.02 * sin(0.17 * tau + 0.5) + shk * snoise(vec3(t * 19.0, 3.0, 9.0));
  mat3 cam = cameraBasis(ro, ro + dir, roll);
  cam = cam * rotX(shk * snoise(vec3(t * 23.0, 0.0, 1.0))) * rotY(shk * snoise(vec3(t * 23.0, 5.0, 2.0)));
  float fov = 32.0 + 22.0 * easeOutExpo(tau / 0.3) - 16.0 * easeInOutSine((tau - 0.4) / 5.0);
  vec3 rd = cameraRay(fc, cam, fov);
  float pixAng = pixelAngle(fov);

  // ---------------- volume march
  vec3 col = vec3(0.0);
  float Tr = 1.0;
  float jit = ignoise(fc);
  float bCore = -dot(ro, rd);
  float trCore = 1.0;
  float trC[6];
  int nc = 0;
  float sigF = 0.01 * xeG;
  vec3 Sfog = 0.12 * Ls * blackbody(T0);
  vec3 bcol = balmerCol(tau);
  float s = 0.0;
  const float SMAX = 44.0;
  for (int i = 0; i < 200; i++) {
    float ds = clamp(0.05 + 0.055 * s, 0.05, 1.4);
    if (s > SMAX || Tr < 0.003) break;
    vec3 x = ro + rd * (s + fract(jit + 0.61803399 * float(i)) * ds);
    float r = length(x);
    vec3 dx = x / max(r, 1e-4);
    vec3 j = vec3(0.0);
    float sig = 0.0;
    // ---- ejecta: radial turbulent streamers + fingered shock front, white-hot
    if (ejW > 0.0 && r < R * 1.15) {
      float er, tip;
      ejecta(x, R, er, tip);
      float T = T0 * (1.0 + 0.5 * tip);
      float ke = EJK * er * ejW;
      j += ke * Ls * blackbody(T) * (1.0 + 2.0 * tip);
      sig += ke * 0.5;
    }
    // ---- plasma
    float rpn = Rp * (0.85 + 0.25 * snoise(dx * 2.3 + 7.0));
    float inside = smoothstep(rpn, rpn * 0.75, r);
    if (inside * plW > 0.0) {
      sig += sigF * inside + KVOID * (1.0 + 2.0 * exp(-tau / 0.8)) * inside * plW * (1.0 - remW);
      j += sigF * inside * Sfog;
      float foot = max(ds, (s + 0.1) * pixAng * 3.0);
      float lod = clamp(log2(1.2 / foot) + 0.3, 0.0, 4.0);
      float rho, heat, cool, wv;
      plasmaField(x / a, lod, thr, tw, rho, heat, cool, wv);
      // flight corridor (leading lines toward the frame centre)
      vec2 axy = camXY(max((x.z + D_BANG) / 2.2, 0.0));
      float rc = length(x.xy - axy);
      float cw = mix(1.0, smoothstep(0.3, 2.2, rc), 0.75 * corr * smoothstep(0.5, 3.0, s)) * inside * plW
               * mix(1.0, smoothstep(0.1, 0.9, s), smoothstep(0.6, 1.5, tau));   // no flat wash when a sheet crosses the lens
      rho *= cw;
      cool *= cw * (1.0 - 0.85 * remW);
      // local temperature: shock-heated sheets are hot, dense cores cool; the young fireball is
      // hottest toward its centre
      float boost = 1.0 + 0.5 * ejW * exp(-r / (0.35 * R + 0.1));
      float T = T0 * (0.5 + 0.8 * heat - 0.12 * cool) * boost;
      float rel = T / T0;
      float rel4 = rel * rel * rel * rel;
      // local ionisation: hot sheets stay ionised longest, recombination proceeds in patches
      float xe = saturate((xeG - 0.5) * 2.6 + 0.5 + 0.6 * (heat - 0.3) + 0.3 * wv);
      float k = kap * rho * (0.15 + 0.85 * xe) + KSMOKE * cool;
      j += kap * rho * (0.06 + 0.94 * xe) * Ls * blackbody(T) * rel4;
      // the smoke is cooler: a faint ember glow, mostly it silhouettes
      j += KSMOKE * cool * 0.015 * Ls * blackbody(T * 0.55);
      // recombination glow on the ionisation fronts (Balmer lines)
      j += bcol * rho * (0.5 + rho) * xe * (1.0 - xe) * 4.0 * LB;
      // the neutral remnant: faint indigo wisps
      j += vec3(0.3, 0.2, 1.0) * rho * remW * 0.001 * (1.0 - xe);
      sig += k;
    }
    // ---- proto cosmic web (appears as the fog clears)
    if (webW > 0.0 && s > 3.0) {
      float wf = webField(x);
      j += vec3(0.35, 0.3, 1.0) * wf * 0.05 * webW;
    }
    float at = exp(-sig * ds);
    if (s <= bCore && s + ds > bCore) trCore = Tr;
    col += Tr * j * (sig > 1e-5 ? (1.0 - at) / sig : ds);
    Tr *= at;
    s += ds;
    while (nc < 6 && s >= exp2(float(nc))) { trC[nc] = Tr; nc++; }
  }
  for (int k = nc; k < 6; k++) trC[k] = Tr;
  if (bCore > s) trCore = Tr;

  // ---------------- the core: white-hot gaussian emitter at the origin (analytic line integral)
  float coreW = exp(-tau / 0.14);
  if (coreW > 1e-4) {
    float sc = 0.04 + 0.6 * tau;
    float I = gaussLine(ro, rd, vec3(0.0), sc);
    col += blackbody(25000.0) * 320.0 * coreW * I / (sc + 0.02) * trCore;
  }
  // ---------------- the photon front washes over the camera (a few frames of white-out)
  col += vec3(0.88, 0.93, 1.0) * 20.0 * exp(-tau / 0.009);

  // ---------------- late: first-light proto-stars and the luminous proto-cluster
  if (tau > 6.8) {
    col += protoStars(ro, rd, pixAng, t, trC);
    vec3 oc = Kp - ro;
    float dK = length(oc);
    float lg = clamp(log2(max(dK, 1.0)), 0.0, 4.999);
    int li = int(lg);
    float trK = mix(trC[li], trC[min(li + 1, 5)], fract(lg));
    float kw = smoothstep(6.8, 9.0, tau);
    float core = gaussLine(ro, rd, Kp, 0.08);
    float glow = gaussLine(ro, rd, Kp, 0.35);
    float halo = invSqLine(ro, rd, Kp, 0.3, 60.0);
    col += (vec3(0.85, 0.9, 1.0) * core * 60.0 + vec3(0.55, 0.5, 1.0) * glow * 3.0
          + vec3(0.45, 0.4, 1.0) * halo * 0.02) * kw * trK;
  }
  return col;
}

// =====================================================================================
vec4 renderScene(vec2 fragCoord) {
  float t = iTime;
  vec3 col = (t < T_BANG) ? voidScene(fragCoord, t) : cosmosScene(fragCoord, t);
  return vec4(col, 1.0);
}
