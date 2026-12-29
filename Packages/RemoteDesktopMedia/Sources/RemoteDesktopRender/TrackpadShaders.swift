// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
//
// Metal compute and dot-glow shaders adapted from Receptor
// (https://github.com/flewgg/Receptor), Copyright © 2026 Flew, MIT License.

import simd

/// Metal shading language source for the trackpad dot field, compiled at run time so SwiftPM builds
/// and tests work without a `.metal` compilation phase.
enum TrackpadShaders {
    static let updateFunction = "marionette_trackpad_update"
    static let vertexFunction = "marionette_trackpad_vertex"
    static let fragmentFunction = "marionette_trackpad_fragment"

    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    constant float springStiffness = 160.0;
    constant float springDamping = 10.5;
    constant float maximumDisplacement = 3.5;

    constant float fingerReach = 30.0;
    constant float pushStrength = 140.0;
    constant float pushFalloff = 42.0;
    constant float dragFalloff = 100.0;
    constant float maximumDragSpeed = 400.0;
    constant float fullGlowSpeed = 160.0;
    constant float restingGlowRadius = 6.0;
    constant float movingGlowRadius = 8.5;
    constant float hoverBrightness = 0.5;
    constant float hoverFalloff = 60.0;

    constant float rippleWidth = 2.4;
    constant float rippleStrength = 200.0;
    constant float rippleBrightness = 0.4;

    constant float restingBrightness = 0.17;
    constant float restingRadius = 0.28;
    constant float coreExtent = 1.4;
    constant float glowExtent = 7.0;

    struct Dot {
        float4 restAndOffset;       // xy = rest (mm), zw = offset (mm)
        float4 velocityAndPad;      // xy = velocity (mm/s), zw = 0
        float4 heat;                // rgb = heat
    };

    struct FingerState {
        float4 color;               // rgb = colour, a = 1
        float4 positionAndVelocity; // xy = position (mm), zw = velocity (mm/s)
        float4 metrics;             // x = contact size, y = isTouching (> 0.5)
    };

    struct RippleState {
        float4 color;               // rgb = colour, a = 1
        float4 geometry;            // xy = center (mm), z = radius (mm), w = amplitude
    };

    struct FieldUniforms {
        float4 viewport;            // xy = viewportSize (pt), z = pixelsPerPoint, w = pointsPerMillimeter
        float4 timing;              // x = deltaTime, y = riseRate, z = fallRate, w = motionScale (1 or 0)
        uint4 counts;               // x = substeps, y = fingerCount, z = rippleCount, w = dotCount
    };

    kernel void marionette_trackpad_update(device Dot *dots [[buffer(0)]],
                                           constant FieldUniforms &uniforms [[buffer(1)]],
                                           constant FingerState *fingers [[buffer(2)]],
                                           constant RippleState *ripples [[buffer(3)]],
                                           uint index [[thread_position_in_grid]])
    {
        if (index >= uniforms.counts.w) {
            return;
        }

        Dot state = dots[index];
        float2 rest = state.restAndOffset.xy;
        float2 offset = state.restAndOffset.zw;
        float2 velocity = state.velocityAndPad.xy;
        float2 position = rest + offset;
        float2 force = 0.0;
        float3 target = 0.0;

        uint fingerCount = uniforms.counts.y;
        for (uint i = 0; i < fingerCount; i++) {
            FingerState finger = fingers[i];
            float2 delta = position - finger.positionAndVelocity.xy;
            float distanceSquared = dot(delta, delta);

            if (finger.metrics.y < 0.5) {
                target += finger.color.rgb * (hoverBrightness * exp(-distanceSquared / hoverFalloff));
                continue;
            }
            if (distanceSquared >= fingerReach * fingerReach) {
                continue;
            }

            float pressure = 0.7 + 0.3 * clamp(finger.metrics.x, 0.0, 2.0);
            float distance = sqrt(distanceSquared);
            if (distance > 0.01) {
                force += delta / distance * (pushStrength * pressure * exp(-distanceSquared / pushFalloff));
            }

            float2 fingerVelocity = finger.positionAndVelocity.zw;
            float speed = length(fingerVelocity);
            float2 drag = speed > maximumDragSpeed ? fingerVelocity * (maximumDragSpeed / speed) : fingerVelocity;
            force += drag * exp(-distanceSquared / dragFalloff);

            float fast = min(speed / fullGlowSpeed, 1.0);
            float glowRadius = mix(restingGlowRadius, movingGlowRadius, fast);
            target += finger.color.rgb * (exp(-distanceSquared / (glowRadius * glowRadius)) * mix(0.9, 1.2, fast));
        }

        uint rippleCount = uniforms.counts.z;
        for (uint i = 0; i < rippleCount; i++) {
            RippleState ripple = ripples[i];
            float2 delta = position - ripple.geometry.xy;
            float distance = length(delta);
            float band = (distance - ripple.geometry.z) / rippleWidth;
            if (fabs(band) >= 3.0) {
                continue;
            }
            float strength = exp(-band * band) * ripple.geometry.w;
            if (distance > 0.01) {
                force += delta / distance * (rippleStrength * strength);
            }
            target += ripple.color.rgb * (rippleBrightness * strength);
        }

        float3 heat = state.heat.rgb;
        float3 rate = select(float3(uniforms.timing.z), float3(uniforms.timing.y), target > heat);
        heat += (target - heat) * rate;

        if (uniforms.timing.w < 0.5) {
            offset = 0.0;
            velocity = 0.0;
        } else {
            uint substeps = max(uniforms.counts.x, 1u);
            float substep = uniforms.timing.x / float(substeps);
            for (uint s = 0; s < substeps; s++) {
                velocity += (force - offset * springStiffness - velocity * springDamping) * substep;
                offset += velocity * substep;
            }
            float displacement = length(offset);
            if (displacement > maximumDisplacement) {
                offset *= maximumDisplacement / displacement;
            }
        }

        state.restAndOffset = float4(rest, offset);
        state.velocityAndPad = float4(velocity, 0.0, 0.0);
        state.heat = float4(heat, 0.0);
        dots[index] = state;
    }

