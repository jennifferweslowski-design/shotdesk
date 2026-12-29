import SwiftUI
import UniformTypeIdentifiers

extension LocalTask {
    func makeXML(_ plan:XMLPlan) async throws -> (Data,[Int]){
        guard let script=Bundle.main.url(forResource:"timeline_xml",withExtension:"py") else{throw Problem("缺少时间线模块。")}
        let directory=try Self.temporary()
        defer{try? FileManager.default.removeItem(at:directory)}
        let input=directory.appendingPathComponent("plan.json")
        let out=directory.appendingPathComponent("result.xml")
        let stats=directory.appendingPathComponent("counts.json")
        try JSONEncoder().encode(plan).write(to:input,options:.atomic)
        try await execute(Self.python,["-E","-B",script.path,input.path,out.path,stats.path],in:directory)
        let counts=try JSONDecoder().decode([Int].self,from:Data(contentsOf:stats))
        guard counts.count==3 else{throw Problem("缺少 XML 检查结果。")}
        return (try Data(contentsOf:out),counts)
    }
}

struct EditPanel:View {
    let mode:TimelineMode
    let clips:[RangeClip]
    let cuts:[String]
    @Binding var links:Inputs
    @ObservedObject var compare:Comparison
    let preview:(Item)->Void
    @State private var versionA=""
    @State private var versionB=""
    @State private var hideSame=true
    @State private var busy=false
    @State private var note=""
    @State private var error=""
    @StateObject private var worker=LocalTask()
    private var a:String {cuts.contains(versionA) ? versionA : (cuts.first ?? "")}
    private var b:String {cuts.contains(versionB) && versionB != a ? versionB : (cuts.first{$0 != a} ?? "")}
    private var left:[RangeClip]{clips.filter{$0.first.cut==a}}
    private var right:[RangeClip]{clips.filter{$0.first.cut==b}}
    private var comparing:Bool {mode == .diff}

