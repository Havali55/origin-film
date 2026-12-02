// =====================================================================================
//  ORIGIN — web_lib.glsl : galaxy population for the "web" shot
//  Environment-dependent morphology (ellipticals / lenticulars / spirals / irregulars),
//  random 3D orientation, and flux-correct rendering in angle space:
//    * unresolved or motion-smeared  -> analytic 2-component gaussian, exactly box-convolved
//                                       along the sub-frame motion (continuous streaks)
//    * resolved                       -> real surface-brightness model: spheroid (core +
//                                       envelope), exponential disc deprojected by
//                                       inclination, log-spiral arms (grand design /
//                                       flocculent), bars, dust lanes, HII knots, edge-on
//                                       dust lane, clumpy irregulars
//  Both branches carry the same total flux, so the blend between them is energy-consistent.
// =====================================================================================
#ifndef WEB_LIB
#define WEB_LIB

float hrnd(uint s, uint k) { return u2f(pcg(s ^ (k * 0x9E3779B9u + 0x7F4A7C15u))); }

// erf, Winitzki approximation (|err| < 2e-4)
float erfA(float x) {
  float x2 = x * x;
  float t = x2 * (1.2732395 + 0.147 * x2) / (1.0 + 0.147 * x2);
  return sign(x) * sqrt(max(1.0 - exp(-t), 0.0));
}

// Flux-normalised gaussian with covariance S0, swept along the segment m (centred).
float streakGauss(vec2 o, mat2 S0, vec2 m) {
  float det0 = S0[0][0] * S0[1][1] - S0[0][1] * S0[1][0];
  mat2 Si0 = mat2(S0[1][1], -S0[0][1], -S0[1][0], S0[0][0]) / det0;
  vec2 Sm = Si0 * m;
  float A = dot(m, Sm);
  if (A < 0.05) {
    mat2 S = S0 + outerProduct(m, m) * (1.0 / 12.0);
    float det = S[0][0] * S[1][1] - S[0][1] * S[1][0];
    mat2 Si = mat2(S[1][1], -S[0][1], -S[1][0], S[0][0]) / det;
    float q = dot(o, Si * o);
    return q > 40.0 ? 0.0 : exp(-0.5 * q) / (TAU * sqrt(det));
  }
  float C = dot(o, Si0 * o);
  float B = dot(o, Sm);
  float e = C - B * B / A;
  if (e > 40.0) return 0.0;
  float u = B / A, k = sqrt(0.5 * A);
  float box = erfA(k * (0.5 - u)) + erfA(k * (0.5 + u));
  if (box <= 0.0) return 0.0;
  return exp(-0.5 * e) * sqrt(PI / (2.0 * A)) * box / (TAU * sqrt(det0));
}

struct Gal {
  int   type;     // 0 elliptical, 1 lenticular, 2 spiral, 3 irregular
  float cosi;     // |cos inclination|
  float cq;       // apparent disc axis ratio
  vec2  e1, e2;   // sky axes (major / minor), camera-plane basis
  float fb;       // spheroid flux fraction
  float rb, qb;   // spheroid scale (units of R) and apparent axis ratio
  float hd;       // disc scale length (units of R)
  vec3  cB, cD;   // spheroid / disc colour (luminance ~1)
  uint  sd;
};

