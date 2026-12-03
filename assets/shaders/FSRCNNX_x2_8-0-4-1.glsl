// DeepCloud Built-In FSRCNNX-Style Detail Reconstruction (Lightweight Mobile/TV Edition)
//!DESC FSRCNNX-Light
//!HOOK LUMA
//!BIND HOOKED
//!WHEN OUTPUT.w LUMA.w > OUTPUT.h LUMA.h > *

vec4 hook() {
    float c  = HOOKED_texOff(vec2(0.0, 0.0)).r;
    float n  = HOOKED_texOff(vec2(0.0, -1.0)).r;
    float s  = HOOKED_texOff(vec2(0.0, 1.0)).r;
    float w  = HOOKED_texOff(vec2(-1.0, 0.0)).r;
    float e  = HOOKED_texOff(vec2(1.0, 0.0)).r;

    float avg = (n + s + w + e) * 0.25;
    float localRange = max(max(n, s), max(w, e)) - min(min(n, s), min(w, e));
    float gain = mix(0.95, 0.35, clamp(localRange * 2.5, 0.0, 1.0));
    float outLuma = clamp(c + (c - avg) * gain, 0.0, 1.0);

    vec4 col = HOOKED_tex(HOOKED_pos);
    col.r = outLuma;
    return col;
}
