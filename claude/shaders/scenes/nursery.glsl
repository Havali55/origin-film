// =====================================================================================
//  ORIGIN - shot "nursery"   (film 26.9-38.1 s, shot-local 0-11.2 s)
//  Flight into a stellar nursery: umber dust pillars as true density volumes (Beer-Lambert,
//  HG single scattering, self-shadowed from a hot cluster above / beyond), ionisation-front
//  skins + photo-evaporation flows, a deep layered OIII / H-alpha / SII nebula behind.
//  At 6.85 s a protostar embedded in the hero pillar head ignites: cavity blows open,
//  Herbig-Haro jets, a light echo sweeps outward and relights the nursery.
// =====================================================================================
#include "nursery_lib.glsl"

#define DBG 0   // 1 = far field only
#ifndef FAR_GAIN
#define FAR_GAIN 0.0045
#endif
#ifndef HZ
#define HZ 0.006
#endif
#ifndef HZ_SCAT
#define HZ_SCAT 6.0
#endif
#ifndef HAZE_L
#define HAZE_L 0.07
#endif
#ifndef STAR_DEN
#define STAR_DEN 0.14
#endif
#ifndef STAR_GAIN
#define STAR_GAIN 0.5
#endif

const float I_STAR = 60.0;                          // newborn star: irradiance scale at r = 1
const float I_VIS  = 1.6;                           // directly seen point flux scale
const float C_ECHO = 6.0;                           // light-echo speed (units / s)
const vec3  E_CL   = vec3(1.00, 0.98, 1.06) * 10.0; // ionising-cluster irradiance (hot, blue-white)
const vec3  AMB    = vec3(0.040, 0.036, 0.032);     // diffuse nebular light inside the cloud
const vec3  CL     = vec3(220.0, 480.0, 300.0);     // cluster position for the far field

// ------------------------------------------------ deep layered nebula (far field)
vec3 farNebula(vec3 ro, vec3 rd, float t0, float jit, out float Tf) {
  vec3 col = vec3(0.0);
  Tf = 1.0;
  const int N = 18;
  const float SPAN = 1400.0;
  float prev = t0;
  for (int i = 0; i < N; i++) {
    float u = float(i + 1) / float(N);
    float tb = t0 + SPAN * u * u;
    float dt = tb - prev;
    vec3 p = ro + rd * (prev + dt * fract(jit + 0.61803399 * float(i)));
    prev = tb;
    vec3 q = p * 0.003;
    vec3 wv = vec3(snoise(q * 0.5 + vec3(3.1, 0.7, 5.2)), snoise(q * 0.5 + vec3(7.7, 4.4, 1.3)),
                   snoise(q * 0.5 + vec3(1.1, 6.6, 2.2)));
    vec3 qw = q + wv * 0.9;
    float rc = length(p - CL);
    float ion = exp(-max(rc - 280.0, 0.0) / 210.0);
    // (1) far wall of the HII cavity: diffuse teal [O III] glow, brightest towards the cluster
    float g = fbm(qw * 0.8 + vec3(9.0, 2.0, 4.0), 3);
    float wall = smoothstep(280.0, 600.0, p.z);
    vec3 e = OIII_COL * smoothstep(-0.45, 0.6, g) * ion * ion * wall * 3.2;
    // (2) curtains: warped sheets (H-alpha amber / [S II] rust) at mid depths
    float r = 1.0 - abs(snoise(qw * 1.6 + vec3(4.0, 1.0, 8.0)));
    float r2 = 1.0 - abs(snoise(qw * 3.3 + vec3(2.0, 7.0, 3.0)));
    float sheet = pow(r, 5.0) * r2 * r2 * smoothstep(-0.2, 0.5, g);
    float midz = smoothstep(120.0, 220.0, p.z) * (1.0 - 0.6 * smoothstep(600.0, 900.0, p.z));
    e += mix(SII_COL, HA_COL, smoothstep(0.15, 0.6, ion)) * sheet * midz * (0.15 + ion) * 2.2;
    // (3) dark dust clouds in front of the wall, ionised rims only on their cluster-facing edges
    float l = snoise(qw * 1.1 + vec3(17.0, 3.0, 5.0)) + 0.5 * snoise(qw * 2.5 + vec3(3.0));
    float lu = snoise((qw + LDIR * 0.12) * 1.1 + vec3(17.0, 3.0, 5.0));
    float zl = smoothstep(100.0, 160.0, p.z) * (1.0 - smoothstep(450.0, 600.0, p.z));
    float lane = smoothstep(0.25, 0.65, l) * zl;
    e += mix(HA_COL, SII_COL, 0.3) * exp(-sq((l - 0.3) / 0.08)) * saturate((l - lu) * 4.0) * zl * ion * 3.0;
    float sig = lane * 0.012 + 0.0001;
    float Tr = exp(-sig * dt);
    col += Tf * e * FAR_GAIN * (1.0 - Tr) / sig;
    Tf *= Tr;
  }
  return col;
}

