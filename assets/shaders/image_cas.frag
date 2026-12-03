#version 460 core
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uIntensity;
uniform sampler2D uTexture;

out vec4 fragColor;

void main() {
    vec2 uv = FlutterFragCoord().xy / max(uSize, vec2(1.0));
    vec2 px = 1.0 / max(uSize, vec2(1.0));

    vec4 center = texture(uTexture, uv);
    vec3 c = center.rgb;
    vec3 n = texture(uTexture, uv + vec2(0.0, -px.y)).rgb;
    vec3 s = texture(uTexture, uv + vec2(0.0, px.y)).rgb;
    vec3 w = texture(uTexture, uv + vec2(-px.x, 0.0)).rgb;
    vec3 e = texture(uTexture, uv + vec2(px.x, 0.0)).rgb;

    vec3 minRGB = min(c, min(min(n, s), min(w, e)));
    vec3 maxRGB = max(c, max(max(n, s), max(w, e)));
    vec3 amp = sqrt(clamp(min(minRGB, 1.0 - maxRGB) / max(maxRGB, vec3(1e-4)), 0.0, 1.0));
    vec3 weight = amp * (-0.10 - 0.08 * clamp(uIntensity, 0.0, 1.0));

    vec3 outRGB = clamp((c + (n + s + w + e) * weight) / (1.0 + 4.0 * weight), 0.0, 1.0);
    fragColor = vec4(outRGB, center.a);
}
