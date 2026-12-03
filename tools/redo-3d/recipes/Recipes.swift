import Foundation
import SceneKit

func recipe(_ title: String, _ ru: String? = nil, materials: [String: Material], parts: [String: String] = [:], accessories: [Accessory] = [], outline: [Double]? = nil) -> PatchgramRedoRecipe {
    PatchgramRedoRecipe(version: 1, base: "redo", title: title, title_ru: ru, materials: materials, parts: parts, accessories: accessories, outlineColor: outline)
}

func eyes(lift: Float) -> ((SIMD3<Float>, SIMD3<Float>), (SIMD3<Float>, SIMD3<Float>)) {
    (front("Head", -0.85, 4.15, lift: lift), front("Head", 0.5, 4.15, lift: lift))
}

func glassesNormal(_ n: SIMD3<Float>) -> SIMD3<Float> { normalize(n * 0.45 + SIMD3(0, 0, 1)) }

// 1. Imposter: glossy black, cat ears.
func imposter() -> PatchgramRedoRecipe {
    let left = SIMD3<Float>(-1.45, 5.95, -0.5)
    return recipe("Imposter", materials: [
        "hood": blackVinyl(strength: 0.6), "body": blackVinyl(), "face": mat([0.9, 0.9, 0.93], roughness: 0.6, rim: [0.6, 0.7, 0.9], rimStrength: 0.2), "nose": nose
    ], accessories: [
        acc("cone", "hood", attach: "head", at: left, rotation: [-6, 0, 32], scale: [1.0, 1.0, 0.5], bottomRadius: 1.0, topRadius: 0.08, height: 2.0),
        acc("cone", "hood", attach: "head", at: mirrorX(left), rotation: [-6, 0, -32], scale: [1.0, 1.0, 0.5], bottomRadius: 1.0, topRadius: 0.08, height: 2.0)
    ])
}

