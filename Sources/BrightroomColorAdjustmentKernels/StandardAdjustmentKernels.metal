#if defined(__METAL_CIKERNEL__)
#include <CoreImage/CoreImage.h>
using namespace metal;

// Move the crossover of two smooth tonal weights to the authored split.
// The endpoints stay fixed and the two weights are equal at the split.
static float standardTransition(float x, float split) {
  return x * (1.0f - split) / (x * (1.0f - split) + (1.0f - x) * split);
}

static float standardCurve(float value, float4 amount, float3 split) {
  if (value <= 0.0f || value >= 1.0f) return value;
  float x = sqrt(value);
  if (x < split.y) {
    const float t = x / split.y;
    const float weight = 1.0f - standardTransition(t, split.x / split.y);
    x += amount.x * x * (1.0f - t) * weight;
  } else {
    const float t = (x - split.y) / (1.0f - split.y);
    const float weight = standardTransition(t, (split.z - split.y) / (1.0f - split.y));
    x += amount.w * (1.0f - x) * t * weight;
  }
  x += x * (1.0f - x) * mix(amount.y, amount.z, standardTransition(x, split.y));
  return x * x;
}

extern "C" { namespace coreimage {

  float4 brightroomStandardParametricCurve(sample_t source, float4 amounts, float3 splits) {
    if (source.a <= 0.0f) return source;
    const float3 rgb = unpremultiply(source).rgb;
    const float lo = min(rgb.r, min(rgb.g, rgb.b));
    const float hi = max(rgb.r, max(rgb.g, rgb.b));
    const float lower = standardCurve(lo, amounts, splits);
    const float upper = standardCurve(hi, amounts, splits);
    const float3 mapped = hi > lo
      ? lower + (rgb - lo) * ((upper - lower) / (hi - lo))
      : float3(lower);
    return premultiply(float4(mapped, source.a));
  }

  float4 brightroomStandardColorCalibration(sample_t source, float3 hue, float3 saturation, float shadowTint) {
    if (source.a <= 0.0f) return source;
    const float3 rgb = unpremultiply(source).rgb;
    // Channel differences keep neutrals fixed for every primary adjustment.
    const float3 previous = rgb.brg - rgb;
    const float3 next = rgb.gbr - rgb;
    const float3 hueShift = previous * hue.brg - next * hue.gbr;
    const float3 saturationShift = previous * saturation.brg + next * saturation.gbr;
    const float tone = saturate(dot(rgb, float3(0.228974564f, 0.691738522f, 0.079286914f)));
    const float tint = shadowTint * tone * (1.0f - smoothstep(0.0f, 0.5f, tone));
    const float3 result = rgb + 0.25f * (hueShift - saturationShift) + tint * float3(0.1f, -0.1f, 0.1f);
    return premultiply(float4(result, source.a));
  }

  float4 brightroomStandardTonalPoint(sample_t source, float whites, float blacks) {
    if (source.a <= 0.0f) return source;
    const float3 rgb = unpremultiply(source).rgb;
    const float t = clamp(dot(rgb, float3(0.228974564f, 0.691738522f, 0.079286914f)), 0.0f, 1.0f);
    const float gain = exp2(whites * t * t);
    const float lift = 0.25f * blacks * (1.0f - t) * (1.0f - t);
    return premultiply(float4(rgb * gain + lift, source.a));
  }

  float4 brightroomStandardColorGrading(sample_t source, float4 shadows, float4 midtones,
    float4 highlights, float4 global, float blending, float balance) {
    if (source.a <= 0.0f) return source;
    const float3 rgb = unpremultiply(source).rgb;
    const float tone = clamp(dot(rgb, float3(0.228974564f, 0.691738522f, 0.079286914f)), 0.0f, 1.0f);
    const float t = clamp(tone + 0.25f * balance, 0.0f, 1.0f);
    float3 weights = float3(
      1.0f - smoothstep(0.0f, 0.5f + 0.5f * blending, t),
      4.0f * t * (1.0f - t),
      smoothstep(0.5f - 0.5f * blending, 1.0f, t));
    weights /= max(dot(weights, float3(1.0f)), 1e-6f);
    const float4 correction = shadows * weights.x + midtones * weights.y + highlights * weights.z + global;
    return premultiply(float4(rgb * exp2(correction.w) + correction.xyz * (4.0f * tone * (1.0f - tone)), source.a));
  }

  float4 brightroomStandardDetail(sample_t source, sample_t neighborhood, float amount) {
    if (source.a <= 0.0f) return source;
    const float3 rgb = unpremultiply(source).rgb;
    const float3 guide = unpremultiply(neighborhood).rgb;
    return premultiply(float4(rgb + amount * (rgb - guide), source.a));
  }

}}
#endif
