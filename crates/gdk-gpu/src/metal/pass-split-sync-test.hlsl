// Shaders for render-pass UAV barrier split and state-preservation tests.
cbuffer UserData : register(b0, space0) { uint4 ud; }; // heap_index, frame, width, height

struct V { float4 position : SV_Position; };

V vs_main(uint id : SV_VertexID)
{
    V v;
    float2 uv = float2((id << 1) & 2, id & 2);
    v.position = float4(uv * float2(2, -2) + float2(-1, 1), 0, 1);
    return v;
}

uint expected_val(uint2 q, uint frame)
{
    return (frame * 0x9E3779B1u) ^ (q.y << 16) ^ q.x;
}

float4 ps_write(V v) : SV_Target0
{
    RWTexture2D<uint> scratch = ResourceDescriptorHeap[ud.x];
    uint2 p = uint2(v.position.xy);
    uint acc = p.x * 7u + p.y;
    [loop] for (uint i = 0; i < 256u; i++)
        acc = acc * 1664525u + 1013904223u;
    scratch[p] = expected_val(p, ud.y) + ((ud.z == 0u && acc == 0u) ? 1u : 0u);
    return float4(0, 0, 1, 1);
}

uint2 mirrored_coord(uint2 p)
{
    return uint2(ud.z - 1u - p.x, ud.w - 1u - p.y);
}

float4 ps_read_uav(V v) : SV_Target0
{
    RWTexture2D<uint> scratch = ResourceDescriptorHeap[ud.x];
    uint2 q = mirrored_coord(uint2(v.position.xy));
    return scratch[q] == expected_val(q, ud.y) ? float4(0, 1, 0, 1) : float4(1, 0, 0, 1);
}

float4 ps_read_srv(V v) : SV_Target0
{
    Texture2D<uint> scratch = ResourceDescriptorHeap[ud.x + 1u];
    uint2 q = mirrored_coord(uint2(v.position.xy));
    return scratch.Load(int3(q, 0)) == expected_val(q, ud.y) ? float4(0, 1, 0, 1) : float4(1, 0, 0, 1);
}
