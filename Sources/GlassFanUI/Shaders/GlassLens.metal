#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Apple's drop of glass, for the controls the system does not give one to.
//
// This is the recipe of the drop macOS 27 lifts out of a `.tabs` picker, read off the live
// control's layers and measured filter by filter on grounds whose colour is a coordinate.
// Every part of it is one shape, a bevel: a quarter circle that is steep at the edge and
// flat `height` further in. From the bottom up:
//
//   the ground under the drop - the track - shows what lies up to 9pt further *out*,
//   over a bevel as deep as the drop, which is why a track looks narrower inside it, and
//   out half towards an oval's normal, which is why straight lines bow;
//   the labels are lifted, each a tenth bigger about its own middle;
//   the edge pulls both back in, by 0.15 of the drop's height over a bevel of 0.1;
//   the labels are laid over that once more, there only, pulled in by 0.2 over 0.16;
//   round the ends, just outside the edge, runs a dark line;
//   over the outer fifth the colours part - along the edge, not across it: red and blue
//   run opposite ways, each smeared over three steps, green over both;
//   and on top a point-wide light above and below, fading over 8pt inwards, and the edge's
//   own shadow, 8pt lower.
//
// All that differs between the control's four sizes is the drop's height, and the parts
// that go by it do so exactly. Nothing differs between the appearances.

struct DropHit {
    float dist;       // signed distance to the rim: negative inside
    float2 outward;   // unit normal of the rim, pointing out
};

/// A rectangle with rounded corners, the continuous kind SwiftUI draws; `box` is x,
/// y, width, height.
///
/// A continuous corner leaves each straight edge a little before a circular one would
/// and sits inside it until just past where the arc would have begun: 1.4% of the
/// radius at most, a Gaussian in the distance past that point, measured off SwiftUI's
/// own paths for a capsule and for a 14pt corner alike - and off Apple's drop, which
/// is SwiftUI's capsule to a tenth of a point. An edge of no length (a capsule's ends)
/// has none.
static float roundBox(float2 p, float4 box, float radius) {
    float2 halfSize = box.zw * 0.5;
    float2 centre = box.xy + halfSize;
    float r = min(radius, min(halfSize.x, halfSize.y));
    float2 a = abs(p - centre);
    float2 q = a - halfSize + r;
    float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
    float2 u = (a - (halfSize - r)) / max(r, 1e-3) - 0.13;
    float2 s = select(float2(0.26), float2(0.2), u < 0.0);
    float2 bump = exp(-(u / s) * (u / s));
    float2 edge = smoothstep(0.0, 0.3 * r, halfSize - r);
    return d + 0.0142 * r * (bump.x * edge.x + bump.y * edge.y);
}

static float segmentDist(float2 p, float2 a, float2 b) {
    float2 pa = p - a, ba = b - a;
    float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-4), 0.0, 1.0);
    return length(pa - ba * h);
}

/// A minimum that melts two shapes into one where they come within `k` of each other.
static float smoothMin(float a, float b, float k) {
    float h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0);
    return mix(b, a, h) - k * h * (1.0 - h);
}

/// The drop: a head and a tail, each a rounded box, and between their centres a bridge
/// of radius `neck`, all melted together - so a drop pulled out of one place into
/// another necks between them the way a liquid does. With the tail on the head, a
/// radius of half the height and no neck, it is a capsule.
static float dropDist(float2 p, float4 head, float4 tail, float radius, float neck) {
    float d = roundBox(p, head, radius);
    float2 headCentre = head.xy + head.zw * 0.5, tailCentre = tail.xy + tail.zw * 0.5;
    // Melted over a good part of its thickness once the ends are apart, so the join
    // reads as liquid pulled between two places rather than two pills touching - but
    // only as far as they are apart. A smooth minimum of two nearly equal distances
    // comes out a quarter of its width *less* than either: with head and tail a point
    // apart, the whole drop swelled ten points past the glass drawn under it, and its
    // light ringed a row it should have sat on.
    float k = min(0.45 * min(min(head.z, head.w), min(tail.z, tail.w)),
                  0.6 * distance(headCentre, tailCentre));
    float tailDist = roundBox(p, tail, radius);
    d = k > 0.5 ? smoothMin(d, tailDist, k) : min(d, tailDist);
    if (neck > 0.0) {
        float bridge = segmentDist(p, headCentre, tailCentre) - neck;
        d = k > 0.5 ? smoothMin(d, bridge, k) : min(d, bridge);
    }
    return d;
}

