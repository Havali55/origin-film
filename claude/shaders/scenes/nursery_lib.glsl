// =====================================================================================
//  ORIGIN - nursery_lib.glsl : geometry, noise, light, star & camera helpers for "nursery"
// =====================================================================================
#ifndef NURSERY_LIB
#define NURSERY_LIB

float max3(vec3 v) { return max(v.x, max(v.y, v.z)); }

// ------------------------------------------------ cue timing (shot-local seconds)
const float T_RISE = 4.6;     // riser into the ignition
const float T_IGN  = 6.85;    // star ignition (iImpact 0.7)
const float T_PUSH = 8.6;     // riser into the zoom-through
const float T_CUT  = 10.6;    // zoom-through cut

// ------------------------------------------------ palette (linear Rec.709)
const vec3 OIII_COL = vec3(0.10, 0.78, 0.80);   // [O III] 501 nm, teal
const vec3 HA_COL   = vec3(1.00, 0.50, 0.20);   // H-alpha (Hubble-palette amber)
const vec3 SII_COL  = vec3(0.92, 0.26, 0.09);   // [S II], rust
const vec3 DUST_ALB = vec3(0.60, 0.43, 0.29);   // umber dust single-scattering albedo
const vec3 EXT      = vec3(0.80, 1.00, 1.24);   // reddening: relative extinction per channel

// ------------------------------------------------ world layout (1 unit ~ 0.1 ly)
const vec3 LDIR = normalize(vec3(0.30, 0.92, 0.20));   // towards the ionising cluster (overhead, beyond)
const vec3 HC   = vec3(0.0);                            // hero pillar head centre
const float HR  = 4.0;                                  // hero head radius
const vec3 STAR = vec3(0.4, 0.5, -2.0);                 // protostar, inside the camera-facing head
const vec3 APPR = normalize(vec3(-0.16, -0.05, -1.0));  // final approach direction (star -> camera)
const vec3 JDIR = normalize(vec3(0.88, 0.38, 0.26));    // bipolar jet axis

const float SIG_D  = 3.2;     // dust extinction (G) at rho = 1, per unit
const float AMP    = 1.1;     // displacement amplitude of the dust surface
const float SHELL  = 2.6;     // base-SDF distance beyond which no dust can exist
const float DSCALE = 0.17;    // base frequency of the dust noise
const float Z_FAR  = 135.0;
#ifndef IGN_FLASH
#define IGN_FLASH 7.0
#endif
#ifndef OCT_GAIN
#define OCT_GAIN 0.45
#endif
#ifndef ANISO
#define ANISO 0.6
#endif
#ifndef RAMP0
#define RAMP0 -0.15
#endif
#ifndef RAMP1
#define RAMP1 0.85
#endif   // near volume ends at this z plane; the far field takes over

// pillar heads (xyz, radius): long-range shadows are analytic cylinders behind each head
const int NP = 7;
const vec4 PH[7] = vec4[7](
  vec4(0.0, 0.0, 0.0, 4.0),         // hero
  vec4(-26.0, -3.0, -34.0, 3.0),    // foreground left (passes the camera)
  vec4(16.0, -3.0, -12.0, 3.2),     // right, in front of the hero
  vec4(42.0, 22.0, 72.0, 6.0),      // far right, big
  vec4(-36.0, 14.0, 45.0, 3.5),     // far left
  vec4(13.0, 27.0, 112.0, 4.0),     // far background
  vec4(-11.0, 19.0, 96.0, 3.0));    // far background

// ------------------------------------------------ SDF primitives
float sdRoundCone(vec3 p, vec3 a, vec3 b, float r1, float r2) {
  vec3 ba = b - a;
  float l2 = dot(ba, ba);
  float rr = r1 - r2;
  float a2 = l2 - rr * rr;
  float il2 = 1.0 / l2;
  vec3 pa = p - a;
  float y = dot(pa, ba);
  float z = y - l2;
  vec3 xv = pa * l2 - ba * y;
  float x2 = dot(xv, xv);
  float y2 = y * y * l2;
  float z2 = z * z * l2;
  float k = sign(rr) * rr * rr * x2;
  if (sign(z) * a2 * z2 > k) return sqrt(x2 + z2) * il2 - r2;
  if (sign(y) * a2 * y2 < k) return sqrt(x2 + y2) * il2 - r1;
  return (sqrt(x2 * a2 * il2) + y * rr) * il2 - r1;
}
float sdSeg(vec3 p, vec3 a, vec3 b) {
  vec3 pa = p - a, ba = b - a;
  float h = saturate(dot(pa, ba) / dot(ba, ba));
  return length(pa - ba * h);
}