    private func picker(_ first:Bool)->some View {
        let selection=Binding<String>(get:{first ? a:b},set:{value in
            if first {
                if b==value {versionB=a}
                versionA=value
            }else{versionB=value}
            compare.reset();note=""
        })
        return HStack(spacing:9){
            Tag(name:first ? (comparing ? "A":"版本"):"B",color:first ? Ink.amber:Ink.mint)
            Menu{
                ForEach(cuts.filter{first || $0 != a},id:\.self){name in
                    Button(name){selection.wrappedValue=name}
                }
            }label:{
                HStack{
                    Text(selection.wrappedValue).lineLimit(1).truncationMode(.middle).foregroundStyle(Ink.text)
                    Spacer()
                    Image(systemName:"chevron.down").font(.system(size:10)).foregroundStyle(Ink.muted)
                }.padding(.horizontal,11).frame(height:31).background(Ink.panel,in:RoundedRectangle(cornerRadius:6))
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).disabled(busy)
        }
    }
    private func strip(_ parts:[RangeClip])->some View {
        let length=parts.last?.end ?? 1
        return GeometryReader { proxy in
            let scale=proxy.size.width/length
            ZStack(alignment:.leading) {
                Rectangle().fill(Ink.base)
                ForEach(parts){p in
                    let selected=compare.selected?.id==p.id && !compare.versionPair
                    RoundedRectangle(cornerRadius:2).fill(selected ? Ink.amber :
                        (!p.usable ? Ink.muted.opacity(0.47) : (abs(p.speed-1)>0.001 ? Color.purple : Ink.mint.opacity(0.71))))
                        .frame(width:max(1,(p.end-p.start)*scale-1))
                        .offset(x:p.start*scale).help(p.summary)
                        .onTapGesture{if p.first.canSeek{preview(p.item)}}
                }
            }
        }.frame(height:9).padding(.leading,35)
    }
    private func saveText(_ lines:[EditChange]){
        let panel=NSSavePanel()
        panel.allowedContentTypes=[.plainText];panel.nameFieldStringValue="剪辑差异.txt"
        guard panel.runModal() == .OK,let url=panel.url else{return}
        do{
            let header=["A  "+a,"B  "+b,"按原片文件名及重叠区间推断，秒数为估计值。",""]
            try (header+lines.map(\.line)).joined(separator:"\n").write(to:url,atomically:true,encoding:.utf8)
            note="已保存全部对比结果"
        }catch{self.error=error.localizedDescription}
    }
    private func pickMedia(_ prompt:String,many:Bool)->[URL]{
        let p=NSOpenPanel()
        p.allowedContentTypes=Inputs.formats.compactMap{UTType(filenameExtension:$0)}
        p.prompt=prompt;p.message=prompt;p.allowsMultipleSelection=many
        return p.runModal() == .OK ? p.urls : []
    }
    private func export(){
        compare.pause()
        let parts=left,name=a
        do{
            var media=links
            if !media.refs.contains(where:{$0.lastPathComponent==name}){
                guard let url=pickMedia("选择粗剪 "+name,many:false).first else{return}
                guard url.lastPathComponent==name else{throw Problem("粗剪文件名不一致。")}
                media.refs.append(url)
            }
            let missing=Set(parts.filter(\.usable).map(\.source)).subtracting(media.library.map(\.lastPathComponent))
            if !missing.isEmpty{
                let picked=pickMedia("关联 \(missing.count) 个原片 · "+missing.sorted().prefix(4).joined(separator:"、"),many:true)
                guard !picked.isEmpty else{return}
                media.library += picked.filter{missing.contains($0.lastPathComponent)}
            }
            guard let ref=media.refs.first(where:{$0.lastPathComponent==name}) else{return}
            let plan=try XMLPlan(clips:parts,ref:ref,sources:media.library)
            let dialog=NSSavePanel()
            dialog.allowedContentTypes=[.xml]
            dialog.nameFieldStringValue="ShotDesk-"+ref.deletingPathExtension().lastPathComponent+".xml"
            dialog.message="仅导出视频轨。待核、变速或不兼容区间使用粗剪占位。XML 含本地文件路径。"
            guard dialog.runModal() == .OK,let url=dialog.url else{return}
            links=media;busy=true;note="正在检查媒体与帧率…"
            Task { @MainActor in
                defer{busy=false}
                do{
                    let (xml,stats)=try await worker.makeXML(plan)
                    try Task.checkCancellation()
                    try xml.write(to:url,options:.atomic)
                    note="已保存 \(stats[2]) 帧 · 原片 \(stats[0]-stats[1]) 段 · 粗剪占位 \(stats[1]) 段"
                }catch{self.error=error.localizedDescription;note=""}
            }
        }catch{self.error=error.localizedDescription}
    }
    func versionPreview(_ change:EditChange,manual:Bool) {
        guard let l=change.old,let r=change.new,l.first.canSeek,r.first.canSeek else{return}
        var refs=links.refs
        for name in [a,b] where !refs.contains(where:{$0.lastPathComponent==name}) {
            guard manual,let selected=pickMedia("选择 "+name,many:false).first else{return}
            guard selected.lastPathComponent==name else{error="请选择 "+name;return}
            refs.append(selected)
        }
        guard let x=refs.first(where:{$0.lastPathComponent==a}),let y=refs.first(where:{$0.lastPathComponent==b}) else{return}
        links.refs=refs
        var tr=l.item.trace
        tr.source=b;tr.source_in_s=r.item.trace.in_s;tr.source_out_s=r.item.trace.out_s;tr.status="review"
        let pair=Item(id:l.id,trace:tr,verdict:.open,detail:change.kind,canSeek:true)
        compare.show(pair,reference:x,source:y,versions:true,hint:FrameSync.estimate(l,r))
    }
    private func row(_ p:RangeClip,_ key:String)->some View {
        SegmentRow(item:p.item,key:key,selected:compare.selected?.id==p.id && !compare.versionPair){preview(p.item)}
    }
    private func card(_ p:RangeClip)->some View {
        VStack(alignment:.leading,spacing:6){
            HStack{
                Tag(name:p.item.label,color:p.usable ? Ink.mint:Ink.amber)
                if p.usable && abs(p.speed-1)>0.001 {Text("可能变速").foregroundStyle(.purple)}
                Spacer()
                Text("\(p.count) 窗口").font(.caption).foregroundStyle(Ink.muted)
            }
            row(p,"")
            if p.usable {Text("原片  "+p.first.trace.source_in_s+" – "+p.last.trace.source_out_s+" s").font(Ink.mono(11)).foregroundStyle(Ink.light).padding(.horizontal,10)}
            Ink.line.padding(.top,5)
        }.padding(.vertical,3)
    }
    @ViewBuilder private func changes(_ pairs:[EditChange])->some View {
        let visible=pairs.filter{!hideSame || $0.kind != "一致"}
        HStack{
            Text("差异").font(.system(size:14,weight:.semibold))
            Text("\(visible.count)").font(Ink.mono(12)).foregroundStyle(Ink.muted)
            Spacer()
            Toggle("隐藏一致",isOn:$hideSame).toggleStyle(.checkbox).font(.system(size:12)).foregroundStyle(Ink.light)
            SymbolAction(icon:"square.and.arrow.up",hint:"导出完整差异"){saveText(pairs)}
        }
        ScrollView{
            LazyVStack(alignment:.leading,spacing:9){
                if visible.isEmpty{Text("没有检测到差异").foregroundStyle(Ink.muted)}
                ForEach(visible){change in
                    let focused=compare.versionPair && change.old?.id==compare.selected?.id
                    VStack(alignment:.leading,spacing:4){
                        HStack{
                            Tag(name:change.kind,color:change.kind=="待核对" ? Ink.light:Ink.amber)
                            Spacer()
                            if change.old?.first.canSeek==true && change.new?.first.canSeek==true {
                                Button{versionPreview(change,manual:true)}label:{Label("对照",systemImage:"rectangle.split.2x1")}
                                    .buttonStyle(StudioButton(selected:focused,tight:true)).help("同源常速片段优先匹配画面，其余按时长对照")
                            }
                        }
                        if let p=change.old {row(p,"A")}
                        if let p=change.new {row(p,"B")}
                    }.padding(8).background(focused ? Ink.panel:Ink.base.opacity(0.38),in:RoundedRectangle(cornerRadius:9))
                    .overlay(RoundedRectangle(cornerRadius:9).stroke(focused ? Ink.amber.opacity(0.65):Ink.edge,lineWidth:1)).padding(1)
                }
            }
        }
    }
    func startIfReady(){
        guard !busy,compare.selected==nil else{return}
        if comparing {
            if let pair=EditChange.align(left,right)?.first(where:{
                (!hideSame || $0.kind != "一致") && $0.old?.first.canSeek==true && $0.new?.first.canSeek==true
            }){versionPreview(pair,manual:false)}
        }else if let p=left.first(where:{$0.usable}),links.refs.contains(where:{$0.lastPathComponent==a}){preview(p.item)}
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            if cuts.isEmpty {Text("请先反查本地影片").foregroundStyle(Ink.light);Spacer()}
            else if comparing && cuts.count<2 {Text("请在一次反查中选择两版粗剪与同一批原片。").foregroundStyle(Ink.light);Spacer()}
            else{
                picker(true)
                if left.count>1 {strip(left)}
                if comparing {
                    picker(false)
                    if right.count>1 {strip(right)}
                    Ink.line
                    if let pairs=EditChange.align(left,right){changes(pairs)}
                    else {Text("片段过多，请分段反查后再比较。")}
                }else{
                    HStack{
                        Text("\(left.filter(\.usable).count) 候选 · \(left.filter{!$0.usable}.count) 待核").font(.callout).foregroundStyle(Ink.light)
                        Spacer()
                        Button{export()}label:{Label("导出 XML",systemImage:"square.and.arrow.up")}.buttonStyle(StudioButton(tight:true)).disabled(busy)
                    }
                    ScrollView{
                        LazyVStack(spacing:8){ForEach(left){p in card(p)}}
                    }.id(a)
                }
                if !note.isEmpty {Text(note).foregroundStyle(Ink.light).font(.caption)}
            }
        }.alert("请核对时间线",isPresented:Binding(get:{!error.isEmpty},set:{_ in error=""})){Button("好"){error=""}}message:{Text(error)}
        .onChange(of:mode){_ in note=""}
        .onChange(of:hideSame){hide in
            if hide && compare.versionPair && compare.selected?.detail=="一致"{compare.reset()}
            startIfReady()
        }
        .task(id:mode.rawValue+"|"+a+"|"+b){
            #if !PLAYBACK_CHECK
            do{try await Task.sleep(nanoseconds:80_000_000);startIfReady()}catch{}
            #endif
        }
        .onDisappear{worker.stop()}
    }
}
