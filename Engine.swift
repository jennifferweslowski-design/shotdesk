import SwiftUI
import UniformTypeIdentifiers

struct Inputs {
    var refs=[URL]()
    var library=[URL]()
    static let formats:Set<String>=["mov","mkv","mp4","m4v"]
    static func collect(_ urls:[URL]) throws -> [URL] {
        var files=Set<URL>()
        for url in urls {
            if url.hasDirectoryPath {
                guard let iter=FileManager.default.enumerator(at:url,includingPropertiesForKeys:[.isRegularFileKey],options:[.skipsHiddenFiles,.skipsPackageDescendants]) else{throw Problem("无法读取素材目录。")}
                for case let child as URL in iter where formats.contains(child.pathExtension.lowercased()) {
                    if try child.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true {files.insert(child.resolvingSymlinksInPath())}
                }
            } else if formats.contains(url.pathExtension.lowercased()) { files.insert(url.resolvingSymlinksInPath()) }
        }
        return files.sorted{$0.path<$1.path}
    }
    func validate() throws {
        guard !refs.isEmpty && !library.isEmpty else{throw Problem("请分别选择粗剪和素材。")}
        guard Set(refs.map(\.path)).isDisjoint(with:library.map(\.path)) else{throw Problem("粗剪也在素材库里，请分开选择。")}
        for list in [refs,library] {
            guard Set(list.map(\.lastPathComponent)).count==list.count else{throw Problem("同一组中有重名文件，请分批反查。")}
        }
    }
}