// One pillar: a bent chain of round cones hanging from its head along -LDIR (pillars are the
// shadow tails of dense heads, so their axes point at the ionising cluster).
// h = head centre, s = head radius, len = length, b1/b2 = lateral bends.
// Far away it returns a conservative lower bound (only when that bound exceeds every consumer's range).
float pillar(vec3 p, vec3 h, float s, float len, vec3 b1, vec3 b2) {
  vec3 a4 = h - LDIR * len + b2 * 0.4;
  float bound = sdSeg(p, h, a4) - (1.7 * s + max(length(b1), length(b2)) + 1.0);
  if (bound > 6.0) return bound;
  vec3 a1 = h - LDIR * (0.15 * len) + b1 * 0.35;
  vec3 a2 = h - LDIR * (0.40 * len) + b1;
  vec3 a3 = h - LDIR * (0.68 * len) + b2;
  float d = sdRoundCone(p, h, a1, s, 0.68 * s);
  d = smin(d, sdRoundCone(p, a1, a2, 0.68 * s, 0.84 * s), 0.9 * s);
  d = smin(d, sdRoundCone(p, a2, a3, 0.84 * s, 1.10 * s), 1.0 * s);
  d = smin(d, sdRoundCone(p, a3, a4, 1.10 * s, 1.65 * s), 1.3 * s);
  return d;
}

// finger + evaporating gaseous globule (EGG) at its tip, pointing at the cluster
float finger(vec3 p, vec3 a, float len, float r0, float r1) {
  vec3 b = a + LDIR * len;
  float bound = sdSeg(p, a, b + LDIR * (r1 * 3.0)) - r0 - 1.0;
  if (bound > 6.0) return bound;
  float d = sdRoundCone(p, a, b, r0, r1);
  d = smin(d, length(p - (b + LDIR * (r1 * 1.9))) - r1 * 1.05, 0.35 * r1);
  return d;
}

// all pillars
float pillars(vec3 p) {
  float d = pillar(p, PH[0].xyz, PH[0].w, 64.0, vec3(1.1, 0.0, 0.6), vec3(-1.6, 0.0, 1.2));       // hero
  d = smin(d, finger(p, HC + vec3(-2.6, 2.3, 0.8), 2.8, 1.10, 0.55), 0.9);                          // head fingers
  d = smin(d, finger(p, HC + vec3(2.6, 2.2, -0.4), 1.8, 0.85, 0.45), 0.7);
  d = smin(d, finger(p, HC - LDIR * 15.0 + vec3(3.9, 0.0, -0.8), 6.0, 1.6, 0.8), 1.4);             // shoulder finger
  d = min(d, pillar(p, PH[1].xyz, PH[1].w, 52.0, vec3(0.9, 0.0, -0.7), vec3(-1.2, 0.0, 0.9)));     // foreground left
  d = min(d, finger(p, PH[1].xyz + vec3(3.4, -8.0, 0.5), 4.0, 1.2, 0.6));
  d = min(d, pillar(p, PH[2].xyz, PH[2].w, 56.0, vec3(-0.8, 0.0, 0.5), vec3(1.0, 0.0, -0.6)));     // right, near
  d = min(d, finger(p, PH[2].xyz + vec3(-2.2, 1.6, 0.3), 2.2, 0.9, 0.45));
  d = min(d, pillar(p, PH[3].xyz, PH[3].w, 90.0, vec3(1.5, 0.0, 0.0), vec3(-2.0, 0.0, 1.2)));      // far right
  d = min(d, pillar(p, PH[4].xyz, PH[4].w, 70.0, vec3(-0.8, 0.0, 0.4), vec3(1.0, 0.0, 0.0)));      // far left
  d = min(d, pillar(p, PH[5].xyz, PH[5].w, 80.0, vec3(1.0, 0.0, -0.5), vec3(-1.2, 0.0, 0.6)));     // far background
  d = min(d, pillar(p, PH[6].xyz, PH[6].w, 70.0, vec3(-0.9, 0.0, 0.4), vec3(0.9, 0.0, -0.4)));
  return d;
}
float baseField(vec3 p) { return pillars(p); }

// low dark cloud bank the pillars rise from (smooth, calm: sits under the title band)
float murk(vec3 p) {
  if (p.y > -13.0) return 0.0;
  float n = snoise(p * vec3(0.02, 0.035, 0.02) + vec3(2.0, 7.0, 1.0));
  return smoothstep(-20.0, -38.0, p.y + 7.0 * n);
}

