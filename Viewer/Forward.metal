#include <metal_stdlib>
using namespace metal;

struct Vertex { packed_float3 p, n; float2 uv; };
struct Matrices { float4x4 mvp, normal; };
struct Paint { float4 color, uv; };
struct Varyings { float4 p [[position]]; float3 n; float2 uv; };

vertex Varyings transformVertex(uint i [[vertex_id]], device const Vertex *v [[buffer(0)]],
                               constant Matrices &u [[buffer(1)]]) {
    return {u.mvp * float4(float3(v[i].p),1.0),
            (u.normal * float4(float3(v[i].n),0.0)).xyz, v[i].uv};
}
float4 shade(float3 normal, float4 base) {
    const float3 light = normalize(float3(0.3,0.85,-0.45));
    float diffuse = saturate(dot(normalize(normal),light));
    return float4(base.rgb * (0.34 + 0.66 * diffuse), base.a);
}
fragment float4 solid(Varyings in [[stage_in]], constant Paint &p [[buffer(0)]]) {
    return shade(in.n,p.color);
}
fragment float4 textured(Varyings in [[stage_in]], constant Paint &p [[buffer(0)]],
                         texture2d<float> image [[texture(0)]]) {
    constexpr sampler s(address::repeat, filter::linear, mip_filter::linear);
    float2 uv = in.uv * p.uv.xy + p.uv.zw;
    return shade(in.n, p.color * image.sample(s, float2(uv.x,1.0-uv.y)));
}
