import Foundation
import simd

@main
struct Checks {
    static func reject(_ operation: () throws -> Void) {
        do { try operation(); fatalError("Unexpected acceptance") } catch { print("Rejected", error.localizedDescription) }
    }
    static func main() throws {
        let digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        precondition(hash(Data("abc".utf8)) == digest)
        let object = "objects/\(digest).mesh"
        try checkObject(object, digest)
        for path in [object + "/..", "../" + object, object + "\n", "objects/\(digest).dll", "objects/a.mesh"] {
            reject { try checkObject(path, digest) }
        }
        reject { try checkObject(object, String(repeating: "0", count: 64)) }
        reject { _ = try Layout(Data()) }
        var header = Data("GDM1".utf8)
        header.append(contentsOf: [1, 0, 0, 0])
        header.append(Data(repeating: 255, count: 56))
        reject { _ = try Layout(header) }
        let proj = projection(aspect: 1, near: 0.05, far: 500)
        let front = proj * SIMD4<Float>(0,0,0.05,1)
        let back = proj * SIMD4<Float>(0,0,500,1)
        precondition(abs(front.z) < 0.00001 && abs(back.z/back.w-1) < 0.00001)
        precondition(visible(proj, SIMD3<Float>(0,0,2), SIMD3<Float>(repeating: 0.01)))
        precondition(!visible(proj, SIMD3<Float>(0,0,-2), SIMD3<Float>(repeating: 0.01)))
        precondition(!visible(proj, SIMD3<Float>(50,0,1), SIMD3<Float>(repeating: 1)))
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: tmp) }
        reject { _ = try Package.read(tmp) }
        let file = tmp.appendingPathComponent("manifest.json")
        try Data("{}".utf8).write(to: file)
        reject { _ = try Package.read(tmp) }
        try FileManager.default.createSymbolicLink(at: tmp.appendingPathComponent("link"), withDestinationURL: file)
        reject { _ = try inventory(tmp) }
        print("PASS integrity, path confinement, malformed headers, projection, culling, missing files and symlinks")
    }
}
