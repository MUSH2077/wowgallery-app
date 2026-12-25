#include <flutter/runtime_effect.glsl>

// Tier 2 high-quality 2D progressive scroll-edge optical mist with subtle dither.
uniform vec2 uSize;
uniform vec4 uEdgeColor;
uniform float uDirection; // 0.0 = top edge, 1.0 = bottom edge
uniform float uStrength;

out vec4 fragColor;

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 uv = frag / max(uSize, vec2(1.0));
  float t = uDirection < 0.5 ? (1.0 - uv.y) : uv.y;
  // Quintic progressive falloff eliminates harsh banding on dark/light feeds.
  float falloff = t * t * t * (t * (t * 6.0 - 15.0) + 10.0);
  float dither = (fract(sin(dot(frag, vec2(12.9898, 78.233))) * 43758.5453) - 0.5) / 255.0;
  float alpha = clamp(falloff * uEdgeColor.a * uStrength + dither, 0.0, 1.0);
  fragColor = vec4(uEdgeColor.rgb * alpha, alpha);
}
