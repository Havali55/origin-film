// =====================================================================================
//  ORIGIN ENGINE — shared GLSL library (GLSL 4.30 core)
//  Included automatically into every scene shader. Everything here is deterministic.
// =====================================================================================
#ifndef LIB_COMMON
#define LIB_COMMON

const float PI  = 3.14159265358979;
const float TAU = 6.28318530717959;
const float PHI = 1.61803398874989;

float saturate(float x) { return clamp(x, 0.0, 1.0); }
vec2  saturate(vec2 x)  { return clamp(x, 0.0, 1.0); }
vec3  saturate(vec3 x)  { return clamp(x, 0.0, 1.0); }
float remap(float x, float a, float b, float c, float d)  { return c + (d - c) * (x - a) / (b - a); }
float remapc(float x, float a, float b, float c, float d) { return c + (d - c) * saturate((x - a) / (b - a)); }
float luma(vec3 c) { return dot(c, vec3(0.2126, 0.7152, 0.0722)); }
float sq(float x) { return x * x; }

// ---------------------------------------------------------------- easing (input auto-clamped)
float smootherstep(float a, float b, float x) { x = saturate((x - a) / (b - a)); return x * x * x * (x * (x * 6.0 - 15.0) + 10.0); }
float easeInCubic(float x)    { x = saturate(x); return x * x * x; }
float easeOutCubic(float x)   { x = saturate(x); return 1.0 - pow(1.0 - x, 3.0); }
float easeInOutCubic(float x) { x = saturate(x); return x < 0.5 ? 4.0 * x * x * x : 1.0 - pow(-2.0 * x + 2.0, 3.0) * 0.5; }
float easeInOutSine(float x)  { x = saturate(x); return 0.5 - 0.5 * cos(PI * x); }
float easeOutExpo(float x)    { x = saturate(x); return x >= 1.0 ? 1.0 : 1.0 - pow(2.0, -10.0 * x); }
float easeInExpo(float x)     { x = saturate(x); return x <= 0.0 ? 0.0 : pow(2.0, 10.0 * x - 10.0); }
float easeInOutQuint(float x) { x = saturate(x); return x < 0.5 ? 16.0 * pow(x, 5.0) : 1.0 - pow(-2.0 * x + 2.0, 5.0) * 0.5; }
float easeOutQuart(float x)   { x = saturate(x); return 1.0 - pow(1.0 - x, 4.0); }
// Window that rises over [a,b] and falls over [c,d]
float window4(float x, float a, float b, float c, float d) { return smoothstep(a, b, x) * (1.0 - smoothstep(c, d, x)); }

// ---------------------------------------------------------------- rotations
mat2 rot2(float a) { float c = cos(a), s = sin(a); return mat2(c, s, -s, c); }
mat3 rotX(float a) { float c = cos(a), s = sin(a); return mat3(1, 0, 0, 0, c, s, 0, -s, c); }
mat3 rotY(float a) { float c = cos(a), s = sin(a); return mat3(c, 0, -s, 0, 1, 0, s, 0, c); }
mat3 rotZ(float a) { float c = cos(a), s = sin(a); return mat3(c, s, 0, -s, c, 0, 0, 0, 1); }
mat3 rotAxis(vec3 k, float a) {
  k = normalize(k); float c = cos(a), s = sin(a), t = 1.0 - c;
  return mat3(t * k.x * k.x + c,       t * k.x * k.y + s * k.z, t * k.x * k.z - s * k.y,
              t * k.x * k.y - s * k.z, t * k.y * k.y + c,       t * k.y * k.z + s * k.x,
              t * k.x * k.z + s * k.y, t * k.y * k.z - s * k.x, t * k.z * k.z + c);
}