/// The distance, and the rim's normal from the distance's slope.
static DropHit drop(float2 p, float4 head, float4 tail, float radius, float neck) {
    DropHit hit;
    hit.dist = dropDist(p, head, tail, radius, neck);
    const float e = 0.5;
    float2 slope = float2(
        dropDist(p + float2(e, 0.0), head, tail, radius, neck) - dropDist(p - float2(e, 0.0), head, tail, radius, neck),
        dropDist(p + float2(0.0, e), head, tail, radius, neck) - dropDist(p - float2(0.0, e), head, tail, radius, neck));
    float l = length(slope);
    hit.outward = l > 1e-4 ? slope / l : float2(0.0, 1.0);
    return hit;
}

/// The drop's thickness: its narrowest side.
static float thickness(float4 head, float4 tail) {
    return min(min(head.z, head.w), min(tail.z, tail.w));
}

/// Apple's bevel: how much of a displacement is left `t` of the way in from the edge.
static float bevel(float t) {
    float u = 1.0 - clamp(t, 0.0, 1.0);
    return 1.0 - sqrt(max(1.0 - u * u, 0.0));
}

/// One drop, and the sizes its parts go by.
struct Glass {
    float4 head, tail;
    float radius, neck, lift;
    float height;     // of the drop, for what is cut from its edge
    float depth;      // of the bevel the ground is seen through
    float2 parting;   // how far red and blue run along the edge, by axis

    Glass(float4 head, float4 tail, float radius, float neck, float lift)
        : head(head), tail(tail), radius(radius), neck(neck), lift(lift) {
        float thick = thickness(head, tail);
        // Apple's largest is 44pt tall. A list's drop is as tall as its row, and an edge
        // cut from a fifth of that would eat the row's text.
        height = min(thick, 44.0);
        depth = 0.55 * thick;
        // Wider than tall, a drop parts its colours that much more along its length. The
        // 1.2 is fitted; everything else here is read off the system's own layers.
        float2 size = max(head.xy + head.zw, tail.xy + tail.zw) - min(head.xy, tail.xy);
        float stretch = 1.2 * sqrt(clamp(size.x / max(size.y, 1.0), 0.2, 5.0));
        parting = height / 19.0 * lift * float2(stretch, 1.0 / stretch);
    }

    /// The way the ground is bent: half towards the normal of the oval in the drop's box.
    float2 bowed(float2 p, float2 outward) const {
        float2 from = min(head.xy, tail.xy), to = max(head.xy + head.zw, tail.xy + tail.zw);
        float2 oval = (p - (from + to) * 0.5) / max(to - from, 1.0);
        return normalize(outward + oval / max(length(oval), 1e-4) + float2(1e-5, 0.0));
    }

    /// How far red and blue run at the edge facing `outward`, one of three steps: along
    /// it, turned 15 degrees.
    float2 partingStep(float2 outward) const {
        float2 along = float2(-outward.y, -outward.x);
        const float c = 0.96593, s = 0.25882;
        return float2(along.x * c + along.y * s, along.y * c - along.x * s) * parting / 3.0;
    }

    float dist(float2 p) const { return dropDist(p, head, tail, radius, neck); }
    DropHit hit(float2 p) const { return drop(p, head, tail, radius, neck); }
};

/// The share of step `k`, -3...3, in red, green and blue.
static half3 partingWeight(int k) {
    return half3(max(k, 0) / 6.0h, max(3 - abs(k), 0) / 9.0h, max(-k, 0) / 6.0h);
}

