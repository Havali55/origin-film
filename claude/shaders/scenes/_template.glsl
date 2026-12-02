// =====================================================================================
//  SCENE CONTRACT (ORIGIN ENGINE)
//  - Do NOT write #version / uniforms / main(): the engine prepends the header
//    (iResolution, iTime, iDuration, iFilmTime, iFrame, iSample, iSamples, iJitter,
//     iBeat, iImpact, iRiser, iEnergy, iBar) + lib/common.glsl, and appends main().
//  - Implement:  vec4 renderScene(vec2 fragCoord)  -> linear HDR radiance in .rgb
//    (Rec.709 primaries, scene-referred; ~0.18 = mid grey, emitters may go to 100+).
//  - fragCoord is already sub-pixel jittered; the engine averages iSamples sub-frames
//    (motion blur + AA). Use rand()/ignoise() for Monte-Carlo jitter: noise converges.
//  - Must be a pure function of (fragCoord, iTime, uniforms): deterministic, no state.
// =====================================================================================

vec4 renderScene(vec2 fragCoord) {
  float t = iTime;
  vec3 ro = vec3(0.0, 0.3, 6.0 - 0.15 * t);
  mat3 cam = cameraBasis(ro, vec3(0.0), 0.05 * sin(t * 0.3));
  float fov = 40.0;
  vec3 rd = cameraRay(fragCoord, cam, fov);

  vec3 col = starfield(rd, pixelAngle(fov), 0.55, 1.0);

  // a glowing blackbody orb
  vec2 hit = raySphere(ro, rd, vec3(0.0), 1.0);
  if (hit.x > 0.0) {
    vec3 p = ro + rd * hit.x;
    vec3 n = normalize(p);
    float T = 2500.0 + 6500.0 * (0.5 + 0.5 * fbm(p * 2.0 + vec3(0.0, 0.0, t * 0.3), 5));
    col = blackbodyEmission(T, 2.0) * (0.35 + 0.65 * pow(max(dot(n, -rd), 0.0), 0.5));
  } else {
    // soft corona
    float b = dot(-ro, rd);
    float d = length(ro + rd * b);
    col += blackbody(4200.0) * 0.6 * exp(-(d - 1.0) * 3.0) * step(1.0, d);
  }
  col *= 1.0 + 2.0 * iImpact;
  return vec4(col, 1.0);
}
