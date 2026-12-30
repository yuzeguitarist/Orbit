#include <metal_stdlib>
using namespace metal;

namespace orbit {
    inline float2 direction(float a) { return float2(cos(a), sin(a)); }

    inline float noise(float2 p) {
        float2 fp = floor(p);
        uint2 c = uint2(int2(fp));
        uint base = c.x * 2246822519u + c.y * 3266489917u;
        uint4 h = base + uint4(0u, 2246822519u, 3266489917u, 2246822519u + 3266489917u);
        h = (h ^ (h >> 16)) * 2246822519u;
        float4 v = float4(h ^ (h >> 13)) * 0x1p-32f;
        float2 f = p - fp;
        float2 t = f * f * (3.f - 2.f * f);
        float2 e = mix(v.xz, v.yw, t.x);
        return mix(e.x, e.y, t.y) - .5f;
    }

    inline float ridge(float d, float w) {
        return exp2(-abs(d) / w);
    }

    inline float fine(float d, float w) {
        float aa = max(w, .45f * fwidth(d));
        return ridge(d, aa) * w / aa;
    }

    inline float finePrecomputed(float absD, float fwD, float w) {
        float aa = max(w, fwD);
        return exp2(-absD / aa) * w / aa;
    }
}

// One turn of a filament spans several depths. Angular noise is sampled on a
// circle so neither the ridges nor the moving highlights break at ±π.
[[ stitchable ]] half4 orbitVortex(float2 position, float4 bounds, float time, float focus, float collapse) {
    using namespace orbit;
    float2 uv = (position - bounds.xy) / bounds.zw * 2 - 1;
    focus = mix(focus, 1.f, smoothstep(0.f, .2f, collapse));
    float beat = sin(M_PI_F * collapse);
    float2 p = uv / (.46f + .118f * focus + .024f * beat - .11f * smoothstep(.69f, 1.f, collapse));
    float radius = length(p);
    if (radius > 1.53f || simd_all(radius >= 1.46f)) return 0;
    if (radius < .14f) return half4(0, 0, 0, 1);

    float angle = atan2(p.y, p.x);
    float depth = log(radius);
    // A material point follows both the turning spiral and an inward path in log radius.
    float travel = .12f * time + .28f * collapse;
    float dt = depth + travel;
    float phase = angle + depth * 3.78f - time * .60f - collapse * .61f;
    float2 q = direction(phase);
    float fold = .028f * sin(phase * 3 + .6f) + .038f * noise(q * 3.2f + time * .13f)
               + .010f * noise(q * 10.f + 5.2f);
    float r = radius * (1 + fold);
    float spiral = phase - 2.18f * dt;
    float2 flow = direction(spiral) * (r + 1.1f);
    float cloud = noise(flow * 2.7f + dt * 2.6f);
    float streak = noise(q * 9 + cloud * 1.2f + dt * 5);
    float grain = noise(p * 53);
    float height = r + .022f * cloud + .009f * streak;

    // Break the rim into a few bright seams with dimmer secondary strands.
    float facing = .5f + .5f * cos(2 * spiral + .96f + cloud * 1.4f);
    float filaments = noise(direction(phase + dt * 1.57f) * 14 + 2.4f * cloud);
    float seam = sin(spiral * 3 + 6.6f * height - 2.1f + .98f * cloud + .27f * streak);
    float width = max(.003f, .52f * fwidth(height));
    float mask = smoothstep(.264f, .59f, r) * (1 - smoothstep(.88f, 1.14f, r));
    float hot = saturate(facing * .86f + cloud * 1.06f + .44f * streak + .46f * filaments);

    float rim = 0.f;
    float wisps = 0.f;
    if (!simd_all(r <= .5f)) {
        float fractures = .018f * noise(q * 11 + time * .10f) + grain * .004f;
        float edge = height - .94f + fractures;
        rim = (2.08f * ridge(edge, width) + .30f * ridge(edge, .028f) + .089f * ridge(edge, .09f))
            * (.09f + 1.71f * hot);
        wisps = ridge(height - 1.018f - .12f * cloud, width) * hot * 1.08f;
        wisps += ridge(height - .96f - .095f * streak, width * .79f) * .42f;
    }

    // Fainter winding ridges recede into an unlit core.
    float density = exp2(1.75f * cloud + 2.15f * streak + 1.45f * filaments + .31f * grain);
    float wall = .086f * facing * density + (.095f + .45f * hot) * fine(seam, .085f) * density;
    float arc = sin(2 * phase + 1.12f * r + .74f * cloud + .21f * streak);
    float absArc = abs(arc);
    float fwArc = .45f * fwidth(arc);
    float inner = 1.16f * ridge(height - .415f - facing * .088f + .036f * cloud, width) * hot * (.72f - cloud);
    float threads = finePrecomputed(absArc, fwArc, .023f) * .62f * density
                  * smoothstep(.16f, .43f, r) * (1 - smoothstep(.62f, .91f, r));
    float spray = fine(height - 1.09f - .142f * streak, .0045f) * saturate(3.f * filaments + .12f);
    float light = threads + .89f * spray + (rim + wisps) * smoothstep(.5f, .77f, r)
                + mask * (inner + wall + 1.54f * finePrecomputed(absArc, fwArc, .058f) * hot * density);
    light *= .82f + .46f * focus + .32f * beat;

    float3 gold = float3(1, .788, .456);
    float3 color = 1 - exp(-gold * light);
    color += float3(.017, .020, .030) * smoothstep(.23f, .69f, r) * (1 - smoothstep(.86f, 1.1f, r));
    float body = mix(1 - smoothstep(.91f, 1.02f, height), 1 - smoothstep(.92f, 1.24f, r), .25f);
    float alpha = max(body, max(color.r, color.b));
    return half4(half3(saturate(color)), half(saturate(alpha))) * half(1 - smoothstep(1.16f, 1.46f, radius));
}

