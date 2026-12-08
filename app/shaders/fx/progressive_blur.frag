// Continuous per-pixel variable-radius progressive backdrop blur for Impeller
// (ui.ImageFilter.shader inside BackdropFilter). Produces a C²-smooth ramp from
// radius = 0 at the clear outer edge (zero hard boundary) to u_max_radius at
// the bar edge in a single GPU pass, using IGN-rotated concentric Gaussian rings.

#version 460 core

#include <flutter/runtime_effect.glsl>

precision highp float;

// Engine-populated backdrop texture dimensions in physical pixels.
uniform vec2 u_size;
// Physical-px coordinate of the clear edge (progress = 0).
uniform float u_start;
// Physical-px coordinate of the maximally blurred edge (progress = 1).
uniform float u_end;
// 0.0 = vertical (Y), 1.0 = horizontal (X).
uniform float u_axis;
// Maximum blur disk radius in physical pixels (~2.0 * sigma * dpr).
uniform float u_max_radius;
// Engine-populated backdrop texture.
uniform sampler2D u_texture;

out vec4 frag_color;

// Interleaved Gradient Noise (Jimenez 2014): decorrelates ring angles across
// neighboring pixels so 37 taps read as smooth optical Gaussian blur without
// concentric stepping or text ghosting.
float ign(vec2 p) {
  return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

void main() {
  vec2 fc = FlutterFragCoord().xy;
  vec2 inv_size = 1.0 / max(u_size, vec2(1.0));
  vec2 half_px = 0.5 * inv_size;
  vec2 uv = clamp(fc * inv_size, half_px, 1.0 - half_px);

  float coord = (u_axis < 0.5) ? fc.y : fc.x;
  float span = u_end - u_start;
  if (abs(span) < 0.5 || u_max_radius <= 0.12) {
    frag_color = texture(u_texture, uv);
    return;
  }

  float t = clamp((coord - u_start) / span, 0.0, 1.0);
  // Smooth ease-in power ramp (zero value & zero slope at t = 0) so the clear
  // boundary blends imperceptibly with zero visible crease.
  float radius = u_max_radius * pow(t, 2.2);

  if (radius < 0.15) {
    frag_color = texture(u_texture, uv);
    return;
  }

  float angle0 = ign(fc) * 6.2831853;
  vec4 sum = texture(u_texture, uv);
  float total_w = 1.0;

  // Ring 1: r = 0.28 * radius, Gaussian weight exp(-2.0 * 0.28^2) ~= 0.855, 8 taps.
  {
    float r = radius * 0.28;
    float w = 0.855;
    for (int i = 0; i < 8; i++) {
      float a = angle0 + float(i) * 0.78539816;
      vec2 o = vec2(cos(a), sin(a)) * r * inv_size;
      sum += texture(u_texture, clamp(uv + o, half_px, 1.0 - half_px)) * w;
      total_w += w;
    }
  }

  // Ring 2: r = 0.60 * radius, Gaussian weight exp(-2.0 * 0.60^2) ~= 0.487, 12 taps.
  {
    float r = radius * 0.60;
    float w = 0.487;
    for (int i = 0; i < 12; i++) {
      float a = angle0 + 0.26179939 + float(i) * 0.52359878;
      vec2 o = vec2(cos(a), sin(a)) * r * inv_size;
      sum += texture(u_texture, clamp(uv + o, half_px, 1.0 - half_px)) * w;
      total_w += w;
    }
  }

  // Ring 3: r = 0.96 * radius, Gaussian weight exp(-2.0 * 0.96^2) ~= 0.158, 16 taps.
  {
    float r = radius * 0.96;
    float w = 0.158;
    for (int i = 0; i < 16; i++) {
      float a = angle0 + 0.19634954 + float(i) * 0.39269908;
      vec2 o = vec2(cos(a), sin(a)) * r * inv_size;
      sum += texture(u_texture, clamp(uv + o, half_px, 1.0 - half_px)) * w;
      total_w += w;
    }
  }

  frag_color = sum / total_w;
}