// ---------------------------------------------------------------- hashing (PCG family, high quality)
uint  pcg(uint v) { uint s = v * 747796405u + 2891336453u; uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u; return (w >> 22u) ^ w; }
uvec2 pcg2d(uvec2 v) { v = v * 1664525u + 1013904223u; v.x += v.y * 1664525u; v.y += v.x * 1664525u; v ^= v >> 16u; v.x += v.y * 1664525u; v.y += v.x * 1664525u; v ^= v >> 16u; return v; }
uvec3 pcg3d(uvec3 v) {
  v = v * 1664525u + 1013904223u;
  v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
  v ^= v >> 16u;
  v.x += v.y * v.z; v.y += v.z * v.x; v.z += v.x * v.y;
  return v;
}
uvec4 pcg4d(uvec4 v) {
  v = v * 1664525u + 1013904223u;
  v.x += v.y * v.w; v.y += v.z * v.x; v.z += v.x * v.y; v.w += v.y * v.z;
  v ^= v >> 16u;
  v.x += v.y * v.w; v.y += v.z * v.x; v.z += v.x * v.y; v.w += v.y * v.z;
  return v;
}
float u2f(uint x) { return float(x >> 8u) * (1.0 / 16777216.0); }       // [0,1)
// Hashes of integer lattice coordinates (pass floor()'d values).
float hash11(float p) { return u2f(pcg(uint(int(p)))); }
float hash12(vec2 p)  { return u2f(pcg2d(uvec2(ivec2(p))).x); }
vec2  hash22(vec2 p)  { uvec2 h = pcg2d(uvec2(ivec2(p))); return vec2(u2f(h.x), u2f(h.y)); }
float hash13(vec3 p)  { return u2f(pcg3d(uvec3(ivec3(p))).x); }
vec3  hash33(vec3 p)  { uvec3 h = pcg3d(uvec3(ivec3(p))); return vec3(u2f(h.x), u2f(h.y), u2f(h.z)); }
vec4  hash44(vec4 p)  { uvec4 h = pcg4d(uvec4(ivec4(p))); return vec4(u2f(h.x), u2f(h.y), u2f(h.z), u2f(h.w)); }
// Hash of arbitrary (non-integer) floats via their bit patterns.
float hashf3(vec3 p) { return u2f(pcg3d(floatBitsToUint(p)).x); }

// ---------------------------------------------------------------- Monte-Carlo RNG
// The engine accumulates iSamples sub-frames per output frame (motion blur + AA).
// Use these for ray-start jitter, stochastic lights, DOF etc. — noise averages out.
uint gRng = 0u;
void  initRng(vec2 fc) { gRng = pcg(uint(fc.x) ^ pcg(uint(fc.y) ^ pcg(uint(iFrame) * 131u + uint(iSample) * 7919u + 17u))); }
float rand()  { gRng = pcg(gRng); return u2f(gRng); }
vec2  rand2() { return vec2(rand(), rand()); }
// Interleaved-gradient noise, decorrelated per frame & sub-sample (great for raymarch start offsets).
float ignoise(vec2 fc) {
  fc += 5.588238 * float(iFrame * max(iSamples, 1) + iSample);
  return fract(52.9829189 * fract(dot(fc, vec2(0.06711056, 0.00583715))));
}

// ---------------------------------------------------------------- noise
float vnoise(vec3 x) {
  vec3 i = floor(x), f = fract(x);
  vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
  float a = hash13(i), b = hash13(i + vec3(1, 0, 0)), c = hash13(i + vec3(0, 1, 0)), d = hash13(i + vec3(1, 1, 0));
  float e = hash13(i + vec3(0, 0, 1)), g = hash13(i + vec3(1, 0, 1)), h = hash13(i + vec3(0, 1, 1)), k = hash13(i + vec3(1, 1, 1));
  return mix(mix(mix(a, b, u.x), mix(c, d, u.x), u.y), mix(mix(e, g, u.x), mix(h, k, u.x), u.y), u.z) * 2.0 - 1.0;
}
vec3 _gh(vec3 p) { return hash33(p) * 2.0 - 1.0; }
// Gradient (Perlin-style) noise, range ~[-1,1]
float gnoise(vec3 x) {
  vec3 i = floor(x), f = fract(x);
  vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
  return mix(mix(mix(dot(_gh(i + vec3(0, 0, 0)), f - vec3(0, 0, 0)), dot(_gh(i + vec3(1, 0, 0)), f - vec3(1, 0, 0)), u.x),
                 mix(dot(_gh(i + vec3(0, 1, 0)), f - vec3(0, 1, 0)), dot(_gh(i + vec3(1, 1, 0)), f - vec3(1, 1, 0)), u.x), u.y),
             mix(mix(dot(_gh(i + vec3(0, 0, 1)), f - vec3(0, 0, 1)), dot(_gh(i + vec3(1, 0, 1)), f - vec3(1, 0, 1)), u.x),
                 mix(dot(_gh(i + vec3(0, 1, 1)), f - vec3(0, 1, 1)), dot(_gh(i + vec3(1, 1, 1)), f - vec3(1, 1, 1)), u.x), u.y), u.z) * 1.6;
}

