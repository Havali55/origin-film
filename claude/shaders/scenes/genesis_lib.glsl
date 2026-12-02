// =====================================================================================
//  genesis_lib — helpers for shot "genesis"
// =====================================================================================
#ifndef GENESIS_LIB
#define GENESIS_LIB

float lin01(float x, float a, float b) { return clamp((x - a) / (b - a), 0.0, 1.0); }
vec4  h4(ivec4 p) { uvec4 h = pcg4d(uvec4(p)); return vec4(h >> 8u) * (1.0 / 16777216.0); }

// erf approximation (Winitzki), |err| < 2e-3
float erfA(float x) {
  float x2 = x * x;
  const float a = 0.147;
  float v = sqrt(1.0 - exp(-x2 * (1.2732395 + a * x2) / (1.0 + a * x2)));
  return x < 0.0 ? -v : v;
}

// line integral of a 3D gaussian exp(-|x-c|^2/w^2) along the ray ro + rd*s, s in [0, inf)
float gaussLine(vec3 ro, vec3 rd, vec3 c, float w) {
  vec3 oc = c - ro;
  float b = dot(oc, rd);
  float d2 = max(dot(oc, oc) - b * b, 0.0);
  return 0.8862269 * w * exp(-d2 / (w * w)) * (1.0 + erfA(b / w));
}
// line integral of 1/(|x-c|^2 + e^2) along the ray, s in [0, smax]
float invSqLine(vec3 ro, vec3 rd, vec3 c, float e, float smax) {
  vec3 oc = c - ro;
  float b = dot(oc, rd);
  float h2 = max(dot(oc, oc) - b * b, 0.0) + e * e;
  float h = sqrt(h2);
  return (atan((smax - b) / h) - atan(-b / h)) / h;
}

// Simplex noise 3D with analytic gradient (same lattice/normalisation as common.glsl snoise).
// returns (value, d/dx, d/dy, d/dz)
vec4 snoiseD(vec3 v) {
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
  vec4 m  = max(0.5 - vec4(dot(x0, x0), dot(x1, x1), dot(x2, x2), dot(x3, x3)), 0.0);
  vec4 m2 = m * m;
  vec4 m4 = m2 * m2;
  vec4 pdx = vec4(dot(p0, x0), dot(p1, x1), dot(p2, x2), dot(p3, x3));
  vec4 tmp = m2 * m * pdx;
  vec3 grad = -8.0 * (tmp.x * x0 + tmp.y * x1 + tmp.z * x2 + tmp.w * x3);
  grad += m4.x * p0 + m4.y * p1 + m4.z * p2 + m4.w * p3;
  return 105.0 * vec4(dot(m4, pdx), grad);
}

#endif
