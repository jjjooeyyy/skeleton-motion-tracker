import CoreML
import CoreImage

// Feed upright BGRA frames in the order of the supplied timestamps.
@main enum MirrorHip {
    static let pairs: [(Joint, Joint)] = [
        (.leftShoulder,.rightShoulder), (.leftElbow,.rightElbow), (.leftWrist,.rightWrist),
        (.leftHip,.rightHip), (.leftKnee,.rightKnee), (.leftAnkle,.rightAnkle)
    ]
    static func restore(_ f: Frame) -> [Joint: Sample] {
        var out = [Joint: Sample]()
        for (a,b) in pairs {
            for (dst,src) in [(a,b),(b,a)] {
                if let p = f[src] { out[dst] = Sample(x: 1-p.x, y: p.y, confidence: p.confidence) }
            }
        }
        return out
    }
    static func check() throws {
        let x = try MLMultiArray(shape:[1,17,576], dataType:.float32)
        let y = try MLMultiArray(shape:[1,17,768], dataType:.float32)
        for a in [x,y] { for i in 0..<a.count { a[i] = 0 } }
        for k in 5...16 {
            x[k*576+100+k] = NSNumber(value:Float(k)/32)
            y[k*768+200+k] = NSNumber(value:Float(k)/32)
        }
        let crop = RTMPoseDetector.crop(CGRect(x:80,y:100,width:460.8,height:300))
        let frame = try RTMPoseDetector.decode(x:x,y:y,crop:crop,size:CGSize(width:1000,height:800),timestamp:0)
        let mapped = restore(frame)
        // Independent COCO channel order after one swap. Crop origin (22.4,-134).
        for (i,k) in [6,8,10,12,14,16,5,7,9,11,13,15].enumerated() {
            let p = mapped[Joint(rawValue:UInt32(i))!]!
            precondition(abs(p.x*1000-(877.6-Double(k))) < 1e-6)
            precondition(abs(p.y*800-(66+Double(k))) < 1e-6 && p.confidence == Float(k)/32)
        }
    }
    static func main() throws {
        try check()
        let args = CommandLine.arguments
        if args.count == 1 { print("decode + restore PASS"); return }
        let w = Int(args[2])!, h = Int(args[3])!
        let box = CGRect(x:Double(args[4])!,y:Double(args[5])!,width:Double(args[6])!,height:Double(args[7])!)
        let other = CGRect(x:Double(w)-box.maxX,y:box.minY,width:box.width,height:box.height)
        let c = RTMPoseDetector.crop(box), d = RTMPoseDetector.crop(other)
        precondition(abs(c.maxX+d.minX-Double(w)) < 1e-6 && c.minY == d.minY)
        let model = try RTMPoseDetector(compiledModel: URL(fileURLWithPath:args[1]))
        func buffer() -> CVPixelBuffer {
            var b: CVPixelBuffer?
            precondition(CVPixelBufferCreate(nil,w,h,kCVPixelFormatType_32BGRA,nil,&b)==0)
            return b!
        }
        let a = buffer(), b = buffer()
        for time in args.dropFirst(8) {
            let bytes = FileHandle.standardInput.readData(ofLength:w*h*4)
            precondition(bytes.count == w*h*4)
            for v in [a,b] { CVPixelBufferLockBaseAddress(v,[]) }
            bytes.withUnsafeBytes { raw in
                for j in 0..<h {
                    let row = raw.baseAddress!.advanced(by:j*w*4)
                    let dst = CVPixelBufferGetBaseAddress(b)!.advanced(by:j*CVPixelBufferGetBytesPerRow(b))
                    CVPixelBufferGetBaseAddress(a)!.advanced(by:j*CVPixelBufferGetBytesPerRow(a)).copyMemory(from:row,byteCount:w*4)
                    for i in 0..<w { dst.storeBytes(of:row.load(fromByteOffset:i*4,as:UInt32.self),toByteOffset:(w-1-i)*4,as:UInt32.self) }
                    for i in 0..<w { precondition(dst.load(fromByteOffset:i*4,as:UInt32.self)==row.load(fromByteOffset:(w-i-1)*4,as:UInt32.self)) }
                }
            }
            for v in [a,b] { CVPixelBufferUnlockBaseAddress(v,[]) }
            func run(_ v: CVPixelBuffer,_ rect: CGRect) throws -> Frame {
                model.reset()
                let result = try model.detect(v,timestamp:Double(time)!,boxes:[rect])
                precondition(result.count == 1)
                return result[0]
            }
            let f = try run(a,box), g = try run(b,other)
            let r = restore(g)
            func fields(_ p: Sample?) -> String {
                guard let p else { return ",," }
                return "\(p.x*Double(w)),\(p.y*Double(h)),\(p.confidence)"
            }
            print(([time]+[f[.leftHip],f[.rightHip],g[.rightHip],r[.leftHip],r[.rightHip]].map(fields)).joined(separator:","))
        }
    }
}