/// The content under the drop, before its colours part.
struct Ground {
    /// What a track or a row's card looks like through it.
    static half4 sample(float2 p, SwiftUI::Layer layer, Glass glass, device const float *, int, float) {
        DropHit at = glass.hit(p);
        if (at.dist > 0.0) { return layer.sample(p); }
        float in = 0.15 * glass.height * bevel(-at.dist / (0.1 * glass.height));
        float out = 9.0 * bevel((in - at.dist) / glass.depth);
        return layer.sample(p + (glass.bowed(p, at.outward) * out - at.outward * in) * glass.lift);
    }
};

struct Labels {
    static half4 sample(float2 p, SwiftUI::Layer layer, Glass glass,
                        device const float *middles, int floats, float magnification) {
        DropHit at = glass.hit(p);
        if (at.dist > 0.0) { return layer.sample(p); }
        float2 middle = float2(middles[0], middles[1]);
        for (int i = 2; i + 1 < floats; i += 2) {
            float2 other = float2(middles[i], middles[i + 1]);
            if (distance_squared(other, p) < distance_squared(middle, p)) { middle = other; }
        }
        float depth = -at.dist;
        float2 pull = at.outward * glass.height * glass.lift;
        float2 from = p - pull * 0.15 * bevel(depth / (0.1 * glass.height));
        half4 low = layer.sample(middle + (from - middle) / magnification);
        if (depth > 0.16 * glass.height) { return low; }
        from = p - pull * 0.2 * bevel(depth / (0.16 * glass.height));
        half4 top = layer.sample(middle + (from - middle) / magnification);
        return top + low * (1.0h - top.a);
    }
};

/// The drop at one point, its colours parted.
///
/// The layer holds only the content; what is behind it in the window is not here to be
/// parted with it, and dark text, which is all coverage and no colour, would part into
/// nothing. `ground` is how light the window is, near enough: the coverage returned is the
/// most any colour has, and the colours that have less bring the window's light themselves.
template <typename Content>
static half4 parted(float2 p, SwiftUI::Layer layer, Glass glass, half ground,
                    device const float *middles, int floats, float magnification) {
    half4 plain = Content::sample(p, layer, glass, middles, floats, magnification);
    DropHit at = glass.hit(p);
    half share = half(clamp(1.0 + at.dist / (0.2 * glass.height), 0.0, 1.0));
    if (at.dist > 0.0 || share <= 0.01h) { return plain; }

    float2 step = glass.partingStep(at.outward);
    half3 colour = half3(0.0h), cover = half3(0.0h);
    for (int k = -3; k <= 3; k++) {
        half4 tap = k == 0 ? plain : Content::sample(p + step * float(k), layer, glass, middles, floats, magnification);
        half3 weight = partingWeight(k);
        colour += tap.rgb * weight;
        cover += tap.a * weight;
    }
    half most = max(max(cover.r, cover.g), cover.b);
    colour += ground * (most - cover);
    return mix(plain, half4(colour, most), share);
}

/// Four samples across a 2x pixel, on a rotated grid.
constant float2 grid[4] = { float2(-0.0625, -0.1875), float2(0.1875, -0.0625),
                            float2(0.0625, 0.1875), float2(-0.1875, 0.0625) };

template <typename Content>
static half4 seen(float2 position, SwiftUI::Layer layer, float4 head, float4 tail, float radius, float neck,
                  float lift, float ground, device const float *middles, int floats, float magnification) {
    if (lift <= 0.002 || thickness(head, tail) <= 1.0) { return layer.sample(position); }
    Glass glass(head, tail, radius, neck, lift);
    float d = glass.dist(position);
    if (d > 0.5) { return layer.sample(position); }
    // One sample where nothing changes fast: inside the rim.
    if (d < -0.2 * glass.height - 0.5) {
        return Content::sample(position, layer, glass, middles, floats, magnification);
    }
    half4 sum = half4(0.0h);
    for (int i = 0; i < 4; i++) {
        sum += parted<Content>(position + grid[i], layer, glass, half(ground), middles, floats, magnification);
    }
    return sum * 0.25h;
}

