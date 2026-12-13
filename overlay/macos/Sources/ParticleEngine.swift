import AppKit
import CoreGraphics
import Foundation

private struct Particle {
    var x: CGFloat
    var y: CGFloat
    var vx: CGFloat
    var vy: CGFloat
    var breezeVx: CGFloat
    var breezeVy: CGFloat
    var size: CGFloat
    var depth: CGFloat      // 0.25 (far) ... 1.0 (near)
    var phase: CGFloat
    var freq: CGFloat
    var rotation: CGFloat
    var rotSpeed: CGFloat
    var tumble: CGFloat
    var tumbleSpeed: CGFloat
    var alpha: CGFloat
    var variant: Int
}

/// Settled sakura petal resting & piling along the composer card's rounded top ledge & corners.
private struct BorderSakuraPetal {
    var u: CGFloat          // 0...1 normalized horizontal anchor along card width
    var isBottom: Bool      // false = top ledge & upper corners, true = bottom corners
    var pileHeight: CGFloat // vertical stack offset above ledge (0...7 px)
    var size: CGFloat
    var rotation: CGFloat
    var tumble: CGFloat
    var variant: Int
    var alpha: CGFloat
    var targetAlpha: CGFloat
    var flutterPhase: CGFloat
    var flutterSpeed: CGFloat
    var age: CGFloat
}

/// Perched firefly resting softly along the composer card perimeter.
private struct BorderFirefly {
    var t: CGFloat          // 0...1 parametric position around rounded-rect perimeter
    var radialOffset: CGFloat
    var size: CGFloat
    var phase: CGFloat
    var freq: CGFloat
    var variant: Int
    var alpha: CGFloat
    var respawnCooldown: CGFloat
}

final class AmbientCanvasView: NSView {
    var config: AmbientConfig = AmbientConfig() {
        didSet {
            if oldValue.preset != config.preset || oldValue.scope != config.scope {
                needsParticleReset = true
                needsBorderReset = true
            }
            adjustParticlePopulation()
        }
    }

    var axSnapshot: AXTrackingSnapshot = .inactive {
        didSet {
            let newAnchor = axSnapshot.anchorRect
            if let na = newAnchor {
                // Snap immediately on target acquisition or resize/reposition to avoid trailing ghosts
                if let prev = currentAnchorRect {
                    let dx = abs(na.origin.x - prev.origin.x)
                    let dy = abs(na.origin.y - prev.origin.y)
                    let dw = abs(na.width - prev.width)
                    let dh = abs(na.height - prev.height)
                    currentAnchorRect = na
                    // Smoothly ride vertical multi-line expansion without wiping airborne particles or piled petals
                    let isVerticalTypingGrowth = (dx <= 10 && dy <= 10 && dw <= 16 && dh <= 110)
                    if !isVerticalTypingGrowth {
                        if (dx + dy + dw + dh) > 12 {
                            needsParticleReset = true
                        }
                        if (dx + dy + dw + dh) > 48 {
                            needsBorderReset = true
                        }
                    }
                } else {
                    currentAnchorRect = na
                    needsParticleReset = true
                    needsBorderReset = true
                }
            } else {
                currentAnchorRect = nil
                borderPetals.removeAll()
                borderFireflies.removeAll()
                needsBorderReset = true
            }
        }
    }

    private(set) var reduceMotionActive: Bool = false

    private let rgbColorSpace = CGColorSpaceCreateDeviceRGB()

    private var currentAnchorRect: CGRect?
    private var particles: [Particle] = []
    private var borderPetals: [BorderSakuraPetal] = []
    private var borderFireflies: [BorderFirefly] = []
    private var needsParticleReset = true
    private var needsBorderReset = true
    private var elapsed: CGFloat = 0
    private var lastTick: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()
    private var lastCursorPoint: NSPoint?
    private var smoothedCursorVel: CGVector = .zero