// 2. Mastermind: black suit, red cheek spirals, red bow tie, red tricycle.
func mastermind() -> PatchgramRedoRecipe {
    let (lc, ln) = front("Head", -1.05, 3.4, lift: 0.04)
    let (rc, rn) = front("Head", 0.75, 3.4, lift: 0.04)
    let bow = SIMD3<Float>(-0.16, 2.38, 1.32)
    let red = "red", tire = "tire", hub = "hub"
    let wheel = SIMD3<Float>(-0.18, 0.55, 3.35)
    var items: [Accessory] = [
        acc("tube", red, attach: "head", outline: false, points: spiral(at: lc, normal: ln, radius: 0.36, turns: 2.4), radius: 0.045, segments: 8),
        acc("tube", red, attach: "head", outline: false, points: spiral(at: rc, normal: rn, radius: 0.36, turns: 2.4), radius: 0.045, segments: 8),
        acc("cone", red, at: bow + SIMD3(-0.32, 0, 0), rotation: [0, 0, -90], bottomRadius: 0.3, topRadius: 0.03, height: 0.55),
        acc("cone", red, at: bow + SIMD3(0.32, 0, 0), rotation: [0, 0, 90], bottomRadius: 0.3, topRadius: 0.03, height: 0.55),
        acc("sphere", red, at: bow + SIMD3(0, 0, 0.05), radius: 0.14),
        // Front wheel, fork and handlebar.
        acc("torus", tire, at: wheel, rotation: [0, 0, 90], ringRadius: 0.55, pipeRadius: 0.17),
        acc("cylinder", hub, at: wheel, rotation: [0, 0, 90], outline: false, radius: 0.48, height: 0.12),
        acc("tube", red, points: [v(wheel + SIMD3(-0.28, 0, 0)), v(wheel + SIMD3(-0.25, 0.9, -0.35)), v(SIMD3(-0.45, 1.5, 2.95))], radius: 0.1),
        acc("tube", red, points: [v(wheel + SIMD3(0.28, 0, 0)), v(wheel + SIMD3(0.25, 0.9, -0.35)), v(SIMD3(0.09, 1.5, 2.95))], radius: 0.1),
        acc("tube", red, points: [[-1.25, 1.62, 2.75], [-0.6, 1.55, 2.95], [0.25, 1.55, 2.95], [0.9, 1.62, 2.75]], radius: 0.11),
        acc("capsule", "grip", at: SIMD3(-1.35, 1.63, 2.72), rotation: [0, 0, 90], radius: 0.13, height: 0.5),
        acc("capsule", "grip", at: SIMD3(1.0, 1.63, 2.72), rotation: [0, 0, 90], radius: 0.13, height: 0.5),
        // Frame to the rear axle.
        acc("tube", red, points: [v(SIMD3(-0.18, 1.35, 2.85)), v(SIMD3(-0.18, 0.75, 1.6)), v(SIMD3(-0.18, 0.5, -0.9))], radius: 0.13),
        acc("tube", red, outline: false, points: [[-2.75, 0.45, -0.9], [2.4, 0.45, -0.9]], radius: 0.07)
    ]
    for x in [Float(-2.95), Float(2.6)] {
        items.append(acc("torus", tire, at: SIMD3(x, 0.45, -0.9), rotation: [0, 0, 90], ringRadius: 0.36, pipeRadius: 0.13))
        items.append(acc("cylinder", hub, at: SIMD3(x, 0.45, -0.9), rotation: [0, 0, 90], outline: false, radius: 0.3, height: 0.1))
    }
    return recipe("Mastermind", materials: [
        "hood": blackVinyl(strength: 0.5), "body": mat([0.09, 0.09, 0.1], roughness: 0.4, clearcoat: 0.5, rim: [0.5, 0.5, 0.6], rimStrength: 0.45),
        "face": face, "nose": nose, "feet": mat([0.86, 0.12, 0.14], roughness: 0.35, clearcoat: 0.6, rim: [1.0, 0.6, 0.6], rimStrength: 0.3),
        red: mat([0.88, 0.08, 0.1], roughness: 0.25, metalness: 0.2, clearcoat: 0.8, rim: [1.0, 0.5, 0.5], rimStrength: 0.25),
        tire: mat([0.06, 0.06, 0.07], roughness: 0.55, rim: [0.4, 0.4, 0.5], rimStrength: 0.3),
        hub: mat([0.92, 0.92, 0.94], roughness: 0.3, clearcoat: 0.5),
        "grip": mat([0.95, 0.95, 0.96], roughness: 0.5)
    ], accessories: items)
}

// 3. Chosen One: dark hood with a green edge, black leather, code-rain sunglasses.
func chosenOne() -> PatchgramRedoRecipe {
    let ((l, ln), (r, rn)) = eyes(lift: 0.26)
    let lens = ellipse(1.22, 0.74)
    let ld = glassesNormal(ln), rd = glassesNormal(rn)
    return recipe("Chosen One", materials: [
        "hood": mat([0.17, 0.18, 0.19], roughness: 0.55, clearcoat: 0.3, rim: [0.25, 1.0, 0.35], rimStrength: 0.9),
        "body": mat([0.05, 0.05, 0.055], roughness: 0.2, clearcoat: 1.0, rim: [0.55, 0.6, 0.65], rimStrength: 0.5),
        "face": face, "nose": nose,
        "lens": mat([0.01, 0.015, 0.012], roughness: 0.3, clearcoat: 0.6, rim: [0.3, 0.9, 0.4], rimStrength: 0.4, effect: "codeRain", effectColor: [0.2, 1.0, 0.4], effectScale: 3.0),
        "frame": mat([0.2, 0.22, 0.22], roughness: 0.25, metalness: 1.0)
    ], accessories: [
        acc("extrude", "lens", attach: "head", at: l, rotation: orient(ld, spin: -6), points: lens, depth: 0.08, chamfer: 0.03),
        acc("extrude", "lens", attach: "head", at: r, rotation: orient(rd, spin: 6), points: lens, depth: 0.08, chamfer: 0.03),
        acc("tube", "frame", attach: "head", points: [v(l + SIMD3(0.58, 0.05, 0.02)), v((l + r) * 0.5 + SIMD3(0, 0.12, 0.12)), v(r + SIMD3(-0.58, 0.05, 0.02))], radius: 0.06),
        acc("tube", "frame", attach: "head", points: [v(l + SIMD3(-0.6, 0.05, -0.05)), v(SIMD3(-1.95, 4.3, 0.35))], radius: 0.06),
        acc("tube", "frame", attach: "head", points: [v(r + SIMD3(0.6, 0.05, -0.05)), v(SIMD3(1.6, 4.3, 0.25))], radius: 0.06)
    ])
}

