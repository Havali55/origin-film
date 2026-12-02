#version 430 core
// Shot transitions in linear HDR.
// kind 0 = crossfade, 1 = zoom-through (radial-blur hyperspace dissolve), 2 = flash (white-hot),
// kind 3 = dip to black, 4 = luminance burn (B appears first through A's brightest regions)
in vec2 vUv;
out vec4 o;
uniform sampler2D uA;
uniform sampler2D uB;
uniform float uP;        // progress 0..1
uniform int uKind;
uniform float uAspect;
uniform float uZoomA;    // extra scale reached by A at the end (e.g. 2.0)
uniform float uZoomB;    // starting scale of B (e.g. 0.6)
uniform float uFlash;    // peak additive exposure (linear multiplier) at mid-point
uniform vec2 uCenter;    // zoom centre in uv

float s5(float x) { x = clamp(x, 0.0, 1.0); return x * x * x * (x * (x * 6.0 - 15.0) + 10.0); }

uint pcg(uint v) { uint s = v * 747796405u + 2891336453u; uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u; return (w >> 22u) ^ w; }

// Radial (zoom) blur between scales s0..s1 about uCenter.
// Returns rgb = average over the taps that land inside the source image, a = fraction of taps that did
// (coverage). A shrunken incoming shot therefore never shows black borders: the caller shows the outgoing
// shot wherever coverage < 1.
vec4 radialSample(sampler2D tex, vec2 uv, float s0, float s1, bool maskOut) {
  vec3 acc = vec3(0.0);
  float wsum = 0.0;
  const int N = 48;
  // per-pixel jittered tap offsets: turns tap-stepping into fine noise (hidden by grain)
  uvec2 ip = uvec2(gl_FragCoord.xy);
  float j = float(pcg(ip.x * 1973u + pcg(ip.y * 9277u)) >> 8u) / 16777216.0;
  int n = abs(s1 - s0) < 1e-5 ? 1 : N;
  for (int k = 0; k < n; k++) {
    float f = (float(k) + j) / float(n);
    float s = mix(s0, s1, f);
    vec2 q = uCenter + (uv - uCenter) / s;
    float w = 1.0;
    if (maskOut) {
      vec2 e = min(q, 1.0 - q);
      // full weight anywhere inside (exact B at p = 1); taps up to 8% outside use the clamped edge
      // (invisible under the radial blur) so no thin band of A leaks along the frame edges late in
      // the transition. Earlier, the iris keeps the edge region on A anyway.
      // (A is HDR and can be 100x brighter than B, so even 0.5% leakage would draw a bright line:
      // the weight must be exactly 1 within the 4% margin.)
      w = smoothstep(-0.12, -0.04, min(e.x, e.y));
    }
    acc += texture(tex, clamp(q, 0.0, 1.0)).rgb * w;
    wsum += w;
  }
  return vec4(wsum > 1e-4 ? acc / wsum : vec3(0.0), wsum / float(n));
}

void main() {
  float p = clamp(uP, 0.0, 1.0);
  vec3 a, b;
  float w = s5(p);
  if (uKind == 1) {
    // A accelerates away (we dive into it), B decelerates into place.
    // Radial blur length is proportional to the zoom velocity, so it starts/ends at exactly zero
    // (no pop on the first/last transition frame).
    const float K = 0.11;                      // blur "shutter" in progress units
    float sa = 1.0 + uZoomA * p * p * p;
    float va = 3.0 * uZoomA * p * p;           // d(scale)/dp
    float q = 1.0 - p;
    float sb = uZoomB + (1.0 - uZoomB) * (1.0 - q * q * q);
    float vb = 3.0 * (1.0 - uZoomB) * q * q;
    a = radialSample(uA, vUv, sa, sa + va * K, false).rgb;
    vec4 bs = radialSample(uB, vUv, max(sb - vb * K, 0.05), sb, true);
    b = bs.rgb;
    // B is born in the luminous centre of A and opens outward as a soft iris (radius in units of the
    // centre->corner distance), so its shrunken frame edges are never seen; A remains outside.
    vec2 dv = (vUv - uCenter) * vec2(uAspect, 1.0);
    float dn = length(dv) / (0.5 * sqrt(uAspect * uAspect + 1.0));
    // irregular, ray-like rim instead of a clean circle (periodic in angle, slowly rotating with p)
    float ang = atan(dv.y, dv.x);
    float rim = 0.55 * sin(5.0 * ang + 1.3 + 2.0 * p) + 0.30 * sin(9.0 * ang + 4.1 - 3.0 * p)
              + 0.15 * sin(17.0 * ang + 2.2 + 5.0 * p);
    dn *= 1.0 + 0.16 * rim * (1.0 - s5(p));
    float R = 1.55 * s5((p - 0.18) / 0.62);
    float iris = 1.0 - smoothstep(R - 0.45, R, dn);
    w = iris * bs.a * s5((p - 0.15) / 0.45);
  } else {
    a = texture(uA, vUv).rgb;
    b = texture(uB, vUv).rgb;
  }
  vec3 c;
  if (uKind == 3) {
    float fa = 1.0 - s5(p / 0.5);
    float fb = s5((p - 0.5) / 0.5);
    c = a * fa + b * fb;
  } else if (uKind == 4) {
    float la = dot(a, vec3(0.2126, 0.7152, 0.0722));
    float m = clamp(p * 1.6 - 0.3 + 0.25 * log2(1.0 + la), 0.0, 1.0);
    c = mix(a, b, s5(m));
  } else {
    c = mix(a, b, w);
  }
  float flash = exp(-pow((p - 0.5) / 0.16, 2.0));
  c *= 1.0 + uFlash * flash;
  c += vec3(1.0, 0.96, 0.9) * uFlash * 0.08 * flash;
  o = vec4(c, 1.0);
}
