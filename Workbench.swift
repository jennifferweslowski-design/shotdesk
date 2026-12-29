import SwiftUI
import UniformTypeIdentifiers

@MainActor final class Project:ObservableObject {
    @Published var dirty=false
    @Published var media=Inputs() {didSet{if !dirty {persistMedia()}}}
    @Published var mediaWarning=""
    private var index:LocalMedia?
    func persistMedia(){
        do {try index?.remember(media,rows:data.rows);mediaWarning=""}
        catch {mediaWarning="本机关联未保存，请检查目录权限。"}
    }
    func restoreMedia(_ url:URL,_ bytes:Data){
        let cache=LocalMedia(project:url,bytes:bytes)
        index=nil;media=cache.restore(rows:data.rows);index=cache
    }
    func forgetMedia()throws{
        try index?.forget()
        media=Inputs()
    }
    func detachMedia(){index=nil;media=Inputs();mediaWarning=""}
    @Published var data=Ledger.empty {didSet{dirty=true}}
    @Published var at=0
    @Published var title="新项目"
    @Published var stage=0
    @Published var revision=UUID()
    func replace(_ ledger:Ledger,_ name:String,stage:Int){
        at=0;data=ledger;title=name;dirty=false;self.stage=stage;revision=UUID()
    }
    func save()->Bool {
        let dialog=NSSavePanel()
        dialog.allowedContentTypes=[.json]
        dialog.nameFieldStringValue=title.hasSuffix(".json") ? title : "镜头记录.json"
        guard dialog.runModal() == .OK,let url=dialog.url else{return false}
        do {
            let bytes=try data.encoded()
            try bytes.write(to:url,options:.atomic)
            guard try Data(contentsOf:url)==bytes else{throw Problem("保存后校验失败。")}
            title=url.lastPathComponent;dirty=false
            index=LocalMedia(project:url,bytes:bytes);persistMedia()
            return true
        }catch{NSAlert(error:error).runModal();return false}
    }
    func mayLeave()->Bool {
        guard dirty else{return true}
        let alert=NSAlert()
        alert.messageText="保存当前镜头记录？"
        alert.informativeText="未保存的机位、场记和反查更新会丢失。"
        for name in ["保存","取消","放弃更改"] {alert.addButton(withTitle:name)}
        switch alert.runModal(){
        case .alertFirstButtonReturn:return save()
        case .alertThirdButtonReturn:return true
        default:return false
        }
    }
    func binding()->Binding<Shot>{
        let index=at,stamp=revision
        return Binding(get:{self.data.shots.indices.contains(index) ? self.data.shots[index] : self.data.shots[0]},
                       set:{if self.revision==stamp && self.data.shots.indices.contains(index) {self.data.shots[index]=$0}})
    }
}

