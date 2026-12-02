#version 430 core
// 13-tap downsample (Jimenez, "Next Generation Post Processing in Call of Duty: AW", 2014)
// with Karis-average on the first level to kill fireflies.
in vec2 vUv;
out vec4 o;
uniform sampler2D uSrc;
uniform vec2 uSrcTexel;
uniform int uKaris;

vec3 S(vec2 off) { return texture(uSrc, vUv + off * uSrcTexel).rgb; }
float L(vec3 c) { return dot(c, vec3(0.2126, 0.7152, 0.0722)); }

void main() {
  vec3 a = S(vec2(-2, 2)), b = S(vec2(0, 2)), c = S(vec2(2, 2));
  vec3 d = S(vec2(-2, 0)), e = S(vec2(0, 0)), f = S(vec2(2, 0));
  vec3 g = S(vec2(-2, -2)), h = S(vec2(0, -2)), i = S(vec2(2, -2));
  vec3 j = S(vec2(-1, 1)), k = S(vec2(1, 1)), l = S(vec2(-1, -1)), m = S(vec2(1, -1));
  vec3 r;
  if (uKaris == 1) {
    vec3 g0 = (j + k + l + m) * 0.25;
    vec3 g1 = (a + b + d + e) * 0.25;
    vec3 g2 = (b + c + e + f) * 0.25;
    vec3 g3 = (d + e + g + h) * 0.25;
    vec3 g4 = (e + f + h + i) * 0.25;
    float w0 = 0.5 / (1.0 + L(g0));
    float w1 = 0.125 / (1.0 + L(g1));
    float w2 = 0.125 / (1.0 + L(g2));
    float w3 = 0.125 / (1.0 + L(g3));
    float w4 = 0.125 / (1.0 + L(g4));
    r = (g0 * w0 + g1 * w1 + g2 * w2 + g3 * w3 + g4 * w4) / (w0 + w1 + w2 + w3 + w4);
  } else {
    r = e * 0.125 + (a + c + g + i) * 0.03125 + (b + d + f + h) * 0.0625 + (j + k + l + m) * 0.125;
  }
  if (any(isnan(r)) || any(isinf(r))) r = vec3(0.0);
  o = vec4(max(r, 0.0), 1.0);
}