// Simplex noise 3D (Ashima Arts / Stefan Gustavson, MIT). Range ~[-1,1]
vec3 _m289(vec3 x) { return x - floor(x * (1.0 / 289.0)) * 289.0; }
vec4 _m289(vec4 x) { return x - floor(x * (1.0 / 289.0)) * 289.0; }
vec4 _perm(vec4 x) { return _m289(((x * 34.0) + 10.0) * x); }
vec4 _tis(vec4 r)  { return 1.79284291400159 - 0.85373472095314 * r; }
float snoise(vec3 v) {
  const vec2 C = vec2(1.0 / 6.0, 1.0 / 3.0);
  const vec4 D = vec4(0.0, 0.5, 1.0, 2.0);
  vec3 i  = floor(v + dot(v, C.yyy));
  vec3 x0 = v - i + dot(i, C.xxx);
  vec3 g  = step(x0.yzx, x0.xyz);
  vec3 l  = 1.0 - g;
  vec3 i1 = min(g.xyz, l.zxy);
  vec3 i2 = max(g.xyz, l.zxy);
  vec3 x1 = x0 - i1 + C.xxx;
  vec3 x2 = x0 - i2 + C.yyy;
  vec3 x3 = x0 - D.yyy;
  i = _m289(i);
  vec4 p = _perm(_perm(_perm(i.z + vec4(0.0, i1.z, i2.z, 1.0)) + i.y + vec4(0.0, i1.y, i2.y, 1.0)) + i.x + vec4(0.0, i1.x, i2.x, 1.0));
  float n_ = 0.142857142857;
  vec3 ns = n_ * D.wyz - D.xzx;
  vec4 j  = p - 49.0 * floor(p * ns.z * ns.z);
  vec4 x_ = floor(j * ns.z);
  vec4 y_ = floor(j - 7.0 * x_);
  vec4 x  = x_ * ns.x + ns.yyyy;
  vec4 y  = y_ * ns.x + ns.yyyy;
  vec4 h  = 1.0 - abs(x) - abs(y);
  vec4 b0 = vec4(x.xy, y.xy);
  vec4 b1 = vec4(x.zw, y.zw);
  vec4 s0 = floor(b0) * 2.0 + 1.0;
  vec4 s1 = floor(b1) * 2.0 + 1.0;
  vec4 sh = -step(h, vec4(0.0));
  vec4 a0 = b0.xzyw + s0.xzyw * sh.xxyy;
  vec4 a1 = b1.xzyw + s1.xzyw * sh.zzww;
  vec3 p0 = vec3(a0.xy, h.x), p1 = vec3(a0.zw, h.y), p2 = vec3(a1.xy, h.z), p3 = vec3(a1.zw, h.w);
  vec4 nrm = _tis(vec4(dot(p0, p0), dot(p1, p1), dot(p2, p2), dot(p3, p3)));
  p0 *= nrm.x; p1 *= nrm.y; p2 *= nrm.z; p3 *= nrm.w;
  vec4 m = max(0.5 - vec4(dot(x0, x0), dot(x1, x1), dot(x2, x2), dot(x3, x3)), 0.0);
  m = m * m;
  return 105.0 * dot(m * m, vec4(dot(p0, x0), dot(p1, x1), dot(p2, x2), dot(p3, x3)));
}

const mat3 FBM_ROT = mat3(0.00, 0.80, 0.60, -0.80, 0.36, -0.48, -0.60, -0.48, 0.64);
float fbm(vec3 p, int octaves) {
  float s = 0.0, a = 0.5, n = 0.0;
  for (int i = 0; i < octaves; i++) { s += a * snoise(p); n += a; p = FBM_ROT * p * 2.03 + 0.17; a *= 0.5; }
  return s / n;
}
float fbmRidged(vec3 p, int octaves) {
  float s = 0.0, a = 0.5, n = 0.0;
  for (int i = 0; i < octaves; i++) { s += a * (1.0 - abs(snoise(p))); n += a; p = FBM_ROT * p * 2.03 + 0.17; a *= 0.5; }
  return s / n;
}
// Worley / cellular. Returns (F1, F2) distances.
vec2 worley(vec3 p) {
  vec3 i = floor(p), f = fract(p);
  float d1 = 8.0, d2 = 8.0;
  for (int z = -1; z <= 1; z++) for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
    vec3 o = vec3(x, y, z);
    vec3 r = o + hash33(i + o) - f;
    float d = dot(r, r);
    if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
  }
  return sqrt(vec2(d1, d2));
}
// Domain-warp helper
vec3 warp3(vec3 p, float amt) { return p + amt * vec3(snoise(p + 11.3), snoise(p + 37.1), snoise(p + 71.9)); }

