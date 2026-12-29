import Foundation

struct Problem: LocalizedError {
    var errorDescription: String?
    init(_ reason:String) { errorDescription=reason }
}

func basename(_ path:String) -> String {
    let name = path.replacingOccurrences(of:"\\",with:"/").components(separatedBy:"/").last ?? ""
    return name.precomposedStringWithCanonicalMapping
}

struct Take: Codable {
    var file,rate,note:String
    let number:Int
}
struct Shot: Codable {
    var code,intent,pickup:String
    var takes:[Take]
    var geo=Layout()
    var action=""
    var reels=["",""]
    var marks=[Mark]()
    var nextNumber:Int?
    var draftClip:String?
    var draftNote:String?
    var good:[Take] { takes.filter{$0.rate=="好条"} }
    var flags:String {
        var issues=[String]()
        if good.isEmpty {issues.append("尚无好条")}
        if takes.contains(where: { $0.file.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }) {issues.append("待补原片名")}
        if !pickup.isEmpty {issues.append(pickup)}
        return issues.joined(separator:" · ")
    }
}
struct Ledger: Codable {
    let format:String
    var shots:[Shot]
    var rows:[Trace]
    static func load(_ data:Data) throws -> Ledger {
        guard let d=try? JSONDecoder().decode(Self.self,from:data),d.format=="shotdesk-1",!d.shots.isEmpty
        else {throw Problem("请选择镜头交接台保存的项目 JSON。")}
        for shot in d.shots {
            guard shot.geo.valid, shot.reels.count==2, shot.marks.allSatisfy({["A","B"].contains($0.side) && $0.time.isFinite}) else {throw Problem("机位图或版本标记格式有误。")}
            guard shot.takes.allSatisfy({$0.number < 9007199254740991}),shot.next > (shot.takes.map(\.number).max() ?? 0),shot.next<=9007199254740991,
                  Set(shot.takes.map(\.number)).count==shot.takes.count,
                  shot.takes.allSatisfy({$0.number>0 && ["好条","备选","候选","需重拍"].contains($0.rate)})
            else {throw Problem("场记条号或评价无效。")}
        }
        try d.rows.forEach{try $0.validate()}
        return d
    }
}
struct Trace: Codable {
    var source,reference,in_s,out_s,status,source_in_s,source_out_s:String
    var selected:Bool? = nil
    var duplicate:Bool? = nil
    var baseline:Inference? = nil
    func validate() throws {
        func valid(_ a:String,_ b:String)->Bool{
            guard let x=Double(a),let y=Double(b) else{return false}
            return x>=0 && y.isFinite && y>x
        }
        if let prior=baseline {
            guard prior.source==basename(prior.source),duplicate != true,["review","unmatched"].contains(status) else{throw Problem("复核记录无效。")}
            var original=self
            original.undoDecision()
            try original.validate()
        }
        guard !basename(reference).isEmpty,valid(in_s,out_s),["review","ambiguous","unmatched","too_short"].contains(status),
              status != "review" || (!basename(source).isEmpty && valid(source_in_s,source_out_s))
        else {throw Problem("反查表包含无效的状态、文件名或时间范围。")}
    }
    static func load(_ data:Data) throws -> [Trace] {
        guard var text=String(data:data,encoding:.utf8) else{throw Problem("反查表应为 UTF-8 编码。")}
        if text.first=="\u{feff}" {text.removeFirst()}
        var table=[[String]](),row=[String](),cell=""
        enum State {case field,quoted,closed}
        var state=State.field
        func push(){row.append(cell);cell="";state = .field}
        func end(){push();if row != [""] {table.append(row)};row=[]}
        for ch in text {
            if state == .quoted {
                if ch=="\"" {state = .closed} else {cell.append(ch)}
            } else if ch=="," {push()}
            else if ch=="\r\n" || ch=="\r" || ch=="\n" {end()}
            else if ch=="\"" && state == .closed {cell.append(ch);state = .quoted}
            else if ch=="\"" && cell.isEmpty {state = .quoted}
            else if ch=="\"" || state == .closed {throw Problem("CSV 引号格式有误。")}
            else {cell.append(ch)}
        }
        guard state != .quoted else {throw Problem("CSV 引号未闭合。")}
        end()
        let keys=["source","reference","in_s","out_s","status","source_in_s","source_out_s"]
        guard let head=table.first,table.count>1,Set(keys).isSubset(of:Set(head)),Set(head).count==head.count
        else {throw Problem("需要 BinQuery trace 的完整 CSV，含原片、参考片和时间列。")}
        let fields=keys.compactMap{head.firstIndex(of:$0)}
        return try table.dropFirst().map { values in
            guard values.count==head.count else {throw Problem("CSV 列数不一致。")}
            let v=fields.map{values[$0]}
            var t=Trace(source:v[0],reference:v[1],in_s:v[2],out_s:v[3],status:v[4],source_in_s:v[5],source_out_s:v[6])
            if let i=head.firstIndex(of:"selected"){
                guard ["0","1"].contains(values[i]) else {throw Problem("selected 应为 0 或 1。")}
                t.selected=values[i]=="1"
            }
            try t.validate()
            return t
        }
    }
}
enum Verdict:String {
    case same="符合圈选", different="与圈选不同", open="未圈好条", clash="重名待核", missing="未登记", skip="未可靠匹配"
}
struct Item:Identifiable {
    let id:Int
    let trace:Trace
    let verdict:Verdict
    let detail:String
    let canSeek:Bool
    var cut:String {basename(trace.reference)}
    var span:String {"\(trace.in_s)–\(trace.out_s) 秒"}
    var source:String {
        trace.status=="review" ? "\(basename(trace.source)) · \(trace.source_in_s)–\(trace.source_out_s) 秒" : trace.status
    }
    var selection:String {trace.selected.map{$0 ? " · GUI 已选" : " · GUI 未选"} ?? ""}
}
struct Audit {
    let items:[Item]
    let pending:[String]
    init(shots:[Shot], rows:[Trace]) {
        var takes=[String:[(Int,Take)]]()
        for (i,shot) in shots.enumerated(){
            for t in shot.takes where !basename(t.file).isEmpty{
                takes[basename(t.file),default:[]].append((i,t))
            }
        }
        func collisions(_ names:[String])->Set<String> {
            Set(Dictionary(grouping:Set(names),by:basename).filter{$0.value.count>1}.keys)
        }
        let sources=collisions(rows.map(\.source)),refs=collisions(rows.map(\.reference))
        let noSlate = !rows.isEmpty && shots.count==1 && shots[0].code=="S01-01" && shots[0].takes.isEmpty && shots[0].intent.isEmpty && shots[0].action.isEmpty && shots[0].pickup.isEmpty && shots[0].geo==Layout() && shots[0].next==1 && (shots[0].draftClip ?? "").isEmpty && (shots[0].draftNote ?? "").isEmpty
        pending=shots.enumerated().compactMap{i,s in
            noSlate || s.flags.isEmpty ? nil : "\(i+1) · \(s.code)　\(s.flags)"
        }
        items=rows.enumerated().map { i,r in
            let key=basename(r.source),hits=takes[key] ?? []
            let uniqueRef = !refs.contains(basename(r.reference)) && r.duplicate != true
            func make(_ v:Verdict,_ info:String)->Item{
                Item(id:i,trace:r,verdict:v,detail:[r.decision,info].filter{!$0.isEmpty}.joined(separator:" · "),canSeek:uniqueRef)
            }
            guard r.status=="review" else{return make(.skip,"需人工找原片")}
            guard uniqueRef && !sources.contains(key) && hits.count<=1 else{return make(.clash,"文件名无法唯一对应")}
            guard let (idx,t)=hits.first else{return make(.missing,"核对场记文件名与扩展名")}
            let s=shots[idx]
            let good=s.good.map{"T\($0.number)"}.joined(separator:"、")
            let info=["\(idx+1) · \(s.code)　T\(t.number) \(t.rate)",good.isEmpty ? "" : "圈选 \(good)",s.intent,t.note]
            return make(t.rate=="好条" ? .same : (good.isEmpty ? .open : .different),info.filter{!$0.isEmpty}.joined(separator:" · "))
        }
    }
    func report(_ visible:[Item])->String{
        var lines=["镜头交接复核　｜　BinQuery 候选窗口，秒数从各媒体开头计算","全项目待办"]+pending
        lines += ["","当前筛选 · \(visible.count) 个窗口"]
        for x in visible {
            if let reason=x.issueReason {lines.append("待核 · "+reason)}
            lines += ["\(x.cut)　\(x.span)　\(x.verdict.rawValue)\(x.selection)","\(x.source)　\(x.detail)",""]
        }
        return lines.joined(separator:"\n")
    }
}