#include <SwiftUI/SwiftUI.h>

// Trace the inward spiral backwards to sample the original card. For radial
// speed proportional to 1/r, the squared radius changes linearly with flow.
// Integrating the swirl along that path gives a logarithmic turn.
[[ stitchable ]] half4 orbitInfall(float2 position, SwiftUI::Layer layer, float4 bounds,
                                   float2 target, float t) {
    using namespace orbit;
    float2 halfSize = bounds.zw * .5f;
    float2 center = bounds.xy + halfSize;
    float2 mouth = center + target;
    float2 p = position - mouth;
    float r2 = dot(p, p);
    float reach = min(length(target) + 52.f, 115.f);
    float drain = reach * (.07f + .70f * t) * t;
    float source2 = r2 + drain * drain;
    float turn = 1.35f * log((source2 + 120) / (r2 + 120))
               + 1.45f * t * t / (1 + r2 / (.45f * reach * reach));
    float2 v = direction(turn);
    float2 source = mouth + float2(dot(p, v), dot(p, float2(-v.y, v.x))) * sqrt(source2 / max(.001f, r2));
    if (any(abs(source - center) > halfSize) || any(abs(source - position) > 128.f)) return 0;
    half4 card = layer.sample(source);
    if (card.a <= 0) return 0;

    // Erode in material coordinates so each fragment stays attached as it turns.
    float2 uv = source - center;
    float texture = .33f * noise(uv * .14f) + .13f * noise(uv * .58f);
    float lifetime = .30f + .53f * saturate(sqrt(source2) / reach) + texture;
    float fadeT = smoothstep(0.f, .15f, t);
    float heat = exp2(-abs(lifetime - t) / .055f) * fadeT;
    float coverage = 1 - smoothstep(lifetime - .045f, lifetime + .022f, t);
    coverage *= mix(1.f, smoothstep(-1.f, 4.f, sqrt(r2) - drain * .20f), fadeT);
    card.rgb = mix(card.rgb, half3(1, .82, .49) * card.a, half(heat));
    return card * half(coverage);
}
