// DeepCloud Built-In Deblur DoG (Lightweight Mobile/TV Edition)
//!DESC Anime4K-Deblur-DoG
//!HOOK LUMA
//!BIND HOOKED

vec4 hook() {
    float c  = HOOKED_texOff(vec2(0.0, 0.0)).r;
    float n1 = HOOKED_texOff(vec2(0.0, -1.0)).r;
    float s1 = HOOKED_texOff(vec2(0.0, 1.0)).r;
    float w1 = HOOKED_texOff(vec2(-1.0, 0.0)).r;
    float e1 = HOOKED_texOff(vec2(1.0, 0.0)).r;

    float n2 = HOOKED_texOff(vec2(0.0, -2.0)).r;
    float s2 = HOOKED_texOff(vec2(0.0, 2.0)).r;
    float w2 = HOOKED_texOff(vec2(-2.0, 0.0)).r;
    float e2 = HOOKED_texOff(vec2(2.0, 0.0)).r;

    float g1 = c * 0.4 + (n1 + s1 + w1 + e1) * 0.15;
    float g2 = c * 0.2 + (n1 + s1 + w1 + e1) * 0.12 + (n2 + s2 + w2 + e2) * 0.08;
    float dog = clamp((g1 - g2) * 2.2, -0.22, 0.22);

    float minV = min(c, min(min(n1, s1), min(w1, e1)));
    float maxV = max(c, max(max(n1, s1), max(w1, e1)));
    float outLuma = clamp(c + dog, minV * 0.94, maxV * 1.06);

    vec4 col = HOOKED_tex(HOOKED_pos);
    col.r = outLuma;
    return col;
}
