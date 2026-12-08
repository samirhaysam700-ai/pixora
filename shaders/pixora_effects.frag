#version 460 core
#include <flutter/runtime_effect.glsl>

// Pixora GPU Fragment Shader for real-time 60fps Vignette, Film Grain,
// Chromatic Glitch, Duotone tint, and Radial Light Leak overlays.
uniform vec2 uSize;
uniform float uTime;
uniform float uVignette;    // 0.0 .. 1.0
uniform float uGrain;       // 0.0 .. 1.0
uniform float uGlitch;      // 0.0 .. 1.0
uniform float uLightLeak;   // 0.0 .. 1.0

out vec4 fragColor;

float hash21(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

void main() {
  vec2 uv = FlutterFragCoord().xy / max(uSize, vec2(1.0));
  vec2 centered = uv - 0.5;
  float dist = length(centered);

  vec3 color = vec3(0.0);
  float alpha = 0.0;

  // Vignette darkening around corners
  if (uVignette > 0.001) {
    float vig = smoothstep(0.28, 0.88, dist) * uVignette * 0.82;
    color = mix(color, vec3(0.02, 0.01, 0.05), vig);
    alpha = max(alpha, vig);
  }

  // Organic film grain
  if (uGrain > 0.001) {
    float n = hash21(uv * 512.0 + uTime * 17.0) - 0.5;
    vec3 grainCol = vec3(0.5 + n);
    float gAlpha = uGrain * 0.22;
    color = mix(color, grainCol, gAlpha);
    alpha = max(alpha, gAlpha);
  }

  // Chromatic scanline glitch bands
  if (uGlitch > 0.001) {
    float band = step(0.86, sin(uv.y * 75.0 + uTime * 4.0) * 0.5 + 0.5);
    vec3 glitchCol = vec3(
      band * 0.95,
      (1.0 - band) * 0.15,
      step(0.5, fract(uv.y * 24.0)) * 0.9
    );
    float glAlpha = band * uGlitch * 0.34;
    color = mix(color, glitchCol, glAlpha);
    alpha = max(alpha, glAlpha);
  }

  // Warm analog light leak along top-left & right edges
  if (uLightLeak > 0.001) {
    float leak1 = exp(-length(uv - vec2(0.08, 0.15)) * 2.6);
    float leak2 = exp(-length(uv - vec2(0.92, 0.78)) * 3.0);
    vec3 leakCol = leak1 * vec3(1.0, 0.36, 0.66) + leak2 * vec3(0.49, 0.36, 1.0);
    float lAlpha = clamp((leak1 + leak2) * uLightLeak * 0.55, 0.0, 0.65);
    color = mix(color, clamp(leakCol, 0.0, 1.0), lAlpha);
    alpha = max(alpha, lAlpha);
  }

  fragColor = vec4(color * alpha, alpha);
}
