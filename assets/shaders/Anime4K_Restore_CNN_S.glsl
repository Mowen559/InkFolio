// DeepCloud Built-In Anime4K Restore (Lightweight Mobile/TV Edition)
//!DESC Anime4K-Restore-Light
//!HOOK LUMA
//!BIND HOOKED

vec4 hook() {
    vec2 d = HOOKED_pt;
    float c  = HOOKED_texOff(vec2(0.0, 0.0)).r;
    float n  = HOOKED_texOff(vec2(0.0, -1.0)).r;
    float s  = HOOKED_texOff(vec2(0.0, 1.0)).r;
    float w  = HOOKED_texOff(vec2(-1.0, 0.0)).r;
    float e  = HOOKED_texOff(vec2(1.0, 0.0)).r;
    float nw = HOOKED_texOff(vec2(-1.0, -1.0)).r;
    float ne = HOOKED_texOff(vec2(1.0, -1.0)).r;
    float sw = HOOKED_texOff(vec2(-1.0, 1.0)).r;
    float se = HOOKED_texOff(vec2(1.0, 1.0)).r;

    float minV = min(c, min(min(n, s), min(w, e)));
    float maxV = max(c, max(max(n, s), max(w, e)));
    float blur = (n + s + w + e) * 0.15 + (nw + ne + sw + se) * 0.05 + c * 0.2;
    float edge = clamp((c - blur) * 1.45, -0.18, 0.18);
    float outLuma = clamp(c + edge, minV * 0.96, maxV * 1.04);

    vec4 col = HOOKED_tex(HOOKED_pos);
    col.r = outLuma;
    return col;
}