enum Scope:String,CaseIterable {
    case all="全部", uncertain="疑难", pending="待核", mismatch="选条不同"
    func includes(_ item:Item)->Bool {
        switch self {
        case .all:return true
        case .uncertain:return item.verdict == .skip || item.verdict == .clash
        case .pending:return item.verdict != .same && (item.trace.baseline==nil || !item.comparable)
        case .mismatch:return item.verdict == .different
        }
    }
}
extension Item {
    var comparable:Bool {trace.status=="review" && canSeek && verdict != .clash}
    var label:String {
        switch trace.status {
        case "ambiguous":return "多个候选"
        case "unmatched":return "未匹配"
        case "too_short":return "片段过短"
        default:return verdict.rawValue
        }
    }
}

// Keep the original inference exactly once, even after repeated corrections.
struct Inference:Codable {
    let source,status,start,end:String
    let selected:Bool?
}
extension Trace {
    var decision:String {
        guard baseline != nil else{return ""}
        return status=="review" ? "人工确认":"人工排除"
    }
    mutating func backup(){
        if baseline==nil {
            baseline=Inference(source:basename(source),status:status,start:source_in_s,end:source_out_s,selected:selected)
        }
    }
    mutating func reject(){
        backup();source="";source_in_s="";source_out_s="";status="unmatched";selected=nil
    }
    mutating func confirm(_ name:String,from:String,to:String,duration:Double)throws{
        guard name==basename(name),!name.isEmpty,duplicate != true,let a=Double(from),let b=Double(to),
              a>=0,b>a,duration.isFinite,b<=duration+0.00001 else{throw Problem("请检查原片入点、出点和时长。")}
        backup();source=name;source_in_s=String(a);source_out_s=String(b);status="review";selected=nil
    }
    mutating func undoDecision(){
        guard let prior=baseline else{return}
        source=prior.source;source_in_s=prior.start;source_out_s=prior.end;status=prior.status;selected=prior.selected
        baseline=nil
    }
}