/// What the drop stands over: a control's track, a list's cards.
///
/// - head, tail: x, y, width, height of the drop's two ends in the layer's coordinates;
///   the same box twice for a drop that is not drawn out.
/// - radius: corner radius of each end; neck: radius of the bridge between them.
/// - lift: 0 for a platter at rest, 1 for the drop fully up. Everything scales with it.
/// - ground: how light the window behind the layer is, 0...1.
[[ stitchable ]]
half4 glassGround(float2 position, SwiftUI::Layer layer, float4 head, float4 tail, float radius, float neck,
                  float lift, float ground, device const float *middles, int floats, float magnification) {
    return seen<Ground>(position, layer, head, tail, radius, neck, lift, ground, middles, floats, magnification);
}

/// What is written on it. `middles`: x and y of each label's middle, about which it comes
/// out `magnification` times as big.
[[ stitchable ]]
half4 glassLabels(float2 position, SwiftUI::Layer layer, float4 head, float4 tail, float radius, float neck,
                  float lift, float ground, device const float *middles, int floats, float magnification) {
    return seen<Labels>(position, layer, head, tail, radius, neck, lift, ground, middles, floats, magnification);
}

/// The share of a blurred 4pt band, cut inwards from an edge `d` away, that is dark here.
static float bandShadow(float d) {
    // The band's two sides, each a step blurred by 3pt.
    float2 x = float2(d + 4.0, d) / 3.0;
    float2 side = 0.5 + 0.5 * tanh(x * 0.8 + 0.08 * x * x * x);   // the normal distribution, to 0.005
    return side.x - side.y;
}

/// The dark line round the ends, just outside the edge: 0.3 off the ground, or most of a
/// dark one.
static float endLine(float2 p, Glass glass, float ground) {
    DropHit at = glass.hit(p);
    // A point wide, its sides soft over a pixel.
    float line = clamp(at.dist * 2.0 + 0.5, 0.0, 1.0) * clamp(2.5 - at.dist * 2.0, 0.0, 1.0);
    return line * min(0.3 / max(ground, 0.01), 0.8) * abs(at.outward.x);
}

/// The light on the drop, its end lines and its shadow, over the content and the window
/// alike. Premultiplied: light with no coverage of its own is added to what is there.
static half4 lit(float2 p, Glass glass, float ground) {
    DropHit at = glass.hit(p);
    float depth = -at.dist;
    half3 dark = half3(half(endLine(p, glass, ground)));
    if (depth > 0.0 && depth < 0.2 * glass.height) {
        // Inside, the line is seen only where the parted colours reach out to it.
        float2 step = glass.partingStep(at.outward);
        for (int k = -3; k <= 3; k++) {
            dark += half(endLine(p + step * float(k), glass, ground)) * partingWeight(k);
        }
        dark *= half(1.0 - depth / (0.2 * glass.height));
    }
    half most = max(max(dark.r, dark.g), dark.b);
    half3 light = half(ground) * (most - dark);
    if (depth >= 0.0 && depth < 8.0) {
        // Degrees between the edge's normal and the vertical.
        float turned = atan2(abs(at.outward.x), abs(at.outward.y)) * 57.2958;
        light += half(0.18 * ((depth < 1.0 ? 0.5 : 0.0) * max(1.0 - turned / 80.0, 0.0)
                              + 0.65 * bevel(depth / 8.0) * max(1.0 - turned / 52.0, 0.0)));
    }
    half shadow = half(0.1 * bandShadow(glass.dist(p - float2(0.0, 8.0))));
    half cover = 1.0h - (1.0h - most) * (1.0h - shadow);
    // A pixel with no coverage at all is thrown away, its light with it.
    return half4(light, light.r > 0.0h ? max(cover, 0.004h) : cover) * half(glass.lift);
}

[[ stitchable ]]
half4 glassLight(float2 position, half4 color, float4 head, float4 tail, float radius, float neck,
                 float lift, float ground)
{
    if (lift <= 0.002 || thickness(head, tail) <= 1.0) { return half4(0.0h); }
    Glass glass(head, tail, radius, neck, lift);
    float d = glass.dist(position);
    if (d > 20.0) { return half4(0.0h); }
    if (d > 1.75 || d < -0.2 * glass.height) { return lit(position, glass, ground); }
    half4 sum = half4(0.0h);
    for (int i = 0; i < 4; i++) { sum += lit(position + grid[i], glass, ground) * 0.25h; }
    return sum;
}