@MainActor final class LocalTask:ObservableObject {
    static var python:String {
        let local=FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/ShotDesk/venv/bin/python3")
        return FileManager.default.isExecutableFile(atPath:local.path) ? local.path : "/usr/bin/python3"
    }
    struct CacheReport:Decodable {
        let hits,stored,skipped,total:Int
    }
    @Published var working=false
    @Published var reuse=true
    @Published var report=""
    private let cache:URL
    init(cache:URL?=nil){
        #if PLAYBACK_CHECK
        self.cache=URL(fileURLWithPath:ProcessInfo.processInfo.environment["SHOTDESK_TEST_CACHE"]!)
        #else
        self.cache=cache ?? FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("ShotDesk/SourceIndex-v1",isDirectory:true)
        #endif
    }
    func clearIndex()throws{
        guard !working else{throw Problem("请等待本次反查结束。")}
        let fm=FileManager.default
        guard fm.fileExists(atPath:cache.path) else{return}
        guard try cache.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true else{throw Problem("缓存位置异常。")}
        for file in try fm.contentsOfDirectory(at:cache,includingPropertiesForKeys:[.isRegularFileKey]) {
            let name=file.lastPathComponent
            guard name.range(of:"^[0-9a-f]{64}\\.sdi$",options:.regularExpression) != nil || name.hasPrefix(".building-") else{continue}
            guard try file.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile==true else{continue}
            try fm.removeItem(at:file)
        }
        report=""
    }
    private var child:Process?
    func stop(){if let child,child.isRunning{child.terminate()}}
    func execute(_ executable:String,_ args:[String],in folder:URL) async throws {
        let p=Process(),log=folder.appendingPathComponent("error.log")
        guard FileManager.default.createFile(atPath:log.path,contents:nil) else{throw Problem("无法创建临时文件。")}
        let h=try FileHandle(forWritingTo:log)
        defer{try? h.close()}
        p.currentDirectoryURL=folder
        p.executableURL=URL(fileURLWithPath:executable)
        p.arguments=args
        let home=FileManager.default.homeDirectoryForCurrentUser.path
        p.environment=["PATH":"/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin:"+home+"/.npm-global/bin","HOME":home,"LC_CTYPE":"UTF-8","OPENBLAS_NUM_THREADS":"1","VECLIB_MAXIMUM_THREADS":"1"]
        p.standardInput=FileHandle.nullDevice
        p.standardOutput=FileHandle.nullDevice
        p.standardError=h
        p.qualityOfService = .utility
        child=p
        defer{child=nil}
        let status:Int32 = try await withCheckedThrowingContinuation { continuation in
            p.terminationHandler={done in continuation.resume(returning:done.terminationStatus)}
            do{try p.run()}catch{p.terminationHandler=nil;continuation.resume(throwing:error)}
        }
        if p.terminationReason == .uncaughtSignal {throw CancellationError()}
        guard status==0 else {
            let message=(try? String(contentsOf:log,encoding:.utf8)) ?? ""
            throw Problem("请检查本机 Python、NumPy、FFmpeg 和素材格式。\n"+String(message.suffix(420)))
        }
    }
    static func temporary() throws -> URL {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent("ShotDesk-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        return dir
    }
    func trace(_ inputs:Inputs,ledger:Ledger) async throws -> Ledger {
        try inputs.validate()
        guard !working,let script=Bundle.main.url(forResource:"lookup",withExtension:"py") else{throw Problem("反查引擎不可用。")}
        working=true;report=""
        let started=ProcessInfo.processInfo.systemUptime
        let useCache=reuse
        defer{working=false}
        let tmp=try Self.temporary()
        defer{try? FileManager.default.removeItem(at:tmp)}
        let out=tmp.appendingPathComponent("matches.csv")
        var args=["-E","-B",script.path,"--reference"]+inputs.refs.map(\.path)
        args += ["--source"]+inputs.library.map(\.path)
        let stats=tmp.appendingPathComponent("index.json")
        args += ["--out",out.path,"--stats",stats.path]
        if useCache {args += ["--cache",cache.path]}
        try await execute(Self.python,args,in:tmp)
        var copy=ledger
        guard let size=try out.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<=12_000_000 else{throw Problem("反查结果超过 12 MB，请分批处理。")}
        try copy.importTrace(Data(contentsOf:out))
        _=try copy.encoded()
        let result=try JSONDecoder().decode(CacheReport.self,from:Data(contentsOf:stats))
        let elapsed=ProcessInfo.processInfo.systemUptime-started
        report=String(format:"反查 %.1f 秒",elapsed)
        if useCache {
            report+=" · 复用 \(result.hits)/\(result.total) 份索引"
            if result.stored>0 {report+=" · 新建 \(result.stored)"}
            if result.skipped>0 {report+=" · 未缓存 \(result.skipped)"}
        }else{report+=" · 未使用索引缓存"}
        return copy
    }
}

struct LookupSheet:View {
    @Binding var inputs:Inputs
    @ObservedObject var job:LocalTask
    let replaces:Bool
    let freshDemo:Bool
    let run:()->Void
    let cancel:()->Void
    @State private var alert=""
    @State private var cleared=false
    @State private var asking=false
    func select(_ source:Bool){
        let p=NSOpenPanel()
        p.canChooseDirectories=source;p.allowsMultipleSelection=true
        p.allowedContentTypes=Inputs.formats.compactMap{UTType(filenameExtension:$0)}
        p.prompt=source ? "选择素材" : "选择粗剪"
        guard p.runModal() == .OK else{return}
        do{
            let files=try Inputs.collect(p.urls)
            guard !files.isEmpty else{throw Problem("请选择 MOV、MP4、M4V 或 MKV。")}
            if source{inputs.library=files}else{inputs.refs=files}
            alert=""
        }catch{alert=error.localizedDescription}
    }
    func row(_ title:String,_ list:[URL],_ source:Bool)->some View {
        HStack {
            Button{select(source)}label:{Label(title,systemImage:source ? "film.stack":"film")}.buttonStyle(StudioButton(selected:true)).frame(width:122,alignment:.leading)
            Text(list.isEmpty ? (source ? "可多选或选择文件夹" : "选择一个或多个版本") : "\(list.count) 个 · "+list[0].lastPathComponent)
                .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
        }.padding(10).frame(maxWidth:.infinity,alignment:.leading).background(Ink.panel,in:RoundedRectangle(cornerRadius:9)).disabled(job.working)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:17){
            Label("本地反查",systemImage:"magnifyingglass").font(.title2.bold())
            Text("选择粗剪和候选原片。素材保留在本机，分析时只取画面。")
            row("选择粗剪…",inputs.refs,false)
            row("选择原片…",inputs.library,true)
            VStack(alignment:.leading,spacing:6){
                HStack {
                    Toggle("复用本机原片索引",isOn:$job.reuse).toggleStyle(.checkbox)
                    Spacer()
                    Button("清除索引…"){asking=true}
                }
                Text(cleared ? "已清除索引。原片和项目关联保留。" : "仅缓存画面特征，最多 512 MiB。原片有变化就重建，粗剪始终重新分析。").foregroundStyle(Ink.light).font(.caption)
            }.disabled(job.working)
            .alert("清除这台 Mac 上所有项目的原片索引？",isPresented:$asking){
                Button("取消",role:.cancel){}
                Button("清除",role:.destructive){
                    do{try job.clearIndex();alert="";cleared=true}catch{alert=error.localizedDescription}
                }
            }message:{Text("再次反查时会重新建立索引。不会删除视频、场记或项目文件。")}
            if freshDemo {Text("成功后新建项目，不带入示例场记。").foregroundStyle(.secondary)}
            else if replaces {Text("成功后替换反查结果和人工修订，保留机位与场记。需要保留修订请先另存。").foregroundStyle(.orange)}
            if !alert.isEmpty{Text(alert).foregroundStyle(.red)}
            HStack{
                if job.working {
                    ProgressView().controlSize(.small)
                    Text("BinQuery 正在比对…")
                    Spacer()
                    Button("停止"){job.stop()}
                }else{
                    Button("取消"){cancel()}.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("开始反查"){
                        do{try inputs.validate();run()}catch{alert=error.localizedDescription}
                    }.buttonStyle(StudioButton(primary:true)).keyboardShortcut(.defaultAction)
                }
            }
        }.padding(25).frame(width:510).background(Ink.sidebar).preferredColorScheme(.dark).interactiveDismissDisabled(job.working)
    }
}