// ---------------------------------------------------------------- SDF helpers
float smin(float a, float b, float k) { float h = max(k - abs(a - b), 0.0) / k; return min(a, b) - h * h * k * 0.25; }
float smax(float a, float b, float k) { return -smin(-a, -b, k); }
float sdSphere(vec3 p, float r) { return length(p) - r; }
float sdBox(vec3 p, vec3 b) { vec3 q = abs(p) - b; return length(max(q, 0.0)) + min(max(q.x, max(q.y, q.z)), 0.0); }
float sdTorus(vec3 p, vec2 t) { vec2 q = vec2(length(p.xz) - t.x, p.y); return length(q) - t.y; }
float sdCapsule(vec3 p, vec3 a, vec3 b, float r) { vec3 pa = p - a, ba = b - a; float h = saturate(dot(pa, ba) / dot(ba, ba)); return length(pa - ba * h) - r; }
vec2 raySphere(vec3 ro, vec3 rd, vec3 c, float r) { // returns (t0,t1) or (-1,-1)
  vec3 oc = ro - c; float b = dot(oc, rd); float cc = dot(oc, oc) - r * r; float h = b * b - cc;
  if (h < 0.0) return vec2(-1.0); h = sqrt(h); return vec2(-b - h, -b + h);
}

// ---------------------------------------------------------------- camera
// Returns basis with columns (right, up, forward).
mat3 cameraBasis(vec3 ro, vec3 ta, float roll) {
  vec3 f = normalize(ta - ro);
  vec3 r = normalize(cross(f, vec3(0.0, 1.0, 0.0)));
  if (any(isnan(r))) r = vec3(1.0, 0.0, 0.0);
  vec3 u = cross(r, f);
  float c = cos(roll), s = sin(roll);
  return mat3(r * c + u * s, -r * s + u * c, f);
}
// Primary ray for (already jittered) fragment coordinate. fovY in degrees (vertical).
vec3 cameraRay(vec2 fc, mat3 cam, float fovY) {
  vec2 p = (2.0 * fc - iResolution) / iResolution.y;
  return normalize(cam * vec3(p * tan(radians(fovY) * 0.5), 1.0));
}
// Angular size of one pixel (radians) — use for analytic anti-aliasing of point lights / stars.
float pixelAngle(float fovY) { return 2.0 * tan(radians(fovY) * 0.5) / iResolution.y; }
// Thin-lens depth of field. aperture = lens radius (world units). Converges over the engine's sub-samples.
void thinLens(inout vec3 ro, inout vec3 rd, mat3 cam, float aperture, float focusDist) {
  vec2 u = rand2();
  float r = sqrt(u.x) * aperture, a = TAU * u.y;
  vec3 fp = ro + rd * (focusDist / dot(rd, cam[2]));
  ro += cam * vec3(r * cos(a), r * sin(a), 0.0);
  rd = normalize(fp - ro);
}

// ---------------------------------------------------------------- physically-based colour
// Planckian locus (Kim et al. 2002) -> linear Rec.709, normalised to luminance 1.
vec3 blackbody(float T) {
  T = clamp(T, 1667.0, 25000.0);
  float t = 1000.0 / T, t2 = t * t, t3 = t2 * t;
  float x = T <= 4000.0 ? (-0.2661239 * t3 - 0.2343589 * t2 + 0.8776956 * t + 0.179910)
                        : (-3.0258469 * t3 + 2.1070379 * t2 + 0.2226347 * t + 0.240390);
  float x2 = x * x, x3 = x2 * x;
  float y = T <= 2222.0 ? (-1.1063814 * x3 - 1.34811020 * x2 + 2.18555832 * x - 0.20219683)
          : T <= 4000.0 ? (-0.9549476 * x3 - 1.37418593 * x2 + 2.09137015 * x - 0.16748867)
                        : ( 3.0817580 * x3 - 5.87338670 * x2 + 3.75112997 * x - 0.37001483);
  vec3 XYZ = vec3(x / y, 1.0, (1.0 - x - y) / y);
  vec3 rgb = mat3(3.2404542, -0.9692660, 0.0556434,
                  -1.5371385, 1.8760108, -0.2040259,
                  -0.4985314, 0.0415560, 1.0572252) * XYZ;
  return max(rgb, 0.0);
}
// Blackbody with physically scaled brightness relative to 6500K (Stefan–Boltzmann T^4), softened.
vec3 blackbodyEmission(float T, float scale) { return blackbody(T) * scale * pow(T / 6500.0, 4.0); }