// 4. Encrypted: the whole figure is green code rain on black.
func encrypted() -> PatchgramRedoRecipe {
    let rain = mat([0.01, 0.02, 0.012], roughness: 0.5, clearcoat: 0.15, rim: [0.15, 0.9, 0.3], rimStrength: 0.55, effect: "codeRain", effectColor: [0.15, 1.0, 0.35])
    return recipe("Encrypted", materials: [
        "hood": rain, "body": rain,
        "face": mat([0.03, 0.06, 0.035], roughness: 0.5, rim: [0.2, 0.9, 0.35], rimStrength: 0.5, effect: "codeRain", effectColor: [0.15, 0.85, 0.3], effectScale: 1.4),
        "nose": nose
    ], outline: [0.0, 0.06, 0.02])
}

// 5. Salvador: red jumpsuit, Dalí mask with a curled moustache.
func salvador() -> PatchgramRedoRecipe {
    let left: [(Float, Float)] = [(-0.1, 2.97), (-0.36, 2.93), (-0.6, 3.02), (-0.76, 3.3), (-0.84, 3.7), (-0.98, 4.12), (-1.2, 4.3)]
    let right = left.map { (-0.12 - ($0.0 + 0.12), $0.1) }
    let brow: [(Float, Float)] = [(-1.25, 4.62), (-0.9, 4.86), (-0.52, 4.74)]
    let rightBrow = brow.map { (-0.24 - $0.0, $0.1) }
    let red = mat([0.86, 0.12, 0.11], roughness: 0.42, clearcoat: 0.45, rim: [1.0, 0.55, 0.5], rimStrength: 0.35)
    return recipe("Salvador", materials: [
        "hood": red, "body": red,
        "face": mat([0.96, 0.8, 0.67], roughness: 0.45, clearcoat: 0.3, rim: [1.0, 0.85, 0.75], rimStrength: 0.25),
        "nose": mat([0.9, 0.7, 0.58], roughness: 0.4, clearcoat: 0.4),
        "ink": mat([0.03, 0.025, 0.025], roughness: 0.3, clearcoat: 0.8)
    ], accessories: [
        acc("tube", "ink", attach: "head", points: frontPath("Head", left, lift: 0.1), radii: [0.12, 0.11, 0.085, 0.06, 0.045, 0.035, 0.025]),
        acc("tube", "ink", attach: "head", points: frontPath("Head", right, lift: 0.1), radii: [0.12, 0.11, 0.085, 0.06, 0.045, 0.035, 0.025]),
        acc("extrude", "ink", attach: "head", at: front("Head", -1.0, 4.25, lift: 0.03).0, rotation: orient(front("Head", -1.0, 4.25).1), points: ellipse(0.42, 0.2), depth: 0.04),
        acc("extrude", "ink", attach: "head", at: front("Head", 0.62, 4.25, lift: 0.03).0, rotation: orient(front("Head", 0.62, 4.25).1), points: ellipse(0.42, 0.2), depth: 0.04),
        acc("tube", "ink", attach: "head", outline: false, points: frontPath("Head", brow, lift: 0.05), radii: [0.03, 0.07, 0.03]),
        acc("tube", "ink", attach: "head", outline: false, points: frontPath("Head", rightBrow, lift: 0.05), radii: [0.03, 0.07, 0.03])
    ])
}

