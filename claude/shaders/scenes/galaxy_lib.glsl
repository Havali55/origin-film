// =====================================================================================
//  galaxy_lib.glsl — helpers for the ORIGIN finale (shot "galaxy")
//  generic maths, LOD noise, analytic line integrals, camera splines
// =====================================================================================
#ifndef GALAXY_LIB
#define GALAXY_LIB

float softplus(float x) { return max(x, 0.0) + log(1.0 + exp(-abs(x))); }
float sech2(float x) { float e = exp(-2.0 * abs(x)); return 4.0 * e / sq(1.0 + e); }
float max3(vec3 v) { return max(v.x, max(v.y, v.z)); }
vec2 rotv(vec2 v, float a) { float c = cos(a), s = sin(a); return vec2(c * v.x - s * v.y, s * v.x + c * v.y); }

// Winitzki erf approximation, |err| < 2e-4 (smooth, monotone)
float erfA(float x) {
  float x2 = x * x;
  float v = sqrt(max(1.0 - exp(-x2 * (1.2732395 + 0.147 * x2) / (1.0 + 0.147 * x2)), 0.0));
  return x < 0.0 ? -v : v;
}

// ray vs (slab |y| < ys) ∩ (infinite cylinder R < rc); returns (t0, t1), empty if t1 <= t0
vec2 slabCyl(vec3 o, vec3 d, float ys, float rc) {
  float t0 = -1e5, t1 = 1e5;
  if (abs(d.y) > 1e-7) {
    float a = (-ys - o.y) / d.y, b = (ys - o.y) / d.y;
    t0 = max(t0, min(a, b)); t1 = min(t1, max(a, b));
  } else if (abs(o.y) > ys) return vec2(1.0, 0.0);
  float A = dot(d.xz, d.xz), B = dot(o.xz, d.xz), C = dot(o.xz, o.xz) - rc * rc;
  float h = B * B - A * C;
  if (h < 0.0 || A < 1e-12) { if (C > 0.0) return vec2(1.0, 0.0); return vec2(t0, t1); }
  h = sqrt(h);
  t0 = max(t0, (-B - h) / A); t1 = min(t1, (-B + h) / A);
  return vec2(t0, t1);
}

// number of resolvable octaves for a noise of base frequency f (cycles per world unit, ~1 feature
// per unit of noise space) under a pixel footprint fp (world units)
float octN(float f, float fp, float maxO) { return clamp(log2(0.5 / max(f * fp, 1e-7)) + 1.0, 0.0, maxO); }

// fractional-octave fbm: octaves beyond the LOD fade to the mean (0)  -> no shimmer
float fbmL(vec3 p, float oct) {
  float s = 0.0, a = 0.5;
  for (int i = 0; i < 7; i++) {
    float w = clamp(oct - float(i), 0.0, 1.0);
    if (w <= 0.0) break;
    s += a * w * snoise(p);
    p = FBM_ROT * p * 2.03 + vec3(0.17, -0.31, 0.53);
    a *= 0.5;
  }
  return s;   // ~[-1, 1]
}
// rougher fbm (gain g) for granular fields
float fbmG(vec3 p, float oct, float g) {
  float s = 0.0, a = 0.5;
  for (int i = 0; i < 7; i++) {
    float w = clamp(oct - float(i), 0.0, 1.0);
    if (w <= 0.0) break;
    s += a * w * snoise(p);
    p = FBM_ROT * p * 2.07 + vec3(0.29, 0.13, -0.41);
    a *= g;
  }
  return s;
}
// ridged noise, filaments where the noise crosses zero; octaves beyond the LOD fade to their mean
float ridgeL(vec3 p, float oct, float gain) {
  const float MEAN = 0.40;
  float s = 0.0, a = 0.5, n = 0.0;
  for (int i = 0; i < 6; i++) {
    float w = clamp(oct - float(i), 0.0, 1.0);
    float v = MEAN;
    if (w > 0.0) { v = 1.0 - abs(snoise(p)); v = mix(MEAN, v * v, w); }
    s += a * v; n += a;
    p = FBM_ROT * p * 2.07 + vec3(0.31, 0.11, -0.27);
    a *= gain;
  }
  return s / n;
}

// periodic (nearest-image) distance: x wrapped into [-lam/2, lam/2)
float wrapD(float x, float lam) { return x - lam * floor(x / lam + 0.5); }
// asymmetric gaussian bump, sigma si for x<0, so for x>0
float abump(float x, float si, float so) { return exp(-sq(x / (x < 0.0 ? si : so))); }

// ------------------------------------------------------------------ analytic gaussian line integrals
// ρ(p) = ρ0 exp(-½|S R (p-c)|²) integrated along o + d t: K * [erf(s (t - tc))] (+ const)
struct GLine { vec3 K; float s; float tc; float e; };
GLine gaussLine(vec3 o, vec3 d, vec3 c, vec3 sig, float ang, float rho0, vec3 col) {
  GLine g;
  float ca = cos(ang), sa = sin(ang);
  vec3 q = o - c;
  vec3 o1 = vec3(ca * q.x + sa * q.z, q.y, -sa * q.x + ca * q.z) / sig;
  vec3 d1 = vec3(ca * d.x + sa * d.z, d.y, -sa * d.x + ca * d.z) / sig;
  float A = max(dot(d1, d1), 1e-14), B = dot(o1, d1), C = dot(o1, o1);
  float m2 = max(C - B * B / A, 0.0);
  g.K = col * (rho0 * exp(-0.5 * m2) * sqrt(PI / (2.0 * A)));
  g.s = sqrt(0.5 * A);
  g.tc = -B / A;
  g.e = erfA(g.s * (0.0 - g.tc));
  return g;
}

// ------------------------------------------------------------------ cubic Hermite keyframe track
// 9 keys; linear extrapolation outside (the shutter can sample slightly beyond the shot)
const int NK = 9;
float hermite9(float t, float kt[NK], float v[NK], float m[NK]) {
  if (t <= kt[0]) return v[0] + m[0] * (t - kt[0]);
  if (t >= kt[NK - 1]) return v[NK - 1] + m[NK - 1] * (t - kt[NK - 1]);
  int i = 0;
  for (int k = 0; k < NK - 1; k++) if (t >= kt[k]) i = k;
  float h = kt[i + 1] - kt[i];
  float u = (t - kt[i]) / h, u2 = u * u, u3 = u2 * u;
  return (2.0 * u3 - 3.0 * u2 + 1.0) * v[i] + (u3 - 2.0 * u2 + u) * h * m[i]
       + (-2.0 * u3 + 3.0 * u2) * v[i + 1] + (u3 - u2) * h * m[i + 1];
}

#endif
