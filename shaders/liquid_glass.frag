#version 460 core
#include <flutter/runtime_effect.glsl>

// Lente de borde sobre un SDF de rectángulo redondeado.
// Técnica inspirada en Kyant0/AndroidLiquidGlass, escrita de cero para Flutter.
uniform vec2 uSize;     // lo rellena el motor: tamaño de la textura de fondo
uniform vec2 uOrigin;   // esquina del widget en píxeles físicos
uniform vec2 uRect;     // tamaño del widget en píxeles físicos
uniform float uRadius;
uniform float uDepth;    // ancho de la banda que refracta
uniform float uStrength; // desplazamiento máximo
uniform float uChroma;   // 0 = sin dispersión
uniform sampler2D uTexture;

out vec4 fragColor;

float sdRound(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + r;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

vec4 sampleAt(vec2 px) {
  vec2 uv = clamp(px / uSize, vec2(0.001), vec2(0.999));
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  return texture(uTexture, uv);
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  vec2 hs = uRect * 0.5;
  vec2 p = frag - uOrigin - hs;
  float r = min(uRadius, min(hs.x, hs.y));
  float d = sdRound(p, hs, r);
  float t = clamp(1.0 + d / max(uDepth, 1.0), 0.0, 1.0);
  if (t <= 0.0 || d > 0.0) {
    fragColor = sampleAt(frag);
    return;
  }
  vec2 e = vec2(1.0, 0.0);
  vec2 n = vec2(sdRound(p + e.xy, hs, r) - sdRound(p - e.xy, hs, r),
                sdRound(p + e.yx, hs, r) - sdRound(p - e.yx, hs, r));
  n = n / max(length(n), 0.0001);
  float bend = 1.0 - sqrt(max(1.0 - t * t, 0.0));
  vec2 off = -n * bend * uStrength;
  vec4 base = sampleAt(frag + off);
  if (uChroma > 0.0) {
    base.r = sampleAt(frag + off * (1.0 + uChroma)).r;
    base.b = sampleAt(frag + off * (1.0 - uChroma)).b;
  }
  fragColor = base;
}
