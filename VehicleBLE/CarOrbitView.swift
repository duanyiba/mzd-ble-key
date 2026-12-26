import SwiftUI
import SceneKit
import UIKit
import simd

/// Presentation only: gestures can open a menu, but never perform a vehicle action.
struct CarOrbitView: UIViewRepresentable {
    var resetID: Int
    var onDoor: () -> Void
    var onHandle: (CGPoint?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> CarOrbitSurface {
        let surface = CarOrbitSurface()
        context.coordinator.install(on: surface)
        return surface
    }

    func updateUIView(_ uiView: CarOrbitSurface, context: Context) {
        let coordinator = context.coordinator
        coordinator.onDoor = onDoor
        coordinator.onHandle = onHandle
        if coordinator.resetID != resetID {
            coordinator.resetID = resetID
            coordinator.resetView()
        }
    }

    static func dismantleUIView(_ uiView: CarOrbitSurface, coordinator: Coordinator) {
        coordinator.detached = true
        uiView.onLayout = nil
        uiView.sceneView.scene = nil
        uiView.sceneView.pointOfView = nil
        uiView.gestureRecognizers?.forEach {
            $0.removeTarget(coordinator, action: nil)
            uiView.removeGestureRecognizer($0)
        }
        uiView.accessibilityCustomActions = nil
        coordinator.surface = nil
        coordinator.onDoor = {}
        coordinator.onHandle = { _ in }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        fileprivate weak var surface: CarOrbitSurface?
        fileprivate var detached = false
        fileprivate var resetID: Int
        fileprivate var onDoor: () -> Void
        fileprivate var onHandle: (CGPoint?) -> Void
        private let scene = SCNScene()
        private let camera = SCNNode()
        private let car = SCNNode()
        private let target = SIMD3<Float>(0, 0.82, 0)
        private var yaw: Float = atan2(-0.62, 1)
        private var pitch: Float = atan2(0.21, sqrt(0.62 * 0.62 + 1))
        private var startYaw: Float = 0
        private var startPitch: Float = 0
        private var pan: UIPanGestureRecognizer!
        private var loaded = false
        private var lastMotion: TimeInterval = -.infinity
        private var callbackQueued = false
        private var nextHandle: CGPoint?
        private var lastHandle: CGPoint?
        private var hasReportedHandle = false

        init(_ value: CarOrbitView) {
            resetID = value.resetID
            onDoor = value.onDoor
            onHandle = value.onHandle
            super.init()
        }

        fileprivate func install(on surface: CarOrbitSurface) {
            self.surface = surface
            let view = surface.sceneView
            view.scene = scene
            view.backgroundColor = .clear
            view.isOpaque = false
            view.allowsCameraControl = false
            view.autoenablesDefaultLighting = false
            view.antialiasingMode = .multisampling4X
            view.preferredFramesPerSecond = 60
            view.rendersContinuously = false
            view.isPlaying = false
            scene.background.contents = UIColor.clear
            scene.lightingEnvironment.contents = CarOrbitArtwork.environment
            scene.lightingEnvironment.intensity = 0.85
            camera.camera = SCNCamera()
            camera.camera?.fieldOfView = 32
            camera.camera?.projectionDirection = .vertical
            camera.camera?.zNear = 0.05
            camera.camera?.zFar = 60
            camera.camera?.wantsHDR = true
            camera.camera?.exposureOffset = -0.15
            scene.rootNode.addChildNode(camera)
            scene.rootNode.addChildNode(car)
            view.pointOfView = camera
            addStudioLight(type: .ambient, intensity: 260, position: SIMD3<Float>(0, 4, 0), color: .white)
            addStudioLight(type: .directional, intensity: 1050, position: SIMD3<Float>(-3, 5, 4), color: .white)
            addStudioLight(type: .directional, intensity: 650, position: SIMD3<Float>(3, 3, -4), color: UIColor(red: 0.82, green: 0.9, blue: 1, alpha: 1))
            addStudioLight(type: .directional, intensity: 400, position: SIMD3<Float>(-4, 2, -2), color: UIColor(red: 1, green: 0.91, blue: 0.82, alpha: 1))
            if let geometries = CarOrbitMesh.load() {
                for geometry in geometries {
                    let node = SCNNode(geometry: geometry)
                    node.categoryBitMask = 1
                    car.addChildNode(node)
                }
                loaded = true
                addContactShadow()
            }
            surface.fallback.isHidden = loaded
            view.isHidden = !loaded
            surface.accessibilityIdentifier = "carOrbitView"
            surface.isAccessibilityElement = true
            surface.accessibilityLabel = loaded ? "可旋转的三维车辆" : "车辆外观"
            surface.accessibilityHint = "在车身上拖动旋转，双击回正；点击侧面车门打开菜单"
            surface.accessibilityTraits = [.image, .allowsDirectInteraction]
            surface.accessibilityCustomActions = [
                UIAccessibilityCustomAction(name: "回到初始视角", target: self, selector: #selector(accessibilityReset)),
                UIAccessibilityCustomAction(name: "打开车门菜单", target: self, selector: #selector(accessibilityDoor))
            ]
            pan = UIPanGestureRecognizer(target: self, action: #selector(dragged(_:)))
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
            doubleTap.numberOfTapsRequired = 2
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
            tap.require(toFail: doubleTap)
            tap.require(toFail: pan)
            doubleTap.require(toFail: pan)
            surface.addGestureRecognizer(pan)
            surface.addGestureRecognizer(doubleTap)
            surface.addGestureRecognizer(tap)
            surface.onLayout = { [weak self] in self?.updateCamera() }
            updateCamera()
        }

        private func addStudioLight(type: SCNLight.LightType, intensity: CGFloat,
                                    position: SIMD3<Float>, color: UIColor) {
            let node = SCNNode()
            let light = SCNLight()
            light.type = type
            light.intensity = intensity
            light.color = color
            light.castsShadow = false
            node.light = light
            node.simdPosition = position
            node.look(at: SCNVector3(target.x, target.y, target.z))
            scene.rootNode.addChildNode(node)
        }

        private func addContactShadow() {
            let plane = SCNPlane(width: 4.9, height: 2.15)
            let material = SCNMaterial()
            material.lightingModel = .constant
            material.diffuse.contents = CarOrbitArtwork.shadow
            material.isDoubleSided = true
            material.writesToDepthBuffer = false
            material.blendMode = .alpha
            plane.materials = [material]
            let node = SCNNode(geometry: plane)
            node.eulerAngles.x = -.pi / 2
            node.position.y = 0.006
            node.categoryBitMask = 2
            scene.rootNode.addChildNode(node)
        }

        fileprivate func resetView() {
            yaw = atan2(-0.62, 1)
            pitch = atan2(0.21, sqrt(0.62 * 0.62 + 1))
            updateCamera()
        }

        private var axes: (out: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>) {
            let out = SIMD3<Float>(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
            let right = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), out))
            return (out, right, simd_cross(out, right))
        }

        private func updateCamera() {
            guard !detached, let surface = surface, surface.bounds.width > 1, surface.bounds.height > 1 else { return }
            guard loaded else { reportHandle(nil); return }
            let basis = axes
            let tanV = tan(Float.pi * 32 / 360)
            let tanH = tanV * Float(surface.bounds.width / surface.bounds.height)
            // Fit every corner, including the contact shadow, for this exact yaw,
            // pitch and aspect ratio. This fills a short card without clipping ends.
            var distance: Float = 2
            for x: Float in [-2.48, 2.48] {
                for y: Float in [0, 1.72] {
                    for z: Float in [-1.09, 1.09] {
                        let point = SIMD3<Float>(x, y, z) - target
                        let depth = simd_dot(point, basis.out)
                        distance = max(distance, depth + abs(simd_dot(point, basis.right)) / (tanH * 0.95))
                        distance = max(distance, depth + abs(simd_dot(point, basis.up)) / (tanV * 0.94))
                    }
                }
            }
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0
            SCNTransaction.disableActions = true
            camera.simdPosition = target + basis.out * distance
            camera.look(at: SCNVector3(target.x, target.y, target.z))
            SCNTransaction.commit()
            surface.sceneView.setNeedsDisplay()
            // Analytic projection uses the exact camera basis/FOV above. It gives
            // UIKit points with top-left origin, independent of renderer pixel scale.
            guard abs(cos(yaw)) > 0.27, pitch < 1.05 else { reportHandle(nil); return }
            let side: Float = cos(yaw) >= 0 ? 1 : -1
            let handle = SIMD3<Float>(0.146, 0.99, side * 0.925) - target
            let depth = distance - simd_dot(handle, basis.out)
            guard depth > 0 else { reportHandle(nil); return }
            let point = CGPoint(
                x: surface.bounds.width * CGFloat(0.5 + 0.5 * simd_dot(handle, basis.right) / (depth * tanH)),
                y: surface.bounds.height * CGFloat(0.5 - 0.5 * simd_dot(handle, basis.up) / (depth * tanV)))
            reportHandle(surface.bounds.contains(point) ? point : nil)
        }

        private func reportHandle(_ point: CGPoint?) {
            nextHandle = point
            guard !callbackQueued else { return }
            callbackQueued = true
            DispatchQueue.main.async { [weak self] in
                guard let self = self, !self.detached else { return }
                self.callbackQueued = false
                let point = self.nextHandle
                if self.hasReportedHandle {
                    if point == nil && self.lastHandle == nil { return }
                    if let a = point, let b = self.lastHandle, hypot(a.x - b.x, a.y - b.y) < 0.5 { return }
                }
                self.hasReportedHandle = true
                self.lastHandle = point
                self.onHandle(point)
            }
        }

        private func hit(_ point: CGPoint) -> SCNHitTestResult? {
            guard loaded, let surface = surface else { return nil }
            return surface.sceneView.hitTest(point, options: [
                .categoryBitMask: 1, .backFaceCulling: false,
                .searchMode: SCNHitTestSearchMode.closest.rawValue
            ]).first
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === pan, let surface = surface else { return true }
            let current = pan.location(in: surface)
            let translation = pan.translation(in: surface)
            return hit(CGPoint(x: current.x - translation.x, y: current.y - translation.y)) != nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            gestureRecognizer === pan && otherGestureRecognizer is UIPanGestureRecognizer
                && otherGestureRecognizer.view is UIScrollView
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { false }

        @objc private func dragged(_ recognizer: UIPanGestureRecognizer) {
            guard let surface = surface else { return }
            if recognizer.state == .began { startYaw = yaw; startPitch = pitch }
            if recognizer.state == .began || recognizer.state == .changed {
                let movement = recognizer.translation(in: surface)
                yaw = startYaw - Float(movement.x) * 0.009
                pitch = min(Float.pi * 80 / 180, max(-Float.pi * 5 / 180, startPitch - Float(movement.y) * 0.008))
                lastMotion = ProcessInfo.processInfo.systemUptime
                updateCamera()
            }
            if recognizer.state == .ended || recognizer.state == .cancelled {
                yaw = yaw.truncatingRemainder(dividingBy: Float.pi * 2)
                lastMotion = ProcessInfo.processInfo.systemUptime
            }
        }

        @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, let surface = surface,
                  ProcessInfo.processInfo.systemUptime - lastMotion > 0.18,
                  let result = hit(recognizer.location(in: surface)) else { return }
            let local = car.convertPosition(result.worldCoordinates, from: nil)
            if (-0.94...1.2).contains(local.x), (0.47...1.22).contains(local.y), abs(local.z) > 0.77 { onDoor() }
        }

        @objc private func doubleTapped(_ recognizer: UITapGestureRecognizer) {
            if recognizer.state == .ended { resetView() }
        }
        @objc private func accessibilityReset() -> Bool { resetView(); return true }
        @objc private func accessibilityDoor() -> Bool { onDoor(); return true }
    }
}

final class CarOrbitSurface: UIView {
    fileprivate let sceneView = SCNView(frame: .zero)
    fileprivate let fallback = UIImageView(image: UIImage(named: "SoulRedCX5"))
    fileprivate var onLayout: (() -> Void)?
    private var previousSize = CGSize.zero

    init() {
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = true
        fallback.contentMode = .scaleAspectFit
        fallback.isAccessibilityElement = false
        sceneView.isAccessibilityElement = false
        addSubview(sceneView)
        addSubview(fallback)
    }
    required init?(coder: NSCoder) { nil }
    override func layoutSubviews() {
        super.layoutSubviews()
        sceneView.frame = bounds
        fallback.frame = bounds
        if previousSize != bounds.size { previousSize = bounds.size; onLayout?() }
    }
}

private enum CarOrbitMesh {
    private struct Reader {
        let data: Data
        var offset = 0
        mutating func bytes(_ count: Int) -> Data? {
            guard count >= 0, count <= data.count - offset else { return nil }
            defer { offset += count }
            return data.subdata(in: offset..<(offset + count))
        }
        mutating func u32() -> UInt32? {
            guard data.count - offset >= 4 else { return nil }
            defer { offset += 4 }
            return UInt32(data[offset]) | (UInt32(data[offset + 1]) << 8)
                | (UInt32(data[offset + 2]) << 16) | (UInt32(data[offset + 3]) << 24)
        }
    }

    static func load() -> [SCNGeometry]? {
        guard let url = Bundle.main.url(forResource: "CX5", withExtension: "mesh"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count <= 128 * 1_024 * 1_024 else { return nil }
        var reader = Reader(data: data)
        guard reader.bytes(4) == Data("CX51".utf8), let count = reader.u32(), count > 0, count <= 256 else { return nil }
        var result: [SCNGeometry] = []
        for _ in 0..<Int(count) {
            guard let nameBytes = reader.bytes(16), let n = reader.u32(), let m = reader.u32(),
                  n > 0, n <= 2_000_000, m > 0, m <= 6_000_000, m % 3 == 0,
                  let vertices = reader.bytes(Int(n) * 24), let indices = reader.bytes(Int(m) * 4) else { return nil }
            var vertexCheck = Reader(data: vertices)
            for _ in 0..<(Int(n) * 6) {
                guard let bits = vertexCheck.u32(), Float(bitPattern: bits).isFinite else { return nil }
            }
            var indexCheck = Reader(data: indices)
            for _ in 0..<Int(m) { guard let index = indexCheck.u32(), index < n else { return nil } }
            let name = String(bytes: nameBytes.prefix(while: { $0 != 0 }), encoding: .ascii) ?? "black"
            let positions = SCNGeometrySource(data: vertices, semantic: .vertex, vectorCount: Int(n),
                usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 24)
            let normals = SCNGeometrySource(data: vertices, semantic: .normal, vectorCount: Int(n),
                usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 12, dataStride: 24)
            let element = SCNGeometryElement(data: indices, primitiveType: .triangles, primitiveCount: Int(m) / 3, bytesPerIndex: 4)
            let geometry = SCNGeometry(sources: [positions, normals], elements: [element])
            geometry.materials = [material(name)]
            result.append(geometry)
        }
        return reader.offset == data.count ? result : nil
    }

    private static func material(_ name: String) -> SCNMaterial {
        let material = SCNMaterial()
        material.name = name
        material.lightingModel = .blinn
        material.isDoubleSided = true
        material.specular.contents = UIColor(white: 0.7, alpha: 1)
        material.shininess = 80
        material.reflective.contents = CarOrbitArtwork.environment
        material.reflective.intensity = 0.14
        material.fresnelExponent = 1.8
        let color: UIColor
        switch name {
        case "red":
            color = UIColor(red: 0.72, green: 0.016, blue: 0.035, alpha: 1)
            material.specular.contents = UIColor(white: 0.95, alpha: 1)
            material.shininess = 160
            material.reflective.intensity = 0.28
        case "glass":
            color = UIColor(red: 0.065, green: 0.1, blue: 0.135, alpha: 1)
            material.shininess = 180
            material.reflective.intensity = 0.65
        case "chrome", "rim":
            color = UIColor(white: name == "chrome" ? 0.72 : 0.48, alpha: 1)
            material.reflective.intensity = 0.8
            material.shininess = 150
        case "tire":
            color = UIColor(white: 0.035, alpha: 1)
            material.specular.contents = UIColor(white: 0.12, alpha: 1)
            material.reflective.intensity = 0
            material.shininess = 10
        case "trim", "black", "line": color = UIColor(white: name == "line" ? 0.025 : 0.055, alpha: 1)
        case "brake": color = UIColor(white: 0.25, alpha: 1)
        case "white", "plate": color = UIColor(white: 0.88, alpha: 1)
        case "lamp": color = UIColor(red: 0.88, green: 0.94, blue: 1, alpha: 1)
        case "tail": color = UIColor(red: 0.6, green: 0.006, blue: 0.015, alpha: 1)
        case "marker": color = UIColor(red: 1, green: 0.4, blue: 0.025, alpha: 1)
        default: color = UIColor(white: 0.12, alpha: 1)
        }
        material.diffuse.contents = color
        return material
    }
}

private enum CarOrbitArtwork {
    static let environment: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 1024, height: 512), format: format).image { context in
            let colors = [UIColor(white: 0.19, alpha: 1).cgColor, UIColor(white: 0.82, alpha: 1).cgColor,
                          UIColor.white.cgColor, UIColor(white: 0.24, alpha: 1).cgColor,
                          UIColor(white: 0.055, alpha: 1).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                                         locations: [0, 0.3, 0.42, 0.57, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 512), options: [])
            }
            context.cgContext.setFillColor(UIColor(white: 1, alpha: 0.85).cgColor)
            context.cgContext.fill(CGRect(x: 140, y: 86, width: 76, height: 216))
            context.cgContext.setFillColor(UIColor(white: 1, alpha: 0.6).cgColor)
            context.cgContext.fill(CGRect(x: 682, y: 105, width: 158, height: 38))
        }
    }()

    static let shadow: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 512, height: 256), format: format).image { context in
            let colors = [UIColor.black.withAlphaComponent(0.27).cgColor,
                          UIColor.black.withAlphaComponent(0.16).cgColor, UIColor.clear.cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                                            locations: [0, 0.5, 1]) else { return }
            context.cgContext.translateBy(x: 256, y: 128)
            context.cgContext.scaleBy(x: 2, y: 1)
            context.cgContext.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0,
                                                 endCenter: .zero, endRadius: 128, options: [])
        }
    }()
}
