#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uHighlights;
uniform float uShadows;
uniform sampler2D uImage;

out vec4 fragColor;

void main() {
  vec4 source = texture(uImage, FlutterFragCoord().xy / uSize);
  if (source.a == 0.0 || (uHighlights == 0.0 && uShadows == 0.0)) {
    fragColor = source;
    return;
  }

  vec3 rgb = source.rgb / source.a;
  float luma = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
  float light = clamp((luma - 0.55) / 0.45, 0.0, 1.0);
  float dark = clamp(luma / 0.45, 0.0, 1.0);
  // The range endpoints stay fixed. The derivative remains nonnegative at
  // every slider value, so lowering highlights never reverses adjacent tones.
  float amount = 0.45 * (uHighlights * light * (1.0 - light) +
                        uShadows * dark * (1.0 - dark));
  vec3 adjusted = amount >= 0.0
      ? mix(rgb, vec3(1.0), amount / max(1.0 - luma, 0.00001))
      : rgb * (1.0 + amount / max(luma, 0.00001));
  fragColor = vec4(adjusted * source.a, source.a);
}
