#version 460 core
#include <flutter/runtime_effect.glsl>

// Faint noise for the frosted-glass background (see _Grain in lib/ui/theme.dart): 0, 1 or 2 levels per pixel,
// different for every pixel and never repeating, drawn with BlendMode.plus.
out vec4 fragColor;

float hash(vec2 p) {
  vec3 p3 = fract(vec3(p.xyx) * .1031);
  p3 += dot(p3, p3.yzx + 33.33);
  return fract((p3.x + p3.y) * p3.z);
}

void main() {
  vec2 p = FlutterFragCoord().xy;
  float v = (step(.5, hash(p)) + step(.5, hash(p + vec2(113.0, 271.0)))) / 255.0;
  fragColor = vec4(v, v, v, v);
}
