#include <flutter/runtime_effect.glsl>

// Pure 2D 45-degree halftone dot wipe reveal transition (zero 3D).
uniform vec2 uSize;
uniform vec4 uOverlayColor;
uniform float uProgress; // 0.0 = covered, 1.0 = fully revealed
uniform float uCellSize;

out vec4 fragColor;

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 uv = frag / max(uSize, vec2(1.0));
  float cell = max(uCellSize, 6.0);
  // Rotate sampling grid 45 degrees for archival print halftone aesthetic.
  float c = 0.70710678;
  vec2 rot = vec2(frag.x * c - frag.y * c, frag.x * c + frag.y * c);
  vec2 cellUv = fract(rot / cell) - vec2(0.5);
  float dist = length(cellUv) * 1.41421356;

  float sweep = clamp(uProgress * 1.35 - (uv.x * 0.2 + uv.y * 0.15), 0.0, 1.0);
  float mask = smoothstep(sweep - 0.08, sweep + 0.08, dist);
  float alpha = clamp(mask * uOverlayColor.a, 0.0, 1.0);
  fragColor = vec4(uOverlayColor.rgb * alpha, alpha);
}
