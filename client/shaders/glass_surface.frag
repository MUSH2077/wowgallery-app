#include <flutter/runtime_effect.glsl>

// 2D frosted glass surface with subtle four-edge specular rim (no 3D).
uniform vec2 uSize;
uniform vec4 uTint;
uniform vec4 uRimColor;
uniform float uCornerRadius;
uniform float uIntensity;

out vec4 fragColor;

float roundedBoxSdf(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + vec2(r);
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 halfSize = max(uSize * 0.5, vec2(1.0));
  vec2 local = frag - halfSize;
  float r = min(uCornerRadius, min(halfSize.x, halfSize.y));
  float dist = roundedBoxSdf(local, halfSize, r);

  float aa = 1.0 - smoothstep(-1.0, 1.0, dist);
  if (aa <= 0.001) {
    fragColor = vec4(0.0);
    return;
  }

  vec2 uv = frag / max(uSize, vec2(1.0));
  // Subtle top-left-to-bottom-right internal sheen + uniform 4-edge specular rim.
  float sheen = (1.0 - uv.y) * 0.08 * uIntensity;
  float rim = smoothstep(-2.5, -0.5, dist) * (1.0 - smoothstep(-0.5, 0.5, dist));
  float grain = fract(sin(dot(frag, vec2(12.9898, 78.233))) * 43758.5453) * 0.015;

  vec3 rgb = uTint.rgb + vec3(sheen + grain);
  rgb = mix(rgb, uRimColor.rgb, rim * uRimColor.a);
  float alpha = clamp(uTint.a + rim * 0.18 * uIntensity, 0.0, 1.0) * aa;
  fragColor = vec4(rgb * alpha, alpha);
}
