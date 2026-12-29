import SwiftUI
import AVKit
import UniformTypeIdentifiers

@main @MainActor
final class Desk: NSObject,NSApplicationDelegate,NSWindowDelegate {
    let project=Project()
    var window:NSWindow!
    static func main(){
        let app=NSApplication.shared,delegate=Desk()
        #if PLAYBACK_CHECK
        app.setActivationPolicy(.prohibited)
        DispatchQueue.main.asyncAfter(deadline:.now()+150){print("FAIL · timeout");exit(2)}
        #else
        app.setActivationPolicy(.regular)
        #endif
        app.delegate=delegate
        withExtendedLifetime(delegate){app.run()}
    }
    func applicationDidFinishLaunching(_ notification:Notification){
        let bar=NSMenu()
        func submenu(_ name:String)->NSMenu{
            let parent=bar.addItem(withTitle:name,action:nil,keyEquivalent:"")
            let menu=NSMenu(title:name);parent.submenu=menu
            return menu
        }
        let app=submenu("镜头交接台")
        app.addItem(withTitle:"退出镜头交接台",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let file=submenu("文件")
        file.addItem(withTitle:"保存记录…",action:#selector(save),keyEquivalent:"s").target=self
        file.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        let edit=submenu("编辑")
        for (name,cmd,key) in [("撤销","undo:","z"),("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.addItem(withTitle:name,action:Selector(cmd),keyEquivalent:key)
        }
        let view=submenu("显示")
        let full=view.addItem(withTitle:"切换全屏",action:#selector(NSWindow.toggleFullScreen(_:)),keyEquivalent:"f")
        full.keyEquivalentModifierMask=[.control,.command]
        NSApp.mainMenu=bar
        window=NSWindow(contentRect:NSRect(x:0,y:0,width:1270,height:774),styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
        window.title="镜头交接台 · ShotDesk 0.6"
        window.appearance=NSAppearance(named:.darkAqua)
        window.titlebarAppearsTransparent=true
        window.titleVisibility = .hidden
        window.backgroundColor=NSColor(red:0.096,green:0.103,blue:0.119,alpha:1)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.isReleasedWhenClosed=false
        window.delegate=self
        window.contentView=NSHostingView(rootView:Panel(project:project))
        window.contentMinSize=NSSize(width:984,height:630)
        #if PLAYBACK_CHECK
        window.contentView?.layoutSubtreeIfNeeded()
        #else
        window.center();window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        #endif
    }
    @objc func save(){_ = project.save()}
    func windowShouldClose(_ sender:NSWindow)->Bool{
        guard project.mayLeave() else{return false}
        project.dirty=false;return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool{true}
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply{
        project.mayLeave() ? .terminateNow : .terminateCancel
    }
}

struct Panel: View {
    @State private var audit=Audit(shots:[],rows:[])
    func refresh(_ result:Audit){
        issueIndex=0;issues=IssueGroup.collect(result.items)
        audit=result;clips=RangeClip.group(result.items);listID=UUID()
        mode=Set(result.items.map(\.cut)).count>1 ? .diff:.ranges
    }
    @ObservedObject var project:Project
    @State private var started=false
    @State private var origin=""
    @State private var cut=""
    @State private var scope=Scope.all
    @State private var mode=TimelineMode.ranges
    @State private var issueIndex=0
    @State private var issues=[IssueGroup]()
    func focusIssue(_ index:Int,automatic:Bool=false) {
        clearPlayback()
        guard issues.indices.contains(index) else{return}
        issueIndex=index
        let item=issues[index].preview
        if !automatic || links.refs.contains(where:{$0.lastPathComponent==item.cut}) {preview(item)}
    }
    @State private var clips=[RangeClip]()
    @State private var listID=UUID()
    @State private var error=""
    @State private var notice=""
    @State private var draft=Inputs()
    private var links:Inputs {
        get {project.media}
        nonmutating set {project.media=newValue}
    }
    @State private var mediaStatus=""
    func reconnect(){
        compare.pause()
        let panel=NSOpenPanel()
        panel.canChooseDirectories=true;panel.allowsMultipleSelection=true
        panel.prompt="关联素材";panel.message="只补齐名称唯一的缺失文件，跳过重名。请确认所选文件夹属于本项目。"
        guard panel.runModal() == .OK else{return}
        do{
            let files=try Inputs.collect(panel.urls)
            var updated=links
            let n=updated.reconnect(files,rows:project.data.rows)
            links=updated
            mediaStatus="本次补齐 "+String(n)+" 个文件，重名和已关联项已跳过。"
            if n>0 {clearPlayback();listID=UUID();if mode == .issues{focusIssue(issueIndex,automatic:true)}}
        }catch{self.error=error.localizedDescription}
    }
    func forget(){
        do{
            try project.forgetMedia()
            compare.reset(purge:true);draft=Inputs();mediaStatus="已清除本项目的本机关联。"
        }catch{self.error=error.localizedDescription}
    }
    @State private var sheet=false
    @State private var correction:Item?
    func update(_ item:Item,_ trace:Trace,_ file:URL?) {
        guard project.data.rows.indices.contains(item.id) else{return}
        do{
            var copy=project.data
            copy.rows[item.id]=trace
            _=try copy.encoded()
            let checked=Audit(shots:copy.shots,rows:copy.rows)
            if file != nil && !checked.items[item.id].comparable {throw Problem("原片名不唯一，请先修正场记。")}
            project.data=copy
            if let file,!links.library.contains(file){links.library.append(file)}
            audit=checked;clips=RangeClip.group(checked.items);listID=UUID()
            clearPlayback()
            let row=checked.items[item.id]
            issues=IssueGroup.collect(checked.items)
            issueIndex=min(issueIndex,max(issues.count-1,0))
            if mode == .issues {
                focusIssue(issueIndex,automatic:true)
            } else if filtered.contains(where:{$0.id==item.id}),links.refs.contains(where:{$0.lastPathComponent==row.cut}){preview(row)}
            notice="已更新当前窗口 · ⌘S 保存项目"
        }catch{self.error=error.localizedDescription}
    }
    @StateObject private var job=LocalTask()
    @StateObject private var compare=Comparison()
    var cuts:[String] {Set(audit.items.map(\.cut)).sorted()}
    var filtered:[Item] {audit.items.filter{(cut.isEmpty || $0.cut==cut) && scope.includes($0)}}
    func pick(_ types:[UTType])->URL?{
        let dialog=NSOpenPanel()
        dialog.allowedContentTypes=types
        dialog.allowsMultipleSelection=false
        guard dialog.runModal() == .OK else{return nil}
        return dialog.url
    }
    func read(_ url:URL)throws->Data {
        guard url.isFileURL,let bytes=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize,bytes<=12_000_000
        else {throw Problem("请选择不超过 12 MB 的记录。")}
        return try Data(contentsOf:url)
    }
    func clearPlayback(){compare.reset();notice=""}
    func clearFiles(){
        compare.reset(purge:true);project.detachMedia();draft=Inputs();notice="";mediaStatus=""
    }
    var freshDemo:Bool {project.title=="合成示例" && !project.dirty}
    func trace(){
        let inputs=draft,stamp=project.revision,newProject=freshDemo
        Task { @MainActor in
            do{
                let next=try await job.trace(inputs,ledger:newProject ? .empty : project.data)
                guard stamp==project.revision else{sheet=false;return}
                clearFiles()
                links=inputs;draft=inputs;mediaStatus=job.report
                if newProject{project.replace(.empty,"新项目",stage:2)}
                project.data=next
                origin="BinQuery · 本地反查 · " + String(inputs.library.count) + " 个原片"
                refresh(Audit(shots:next.shots,rows:next.rows))
                cut="";scope = .all;sheet=false
            }catch is CancellationError {sheet=false}
            catch{sheet=false;self.error=error.localizedDescription}
        }
    }
    func load(_ url:URL,example:Bool=false){
        do {
            let bytes=try read(url)
            let project=try Ledger.load(bytes)
            guard self.project.mayLeave() else{return}
            self.project.replace(project,example ? "合成示例" : url.lastPathComponent,stage:project.rows.isEmpty ? 0:2)
            clearFiles()
            if example {
                func clips(_ names:[String])->[URL]{names.compactMap{Bundle.main.url(forResource:$0,withExtension:"mp4")}}
                links=Inputs(refs:clips(url.lastPathComponent=="FrameDemo.json" ? ["CutA","CutC"]:["CutA","CutB"]),library:clips(["Take01","Take02"]))
            }else{self.project.restoreMedia(url,bytes)}
            origin="随项目保存的反查结果";cut="";scope = .all
            refresh(Audit(shots:project.shots,rows:project.rows))
            clearPlayback()
            if example && url.lastPathComponent=="IssueDemo.json" {
                mode = .issues
                focusIssue(0,automatic:true)
            }
        }catch{self.error=error.localizedDescription}
    }
    func sample(){
        guard let u=Bundle.main.url(forResource:"Example",withExtension:"json") else {error="未找到演示记录";return}
        load(u,example:true)
    }
    func replaceTrace(){
        guard let u=pick([.commaSeparatedText,.plainText]) else{return}
        do{
            var copy=project.data
            try copy.importTrace(read(u))
            _ = try copy.encoded()
            if !project.data.rows.isEmpty {
                let ask=NSAlert()
                ask.messageText="替换当前反查表？"
                ask.informativeText="会用新导入的 \(copy.rows.count) 个窗口替换已有结果。磁盘上的原项目不变。"
                ask.addButton(withTitle:"替换");ask.addButton(withTitle:"取消")
                guard ask.runModal() == .alertFirstButtonReturn else{return}
            }
            project.data=copy
            refresh(Audit(shots:copy.shots,rows:copy.rows));origin=u.lastPathComponent
            cut="";clearPlayback()
            // A user-supplied CSV never grants permission to open paths in it.
            clearFiles();scope = .all
        }catch{self.error=error.localizedDescription}
    }
    func export(_ rows:[Item]?=nil){
        let dialog=NSSavePanel()
        dialog.allowedContentTypes=[.plainText];dialog.nameFieldStringValue="复核清单.txt"
        guard dialog.runModal() == .OK,let url=dialog.url else{return}
        do{
            try audit.report(rows ?? filtered).write(to:url,atomically:true,encoding:.utf8)
            notice="已导出 "+url.lastPathComponent
        }catch{self.error=error.localizedDescription}
    }
    func preview(_ item:Item,relink:Bool?=nil){
        guard item.canSeek else{return}
        let types=Inputs.formats.compactMap{UTType(filenameExtension:$0)}
        if relink==false || !links.refs.contains(where:{$0.lastPathComponent==item.cut}){
            guard let chosen=pick(types) else{return}
            guard chosen.lastPathComponent==item.cut else{error="请选取 "+item.cut;return}
            links.refs.removeAll{$0.lastPathComponent==item.cut};links.refs.append(chosen)
        }
        let name=basename(item.trace.source)
        if relink==true && item.comparable {
            guard let chosen=pick(types) else{return}
            guard chosen.lastPathComponent==name else{error="请选取 "+name;return}
            links.library.removeAll{$0.lastPathComponent==name};links.library.append(chosen)
        }
        guard let ref=links.refs.first(where:{$0.lastPathComponent==item.cut}) else{return}
        let src=links.library.first(where:{$0.lastPathComponent==name})
        compare.show(item,reference:ref,source:src)
    }
    var header:some View {
        StudioHeader(project:project,fresh:{
            guard project.mayLeave() else{return}
            cut="";origin="";clearFiles();scope = .all
            project.replace(.empty,"新项目",stage:0)
        },example:sample,frameDemo:{if let u=Bundle.main.url(forResource:"FrameDemo",withExtension:"json"){load(u,example:true)}},issueDemo:{if let u=Bundle.main.url(forResource:"IssueDemo",withExtension:"json"){load(u,example:true)}},open:{if let u=pick([.json]){load(u)}},save:{_=project.save()},lookup:{
            compare.pause()
            if !freshDemo && draft.library.isEmpty && !links.library.isEmpty {
                draft=links
            }
            sheet=true
        },csv:replaceTrace,reconnect:reconnect,forget:forget)
    }
    var body:some View {
        VStack(spacing:0){
            header
            Divider()
            if !project.mediaWarning.isEmpty {Text(project.mediaWarning).foregroundStyle(Ink.amber)}
            if project.stage != 2 {
                Workbench(project:project,shot:project.binding()).id(project.revision)
            }else{
                review
            }
        }
        .frame(minWidth:984,minHeight:630).background(Ink.base).foregroundStyle(Ink.text).tint(Ink.amber).preferredColorScheme(.dark)
        .onAppear{if !started {started=true;sample()}}
        .onChange(of:project.stage){stage in
            clearPlayback()
            if stage==2{let keepIssues=mode == .issues;refresh(Audit(shots:project.data.shots,rows:project.data.rows));if keepIssues{mode = .issues;focusIssue(0,automatic:true)}}
        }
        .onChange(of:cut){_ in clearPlayback()}
        .onChange(of:mode){value in if value == .issues {focusIssue(issueIndex,automatic:true)} else {clearPlayback()}}
        .onChange(of:scope){_ in clearPlayback()}
        .sheet(item:$correction){ item in
            CorrectionPanel(item:item,links:links){updated,file in update(item,updated,file)}
        }
        .sheet(isPresented:$sheet){
            LookupSheet(inputs:$draft,job:job,replaces:!project.data.rows.isEmpty,freshDemo:freshDemo,run:trace,cancel:{sheet=false})
        }
        #if PLAYBACK_CHECK
        .task {
            try? await Task.sleep(nanoseconds:400_000_000)
            setbuf(stdout,nil);print("Starting lookup test")
            do{
                let demo=try await job.trace(links,ledger:project.data)
                precondition(job.report.contains("复用 0/2"))
                let warm=try await job.trace(links,ledger:project.data)
                let a=try demo.encoded(),b=try warm.encoded()
                precondition(a==b && job.report.contains("复用 2/2"))
                try job.clearIndex()
                let testFolder=URL(fileURLWithPath:ProcessInfo.processInfo.environment["SHOTDESK_TEST_CACHE"]!)
                let files=try FileManager.default.contentsOfDirectory(atPath:testFolder.path)
                precondition(files.isEmpty)
                let issueFile=Bundle.main.url(forResource:"IssueDemo",withExtension:"json")!
                let issuesDemo=try Ledger.load(read(issueFile))
                let sampleGroups=IssueGroup.collect(Audit(shots:issuesDemo.shots,rows:issuesDemo.rows).items)
                preview(sampleGroups[0].preview)
                for _ in 0..<120 {
                    if compare.cutReady {break}
                    try await Task.sleep(nanoseconds:100_000_000)
                }
                precondition(compare.cutReady && !compare.pairReady && compare.timing?.out_s=="2.0")
                compare.seek(0.75)
                try await Task.sleep(nanoseconds:350_000_000)
                precondition(abs(compare.cut.currentTime().seconds-1.5)<0.04)
                print("PASS · native index reuse, clear, continuous range and seek into second window")
                let bad=Inputs(refs:[links.refs[0]],library:[links.refs[0]])
                do{try bad.validate();fatalError("accepted overlap")}catch is Problem{}
                let dup=Inputs(refs:links.refs,library:[links.library[0],links.library[0]])
                do{try dup.validate();fatalError("accepted duplicate")}catch is Problem{}
                let results=Audit(shots:demo.shots,rows:demo.rows)
                let plan=try XMLPlan(clips:RangeClip.group(results.items.filter{$0.cut=="CutA.mp4"}),ref:links.refs[0],sources:links.library)
                let (xml,stats)=try await job.makeXML(plan)
                precondition(stats==[1,0,48] && String(decoding:xml,as:UTF8.self).contains("Take01.mp4"))
                print("PASS · embedded XML exporter",stats)
                precondition(results.items.map(\.verdict)==[.same,.same,.different,.different])
                for i in [3,0,1,2]{
                    let item=results.items[i]
                    preview(item)
                    try await verifyPair(item)
                }
                compare.seek(0.5)
                try await Task.sleep(nanoseconds:350_000_000)
                guard abs(compare.cut.currentTime().seconds-0.5)<0.04,abs(compare.original.currentTime().seconds-2.5)<0.04 else{throw Problem("粗剪与原片拖动定位失败")}
                var tr=results.items[0].trace
                tr.source="CutB.mp4";tr.source_in_s="0";tr.source_out_s="1"
                let pair=Item(id:0,trace:tr,verdict:.open,detail:"替换",canSeek:true)
                compare.show(pair,reference:links.refs[0],source:links.refs[1],versions:true)
                try await verifyPair(pair)
                compare.seek(0.75)
                try await Task.sleep(nanoseconds:350_000_000)
                guard compare.versionPair,abs(compare.cut.currentTime().seconds-0.75)<0.04,abs(compare.original.currentTime().seconds-0.75)<0.04 else{throw Problem("版本对照拖动定位失败")}
                print("PASS · offline lookup, four source pairs, version pair, playback and linked seeking")
                let demoC=Bundle.main.url(forResource:"CutC",withExtension:"mp4")!
                try await verifySync(links.refs[0],demoC,start:0,end:2,otherStart:0,otherEnd:3,hint:0.5,delta:12)
                load(issueFile,example:true)
                try await Task.sleep(nanoseconds:600_000_000)
                precondition(mode == .issues && issues.count==2 && compare.timing?.out_s=="2.0")
                for id in [0,1,2] {
                    let item=issues[0].rows[0]
                    precondition(item.id==id)
                    var t=item.trace
                    t.reject()
                    update(item,t,nil)
                    try await Task.sleep(nanoseconds:200_000_000)
                    precondition(issues.flatMap(\.rows).count==2-id)
                    if id<2 {precondition(compare.selected?.id==id+1)}
                }
                precondition(compare.selected==nil && project.dirty)
                print("PASS · issue demo loaded, queue advances after decisions, empty queue clears playback")
                clearFiles();exit(0)
            }catch{print("FAIL",error.localizedDescription,compare.note);clearFiles();exit(2)}
        }
        #endif
        .onDisappear{job.stop();clearFiles()}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)){_ in job.stop();clearFiles()}
        .alert("请核对文件",isPresented:Binding(get:{!error.isEmpty},set:{_ in error=""})){Button("好"){error=""}} message:{Text(error)}
    }
    #if PLAYBACK_CHECK
    @MainActor func verifySync(_ a:URL,_ b:URL,start:Int,end:Int,otherStart:Int,otherEnd:Int,hint:Double,delta:Int) async throws {
        let t=Trace(source:b.lastPathComponent,reference:a.lastPathComponent,in_s:String(start),out_s:String(end),status:"review",source_in_s:String(otherStart),source_out_s:String(otherEnd))
        let pair=Item(id:0,trace:t,verdict:.open,detail:"修剪",canSeek:true)
        compare.show(pair,reference:a,source:b,versions:true,hint:hint)
        for _ in 0..<240 {
            if compare.pairReady {break}
            try await Task.sleep(nanoseconds:100_000_000)
        }
        guard compare.locked,let sync=compare.alignment,sync.delta==delta else{throw Problem("未锁定正确偏移")}
        func check(_ x:Int) async throws{
            try await Task.sleep(nanoseconds:300_000_000)
            guard abs(compare.cut.currentTime().seconds*24-Double(x))<0.1,
                  abs(compare.original.currentTime().seconds*24-Double(x+delta))<0.1 else{throw Problem("跨帧定位失败")}
        }
        try await check(sync.first)
        compare.step(1);try await check(sync.first+1)
        compare.step(-1);try await check(sync.first)
        compare.seek(1);try await check(sync.limit-1)
        compare.seek(0.5);try await check((sync.first+sync.limit)/2)
        compare.play()
        try await Task.sleep(nanoseconds:660_000_000)
        let left=compare.cut.currentTime().seconds
        let right=compare.original.currentTime().seconds
        print("sync sample",left,right,"observed",(right-left)*24,"target",delta,"rates",compare.cut.rate,compare.original.rate)
        guard left>Double(sync.first)/24+0.1,abs((right-left)*24-Double(delta))<0.5 else{throw Problem("联动播放启动过慢或偏移错误")}
        compare.pause()
        compare.toggleLock()
        guard !compare.locked,compare.timing?.out_s==t.out_s else{throw Problem("未恢复原始范围")}
        compare.toggleLock();try await check(sync.first)
        print("PASS · frame sync, steps, scrub, playback, full span",a.lastPathComponent,b.lastPathComponent,delta,sync.limit-sync.first)
    }
    @MainActor func verifyPair(_ item:Item) async throws{
        for _ in 0..<200{
            if compare.pairReady{break}
            try await Task.sleep(nanoseconds:100_000_000)
        }
        let a=Double(item.trace.in_s)!,b=Double(item.trace.source_in_s)!
        guard compare.pairReady,compare.cut.currentItem?.status == .readyToPlay,
            compare.original.currentItem?.status == .readyToPlay,
            abs(compare.cut.currentTime().seconds-a)<0.04,abs(compare.original.currentTime().seconds-b)<0.04
        else{throw Problem("定位检查失败")}
        compare.play()
        try await Task.sleep(nanoseconds:680_000_000)
        let x=compare.cut.currentTime().seconds-a,y=compare.original.currentTime().seconds-b
        print(item.cut,item.span,item.trace.source,x,y)
        guard x>0.1,y>0.1,abs(x-y)<0.1 else{throw Problem("同步回放失败")}
        compare.pause()
    }
    #endif
    @State private var sidebarVisible=true
    private var review:some View {
        HSplitView {
            VStack(alignment:.leading,spacing:14){
                SwitchBar(values:TimelineMode.allCases,selected:$mode){$0.rawValue}
                if !audit.items.isEmpty {
                    HStack(spacing:2) {
                        Text("已关联  \(links.refs.count) 粗剪 · \(links.library.count) 原片").font(.caption).foregroundStyle(Ink.light)
                        Spacer()
                        Button(action:reconnect){Label("补齐素材",systemImage:"folder.badge.plus")}.buttonStyle(StudioButton(tight:true))
                    }
                    if !mediaStatus.isEmpty {Text(mediaStatus).font(.caption).foregroundStyle(Ink.light)}
                }
                if mode == .issues {
                    IssuePanel(groups:issues,index:issueIndex,notice:notice,focus:{focusIssue($0)},preview:{preview($0)},correct:{compare.pause();correction=$0},export:{export(issues.flatMap(\.rows))})
                }else if mode != .windows {
                    EditPanel(mode:mode,clips:clips,cuts:cuts,links:$project.media,compare:compare,preview:{preview($0)}).id(listID)
                }else{
                    windows
                }
            }.padding(.horizontal,15).padding(.vertical,17)
            .frame(minWidth:sidebarVisible ? 320:0,idealWidth:sidebarVisible ? 327:0,maxWidth:sidebarVisible ? 500:0,maxHeight:.infinity,alignment:.topLeading)
            .clipped().background(Ink.sidebar).accessibilityHidden(!sidebarVisible)
            SyncDeck(compare:compare,pending:audit.pending,sidebarVisible:$sidebarVisible){source in
                if let item=compare.selected {preview(item,relink:source)}
            }.frame(minWidth:630)
        }
    }
    private var windows:some View {
        VStack(alignment:.leading,spacing:12){
            Picker("版本",selection:$cut){
                Text("全部粗剪").tag("")
                ForEach(cuts,id:\.self){Text($0).tag($0)}
            }.pickerStyle(.menu)
            SwitchBar(values:Scope.allCases,selected:$scope){$0.rawValue}
            HStack{
                Text("\(filtered.count) / \(audit.items.count) 窗口").font(Ink.mono(12)).foregroundStyle(Ink.light)
                Spacer()
                SymbolAction(icon:"square.and.arrow.up",hint:"导出清单",action:{export()})
            }
            if !notice.isEmpty{Text(notice).font(.caption).foregroundStyle(Ink.light)}
            ScrollView{
                LazyVStack(alignment:.leading,spacing:9){
                    if filtered.isEmpty {Text(audit.items.isEmpty ? "请先反查本地影片":"没有符合条件的窗口").foregroundStyle(Ink.light)}
                    ForEach(filtered){x in
                        VStack(alignment:.leading,spacing:5){
                            HStack{Tag(name:x.label,color:x.comparable ? Ink.mint : Ink.amber);Spacer();Text(x.cut+x.selection).lineLimit(1).font(.caption).foregroundStyle(Ink.muted)}
                            SegmentRow(item:x,key:"",selected:x.id==compare.selected?.id){preview(x)}
                            HStack{
                                Text(x.detail).font(.caption).foregroundStyle(Ink.light).lineLimit(3).help(x.detail)
                                Spacer(minLength:1)
                                Button{compare.pause();correction=x}label:{Text("复核")}.buttonStyle(StudioButton(selected:x.trace.baseline != nil,tight:true)).disabled(!x.canSeek)
                            }
                            Ink.line
                        }
                    }
                }
            }
        }
    }
}

struct IssuePanel:View {
    let groups:[IssueGroup]
    let index:Int
    let notice:String
    let focus:(Int)->Void
    let preview,correct:(Item)->Void
    let export:()->Void
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("\(groups.count) 处 · \(groups.reduce(0){$0+$1.rows.count}) 个待核窗口").foregroundStyle(Ink.light)
                Spacer()
                SymbolAction(icon:"square.and.arrow.up",hint:"导出剩余清单",action:export)
            }
            if !notice.isEmpty {Text(notice).font(.caption).foregroundStyle(Ink.mint)}
            if groups.isEmpty {
                Text("暂无待核区间").foregroundStyle(Ink.light)
                Text("可在「逐秒窗口」查看或撤销已做的复核。").font(.caption).foregroundStyle(Ink.muted)
                Spacer()
            } else {
                HStack {
                    Button("上一处",action:{focus(index-1)}).keyboardShortcut("[",modifiers:[]).disabled(index==0)
                    Spacer()
                    Text("\(index+1) / \(groups.count)").font(Ink.mono(12))
                    Spacer()
                    Button("下一处",action:{focus(index+1)}).keyboardShortcut("]",modifiers:[]).disabled(index+1>=groups.count)
                }.buttonStyle(StudioButton(tight:true))
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(alignment:.leading,spacing:8) {
                            ForEach(Array(groups.enumerated()),id:\.element.id) { pos,g in
                                block(g,pos).id(g.id)
                            }
                        }
                    }
                    .onChange(of:groups.indices.contains(index) ? groups[index].id : -1) { id in
                        reader.scrollTo(id,anchor:.top)
                    }
                }
            }
        }
    }
    func block(_ g:IssueGroup,_ pos:Int)->some View {
        let active=pos==index,range=g.preview
        return VStack(alignment:.leading,spacing:9){
            Button{focus(pos)}label:{
                VStack(alignment:.leading,spacing:6){
                    Text(range.cut).font(.caption).lineLimit(1).truncationMode(.middle).foregroundStyle(Ink.light)
                    HStack {
                        Image(systemName:range.canSeek ? "play.circle":"exclamationmark.triangle")
                        Text(range.span).font(Ink.mono(12)).lineLimit(1)
                        Spacer()
                        Text(g.rows.count>1 ? "\(g.rows.count) 窗口":(range.issueReason ?? "")).font(.caption)
                    }.foregroundStyle(active ? Ink.amber:Ink.text)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if active {
                if !range.canSeek {Text("请先排除同名素材，重新导入。").font(.caption)}
                ForEach(g.rows){row in
                    HStack(spacing:6){
                        Button{preview(row)}label:{
                            VStack(alignment:.leading,spacing:3) {
                                Text(row.issueReason ?? "").foregroundStyle(Ink.amber)
                                Text(row.span).foregroundStyle(Ink.light)
                            }.font(.caption)
                        }.buttonStyle(.plain).disabled(!row.canSeek)
                        Spacer()
                        Button("复核"){correct(row)}.buttonStyle(StudioButton(tight:true)).disabled(!row.canSeek)
                    }
                }
            }
        }.padding(10).background(RoundedRectangle(cornerRadius:8).fill(Color.white.opacity(active ? 0.085:0.03)))
    }
}
