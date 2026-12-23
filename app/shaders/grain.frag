#version 460 core
#include <flutter/runtime_effect.glsl>

// Faint noise for the frosted-glass background (see _Grain in lib/ui/theme.dart): 0, 1 or 2 levels per pixel,
// different for every pixel and never repeating, drawn with BlendMode.plus. It runs for every pixel of every frame, so
// one random number a pixel does: a quarter of them give 0, half 1 and a quarter 2, as two coins tossed would.
out vec4 fragColor;

float hash(vec2 p) {
  vec3 p3 = fract(vec3(p.xyx) * .1031);
  p3 += dot(p3, p3.yzx + 33.33);
  return fract((p3.x + p3.y) * p3.z);
}

void main() {
  float v = floor(hash(FlutterFragCoord().xy) * 2.0 + .5) / 255.0;
  fragColor = vec4(v, v, v, v);
}
