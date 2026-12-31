import Foundation
import simd

struct Slice {
    let first, count, slot: Int
}
struct Layout {
    let indexOffset: Int
    let center, extent: V3
    let parts: [Slice]
    init(_ data: Data) throws {
        try require(data.count >= 64 && data.prefix(4) == Data("GDM1".utf8), "Header GDM1 bị thiếu hoặc sai")
        let parsed = try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> (Int,V3,V3,[Slice]) in
            func u(_ off: Int) -> Int { Int(raw.loadUnaligned(fromByteOffset: off, as: UInt32.self)) }
            func f(_ off: Int) -> Float { Float(bitPattern: UInt32(u(off))) }
            func vec(_ off: Int) -> V3 { V3(f(off),f(off+4),f(off+8)) }
            let v = u(8), i = u(12), s = u(16), idx = 64 + 32*v, spans = idx + 4*i
            try require(u(4) == 1 && v > 0 && i > 0 && s > 0 && s <= i/3 && s <= 65536
                && u(20) == 32 && u(24) == 64 && u(28) == idx && u(32) == spans
                && u(36) == data.count && spans + 12*s == data.count, "Sai kích thước GDM1")
            var lo = vec(64), hi = lo
            for off in stride(from: 64, to: idx, by: 32) {
                let p = vec(off)
                try require(simd_length_squared(p).isFinite && simd_length_squared(vec(off+12)).isFinite
                    && f(off+24).isFinite && f(off+28).isFinite, "Đỉnh không hữu hạn")
                lo = simd_min(lo,p)
                hi = simd_max(hi,p)
            }
            try require(lo == vec(40) && hi == vec(52), "Sai giới hạn mesh")
            for off in stride(from: idx, to: spans, by: 4) {
                try require(u(off) < v, "Chỉ số đỉnh vượt giới hạn")
            }
            var next = 0, parts = [Slice]()
            for off in stride(from: spans, to: data.count, by: 12) {
                let n = u(off+4)
                try require(u(off) == next && n > 0 && n % 3 == 0 && next+n <= i, "Dải tam giác bị lỗi")
                parts.append(Slice(first: next, count: n, slot: u(off+8)))
                next += n
            }
            try require(next == i, "Dải tam giác bị thiếu")
            return (idx,(lo+hi)*0.5,(hi-lo)*0.5,parts)
        }
        (indexOffset,center,extent,parts) = parsed
    }
}

func projection(aspect: Float, near: Float, far: Float) -> Matrix {
    let y: Float = 1 / tan(.pi/6)
    let z = far/(far-near)
    return Matrix(columns: (V4(y/aspect,0,0,0),V4(0,y,0,0),V4(0,0,z,1),V4(0,0,-near*z,0)))
}

// Homogeneous Metal clip planes. Extents are in local space, including reflected transforms.
func visible(_ m: Matrix, _ center: V3, _ extent: V3) -> Bool {
    let (x,y,z,w) = m.transpose.columns
    func inside(_ p: V4) -> Bool {
        simd_dot(p,V4(center,1)) + simd_dot(simd_abs(p),V4(extent,0)) >= 0
    }
    return inside(w+x) && inside(w-x) && inside(w+y) && inside(w-y) && inside(z) && inside(w-z)
}