    struct DotVertexOut {
        float4 position [[position]];
        float2 local;
        float4 coreColor [[flat]];
        float4 glowColor [[flat]];
        float4 glowShape [[flat]];
        float edgeWidth [[flat]];
    };

    vertex DotVertexOut marionette_trackpad_vertex(uint vertexID [[vertex_id]],
                                                   uint instanceID [[instance_id]],
                                                   const device Dot *dots [[buffer(0)]],
                                                   constant FieldUniforms &uniforms [[buffer(1)]])
    {
        Dot state = dots[instanceID];
        float3 heat = state.heat.rgb;
        float peak = max(max(heat.r, heat.g), heat.b);
        float lit = min(peak, 1.0);
        float3 hue = peak > 0.001 ? heat / peak : float3(1.0);
        float hot = lit * lit;
        float glow = lit > 0.0 ? pow(lit, 1.3) : 0.0;

        float3 tint = mix(float3(1.0), hue, min(lit * 1.8, 1.0) * (1.0 - 0.6 * hot));
        float opacity = mix(restingBrightness, 1.0, lit);
        float brightness = opacity + 0.6 * hot;
        float radius = (restingRadius + 0.3 * lit) * uniforms.viewport.w;
        float extent = glow > 0.004 ? glowExtent : coreExtent;

        float2 corner = float2((vertexID & 1) ? 1.0 : -1.0, (vertexID & 2) ? 1.0 : -1.0);
        float2 local = corner * extent;
        float2 center = (state.restAndOffset.xy + state.restAndOffset.zw) * uniforms.viewport.w;
        float2 point = center + local * radius;
        float2 ndc = float2(point.x / uniforms.viewport.x * 2.0 - 1.0,
                            1.0 - point.y / uniforms.viewport.y * 2.0);

        DotVertexOut out;
        out.position = float4(ndc, 0.0, 1.0);
        out.local = local;
        out.coreColor = float4(tint * brightness, opacity);
        out.glowColor = float4(hue, 0.5);
        out.glowShape = float4(0.42 * glow, 0.18, 0.06 * glow, 0.04);
        out.edgeWidth = 1.0 / (radius * uniforms.viewport.z);
        return out;
    }

    fragment float4 marionette_trackpad_fragment(DotVertexOut in [[stage_in]])
    {
        float distance = length(in.local);
        float core = 1.0 - smoothstep(1.0 - in.edgeWidth, 1.0 + in.edgeWidth, distance);
        float distanceSquared = distance * distance;
        float glow = in.glowShape.x * exp(-distanceSquared * in.glowShape.y)
                   + in.glowShape.z * exp(-distanceSquared * in.glowShape.w);
        float3 light = in.coreColor.rgb * core + in.glowColor.rgb * glow;
        float coverage = saturate(core * in.coreColor.a + glow * in.glowColor.a);
        return float4(light, coverage);
    }
    """
}

/// Mirrors `Dot` in ``TrackpadShaders/source`` (48 bytes, all 16-byte vectors).
struct TrackpadDot {
    var restAndOffset: SIMD4<Float>
    var velocityAndPad: SIMD4<Float> = .zero
    var heat: SIMD4<Float> = .zero

    init(rest: SIMD2<Float>) {
        restAndOffset = SIMD4(rest.x, rest.y, 0, 0)
    }
}

/// Mirrors `FingerState` in ``TrackpadShaders/source`` (48 bytes).
struct TrackpadFingerState {
    var color: SIMD4<Float> = .zero
    var positionAndVelocity: SIMD4<Float> = .zero
    var metrics: SIMD4<Float> = .zero

    init() {}

    init(color: SIMD4<Float>, position: SIMD2<Float>, velocity: SIMD2<Float>, size: Float, isTouching: Bool) {
        self.color = color
        positionAndVelocity = SIMD4(position.x, position.y, velocity.x, velocity.y)
        metrics = SIMD4(size, isTouching ? 1 : 0, 0, 0)
    }
}

/// Mirrors `RippleState` in ``TrackpadShaders/source`` (32 bytes).
struct TrackpadRippleState {
    var color: SIMD4<Float> = .zero
    var geometry: SIMD4<Float> = .zero

    init() {}

    init(color: SIMD4<Float>, center: SIMD2<Float>, radius: Float, amplitude: Float) {
        self.color = color
        geometry = SIMD4(center.x, center.y, radius, amplitude)
    }
}

/// Mirrors `FieldUniforms` in ``TrackpadShaders/source`` (48 bytes).
struct TrackpadFieldUniforms {
    var viewport: SIMD4<Float>
    var timing: SIMD4<Float>
    var counts: SIMD4<UInt32>
}