// ---------------------------------------------------------------- render
vec4 renderScene(vec2 fragCoord) {
  float t = iTime;

  // ------------------------------------------------ camera
  vec3 ro = camPos(t);
  vec3 ta = camTarget(t);
  mat3 c0 = cameraBasis(ro, ta, 0.0);
  float shk = iImpact * iImpact;
  vec2 sh = vec2(snoise(vec3(t * 9.0, 1.3, 0.0)), snoise(vec3(t * 9.0, 7.1, 3.0)));
  ta += (c0[0] * sh.x + c0[1] * sh.y) * length(ta - ro) * 0.004 * shk;
  float roll = 0.05 + 0.025 * sin(t * 0.37 + 0.3) + 0.01 * shk * snoise(vec3(t * 7.0, 4.0, 9.0));
  mat3 cam = cameraBasis(ro, ta, roll);
  float fov = 40.0 - 2.0 * smoothstep(1.0, 6.0, t) + 5.0 * smoothstep(T_PUSH - 0.4, T_CUT + 0.6, t);
  vec3 rd = cameraRay(fragCoord, cam, fov);
  float pixAng = pixelAngle(fov);
  float jit = rand();   // white-noise start offset: residual error becomes grain, not IGN hatching

#if DBG == 1
  { float Tf; vec3 c = farNebula(ro, rd, 60.0, jit, Tf); return vec4(c + Tf * starfield(rd, pixAng, 0.25, 0.7), 1.0); }
#endif

  // ------------------------------------------------ analytic emitters, composited at depth
  vec2 scNow = starCurve(t);
  float evT0;
  vec3 evC0;
  {   // the star (point source, physical flux: radiance = E / (2 pi sigma^2))
    vec3 v = STAR - ro;
    float dS = length(v);
    vec3 cr = cross(rd, v / dS);
    float sig = 0.62 * pixAng;
    float psf = exp(-dot(cr, cr) / (2.0 * sig * sig)) / (TAU * sig * sig);
    evT0 = dot(v, rd);
    evC0 = blackbody(scNow.y) * (scNow.x * I_VIS / (dS * dS)) * psf;
  }
  float evT1 = -1.0;
  vec3 evC1 = vec3(0.0);
  float jt = t - T_IGN;
  if (jt > 0.0) {   // Herbig-Haro jets (thin, knotty, bow shocks), integrated across the beam analytically
    vec3 w0 = ro - STAR;
    float b = dot(rd, JDIR), dd = dot(rd, w0), e = dot(JDIR, w0);
    float den = max(1.0 - b * b, 1e-3);
    float tc = (b * e - dd) / den;
    float s = (e - b * dd) / den;
    float dist = length(w0 + rd * tc - JDIR * s);
    float as = abs(s);
    float len = 11.0 * (1.0 - exp(-jt / 1.5));
    float side = s > 0.0 ? 0.0 : 1.7;
    float wj = 0.07 + 0.022 * as;                                  // slowly widening, not a laser
    float body = smoothstep(1.2, 2.6, as) * smoothstep(len, len - 2.5, as);
    // irregular knots (internal working surfaces) travelling outward, not a periodic dotted line
    float kn = snoise(vec3(as * 1.25 - jt * 1.6, side * 3.7, 1.3));
    kn = 0.35 + 0.65 * smoothstep(-0.1, 0.8, kn) + 0.25 * smoothstep(0.4, 0.9, snoise(vec3(as * 3.1 - jt * 1.6, side * 2.1, 7.0)));
    float prof = exp(-dist * dist / (2.0 * wj * wj)) * wj * 2.5066;
    float wb = 0.25;
    float bow = exp(-sq((as - len) / 0.4)) * exp(-dist * dist / (2.0 * wb * wb)) * wb * 2.5066 * 0.5;
    float lum = (body * kn * prof + bow) / sqrt(den) * 0.9 * smoothstep(0.0, 0.3, jt) * exp(-as * 0.08);
    vec3 jc = mix(vec3(1.0, 0.72, 0.55), vec3(1.0, 0.42, 0.26), smoothstep(2.0, 7.0, as));
    if (tc > 0.0) { evT1 = tc; evC1 = jc * lum; }
  }

  // ------------------------------------------------ near volume (pillars, gas, star light)
  vec3 col = vec3(0.0);
  vec3 T = vec3(1.0);
  float tEnd = rd.z > 0.02 ? min((Z_FAR - ro.z) / rd.z, 260.0) : 260.0;
  float cosCl = dot(rd, LDIR);
  float phCl = 0.75 * hg(cosCl, 0.55) + 0.25 * hg(cosCl, -0.2);
  bool ign = t > T_IGN;
  float cav = ign ? cavR(t) : 0.45;
  float dRoS = length(ro - STAR);

  float tt = 0.0, dt = 0.3;
  for (int i = 0; i < 160; i++) {
    if (tt >= tEnd || max3(T) < 0.004) break;
    float ts = tt + fract(jit + 0.61803399 * float(i)) * dt;
    vec3 p = ro + rd * ts;
    float db = baseField(p);
    float foot = max(pixAng * ts, 0.45 * dt);   // the march step also band-limits the noise
    vec3 sv = p - STAR;
    float rs = length(sv);
    vec3 w = sv / max(rs, 1e-4);
    float Rc = cav;
    if (rs < 7.0) {
      float nr = snoise(w * 2.3 + vec3(5.1, 1.7, 3.9));
      Rc = cav * (1.0 + 0.28 * nr) * (1.0 + (ign ? 0.9 : 0.0) * pow(abs(dot(w, JDIR)), 6.0));
    }

    float rho = 0.0, sd = db, dtn, lod = dustLod(foot);
    if (db < SHELL) {
      vec3 pn = p;
      if (ign && rs < 9.0) pn -= w * 0.8 * easeOutCubic((t - T_IGN) / 3.0) * exp(-max(rs - 1.5, 0.0) / 3.0);
      sd = db - AMP * dustN(pn, lod);
      rho = dustRamp(sd);
      if (rs < 7.0) {
        rho *= smoothstep(Rc - 0.15, Rc + 0.45, rs);
        if (ign) rho *= 1.0 + 1.3 * exp(-sq((rs - Rc - 0.35) / 0.25)) * smoothstep(T_IGN, T_IGN + 0.5, t);
      }
      float base = 0.04 + 0.003 * ts;
      dtn = sd > 0.3 ? clamp(0.6 * sd, base, 6.0 * base) : base;
    } else {
      dtn = clamp(0.85 * (db - SHELL) + 0.5, 0.3 + 0.01 * ts, 3.0 + 0.05 * ts);
    }
    if (rs < 5.0 && t > T_RISE - 1.0) dtn = min(dtn, 0.08 + 0.08 * rs);

    // ---- low dark cloud bank
    float mk = murk(p);
    if (mk > 0.0) dtn = min(dtn, 1.2 + 0.02 * ts);

    // ---- cluster light: analytic head shadows + one local detail tap (relief self-shadowing)
    float tauB = headShadow(p);
    float tauF = 0.0, facing = 0.5;
    if (rho > 0.002 || sd < 0.8) {
      vec3 p2 = p + LDIR * 0.7;
      float sd2 = baseField(p2) - AMP * dustN(p2, max(lod - 2.0, 1.0));
      tauF = SIG_D * 0.7 * 0.5 * (rho + dustRamp(sd2));
      facing = saturate(0.5 + 0.6 * (sd2 - sd));
    }
    float tauL = tauB + tauF + 6.0 * mk;
    vec3 TL = exp(-tauL * EXT);
    float Tion = exp(-tauL * 3.0);
    float ao = exp(-max(-sd, 0.0) * 1.2);
    vec3 amb = AMB * (0.25 + 0.75 * smoothstep(-30.0, 10.0, p.y)) * ao * (0.4 + 1.2 * facing);

    // ---- the protostar / newborn star (light echo: retarded time incl. path to the camera)
    vec3 Ls = vec3(0.0);
    vec3 em = vec3(0.0);
    if (rs < 14.0 || ign) {
      float delay = max(rs + ts - dRoS, 0.0) / C_ECHO;
      vec2 sc = starCurve(t - delay);
      vec2 hs = raySphere(STAR, w, HC, HR + 0.7);
      float rexit = max(hs.y, 0.0);
      float tauS = SIG_D * 0.75 * max(min(rs, rexit) - Rc, 0.0);
      float Ir = I_STAR * sc.x / (rs * rs + 0.2);
      float cS = dot(w, -rd);
      float phS = 0.7 * hg(cS, 0.5) + 0.3 * hg(cS, -0.2);
      Ls = blackbody(sc.y) * Ir * exp(-tauS * EXT * 1.3) * phS;
      if (ign && rs < Rc * 1.3 + 0.5) {   // compact HII region inside the blown cavity
        float fill = (1.0 - rho) * smoothstep(Rc * 1.3 + 0.5, 0.0, rs);
        em += (OIII_COL * 0.6 + HA_COL * 0.4) * fill * sc.x * 0.06 / (rs + 0.3);
      }
    }

    // ---- emission: ionisation-front skin (density transition only), photo-evaporation flow, near gas
    float skin = rho * (1.0 - rho) * 4.0 + 0.15 * rho;
    em += mix(HA_COL, SII_COL, 0.35) * skin * Tion * 1.6;
    if (sd > -0.2 && sd < 2.4) {   // photo-evaporation flow: soft ionised envelope off the lit skin
      float fl = 0.55 + 0.45 * snoise(p * 0.45 - LDIR * (t * 0.12) + vec3(2.0, 5.0, 1.0));
      float flow = exp(-max(sd, 0.0) / 0.9) * (1.0 - rho) * Tion * fl;
      em += mix(HA_COL, OIII_COL * 0.8, saturate(sd / 1.8)) * flow * 0.10;
    }
    float gd = smoothstep(-0.4, 0.9, snoise(p * 0.03 + vec3(3.0, 1.0, 7.0)));
    // luminous inter-pillar haze: aerial perspective (far pillars sink into the nebular glow)
    em += mix(OIII_COL, HA_COL, 0.25 + 0.35 * (1.0 - gd)) * (HZ * HAZE_L) * (0.45 + gd) * exp(-tauB * 0.6) * (1.0 - rho) * (1.0 - mk);

    vec3 sigT = SIG_D * rho * EXT + HZ * EXT * (1.0 - rho) + 0.09 * mk;
    vec3 src = (SIG_D * rho + 0.09 * mk) * DUST_ALB * (E_CL * TL * phCl + amb + Ls) + em;
    // the newborn star also lights the thin inter-pillar gas: with the retarded time this is an expanding
    // light-echo sphere sweeping through the nursery
    src += (HZ * HZ_SCAT) * (1.0 - rho) * (1.0 - mk) * Ls;
    vec3 Tr = exp(-sigT * dt);
    vec3 integ = mix((1.0 - Tr) / max(sigT, vec3(1e-6)), vec3(dt), lessThan(sigT * dt, vec3(1e-3)));
    if (evT0 >= tt && evT0 < tt + dt) col += evC0 * T * exp(-sigT * (evT0 - tt));
    if (evT1 >= tt && evT1 < tt + dt) col += evC1 * T * exp(-sigT * (evT1 - tt));
    col += T * src * integ;
    T *= Tr;
    tt += dt;
    dt = dtn;
  }
  if (evT0 >= tt) col += evC0 * T;
  if (evT1 >= tt) col += evC1 * T;

  // ------------------------------------------------ deep layered nebula + stars
  if (max3(T) > 0.004) {
    float Tf;
    vec3 neb = farNebula(ro, rd, max(tt, tEnd), jit, Tf);
    vec3 stars = starfield(rd, pixAng, STAR_DEN, STAR_GAIN);
    col += T * (neb + Tf * stars);
  }
  return vec4(col, 1.0);
}
