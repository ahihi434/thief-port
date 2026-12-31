import Foundation
import CryptoKit
import simd

struct Fault: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

func require(_ ok: Bool, _ text: @autoclosure () -> String) throws {
    if !ok { throw Fault(text()) }
}
func hex<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
    bytes.map { String(format: "%02x", $0) }.joined()
}
func hash(_ data: Data) -> String { hex(SHA256.hash(data: data)) }
func validHash(_ value: String) -> Bool {
    value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
}
func checkObject(_ path: String, _ digest: String) throws {
    let suffix = (path as NSString).pathExtension
    try require(validHash(digest) && ["mesh","png","ktx","wav","m4a"].contains(suffix)
                && path == "objects/\(digest).\(suffix)", "Đường dẫn hoặc hash không hợp lệ • \(path)")
}

private let fm = FileManager.default
private let maxBytes = 4_294_967_296
private let keys: Set<URLResourceKey> = [.isDirectoryKey,.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]

func inventory(_ root: URL) throws -> [String:Int] {
    var sizes = [String:Int](), total = 0, entries = 0
    func visit(_ url: URL, _ path: String, _ depth: Int) throws {
        entries += 1
        try require(depth <= 3 && entries <= 50000, "Vượt giới hạn thư mục hoặc số tệp")
        let v = try url.resourceValues(forKeys: keys)
        try require(v.isSymbolicLink == false, "Không cho phép liên kết • \(path)")
        if v.isDirectory == true {
            let children = try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys))
            try require(depth == 0 || !children.isEmpty, "Thư mục rỗng • \(path)")
            for child in children {
                let name = child.lastPathComponent
                try require(!name.contains("/") && name != ".." && name != ".", "Tên tệp không hợp lệ")
                try visit(child, path.isEmpty ? name : path + "/" + name, depth + 1)
            }
        } else {
            guard v.isRegularFile == true, let size = v.fileSize, size > 0, size <= 268435456,
                  sizes[path] == nil, size <= maxBytes - total else { throw Fault("Tệp lỗi hoặc quá lớn • \(path)") }
            sizes[path] = size
            total += size
        }
    }
    try visit(root, "", 0)
    return sizes
}

struct Source: Decodable, Hashable { let path, sha256: String }
struct Entry: Decodable { let path, sha256: String; let bytes: Int }
struct Item: Decodable {
    let index: UInt32
    let name, sourceScene, scene: String
    let dependencies: [String]
}
struct Manifest: Decodable {
    let version: Int
    let sourceVersion, sourceBuildSha256: String
    let inputs: [Source]
    let heists: [Item]
    let files: [Entry]
    func validate() throws {
        try require(version == 1 && !heists.isEmpty && !sourceVersion.isEmpty && !inputs.isEmpty, "Cần manifest GameData v1")
        var sha = SHA256(), last = ""
        for input in inputs {
            let name = input.path
            let parts = name.components(separatedBy: "/")
            try require(validHash(input.sha256) && last.utf8.lexicographicallyPrecedes(name.utf8)
                && name.utf8.elementsEqual(name.precomposedStringWithCanonicalMapping.utf8)
                && !parts.contains(where: { ["", ".", ".."].contains($0) })
                && !name.contains("\\") && !name.contains(":")
                && name.rangeOfCharacter(from: .controlCharacters) == nil, "Nguồn không hợp lệ • \(name)")
            last = name
            var length = UInt32(name.utf8.count).littleEndian
            sha.update(data: withUnsafeBytes(of: &length) { Data($0) })
            sha.update(data: Data(name.utf8))
            let chars = Array(input.sha256.utf8)
            let raw = stride(from: 0, to: 64, by: 2).compactMap {
                UInt8(String(decoding: chars[$0...($0+1)], as: UTF8.self), radix: 16)
            }
            sha.update(data: Data(raw))
        }
        try require(hex(sha.finalize()) == sourceBuildSha256, "Sai hash tập đầu vào")
        var listed = Set<String>(), scenes = Set<String>(), objects = Set<String>()
        for item in heists {
            try require(item.scene == "heists/\(item.index)/scene.json" && scenes.insert(item.scene).inserted
                && !item.name.isEmpty && !item.sourceScene.isEmpty
                && Set(item.dependencies).count == item.dependencies.count
                && item.dependencies.allSatisfy { $0.hasPrefix("objects/") }, "Sai mục cảnh • \(item.index)")
            objects.formUnion(item.dependencies)
        }
        for f in files {
            try require(listed.insert(f.path).inserted && validHash(f.sha256) && f.bytes > 0, "Sai mục tệp • \(f.path)")
            if !scenes.contains(f.path) { try checkObject(f.path, f.sha256) }
        }
        try require(listed == scenes.union(objects), "Danh sách tài nguyên không khớp")
    }
}