// 6. Loki: black with a gold helmet rim and great curved horns.
func loki() -> PatchgramRedoRecipe {
    let rim = faceRim(lift: 0.08)
    let s = SIMD3<Float>(-1.15, 5.0, 0.75)
    let horn: [SIMD3<Float>] = [s, s + SIMD3(-0.55, 0.6, -0.25), s + SIMD3(-0.95, 1.45, -0.35), s + SIMD3(-0.85, 2.35, -0.1), s + SIMD3(-0.4, 2.95, 0.35), s + SIMD3(0.05, 3.1, 0.6)]
    let rightHorn = horn.map { mirrorX($0) }
    let black = mat([0.05, 0.06, 0.055], roughness: 0.3, clearcoat: 0.7, rim: [0.4, 0.65, 0.45], rimStrength: 0.5)
    return recipe("Loki", materials: [
        "hood": black, "body": black, "face": face, "nose": nose,
        "gold": gold,
        "body.green": mat([0.06, 0.32, 0.16], roughness: 0.4, clearcoat: 0.5, rim: [0.5, 0.9, 0.6], rimStrength: 0.35)
    ], parts: ["Body": "body.green"], accessories: [
        acc("tube", "gold", attach: "head", points: rim, radius: 0.15, segments: 12),
        acc("tube", "gold", attach: "head", points: horn.map(v), radii: [0.36, 0.33, 0.27, 0.19, 0.12, 0.07], segments: 18),
        acc("tube", "gold", attach: "head", points: rightHorn.map(v), radii: [0.36, 0.33, 0.27, 0.19, 0.12, 0.07], segments: 18)
    ])
}

// 7. Cosa Nostra: white fur, black fedora, pinstripe suit, lit cigar.
func cosaNostra() -> PatchgramRedoRecipe {
    let fur = mat([0.95, 0.95, 0.94], roughness: 0.88, clearcoat: 0.0, rim: [0.85, 0.9, 1.0], rimStrength: 0.3)
    let hat = group(at: SIMD3(-0.2, 6.05, -0.6), euler: [-9, 0, 4])
    let crown = place(hat, SIMD3(0, 0.72, 0)), band = place(hat, SIMD3(0, 0.2, 0)), brim = place(hat, SIMD3(0, 0.0, 0))
    let cigarStart = SIMD3<Float>(0.3, 2.98, 1.6), cigarEnd = SIMD3<Float>(1.85, 2.72, 2.35)
    return recipe("Cosa Nostra", materials: [
        "hood": fur, "face": fur, "nose": nose,
        "body": mat([0.08, 0.08, 0.09], roughness: 0.4, clearcoat: 0.4, rim: [0.5, 0.5, 0.6], rimStrength: 0.4, effect: "pinstripe", effectColor: [0.42, 0.42, 0.46]),
        "feet": mat([0.04, 0.04, 0.045], roughness: 0.15, clearcoat: 1.0, rim: [0.6, 0.6, 0.7], rimStrength: 0.4),
        "hat": mat([0.07, 0.07, 0.075], roughness: 0.5, clearcoat: 0.3, rim: [0.55, 0.55, 0.65], rimStrength: 0.45),
        "band": mat([0.22, 0.22, 0.24], roughness: 0.35, clearcoat: 0.5),
        "cigar": mat([0.42, 0.24, 0.12], roughness: 0.6, rim: [0.8, 0.6, 0.4], rimStrength: 0.2),
        "ember": mat([0.3, 0.08, 0.02], roughness: 0.7, emission: [0.9, 0.3, 0.05], effect: "glow", effectColor: [0.6, 0.15, 0.02])
    ], accessories: [
        acc("cone", "hat", attach: "head", at: crown.0, rotation: crown.1, scale: [1.0, 1.0, 1.1], bottomRadius: 1.66, topRadius: 1.28, height: 1.45),
        acc("sphere", "hat", attach: "head", at: place(hat, SIMD3(0, 1.38, 0)).0, rotation: crown.1, scale: [1.27, 0.32, 1.38], outline: false, radius: 1.0),
        acc("cylinder", "band", attach: "head", at: band.0, rotation: band.1, scale: [1.0, 1.0, 1.1], outline: false, radius: 1.65, height: 0.38),
        acc("cylinder", "hat", attach: "head", at: brim.0, rotation: brim.1, scale: [1.0, 1.0, 1.05], radius: 2.65, height: 0.1),
        acc("tube", "cigar", attach: "head", points: [v(cigarStart), v(cigarEnd)], radius: 0.18, segments: 14),
        acc("sphere", "ember", attach: "head", at: cigarEnd + normalize(cigarEnd - cigarStart) * 0.05, outline: false, radius: 0.165)
    ])
}

