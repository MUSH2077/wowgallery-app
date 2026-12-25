#include <flutter/runtime_effect.glsl>

// Tier 1 balanced 2D progressive scroll-edge fade/blur overlay.
uniform vec2 uSize;
uniform vec4 uEdgeColor;
uniform float uDirection; // 0.0 = top edge, 1.0 = bottom edge
uniform float uStrength;

out vec4 fragColor;

void main() {
  vec2 uv = FlutterFragCoord().xy / max(uSize, vec2(1.0));
  float t = uDirection < 0.5 ? (1.0 - uv.y) : uv.y;
  float ease = t * t * (3.0 - 2.0 * t);
  float alpha = clamp(ease * uEdgeColor.a * uStrength, 0.0, 1.0);
  fragColor = vec4(uEdgeColor.rgb * alpha, alpha);
}
