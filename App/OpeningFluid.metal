#include <metal_stdlib>
using namespace metal;

struct QuadOut { float4 position [[position]]; float2 uv; };
vertex QuadOut openingQuad(uint id [[vertex_id]]) {
    const float2 corners[] = {float2(-1,-1), float2(1,-1), float2(-1,1), float2(1,1)};
    float2 p = corners[id];
    return {float4(p, 0, 1), float2(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5)};
}
struct PointOut { float4 position [[position]]; float size [[point_size]]; float sigma; };
vertex PointOut openingPoint(uint id [[vertex_id]], device const float3 *points [[buffer(0)]]) {
    float3 p = points[id];
    return {float4(p.x / 683.0, -p.y / 512.0, 0, 1), p.z * 3.0, p.z};
}
fragment half4 openingBump(PointOut in [[stage_in]], float2 coord [[point_coord]]) {
    float2 q = (coord - 0.5) * 6.0;
    float value = (9.0 / (2.0 * M_PI_F)) / (in.sigma * in.sigma) * max(exp(-0.5 * dot(q,q)) - 0.011, 0.0) * 1.05;
    return half4(half(value));
}
constexpr sampler linearSampler(coord::normalized, address::clamp_to_edge, filter::linear);
fragment half4 openingCover(QuadOut in [[stage_in]], texture2d<half> field [[texture(0)]], texture2d<half> text [[texture(1)]], constant float4 &params [[buffer(0)]]) {
    float value = mix(float(field.sample(linearSampler, in.uv).r), float(text.sample(linearSampler, in.uv).a), params.y);
    return half4(half(smoothstep(0.34, 0.66, value)));
}
fragment half4 openingBlur(QuadOut in [[stage_in]], texture2d<half> source [[texture(0)]], constant float2 &d [[buffer(0)]]) {
    float4 c = float4(source.sample(linearSampler, in.uv)) * 0.19947;
    c += (float4(source.sample(linearSampler, in.uv + d * 1.4117)) + float4(source.sample(linearSampler, in.uv - d * 1.4117))) * 0.29614;
    c += (float4(source.sample(linearSampler, in.uv + d * 3.2941)) + float4(source.sample(linearSampler, in.uv - d * 3.2941))) * 0.09137;
    c += (float4(source.sample(linearSampler, in.uv + d * 5.1765)) + float4(source.sample(linearSampler, in.uv - d * 5.1765))) * 0.01276;
    return half4(c);
}
float4 openingSoft(texture2d<half> source, float2 uv) {
    float2 z = float2(source.get_width(), source.get_height()), p = uv * z - 0.5, f = fract(p); p -= f;
    float2 f2 = f*f, f3 = f2*f, w0 = (1-f)*(1-f)*(1-f)/6, w1 = (4-6*f2+3*f3)/6, w3 = f3/6;
    float2 w2 = 1-w0-w1-w3, g0 = w0+w1, g1 = w2+w3, h0 = (p-0.5+w1/g0)/z, h1 = (p+1.5+w3/g1)/z;
    return (float4(source.sample(linearSampler,h0))*g0.x + float4(source.sample(linearSampler,float2(h1.x,h0.y)))*g1.x)*g0.y +
           (float4(source.sample(linearSampler,float2(h0.x,h1.y)))*g0.x + float4(source.sample(linearSampler,h1))*g1.x)*g1.y;
}
fragment half4 openingHeight(QuadOut in [[stage_in]], texture2d<half> s0 [[texture(0)]], texture2d<half> s1 [[texture(1)]], texture2d<half> s2 [[texture(2)]], texture2d<half> s3 [[texture(3)]]) {
    float4 b = float4(openingSoft(s0,in.uv).r, openingSoft(s1,in.uv).r, openingSoft(s2,in.uv).r, openingSoft(s3,in.uv).r);
    return half4(half(dot(b*b,float4(4,9,16,20))),half(b.y),half(b.z),1);
}
struct OpeningUniforms { float4 params; float4 title; };
fragment half4 openingMetal(QuadOut in [[stage_in]], texture2d<half> field [[texture(0)]], texture2d<half> text [[texture(1)]], texture2d<half> hill [[texture(2)]], constant OpeningUniforms &uniforms [[buffer(0)]]) {
    float t=uniforms.params.x, settled=uniforms.params.y, cool=uniforms.params.z, glide=uniforms.params.w;
    float2 p=(in.uv-0.5)*float2(1366,1024);
    p=(p-uniforms.title.xy*glide)/mix(1.0,uniforms.title.z,glide);
    float2 u=p/float2(1366,1024)+0.5;
    float2 inside=step(float2(0),u)*step(u,float2(1)); float in1=inside.x*inside.y;
    float f=mix(float(field.sample(linearSampler,u).r),float(text.sample(linearSampler,u).a),settled)*in1;
    float w=max(fwidth(f)*0.75,0.004), mask=smoothstep(0.5-w,0.5+w,f);
    float2 e=float2(1.5/1366.0,1.5/1024.0);
    float2 g=float2(openingSoft(hill,u+float2(e.x,0)).r-openingSoft(hill,u-float2(e.x,0)).r, openingSoft(hill,u+float2(0,e.y)).r-openingSoft(hill,u-float2(0,e.y)).r)/3;
    float3 n=normalize(float3(-g*1.25,1)), r=reflect(float3(0,0,-1),n);
    float3 key=normalize(float3(-0.42+0.5*sin(t*1.1)-p.x*0.0005,0.74,0.62));
    float3 c=float3(0.0050,0.0056,0.0066);
    c+=float3(0.040,0.045,0.052)*smoothstep(-0.1,1.0,r.y);
    c+=float3(0.33,0.35,0.37)*pow(max(dot(r,key),0.0),16.0);
    c+=float3(0.060,0.064,0.070)*pow(1-n.z,2.0)*2;
    c+=float3(0.030,0.016,0.008)*pow(max(dot(r,normalize(float3(0.35,-0.8,0.25))),0.0),5.0)*(1-cool);
    c=mix(c,float3(0.0086,0.0097,0.0103),cool); c=pow(c,float3(1.0/2.2));
    float2 low=openingSoft(hill,u+float2(0,9.0/1024.0)).gb;
    float sh=(1-mask)*(low.x*0.05+low.y*0.10)*in1, back=1-glide, a=mix(back,1.0,mask);
    return half4(float4(mix(float3(1-sh)*back,c,mask),a)*(1-smoothstep(3.16,3.2,t)));
}