    override var isOpaque: Bool { false }
    override var isFlipped: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = abs(newSize.width - frame.width) > 24 || abs(newSize.height - frame.height) > 24
        super.setFrameSize(newSize)
        if changed {
            needsParticleReset = true
        }
    }

    func clearOnLoss() {
        currentAnchorRect = nil
        particles.removeAll()
        borderPetals.removeAll()
        borderFireflies.removeAll()
        needsParticleReset = true
        needsBorderReset = true
        needsDisplay = true
    }

    var hasTrustedComposerMatch: Bool {
        axSnapshot.accessibilityGranted
            && (axSnapshot.pageMode == .activeChat || axSnapshot.pageMode == .welcomeStandby)
            && currentAnchorRect != nil
    }

    /// Strict tight composer halo mask (10pt left/right, 18pt top, 8pt bottom) intersected with view bounds.
    /// Deliberately ignores legacy `composerHeight` / `composerSidePad` so particles NEVER spill into chat history.
    func strictComposerMaskRect() -> CGRect {
        guard hasTrustedComposerMatch, let anchor = currentAnchorRect else { return .zero }
        let halo = CGRect(
            x: anchor.minX - 10,
            y: anchor.minY - 8,
            width: anchor.width + 20,
            height: anchor.height + 26
        )
        let clipped = halo.intersection(bounds)
        guard clipped.width > 40 && clipped.height > 20 else { return .zero }
        return clipped
    }

    func activeParticleZoneRect() -> CGRect {
        let w = bounds.width
        let h = bounds.height
        guard w > 40 && h > 40 else { return .zero }

        // Explicit full-window mode draws gentle airborne particles across window bounds (zero backdrop).
        if config.scope == "window" {
            return bounds
        }

        // Strict composer scope: ONLY draw when we have a live trusted composer match!
        return strictComposerMaskRect()
    }

    func stepFrame(hostVisible: Bool) {
        let now = CFAbsoluteTimeGetCurrent()
        let rawDt = CGFloat(now - lastTick)
        lastTick = now
        let dt = min(max(rawDt, 1.0 / 120.0), 0.05)

        reduceMotionActive = config.reduceMotionRespect
            && NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        guard hostVisible else {
            needsDisplay = true
            return
        }

        let zone = activeParticleZoneRect()
        guard zone.width > 20 && zone.height > 20 else {
            needsDisplay = true
            return
        }

        if needsParticleReset {
            resetParticles(in: zone)
            needsParticleReset = false
        } else {
            adjustParticlePopulation(in: zone)
        }

        if needsBorderReset {
            resetBorderDecorations()
            needsBorderReset = false
        }

        let motionFactor: CGFloat = reduceMotionActive ? 0.18 : 1.0
        let speedScale = CGFloat(config.speed) * motionFactor
        elapsed += dt * motionFactor

        var localCursor: CGPoint?
        if config.cursorBreeze && !reduceMotionActive, let win = window {
            let screenPt = NSEvent.mouseLocation
            let winPt = win.convertPoint(fromScreen: screenPt)
            let viewPt = convert(winPt, from: nil)
            if zone.insetBy(dx: -60, dy: -60).contains(viewPt) {
                localCursor = viewPt
                if let prev = lastCursorPoint {
                    let instVx = max(-480, min(480, (viewPt.x - prev.x) / max(dt, 0.008)))
                    let instVy = max(-480, min(480, (viewPt.y - prev.y) / max(dt, 0.008)))
                    smoothedCursorVel.dx = smoothedCursorVel.dx * 0.72 + instVx * 0.28
                    smoothedCursorVel.dy = smoothedCursorVel.dy * 0.72 + instVy * 0.28
                }
                lastCursorPoint = viewPt
            } else {
                smoothedCursorVel.dx *= 0.85
                smoothedCursorVel.dy *= 0.85
                lastCursorPoint = nil
            }
        } else {
            smoothedCursorVel = .zero
            lastCursorPoint = nil
        }

        let breezePower = CGFloat(config.breezeStrength)
        let cardRect = hasTrustedComposerMatch ? currentAnchorRect : nil
        let borderEnabled = config.borderEffect && config.borderEffectStrength > 0.01 && cardRect != nil

        for i in particles.indices {
            var p = particles[i]
            let prevY = p.y

            switch config.preset {
            case "frost":
                let sway = sin(elapsed * p.freq + p.phase) * (7 + 10 * p.depth)
                p.x += (p.vx + sway + p.breezeVx) * dt * speedScale
                p.y -= (p.vy - p.breezeVy * 0.35) * dt * speedScale
                p.rotation += p.rotSpeed * dt * speedScale

            case "sakura":
                let gust = sin(elapsed * 0.75 + p.phase) * 14 + cos(elapsed * p.freq + p.phase) * 10
                p.x += (p.vx + gust + p.breezeVx) * dt * speedScale
                p.y -= (p.vy - p.breezeVy * 0.4) * dt * speedScale
                p.rotation += p.rotSpeed * dt * speedScale
                p.tumble += p.tumbleSpeed * dt * speedScale

                // Unified rounded top-ledge collision matching settled petal drawing geometry
                if borderEnabled, let card = cardRect,
                   p.x >= card.minX + 6 && p.x <= card.maxX - 6,
                   abs(p.breezeVy) < 22 {
                    let cornerR = min(16, card.height * 0.28)
                    let ledgeY = roundedTopLedgeY(x: p.x, in: card, cornerR: cornerR)
                    if prevY >= ledgeY - 2 && p.y <= ledgeY + 4 {
                        let u = (p.x - card.minX) / max(card.width, 1)
                        let cornerBias: CGFloat = (u < 0.22 || u > 0.78) ? 0.36 : 0.16
                        if CGFloat.random(in: 0...1) < cornerBias {
                            settleSakuraPetal(atNormalizedU: u, source: p)
                            p = spawnParticle(in: zone, edge: .top)
                        }
                    }
                }

            case "firefly":
                let driftX = sin(elapsed * p.freq + p.phase) * 14 + cos(elapsed * 0.42 + p.phase * 1.7) * 7
                let driftY = cos(elapsed * (p.freq * 0.85) + p.phase) * 9
                p.x += (p.vx + driftX + p.breezeVx) * dt * speedScale
                p.y += (p.vy + driftY + p.breezeVy) * dt * speedScale

            default: // stardust
                let shimmerDrift = sin(elapsed * p.freq + p.phase) * 6
                p.x += (p.vx + shimmerDrift + p.breezeVx) * dt * speedScale
                p.y += (p.vy + p.breezeVy * 0.45) * dt * speedScale
                p.rotation += p.rotSpeed * dt * speedScale
            }

            if let cursor = localCursor, breezePower > 0.01 {
                let dx = p.x - cursor.x
                let dy = p.y - cursor.y
                let distSq = dx * dx + dy * dy
                let radius: CGFloat = 95
                if distSq > 1 && distSq < radius * radius {
                    let dist = sqrt(distSq)
                    let falloff = (1.0 - dist / radius)
                    let smooth = falloff * falloff * breezePower * (0.45 + 0.55 * p.depth)
                    let pushX = (dx / dist) * 38 * smooth + smoothedCursorVel.dx * 0.22 * smooth
                    let pushY = (dy / dist) * 26 * smooth + smoothedCursorVel.dy * 0.18 * smooth
                    p.breezeVx = max(-120, min(120, p.breezeVx + pushX * dt * 8.0))
                    p.breezeVy = max(-100, min(100, p.breezeVy + pushY * dt * 8.0))
                }
            }
            p.breezeVx *= pow(0.08, dt)
            p.breezeVy *= pow(0.08, dt)

            let pad: CGFloat = 10
            if config.preset == "firefly" || config.preset == "stardust" {
                if p.y > zone.maxY + pad {
                    p = spawnParticle(in: zone, edge: .bottom)
                } else if p.y < zone.minY - pad {
                    p = spawnParticle(in: zone, edge: .top)
                }
                if p.x < zone.minX - pad { p.x = zone.maxX + pad * 0.4 }
                if p.x > zone.maxX + pad { p.x = zone.minX - pad * 0.4 }
            } else {
                if p.y < zone.minY - pad {
                    p = spawnParticle(in: zone, edge: .top)
                }
                if p.x < zone.minX - pad { p.x = zone.maxX + pad * 0.4 }
                if p.x > zone.maxX + pad { p.x = zone.minX - pad * 0.4 }
            }

            particles[i] = p
        }

        if borderEnabled, let card = cardRect {
            stepBorderDecorations(dt: dt, card: card, cursor: localCursor, breezePower: breezePower)
        }

        needsDisplay = true
    }

    // MARK: - Living Border Decoration State & Physics

    private func targetBorderPetalCap() -> Int {
        let strength = config.borderEffectStrength
        return max(16, min(54, Int(round(20.0 + 30.0 * strength))))
    }

    private func resetBorderDecorations() {
        borderPetals.removeAll()
        borderFireflies.removeAll()

        let cap = targetBorderPetalCap()
        for i in 0..<cap {
            let roll = CGFloat.random(in: 0...1)
            let isBottom: Bool
            let u: CGFloat
            if roll < 0.34 {
                isBottom = false
                u = CGFloat.random(in: 0.015...0.20)
            } else if roll < 0.68 {
                isBottom = false
                u = CGFloat.random(in: 0.80...0.985)
            } else if roll < 0.88 {
                isBottom = false
                u = CGFloat.random(in: 0.20...0.80)
            } else {
                isBottom = true
                u = Bool.random() ? CGFloat.random(in: 0.015...0.14) : CGFloat.random(in: 0.86...0.985)
            }
            let edgeFactor: CGFloat = (u < 0.16 || u > 0.84) ? 1.0 : 0.45
            let pile = isBottom ? CGFloat.random(in: 0...2.0) : CGFloat.random(in: 0...(6.5 * edgeFactor))
            let targetA = 0.56 + CGFloat.random(in: 0...0.36)
            borderPetals.append(BorderSakuraPetal(
                u: u,
                isBottom: isBottom,
                pileHeight: pile,
                size: CGFloat.random(in: 4.2...6.8),
                rotation: CGFloat.random(in: -0.95...0.95),
                tumble: CGFloat.random(in: 0...(.pi)),
                variant: i % 3,
                alpha: targetA,
                targetAlpha: targetA,
                flutterPhase: CGFloat.random(in: 0...(2 * .pi)),
                flutterSpeed: CGFloat.random(in: 1.0...2.2),
                age: CGFloat.random(in: 0...12)
            ))
        }

        let cornerAnchors: [CGFloat] = [0.04, 0.09, 0.16, 0.26, 0.38, 0.44, 0.49, 0.54, 0.62, 0.74, 0.84, 0.91, 0.96, 0.50]
        for i in 0..<14 {
            let tBase = cornerAnchors[i % cornerAnchors.count]
            borderFireflies.append(BorderFirefly(
                t: (tBase + CGFloat.random(in: -0.02...0.02)).truncatingRemainder(dividingBy: 1.0),
                radialOffset: CGFloat.random(in: -1.5...3.5),
                size: CGFloat.random(in: 1.8...3.0),
                phase: CGFloat.random(in: 0...(2 * .pi)),
                freq: CGFloat.random(in: 1.2...2.5),
                variant: i % 2,
                alpha: CGFloat.random(in: 0.55...0.92),
                respawnCooldown: 0
            ))
        }
    }

    private func settleSakuraPetal(atNormalizedU u: CGFloat, source: Particle) {
        let clampedU = min(0.985, max(0.015, u))
        let nearbyCount = borderPetals.filter { !$0.isBottom && abs($0.u - clampedU) < 0.045 }.count
        let pileH = min(7.5, CGFloat(nearbyCount) * 1.25 + CGFloat.random(in: 0...1.4))
        let petal = BorderSakuraPetal(
            u: clampedU,
            isBottom: false,
            pileHeight: pileH,
            size: min(7.2, max(4.0, source.size * 0.94)),
            rotation: CGFloat.random(in: -0.85...0.85),
            tumble: source.tumble,
            variant: source.variant,
            alpha: 0.12,
            targetAlpha: min(0.92, max(0.56, source.alpha + 0.14)),
            flutterPhase: CGFloat.random(in: 0...(2 * .pi)),
            flutterSpeed: CGFloat.random(in: 1.0...2.2),
            age: 0
        )
        let cap = targetBorderPetalCap()
        if borderPetals.count >= cap {
            if let oldestIdx = borderPetals.enumerated().max(by: { $0.element.age < $1.element.age })?.offset {
                borderPetals[oldestIdx] = petal
            }
        } else {
            borderPetals.append(petal)
        }
    }

    /// Exact rounded-corner top ledge Y coordinate for a given X, shared by collision and drawing.
    private func roundedTopLedgeY(x: CGFloat, in card: CGRect, cornerR: CGFloat) -> CGFloat {
        let distFromEdge = min(x - card.minX, card.maxX - x)
        var cornerDrop: CGFloat = 0
        if distFromEdge < cornerR {
            let dx = cornerR - max(0, distFromEdge)
            cornerDrop = cornerR - sqrt(max(0, cornerR * cornerR - dx * dx))
        }
        return card.maxY - cornerDrop
    }

    private func borderPetalPosition(_ petal: BorderSakuraPetal, in card: CGRect, cornerR: CGFloat) -> CGPoint {
        let x = card.minX + petal.u * card.width
        let distFromEdge = min(x - card.minX, card.maxX - x)
        var cornerDrop: CGFloat = 0
        if distFromEdge < cornerR {
            let dx = cornerR - max(0, distFromEdge)
            cornerDrop = cornerR - sqrt(max(0, cornerR * cornerR - dx * dx))
        }
        if petal.isBottom {
            return CGPoint(x: x, y: card.minY + cornerDrop - 0.5 + petal.pileHeight * 0.35)
        } else {
            return CGPoint(x: x, y: (card.maxY - cornerDrop) + 0.5 + petal.pileHeight)
        }
    }

    private func stepBorderDecorations(dt: CGFloat, card: CGRect, cursor: CGPoint?, breezePower: CGFloat) {
        let cornerR = min(16, card.height * 0.28)
        let cursorSpeed = hypot(smoothedCursorVel.dx, smoothedCursorVel.dy)

        if config.preset == "sakura" {
            var indicesToLift: [Int] = []
            for i in borderPetals.indices {
                borderPetals[i].age += dt
                if borderPetals[i].alpha < borderPetals[i].targetAlpha {
                    borderPetals[i].alpha = min(borderPetals[i].targetAlpha, borderPetals[i].alpha + dt * 2.2)
                }
                if let cur = cursor, breezePower > 0.05, cursorSpeed > 45 {
                    let pt = borderPetalPosition(borderPetals[i], in: card, cornerR: cornerR)
                    let d = hypot(pt.x - cur.x, pt.y - cur.y)
                    if d < 58 && CGFloat.random(in: 0...1) < min(0.45, dt * 11.0 * breezePower) {
                        indicesToLift.append(i)
                        if particles.count < 160 {
                            let bp = borderPetals[i]
                            particles.append(Particle(
                                x: pt.x, y: pt.y + 1.5,
                                vx: CGFloat.random(in: -14...20),
                                vy: CGFloat.random(in: 10...20),
                                breezeVx: max(-110, min(110, smoothedCursorVel.dx * 0.4 + CGFloat.random(in: -20...30))),
                                breezeVy: max(25, min(95, abs(smoothedCursorVel.dy) * 0.3 + CGFloat.random(in: 30...65))),
                                size: bp.size,
                                depth: 0.85,
                                phase: CGFloat.random(in: 0...(2 * .pi)),
                                freq: CGFloat.random(in: 1.2...2.2),
                                rotation: bp.rotation,
                                rotSpeed: CGFloat.random(in: -3.0...3.0),
                                tumble: bp.tumble,
                                tumbleSpeed: CGFloat.random(in: 2.0...3.6),
                                alpha: bp.alpha,
                                variant: bp.variant
                            ))
                        }
                    }
                }
            }
            for idx in indicesToLift.reversed() {
                borderPetals.remove(at: idx)
            }
        } else if config.preset == "firefly" {
            for i in borderFireflies.indices {
                if borderFireflies[i].respawnCooldown > 0 {
                    borderFireflies[i].respawnCooldown = max(0, borderFireflies[i].respawnCooldown - dt)
                    continue
                }
                if let cur = cursor, breezePower > 0.05, cursorSpeed > 35 {
                    let pn = roundedRectPerimeterPoint(rect: card, radius: cornerR, t: borderFireflies[i].t)
                    let fx = pn.point.x + pn.normal.dx * borderFireflies[i].radialOffset
                    let fy = pn.point.y + pn.normal.dy * borderFireflies[i].radialOffset
                    if hypot(fx - cur.x, fy - cur.y) < 52 {
                        borderFireflies[i].respawnCooldown = CGFloat.random(in: 2.8...5.5)
                        if particles.count < 150 {
                            let bf = borderFireflies[i]
                            particles.append(Particle(
                                x: fx, y: fy,
                                vx: CGFloat.random(in: -10...10),
                                vy: CGFloat.random(in: 12...24),
                                breezeVx: smoothedCursorVel.dx * 0.2,
                                breezeVy: CGFloat.random(in: 20...45),
                                size: bf.size,
                                depth: 0.9,
                                phase: bf.phase,
                                freq: 1.1,
                                rotation: 0, rotSpeed: 0,
                                tumble: bf.phase,
                                tumbleSpeed: bf.freq,
                                alpha: bf.alpha,
                                variant: bf.variant
                            ))
                        }
                    }
                }
            }
        }
    }

    // MARK: - Rounded-Rect Parametric Perimeter Geometry

    private func roundedRectPerimeterPoint(
        rect: CGRect,
        radius rawRadius: CGFloat,
        t rawT: CGFloat
    ) -> (point: CGPoint, normal: CGVector, cornerness: CGFloat, isTop: Bool, isBottom: Bool) {
        let r = min(rawRadius, min(rect.width, rect.height) * 0.48)
        let straightW = max(0, rect.width - 2 * r)
        let straightH = max(0, rect.height - 2 * r)
        let arcLen = (.pi * 0.5) * r
        let total = 2 * straightW + 2 * straightH + 4 * arcLen
        guard total > 1 else {
            return (CGPoint(x: rect.midX, y: rect.midY), CGVector(dx: 0, dy: 1), 0, true, false)
        }

        var t = rawT.truncatingRemainder(dividingBy: 1.0)
        if t < 0 { t += 1.0 }
        var d = t * total

        if d <= straightW {
            let u = straightW > 0 ? d / straightW : 0.5
            let edgeProx = min(u, 1.0 - u)
            let cornerness = max(0, 1.0 - edgeProx / 0.22)
            return (CGPoint(x: rect.minX + r + d, y: rect.maxY), CGVector(dx: 0, dy: 1), cornerness * 0.85, true, false)
        }
        d -= straightW

        if d <= arcLen {
            let ang = (.pi * 0.5) - (d / max(arcLen, 0.001)) * (.pi * 0.5)
            let cx = rect.maxX - r
            let cy = rect.maxY - r
            return (CGPoint(x: cx + cos(ang) * r, y: cy + sin(ang) * r), CGVector(dx: cos(ang), dy: sin(ang)), 1.0, ang > 0.35, false)
        }
        d -= arcLen

        if d <= straightH {
            let u = straightH > 0 ? d / straightH : 0.5
            let edgeProx = min(u, 1.0 - u)
            let cornerness = max(0, 1.0 - edgeProx / 0.35)
            return (CGPoint(x: rect.maxX, y: rect.maxY - r - d), CGVector(dx: 1, dy: 0), cornerness * 0.75, false, false)
        }
        d -= straightH

        if d <= arcLen {
            let ang = -(d / max(arcLen, 0.001)) * (.pi * 0.5)
            let cx = rect.maxX - r
            let cy = rect.minY + r
            return (CGPoint(x: cx + cos(ang) * r, y: cy + sin(ang) * r), CGVector(dx: cos(ang), dy: sin(ang)), 1.0, false, ang < -0.35)
        }
        d -= arcLen

        if d <= straightW {
            let u = straightW > 0 ? d / straightW : 0.5
            let edgeProx = min(u, 1.0 - u)
            let cornerness = max(0, 1.0 - edgeProx / 0.22)
            return (CGPoint(x: rect.maxX - r - d, y: rect.minY), CGVector(dx: 0, dy: -1), cornerness * 0.85, false, true)
        }
        d -= straightW

        if d <= arcLen {
            let ang = -(.pi * 0.5) - (d / max(arcLen, 0.001)) * (.pi * 0.5)
            let cx = rect.minX + r
            let cy = rect.minY + r
            return (CGPoint(x: cx + cos(ang) * r, y: cy + sin(ang) * r), CGVector(dx: cos(ang), dy: sin(ang)), 1.0, false, ang > -(.pi - 0.35))
        }
        d -= arcLen

        if d <= straightH {
            let u = straightH > 0 ? d / straightH : 0.5
            let edgeProx = min(u, 1.0 - u)
            let cornerness = max(0, 1.0 - edgeProx / 0.35)
            return (CGPoint(x: rect.minX, y: rect.minY + r + d), CGVector(dx: -1, dy: 0), cornerness * 0.75, false, false)
        }
        d -= straightH

        let ang = .pi - (d / max(arcLen, 0.001)) * (.pi * 0.5)
        let cx = rect.minX + r
        let cy = rect.maxY - r
        return (CGPoint(x: cx + cos(ang) * r, y: cy + sin(ang) * r), CGVector(dx: cos(ang), dy: sin(ang)), 1.0, ang < (.pi - 0.35), false)
    }

    // MARK: - Particle Spawning

    private func targetParticleCount(for zone: CGRect) -> Int {
        let areaFactor = min(2.2, max(0.45, (zone.width * zone.height) / (720.0 * 110.0)))
        let baseByPreset: Double
        switch config.preset {
        case "frost": baseByPreset = 48
        case "sakura": baseByPreset = 24
        case "firefly": baseByPreset = 18
        default: baseByPreset = 36
        }
        let reduceScale = reduceMotionActive ? 0.55 : 1.0
        return max(8, min(140, Int(round(baseByPreset * config.density * Double(areaFactor) * reduceScale))))
    }

    private func resetParticles(in zone: CGRect) {
        let count = targetParticleCount(for: zone)
        particles = (0..<count).map { _ in spawnParticle(in: zone, edge: .random) }
    }

    private func adjustParticlePopulation(in explicitZone: CGRect? = nil) {
        let zone = explicitZone ?? activeParticleZoneRect()
        guard zone.width > 20 && zone.height > 20 else { return }
        let target = targetParticleCount(for: zone)
        if particles.count < target {
            for _ in particles.count..<target {
                particles.append(spawnParticle(in: zone, edge: .random))
            }
        } else if particles.count > target + 20 {
            particles.removeLast(particles.count - (target + 20))
        }
    }

    private enum SpawnEdge { case random, top, bottom }

    private func spawnParticle(in zone: CGRect, edge: SpawnEdge) -> Particle {
        let depth = CGFloat.random(in: 0.25...1.0)
        let x = CGFloat.random(in: zone.minX...zone.maxX)
        let y: CGFloat
        switch edge {
        case .random: y = CGFloat.random(in: zone.minY...zone.maxY)
        case .top: y = zone.maxY + CGFloat.random(in: 0...8)
        case .bottom: y = zone.minY - CGFloat.random(in: 0...8)
        }

        switch config.preset {
        case "frost":
            let isCrystal = depth > 0.80 && CGFloat.random(in: 0...1) < 0.45
            let size: CGFloat = isCrystal
                ? CGFloat.random(in: 3.8...5.6)
                : (1.0 + depth * 2.2 + CGFloat.random(in: 0...0.6))
            return Particle(
                x: x, y: y,
                vx: CGFloat.random(in: -4...6) * depth,
                vy: (14 + depth * 28) * CGFloat.random(in: 0.85...1.18),
                breezeVx: 0, breezeVy: 0,
                size: size,
                depth: depth,
                phase: CGFloat.random(in: 0...(2 * .pi)),
                freq: CGFloat.random(in: 0.7...1.8),
                rotation: CGFloat.random(in: 0...(2 * .pi)),
                rotSpeed: CGFloat.random(in: -0.9...0.9),
                tumble: 0, tumbleSpeed: 0,
                alpha: 0.30 + depth * 0.60,
                variant: isCrystal ? 2 : (depth > 0.55 ? 1 : 0)
            )

        case "sakura":
            return Particle(
                x: x, y: y,
                vx: (6 + depth * 12) * CGFloat.random(in: 0.6...1.35),
                vy: (13 + depth * 22) * CGFloat.random(in: 0.8...1.2),
                breezeVx: 0, breezeVy: 0,
                size: 3.8 + depth * 3.6,
                depth: depth,
                phase: CGFloat.random(in: 0...(2 * .pi)),
                freq: CGFloat.random(in: 0.9...2.1),
                rotation: CGFloat.random(in: 0...(2 * .pi)),
                rotSpeed: CGFloat.random(in: -1.4...1.4),
                tumble: CGFloat.random(in: 0...(2 * .pi)),
                tumbleSpeed: CGFloat.random(in: 1.1...2.4),
                alpha: 0.38 + depth * 0.50,
                variant: Int.random(in: 0...2)
            )

        case "firefly":
            return Particle(
                x: x, y: y,
                vx: CGFloat.random(in: -5...5),
                vy: (5 + depth * 10) * CGFloat.random(in: 0.6...1.25),
                breezeVx: 0, breezeVy: 0,
                size: 1.6 + depth * 2.1,
                depth: depth,
                phase: CGFloat.random(in: 0...(2 * .pi)),
                freq: CGFloat.random(in: 0.55...1.35),
                rotation: 0, rotSpeed: 0,
                tumble: CGFloat.random(in: 0...(2 * .pi)),
                tumbleSpeed: CGFloat.random(in: 1.4...2.8),
                alpha: 0.42 + depth * 0.52,
                variant: Int.random(in: 0...1)
            )

        default: // stardust
            let isGlint = depth > 0.72 && CGFloat.random(in: 0...1) < 0.38
            return Particle(
                x: x, y: y,
                vx: CGFloat.random(in: -4...5) * depth,
                vy: (5 + depth * 11) * CGFloat.random(in: 0.75...1.25),
                breezeVx: 0, breezeVy: 0,
                size: isGlint ? CGFloat.random(in: 3.0...4.6) : (0.9 + depth * 1.4),
                depth: depth,
                phase: CGFloat.random(in: 0...(2 * .pi)),
                freq: CGFloat.random(in: 0.6...1.6),
                rotation: CGFloat.random(in: 0...(2 * .pi)),
                rotSpeed: CGFloat.random(in: -0.35...0.35),
                tumble: CGFloat.random(in: 0...(2 * .pi)),
                tumbleSpeed: CGFloat.random(in: 0.9...2.1),
                alpha: 0.28 + depth * 0.62,
                variant: isGlint ? 2 : Int.random(in: 0...1)
            )
        }
    }

    private func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        guard edge1 != edge0 else { return x >= edge1 ? 1 : 0 }
        let t = min(1, max(0, (x - edge0) / (edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }

    private func zoneEdgeAlpha(point: CGPoint, zone: CGRect, editableInterior: CGRect?) -> CGFloat {
        let baseFade: CGFloat
        if config.scope == "window" {
            let bottomFade = smoothstep(zone.minY, zone.minY + 26, point.y)
            let topFade = 1.0 - smoothstep(zone.maxY - 30, zone.maxY, point.y)
            baseFade = bottomFade * topFade
        } else {
            let fadeLeft = smoothstep(zone.minX, zone.minX + 12, point.x)
            let fadeRight = 1.0 - smoothstep(zone.maxX - 12, zone.maxX, point.x)
            let fadeBottom = smoothstep(zone.minY, zone.minY + 10, point.y)
            let fadeTop = 1.0 - smoothstep(zone.maxY - 14, zone.maxY, point.y)
            baseFade = fadeLeft * fadeRight * fadeBottom * fadeTop
        }

        // Gently attenuate particles passing directly over the editable text typing zone
        // so typing text stays crystal clear while particles flourish along the border & rim!
        if let inner = editableInterior, inner.width > 40 && inner.height > 16 {
            let safeInner = inner.insetBy(dx: 8, dy: 4)
            if safeInner.contains(point) {
                return baseFade * 0.20
            }
        }
        return baseFade
    }

    private func isSystemDarkMode() -> Bool {
        let match = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
        return match == .darkAqua
    }

    // MARK: - Main Draw Pass (Pure Composer Particles & Border Effects, Zero Floating Backdrop)

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        guard config.enabled else { return }

        let zone = activeParticleZoneRect()
        guard zone.width > 20 && zone.height > 20 else { return }

        let isDark = isSystemDarkMode()
        let masterOpacity = CGFloat(config.opacity)
        let isStrictComposer = (config.scope == "composer")

        ctx.saveGState()
        // HARD CoreGraphics clipping mask in composer scope: guarantees ZERO painted pixels
        // (mist, glows, sprites, or border crystals) can ever spill outside the tight composer halo!
        if isStrictComposer {
            let clipCorner = min(22, zone.height * 0.34)
            let clipPath = CGPath(roundedRect: zone, cornerWidth: clipCorner, cornerHeight: clipCorner, transform: nil)
            ctx.addPath(clipPath)
            ctx.clip()
        }

        // 1. Subtle Atmospheric Frost/Mist Horizon Glow strictly inside the composer rim
        if config.frostGlow > 0.01 {
            let glowZone = currentAnchorRect ?? zone
            drawAtmosphereMist(in: ctx, zone: glowZone, isDark: isDark, masterOpacity: masterOpacity)
        }

        // 2. Themed Composer Border Effects on the current measured anchor rect
        if config.borderEffect,
           config.borderEffectStrength > 0.01,
           hasTrustedComposerMatch,
           let anchor = currentAnchorRect,
           anchor.width > 120 && anchor.height > 22 {
            let strength = CGFloat(config.borderEffectStrength)
            drawComposerBorderEffect(in: ctx, card: anchor, strength: strength, isDark: isDark)
        }

        // 3. Layered Airborne Particles
        let editableInner = isStrictComposer ? axSnapshot.editableRect : nil
        for p in particles {
            let edgeFade = zoneEdgeAlpha(point: CGPoint(x: p.x, y: p.y), zone: zone, editableInterior: editableInner)
            let a = p.alpha * edgeFade * masterOpacity
            if a <= 0.01 { continue }

            switch config.preset {
            case "frost":
                drawFrostParticle(in: ctx, p: p, alpha: a, isDark: isDark)
            case "sakura":
                drawSakuraPetal(in: ctx, p: p, alpha: a, isDark: isDark)
            case "firefly":
                drawFirefly(in: ctx, p: p, alpha: a)
            default:
                drawStardust(in: ctx, p: p, alpha: a, isDark: isDark)
            }
        }

        ctx.restoreGState()
    }

    // MARK: - Themed Composer Border Effects

    private func drawComposerBorderEffect(in ctx: CGContext, card: CGRect, strength: CGFloat, isDark: Bool) {
        let cornerR = min(16, card.height * 0.28)
        switch config.preset {
        case "frost":
            drawFrozenBorderEffect(in: ctx, card: card, cornerR: cornerR, strength: strength, isDark: isDark)
        case "sakura":
            drawSakuraBorderPileEffect(in: ctx, card: card, cornerR: cornerR, strength: strength, isDark: isDark)
        case "firefly":
            drawFireflyBorderEffect(in: ctx, card: card, cornerR: cornerR, strength: strength, isDark: isDark)
        default:
            drawStardustBorderEffect(in: ctx, card: card, cornerR: cornerR, strength: strength, isDark: isDark)
        }
    }

    // 1. FROST: Frozen Ice Rim, Organic Hoarfrost Crust, Branching Fern-Frost Crystals & Micro-Icicles
    private func drawFrozenBorderEffect(in ctx: CGContext, card: CGRect, cornerR: CGFloat, strength: CGFloat, isDark: Bool) {
        ctx.saveGState()
        let rimPath = CGPath(roundedRect: card, cornerWidth: cornerR, cornerHeight: cornerR, transform: nil)

        let outerHaloColor: (CGFloat, CGFloat, CGFloat) = isDark ? (0.62, 0.84, 1.0) : (0.36, 0.62, 0.94)
        let midRimColor: (CGFloat, CGFloat, CGFloat) = isDark ? (0.82, 0.93, 1.0) : (0.50, 0.74, 0.97)
        let coreFrostColor: (CGFloat, CGFloat, CGFloat) = isDark ? (0.95, 0.98, 1.0) : (0.92, 0.97, 1.0)

        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)

        ctx.setStrokeColor(red: outerHaloColor.0, green: outerHaloColor.1, blue: outerHaloColor.2, alpha: 0.18 * strength)
        ctx.setLineWidth(7.5)
        ctx.addPath(rimPath)
        ctx.strokePath()

        ctx.setStrokeColor(red: midRimColor.0, green: midRimColor.1, blue: midRimColor.2, alpha: 0.38 * strength)
        ctx.setLineWidth(3.0)
        ctx.addPath(rimPath)
        ctx.strokePath()

        ctx.setStrokeColor(red: coreFrostColor.0, green: coreFrostColor.1, blue: coreFrostColor.2, alpha: 0.68 * strength)
        ctx.setLineWidth(1.1)
        ctx.addPath(rimPath)
        ctx.strokePath()

        // Organic hoarfrost crust thickest at corners & top ledge
        let sampleCount = 104
        var outerPts: [CGPoint] = []
        var innerPts: [CGPoint] = []
        outerPts.reserveCapacity(sampleCount)
        innerPts.reserveCapacity(sampleCount)

        for i in 0..<sampleCount {
            let t = CGFloat(i) / CGFloat(sampleCount)
            let pn = roundedRectPerimeterPoint(rect: card, radius: cornerR, t: t)
            let wave = 0.52 + 0.28 * sin(t * 28.0 * .pi + 0.7) + 0.20 * cos(t * 62.0 * .pi + 2.1)
            let ledgeBoost: CGFloat = pn.isTop ? 1.25 : (pn.isBottom ? 0.92 : 0.80)
            let thickness = (1.1 + 5.2 * pn.cornerness * wave) * ledgeBoost * strength
            outerPts.append(CGPoint(
                x: pn.point.x + pn.normal.dx * (thickness * 0.62),
                y: pn.point.y + pn.normal.dy * (thickness * 0.62)
            ))
            innerPts.append(CGPoint(
                x: pn.point.x - pn.normal.dx * (thickness * 0.38),
                y: pn.point.y - pn.normal.dy * (thickness * 0.38)
            ))
        }

        let crustPath = CGMutablePath()
        if let firstOut = outerPts.first {
            crustPath.move(to: firstOut)
            for pt in outerPts.dropFirst() { crustPath.addLine(to: pt) }
            crustPath.closeSubpath()
        }
        if let firstIn = innerPts.last {
            crustPath.move(to: firstIn)
            for pt in innerPts.reversed().dropFirst() { crustPath.addLine(to: pt) }
            crustPath.closeSubpath()
        }
        ctx.setFillColor(red: midRimColor.0, green: midRimColor.1, blue: midRimColor.2, alpha: (isDark ? 0.28 : 0.24) * strength)
        ctx.addPath(crustPath)
        ctx.fillPath(using: .evenOdd)

        // Branching fern-frost crystals anchored along corners & edges
        let crystalCount = 34
        for i in 0..<crystalCount {
            let rawT = (CGFloat(i) * 0.61803398875 + 0.03).truncatingRemainder(dividingBy: 1.0)
            let pn = roundedRectPerimeterPoint(rect: card, radius: cornerR, t: rawT)
            if pn.cornerness < 0.22 && !pn.isTop && (i % 3 != 0) { continue }

            let shimmer = 0.64 + 0.36 * sin(elapsed * (1.1 + CGFloat(i % 5) * 0.22) + CGFloat(i) * 1.37)
            var cursorBoost: CGFloat = 1.0
            if let cur = lastCursorPoint {
                let d = hypot(pn.point.x - cur.x, pn.point.y - cur.y)
                if d < 80 { cursorBoost = 1.0 + (1.0 - d / 80.0) * 0.45 }
            }

            let len = (4.2 + 7.2 * pn.cornerness + CGFloat(i % 4) * 0.9) * strength
            let baseAngle = atan2(pn.normal.dy, pn.normal.dx) + CGFloat(((i % 5) - 2)) * 0.16
            let crystalAlpha = min(0.92, (isDark ? 0.58 : 0.50) * strength * shimmer * cursorBoost)

            ctx.setStrokeColor(red: coreFrostColor.0, green: coreFrostColor.1, blue: coreFrostColor.2, alpha: crystalAlpha)
            ctx.setLineWidth(0.75)
            drawFrostFernNeedle(in: ctx, origin: pn.point, angle: baseAngle, length: len)

            if pn.cornerness > 0.72 {
                ctx.setStrokeColor(red: midRimColor.0, green: midRimColor.1, blue: midRimColor.2, alpha: crystalAlpha * 0.72)
                ctx.setLineWidth(0.65)
                drawFrostFernNeedle(in: ctx, origin: pn.point, angle: baseAngle + .pi + 0.22, length: len * 0.58)
            }
        }

        // Micro-icicles sparsely hanging under bottom-left & bottom-right corners
        let icicleAnchors: [(CGFloat, CGFloat)] = [
            (0.035, 5.6), (0.068, 4.0), (0.11, 3.2), (0.16, 4.2),
            (0.84, 4.0), (0.89, 3.4), (0.932, 4.6), (0.965, 5.8),
        ]
        for (idx, (u, baseH)) in icicleAnchors.enumerated() {
            let ix = card.minX + u * card.width
            let distEdge = min(ix - card.minX, card.maxX - ix)
            var drop: CGFloat = 0
            if distEdge < cornerR {
                let dx = cornerR - max(0, distEdge)
                drop = cornerR - sqrt(max(0, cornerR * cornerR - dx * dx))
            }
            let topY = card.minY + drop + 0.5
            let h = baseH * strength
            let halfW = max(1.0, h * 0.24)
            let glint = 0.70 + 0.30 * sin(elapsed * 1.5 + CGFloat(idx) * 1.9)

            let icicle = CGMutablePath()
            icicle.move(to: CGPoint(x: ix - halfW, y: topY))
            icicle.addLine(to: CGPoint(x: ix + halfW, y: topY))
            icicle.addLine(to: CGPoint(x: ix, y: topY - h))
            icicle.closeSubpath()

            ctx.setFillColor(red: coreFrostColor.0, green: coreFrostColor.1, blue: coreFrostColor.2, alpha: (isDark ? 0.54 : 0.46) * strength * glint)
            ctx.addPath(icicle)
            ctx.fillPath()
        }

        ctx.restoreGState()
    }

    private func drawFrostFernNeedle(in ctx: CGContext, origin: CGPoint, angle: CGFloat, length: CGFloat) {
        let tip = CGPoint(x: origin.x + cos(angle) * length, y: origin.y + sin(angle) * length)
        ctx.move(to: origin)
        ctx.addLine(to: tip)
        for frac in [CGFloat(0.42), CGFloat(0.72)] {
            let bx = origin.x + cos(angle) * length * frac
            let by = origin.y + sin(angle) * length * frac
            let bLen = length * (1.0 - frac) * 0.62
            ctx.move(to: CGPoint(x: bx, y: by))
            ctx.addLine(to: CGPoint(x: bx + cos(angle + 0.72) * bLen, y: by + sin(angle + 0.72) * bLen))
            ctx.move(to: CGPoint(x: bx, y: by))
            ctx.addLine(to: CGPoint(x: bx + cos(angle - 0.72) * bLen, y: by + sin(angle - 0.72) * bLen))
        }
        ctx.strokePath()
    }

    // 2. SAKURA: Soft Blush Rim + Living Accumulated Cherry Blossom Petal Pile along Top Ledge & Corners
    private func drawSakuraBorderPileEffect(in ctx: CGContext, card: CGRect, cornerR: CGFloat, strength: CGFloat, isDark: Bool) {
        ctx.saveGState()
        let rimPath = CGPath(roundedRect: card, cornerWidth: cornerR, cornerHeight: cornerR, transform: nil)

        let rimRGB: (CGFloat, CGFloat, CGFloat) = isDark ? (0.99, 0.80, 0.88) : (0.89, 0.56, 0.71)
        ctx.setStrokeColor(red: rimRGB.0, green: rimRGB.1, blue: rimRGB.2, alpha: 0.16 * strength)
        ctx.setLineWidth(5.0)
        ctx.addPath(rimPath)
        ctx.strokePath()

        ctx.setStrokeColor(red: rimRGB.0, green: rimRGB.1, blue: rimRGB.2, alpha: 0.36 * strength)
        ctx.setLineWidth(1.0)
        ctx.addPath(rimPath)
        ctx.strokePath()

        let sortedPetals = borderPetals.sorted { $0.pileHeight < $1.pileHeight }
        for petal in sortedPetals {
            let pt = borderPetalPosition(petal, in: card, cornerR: cornerR)
            let a = min(0.95, petal.alpha * strength)
            if a <= 0.02 { continue }

            let gentleFlutter = reduceMotionActive ? 0 : sin(elapsed * petal.flutterSpeed + petal.flutterPhase) * 0.08
            let sx = 0.56 + 0.44 * abs(cos(petal.tumble))
            let s = petal.size * (0.82 + 0.24 * strength)

            ctx.saveGState()
            ctx.translateBy(x: pt.x + 0.6, y: pt.y - 1.2)
            ctx.rotate(by: petal.rotation + gentleFlutter)
            ctx.scaleBy(x: sx, y: 0.78)
            ctx.setFillColor(red: 0.35, green: 0.10, blue: 0.22, alpha: (isDark ? 0.16 : 0.10) * a)
            ctx.addPath(sakuraPetalPath(size: s))
            ctx.fillPath()
            ctx.restoreGState()

            ctx.saveGState()
            ctx.translateBy(x: pt.x, y: pt.y)
            ctx.rotate(by: petal.rotation + gentleFlutter)
            ctx.scaleBy(x: sx, y: 0.82)

            let rgb: (CGFloat, CGFloat, CGFloat)
            switch petal.variant {
            case 0: rgb = isDark ? (0.99, 0.82, 0.89) : (0.93, 0.64, 0.76)
            case 1: rgb = isDark ? (1.00, 0.93, 0.96) : (0.97, 0.78, 0.86)
            default: rgb = isDark ? (0.96, 0.71, 0.82) : (0.86, 0.52, 0.67)
            }
            ctx.setFillColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: a)
            ctx.addPath(sakuraPetalPath(size: s))
            ctx.fillPath()
            ctx.restoreGState()
        }

        ctx.restoreGState()
    }

    private func sakuraPetalPath(size s: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: -s * 0.82))
        path.addCurve(
            to: CGPoint(x: s * 0.16, y: s * 0.78),
            control1: CGPoint(x: s * 0.92, y: -s * 0.45),
            control2: CGPoint(x: s * 0.82, y: s * 0.45)
        )
        path.addLine(to: CGPoint(x: 0, y: s * 0.56))
        path.addLine(to: CGPoint(x: -s * 0.16, y: s * 0.78))
        path.addCurve(
            to: CGPoint(x: 0, y: -s * 0.82),
            control1: CGPoint(x: -s * 0.82, y: s * 0.45),
            control2: CGPoint(x: -s * 0.92, y: -s * 0.45)
        )
        path.closeSubpath()
        return path
    }

    // 3. FIREFLY: Warm Bioluminescent Rim + Perched Breathing Fireflies + 2 Orbiting Perimeter Fireflies
    private func drawFireflyBorderEffect(in ctx: CGContext, card: CGRect, cornerR: CGFloat, strength: CGFloat, isDark: Bool) {
        ctx.saveGState()
        let rimPath = CGPath(roundedRect: card, cornerWidth: cornerR, cornerHeight: cornerR, transform: nil)
        let breath = 0.74 + 0.26 * sin(elapsed * 1.15)
        let warmRGB: (CGFloat, CGFloat, CGFloat) = isDark ? (0.99, 0.82, 0.42) : (0.86, 0.62, 0.18)

        ctx.setStrokeColor(red: warmRGB.0, green: warmRGB.1, blue: warmRGB.2, alpha: 0.16 * strength * breath)
        ctx.setLineWidth(6.0)
        ctx.addPath(rimPath)
        ctx.strokePath()

        ctx.setStrokeColor(red: warmRGB.0, green: warmRGB.1, blue: warmRGB.2, alpha: 0.36 * strength * breath)
        ctx.setLineWidth(1.0)
        ctx.addPath(rimPath)
        ctx.strokePath()

        for bf in borderFireflies {
            if bf.respawnCooldown > 0 { continue }
            let pn = roundedRectPerimeterPoint(rect: card, radius: cornerR, t: bf.t)
            let wobble = reduceMotionActive ? 0 : sin(elapsed * 0.9 + bf.phase) * 1.4
            let x = pn.point.x + pn.normal.dx * (bf.radialOffset + wobble)
            let y = pn.point.y + pn.normal.dy * (bf.radialOffset + wobble)
            let pulse = 0.25 + 0.75 * pow(0.5 + 0.5 * sin(elapsed * bf.freq + bf.phase), 1.6)
            let a = bf.alpha * pulse * strength
            if a <= 0.02 { continue }
            drawFireflyGlow(in: ctx, at: CGPoint(x: x, y: y), size: bf.size, alpha: a, warm: bf.variant == 0)
        }

        if !reduceMotionActive {
            let orbiters: [(CGFloat, CGFloat)] = [
                ((elapsed * 0.055).truncatingRemainder(dividingBy: 1.0), 1.0),
                ((1.0 - (elapsed * 0.042 + 0.45).truncatingRemainder(dividingBy: 1.0)), -1.0),
            ]
            for (headT, dir) in orbiters {
                for step in (0..<8).reversed() {
                    let frac = 1.0 - CGFloat(step) / 8.0
                    let sampleT = headT - dir * CGFloat(step) * 0.0085
                    let pn = roundedRectPerimeterPoint(rect: card, radius: cornerR, t: sampleT)
                    let pt = CGPoint(x: pn.point.x + pn.normal.dx * 1.2, y: pn.point.y + pn.normal.dy * 1.2)
                    drawFireflyGlow(in: ctx, at: pt, size: 1.1 + frac * 1.6, alpha: pow(frac, 1.8) * 0.82 * strength, warm: dir > 0)
                }
            }
        }

        ctx.restoreGState()
    }

    private func drawFireflyGlow(in ctx: CGContext, at pt: CGPoint, size: CGFloat, alpha: CGFloat, warm: Bool) {
        let haloRadius = size * 4.2
        let coreCol = warm
            ? [CGFloat(1.0), 0.96, 0.78, alpha]
            : [CGFloat(0.99), 0.90, 0.55, alpha]
        let midCol = warm
            ? [CGFloat(0.98), 0.78, 0.34, alpha * 0.36]
            : [CGFloat(0.95), 0.72, 0.26, alpha * 0.32]
        let outerCol = [CGFloat(0.95), 0.72, 0.26, 0.0]

        if let grad = CGGradient(
            colorsSpace: rgbColorSpace,
            colors: [
                CGColor(colorSpace: rgbColorSpace, components: coreCol)!,
                CGColor(colorSpace: rgbColorSpace, components: midCol)!,
                CGColor(colorSpace: rgbColorSpace, components: outerCol)!,
            ] as CFArray,
            locations: [0.0, 0.28, 1.0]
        ) {
            ctx.drawRadialGradient(
                grad,
                startCenter: pt, startRadius: 0,
                endCenter: pt, endRadius: haloRadius,
                options: []
            )
        }
    }

    // 4. STARDUST: Precision Hairline + Dual Counter-Orbiting Pearlescent Starlight Arcs + Corner Glints
    private func drawStardustBorderEffect(in ctx: CGContext, card: CGRect, cornerR: CGFloat, strength: CGFloat, isDark: Bool) {
        ctx.saveGState()
        let rimPath = CGPath(roundedRect: card, cornerWidth: cornerR, cornerHeight: cornerR, transform: nil)
        let silverRGB: (CGFloat, CGFloat, CGFloat) = isDark ? (0.84, 0.90, 1.0) : (0.36, 0.48, 0.70)
        let brightRGB: (CGFloat, CGFloat, CGFloat) = isDark ? (0.97, 0.98, 1.0) : (0.28, 0.42, 0.68)

        ctx.setStrokeColor(red: silverRGB.0, green: silverRGB.1, blue: silverRGB.2, alpha: (isDark ? 0.26 : 0.24) * strength)
        ctx.setLineWidth(1.0)
        ctx.addPath(rimPath)
        ctx.strokePath()

        let speedMult: CGFloat = reduceMotionActive ? 0.15 : 1.0
        let arcHeads: [(CGFloat, CGFloat)] = [
            ((elapsed * 0.085 * speedMult).truncatingRemainder(dividingBy: 1.0), 1.0),
            ((1.0 - (elapsed * 0.068 * speedMult + 0.5).truncatingRemainder(dividingBy: 1.0)), -1.0),
        ]
        ctx.setLineCap(.round)
        for (headT, dir) in arcHeads {
            let segments = 22
            let span: CGFloat = 0.14
            for s in 0..<segments {
                let frac0 = CGFloat(s) / CGFloat(segments)
                let frac1 = CGFloat(s + 1) / CGFloat(segments)
                let t0 = headT - dir * span * (1.0 - frac0)
                let t1 = headT - dir * span * (1.0 - frac1)
                let p0 = roundedRectPerimeterPoint(rect: card, radius: cornerR, t: t0).point
                let p1 = roundedRectPerimeterPoint(rect: card, radius: cornerR, t: t1).point
                let intensity = pow(frac1, 2.2) * strength
                ctx.setStrokeColor(red: brightRGB.0, green: brightRGB.1, blue: brightRGB.2, alpha: (isDark ? 0.74 : 0.56) * intensity)
                ctx.setLineWidth(0.8 + 1.8 * frac1)
                ctx.move(to: p0)
                ctx.addLine(to: p1)
                ctx.strokePath()
            }
            let headPt = roundedRectPerimeterPoint(rect: card, radius: cornerR, t: headT).point
            drawFourPointStarGlint(in: ctx, at: headPt, radius: 4.5 * strength, rotation: elapsed * 0.5, rgb: brightRGB, alpha: 0.88 * strength)
        }

        for i in 0..<24 {
            let t = (CGFloat(i) * 0.61803398875 + 0.07).truncatingRemainder(dividingBy: 1.0)
            let pn = roundedRectPerimeterPoint(rect: card, radius: cornerR, t: t)
            if pn.cornerness < 0.25 && (i % 2 != 0) { continue }
            let twinkle = 0.30 + 0.70 * pow(0.5 + 0.5 * sin(elapsed * (1.2 + CGFloat(i % 5) * 0.35) + CGFloat(i) * 2.1), 2.4)
            let a = (isDark ? 0.72 : 0.56) * twinkle * strength
            let offset = CGFloat((i % 3) - 1) * 2.0
            let pt = CGPoint(x: pn.point.x + pn.normal.dx * offset, y: pn.point.y + pn.normal.dy * offset)

            if i % 4 == 0 {
                drawFourPointStarGlint(in: ctx, at: pt, radius: (3.0 + pn.cornerness * 2.2) * strength, rotation: CGFloat(i) * 0.4, rgb: brightRGB, alpha: a)
            } else {
                let r = 0.9 + CGFloat(i % 3) * 0.42
                ctx.setFillColor(red: silverRGB.0, green: silverRGB.1, blue: silverRGB.2, alpha: a)
                ctx.fillEllipse(in: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2))
            }
        }

        ctx.restoreGState()
    }

    private func drawFourPointStarGlint(
        in ctx: CGContext,
        at pt: CGPoint,
        radius r: CGFloat,
        rotation: CGFloat,
        rgb: (CGFloat, CGFloat, CGFloat),
        alpha: CGFloat
    ) {
        guard r > 0.5 && alpha > 0.015 else { return }
        ctx.saveGState()
        ctx.translateBy(x: pt.x, y: pt.y)
        ctx.rotate(by: rotation)
        let inner = r * 0.17
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: r))
        path.addLine(to: CGPoint(x: inner, y: inner))
        path.addLine(to: CGPoint(x: r, y: 0))
        path.addLine(to: CGPoint(x: inner, y: -inner))
        path.addLine(to: CGPoint(x: 0, y: -r))
        path.addLine(to: CGPoint(x: -inner, y: -inner))
        path.addLine(to: CGPoint(x: -r, y: 0))
        path.addLine(to: CGPoint(x: -inner, y: inner))
        path.closeSubpath()
        ctx.setFillColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: alpha)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.restoreGState()
    }

    // MARK: - Airborne Particle Renderers

    private func drawAtmosphereMist(in ctx: CGContext, zone: CGRect, isDark: Bool, masterOpacity: CGFloat) {
        let glowStrength = CGFloat(config.frostGlow) * masterOpacity
        let colorSpace = rgbColorSpace

        let baseColor: (CGFloat, CGFloat, CGFloat, CGFloat)
        switch config.preset {
        case "frost":
            baseColor = isDark ? (0.78, 0.89, 1.0, 0.11) : (0.45, 0.67, 0.96, 0.09)
        case "sakura":
            baseColor = isDark ? (0.98, 0.78, 0.86, 0.09) : (0.92, 0.62, 0.75, 0.08)
        case "firefly":
            baseColor = isDark ? (0.99, 0.84, 0.48, 0.09) : (0.90, 0.69, 0.28, 0.07)
        default:
            baseColor = isDark ? (0.76, 0.82, 0.96, 0.08) : (0.50, 0.58, 0.75, 0.07)
        }

        let colors = [
            CGColor(colorSpace: colorSpace, components: [baseColor.0, baseColor.1, baseColor.2, baseColor.3 * glowStrength])!,
            CGColor(colorSpace: colorSpace, components: [baseColor.0, baseColor.1, baseColor.2, baseColor.3 * glowStrength * 0.30])!,
            CGColor(colorSpace: colorSpace, components: [baseColor.0, baseColor.1, baseColor.2, 0.0])!,
        ] as CFArray
        let locations: [CGFloat] = [0.0, 0.45, 1.0]
        guard let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations) else { return }

        ctx.saveGState()
        let centerX = zone.midX
        let centerY = zone.maxY
        let rx = zone.width * 0.46
        let ry = min(32, max(16, zone.height * 0.42))
        ctx.translateBy(x: centerX, y: centerY)
        ctx.scaleBy(x: 1.0, y: ry / max(rx, 1.0))
        ctx.drawRadialGradient(
            gradient,
            startCenter: .zero, startRadius: 0,
            endCenter: .zero, endRadius: rx,
            options: []
        )
        ctx.restoreGState()
    }

    private func drawFrostParticle(in ctx: CGContext, p: Particle, alpha: CGFloat, isDark: Bool) {
        let colorSpace = rgbColorSpace

        if p.variant == 2 {
            ctx.saveGState()
            ctx.translateBy(x: p.x, y: p.y)
            ctx.rotate(by: p.rotation)
            let strokeColor = isDark
                ? CGColor(colorSpace: colorSpace, components: [0.92, 0.96, 1.0, alpha * 0.88])!
                : CGColor(colorSpace: colorSpace, components: [0.46, 0.64, 0.88, alpha * 0.78])!
            ctx.setStrokeColor(strokeColor)
            ctx.setLineWidth(0.65)
            ctx.setLineCap(.round)
            let arm = p.size
            for k in 0..<6 {
                let angle = CGFloat(k) * (.pi / 3.0)
                let ex = cos(angle) * arm
                let ey = sin(angle) * arm
                ctx.move(to: .zero)
                ctx.addLine(to: CGPoint(x: ex, y: ey))
                let bx = cos(angle) * arm * 0.58
                let by = sin(angle) * arm * 0.58
                let branchLen = arm * 0.28
                ctx.move(to: CGPoint(x: bx, y: by))
                ctx.addLine(to: CGPoint(x: bx + cos(angle + 0.62) * branchLen, y: by + sin(angle + 0.62) * branchLen))
                ctx.move(to: CGPoint(x: bx, y: by))
                ctx.addLine(to: CGPoint(x: bx + cos(angle - 0.62) * branchLen, y: by + sin(angle - 0.62) * branchLen))
            }
            ctx.strokePath()
            ctx.restoreGState()
            return
        }

        let haloR = p.size * (p.variant == 1 ? 2.0 : 1.4)
        let core = isDark
            ? [CGFloat(0.95), 0.98, 1.0, alpha]
            : [CGFloat(0.55), 0.72, 0.94, alpha * 0.85]
        let edge = isDark
            ? [CGFloat(0.76), 0.88, 1.0, 0.0]
            : [CGFloat(0.55), 0.72, 0.94, 0.0]
        if let grad = CGGradient(
            colorsSpace: colorSpace,
            colors: [
                CGColor(colorSpace: colorSpace, components: core)!,
                CGColor(colorSpace: colorSpace, components: edge)!,
            ] as CFArray,
            locations: [0.22, 1.0]
        ) {
            ctx.drawRadialGradient(
                grad,
                startCenter: CGPoint(x: p.x, y: p.y), startRadius: 0,
                endCenter: CGPoint(x: p.x, y: p.y), endRadius: haloR,
                options: []
            )
        }
    }

    private func drawSakuraPetal(in ctx: CGContext, p: Particle, alpha: CGFloat, isDark: Bool) {
        let scaleX = 0.34 + 0.66 * abs(cos(p.tumble))
        ctx.saveGState()
        ctx.translateBy(x: p.x, y: p.y)
        ctx.rotate(by: p.rotation)
        ctx.scaleBy(x: scaleX, y: 1.0)

        let rgb: (CGFloat, CGFloat, CGFloat)
        switch p.variant {
        case 0: rgb = isDark ? (0.99, 0.83, 0.89) : (0.93, 0.65, 0.76)
        case 1: rgb = isDark ? (1.0, 0.93, 0.96) : (0.96, 0.76, 0.84)
        default: rgb = isDark ? (0.96, 0.72, 0.82) : (0.87, 0.55, 0.68)
        }

        ctx.setFillColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: alpha)
        ctx.addPath(sakuraPetalPath(size: p.size))
        ctx.fillPath()
        ctx.restoreGState()
    }

    private func drawFirefly(in ctx: CGContext, p: Particle, alpha: CGFloat) {
        let pulse = 0.28 + 0.72 * pow(0.5 + 0.5 * sin(elapsed * p.tumbleSpeed + p.tumble), 1.6)
        let effectiveAlpha = alpha * pulse
        if effectiveAlpha <= 0.015 { return }
        drawFireflyGlow(in: ctx, at: CGPoint(x: p.x, y: p.y), size: p.size, alpha: effectiveAlpha, warm: p.variant == 0)
    }

    private func drawStardust(in ctx: CGContext, p: Particle, alpha: CGFloat, isDark: Bool) {
        let twinkle = 0.42 + 0.58 * pow(0.5 + 0.5 * sin(elapsed * p.tumbleSpeed + p.tumble), 2.2)
        let a = alpha * twinkle
        if a <= 0.015 { return }

        let rgb: (CGFloat, CGFloat, CGFloat)
        if isDark {
            rgb = p.variant == 1 ? (0.82, 0.89, 1.0) : (0.94, 0.96, 1.0)
        } else {
            rgb = p.variant == 1 ? (0.38, 0.50, 0.72) : (0.45, 0.52, 0.65)
        }

        if p.variant == 2 {
            drawFourPointStarGlint(in: ctx, at: CGPoint(x: p.x, y: p.y), radius: p.size, rotation: p.rotation, rgb: rgb, alpha: a)
            return
        }

        ctx.setFillColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: a)
        ctx.fillEllipse(in: CGRect(x: p.x - p.size, y: p.y - p.size, width: p.size * 2, height: p.size * 2))
    }
}
