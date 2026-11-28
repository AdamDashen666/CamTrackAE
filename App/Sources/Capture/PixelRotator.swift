import Accelerate
import CoreVideo

/// Lossless 90-degree-step rotation of camera pixel buffers (each plane rotated with vImage),
/// so the delivered video is upright without relying on rotation metadata.
enum PixelRotator {
    /// Bytes per element of each plane (a CbCr pair counts as one element).
    static func planeElementSizes(_ format: OSType) -> [Int]? {
        switch format {
        case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange:
            return [1, 2]
        case kCVPixelFormatType_420YpCbCr10BiPlanarFullRange, kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange:
            return [2, 4]
        case kCVPixelFormatType_32BGRA, kCVPixelFormatType_32ARGB:
            return [4]
        default:
            return nil
        }
    }

    static func isSupported(_ format: OSType) -> Bool { planeElementSizes(format) != nil }

    static func isTenBit(_ format: OSType) -> Bool {
        format == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange || format == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
    }

    static func rotationConstant(_ rotation: DisplayRotation) -> UInt8 {
        switch rotation {
        case .r0: return UInt8(kRotate0DegreesClockwise)
        case .r90: return UInt8(kRotate90DegreesClockwise)
        case .r180: return UInt8(kRotate180DegreesClockwise)
        case .r270: return UInt8(kRotate270DegreesClockwise)
        }
    }

    /// Rotates `source` into a new buffer from `pool` and copies the color attachments.
    static func rotate(_ source: CVPixelBuffer, rotation: DisplayRotation, pool: CVPixelBufferPool) -> CVPixelBuffer? {
        var output: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &output) == kCVReturnSuccess,
              let destination = output else { return nil }
        guard rotate(source, into: destination, rotation: rotation) else { return nil }
        CVBufferPropagateAttachments(source, destination)
        return destination
    }

    /// Rotates every plane of `source` into `destination` (same pixel format, rotated size).
    static func rotate(_ source: CVPixelBuffer, into destination: CVPixelBuffer, rotation: DisplayRotation) -> Bool {
        let format = CVPixelBufferGetPixelFormatType(source)
        guard format == CVPixelBufferGetPixelFormatType(destination), let sizes = planeElementSizes(format) else { return false }
        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(destination, [])
        defer {
            CVPixelBufferUnlockBaseAddress(destination, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }
        let planar = CVPixelBufferIsPlanar(source)
        let planeCount = planar ? CVPixelBufferGetPlaneCount(source) : 1
        guard planeCount == sizes.count, CVPixelBufferIsPlanar(destination) == planar else { return false }

        for plane in 0..<planeCount {
            let srcBase = planar ? CVPixelBufferGetBaseAddressOfPlane(source, plane) : CVPixelBufferGetBaseAddress(source)
            let dstBase = planar ? CVPixelBufferGetBaseAddressOfPlane(destination, plane) : CVPixelBufferGetBaseAddress(destination)
            guard let srcData = srcBase, let dstData = dstBase else { return false }
            let srcWidth = planar ? CVPixelBufferGetWidthOfPlane(source, plane) : CVPixelBufferGetWidth(source)
            let srcHeight = planar ? CVPixelBufferGetHeightOfPlane(source, plane) : CVPixelBufferGetHeight(source)
            let dstWidth = planar ? CVPixelBufferGetWidthOfPlane(destination, plane) : CVPixelBufferGetWidth(destination)
            let dstHeight = planar ? CVPixelBufferGetHeightOfPlane(destination, plane) : CVPixelBufferGetHeight(destination)
            let expectedWidth = rotation.swapsAxes ? srcHeight : srcWidth
            let expectedHeight = rotation.swapsAxes ? srcWidth : srcHeight
            guard dstWidth == expectedWidth, dstHeight == expectedHeight else { return false }
            let srcRowBytes = planar ? CVPixelBufferGetBytesPerRowOfPlane(source, plane) : CVPixelBufferGetBytesPerRow(source)
            let dstRowBytes = planar ? CVPixelBufferGetBytesPerRowOfPlane(destination, plane) : CVPixelBufferGetBytesPerRow(destination)

            var src = vImage_Buffer(data: srcData, height: vImagePixelCount(srcHeight), width: vImagePixelCount(srcWidth), rowBytes: srcRowBytes)
            var dst = vImage_Buffer(data: dstData, height: vImagePixelCount(dstHeight), width: vImagePixelCount(dstWidth), rowBytes: dstRowBytes)
            let constant = rotationConstant(rotation)
            let flags = vImage_Flags(kvImageNoFlags)
            let error: vImage_Error
            switch sizes[plane] {
            case 1:
                error = vImageRotate90_Planar8(&src, &dst, constant, 0, flags)
            case 2:
                error = vImageRotate90_Planar16U(&src, &dst, constant, 0, flags)
            default:
                var background: [UInt8] = [0, 0, 0, 0]
                error = vImageRotate90_ARGB8888(&src, &dst, constant, &background, flags)
            }
            guard error == kvImageNoError else { return false }
        }
        return true
    }
}
