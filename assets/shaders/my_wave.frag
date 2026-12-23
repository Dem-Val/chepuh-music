#version 460 core

#include <flutter/runtime_effect.glsl>

uniform vec2 uResolution;
uniform float uTime;
uniform float uBass;
uniform float uMid;
uniform float uHigh;
uniform float uPlaying;
uniform vec3 uColor1;
uniform vec3 uColor2;
uniform vec3 uColor3;

out vec4 fragColor;

float orb(vec2 p, vec2 center, float radius, float softness) {
  float d = length(p - center);
  return exp(-pow(d / max(radius, 0.001), softness));
}

void main() {
  vec2 fragCoord = FlutterFragCoord().xy;
  vec2 res = max(uResolution, vec2(1.0));
  vec2 uv = (fragCoord - 0.5 * res) / min(res.x, res.y);

  float t = uTime * (0.38 + 0.32 * uPlaying);
  float bass = clamp(uBass, 0.0, 1.0);
  float mid = clamp(uMid, 0.0, 1.0);
  float high = clamp(uHigh, 0.0, 1.0);

  // Organic domain warp driven by low/mid frequencies
  vec2 warp = vec2(
    sin(uv.y * 2.4 + t * 1.15) * (0.08 + 0.09 * mid),
    cos(uv.x * 2.1 - t * 0.92) * (0.07 + 0.08 * bass)
  );
  vec2 p = uv + warp;

  // Four orbiting aurora metaballs
  vec2 c1 = vec2(sin(t * 0.71) * 0.52, cos(t * 0.53) * 0.28);
  vec2 c2 = vec2(cos(t * 0.63 + 1.8) * 0.58, sin(t * 0.81 + 0.7) * 0.32);
  vec2 c3 = vec2(sin(t * 0.47 + 3.7) * 0.44, sin(t * 0.67 + 2.1) * 0.36);
  vec2 c4 = vec2(cos(t * 0.95 + 0.4) * 0.22, sin(t * 0.88 + 3.2) * 0.16);

  float pulse = 1.0 + 0.28 * bass + 0.06 * sin(t * 1.7);
  float f1 = orb(p, c1, 0.58 * pulse, 1.75);
  float f2 = orb(p, c2, 0.64 * (1.0 + 0.22 * mid), 1.65);
  float f3 = orb(p, c3, 0.60 * (1.0 + 0.18 * bass + 0.12 * high), 1.80);
  float f4 = orb(p, c4, 0.42 * (1.0 + 0.35 * bass), 1.55);

  vec3 base = vec3(0.043, 0.043, 0.059); // #0B0B0F
  vec3 col = base;
  col += uColor1 * f1 * (0.58 + 0.32 * bass);
  col += uColor2 * f2 * (0.56 + 0.28 * mid);
  col += uColor3 * f3 * (0.50 + 0.30 * high);
  col += mix(uColor1, uColor2, 0.5) * f4 * (0.28 + 0.25 * uPlaying);

  // Subtle concentric sonic rings reacting to bass
  float dist = length(uv);
  float ringPhase1 = fract(t * 0.22);
  float ringPhase2 = fract(t * 0.22 + 0.5);
  float r1 = exp(-pow((dist - (0.14 + ringPhase1 * 0.82)) * 18.0, 2.0)) * (1.0 - ringPhase1);
  float r2 = exp(-pow((dist - (0.14 + ringPhase2 * 0.82)) * 18.0, 2.0)) * (1.0 - ringPhase2);
  float ringEnergy = (0.08 + 0.24 * bass) * (0.35 + 0.65 * uPlaying);
  col += mix(uColor1, vec3(1.0), 0.35) * (r1 + r2) * ringEnergy;

  // Delicate diagonal ribbon shimmer driven by high frequencies
  float wave = sin(uv.x * 5.0 + t * 1.4 + sin(uv.y * 3.0 - t) * 1.2);
  float shimmer = smoothstep(0.65, 1.0, wave) * (0.03 + 0.08 * high);
  col += mix(uColor2, uColor3, 0.5) * shimmer;

  // Soft vignette keeping obsidian borders clean and readable
  vec2 normUv = fragCoord / res - 0.5;
  float vig = smoothstep(0.88, 0.14, length(normUv * vec2(1.05, 1.25)));
  col = mix(base, col, clamp(vig * 0.92 + 0.08, 0.0, 1.0));

  // Gentle filmic tone curve to prevent harsh clipping
  col = col / (vec3(1.0) + col * 0.35);
  col = clamp(col, 0.0, 1.0);

  fragColor = vec4(col, 1.0);
}
