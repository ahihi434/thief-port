import MetalKit
import simd

private struct Matrices { var mvp, normal: Matrix }
private struct Paint { let color, uv: V4 }
private struct Mesh { let buffer: MTLBuffer; let layout: Layout }
private struct Part { let slice: Slice; let paint: Paint; let texture: MTLTexture? }
private struct Draw { let model, normal: Matrix; let mesh: Mesh; let parts: [Part] }

final class Renderer: NSObject, MTKViewDelegate {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let plain, mapped: MTLRenderPipelineState
    private let depth: MTLDepthStencilState
    private var draws = [Draw]()
    private var position: V3
    private var yaw, pitch: Float
    private var last = CACurrentMediaTime()
    var movement = SIMD2<Float>.zero
    var onError: ((String) -> Void)?

    init(_ package: Package, _ item: Item) throws {
        let scene = try package.scene(item)
        let world = try scene.world()
        let camera = try scene.camera(world)
        let eye = camera.columns.3, z = camera.columns.2
        position = V3(eye.x,eye.y,eye.z)
        let axis = simd_normalize(V3(z.x,z.y,z.z))
        yaw = atan2(axis.x,axis.z)
        pitch = asin(max(-1,min(1,axis.y)))
        guard let gpu = MTLCreateSystemDefaultDevice(), let q = gpu.makeCommandQueue(),
              let lib = gpu.makeDefaultLibrary() else { throw Fault("Không khởi tạo được Metal") }
        device = gpu
        queue = q
        let ds = MTLDepthStencilDescriptor()
        ds.depthCompareFunction = .less
        ds.isDepthWriteEnabled = true
        guard let state = gpu.makeDepthStencilState(descriptor: ds) else { throw Fault("Thiếu depth buffer") }
        depth = state
        func pipeline(_ name: String) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: "transformVertex")
            d.fragmentFunction = lib.makeFunction(name: name)
            d.colorAttachments[0].pixelFormat = .bgra8Unorm_srgb
            d.depthAttachmentPixelFormat = .depth32Float
            return try gpu.makeRenderPipelineState(descriptor: d)
        }
        plain = try pipeline("solid")
        mapped = try pipeline("textured")
        super.init()
        let assets = Dictionary(uniqueKeysWithValues: scene.assets.map { ($0.id,$0.path) })
        let materials = Dictionary(uniqueKeysWithValues: scene.materials.map { ($0.id,$0) })
        var meshes = [String:Mesh](), textures = [String:MTLTexture]()
        let loader = MTKTextureLoader(device: gpu)
        let budget = min(768 * 1024 * 1024, Int(ProcessInfo.processInfo.physicalMemory / 5))
        var allocated = 0
        func mesh(_ id: String) throws -> Mesh {
            guard let path = assets[id] else { throw Fault("Thiếu mesh • \(id)") }
            if let cached = meshes[path] { return cached }
            let bytes = try Data(contentsOf: package.root.appendingPathComponent(path), options: .mappedIfSafe)
            let layout = try Layout(bytes)
            allocated += bytes.count
            try require(allocated <= budget, "Vượt bộ nhớ cho mesh • \(id)")
            let buffer: MTLBuffer? = bytes.withUnsafeBytes { (ptr: UnsafeRawBufferPointer) in
                guard let base = ptr.baseAddress else { return nil }
                return gpu.makeBuffer(bytes: base, length: ptr.count, options: .storageModeShared)
            }
            guard let b = buffer else { throw Fault("Không tạo được buffer • \(id)") }
            let result = Mesh(buffer: b, layout: layout)
            meshes[path] = result
            return result
        }
        func texture(_ id: String) throws -> MTLTexture {
            guard let path = assets[id] else { throw Fault("Thiếu texture • \(id)") }
            if let cached = textures[path] { return cached }
            do {
                let image = try loader.newTexture(URL: package.root.appendingPathComponent(path),
                                                 options: [.SRGB:true, .generateMipmaps:true])
                allocated += image.allocatedSize
                try require(image.textureType == .type2D && allocated <= budget, "Sai loại texture hoặc vượt ngân sách GPU")
                textures[path] = image
                return image
            } catch { throw Fault("\(path) • \(error.localizedDescription)") }
        }
        for surface in scene.renderers where surface.enabled {
            guard let pose = world[surface.node], pose.active else { continue }
            try autoreleasepool {
                let geometry = try mesh(surface.mesh)
                var parts = [Part]()
                for slice in geometry.layout.parts {
                    guard surface.materials.indices.contains(slice.slot),
                          let m = materials[surface.materials[slice.slot]] else {
                        throw Fault("Thiếu slot \(slice.slot) • \(surface.id)")
                    }
                    let uv = V4(m.uvScale.x,m.uvScale.y,m.uvOffset.x,m.uvOffset.y)
                    parts.append(Part(slice: slice, paint: Paint(color: m.rgba, uv: uv),
                                      texture: try m.diffuse.map(texture)))
                }
                draws.append(Draw(model: pose.matrix, normal: pose.matrix.inverse.transpose, mesh: geometry, parts: parts))
            }
        }
        try require(!draws.isEmpty, "Cảnh không có hình học hiển thị")
    }

    func look(_ delta: CGPoint) {
        yaw += Float(delta.x) * 0.005
        pitch = max(-1.54,min(1.54,pitch - Float(delta.y)*0.005))
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { last = CACurrentMediaTime() }

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = Float(min(now-last,0.05))
        last = now
        let size = view.drawableSize
        guard size.width > 0, size.height > 0, let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable else { return }
        guard let command = queue.makeCommandBuffer(), let enc = command.makeRenderCommandEncoder(descriptor: pass)
        else { onError?("Metal không thể tạo lệnh vẽ"); return }
        let right = V3(cos(yaw),0,-sin(yaw))
        let forward = V3(sin(yaw)*cos(pitch),sin(pitch),cos(yaw)*cos(pitch))
        let up = simd_cross(forward,right)
        position += (right*movement.x + forward*movement.y) * (dt*3)
        let camera = Matrix(columns: (V4(right,0),V4(up,0),V4(forward,0),V4(position,1)))
        let vp = projection(aspect: Float(size.width/size.height),near: 0.05,far: 2000) * camera.inverse
        enc.setDepthStencilState(depth)
        enc.setCullMode(.none)
        for draw in draws {
            let layout = draw.mesh.layout
            let mvp = vp * draw.model
            if !visible(mvp,layout.center,layout.extent) { continue }
            var uniforms = Matrices(mvp: mvp,normal: draw.normal)
            enc.setVertexBuffer(draw.mesh.buffer, offset: 64, index: 0)
            enc.setVertexBytes(&uniforms,length: MemoryLayout<Matrices>.stride,index: 1)
            for part in draw.parts {
                var paint = part.paint
                enc.setRenderPipelineState(part.texture == nil ? plain : mapped)
                enc.setFragmentBytes(&paint,length: MemoryLayout<Paint>.stride,index: 0)
                if let texture = part.texture { enc.setFragmentTexture(texture,index: 0) }
                enc.drawIndexedPrimitives(type: .triangle, indexCount: part.slice.count, indexType: .uint32,
                    indexBuffer: draw.mesh.buffer, indexBufferOffset: layout.indexOffset + part.slice.first * 4)
            }
        }
        enc.endEncoding()
        command.addCompletedHandler { [weak self] result in
            if let issue = result.error?.localizedDescription {
                DispatchQueue.main.async { self?.onError?(issue) }
            }
        }
        command.present(drawable)
        command.commit()
    }
}
