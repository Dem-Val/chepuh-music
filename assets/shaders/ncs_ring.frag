#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uTime;
uniform float uBass;
uniform float uMid;
uniform float uHigh;
uniform vec3 uAccent;

out vec4 fragColor;

float hash11(float p) {
  p = fract(p * 0.1031);
  p *= p + 33.33;
  p *= p + p;
  return fract(p);
}

void main() {
  vec2 fragCoord = FlutterFragCoord().xy;
  vec2 p = (fragCoord - 0.5 * uSize) / max(min(uSize.x, uSize.y), 1.0);

  float r = length(p);
  float a = atan(p.y, p.x);

  // Pulsing NCS main SDF ring driven by 100Hz bass & 1kHz mids
  float baseR = 0.29 + uBass * 0.055;
  float barCount = 48.0;
  float seg = floor((a + 3.14159265) / (6.28318530 / barCount));
  float segNoise = hash11(seg + floor(uTime * 6.0) * 0.01);
  float freqWave =
      abs(sin(a * 6.0 + uTime * 2.4)) * uMid * 0.08 +
      abs(cos(a * 12.0 - uTime * 3.1)) * uHigh * 0.05 +
      segNoise * (uBass * 0.05 + uMid * 0.03);

  float ringR = baseR + freqWave;
  float dRing = abs(r - ringR);
  float ringSharp = exp(-dRing * 120.0);
  float ringGlow = exp(-dRing * 20.0) * (0.45 + uBass * 0.45);

  // Inner soft core shadow/glow
  float innerGlow = exp(-abs(r - baseR * 0.94) * 35.0) * 0.35;

  // Orbiting radial particles reacting to bass/mids
  float particles = 0.0;
  for (int i = 0; i < 18; i++) {
    float fi = float(i);
    float ang = fi * 0.349065 + uTime * (0.35 + hash11(fi) * 0.45);
    float rad = baseR + 0.09 + fract(hash11(fi * 3.7) + uTime * (0.18 + uBass * 0.25)) * 0.28;
    vec2 pt = vec2(cos(ang), sin(ang)) * rad;
    float dp = length(p - pt);
    particles += exp(-dp * (95.0 - uBass * 28.0));
  }

  vec3 colA = mix(uAccent, vec3(0.68, 0.35, 1.0), 0.45);
  vec3 colB = vec3(1.0);
  vec3 col = colA * (ringGlow + innerGlow + particles * 0.55) +
             colB * (ringSharp * 1.1 + particles * 0.35);

  float vig = 1.0 - smoothstep(0.45, 0.95, r * 1.6);
  col *= vig;

  fragColor = vec4(clamp(col, 0.0, 1.0), clamp(length(col) * 1.25, 0.0, 1.0));
}
