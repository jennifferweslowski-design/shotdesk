import SwiftUI
import AVKit

private struct ScrubPad:NSViewRepresentable {
    let onSeek:(Double)->Void
    final class Surface:NSView {
        var onSeek:((Double)->Void)?
        override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
        override func resetCursorRects(){addCursorRect(bounds,cursor:.resizeLeftRight)}
        override func mouseDown(with event:NSEvent){locate(event)}
        override func mouseDragged(with event:NSEvent){locate(event)}
        private func locate(_ event:NSEvent){
            guard bounds.width>0 else{return}
            onSeek?(convert(event.locationInWindow,from:nil).x/bounds.width)
        }
    }
    func makeNSView(context:Context)->Surface {Surface()}
    func updateNSView(_ view:Surface,context:Context){view.onSeek=onSeek}
}

struct Filmstrip:View {
    let url:URL?
    let key:String
    let tint:Color
    let begin:Double
    let end:Double
    let head:Double
    let scrub:(Double)->Void
    @State private var frames=[Int:CGImage]()
    @State private var duration=0.0
    @State private var loaded:URL?
    private let count=14

    private func fetch() async{
        frames=[:];duration=0;loaded=url
        guard let url else{return}
        let asset=AVURLAsset(url:url)
        guard let seconds=try? await asset.load(.duration).seconds,seconds.isFinite,seconds>0,!Task.isCancelled else{return}
        duration=seconds
        let generator=AVAssetImageGenerator(asset:asset)
        generator.maximumSize=CGSize(width:185,height:110)
        generator.appliesPreferredTrackTransform=true
        let slack=CMTime(seconds:min(0.22,seconds/Double(count)*0.3),preferredTimescale:600)
        generator.requestedTimeToleranceBefore=slack
        generator.requestedTimeToleranceAfter=slack
        for index in 0..<count {
            if Task.isCancelled{return}
            let at=CMTime(seconds:seconds*(Double(index)+0.5)/Double(count),preferredTimescale:600)
            if let frame=try? await generator.image(at:at).image,!Task.isCancelled{frames[index]=frame}
        }
    }
    var body:some View{
        HStack(spacing:13){
            VStack(alignment:.leading,spacing:6){
                Text(key).font(.system(size:12,weight:.medium)).foregroundStyle(tint)
                Text(duration>0 ? stamp(duration):"--:--.--").font(Ink.mono(10)).foregroundStyle(Ink.muted)
            }.frame(width:61,alignment:.leading)
            GeometryReader{proxy in
                let w=proxy.size.width,h=proxy.size.height
                let length=max(duration,0.001)
                let lo=w*min(1,begin/length),hi=w*min(1,end/length)
                ZStack(alignment:.topLeading){
                    RoundedRectangle(cornerRadius:5).fill(Ink.base).frame(width:w,height:h)
                    if let url,loaded==url,duration>0 {
                        HStack(spacing:0){
                            ForEach(0..<count,id:\.self){idx in
                                ZStack{
                                    Rectangle().fill(Ink.panel)
                                    if let frame=frames[idx] {
                                        Image(decorative:frame,scale:1).resizable().scaledToFill()
                                    }
                                }.frame(width:w/CGFloat(count),height:h).clipped()
                            }
                        }.clipShape(RoundedRectangle(cornerRadius:5))
                        Rectangle().fill(Color.black.opacity(0.63)).frame(width:lo,height:h)
                        Rectangle().fill(Color.black.opacity(0.63)).frame(width:max(0,w-hi),height:h).offset(x:hi)
                        RoundedRectangle(cornerRadius:4).strokeBorder(tint,lineWidth:1.5).frame(width:max(2,hi-lo),height:h).offset(x:lo)
                        let x=min(w,max(0,w*head/length))
                        Rectangle().fill(.white).frame(width:1.5,height:h+8).offset(x:x-0.75,y:-4)
                        RoundedRectangle(cornerRadius:2).fill(.white).frame(width:8,height:5).offset(x:x-4,y:-4)
                    }else{
                        Text(url==nil ? "未关联媒体" : "正在读取画面…").font(.caption).foregroundStyle(Ink.muted).frame(width:w,height:h)
                    }
                }.frame(width:w,height:h,alignment:.topLeading)
                .overlay {
                    if duration>0,hi>lo,loaded==url {
                        ScrubPad { fraction in
                            scrub(max(0,min(1,(fraction*w-lo)/(hi-lo))))
                        }
                        .accessibilityElement(children:.ignore)
                        .accessibilityLabel(key+"片段定位")
                        .accessibilityValue(stamp(head))
                        .accessibilityAdjustableAction { direction in
                            let step=direction == .increment ? 0.05 : -0.05
                            scrub(max(0,min(1,(head-begin)/(end-begin)+step)))
                        }
                    }
                }
            }
        }.task(id:url){await fetch()}
    }
}

