// One triangle covers the visible rectangle. Do not sample the decoder's
// padded rows or interpolate chroma between adjacent 2x2 groups.
float4 Vertex(uint id : SV_VertexID) : SV_Position {
  return float4(id == 1 ? 3.0 : -1.0, id == 2 ? -3.0 : 1.0, 0.0, 1.0);
}

Texture2D<float> luma : register(t0);
Texture2D<float2> chroma : register(t1);

float4 Pixel(float4 position : SV_Position) : SV_Target {
  int2 p = int2(position.xy);
  int y = int(round(255.0 * luma.Load(int3(p, 0))));
  int2 uv = int2(round(255.0 * chroma.Load(int3(p >> 1, 0)))) - 128;
  // Same BT.601 limited-range constants, integer rounding and clipping as
  // libyuv's x86 I420ToABGR path used for Flutter pixel buffers.
  int base = ((y * 257 * 18997) >> 16) - 1160;
  int3 rgb = base + int3(102 * uv.y, -25 * uv.x - 52 * uv.y, 128 * uv.x);
  return float4(float3(clamp(rgb >> 6, 0, 255)) / 255.0, 1.0);
}