private struct Floor:View {
    @Binding var g:Layout
    let previous:Layout?
    @State private var active=0
    private let labels=["甲","乙","机位","瞄点","墙端"]
    private let paths:[WritableKeyPath<Layout,[Double]>]=[\.a,\.b,\.c,\.p,\.w]
    private func pin(_ i:Int,_ scale:CGFloat)->some View {
        let point=g[keyPath:paths[i]]
        return ZStack {
            Circle().fill(i<2 ? Ink.amber : (i==4 ? .gray : Ink.mint))
            Circle().stroke(.white,lineWidth:i==active ? 3:1)
            Text(labels[i]).font(.system(size:12,weight:.bold)).foregroundStyle(.black)
        }
        .frame(width:37,height:37)
        .position(x:point[0]*scale,y:point[1]*scale)
        .gesture(DragGesture(minimumDistance:0,coordinateSpace:.named("floor")).onChanged{ event in
            active=i
            let x=(event.location.x/scale).rounded(),y=(event.location.y/scale).rounded()
            g[keyPath:paths[i]]=[min(515,max(25,x)),min(296,max(24,y))]
        })
    }
    private var drawing:some View {
        GeometryReader { proxy in
            let s=proxy.size.width/540
            ZStack(alignment:.topLeading){
                Canvas{ctx,_ in
                    ctx.scaleBy(x:s,y:s)
                    func line(_ u:[Double],_ v:[Double],_ color:Color,_ thickness:CGFloat=1,_ dash:[CGFloat]=[]){
                        var path=Path()
                        path.move(to:CGPoint(x:u[0],y:u[1]))
                        path.addLine(to:CGPoint(x:v[0],y:v[1]))
                        ctx.stroke(path,with:.color(color),style:StrokeStyle(lineWidth:thickness,dash:dash))
                    }
                    for n in stride(from:0.0,through:540,by:27){
                        line([n,0],[n,320],.white.opacity(0.09))
                        if n<320{line([0,n],[540,n],.white.opacity(0.09))}
                    }
                    if g.p != g.c {
                        var cone=Path()
                        cone.move(to:CGPoint(x:g.c[0],y:g.c[1]))
                        for d in [g.direction-g.half,g.direction+g.half] {
                            cone.addLine(to:CGPoint(x:g.c[0]+1000*cos(d),y:g.c[1]+1000*sin(d)))
                        }
                        cone.closeSubpath()
                        ctx.fill(cone,with:.color(Ink.mint.opacity(0.16)))
                        line(g.c,g.p,Ink.mint,2,[6,4])
                    }
                    line(g.a,g.b,Ink.amber,2,[4,4])
                    if g.useWall {line([g.w[0],0],g.w,.white,6)}
                }
                ForEach(0..<(g.useWall ? 5:4),id:\.self){i in pin(i,s)}
            }.coordinateSpace(name:"floor")
        }
        .aspectRatio(540.0/320,contentMode:.fit)
        .background(Ink.panel)
        .clipShape(RoundedRectangle(cornerRadius:12))
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack{
                Label("固定机位",systemImage:"viewfinder").font(.headline)
                Spacer()
                Toggle("隔墙",isOn:$g.useWall)
                Button("复位"){g=Layout()}
            }
            drawing
            HStack {
                Text("水平视角  \(Int(g.angle))°").monospacedDigit()
                Slider(value:$g.angle,in:20...120,step:1)
            }
            HStack {
                Picker("点位",selection:$active) {
                    ForEach(0..<5,id:\.self){i in Text(labels[i]).tag(i)}
                }.labelsHidden().frame(width:84)
                ForEach(0..<2,id:\.self){i in
                    let value=Binding<Double>(get:{g[keyPath:paths[active]][i]},set:{g[keyPath:paths[active]][i]=$0})
                    Stepper("\(i==0 ? "X":"Y") \(Int(value.wrappedValue))",value:value,in:0...(i==0 ? 540:320),step:1).monospacedDigit()
                }
            }
            Text("甲 · \(g.visible(g.a))　 乙 · \(g.visible(g.b))　｜　\(g.relation)").font(.headline)
            if let previous,g.crossed(from:previous) {
                Label("机位跨过了上一镜的甲乙轴线，请检查银幕方向。",systemImage:"arrow.left.arrow.right").foregroundStyle(Ink.amber)
            }
            Text("拖动圆点调整布置。视锥只表示方向，遮挡按同一高度估算。").font(.callout).foregroundStyle(Ink.light)
        }
    }
}

