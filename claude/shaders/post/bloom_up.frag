#version 430 core
// 9-tap tent upsample + add (progressive bloom reconstruction).
in vec2 vUv;
out vec4 o;
uniform sampler2D uLow;     // coarser, already-upsampled level
uniform sampler2D uHigh;    // this level's downsample
uniform vec2 uLowTexel;
uniform float uRadius;

void main() {
  vec2 r = uLowTexel * uRadius;
  vec3 s = texture(uLow, vUv).rgb * 4.0;
  s += (texture(uLow, vUv + vec2(-r.x, 0)).rgb + texture(uLow, vUv + vec2(r.x, 0)).rgb +
        texture(uLow, vUv + vec2(0, -r.y)).rgb + texture(uLow, vUv + vec2(0, r.y)).rgb) * 2.0;
  s += texture(uLow, vUv + vec2(-r.x, -r.y)).rgb + texture(uLow, vUv + vec2(r.x, -r.y)).rgb +
       texture(uLow, vUv + vec2(-r.x, r.y)).rgb + texture(uLow, vUv + vec2(r.x, r.y)).rgb;
  o = vec4(texture(uHigh, vUv).rgb + s / 16.0, 1.0);
}