// 8. Chinese Dragon: red and gold lion-dance costume.
func chineseDragon() -> PatchgramRedoRecipe {
    let red = mat([0.84, 0.1, 0.08], roughness: 0.4, clearcoat: 0.5, rim: [1.0, 0.6, 0.3], rimStrength: 0.35, effect: "scales", effectColor: [1.0, 0.76, 0.25])
    let (le, ln) = front("Hood", -1.0, 5.55, lift: 0.2)
    let (re, rn) = front("Hood", 0.62, 5.55, lift: 0.2)
    let (pom, _) = top("Hood", -0.2, -1.15, lift: 0.25)
    let (jewel, jn) = front("Hood", -0.18, 6.25, lift: 0.12)
    return recipe("Chinese Dragon", materials: [
        "hood": red, "body": red, "face": face, "nose": nose,
        "feet": mat([0.1, 0.58, 0.45], roughness: 0.4, clearcoat: 0.5, rim: [0.6, 1.0, 0.85], rimStrength: 0.3),
        "gold": gold,
        "eye": mat([0.98, 0.98, 0.97], roughness: 0.2, clearcoat: 1.0),
        "pupil": mat([0.04, 0.03, 0.03], roughness: 0.1, clearcoat: 1.0),
        "lid": mat([0.98, 0.55, 0.1], roughness: 0.35, clearcoat: 0.6),
        "pom": mat([0.1, 0.7, 0.45], roughness: 0.8, rim: [0.6, 1.0, 0.8], rimStrength: 0.35),
        "jade": mat([0.15, 0.8, 0.6], roughness: 0.1, clearcoat: 1.0)
    ], accessories: [
        acc("tube", "gold", attach: "head", points: faceRim(lift: 0.1), radius: 0.19, segments: 12),
        acc("sphere", "eye", attach: "head", at: le, radius: 0.46),
        acc("sphere", "eye", attach: "head", at: re, radius: 0.46),
        acc("sphere", "pupil", attach: "head", at: le + ln * 0.34, outline: false, radius: 0.2),
        acc("sphere", "pupil", attach: "head", at: re + rn * 0.34, outline: false, radius: 0.2),
        acc("tube", "lid", attach: "head", points: [v(le + SIMD3(-0.5, 0.15, 0.1)), v(le + SIMD3(0, 0.5, 0.25)), v(le + SIMD3(0.5, 0.15, 0.1))], radii: [0.08, 0.16, 0.08]),
        acc("tube", "lid", attach: "head", points: [v(re + SIMD3(-0.5, 0.15, 0.1)), v(re + SIMD3(0, 0.5, 0.25)), v(re + SIMD3(0.5, 0.15, 0.1))], radii: [0.08, 0.16, 0.08]),
        acc("sphere", "pom", attach: "head", at: pom, radius: 0.5),
        acc("sphere", "jade", attach: "head", at: jewel + jn * 0.1, radius: 0.24),
        acc("cone", "gold", attach: "head", at: jewel + SIMD3(0, 0.45, -0.05), rotation: orient(jn, from: SIMD3(0, 1, 0)).map { $0 * 0.4 }, bottomRadius: 0.3, topRadius: 0.0, height: 0.6)
    ])
}

