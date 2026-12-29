import AVKit
import SwiftUI

@MainActor final class Comparison:ObservableObject {
    let cut=AVPlayer(),original=AVPlayer()
    @Published var selected:Item?
    @Published var versionPair=false
    @Published var cutReady=false
    @Published var pairReady=false
    @Published var note=""
    @Published var playing=false
    @Published var alignment:FrameSync?
    @Published var locked=false
    @Published var frameRate:Double?
    @Published var measuring=false
    private var stepTarget:Double?
    var timing:Trace? {
        guard let r=selected?.trace else{return nil}
        return locked ? alignment?.trimmed(r) ?? r:r
    }
    func toggleLock(){
        guard alignment != nil else{return}
        locked.toggle()
        note=""
        seek(0)
    }
    func step(_ direction:Int) {
        guard let fps=frameRate,let r=timing,let lo=Double(r.in_s),let hi=Double(r.out_s),hi>lo else{return}
        let current=stepTarget ?? cut.currentTime().seconds
        guard current.isFinite else{return}
        let frame=(current*fps).rounded()+Double(direction)
        let target=max(lo,min((ceil(hi*fps-0.0001)-1)/fps,frame/fps))
        seek((target-lo)/(hi-lo))
        stepTarget=target
    }
    private var request=UUID()
    private var runner:Task<Void,Never>?
    private var playback:Task<Void,Never>?
    private var temps=[URL:URL]()
    init(){original.isMuted=true;original.automaticallyWaitsToMinimizeStalling=false;cut.automaticallyWaitsToMinimizeStalling=false}
    func pause(){
        playback?.cancel();playback=nil
        cut.pause();original.pause();playing=false
    }
    func reset(purge:Bool=false){
        pause();runner?.cancel();runner=nil;request=UUID()
        cut.replaceCurrentItem(with:nil);original.replaceCurrentItem(with:nil)
        alignment=nil;locked=false;frameRate=nil;stepTarget=nil;measuring=false
        versionPair=false;selected=nil;cutReady=false;pairReady=false;note=""
        if purge {
            for file in temps.values{try? FileManager.default.removeItem(at:file.deletingLastPathComponent())}
            temps.removeAll()
        }
    }
    private func playable(_ url:URL) async throws -> URL {
        guard url.pathExtension.lowercased()=="mkv" else{return url}
        if let ready=temps[url]{return ready}
        let tmp=try LocalTask.temporary()
        let output=tmp.appendingPathComponent("preview.mp4")
        do{
            note="正在生成本地 MKV 静音预览…"
            let task=LocalTask()
            try await task.execute("/usr/bin/env",["ffmpeg","-nostdin","-v","error","-threads","2","-protocol_whitelist","file","-i",url.path,"-map","0:v:0","-an","-vf","scale=min(960\\,iw):-2","-c:v","libx264","-threads","2","-preset","veryfast","-pix_fmt","yuv420p",output.path],in:tmp)
            try Task.checkCancellation()
            temps[url]=output
            return output
        }catch{try? FileManager.default.removeItem(at:tmp);throw error}
    }
    private func prepare(_ player:AVPlayer,_ url:URL,_ from:String,_ to:String) async throws {
        let file=try await playable(url)
        try Task.checkCancellation()
        let asset=AVURLAsset(url:file)
        let duration=try await asset.load(.duration)
        try Task.checkCancellation()
        guard let start=Double(from),let end=Double(to),duration.seconds.isFinite,
              duration.seconds>start,end<=duration.seconds+0.06 else{throw Problem("时间超出影片长度，请检查版本。")}
        let item=AVPlayerItem(asset:asset)
        player.replaceCurrentItem(with:item)
        for _ in 0..<200 {
            if item.status != .unknown{break}
            try await Task.sleep(nanoseconds:50_000_000)
        }
        try Task.checkCancellation()
        guard item.status == .readyToPlay else{throw Problem("当前格式无法播放。")}
        let ok=await player.seek(to:time(start),toleranceBefore:.zero,toleranceAfter:.zero)
        try Task.checkCancellation()
        guard ok else{throw Problem("无法定位片段。")}
    }
    private func time(_ seconds:Double)->CMTime {CMTime(seconds:seconds,preferredTimescale:600000)}
    func show(_ item:Item,reference:URL,source:URL?,versions:Bool=false,hint:Double?=nil){
        reset()
        let stamp=request
        versionPair=versions;selected=item;note="定位中…"
        runner=Task{ @MainActor in
            do{
                guard item.canSeek && reference.lastPathComponent==item.cut else{throw Problem("请核对粗剪文件名。")}
                let r=item.trace
                try await prepare(cut,reference,r.in_s,r.out_s)
                guard stamp==request else{return}
                if let asset=cut.currentItem?.asset {
                    let rate=await FrameSync.rate(asset)
                    guard stamp==request else{return}
                    frameRate=rate
                }
                guard item.comparable,let source else{
                    cutReady=true
                    note=item.comparable ? "可手动选择同名原片对照。" : "没有唯一候选，仅显示粗剪。"
                    return
                }
                guard source.lastPathComponent==basename(r.source) else{throw Problem("请核对原片文件名。")}
                try await prepare(original,source,r.source_in_s,r.source_out_s)
                guard stamp==request else{return}
                if versions,let hint,let a=cut.currentItem?.asset,let b=original.currentItem?.asset {
                    measuring=true;note="正在比对两版画面…"
                    let result=try? await FrameSync.measure(a,b,r,hint:hint)
                    guard stamp==request else{return}
                    measuring=false
                    if let result {
                        let t=result.trimmed(r)
                        let ok=await cut.seek(to:time(Double(t.in_s)!),toleranceBefore:.zero,toleranceAfter:.zero)
                        guard stamp==request else{return}
                        let ready=await original.seek(to:time(Double(t.source_in_s)!),toleranceBefore:.zero,toleranceAfter:.zero)
                        guard stamp==request else{return}
                        guard ok && ready else{throw Problem("定位失败，请重新选择片段。")}
                        alignment=result;locked=true
                    }
                }
                cutReady=true;pairReady=true;note=""
            }catch{if stamp==request{cutReady=cut.currentItem?.status == .readyToPlay;measuring=false;note=error.localizedDescription}}
        }
    }
    func seek(_ fraction:Double) {
        guard cutReady,let r=timing,let lo=Double(r.in_s),let hi=Double(r.out_s) else{return}
        pause()
        stepTarget=nil
        var f=min(max(0,fraction),max(0,1-0.0001/(hi-lo)))
        if locked,let match=alignment {
            let count=Double(match.limit-match.first)
            f=min(count-1,(f*count).rounded())/count
        }else if let rate=frameRate {
            f=min(f,max(0,((ceil(hi*rate-0.0001)-1)/rate-lo)/(hi-lo)))
        }else{f=min(f,max(0,1-0.035/(hi-lo)))}
        cut.seek(to:time(lo+f*(hi-lo)),toleranceBefore:.zero,toleranceAfter:.zero)
        if pairReady,let x=Double(r.source_in_s),let y=Double(r.source_out_s){
            original.seek(to:time(x+f*(y-x)),toleranceBefore:.zero,toleranceAfter:.zero)
        }
    }
    func togglePlayback(){
        if playing{pause();return}
        guard cutReady,let r=timing,let lo=Double(r.in_s),let hi=Double(r.out_s) else{return}
        let now=cut.currentTime().seconds
        let offset=(now>=lo && now<hi-0.05) ? (now-lo)/(hi-lo) : 0
        play(from:offset)
    }
    private func cue(_ player:AVPlayer,_ at:Double,enabled:Bool=true) async ->Bool {
        guard !Task.isCancelled else{return false}
        if !enabled{return true}
        return await player.seek(to:time(at),toleranceBefore:.zero,toleranceAfter:.zero)
    }
    func play(from fraction:Double=0){
        guard let r=timing,cutReady else{return}
        pause()
        stepTarget=nil
        guard let lo=Double(r.in_s),let b=Double(r.out_s) else{return}
        let sourceStart=pairReady ? (Double(r.source_in_s) ?? lo):lo
        let d=pairReady ? (Double(r.source_out_s) ?? b):b
        let a=lo+fraction*(b-lo),c=sourceStart+fraction*(d-sourceStart)
        let paired=pairReady
        let rate=(d-c)/(b-a)
        guard (0.25...4).contains(rate) else{note="时长差异过大，请分别查看。";return}
        if paired {note=""}
        playing=true
        playback=Task { @MainActor in
            // Decode the two GOPs concurrently. The shared clock starts after both seeks finish.
            async let leftReady=cue(cut,a)
            async let rightReady=cue(original,c,enabled:paired)
            let (left,right)=await (leftReady,rightReady)
            guard !Task.isCancelled else{return}
            guard left && right else{note="请重新定位。";pause();return}
            let clock=CMClockGetHostTimeClock()
            let start=CMTimeAdd(CMClockGetTime(clock),time(locked ? 0.08:0.18))
            cut.setRate(1,time:time(a),atHostTime:start)
            if paired {original.setRate(Float(rate),time:time(c),atHostTime:start)}
            while !Task.isCancelled {
                if cut.currentTime().seconds>=b-0.015 || (paired && original.currentTime().seconds>=d-0.015) ||
                   CMTimeSubtract(CMClockGetTime(clock),start).seconds>b-a+0.2 {break}
                try? await Task.sleep(nanoseconds:12_000_000)
            }
            if !Task.isCancelled{pause();if locked {seek(1)}}
        }
    }
}
