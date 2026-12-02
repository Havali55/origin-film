#version 430 core
// Anamorphic horizontal streak chain.
// uMode 0: threshold prefilter, 1: horizontal downsample, 2: horizontal upsample + add
in vec2 vUv;
out vec4 o;
uniform sampler2D uSrc;
uniform sampler2D uHigh;
uniform vec2 uSrcTexel;
uniform int uMode;
uniform float uThreshold;

float L(vec3 c) { return dot(c, vec3(0.2126, 0.7152, 0.0722)); }

void main() {
  if (uMode == 0) {
    vec3 c = texture(uSrc, vUv).rgb;
    float l = L(c);
    float k = max(l - uThreshold, 0.0);
    k = k * k / (k + uThreshold + 1e-4);   // soft knee
    o = vec4(c * (k / max(l, 1e-4)), 1.0);
  } else if (uMode == 1) {
    float dx = uSrcTexel.x;
    vec3 s = texture(uSrc, vUv + vec2(-1.5 * dx, 0)).rgb * 0.15 +
             texture(uSrc, vUv + vec2(-0.5 * dx, 0)).rgb * 0.35 +
             texture(uSrc, vUv + vec2( 0.5 * dx, 0)).rgb * 0.35 +
             texture(uSrc, vUv + vec2( 1.5 * dx, 0)).rgb * 0.15;
    o = vec4(s, 1.0);
  } else {
    float dx = uSrcTexel.x;
    vec3 s = texture(uSrc, vUv + vec2(-dx, 0)).rgb * 0.25 +
             texture(uSrc, vUv).rgb * 0.5 +
             texture(uSrc, vUv + vec2(dx, 0)).rgb * 0.25;
    o = vec4(texture(uHigh, vUv).rgb * 0.85 + s, 1.0);
  }
}
