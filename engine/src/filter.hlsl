Texture2D<float> planeY : register(t0);
Texture2D<float2> planeUV : register(t1);
SamplerState bilinear : register(s0);
cbuffer Settings : register(b0) {
 float4 adj;
 float4 tone;
 float4 area;
 float4 texel;
};
struct Vertex {float4 pos:SV_Position;float2 uv:TEXCOORD;};
Vertex vs(uint id:SV_VertexID){
 Vertex o;float2 p=float2((id<<1)&2,id&2);
 o.pos=float4(p.x*2-1,1-p.y*2,0,1);o.uv=p;return o;
}
float4 ps(Vertex i):SV_Target{
 float2 p=(i.uv-.5)*area.xy+.5;
 if(any(p<0)||any(p>1))return float4(0,0,0,1);
 p*=area.zw;
 float y=planeY.SampleLevel(bilinear,p,0);
 float2 uv=planeUV.SampleLevel(bilinear,p,0)-.501961;
 float2 dx=float2(texel.x,0),dy=float2(0,texel.y);
 float mean=.25*(planeY.SampleLevel(bilinear,p+dx,0)+planeY.SampleLevel(bilinear,p-dx,0)+planeY.SampleLevel(bilinear,p+dy,0)+planeY.SampleLevel(bilinear,p-dy,0));
 y+=clamp((y-mean)*adj.z,-.09,.09)*(1-saturate(abs(y-mean)*3));
 y=1.16438*(y-.062745);
 float3 c=y+float3(1.79274*uv.y,-.21325*uv.x-.53291*uv.y,2.1124*uv.x);
 float sat=max(c.r,max(c.g,c.b))-min(c.r,min(c.g,c.b));
 c+=(c-y)*adj.x*(1-saturate(sat));
 c+=adj.y*pow(saturate(1-y),3)*saturate(y*8);
 c=(c-.5)*adj.w+.5+tone.x+float3(tone.z,0,-tone.z);
 return float4(pow(saturate(c),1/max(tone.y,.1)),1);
}