// 9. Ken Dog: bandana, white fur coat, gold chain, white sneakers.
func kenDog() -> PatchgramRedoRecipe {
    let band = ring("Hood", center: SIMD3(-0.18, 5.05, -0.75), tilt: 14, lift: 0.04)
    let fur = mat([0.95, 0.93, 0.88], roughness: 0.92, clearcoat: 0.0, rim: [1.0, 0.95, 0.85], rimStrength: 0.35)
    let chain = group(at: SIMD3(-0.18, 2.42, 0.95), euler: [62, 0, 0])
    let chainPlace = place(chain, .zero), pendant = place(chain, SIMD3(0, 0, 0.82), [90, 0, 0])
    return recipe("Ken Dog", materials: [
        "hood": blackVinyl(strength: 0.55), "face": face, "nose": nose, "body": fur,
        "feet": mat([0.96, 0.96, 0.97], roughness: 0.4, clearcoat: 0.5, rim: [0.7, 0.8, 1.0], rimStrength: 0.25, effect: "stripes", effectColor: [0.15, 0.3, 0.85], effectScale: 1.6),
        "band": mat([0.1, 0.16, 0.42], roughness: 0.55, rim: [0.5, 0.6, 1.0], rimStrength: 0.4),
        "gold": gold
    ], accessories: [
        acc("tube", "band", attach: "head", points: band, radius: 0.22, segments: 12),
        acc("tube", "band", attach: "head", points: [band[36], v(SIMD3(-0.9, 4.4, -2.9)), v(SIMD3(-1.2, 3.6, -3.0))], radii: [0.16, 0.12, 0.05]),
        acc("tube", "band", attach: "head", points: [band[36], v(SIMD3(-0.3, 4.3, -3.0)), v(SIMD3(-0.25, 3.5, -3.05))], radii: [0.16, 0.12, 0.05]),
        acc("torus", "gold", at: chainPlace.0, rotation: chainPlace.1, outline: false, ringRadius: 0.82, pipeRadius: 0.11),
        acc("cylinder", "gold", at: pendant.0, rotation: pendant.1, radius: 0.28, height: 0.1)
    ])
}

// 10. Adamant: black with gold piping, a glowing lightning bolt and an ankh.
func adamant() -> PatchgramRedoRecipe {
    let seam = (0...14).map { i -> [Float] in
        let z = 1.15 - Float(i) * 0.27
        let (p, _) = top("Hood", -0.18, z, lift: 0.05)
        return v(p)
    }
    let bolt: [[Float]] = [[0.18, 0.85], [-0.38, 0.0], [0.0, 0.0], [-0.22, -0.85], [0.38, 0.12], [0.02, 0.12], [0.3, 0.85]]
    let (sole, soleN) = front("Cube", -2.05, 0.95, lift: 0.04)
    let ankh: [[Float]] = [[-0.08, -0.45], [0.08, -0.45], [0.08, 0.02], [0.32, 0.02], [0.32, 0.14], [0.08, 0.14], [0.08, 0.18], [-0.08, 0.18], [-0.08, 0.14], [-0.32, 0.14], [-0.32, 0.02], [-0.08, 0.02]]
    let black = mat([0.05, 0.05, 0.055], roughness: 0.3, clearcoat: 0.8, rim: [0.75, 0.65, 0.4], rimStrength: 0.45)
    let glow = mat([1.0, 0.85, 0.4], roughness: 0.25, emission: [1.0, 0.75, 0.2], effect: "glow", effectColor: [0.6, 0.4, 0.05])
    return recipe("Adamant", materials: [
        "hood": black, "body": black, "nose": nose,
        "face": mat([0.98, 0.95, 0.85], roughness: 0.6, rim: [1.0, 0.9, 0.5], rimStrength: 0.35, emission: [0.12, 0.09, 0.02]),
        "gold": gold, "glow": glow
    ], accessories: [
        acc("tube", "gold", attach: "head", points: faceRim(lift: 0.06), radius: 0.06, segments: 8),
        acc("tube", "gold", attach: "head", outline: false, points: seam, radius: 0.045, segments: 8),
        acc("extrude", "glow", at: SIMD3(-0.15, 1.75, 1.75), rotation: [0, 10, -8], scale: [1.9, 1.9, 1.0], points: bolt, depth: 0.22, chamfer: 0.05),
        acc("extrude", "glow", at: sole, rotation: orient(soleN), scale: [1.6, 1.6, 1.0], points: ankh, depth: 0.08, chamfer: 0.02),
        acc("torus", "glow", at: sole + SIMD3(0, 0.46, 0.0), rotation: [90, 0, 0], scale: [0.8, 1.0, 1.15], ringRadius: 0.21, pipeRadius: 0.075)
    ])
}

