// =====================================================================================
//  ORIGIN - shot "world" - helper library (atmosphere optics, BRDFs, noise utilities)
//  Units: kilometres. Planet centred at the origin.
// =====================================================================================
#ifndef WORLD_LIB
#define WORLD_LIB

// ---------------------------------------------------------------- planet / atmosphere
const float RP  = 4200.0;                 // planet radius (a slightly small ocean world)
const float RA  = RP + 120.0;             // top of the scattering atmosphere
const float HR  = 8.5;                    // Rayleigh scale height
const float HM  = 1.3;                    // maritime boundary-layer aerosol scale height
const float HH  = 7.0;                    // background (free-troposphere / stratospheric) haze
const vec3  BR  = vec3(5.802e-3, 13.558e-3, 33.1e-3);   // Rayleigh scattering /km at sea level
const float BMS = 3.6e-3;                                // boundary-layer aerosol scattering /km
const float BME = 4.0e-3;                                // boundary-layer aerosol extinction /km
const float BHS = 2.6e-4;                                // haze scattering /km
const float BHE = 2.9e-4;                                // haze extinction /km
const vec3  BOZ = vec3(0.650e-3, 1.881e-3, 0.085e-3);   // ozone absorption /km (Chappuis band)
const vec3  BRX = BR + BOZ * 1.3;                        // air-column extinction incl. ozone

const vec3  SUN_COL = vec3(1.0, 0.975, 0.94);
const float SUN_RAD = 0.004654;           // angular radius of the sun (rad)

// ---------------------------------------------------------------- small utilities
// fbm with a fractional octave count (smooth LOD fade of the last octave), unnormalised
float fbmL(vec3 p, float oct) {
  float s = 0.0, a = 0.5;
  for (int i = 0; i < 10; i++) {
    float w = clamp(oct - float(i), 0.0, 1.0);
    if (w <= 0.0) break;
    s += a * w * snoise(p);
    p = FBM_ROT * p * 2.03 + 0.17;
    a *= 0.5;
  }
  return s;
}
// billowy fbm in [0,1], fractional octaves
float fbmB(vec3 p, float oct) {
  float s = 0.0, a = 0.5, n = 0.0;
  for (int i = 0; i < 9; i++) {
    float w = clamp(oct - float(i), 0.0, 1.0);
    if (w <= 0.0) break;
    float v = 1.0 - abs(snoise(p));
    s += a * w * v * v;
    n += a * w;
    p = FBM_ROT * p * 2.07 + 0.31;
    a *= 0.5;
  }
  return n > 0.0 ? s / n : 0.0;
}
// integral of smoothstep(a,b,x) from -inf to t  (C2 ramp for velocity profiles)
float rampInt(float t, float a, float b) {
  float w = b - a, x = (t - a) / w;
  if (x <= 0.0) return 0.0;
  if (x >= 1.0) return w * (x - 0.5);
  return w * (x * x * x - 0.5 * x * x * x * x);
}
// numerically robust ray-sphere (centre at origin); returns (t0,t1) or (-1,-1)
vec2 sphere(vec3 ro, vec3 rd, float r) {
  float b = dot(ro, rd);
  vec3 qc = ro - b * rd;
  float d = length(qc);
  float h = (r - d) * (r + d);
  if (h < 0.0) return vec2(-1.0);
  h = sqrt(h);
  return vec2(-b - h, -b + h);
}
vec3 rotAround(vec3 v, vec3 k, float a) {        // Rodrigues, k unit
  float c = cos(a), s = sin(a);
  return v * c + cross(k, v) * s + k * dot(k, v) * (1.0 - c);
}
// cellular noise (F1, F2) with a small cell search; p in cell units
vec2 cells3(vec3 p) {
  vec3 i = floor(p), f = fract(p);
  float d1 = 8.0, d2 = 8.0;
  for (int z = -1; z <= 1; z++) for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
    vec3 o = vec3(x, y, z);
    vec3 r = o + 0.15 + 0.7 * hash33(i + o) - f;
    float d = dot(r, r);
    if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
  }
  return sqrt(vec2(d1, d2));
}

// ---------------------------------------------------------------- optical depth (Chapman)
// exp(y^2) erfc(y), y >= 0  (bounded-form approximation, < 0.5 % error)
float erfcxA(float y) {
  float k = 2.0 - 0.727 / (1.0 + 1.1 * y);
  return 1.1283792 / (y + sqrt(y * y + k));
}
// air column (km of sea-level-density air) from radius r along cos-zenith mu >= 0 to space
float colUp(float r, float mu, float H) {
  float X = r / H;
  return H * exp(-(r - RP) / H) * sqrt(1.5707963 * X) * erfcxA(sqrt(0.5 * X) * mu);
}
// any direction: downward rays pass the perigee (rays into the planet -> enormous column = shadow)
float colAny(float r, float mu, float H) {
  if (mu >= 0.0) return colUp(r, mu, H);
  float r0 = r * sqrt(max(1.0 - mu * mu, 0.0));
  float h0 = max(r0 - RP, -22.0 * H);
  return 2.0 * H * exp(-h0 / H) * sqrt(1.5707963 * r0 / H) - colUp(r, -mu, H);
}
vec3 transAtm(float r, float mu) {
  return exp(-(BRX * colAny(r, mu, HR) + BME * colAny(r, mu, HM) + BHE * colAny(r, mu, HH)));
}

// ---------------------------------------------------------------- phase functions
float phaseR(float c) { return 0.0596831 * (1.0 + c * c); }
float phaseHG(float c, float g) { float g2 = g * g; return 0.0795775 * (1.0 - g2) / pow(max(1.0 + g2 - 2.0 * g * c, 1e-6), 1.5); }
float phaseM(float c) {   // maritime aerosol: Cornette-Shanks body + narrow solar-aureole lobe
  const float g = 0.76, g2 = g * g;
  float cs = 0.1193662 * (1.0 - g2) * (1.0 + c * c) / ((2.0 + g2) * pow(max(1.0 + g2 - 2.0 * g * c, 1e-5), 1.5));
  return 0.88 * cs + 0.12 * phaseHG(c, 0.97);
}

// ---------------------------------------------------------------- sea-surface glint (Cox-Munk)
float G1b(float c, float m) { float a = c / (m * sqrt(max(1.0 - c * c, 1e-7))); return a < 1.6 ? (3.535 * a + 2.181 * a * a) / (1.0 + 2.276 * a + 2.577 * a * a) : 1.0; }
// radiance per unit solar irradiance, Beckmann slope variance sig2, Smith shadowing, Fresnel (n=1.34)
float glintBRDF(vec3 n, vec3 v, vec3 l, float sig2) {
  float nl = dot(n, l), nv = dot(n, v);
  if (nl <= 0.0 || nv <= 0.0) return 0.0;
  vec3 h = normalize(v + l);
  float nh = max(dot(n, h), 1e-4), vh = max(dot(v, h), 0.0);
  float F = 0.021 + 0.979 * pow(1.0 - vh, 5.0);
  float c2 = nh * nh;
  float D = exp(-(1.0 - c2) / (c2 * sig2)) / (PI * sig2 * c2 * c2);
  float m = sqrt(sig2);
  return F * D * G1b(nv, m) * G1b(nl, m) / (4.0 * nv);
}

#endif
