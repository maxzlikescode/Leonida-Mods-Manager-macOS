import AppKit
import SceneKit
import SwiftUI

/// Interactive SceneKit view hosting the genuine Blender-authored 100% Mac
/// mechanical keyboard (`Resources/keyboard/mac_keyboard_100.usdz`).
/// - Every physical key (`key_<id>`) is independently clickable and hoverable.
/// - Clicks physically depress the sculpted 3D keycap and play a varied click
///   sample sliced from the user's audio recording.
/// - Neutral / Green / Red usage tints are applied directly to the 3D keycap
///   materials (never as a flat overlay).
struct Keyboard3DView: NSViewRepresentable {
    let usageMap: [String: KeyUsageState]
    let selectedKeyId: String?
    let onSelectKey: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSelectKey: onSelectKey)
    }

    func makeNSView(context: Context) -> InteractiveKeyboardSCNView {
        let view = InteractiveKeyboardSCNView()
        view.backgroundColor = .clear
        view.allowsCameraControl = false
        view.antialiasingMode = .multisampling4X
        view.autoenablesDefaultLighting = false
        view.rendersContinuously = false
        view.isJitteringEnabled = false

        let scene = SCNScene()
        let root = SCNNode()
        root.name = "keyboard_root"
        if let url = Bundle.main.url(forResource: "mac_keyboard_100", withExtension: "usdz", subdirectory: "keyboard"),
           let loaded = try? SCNScene(url: url, options: [.checkConsistency: false]) {
            for child in loaded.rootNode.childNodes {
                root.addChildNode(child.clone())
            }
            scene.rootNode.addChildNode(root)
            context.coordinator.indexKeyNodes(in: root)
        } else {
            let text = SCNText(string: "mac_keyboard_100.usdz not found", extrusionDepth: 0.002)
            text.font = NSFont.systemFont(ofSize: 0.02, weight: .semibold)
            let node = SCNNode(geometry: text)
            node.position = SCNVector3(-0.18, 0, 0)
            root.addChildNode(node)
            scene.rootNode.addChildNode(root)
        }

        // Studio three-point lighting with raking key light to carve 3D keycap depth and soft shadows
        let keyLightNode = SCNNode()
        let keyLight = SCNLight()
        keyLight.type = .directional
        keyLight.intensity = 1280
        keyLight.color = NSColor(srgbRed: 1.0, green: 0.99, blue: 0.97, alpha: 1.0)
        keyLight.castsShadow = true
        keyLight.shadowMode = .deferred
        keyLight.shadowRadius = 4
        keyLight.shadowSampleCount = 8
        keyLight.shadowColor = NSColor(white: 0, alpha: 0.48)
        keyLightNode.light = keyLight
        keyLightNode.eulerAngles = SCNVector3(-Float.pi * 0.30, Float.pi * 0.18, 0)
        scene.rootNode.addChildNode(keyLightNode)

        let rimNode = SCNNode()
        let rim = SCNLight()
        rim.type = .directional
        rim.intensity = 420
        rim.color = NSColor(srgbRed: 0.76, green: 0.87, blue: 1.0, alpha: 1.0)
        rimNode.light = rim
        rimNode.eulerAngles = SCNVector3(-Float.pi * 0.14, -Float.pi * 0.75, 0)
        scene.rootNode.addChildNode(rimNode)

        let fillNode = SCNNode()
        let fill = SCNLight()
        fill.type = .directional
        fill.intensity = 340
        fill.color = NSColor(srgbRed: 0.90, green: 0.94, blue: 1.0, alpha: 1.0)
        fillNode.light = fill
        fillNode.eulerAngles = SCNVector3(-Float.pi * 0.42, -Float.pi * 0.25, 0)
        scene.rootNode.addChildNode(fillNode)

        let ambientNode = SCNNode()
        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = 380
        ambient.color = NSColor(white: 0.90, alpha: 1.0)
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)

        // Compute exact union bounding box across all descendant meshes so NO key or bezel is ever clipped!
        let (bbMin, bbMax) = Self.worldBoundingBox(of: root)
        let cx = (bbMin.x + bbMax.x) * 0.5
        let cy = (bbMin.y + bbMax.y) * 0.5
        let cz = (bbMin.z + bbMax.z) * 0.5
        let halfW = max(0.05, Double(bbMax.x - bbMin.x) * 0.5)
        let halfH = max(0.05, Double(bbMax.y - bbMin.y) * 0.5)

        // Straight top-down 3D perspective camera (zero slant, real side-wall depth via perspective!)
        let camNode = SCNNode()
        let cam = SCNCamera()
        cam.usesOrthographicProjection = false
        cam.fieldOfView = 34
        cam.zNear = 0.05
        cam.zFar = 5.0
        camNode.camera = cam
        scene.rootNode.addChildNode(camNode)
        view.pointOfView = camNode
        view.cameraNode = camNode
        view.keyboardCenter = SCNVector3(cx, cy, cz)
        view.keyboardHalfW = halfW
        view.keyboardHalfH = halfH
        view.scene = scene

        view.coordinator = context.coordinator
        context.coordinator.sceneView = view
        context.coordinator.applyMaterials(usageMap: usageMap, selectedKeyId: selectedKeyId, hoveredKeyId: nil)
        view.fitKeyboardToBounds()
        return view
    }

    /// Walks all descendant geometry nodes and computes their combined bounding box in `root` space.
    private static func worldBoundingBox(of root: SCNNode) -> (SCNVector3, SCNVector3) {
        var minX = CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var minZ = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        var maxZ = -CGFloat.greatestFiniteMagnitude
        var found = false

        root.enumerateChildNodes { node, _ in
            guard node.geometry != nil else { return }
            let (lMin, lMax) = node.boundingBox
            let corners: [SCNVector3] = [
                SCNVector3(lMin.x, lMin.y, lMin.z),
                SCNVector3(lMax.x, lMin.y, lMin.z),
                SCNVector3(lMin.x, lMax.y, lMin.z),
                SCNVector3(lMax.x, lMax.y, lMin.z),
                SCNVector3(lMin.x, lMin.y, lMax.z),
                SCNVector3(lMax.x, lMin.y, lMax.z),
                SCNVector3(lMin.x, lMax.y, lMax.z),
                SCNVector3(lMax.x, lMax.y, lMax.z),
            ]
            for c in corners {
                let w = node.convertPosition(c, to: root)
                minX = min(minX, w.x); minY = min(minY, w.y); minZ = min(minZ, w.z)
                maxX = max(maxX, w.x); maxY = max(maxY, w.y); maxZ = max(maxZ, w.z)
                found = true
            }
        }
        guard found else {
            return (SCNVector3(-0.24, -0.075, -0.01), SCNVector3(0.24, 0.075, 0.03))
        }
        return (SCNVector3(minX, minY, minZ), SCNVector3(maxX, maxY, maxZ))
    }

    func updateNSView(_ nsView: InteractiveKeyboardSCNView, context: Context) {
        context.coordinator.onSelectKey = onSelectKey
        context.coordinator.applyMaterials(
            usageMap: usageMap,
            selectedKeyId: selectedKeyId,
            hoveredKeyId: context.coordinator.hoveredKeyId
        )
    }

    final class Coordinator {
        var onSelectKey: (String) -> Void
        weak var sceneView: SCNView?
        var keyNodes: [String: (node: SCNNode, restZ: CGFloat, materials: [SCNMaterial], baseMultiply: [Any?])] = [:]
        var hoveredKeyId: String?
        private var lastUsage: [String: KeyUsageState] = [:]
        private var lastSelected: String?

        init(onSelectKey: @escaping (String) -> Void) {
            self.onSelectKey = onSelectKey
        }

        func indexKeyNodes(in root: SCNNode) {
            keyNodes.removeAll()
            root.enumerateChildNodes { node, _ in
                guard let name = node.name else { return }

                // Crisp dark-neon underglow on the recessed switch plate between keycaps
                if name == "switch_plate" || name == "PlateMesh" {
                    var targetNodes: [SCNNode] = []
                    if node.geometry != nil { targetNodes.append(node) }
                    node.enumerateChildNodes { child, _ in
                        if child.geometry != nil { targetNodes.append(child) }
                    }
                    for target in targetNodes {
                        guard let geo = target.geometry else { continue }
                        let mats = geo.materials.map { $0.copy() as! SCNMaterial }
                        for m in mats {
                            m.diffuse.contents = NSColor(srgbRed: 0.02, green: 0.05, blue: 0.12, alpha: 1.0)
                            m.metalness.contents = 0.25
                            m.roughness.contents = 0.35
                            m.emission.contents = NSColor(srgbRed: 0.08, green: 0.62, blue: 1.0, alpha: 1.0)
                            m.emission.intensity = 1.45
                        }
                        geo.materials = mats
                    }
                    return
                }

                guard name.hasPrefix("key_") else { return }
                let kid = String(name.dropFirst(4))

                // Blender USDZ places geometry on child node `MeshKey_<id>` under transform node `key_<id>`.
                var meshMaterials: [SCNMaterial] = []
                func collectMaterials(from n: SCNNode) {
                    if let geo = n.geometry {
                        let cloned = geo.materials.map { $0.copy() as! SCNMaterial }
                        geo.materials = cloned
                        meshMaterials.append(contentsOf: cloned)
                    }
                    for child in n.childNodes {
                        collectMaterials(from: child)
                    }
                }
                collectMaterials(from: node)
                guard !meshMaterials.isEmpty else { return }
                let base = meshMaterials.map { $0.multiply.contents }
                keyNodes[kid] = (node: node, restZ: CGFloat(node.position.z), materials: meshMaterials, baseMultiply: base)
            }
        }

        func keyId(for hitNode: SCNNode?) -> String? {
            var cur = hitNode
            while let n = cur {
                if let name = n.name, name.hasPrefix("key_") {
                    return String(name.dropFirst(4))
                }
                cur = n.parent
            }
            return nil
        }

        func handleHover(keyId: String?) {
            guard hoveredKeyId != keyId else { return }
            hoveredKeyId = keyId
            applyMaterials(usageMap: lastUsage, selectedKeyId: lastSelected, hoveredKeyId: keyId)
        }

        func handleClick(keyId: String) {
            // Play crisp varied mechanical click from sliced user recording
            Task { @MainActor in
                KeyboardAudioPlayer.shared.playClick()
            }
            animatePress(keyId: keyId)
            onSelectKey(keyId)
        }

        private func animatePress(keyId: String) {
            guard let entry = keyNodes[keyId] else { return }
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let node = entry.node
            let restZ = entry.restZ
            if reduceMotion {
                return
            }
            node.removeAction(forKey: "keypress")
            let down = SCNAction.move(to: SCNVector3(node.position.x, node.position.y, restZ - 0.0042), duration: 0.045)
            down.timingMode = .easeIn
            let up = SCNAction.move(to: SCNVector3(node.position.x, node.position.y, restZ), duration: 0.12)
            up.timingMode = .easeOut
            node.runAction(SCNAction.sequence([down, up]), forKey: "keypress")
        }

        func applyMaterials(usageMap: [String: KeyUsageState], selectedKeyId: String?, hoveredKeyId: String?) {
            lastUsage = usageMap
            lastSelected = selectedKeyId
            let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

            SCNTransaction.begin()
            SCNTransaction.animationDuration = reduceMotion ? 0.0 : 0.14
            for (kid, entry) in keyNodes {
                let usage = usageMap[kid] ?? .unused
                let isSelected = (kid == selectedKeyId)
                let isHovered = (kid == hoveredKeyId)

                for (idx, mat) in entry.materials.enumerated() {
                    let baseMul = idx < entry.baseMultiply.count ? entry.baseMultiply[idx] : NSColor.white
                    switch usage {
                    case .unused:
                        mat.multiply.contents = baseMul ?? NSColor.white
                        if isSelected {
                            mat.emission.contents = NSColor(srgbRed: 0.20, green: 0.45, blue: 0.95, alpha: 1.0)
                            mat.emission.intensity = 0.52
                        } else if isHovered {
                            mat.emission.contents = NSColor(white: 0.72, alpha: 1.0)
                            mat.emission.intensity = 0.20
                        } else {
                            mat.emission.contents = NSColor.black
                            mat.emission.intensity = 0.0
                        }
                    case .single:
                        // Green: exactly one unique mod uses this key
                        mat.multiply.contents = NSColor(srgbRed: 0.28, green: 0.96, blue: 0.50, alpha: 1.0)
                        mat.emission.contents = NSColor(srgbRed: 0.10, green: 0.82, blue: 0.34, alpha: 1.0)
                        mat.emission.intensity = isSelected ? 0.85 : (isHovered ? 0.62 : 0.48)
                    case .conflict:
                        // Red: two or more unique mods use this key
                        mat.multiply.contents = NSColor(srgbRed: 1.0, green: 0.34, blue: 0.34, alpha: 1.0)
                        mat.emission.contents = NSColor(srgbRed: 0.94, green: 0.14, blue: 0.16, alpha: 1.0)
                        mat.emission.intensity = isSelected ? 0.90 : (isHovered ? 0.68 : 0.52)
                    }
                }
            }
            SCNTransaction.commit()
            if let sv = sceneView {
                sv.setNeedsDisplay(sv.bounds)
            }
        }
    }
}

