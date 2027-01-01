#version 460 core
// The player's card: a pitch at night printed in foil. The mown stripes catch
// the light the way real grass does, every other one the opposite way, so
// they trade places as the phone turns; the pitch's own lines and a fine
// glitter take the light with them. See lib/ui/player_card.dart.
#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;     // the card, in its own units
uniform vec2 uTilt;     // the light: -1 to 1 across and down
uniform vec3 uDeep;     // the night around the pitch
uniform vec3 uGrass;    // the grass
uniform vec3 uFoil;     // the metal of this level
uniform float uHolo;    // 0 to 1: every colour in it (the last level)
uniform float uGlitter; // 0 to 1
uniform float uSweep;   // a new level passing over the card, 0 to 1
uniform float uPixel;   // one pixel, in the card's units
uniform vec3 uCircle;   // the centre circle: its middle and radius

out vec4 fragColor;

const float CORNER = 26.0;

float hash(vec2 p) {
  vec3 q = fract(vec3(p.xyx) * 0.1031);
  q += dot(q, q.yzx + 33.33);
  return fract((q.x + q.y) * q.z);
}

// The card's edge: a rectangle with a corner flag's arc taken out of each corner.
float card(vec2 p) {
  vec2 q = abs(p - uSize * 0.5) - uSize * 0.5;
  return max(max(q.x, q.y), CORNER - length(q));
}

float line(float d, float half_) {
  return 1.0 - smoothstep(half_ - uPixel * 0.5, half_ + uPixel * 0.5, abs(d));
}

void main() {
  vec2 p = FlutterFragCoord().xy;
  vec2 uv = p / uSize;
  float edge = card(p);

  // Where the light falls, and the bright band across the card.
  vec2 lamp = vec2(0.5 + uTilt.x * 0.55, 0.32 + uTilt.y * 0.45);
  float near = exp(-dot((uv - lamp) * vec2(1.5, 1.7), (uv - lamp) * vec2(1.5, 1.7)));
  float across = dot(uv - 0.5, normalize(vec2(1.0, 0.5)));
  float band = exp(-pow((across - uTilt.x * 0.75 - 0.12) * 4.6, 2.0));
  float thin = exp(-pow((across - uTilt.x * 0.75 + 0.2) * 13.0, 2.0));
  float light = near * 0.55 + band * 0.5 + thin * 0.32;

  // The mown stripes.
  float mow = uSize.y / 11.0;
  float way = sin((p.y - uCircle.y) / mow * 3.14159265);
  float stripe = smoothstep(-0.12, 0.12, way) * 2.0 - 1.0;
  float lean = clamp(uTilt.y * 0.8 + uTilt.x * 0.5 + (uv.x - 0.5) * 0.7 + 0.25, -1.0, 1.0);
  float grass = 0.5 + 0.2 * stripe * lean;
  // Blades, very fine, along the way they were cut.
  grass += (hash(floor(vec2(p.x * 1.6, p.y * 0.55))) - 0.5) * 0.07;

  vec3 metal = uFoil;
  float hue = across * 1.25 + uTilt.x * 0.55 - uTilt.y * 0.35 + stripe * 0.07 + near * 0.2;
  vec3 every = 0.55 + 0.45 * cos(6.2831853 * (hue + vec3(0.0, 0.33, 0.67)));
  metal = mix(metal, every, uHolo * 0.85);

  vec3 color = mix(uDeep, uGrass, grass * (0.45 + near * 0.75));
  color += metal * light * (0.2 + 0.1 * stripe * lean + uHolo * 0.12);

  // Glitter: each grain faces its own way and shows only when the light does.
  float glint = 0.0;
  for (int i = 0; i < 2; i++) {
    float size = i == 0 ? 3.4 : 5.6;
    vec2 grid = p / size + float(i) * 17.3;
    vec2 cell = floor(grid);
    vec2 face = vec2(hash(cell), hash(cell + 71.7)) * 2.0 - 1.0;
    vec2 at = fract(grid) - 0.5 - (vec2(hash(cell + 5.1), hash(cell + 9.7)) - 0.5) * 0.5;
    float far = length(at) * size;
    float dot_ = 1.0 - smoothstep(0.35, 0.35 + max(uPixel, 0.45), far);
    float glow = exp(-far * far * 1.1) * 0.35;
    glint += smoothstep(0.42, 0.0, length(face - uTilt * 0.9 - (uv - 0.5) * 0.8)) * step(0.45, hash(cell + 19.3)) * (dot_ + glow);
  }
  color += mix(metal, vec3(1.0), 0.45) * glint * uGlitter * (0.3 + light * 0.8);

  // The words' ground: quiet and dark under the numbers.
  color = mix(color, uDeep, smoothstep(0.54, 0.8, uv.y) * 0.74);

  // The pitch's lines: the touchline with its corner arcs, halfway, the circle.
  float lines = line(edge + 9.0, 0.75);
  float ring = length(p - uCircle.xy) - uCircle.z;
  float inside = step(edge, -9.0);
  lines = max(lines, line(p.y - uCircle.y, 0.75) * step(0.0, ring) * inside);
  color = mix(color, metal, lines * clamp(0.3 + light * 0.8, 0.0, 1.0));
  // The metal rim.
  float rim = smoothstep(-2.6 - uPixel, -2.6, edge);
  color = mix(color, metal * (0.5 + light * 0.9), rim);

  // A new level: a bright front passing from corner to corner.
  float front = (uv.x + uv.y) * 0.5 - (uSweep * 1.5 - 0.25);
  color += mix(metal, vec3(1.0), 0.6) * exp(-pow(front * 9.0, 2.0)) * step(0.001, uSweep) * step(uSweep, 0.999);

  float alpha = 1.0 - smoothstep(-uPixel * 0.5, uPixel * 0.5, edge);
  fragColor = vec4(clamp(color, 0.0, 1.0) * alpha, alpha);
}