struct Package {
    let root: URL
    let manifest: Manifest
    static func read(_ root: URL) throws -> Package {
        let sizes = try inventory(root)
        guard let length = sizes["manifest.json"], length <= 8388608 else { throw Fault("Thiếu manifest.json hoặc vượt 8 MiB") }
        let manifest = try decode(Manifest.self, root, "manifest.json")
        try manifest.validate()
        try require(sizes.count == manifest.files.count + 1, "Có tệp thừa hoặc thiếu")
        let package = Package(root: root, manifest: manifest)
        for file in manifest.files {
            try require(sizes[file.path] == file.bytes, "Sai kích thước • \(file.path)")
            let url = root.appendingPathComponent(file.path)
            try autoreleasepool {
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                try require(hash(data) == file.sha256, "Sai SHA-256 • \(file.path)")
                if file.path.hasSuffix(".mesh") { _ = try Layout(data) }
                if file.path.hasSuffix(".json") { try require(data.count <= 33554432, "Cảnh vượt 32 MiB") }
            }
        }
        for item in manifest.heists {
            try autoreleasepool { _ = try package.scene(item) }
        }
        return package
    }

    func scene(_ item: Item) throws -> Scene {
        let s = try decode(Scene.self, root, item.scene)
        try require(s.version == 1 && s.index == item.index && s.sourceScene == item.sourceScene
            && s.sourceBuildSha256 == manifest.sourceBuildSha256 && !s.sources.isEmpty
            && Set(s.sources).isSubset(of: Set(manifest.inputs))
            && Set(s.assets.map(\.path)) == Set(item.dependencies), "Cảnh không khớp manifest • \(item.name)")
        try s.validate()
        return s
    }

    static func install(_ source: URL, at destination: URL) throws -> Package {
        let sizes = try inventory(source)
        let parent = destination.deletingLastPathComponent()
        let free = try parent.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity ?? 0
        try require(sizes["manifest.json"] != nil && sizes.values.reduce(0,+) + 16777216 < free, "Thiếu manifest.json hoặc dung lượng trống")
        let stage = parent.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { if fm.fileExists(atPath: stage.path) { try? fm.removeItem(at: stage) } }
        try fm.copyItem(at: source, to: stage)
        let checked = try read(stage)
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: stage)
        } else {
            try fm.moveItem(at: stage, to: destination)
        }
        return Package(root: destination, manifest: checked.manifest)
    }
}

private func decode<T: Decodable>(_ type: T.Type, _ root: URL, _ path: String) throws -> T {
    do {
        let bytes = try Data(contentsOf: root.appendingPathComponent(path), options: .mappedIfSafe)
        try require(bytes.first != 0xef && String(data: bytes, encoding: .utf8) != nil, "Cần UTF-8")
        return try JSONDecoder().decode(type, from: bytes)
    } catch { throw Fault("\(path) • \(error.localizedDescription)") }
}

typealias V3 = SIMD3<Float>
typealias V4 = SIMD4<Float>
typealias Matrix = simd_float4x4

