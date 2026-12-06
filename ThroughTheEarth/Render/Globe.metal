#include <metal_stdlib>
using namespace metal;

// Shared by every draw. All float4 so the Swift and Metal layouts match exactly.
struct Uniforms {
    float4 color;   // premultiplied
    float4 view;    // centre x, centre y, focal length (all in points), pixels per point
    float4 up;      // xyz: the zenith in the phone's frame; w: 1 = draw only below the horizon, 2 = only above
    float4 size;    // view width and height in points
};

struct VOut {
    float4 position [[position]];
};

// Vertices already projected to screen points on the CPU.
vertex VOut screen_vertex(uint vid [[vertex_id]],
                          const device packed_float2 *points [[buffer(0)]],
                          constant Uniforms &u [[buffer(1)]]) {
    float2 p = points[vid];
    VOut o;
    o.position = float4(p.x / u.size.x * 2 - 1, 1 - p.y / u.size.y * 2, 0, 1);
    return o;
}

// One triangle that covers the screen.
vertex VOut cover_vertex(uint vid [[vertex_id]]) {
    VOut o;
    o.position = float4(vid == 1 ? 3.0 : -1.0, vid == 2 ? 3.0 : -1.0, 0, 1);
    return o;
}

// Used when only the stencil is written.
fragment float4 no_colour() {
    return float4(0);
}

// The map fades with distance: about 7.4% per step over 12 steps from 300 km to 17,500 km,
// leaving roughly 40% at the antipode. Done per pixel from the direction it looks along:
// a point a central angle θ away sits θ/2 below the horizon.
fragment float4 shade(VOut in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
    float2 pt = in.position.xy / u.view.w;
    float3 d = normalize(float3((pt.x - u.view.x) / u.view.z, -(pt.y - u.view.y) / u.view.z, -1.0));
    float s = dot(u.up.xyz, d);                 // sine of the elevation
    float edge = 1.0;
    if (u.up.w > 0.5) {
        float side = u.up.w > 1.5 ? s : -s;
        edge = clamp(side / max(fwidth(s), 1e-6), 0.0, 1.0);   // soft cut at the horizon
        if (edge <= 0.0) discard_fragment();
    }
    float km = 2.0 * asin(clamp(-s, 0.0, 1.0)) * 6371.0;
    float steps = km < 300.0 ? km / 300.0 : min(12.0, 1.0 + 11.0 * log(km / 300.0) / log(17500.0 / 300.0));
    return u.color * (pow(0.926, steps) * edge);
}