extension Item {
    var issueReason:String? {
        if trace.baseline != nil {return nil}
        if !canSeek || verdict == .clash {return "重名待核"}
        switch trace.status {
        case "ambiguous":return "多个候选"
        case "too_short":return "片段过短"
        case "unmatched":return "未匹配"
        default:
            guard let a=Double(trace.in_s),let b=Double(trace.out_s),
                  let x=Double(trace.source_in_s),let y=Double(trace.source_out_s),b>a else{return nil}
            let speed=(y-x)/(b-a)
            return abs(speed-1)>0.001 ? String(format:"疑似变速 %.2f×",speed) : nil
        }
    }
}

struct IssueGroup:Identifiable {
    private(set) var rows:[Item]
    var id:Int {rows[0].id}
    var preview:Item {
        let first=rows[0]
        guard rows.count>1,let last=rows.last else{return first}
        // This temporary range has no single source. Never save it as a correction.
        var t=first.trace
        t.out_s=last.trace.out_s
        t.status="unmatched";t.source="";t.source_in_s="";t.source_out_s="";t.selected=nil
        return Item(id: -1-first.id,trace:t,verdict:.skip,detail:"连续复核 · \(rows.count) 个窗口",canSeek:true)
    }
    static func collect(_ items:[Item])->[IssueGroup] {
        let ordered=items.sorted { a,b in
            if a.cut != b.cut {return a.cut<b.cut}
            let x=Double(a.trace.in_s) ?? 0,y=Double(b.trace.in_s) ?? 0
            return x==y ? a.id<b.id : x<y
        }
        var groups=[IssueGroup]()
        var previous:Item?
        for row in ordered {
            guard row.issueReason != nil else {previous=nil;continue}
            if let p=previous,p.cut==row.cut,p.canSeek,row.canSeek,
               let a=Double(p.trace.out_s),let b=Double(row.trace.in_s),abs(a-b)<0.00001 {
                groups[groups.count-1].rows.append(row)
            } else {groups.append(IssueGroup(rows:[row]))}
            previous=row
        }
        return groups
    }
}