// env: 0 field .. 1 cluster core (morphology-density relation)
Gal makeGal(uint sd, vec3 dir, mat3 cam, float env, float faint) {
  Gal g;
  g.sd = sd;
  float r1 = hrnd(sd, 1u), r2 = hrnd(sd, 2u), r3 = hrnd(sd, 3u), r4 = hrnd(sd, 4u);
  float r5 = hrnd(sd, 5u), r6 = hrnd(sd, 6u), r7 = hrnd(sd, 7u);
  float pE  = mix(0.10, 0.52, env);
  float pS0 = mix(0.12, 0.26, env);
  float pI  = mix(0.12, 0.02, env) * (0.6 + 1.2 * faint);
  g.type = r1 < pE ? 0 : (r1 < pE + pS0 ? 1 : (r1 > 1.0 - pI ? 3 : 2));
  // random 3D disc orientation
  float cz = 2.0 * r2 - 1.0, ph = TAU * r3, sz = sqrt(max(1.0 - cz * cz, 0.0));
  vec3 n = vec3(sz * cos(ph), sz * sin(ph), cz);
  g.cosi = abs(dot(n, dir));
  vec3 e1w = cross(dir, n);
  vec2 e1 = vec2(dot(e1w, cam[0]), dot(e1w, cam[1]));
  g.e1 = dot(e1, e1) > 1e-12 ? normalize(e1) : vec2(1.0, 0.0);
  g.e2 = vec2(-g.e1.y, g.e1.x);
  float q0 = g.type == 3 ? 0.38 : (g.type == 1 ? 0.17 : 0.10);
  float s2i = 1.0 - g.cosi * g.cosi;
  g.cq = sqrt(g.cosi * g.cosi + q0 * q0 * s2i);
  vec3 gold = mix(vec3(1.0), blackbody(3700.0 + 1000.0 * r6), 0.92);
  if (g.type == 0) {
    g.fb = 1.0; g.rb = 0.10 + 0.07 * r4; g.qb = 0.52 + 0.48 * r5; g.hd = 0.5;
    g.cB = gold; g.cD = gold;
  } else if (g.type == 1) {
    g.fb = 0.5 + 0.2 * r4; g.rb = 0.07 + 0.04 * r5; g.qb = sqrt(g.cosi * g.cosi + 0.5 * s2i); g.hd = 0.40;
    g.cB = gold; g.cD = mix(vec3(1.0), blackbody(5200.0 + 1200.0 * r7), 0.8);
  } else if (g.type == 2) {
    g.fb = 0.06 + 0.34 * r4 * r4; g.rb = 0.045 + 0.05 * r4; g.qb = sqrt(g.cosi * g.cosi + 0.45 * s2i);
    g.hd = 0.42 + 0.14 * r5;
    g.cB = mix(vec3(1.0), blackbody(4300.0 + 900.0 * r6), 0.85);
    g.cD = mix(vec3(1.0), blackbody(8500.0 + 9000.0 * r7), 0.88);
  } else {
    g.fb = 0.0; g.rb = 0.1; g.qb = 1.0; g.hd = 0.45;
    g.cB = vec3(1.0); g.cD = mix(vec3(1.0), blackbody(12000.0 + 12000.0 * r7), 0.92);
  }
  return g;
}

// gaussian stand-in (same flux as galSB): spheroid + disc, swept along the sub-frame motion m
vec3 galGauss(Gal g, vec2 o, float Ra, float sp, vec2 m) {
  mat2 E = outerProduct(g.e1, g.e1), F = outerProduct(g.e2, g.e2);
  mat2 P = mat2(sp * sp);
  vec3 c = vec3(0.0);
  if (g.fb > 0.0) {
    float sb = 1.9 * g.rb * Ra;
    c += g.cB * g.fb * streakGauss(o, P + sb * sb * (E + g.qb * g.qb * F), m);
  }
  if (g.type != 0) {
    float sdk = 1.35 * g.hd * Ra;
    c += g.cD * (1.0 - g.fb) * streakGauss(o, P + sdk * sdk * (E + g.cq * g.cq * F), m);
  }
  return c;
}

