import SwiftUI
import UniformTypeIdentifiers
import AVFoundation

struct CorrectionPanel:View {
    let item:Item
    let links:Inputs
    let save:(Trace,URL?)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var file:URL?
    @State private var start=""
    @State private var end=""
    @State private var problem=""
    @State private var checking=false
    private func choose() {
        let p=NSOpenPanel()
        p.allowedContentTypes=Inputs.formats.compactMap{UTType(filenameExtension:$0)}
        p.prompt="选择实际原片"
        guard p.runModal() == .OK,let url=p.url else{return}
        file=url;problem=""
    }
    @MainActor private func apply(){
        guard let url=file else{problem="请先选择原片。";return}
        checking=true
        Task {
            defer {checking=false}
            do{
                guard !links.refs.contains(url),
                      !links.library.contains(where:{$0.lastPathComponent==url.lastPathComponent && $0 != url})
                else{throw Problem("粗剪或另一份同名原片已关联，请先核对文件。")}
                let duration=try await Self.length(url)
                var tr=item.trace
                try tr.confirm(url.lastPathComponent,from:start,to:end,duration:duration)
                save(tr,url);dismiss()
            }catch{problem=error.localizedDescription}
        }
    }
    static func length(_ url:URL) async throws ->Double {
        if url.pathExtension.lowercased() != "mkv" {
            let asset=AVURLAsset(url:url)
            guard let video=try await asset.loadTracks(withMediaType:.video).first else{throw Problem("未找到视频轨。")}
            return try await video.load(.timeRange).duration.seconds
        }
        let tmp=try LocalTask.temporary()
        defer{try? FileManager.default.removeItem(at:tmp)}
        let result=tmp.appendingPathComponent("probe.json")
        try await LocalTask().execute("/usr/bin/env",["ffprobe","-v","error","-protocol_whitelist","file","-select_streams","v:0","-show_entries","stream=codec_type:format=duration,start_time","-of","json","-o",result.path,url.path],in:tmp)
        struct Probe:Decodable {let streams:[[String:String]];let format:[String:String]}
        let probe=try JSONDecoder().decode(Probe.self,from:Data(contentsOf:result))
        guard probe.streams.first?["codec_type"]=="video",let total=Double(probe.format["duration"] ?? "") else{throw Problem("无法核实原片时长。")}
        return total-max(0,Double(probe.format["start_time"] ?? "") ?? 0)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14){
            Text("人工复核").font(.title3.bold())
            Text(item.cut+"  ·  "+item.span).foregroundStyle(Ink.light)
            Ink.line
            HStack{
                Button("选择原片…",action:choose)
                Text(file?.lastPathComponent ?? "尚未关联").lineLimit(1).truncationMode(.middle)
            }
            HStack{
                Text("入点");TextField("秒",text:$start)
                Text("出点");TextField("秒",text:$end)
            }.textFieldStyle(.roundedBorder)
            Text("以秒为单位。只更改当前窗口，保存项目后可恢复原判断。").font(.caption).foregroundStyle(Ink.light)
            if !problem.isEmpty {Text(problem).foregroundStyle(Ink.amber).lineLimit(4)}
            if item.trace.baseline != nil {
                Button("恢复初始判断"){var t=item.trace;t.undoDecision();save(t,nil);dismiss()}
            }
            HStack {
                Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                Spacer()
                Button("标为未匹配"){var t=item.trace;t.reject();save(t,nil);dismiss()}
                Button("确认对应",action:apply).buttonStyle(StudioButton(primary:true)).disabled(file==nil)
            }
        }.padding(20).frame(width:408).background(Ink.sidebar).disabled(checking)
        .interactiveDismissDisabled(checking)
        .onAppear{
            file=links.library.first{$0.lastPathComponent==basename(item.trace.source)}
            start=item.trace.source_in_s;end=item.trace.source_out_s
        }
    }
}