struct Workbench:View {
    @ObservedObject var project:Project
    @Binding var shot:Shot
    @State private var removeShot=false
    @State private var deleteNumber:Int?
    @State private var problem=""
    var shots:[Shot] {project.data.shots}
    private func add(_ same:Bool){
        project.data.add(copying:same ? project.at:nil)
        project.at=shots.count-1
    }
    private func fileName()->String?{
        let panel=NSOpenPanel()
        panel.allowedContentTypes=[.movie,.audiovisualContent,.data]
        guard panel.runModal() == .OK else{return nil}
        return panel.url?.lastPathComponent
    }
    private func export(){
        let dialog=NSSavePanel()
        dialog.allowedContentTypes=[.commaSeparatedText];dialog.nameFieldStringValue="现场场记.csv"
        guard dialog.runModal() == .OK,let url=dialog.url else{return}
        do{try project.data.slateCSV().write(to:url,atomically:true,encoding:.utf8)}
        catch{problem=error.localizedDescription}
    }
    private var sidebar:some View {
        VStack(alignment:.leading,spacing:10){
            HStack {
                Text("分镜 · \(shots.count)").font(.headline)
                Spacer()
                Button{add(false)}label:{Label("新镜",systemImage:"plus")}.buttonStyle(StudioButton(primary:true,tight:true))
            }
            ScrollViewReader {reader in
                ScrollView{
                    LazyVStack(spacing:5){
                        ForEach(shots.indices,id:\.self){i in
                            let s=shots[i]
                            Button{project.at=i} label:{
                                VStack(alignment:.leading,spacing:5){
                                    Text(s.code.isEmpty ? "未编号" : s.code).font(.headline).lineLimit(1)
                                    Text(s.intent.isEmpty ? "未填镜头任务" : s.intent).lineLimit(2)
                                    Text("\(s.takes.count) 条 · 好条 \(s.good.count)"+(s.flags.isEmpty ? "" : "  /  待确认")).font(.caption).foregroundStyle(s.flags.isEmpty ? Ink.mint : Ink.muted)
                                }.padding(11).frame(maxWidth:.infinity,alignment:.leading)
                                .background(RoundedRectangle(cornerRadius:9).fill(project.at==i ? Ink.amber.opacity(0.115) : Ink.panel))
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain).id(i)
                        }
                    }
                }.onChange(of:project.at){i in reader.scrollTo(i)}
            }
            Ink.line
            Button{add(true)}label:{Label("沿用机位新建",systemImage:"plus.square.on.square")}.buttonStyle(StudioButton(selected:true))
            Button(role:.destructive){removeShot=true}label:{Label("移除本镜",systemImage:"trash")}.buttonStyle(StudioButton()).disabled(shots.count==1)
        }.padding(16).frame(width:236).background(Ink.sidebar)
    }
    private var plan:some View {
        HStack(alignment:.top,spacing:18){
            Floor(g:$shot.geo,previous:project.at>0 ? shots[project.at-1].geo:nil).frame(minWidth:360,maxWidth:660)
            VStack(alignment:.leading,spacing:12){
                Text("场号 / 镜号").font(.headline)
                TextField("例如 S03-02",text:$shot.code)
                if shot.code.isEmpty || shots.filter({$0.code==shot.code}).count>1 {
                    Text("请填写唯一的场镜号").foregroundStyle(Ink.amber)
                }
                Text("镜头任务").font(.headline)
                TextField("这一镜让观众知道什么？",text:$shot.intent,axis:.vertical).lineLimit(2...5)
                Text("动作与衔接").font(.headline)
                TextField("进出画、接点、停留、声音",text:$shot.action,axis:.vertical).lineLimit(3...6)
                Text("待补拍 / 待确认").font(.headline)
                TextField("还缺什么画面？",text:$shot.pickup,axis:.vertical).lineLimit(2...4)
                Button{project.stage=1}label:{Label("开始记条",systemImage:"arrow.right.circle")}.buttonStyle(StudioButton(primary:true))
            }.padding(16).background(Ink.sidebar,in:RoundedRectangle(cornerRadius:10)).frame(minWidth:235,idealWidth:280,maxWidth:330)
        }
    }
    private func optional(_ path:WritableKeyPath<Shot,String?>)->Binding<String>{
        Binding(get:{shot[keyPath:path] ?? ""},set:{shot[keyPath:path]=$0})
    }
    private func record(_ rate:String){
        shot.record(rate)
    }
    private func takeRow(_ take:Take)->some View {
        func field(_ k:WritableKeyPath<Take,String>)->Binding<String>{
            Binding(get:{shot.takes.first{$0.number==take.number}?[keyPath:k] ?? ""},
                    set:{new in if let i=shot.takes.firstIndex(where:{$0.number==take.number}){shot.takes[i][keyPath:k]=new}})
        }
        return HStack {
            Tag(name:"T\(take.number)",color:take.rate=="好条" ? Ink.mint:Ink.light).frame(minWidth:36)
            Picker("评价",selection:field(\.rate)){
                ForEach(["好条","备选","需重拍","候选"],id:\.self){Text($0)}
            }.labelsHidden().frame(width:95)
            TextField("原片名",text:field(\.file))
            Button("选片"){if let name=fileName(){field(\.file).wrappedValue=name}}
            TextField("备注",text:field(\.note))
            Button("移除"){deleteNumber=take.number}
        }.padding(10).background(RoundedRectangle(cornerRadius:8).fill(take.rate=="好条" ? Ink.mint.opacity(0.085) : Ink.panel))
    }
    private var slate:some View {
        VStack(alignment:.leading,spacing:13){
            HStack{
                Text(shot.code).font(.title2.bold())
                Text(shot.intent).lineLimit(2)
                Spacer()
                Button{export()}label:{Label("导出场记 CSV",systemImage:"square.and.arrow.up")}.buttonStyle(StudioButton(selected:true))
            }
            if !shot.action.isEmpty {Text(shot.action).foregroundStyle(Ink.light)}
            HStack{
                Text("待补拍")
                TextField("输入待办，补拍后清空",text:$shot.pickup)
            }
            Divider()
            Text("下一条　T\(shot.next)").font(.headline)
            HStack{
                TextField("原片文件名，可稍后补",text:optional(\.draftClip))
                Button("选片填名"){if let name=fileName(){shot.draftClip=name}}
                TextField("表演、声音、连续性",text:optional(\.draftNote))
            }
            HStack(spacing:12){
                Button{record("好条")}label:{Label("好条",systemImage:"checkmark.circle")}.buttonStyle(StudioButton(primary:true))
                Button("备选"){record("备选")}.buttonStyle(StudioButton(selected:true))
                Button("需重拍"){record("需重拍")}.buttonStyle(StudioButton())
                Spacer()
                Text("已记 \(shot.takes.count) 条 · 圈选 \(shot.good.count)").foregroundStyle(Ink.light)
            }.controlSize(.large)
            if !shot.flags.isEmpty{Text(shot.flags).foregroundStyle(Ink.amber)}
            ForEach(shot.takes.reversed(),id:\.number){take in takeRow(take)}
        }
    }
    var body:some View {
        HStack(spacing:0){
            sidebar
            Divider()
            ScrollView {
                Group {if project.stage==0 {plan} else {slate}}
                    .frame(maxWidth:.infinity,alignment:.leading).padding(18)
            }.id("\(project.at)-\(project.stage)")
        }.textFieldStyle(.roundedBorder)
        .alert("移除本镜及其全部记录？",isPresented:$removeShot){
            Button("取消",role:.cancel){}
            Button("移除",role:.destructive){
                let old=project.at
                project.at=max(0,old-1)
                project.data.shots.remove(at:old)
                project.revision=UUID()
            }
        }
        .alert("移除 T\(deleteNumber ?? 0)？后续条号不变。",isPresented:Binding(get:{deleteNumber != nil},set:{if !$0{deleteNumber=nil}}),presenting:deleteNumber){ number in
            Button("取消",role:.cancel){}
            Button("移除",role:.destructive){shot.remove(number:number)}
        }
        .alert("导出失败",isPresented:Binding(get:{!problem.isEmpty},set:{_ in problem=""})){Button("好"){}}message:{Text(problem)}
    }
}
