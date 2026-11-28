import CoreVideo
import Foundation
import simd

/// Deterministic random numbers (SplitMix64).
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

func randomRotation(_ rng: inout SeededGenerator) -> simd_double3x3 {
    let q = simd_quatd(ix: Double.random(in: -1...1, using: &rng),
                       iy: Double.random(in: -1...1, using: &rng),
                       iz: Double.random(in: -1...1, using: &rng),
                       r: Double.random(in: -1...1, using: &rng))
    return simd_double3x3(simd_normalize(q))
}

func maxAbsDifference(_ a: simd_double3x3, _ b: simd_double3x3) -> Double {
    var result = 0.0
    for column in 0..<3 {
        for row in 0..<3 {
            result = max(result, abs(a[column][row] - b[column][row]))
        }
    }
    return result
}

func makeBiPlanarBuffer(width: Int, height: Int) -> CVPixelBuffer? {
    var buffer: CVPixelBuffer?
    let attributes: [String: Any] = [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()]
    CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                        attributes as CFDictionary, &buffer)
    return buffer
}

/// Reads one byte of a plane.
func planeByte(_ buffer: CVPixelBuffer, plane: Int, x: Int, y: Int, byteOffset: Int = 0, bytesPerElement: Int = 1) -> UInt8 {
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane) else { return 0 }
    let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
    return base.load(fromByteOffset: y * stride + x * bytesPerElement + byteOffset, as: UInt8.self)
}

/// Fills a plane with `value` (every byte).
func fillPlane(_ buffer: CVPixelBuffer, plane: Int, value: UInt8) {
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane) else { return }
    let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
    let height = CVPixelBufferGetHeightOfPlane(buffer, plane)
    memset(base, Int32(value), stride * height)
}

func setPlaneByte(_ buffer: CVPixelBuffer, plane: Int, x: Int, y: Int, value: UInt8, byteOffset: Int = 0, bytesPerElement: Int = 1) {
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane) else { return }
    let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane)
    base.storeBytes(of: value, toByteOffset: y * stride + x * bytesPerElement + byteOffset, as: UInt8.self)
}