struct SyncDeck:View{
    @ObservedObject var compare:Comparison
    let pending:[String]
    @Binding var sidebarVisible:Bool
    let relink:(Bool)->Void
    @State private var size=0
    @State private var tasks=false
    @State private var muted=false
    var body:some View{
        VStack(spacing:0){
            HStack(spacing:9){
                Button{sidebarVisible.toggle()}label:{Image(systemName:"sidebar.left")}
                    .buttonStyle(StudioButton(tight:true)).help("显示或隐藏列表  ⌘\\").keyboardShortcut("\\",modifiers:.command)
                Text(compare.versionPair ? "版本对照":"画面对照").font(.system(size:15,weight:.semibold))
                if compare.pairReady {Image(systemName:"link").foregroundStyle(Ink.mint).font(.system(size:12)).help("双画面联动")}
                if let sync=compare.alignment {
                    Button {compare.toggleLock()} label:{
                        Text(compare.locked ? String(format:"同帧 · B %+.0f 帧",Double(sync.delta)):"按时长 · 恢复同帧")
                    }.buttonStyle(StudioButton(selected:compare.locked,tight:true))
                    .help("偏移为 B 时间减 A 时间。同帧模式只播放共同区间，点此切换完整片段。")
                }else if compare.versionPair && compare.pairReady {Tag(name:"按时长",color:Ink.light)}
                Spacer()
                ForEach(0..<3,id:\.self){i in
                    Button{size=i}label:{
                        Image(systemName:["rectangle.split.2x1","rectangle.lefthalf.filled","rectangle.righthalf.filled"][i]).frame(width:18)
                    }.buttonStyle(StudioButton(selected:size==i,tight:true)).help(["双画面","只看左侧","只看右侧"][i])
                }
                Button{NSApp.keyWindow?.toggleFullScreen(nil)}label:{Image(systemName:"arrow.up.left.and.arrow.down.right")}
                    .buttonStyle(StudioButton(tight:true)).help("切换全屏  ⌃⌘F")
                Rectangle().fill(Ink.edge).frame(width:1,height:16)
                Button{tasks.toggle()}label:{Label("待办 \(pending.count)",systemImage:"checklist")}
                    .buttonStyle(StudioButton(tight:true)).popover(isPresented:$tasks){
                        VStack(alignment:.leading,spacing:14){
                            Text("全项目待办").font(.headline)
                            if pending.isEmpty {Text("暂无待办")}
                            else{ScrollView{VStack(alignment:.leading,spacing:10){
                                ForEach(pending.indices,id:\.self){i in Text(pending[i]).fixedSize(horizontal:false,vertical:true)}
                            }}.frame(maxHeight:270)}
                        }.padding(18).frame(width:300)
                    }
            }.padding(.horizontal,19).frame(height:51)
            GeometryReader{box in
                let width=size==0 ? (box.size.width-12)/2 : box.size.width
                let height=max(100,min(box.size.height-68,width*9/16))
                HStack(spacing:12){
                    if size != 2 {monitor(false,height)}
                    if size != 1 {monitor(true,height)}
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }.padding(.horizontal,19)
            if let item=compare.selected {
                transport(item)
            }else{
                Text("选择左侧片段，查看对应画面").foregroundStyle(Ink.light).frame(height:62)
            }
            Ink.line
            if let item=compare.selected {
                tracks(item).background(Ink.sidebar)
            }else{
                HStack{Image(systemName:"film");Text("片段时间线").bold();Spacer();Text("等待选择").foregroundStyle(Ink.muted)}.padding(20).background(Ink.sidebar)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Ink.base)
        .onChange(of:compare.selected?.id){_ in size=0}
        .onChange(of:compare.versionPair){_ in size=0}
    }
    func monitor(_ right:Bool,_ height:CGFloat)->some View{
        let player=right ? compare.original:compare.cut
        let ready=right ? compare.pairReady:compare.cutReady
        let r=compare.timing
        let name=right ? basename(r?.source ?? ""):basename(r?.reference ?? "")
        let canBind=(!right || compare.selected?.comparable==true) && !compare.versionPair && compare.selected != nil
        let title=compare.versionPair ? (right ? "版本 B":"版本 A"):(right ? "原片":"粗剪")
        let color=right ? Ink.mint:Ink.amber
        return VStack(alignment:.leading,spacing:9){
            HStack(spacing:8){
                Tag(name:title,color:color)
                Text(name.isEmpty ? "未选择":name).lineLimit(1).truncationMode(.middle).foregroundStyle(Ink.light).help(name)
                Spacer(minLength:1)
                if canBind {SymbolAction(icon:"folder",hint:right ? "选择原片":"重选粗剪"){relink(right)}}
            }.frame(height:27)
            ZStack {
                Color.black
                if ready {VideoPlayer(player:player).allowsHitTesting(!compare.locked)}
                else{
                    VStack(spacing:10){
                        Image(systemName:right ? "film.stack":"film").font(.system(size:30,weight:.light))
                        if canBind && right {Button("选择原片"){relink(true)}.buttonStyle(StudioButton(selected:true))}
                        else{Text(compare.selected==nil ? "等待选择" : (right && compare.selected?.comparable != true ? "无唯一候选":"正在定位…")).font(.callout)}
                    }.foregroundStyle(Ink.muted)
                }
            }.aspectRatio(16/9,contentMode:.fit).frame(maxHeight:height).clipShape(RoundedRectangle(cornerRadius:5))
            HStack {
                TimelineView(.periodic(from:.now,by:0.1)){_ in
                    Text(ready ? stamp(player.currentTime().seconds):"--:--.--").font(Ink.mono(13)).foregroundStyle(color)
                }
                Spacer()
                if let r,!name.isEmpty,(!right || compare.selected?.comparable==true) {
                    Text(stamp(Double(right ? r.source_in_s:r.in_s) ?? 0)+" – "+stamp(Double(right ? r.source_out_s:r.out_s) ?? 0)).font(Ink.mono(11)).foregroundStyle(Ink.muted)
                }
            }.frame(height:19)
        }.frame(minWidth:0,maxWidth:.infinity)
    }
    func transport(_ item:Item)->some View{
        HStack(spacing:7){
            SymbolAction(icon:muted ? "speaker.slash":"speaker.wave.2",hint:compare.versionPair ? "版本 A 声音":"粗剪声音"){muted.toggle();compare.cut.isMuted=muted}
            Text(compare.pairReady ? "同步回放":"粗剪回放").font(.system(size:12)).foregroundStyle(Ink.light)
            Spacer()
            Text(String(format:"%.2f s",compare.locked ? (compare.alignment?.duration ?? 0):Double(item.trace.out_s)!-Double(item.trace.in_s)!)).font(Ink.mono(12)).foregroundStyle(Ink.light)
            SymbolAction(icon:"arrow.counterclockwise",hint:"回到片段开头"){compare.seek(0)}
        }.overlay {
            HStack(spacing:10){
                SymbolAction(icon:"backward.end.fill",hint:"跳到起点"){compare.seek(0)}
                Button{compare.step(-1)}label:{Image(systemName:"backward.frame.fill")}
                    .buttonStyle(StudioButton(tight:true)).keyboardShortcut(.leftArrow,modifiers:[]).disabled(compare.frameRate==nil).help("上一帧 ←")
                Button{compare.togglePlayback()}label:{
                    Image(systemName:compare.playing ? "pause.fill":"play.fill").font(.system(size:15)).offset(x:compare.playing ? 0:1)
                        .foregroundStyle(Ink.base).frame(width:38,height:38).background(Ink.amber,in:Circle())
                }.buttonStyle(.plain).keyboardShortcut(.space,modifiers:[]).accessibilityLabel(compare.playing ? "暂停":"播放").help("播放 / 暂停  空格")
                Button{compare.step(1)}label:{Image(systemName:"forward.frame.fill")}
                    .buttonStyle(StudioButton(tight:true)).keyboardShortcut(.rightArrow,modifiers:[]).disabled(compare.frameRate==nil).help("下一帧 →")
                SymbolAction(icon:"forward.end.fill",hint:"跳到末尾"){compare.seek(1)}
            }
        }.disabled(!compare.cutReady).frame(height:62).padding(.horizontal,18)
    }
    func tracks(_ item:Item)->some View{
        let r=compare.timing ?? item.trace
        return VStack(alignment:.leading,spacing:11){
            HStack{
                Label("片段时间线",systemImage:"timeline.selection").font(.system(size:13,weight:.semibold))
                Spacer()
                if compare.pairReady && compare.note.isEmpty{Text("← → 逐帧 · 空格播放").foregroundStyle(Ink.muted).font(.caption)}
                else{if compare.measuring {ProgressView().controlSize(.small)};Text(compare.note).foregroundStyle(Ink.light).font(.caption).lineLimit(2).help(compare.note)}
            }
            TimelineView(.periodic(from:.now,by:0.09)){_ in
                VStack(spacing:11){
                    track(compare.cut,compare.cutReady,compare.versionPair ? "版本 A":"粗剪",Ink.amber,r.in_s,r.out_s)
                    track(compare.original,compare.pairReady,compare.versionPair ? "版本 B":"原片",Ink.mint,r.source_in_s,r.source_out_s)
                }
            }
        }.padding(.horizontal,20).padding(.vertical,16)
    }
    func track(_ player:AVPlayer,_ ready:Bool,_ label:String,_ tint:Color,_ start:String,_ end:String)->some View{
        let asset=player.currentItem?.asset as? AVURLAsset
        return Filmstrip(url:ready ? asset?.url:nil,key:label,tint:tint,begin:Double(start) ?? 0,end:Double(end) ?? 0,head:ready ? player.currentTime().seconds:0,scrub:{compare.seek($0)}).frame(height:44)
    }
}