// 11. Kamina: red cape hood, blue spiky hair, pointed red shades, katana.
func kamina() -> PatchgramRedoRecipe {
    let red = mat([0.84, 0.13, 0.09], roughness: 0.45, clearcoat: 0.4, rim: [1.0, 0.6, 0.45], rimStrength: 0.35)
    var spikes: [Accessory] = []
    for (i, x) in [Float(-1.15), -0.65, -0.18, 0.3, 0.75].enumerated() {
        let (p, n) = front("Hood", x, 4.95, lift: -0.05)
        let out = normalize(n + SIMD3(0, 0.9, 0) + SIMD3((x + 0.18) * 0.5, 0, 0))
        spikes.append(acc("cone", "hair", attach: "head", at: p + out * 0.35, rotation: orient(out, from: SIMD3(0, 1, 0)), bottomRadius: 0.3, topRadius: 0.02, height: 0.75 + Float(i % 2) * 0.2))
    }
    let shades: [[Float]] = [[0, 0.3], [0.42, 0.42], [1.2, 0.36], [2.45, 0.95], [1.32, -0.22], [0.5, -0.36], [0.15, 0.08], [0, -0.02], [-0.15, 0.08], [-0.5, -0.36], [-1.32, -0.22], [-2.45, 0.95], [-1.2, 0.36], [-0.42, 0.42]]
    let sword = group(at: SIMD3(-2.15, 3.6, -1.6), euler: [0, 0, 32])
    let blade = place(sword, SIMD3(0, 0.6, 0)), hilt = place(sword, SIMD3(0, -1.55, 0)), guardPiece = place(sword, SIMD3(0, -1.0, 0))
    return recipe("Kamina", materials: [
        "hood": red, "body": red, "face": face, "nose": nose,
        "feet": mat([0.95, 0.95, 0.97], roughness: 0.4, clearcoat: 0.5, rim: [0.7, 0.8, 1.0], rimStrength: 0.25, effect: "stripes", effectColor: [0.15, 0.3, 0.85], effectScale: 1.8),
        "hair": mat([0.12, 0.32, 0.95], roughness: 0.3, clearcoat: 0.7, rim: [0.6, 0.8, 1.0], rimStrength: 0.45),
        "shades": mat([0.95, 0.1, 0.13], roughness: 0.05, clearcoat: 1.0, rim: [1.0, 0.7, 0.7], rimStrength: 0.5, emission: [0.3, 0.01, 0.02]),
        "gold": gold, "steel": silver, "grip": mat([0.12, 0.08, 0.06], roughness: 0.6)
    ], accessories: spikes + [
        acc("extrude", "shades", attach: "head", at: SIMD3(-0.18, 4.3, 2.0), rotation: [-12, 0, 0], points: shades, depth: 0.1, chamfer: 0.03),
        acc("box", "steel", at: blade.0, rotation: blade.1, outline: false, size: [0.3, 3.4, 0.09], chamfer: 0.03),
        acc("cylinder", "grip", at: hilt.0, rotation: hilt.1, radius: 0.13, height: 1.0),
        acc("cylinder", "gold", at: guardPiece.0, rotation: guardPiece.1, radius: 0.32, height: 0.08),
        acc("torus", "gold", at: SIMD3(-0.18, 2.5, 0.85), rotation: [65, 0, 0], outline: false, ringRadius: 0.85, pipeRadius: 0.13)
    ])
}

