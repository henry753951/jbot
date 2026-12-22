enum DepthShader {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct MeshVaryings {
        float4 position [[position]];
        float3 barycentric [[center_no_perspective]];
        float depth;
    };

    vertex MeshVaryings meshVertex(
        uint id [[vertex_id]],
        device const uchar *positions [[buffer(0)]],
        device const uchar *indices [[buffer(1)]],
        constant float4x4 &clipFromLocal [[buffer(2)]],
        constant uint2 &params [[buffer(3)]]
    ) {
        uint index = params.y == 2
            ? uint(reinterpret_cast<device const ushort *>(indices)[id])
            : reinterpret_cast<device const uint *>(indices)[id];
        device const uchar *address = positions + index * params.x;
        float3 point = float3(*reinterpret_cast<device const packed_float3 *>(address));
        float4 clip = clipFromLocal * float4(point, 1.0);
        float3 barycentric = 0.0;
        barycentric[id % 3] = 1.0;
        return { clip, barycentric, clip.w };
    }

    fragment half4 meshFragment(
        MeshVaryings in [[stage_in]],
        constant float4 &style [[buffer(0)]],
        constant float3x3 &screenToSensor [[buffer(1)]],
        texture2d<float> live [[texture(0)]]
    ) {
        // Screen-space derivatives keep the wire weight independent of face size and tilt.
        float3 b = in.barycentric;
        float3 dx = dfdx(b), dy = dfdy(b);
        float depth = in.depth;
        float front = mix(-0.25, 5.45, saturate(style.y));
        if (depth < 0.12 || depth > 5.0 || depth >= front) discard_fragment();
        float coverage = 1.0;
        if (style.w > 0.5) {
            constexpr sampler nearest(coord::normalized, address::clamp_to_edge, filter::nearest);
            float2 uv = (screenToSensor * float3(in.position.xy, 1.0)).xy;
            // Compare before interpolation: blending foreground and background
            // distances would invent surfaces at silhouettes.
            float4 samples = live.gather(nearest, uv);
            float4 valid = select(float4(depth), samples, isfinite(samples) && samples > 0.0);
            float4 margin = max(0.08, 0.05 * valid);
            float4 visible = 1.0 - smoothstep(margin * 0.5, margin * 1.5, depth - valid);
            float2 w = fract(uv * float2(live.get_width(), live.get_height()) - 0.5);
            coverage = mix(mix(visible.w, visible.z, w.x), mix(visible.x, visible.y, w.x), w.y);
            if (coverage < 0.005) discard_fragment();
        }
        float reveal = smoothstep(0.0, 0.32, front - depth);
        float crest = 1.0 - smoothstep(0.0, 0.48, front - depth);
        float scale = max(style.x, 1.0);
        float3 distance = b * rsqrt(max(dx * dx + dy * dy, float3(1e-14)));
        float edge = min(distance.x, min(distance.y, distance.z));
        float wire = 1.0 - smoothstep(-0.5, 0.5, edge - 0.17 * scale);

        // Invert the barycentric gradient for round nodes even on narrow triangles.
        float determinant = dx.x * dy.y - dy.x * dx.y;
        float3 u = b.x - float3(1, 0, 0);
        float3 v = b.y - float3(0, 1, 0);
        float3 x = dy.y * u - dy.x * v;
        float3 y = dx.x * v - dx.y * u;
        float3 squared = x * x + y * y;
        float radius = sqrt(min(squared.x, min(squared.y, squared.z))) / max(abs(determinant), 1e-12);
        float node = 1.0 - smoothstep(-0.5, 0.5, radius - 0.67 * scale);

        half3 purple = half3(0.32h, 0.10h, 0.84h);
        half3 magenta = half3(0.91h, 0.13h, 0.69h);
        half3 orange = half3(1.0h, 0.50h, 0.14h);
        half3 tint = mix(purple, magenta, half(smoothstep(0.82, 1.84, depth)));
        tint = mix(tint, orange, half(smoothstep(1.84, 2.65, depth)));
        half fill = half((1.0 - saturate(style.z)) * (0.39 + 0.09 * crest)
                         * (1.0 - smoothstep(2.65, 3.7, depth)));
        // Subpixel triangles should read as a surface, not a flashing mass of nodes.
        float altitude = rsqrt(max(max(dot(dx, dx), dot(dy, dy)), 1e-12)) / scale;
        float detail = smoothstep(0.7, 3.6, altitude);
        half ink = half(max(0.27 * wire, 0.66 * node) * detail * (1.0 + 0.36 * crest));
        half under = fill * (1.0h - ink);
        return half4(tint * under + half3(ink), under + ink) * half(reveal * coverage);
    }
    """
}