// resolved surface brightness at sky position xy (units of R); integrates to ~1 over the plane
vec3 galSB(Gal g, vec2 xy, float soft) {
  float rr0 = length(xy);
  float taper = smoothstep(4.0, 2.6, rr0);
  if (taper <= 0.0) return vec3(0.0);
  vec3 c = vec3(0.0);
  float sf = float(g.sd & 4095u) * 0.173;
  if (g.fb > 0.0) {
    float rr = length(vec2(xy.x, xy.y / g.qb));
    rr = sqrt(rr * rr + soft * soft);
    float a1 = g.rb, a2 = 3.4 * g.rb;
    float sb = (0.62 * exp(-rr / a1) / (a1 * a1) + 0.38 * exp(-rr / a2) / (a2 * a2)) / (TAU * g.qb);
    c += g.cB * g.fb * sb;
  }
  if (g.type == 0) return c * taper;

  vec2 X = vec2(xy.x, xy.y / g.cq);
  float r = length(X);
  float hd = g.hd;
  float disc = exp(-r / hd) / (TAU * hd * hd * g.cq);
  vec3 cd = g.cD * (1.0 - g.fb);
  vec3 add = vec3(0.0);
  float dim = 1.0;

  if (g.type == 2) {
    float rs = hrnd(g.sd, 11u);
    float chir = hrnd(g.sd, 12u) < 0.5 ? -1.0 : 1.0;
    float m = rs < 0.62 ? 2.0 : (rs < 0.86 ? 3.0 : 4.0);
    float pitch = mix(0.20, 0.46, hrnd(g.sd, 13u));
    float ph0 = TAU * hrnd(g.sd, 15u);
    float th = atan(X.y, X.x);
    float lr = log(max(r, 0.03) / hd);
    float psi = m * (th + chir * lr / tan(pitch)) + ph0;
    float w = 0.5 + 0.5 * cos(psi);
    float arm = w * w * w * w * (1.0 / 0.2734);
    float flocc = m > 2.5 ? 1.0 : 0.35;
    float nz = snoise(vec3(X * 5.5, sf));
    arm *= max(0.0, 1.0 + flocc * 0.85 * nz);
    float vis = smoothstep(0.06, 0.3, g.cosi);
    float aw = 0.82 * smoothstep(0.10, 0.42, r) * vis;
    float wd = 0.5 + 0.5 * cos(psi + 0.85 * chir);
    float dl = wd * wd; dl *= dl; dl *= dl;
    dim *= 1.0 - 0.55 * aw * dl * smoothstep(1.6, 0.5, r);
    // bar (grand-design subset): aligned with where the arms start
    if (m < 2.5 && hrnd(g.sd, 14u) < 0.45) {
      float rbar = 0.42;
      float ba = -ph0 / m - chir * log(rbar / hd) / tan(pitch);
      vec2 Xb = rot2(ba) * X;
      float bar = exp(-0.5 * (sq(Xb.x / (0.45 * rbar)) + sq(Xb.y / (0.09 * rbar)))) / (TAU * 0.45 * 0.09 * rbar * rbar * g.cq);
      add += g.cB * 0.10 * bar;
      aw *= smoothstep(0.3, 0.55, r);
    }
    disc *= (1.0 - aw) + aw * arm;
    // star-forming knots strung along the arms (pink H-alpha + blue clusters)
    float kn = smoothstep(0.42, 0.85, snoise(vec3(X * 12.0, sf + 3.7)));
    add += vec3(1.0, 0.38, 0.58) * kn * arm * aw * exp(-r / hd) / (TAU * hd * hd * g.cq) * 0.35;
  } else if (g.type == 3) {
    // clumpy irregular: a few star-forming complexes on a faint envelope
    float s = 0.0, sa = 0.0;
    for (int k = 0; k < 4; k++) {
      uint kk = uint(k);
      vec2 ck = (vec2(hrnd(g.sd, 20u + kk), hrnd(g.sd, 30u + kk)) - 0.5) * 1.25;
      float sk = 0.09 + 0.17 * hrnd(g.sd, 40u + kk);
      float ak = 0.3 + hrnd(g.sd, 50u + kk);
      s += ak * exp(-0.5 * dot(X - ck, X - ck) / (sk * sk)) / (TAU * sk * sk);
      sa += ak;
    }
    disc = 0.45 * disc + 0.55 * s / (sa * g.cq);
    float kn = smoothstep(0.45, 0.9, snoise(vec3(X * 9.0, sf + 1.3)));
    add += vec3(1.0, 0.40, 0.62) * kn * s / (sa * g.cq) * 0.35;
  }
  c += cd * disc + add;
  // edge-on dust lane (discs)
  float eo = 1.0 - smoothstep(0.05, 0.32, g.cosi);
  if (eo > 0.0 && g.type != 3) {
    float lane = exp(-sq(xy.y / (0.32 * hd * g.cq + 0.012))) * exp(-abs(xy.x) / (2.4 * hd));
    float ls = eo * (g.type == 2 ? 0.88 : 0.45) * lane;
    c *= (1.0 - ls) * mix(vec3(1.0), vec3(1.0, 0.82, 0.62), ls);
  }
  return c * dim * taper;
}

#endif