final class InteractiveKeyboardSCNView: SCNView {
    weak var coordinator: Keyboard3DView.Coordinator?
    weak var cameraNode: SCNNode?
    var keyboardCenter = SCNVector3(0, 0, 0)
    var keyboardHalfW: Double = 0.24
    var keyboardHalfH: Double = 0.08
    private var trackingArea: NSTrackingArea?

    override func layout() {
        super.layout()
        fitKeyboardToBounds()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        fitKeyboardToBounds()
    }

    func fitKeyboardToBounds() {
        guard let camNode = cameraNode, let cam = camNode.camera, bounds.width > 10, bounds.height > 10 else { return }
        let aspect = Double(bounds.width / bounds.height)
        let vFovRad = Double(cam.fieldOfView) * Double.pi / 180.0
        let tanHalfV = tan(vFovRad * 0.5)
        let tanHalfH = tanHalfV * max(0.25, aspect)

        // Straight top-down perspective: zero slant, real depth from camera perspective + shadows
        let pad = 1.08
        let distForWidth = (keyboardHalfW * pad) / tanHalfH
        let distForHeight = (keyboardHalfH * pad) / tanHalfV
        let dist = max(distForWidth, distForHeight)

        camNode.position = SCNVector3(
            Double(keyboardCenter.x),
            Double(keyboardCenter.y),
            Double(keyboardCenter.z) + dist
        )
        camNode.eulerAngles = SCNVector3(0, 0, 0)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let hits = hitTest(pt, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue])
        let kid = coordinator?.keyId(for: hits.first?.node)
        coordinator?.handleHover(keyId: kid)
        if kid != nil {
            NSCursor.pointingHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        coordinator?.handleHover(keyId: nil)
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let hits = hitTest(pt, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue])
        if let kid = coordinator?.keyId(for: hits.first?.node) {
            coordinator?.handleClick(keyId: kid)
        }
    }
}
