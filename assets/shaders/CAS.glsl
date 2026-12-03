// DeepCloud Built-In Contrast Adaptive Sharpening (CAS)
//!DESC FidelityFX-CAS-Light
//!HOOK MAIN
//!BIND HOOKED

#define SHARPENING 0.40

vec4 hook() {
    vec3 c = HOOKED_texOff(vec2(0.0, 0.0)).rgb;
    vec3 n = HOOKED_texOff(vec2(0.0, -1.0)).rgb;
    vec3 s = HOOKED_texOff(vec2(0.0, 1.0)).rgb;
    vec3 w = HOOKED_texOff(vec2(-1.0, 0.0)).rgb;
    vec3 e = HOOKED_texOff(vec2(1.0, 0.0)).rgb;

    vec3 minRGB = min(c, min(min(n, s), min(w, e)));
    vec3 maxRGB = max(c, max(max(n, s), max(w, e)));
    vec3 amp = sqrt(clamp(min(minRGB, 1.0 - maxRGB) / max(maxRGB, vec3(1e-4)), 0.0, 1.0));
    vec3 weight = amp * (-0.125 - 0.075 * clamp(SHARPENING, 0.0, 1.0));

    vec3 outRGB = clamp((c + (n + s + w + e) * weight) / (1.0 + 4.0 * weight), 0.0, 1.0);
    return vec4(outRGB, HOOKED_tex(HOOKED_pos).a);
}
