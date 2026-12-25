#include <flutter/runtime_effect.glsl>

// Pure 2D low-frequency ambient mesh glow driven by extracted cover colors.
uniform vec2 uSize;
uniform vec4 uColorA;
uniform vec4 uColorB;
uniform vec4 uColorC;
uniform float uPhase;

out vec4 fragColor;

void main() {
  vec2 uv = FlutterFragCoord().xy / max(uSize, vec2(1.0));
  vec2 p1 = vec2(0.25 + 0.12 * sin(uPhase), 0.25 + 0.10 * cos(uPhase * 0.8));
  vec2 p2 = vec2(0.75 + 0.10 * cos(uPhase * 0.7), 0.65 + 0.12 * sin(uPhase * 0.9));

  float w1 = exp(-3.2 * dot(uv - p1, uv - p1));
  float w2 = exp(-2.8 * dot(uv - p2, uv - p2));
  float w3 = clamp(1.0 - (w1 + w2) * 0.55, 0.0, 1.0);

  vec3 color = (uColorA.rgb * w1 + uColorB.rgb * w2 + uColorC.rgb * w3) / max(w1 + w2 + w3, 0.001);
  float alpha = clamp(uColorA.a, 0.0, 1.0);
  fragColor = vec4(color * alpha, alpha);
}
