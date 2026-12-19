#include <metal_stdlib>
using namespace metal;

// MARK: - Shared Types (CPU ↔ GPU)
// These must match the Swift-side GlyphInstance struct exactly.

struct GlyphVertex {
    float2 position [[attribute(0)]];   // Unit quad vertex (0,0)→(1,1)
};

/// Per-instance data for each glyph to be rendered.
/// Passed from CPU as an instance buffer.
struct GlyphInstance {
    // Target position on screen (top-left corner, in pixels)
    float2 targetOrigin;
    // Size of the glyph quad on screen (in pixels)
    float2 targetSize;
    // Position of the glyph in the atlas texture (in pixels)
    float2 atlasOrigin;
    // Size of the glyph region in the atlas (in pixels)
    float2 atlasSize;
    // RGBA color to tint the glyph
    float4 color;
};

/// Uniforms passed once per draw call.
struct Uniforms {
    float2 viewportSize;    // Viewport dimensions in pixels
    float2 atlasSize;       // Atlas texture dimensions in pixels
};

// MARK: - Vertex → Fragment data

struct GlyphFragmentInput {
    float4 position [[position]];
    float2 atlasUV;
    float4 color;
};

// MARK: - Vertex Shader
/// Transforms each glyph instance's unit quad into screen-space clip coordinates.
/// Each glyph is drawn as a textured quad (2 triangles, 6 vertices via unit quad).

vertex GlyphFragmentInput glyph_vertex(
    uint vertexID [[vertex_id]],
    uint instanceID [[instance_id]],
    constant float2 *unitVertices [[buffer(0)]],
    constant GlyphInstance *instances [[buffer(1)]],
    constant Uniforms &uniforms [[buffer(2)]]
) {
    float2 unitVertex = unitVertices[vertexID];
    GlyphInstance instance = instances[instanceID];

    // Scale unit vertex to glyph size and position on screen
    float2 pixelPosition = unitVertex * instance.targetSize + instance.targetOrigin;

    // Convert pixel coordinates to Metal clip space:
    // x: [0, viewportWidth] → [-1, 1]
    // y: [0, viewportHeight] → [1, -1] (flipped — Metal's Y is up, we want Y-down)
    float2 clipPosition = float2(
        (pixelPosition.x / uniforms.viewportSize.x) * 2.0 - 1.0,
        1.0 - (pixelPosition.y / uniforms.viewportSize.y) * 2.0
    );

    // Compute atlas UV coordinates (normalized 0..1)
    float2 atlasUV = (unitVertex * instance.atlasSize + instance.atlasOrigin) / uniforms.atlasSize;

    GlyphFragmentInput output;
    output.position = float4(clipPosition, 0.0, 1.0);
    output.atlasUV = atlasUV;
    output.color = instance.color;
    return output;
}

// MARK: - Fragment Shader
/// Samples the glyph's alpha from the atlas and multiplies by the instance color.
/// This is why we rasterize alpha-only: same glyph, any color, single atlas entry.

fragment float4 glyph_fragment(
    GlyphFragmentInput input [[stage_in]],
    texture2d<float> atlas [[texture(0)]]
) {
    constexpr sampler atlasSampler(mag_filter::linear, min_filter::linear);

    // Sample alpha from the atlas (r8Unorm → value is in .r channel)
    float alpha = atlas.sample(atlasSampler, input.atlasUV).r;

    // Multiply glyph color by sampled alpha
    float4 color = input.color;
    color.a *= alpha;

    return color;
}

// MARK: - Selection/Cursor Rectangle Shaders
// Simple colored rectangle rendering for selections, cursors, highlights.

struct RectInstance {
    float2 origin;
    float2 size;
    float4 color;
    float cornerRadius;
};

struct RectFragmentInput {
    float4 position [[position]];
    float2 localPosition;   // Position within the rect (0,0)→(size)
    float2 size [[flat]];
    float4 color [[flat]];
    float cornerRadius [[flat]];
};

vertex RectFragmentInput rect_vertex(
    uint vertexID [[vertex_id]],
    uint instanceID [[instance_id]],
    constant float2 *unitVertices [[buffer(0)]],
    constant RectInstance *instances [[buffer(1)]],
    constant Uniforms &uniforms [[buffer(2)]]
) {
    float2 unitVertex = unitVertices[vertexID];
    RectInstance instance = instances[instanceID];

    float2 pixelPosition = unitVertex * instance.size + instance.origin;

    float2 clipPosition = float2(
        (pixelPosition.x / uniforms.viewportSize.x) * 2.0 - 1.0,
        1.0 - (pixelPosition.y / uniforms.viewportSize.y) * 2.0
    );

    RectFragmentInput output;
    output.position = float4(clipPosition, 0.0, 1.0);
    output.localPosition = unitVertex * instance.size;
    output.size = instance.size;
    output.color = instance.color;
    output.cornerRadius = instance.cornerRadius;
    return output;
}

fragment float4 rect_fragment(RectFragmentInput input [[stage_in]]) {
    // SDF for rounded rectangle
    float2 halfSize = input.size / 2.0;
    float2 center = halfSize;
    float2 p = abs(input.localPosition - center);

    float2 shrunk = halfSize - input.cornerRadius;
    float2 d = max(float2(0.0), p - shrunk);
    float distance = length(d) - input.cornerRadius;

    if (distance > 0.5) {
        discard_fragment();
    }

    float4 color = input.color;
    // Antialiased edge
    color.a *= 1.0 - smoothstep(-0.5, 0.5, distance);
    return color;
}