struct Transform: Decodable {
    let position, scale: V3
    let rotationXYZW: V4
    func matrix() throws -> Matrix {
        try require(abs(simd_length(rotationXYZW)-1) < 0.001 && scale.x != 0 && scale.y != 0 && scale.z != 0, "TRS không hợp lệ")
        var m = Matrix(simd_quatf(vector: simd_normalize(rotationXYZW)))
        m.columns.0 *= scale.x
        m.columns.1 *= scale.y
        m.columns.2 *= scale.z
        m.columns.3 = V4(position,1)
        return m
    }
}
struct Node: Decodable {
    let id, name: String
    let active: Bool
    let layer, sibling: UInt32
    let parent: String?
    let transform: Transform
}
struct Asset: Decodable { let id, path, kind: String }
struct Material: Decodable {
    let id, shader: String
    let diffuse: String?
    let rgba: V4
    let uvScale, uvOffset: SIMD2<Float>
}
struct Surface: Decodable {
    let id, node, mesh: String
    let enabled: Bool
    let materials: [String]
}
struct Binding: Decodable { let id, node: String; let enabled: Bool; let roles: [String] }
struct Collider: Decodable { let id, node: String; let enabled, trigger: Bool }
struct Pose { let matrix: Matrix; let active: Bool }

struct Scene: Decodable {
    let version: Int
    let index: UInt32
    let sourceScene, sourceBuildSha256: String
    let sources: [Source]
    let nodes: [Node]
    let assets: [Asset]
    let materials: [Material]
    let renderers: [Surface]
    let components: [Binding]
    let colliders: [Collider]

    func validate() throws {
        var seen = Set<String>()
        for list in [nodes.map(\.id), assets.map(\.id), materials.map(\.id), renderers.map(\.id),
                     components.map(\.id), colliders.map(\.id)] {
            for id in list {
                let p = id.components(separatedBy: ":")
                guard p.count == 2, let a = Int(p[0]), sources.indices.contains(a),
                      let b = Int64(p[1]), b != 0, id == "\(a):\(b)", seen.insert(id).inserted
                else { throw Fault("ID không hợp lệ hoặc trùng • \(id)") }
            }
        }
        let kinds = Dictionary(uniqueKeysWithValues: assets.map { ($0.id,$0.kind) })
        let ids = Set(materials.map(\.id))
        let allowed = ["mesh":["mesh"],"texture":["png","ktx"],"audio":["wav","m4a"]]
        for a in assets {
            try require(allowed[a.kind]?.contains((a.path as NSString).pathExtension) == true, "Sai loại • \(a.id)")
        }
        for m in materials {
            if let d = m.diffuse { try require(kinds[d] == "texture", "Thiếu texture • \(d)") }
        }
        let poses = try world()
        for r in renderers {
            try require(poses[r.node] != nil && kinds[r.mesh] == "mesh" && !r.materials.isEmpty
                && r.materials.allSatisfy { ids.contains($0) }, "Thiếu node, mesh hoặc vật liệu • \(r.id)")
        }
        for n in components.map(\.node) + colliders.map(\.node) { try require(poses[n] != nil, "Thiếu node • \(n)") }
        try require(renderers.contains { $0.enabled && poses[$0.node]?.active == true }, "Không có bề mặt đang bật")
        _ = try camera(poses)
    }

    func camera(_ poses: [String:Pose]) throws -> Matrix {
        for role in ["camera","spawn"] {
            let candidates = components.filter { $0.enabled && $0.roles.contains(role) && poses[$0.node]?.active == true }
            if candidates.count > 1 { throw Fault("Không xác định được \(role) duy nhất") }
            if let id = candidates.first?.node, let pose = poses[id] { return pose.matrix }
        }
        throw Fault("Cần một camera hoặc điểm bắt đầu đã xác minh")
    }

    func world() throws -> [String:Pose] {
        let byID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id,$0) })
        var poses = [String:Pose](), visiting = Set<String>()
        func resolve(_ id: String, depth: Int) throws -> Pose {
            if let p = poses[id] { return p }
            guard let node = byID[id], depth < 256, visiting.insert(id).inserted else { throw Fault("Lỗi cây node • \(id)") }
            defer { visiting.remove(id) }
            let parent = try node.parent.map { try resolve($0, depth: depth + 1) }
            let m = try (parent?.matrix ?? matrix_identity_float4x4) * node.transform.matrix()
            let det = simd_determinant(m)
            try require(det.isFinite && det != 0 && simd_length(m.columns.3).isFinite, "Transform lỗi • \(id)")
            let pose = Pose(matrix: m, active: node.active && (parent?.active ?? true))
            poses[id] = pose
            return pose
        }
        for n in nodes { _ = try resolve(n.id, depth: 0) }
        return poses
    }
}
