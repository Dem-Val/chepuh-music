#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uTime;
uniform float uBass;
uniform float uMid;
uniform float uHigh;
uniform float uPlaying;
uniform vec3 uAccent;

out vec4 fragColor;

float hash21(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

void main() {
  vec2 fragCoord = FlutterFragCoord().xy;
  vec2 uv = fragCoord / max(uSize, vec2(1.0));
  vec2 p = (fragCoord - 0.5 * uSize) / min(uSize.x, uSize.y);

  // Subtle LED halftone dot grid spacing
  float gridSize = max(7.0, min(uSize.x, uSize.y) / 48.0);
  vec2 cell = floor(fragCoord / gridSize);
  vec2 cellCenter = (cell + 0.5) * gridSize;
  vec2 local = (fragCoord - cellCenter) / (gridSize * 0.5);
  float dotDist = length(local);

  vec2 cp = (cellCenter - 0.5 * uSize) / max(min(uSize.x, uSize.y), 1.0);
  // Slightly wider organic horizontal wave envelope
  vec2 wp = vec2(cp.x * 0.62, cp.y * 1.15);
  float r = length(wp);
  float angle = atan(wp.y, wp.x);

  float beat = 1.0 + uBass * 0.24 + uMid * 0.08 * uPlaying;
  float ripple1 = sin(angle * 3.0 + uTime * 1.25) * (0.045 + uMid * 0.07);
  float ripple2 = cos(angle * 5.0 - uTime * 0.90) * (0.030 + uHigh * 0.06);
  float waveField = sin(cp.x * 7.5 - uTime * 1.6) * cos(cp.y * 6.0 + uTime * 1.1);

  float orbRadius = (0.42 + ripple1 + ripple2) * beat;
  float core = 1.0 - smoothstep(orbRadius * 0.25, orbRadius, r);
  float ring = exp(-pow((r - orbRadius * 0.78) * 5.2, 2.0));
  float energy = clamp(core * 0.85 + ring * (0.55 + uBass * 0.55) + waveField * 0.16 * core, 0.0, 1.0);

  // Halftone dot radius modulated by wave energy
  float dotRadius = mix(0.10, 0.82, energy);
  float dotMask = 1.0 - smoothstep(dotRadius - 0.16, dotRadius + 0.10, dotDist);

  // Soft purple twilight glow halo echoing the winter panelka frog avatar
  float halo = exp(-r * 2.5) * (0.20 + uBass * 0.18 + uPlaying * 0.08);
  vec3 bg = vec3(0.0);
  vec3 haloColor = mix(uAccent, vec3(0.55, 0.28, 0.95), 0.55) * halo;

  // Monochrome crisp white core dots tinted subtly lavender on outer ripple
  float shimmer = 0.82 + 0.18 * sin(uTime * 2.2 + hash21(cell) * 6.2831);
  vec3 dotColor = mix(uAccent, vec3(1.0), smoothstep(0.25, 0.78, energy));
  vec3 col = bg + haloColor + dotColor * dotMask * energy * shimmer * 1.15;

  // Edge vignette into pure OLED #000000
  float edge = 1.0 - smoothstep(0.52, 0.98, length((uv - 0.5) * vec2(1.15, 1.35)));
  col *= edge;

  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}