// ---------------------------------------------------------------- starfield
// Pin-sharp, flux-preserving stars (resolution independent, converge with engine AA).
// rd: view dir, pixAng: pixelAngle(fov), density: 0..1 probability per cell, gain: brightness
// Cube-face cell grid, 3x3 neighbourhood search => no clipping at any resolution / FOV.
vec3 _faceDir(int face, vec2 uv) {
  if (face == 0) return normalize(vec3( 1.0, uv.x, uv.y));
  if (face == 1) return normalize(vec3(-1.0, uv.x, uv.y));
  if (face == 2) return normalize(vec3(uv.x,  1.0, uv.y));
  if (face == 3) return normalize(vec3(uv.x, -1.0, uv.y));
  if (face == 4) return normalize(vec3(uv.x, uv.y,  1.0));
  return normalize(vec3(uv.x, uv.y, -1.0));
}
vec3 _starLayer(vec3 rd, float N, float pixAng, float density, float gain, uint seed) {
  vec3 a = abs(rd);
  int face; vec2 uv;
  if (a.x >= a.y && a.x >= a.z)  { face = rd.x > 0.0 ? 0 : 1; uv = rd.yz / a.x; }
  else if (a.y >= a.z)           { face = rd.y > 0.0 ? 2 : 3; uv = rd.xz / a.y; }
  else                           { face = rd.z > 0.0 ? 4 : 5; uv = rd.xy / a.z; }
  vec2 id = floor((uv * 0.5 + 0.5) * N);
  float sigma = max(pixAng * 0.62, 1e-6);
  float norm = (pixAng * pixAng) / (TAU * sigma * sigma);
  vec3 col = vec3(0.0);
  for (int j = -1; j <= 1; j++) for (int i = -1; i <= 1; i++) {
    vec2 c = id + vec2(i, j);
    if (c.x < 0.0 || c.y < 0.0 || c.x >= N || c.y >= N) continue;
    uvec3 h = pcg3d(uvec3(uint(c.x), uint(c.y), uint(face) + seed * 16u));
    if (u2f(h.x) > density) continue;
    vec2 sp = (c + vec2(u2f(h.y), u2f(h.z))) / N * 2.0 - 1.0;
    vec3 sd = _faceDir(face, sp);
    float d2 = dot(rd - sd, rd - sd);
    if (d2 > 25.0 * sigma * sigma) continue;
    float rr = u2f(pcg(h.z ^ 0x68E31DA4u));
    float flux = gain * 0.035 * pow(max(rr, 1e-3), -1.35);           // power-law magnitudes
    float T = mix(2800.0, 14000.0, pow(u2f(pcg(h.y ^ 0x1B56C4E9u)), 1.8));
    vec3 sc = mix(vec3(1.0), blackbody(T), 0.75);
    col += sc * min(flux, 60.0) * exp(-d2 / (2.0 * sigma * sigma)) * norm;
  }
  return col;
}
// density: 0..1 (fraction of cells holding a star), gain: overall brightness (1 = natural).
vec3 starfield(vec3 rd, float pixAng, float density, float gain) {
  vec3 c = vec3(0.0);
  c += _starLayer(rd,                         90.0, pixAng, density, gain,        1u);
  c += _starLayer(rotY(1.3) * rotX(0.7) * rd, 140.0, pixAng, density, gain * 0.7, 2u);
  c += _starLayer(rotZ(2.1) * rotY(0.4) * rd, 220.0, pixAng, density, gain * 0.5, 3u);
  return c;
}

#endif