// analytic long-range optical depth towards the cluster: each head casts a soft cylinder of shadow
float headShadow(vec3 p) {
  float tau = 0.0;
  for (int k = 0; k < NP; k++) {
    vec3 d = p - PH[k].xyz;
    float s = PH[k].w;
    float a = dot(d, LDIR);
    float r = length(d - LDIR * a);
    float occ = smoothstep(s * 1.1 + 1.4, s * 1.1 - 1.4, r) * smoothstep(-0.3 * s, -1.2 * s, a);
    tau += occ * s;
  }
  return tau * SIG_D * 1.4;
}

// ------------------------------------------------ dust detail: domain-warped billow/fbm
// lod = number of octaves (fractional, faded) -> pixel-footprint filtering.
float dustN(vec3 p, float lod) {
  vec3 q = p * DSCALE;
  vec3 w = vec3(snoise(q * 0.43 + vec3(1.7, 9.2, 3.3)),
                snoise(q * 0.43 + vec3(8.3, 2.8, 5.1)),
                snoise(q * 0.43 + vec3(4.4, 7.7, 1.9)));
  q += w * 0.8;
  float s = 0.0, a = 1.0;
  for (int i = 0; i < 6; i++) {
    float f = clamp(lod - float(i), 0.0, 1.0);
    if (f <= 0.0) break;
    // finer octaves are stretched along the flow axis (LDIR): photo-evaporation streaks, not cabbage
    vec3 qq = i >= 1 ? q - LDIR * (dot(q, LDIR) * ANISO) : q;
    float v = snoise(qq);
    float o = i == 1 ? (abs(v) * 2.0 - 0.5) * 0.7 : v;   // soft lumps; mild billow creases only at the 2nd scale
    s += a * f * o;
    q = FBM_ROT * q * 2.07 + vec3(0.31, 0.17, 0.53);
    a *= OCT_GAIN;
  }
  return s * 0.8;
}
float dustLod(float foot) { return clamp(log2(1.0 / (DSCALE * 3.0 * max(foot, 1e-5))) * 0.95, 1.0, 6.0); }
float dustRamp(float sd) { return smoothstep(RAMP0, RAMP1, -sd); }

// ------------------------------------------------ phase
float hg(float c, float g) { float g2 = g * g; return (1.0 - g2) / (4.0 * PI * pow(max(1.0 + g2 - 2.0 * g * c, 1e-4), 1.5)); }

// ------------------------------------------------ the protostar / newborn star
// x = relative luminosity, y = colour temperature, at (retarded) time tr
vec2 starCurve(float tr) {
  float r = smoothstep(T_RISE - 0.6, T_IGN, tr);
  float pre = 0.012 + 0.05 * r * r;
  float a = tr - T_IGN;
  if (a < 0.0) return vec2(pre, 2200.0 + 700.0 * r);
  float on = smoothstep(0.0, 0.07, a);
  float L = mix(pre, 1.0 + 2.2 * exp(-a / 0.40) + IGN_FLASH * exp(-a / 0.12), on);   // + a short birth flash
  float T = mix(2900.0, 26000.0, smoothstep(0.0, 0.3, a));
  return vec2(L, T);
}
float cavR(float t) { return 0.45 + 2.3 * easeOutCubic((t - T_IGN) / 2.8); }

// ------------------------------------------------ camera (inertial dolly along the approach)
float ssInt(float a, float b, float x) {   // integral of smoothstep(a,b,.) from -inf to x
  float u = clamp((x - a) / (b - a), 0.0, 1.0);
  return (b - a) * (u * u * u - 0.5 * u * u * u * u) + max(x - b, 0.0);
}
float camTravel(float t) {
  return 0.77 * (8.0 * t - 4.2 * ssInt(0.3, 3.0, t) + 1.6 * ssInt(6.85, 7.8, t) + 7.0 * ssInt(8.3, 10.8, t));
}
vec3 camPos(float t) {
  float D = 62.0 - camTravel(t);
  float lat = 1.0 - smootherstep(-1.0, 10.0, t);
  vec3 off = vec3(-7.0 + 1.2 * sin(t * 0.4), 2.5 + 0.6 * sin(t * 0.31 + 1.0), 0.0) * lat;
  return STAR + APPR * D + off;
}
vec3 camTarget(float t) {
  return mix(STAR + vec3(5.0, 8.0, 10.0), STAR, smootherstep(0.0, 9.2, t));
}

#endif
