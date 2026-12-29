import AVFoundation

// delta is the number of frames to add to an A timestamp to find B.
struct FrameSync {
    let delta:Int
    let fps:Double
    let first:Int
    let limit:Int
    var duration:Double {Double(limit-first)/fps}
    func trimmed(_ r:Trace)->Trace {
        var t=r
        t.in_s=String(Double(first)/fps);t.out_s=String(Double(limit)/fps)
        t.source_in_s=String(Double(first+delta)/fps);t.source_out_s=String(Double(limit+delta)/fps)
        return t
    }
    static func estimate(_ l:RangeClip,_ r:RangeClip)->Double? {
        guard l.correspondence(r)>0,abs(l.speed-1)<0.001,abs(r.speed-1)<0.001,
              abs((l.b-l.a)-(l.end-l.start))<0.101,abs((r.b-r.a)-(r.end-r.start))<0.101 else{return nil}
        return (r.start-r.a)-(l.start-l.a)
    }
    static func rate(_ asset:AVAsset) async ->Double? {
        guard let track=try? await asset.loadTracks(withMediaType:.video).first,
              let nominal=try? await track.load(.nominalFrameRate),nominal>=10,nominal<=120 else{return nil}
        let fps=Double(nominal)
        for standard in [24000.0/1001,30000.0/1001,60000.0/1001] where abs(fps-standard)<0.002{return standard}
        return abs(fps-fps.rounded())<0.002 ? fps.rounded():nil
    }

    // Decode only short runs surrounding the probes, even on a long timeline.
    private static func samples(_ asset:AVAsset,_ wanted:Set<Int>,_ fps:Double) async throws -> [Int:[UInt8]] {
        guard let track=try await asset.loadTracks(withMediaType:.video).first else{return [:]}
        var ranges=[ClosedRange<Int>]()
        for f in wanted.sorted() {
            if let last=ranges.last,f-last.upperBound<=8 {ranges[ranges.count-1]=last.lowerBound...f}
            else {ranges.append(f...f)}
        }
        var result=[Int:[UInt8]]()
        for span in ranges {
            try Task.checkCancellation()
            let reader=try AVAssetReader(asset:asset)
            let output=AVAssetReaderTrackOutput(track:track,outputSettings:[
                kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
            output.alwaysCopiesSampleData=false
            guard reader.canAdd(output) else{return [:]}
            reader.add(output)
            let start=CMTime(seconds:max(0,Double(span.lowerBound)-1)/fps,preferredTimescale:600000)
            let end=CMTime(seconds:(Double(span.upperBound)+1)/fps,preferredTimescale:600000)
            reader.timeRange=CMTimeRange(start:start,end:end)
            guard reader.startReading() else{return [:]}
            defer{reader.cancelReading()}
            while let sample=output.copyNextSampleBuffer(){
                try Task.checkCancellation()
                let t=CMSampleBufferGetPresentationTimeStamp(sample).seconds*fps
                guard t.isFinite,abs(t-t.rounded())<0.03,abs(t)<1e11 else{return [:]}
                let n=Int(t.rounded())
                guard span.contains(n),wanted.contains(n) else{continue}
                guard result[n]==nil,let buf=CMSampleBufferGetImageBuffer(sample),
                      CVPixelBufferLockBaseAddress(buf,.readOnly) == kCVReturnSuccess else{return [:]}
                defer{CVPixelBufferUnlockBaseAddress(buf,.readOnly)}
                guard let raw=CVPixelBufferGetBaseAddressOfPlane(buf,0) else{return [:]}
                let plane=raw.assumingMemoryBound(to:UInt8.self)
                let w=CVPixelBufferGetWidthOfPlane(buf,0),h=CVPixelBufferGetHeightOfPlane(buf,0)
                let stride=CVPixelBufferGetBytesPerRowOfPlane(buf,0)
                var grid=[UInt8]();grid.reserveCapacity(64*36)
                for y in 0..<36 {
                    let row=((2*y+1)*h/72)*stride
                    for x in 0..<64 {grid.append(plane[row+(2*x+1)*w/128])}
                }
                result[n]=grid
            }
            guard reader.status == .completed else{return [:]}
        }
        return result
    }
    static func measure(_ a:AVAsset,_ b:AVAsset,_ r:Trace,hint:Double) async throws ->FrameSync? {
        guard let fps=await rate(a),let other=await rate(b),fps==other,
              let x=Double(r.in_s),let y=Double(r.out_s),let u=Double(r.source_in_s),let v=Double(r.source_out_s),
              [x,y,u,v,abs(hint)].allSatisfy({$0.isFinite && $0>=0 && $0<1e8}) else{return nil}
        let left=Int(ceil(x*fps-0.0001)),right=Int(ceil(y*fps-0.0001))
        let begin=Int(ceil(u*fps-0.0001)),end=Int(ceil(v*fps-0.0001))
        let center=Int((hint*fps).rounded()),radius=Int(ceil(0.21*fps))
        let lo=max(left,begin-center+radius),hi=min(right,end-center-radius)
        guard hi-lo>=7 else{return nil}
        let points=(0..<7).map{lo+($0*(hi-lo-1))/6}
        let candidates=Array((center-radius)...(center+radius))
        let frames=Set(points.flatMap{i in candidates.map{i+$0}})
        let aa=try await samples(a,Set(points),fps)
        let bb=try await samples(b,frames,fps)
        guard aa.count==7,bb.count==frames.count else{return nil}
        var scores=[(offset:Int,loss:Double,errors:[Double])]()
        for d in candidates {
            let errors=points.map{i ->Double in
                let l=aa[i]!,r=bb[i+d]!
                var total=0
                for k in l.indices {total+=abs(Int(l[k])-Int(r[k]))}
                return Double(total)/Double(l.count)
            }
            scores.append((d,errors.reduce(0,+)/7,errors))
        }
        scores.sort{$0.loss<$1.loss}
        let best=scores[0],next=scores[1]
        // Avoid locking stills, repeating frames, unrelated images and inconsistent motion.
        let votes=points.indices.filter{i in scores.dropFirst().allSatisfy{$0.errors[i]>best.errors[i]+0.08}}
        guard best.loss<=6,next.loss>best.loss*1.12+0.12,votes.count>=4,
              best.errors.max()!<12,abs(best.offset-center)<radius else{return nil}
        let d=best.offset
        return FrameSync(delta:d,fps:fps,first:max(left,begin-d),limit:min(right,end-d))
    }
}
