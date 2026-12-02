#version 430 core
// Final composite: lens (distortion + lateral CA) -> bloom / streak / halation -> exposure & WB ->
// optical vignette -> AgX display transform -> ASC-CDL look -> titles -> film grain -> dither -> letterbox
in vec2 vUv;
out vec4 o;

uniform sampler2D uScene;
uniform sampler2D uBloom;
uniform sampler2D uBloomSmall;
uniform sampler2D uStreak;
uniform sampler2D uTitle;
uniform int   uHasTitle;
uniform vec2  uOutRes;
uniform vec4  uRect;          // active image rect in output pixels (x, y, w, h), origin bottom-left
uniform float uExposure;
uniform vec3  uWB;
uniform float uBloomStrength;
uniform float uBloomLevels;
uniform float uStreakStrength;
uniform vec3  uStreakTint;
uniform float uHalation;
uniform float uCA;
uniform float uDistort;
uniform float uVignette;
uniform vec3  uSlope;
uniform vec3  uOffset;
uniform vec3  uPower;
uniform float uSat;
uniform float uGrain;
uniform float uGrainSize;
uniform float uFade;
uniform int   uFrame;
uniform float uDither;
uniform float uTitleGlow;

// ---------------------------------------------------------------- AgX (Troy Sobotka; fit by B. Wrensch)
vec3 agxContrast(vec3 x) {
  vec3 x2 = x * x, x4 = x2 * x2;
  return 15.5 * x4 * x2 - 40.14 * x4 * x + 31.96 * x4 - 6.868 * x2 * x + 0.4298 * x2 + 0.1191 * x - 0.00232;
}
vec3 agx(vec3 v) {
  const mat3 M = mat3(0.842479062253094, 0.0423282422610123, 0.0423756549057051,
                      0.0784335999999992, 0.878468636469772, 0.0784336,
                      0.0792237451477643, 0.0791661274605434, 0.879142973793104);
  const float lo = -12.47393, hi = 4.026069;
  v = M * v;
  v = clamp(log2(max(v, 1e-10)), lo, hi);
  v = (v - lo) / (hi - lo);
  return agxContrast(v);
}
vec3 agxOut(vec3 v) {
  const mat3 Mi = mat3(1.19687900512017, -0.0528968517574562, -0.0529716355144438,
                       -0.0980208811401368, 1.15190312990417, -0.0980434501171241,
                       -0.0990297440797205, -0.0989611768448433, 1.15107367264116);
  return Mi * v;
}

// ---------------------------------------------------------------- noise for grain / dither
uint pcg(uint v) { uint s = v * 747796405u + 2891336453u; uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u; return (w >> 22u) ^ w; }
float h2(ivec2 p, uint k) { return float(pcg(uint(p.x) * 1973u + pcg(uint(p.y) * 9277u + k)) >> 8u) / 16777216.0; }
float gauss(ivec2 p, uint k) { // approx N(0,1) from 4 uniforms (Irwin–Hall)
  return (h2(p, k) + h2(p, k + 101u) + h2(p, k + 202u) + h2(p, k + 303u) - 2.0) * 1.7320508;
}
float grainNoise(vec2 x, uint k) { // smooth (bilinear) gaussian lattice noise -> organic grain clumps
  vec2 i = floor(x), f = fract(x);
  f = f * f * (3.0 - 2.0 * f);
  ivec2 ii = ivec2(i);
  float a = gauss(ii, k), b = gauss(ii + ivec2(1, 0), k), c = gauss(ii + ivec2(0, 1), k), d = gauss(ii + ivec2(1, 1), k);
  return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

void main() {
  vec2 fc = gl_FragCoord.xy;
  vec2 p = (fc - uRect.xy) / uRect.zw;
  if (p.x < 0.0 || p.y < 0.0 || p.x > 1.0 || p.y > 1.0) { o = vec4(0.0, 0.0, 0.0, 1.0); return; }

  float aspect = uRect.z / uRect.w;
  vec2 d = p - 0.5;
  vec2 da = d * vec2(aspect, 1.0);
  float r2 = dot(da, da);
  float r2c = 0.25 * (aspect * aspect + 1.0);
  float rn = r2 / r2c;                                     // 0 centre .. 1 corner

  // Lens distortion (barrel), normalised so the corners stay in frame
  float f = (1.0 + uDistort * r2) / (1.0 + uDistort * r2c);
  vec2 uv = 0.5 + d * f;

  // Lateral chromatic aberration: per-channel magnification
  vec3 scene;
  scene.r = texture(uScene, 0.5 + (uv - 0.5) * (1.0 + uCA * rn)).r;
  scene.g = texture(uScene, uv).g;
  scene.b = texture(uScene, 0.5 + (uv - 0.5) * (1.0 - uCA * rn)).b;

  vec3 bloom = texture(uBloom, uv).rgb / uBloomLevels;
  vec3 hdr = mix(scene, bloom, uBloomStrength);
  hdr += texture(uStreak, uv).rgb * uStreakTint * uStreakStrength;
  vec3 hal = texture(uBloomSmall, uv).rgb;
  hdr += hal * vec3(1.0, 0.30, 0.12) * uHalation;

  // Exposure, white balance, master fade — all in linear light
  hdr *= exp2(uExposure) * uWB * uFade;
  // Natural optical vignette (cos^4-like falloff)
  hdr *= pow(1.0 / (1.0 + uVignette * rn), 2.0);

  // Display transform + look
  vec3 c = agxOut(agx(max(hdr, 0.0)));
  c = max(c, 0.0);
  c = pow(max(c * uSlope + uOffset, 0.0), uPower);
  float l = dot(c, vec3(0.2126, 0.7152, 0.0722));
  c = max(l + uSat * (c - l), 0.0);

  // Titles (display-referred, premultiplied, top-down texture)
  if (uHasTitle == 1) {
    vec4 t = texture(uTitle, vec2(fc.x / uOutRes.x, 1.0 - fc.y / uOutRes.y));
    c = c * (1.0 - t.a) + t.rgb;
  }

  // Film grain: luminance-weighted, slightly chromatic, organic clumps
  if (uGrain > 0.0) {
    vec2 gx = fc / max(uGrainSize, 0.5);
    uint k = uint(uFrame) * 7u + 11u;
    float gm = grainNoise(gx, k);
    vec3 gc = vec3(grainNoise(gx + 17.3, k + 1u), grainNoise(gx + 41.7, k + 2u), grainNoise(gx + 73.1, k + 3u));
    vec3 g = gm * 0.82 + gc * 0.18;
    float lw = clamp(dot(c, vec3(0.2126, 0.7152, 0.0722)), 0.0, 1.0);
    float amt = uGrain * (0.25 + 3.0 * lw * (1.0 - lw)) * (0.6 + 0.4 * sqrt(lw));
    c += g * amt;
  }

  // TPDF dither (output quantisation)
  ivec2 ip = ivec2(fc);
  uint kd = uint(uFrame) * 13u + 5u;
  c += (vec3(h2(ip, kd), h2(ip, kd + 1u), h2(ip, kd + 2u)) - vec3(h2(ip, kd + 3u), h2(ip, kd + 4u), h2(ip, kd + 5u))) * uDither;

  o = vec4(clamp(c, 0.0, 1.0), 1.0);
}