// 12. ACAB: black under red and blue lights, graffiti letters behind.
func acab() -> PatchgramRedoRecipe {
    let police = mat([0.05, 0.05, 0.06], roughness: 0.32, clearcoat: 0.7, rim: [0.4, 0.4, 0.5], rimStrength: 0.2, effect: "police")
    let paint = mat([0.88, 0.06, 0.08], roughness: 0.45, clearcoat: 0.4, rim: [1.0, 0.4, 0.4], rimStrength: 0.3, emission: [0.25, 0.0, 0.01])
    return recipe("ACAB", materials: [
        "hood": police, "body": police, "face": face, "nose": nose, "paint": paint
    ], accessories: [
        acc("text", "paint", at: SIMD3(-3.55, 5.0, -1.5), rotation: [0, 18, 8], depth: 0.28, chamfer: 0.04, text: "A", fontSize: 3.4),
        acc("text", "paint", at: SIMD3(-1.35, 4.9, -2.6), rotation: [0, 6, -4], depth: 0.28, chamfer: 0.04, text: "C", fontSize: 3.0),
        acc("text", "paint", at: SIMD3(0.95, 5.0, -2.6), rotation: [0, -6, 5], depth: 0.28, chamfer: 0.04, text: "A", fontSize: 3.0),
        acc("text", "paint", at: SIMD3(3.2, 4.8, -1.5), rotation: [0, -18, -7], depth: 0.28, chamfer: 0.04, text: "B", fontSize: 3.4)
    ])
}

// 13. VPN: blue hoodie with striped sleeves and a big glowing VPN button.
func vpn() -> PatchgramRedoRecipe {
    let blue = mat([0.1, 0.36, 0.9], roughness: 0.35, clearcoat: 0.6, rim: [0.6, 0.85, 1.0], rimStrength: 0.4)
    let button = group(at: SIMD3(-0.18, 0.45, 3.55), euler: [42, 0, 0])
    let base = place(button, SIMD3(0, 0, 0)), cap = place(button, SIMD3(0, 0.34, 0)), label = place(button, SIMD3(0, 0.5, 0), [-90, 0, 0])
    let (sole, soleN) = front("Cube", -2.05, 0.95, lift: 0.03)
    let flag = group(at: sole, euler: orient(soleN))
    let field = place(flag, SIMD3(0, 0, 0)), canton = place(flag, SIMD3(-0.33, 0.21, 0.05))
    return recipe("VPN", materials: [
        "hood": blue, "body": blue, "face": face, "nose": nose,
        "arms": mat([0.95, 0.95, 0.96], roughness: 0.45, clearcoat: 0.4, rim: [0.8, 0.85, 1.0], rimStrength: 0.25, effect: "stripes", effectColor: [0.85, 0.1, 0.14], effectScale: 2.4),
        "feet": mat([0.07, 0.08, 0.12], roughness: 0.35, clearcoat: 0.6, rim: [0.5, 0.6, 0.8], rimStrength: 0.4),
        "steel": silver,
        "cap": mat([0.45, 0.85, 1.0], roughness: 0.1, clearcoat: 1.0, emission: [0.15, 0.45, 0.6], effect: "glow", effectColor: [0.1, 0.3, 0.4], opacity: 0.92),
        "label": mat([0.08, 0.3, 0.55], roughness: 0.3, emission: [0.02, 0.12, 0.25]),
        "flag": mat([0.95, 0.95, 0.96], roughness: 0.5, effect: "stripes", effectColor: [0.85, 0.1, 0.14], effectScale: 9.0),
        "canton": mat([0.12, 0.2, 0.55], roughness: 0.5)
    ], accessories: [
        acc("cylinder", "steel", at: base.0, rotation: base.1, radius: 1.35, height: 0.46),
        acc("cylinder", "cap", at: cap.0, rotation: cap.1, radius: 1.12, height: 0.26),
        acc("text", "label", at: label.0, rotation: label.1, outline: false, depth: 0.08, text: "VPN", fontSize: 0.95),
        acc("box", "flag", at: field.0, rotation: field.1, scale: [1.5, 1.5, 1.0], size: [0.8, 0.52, 0.05], chamfer: 0.02),
        acc("box", "canton", at: canton.0, rotation: canton.1, scale: [1.5, 1.5, 1.0], outline: false, size: [0.34, 0.26, 0.03])
    ])
}

let allRecipes: [(Int, () -> PatchgramRedoRecipe)] = [
    (1, imposter), (2, mastermind), (3, chosenOne), (4, encrypted), (5, salvador), (6, loki), (7, cosaNostra),
    (8, chineseDragon), (9, kenDog), (10, adamant), (11, kamina), (12, acab), (13, vpn)
]
