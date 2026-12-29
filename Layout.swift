import Foundation

struct Layout:Codable, Equatable {
    var a=[120.0,120], b=[415.0,106], c=[212.0,269], p=[223.0,69], w=[275.0,146]
    var angle=96.0
    var useWall=true
    var valid:Bool {
        (20...120).contains(angle) && [a,b,c,p,w].allSatisfy {
            $0.count==2 && (0...540).contains($0[0]) && (0...320).contains($0[1])
        }
    }
    var direction:Double { atan2(p[1]-c[1],p[0]-c[0]) }
    var half:Double { angle * .pi / 360 }
    func blocked(_ u:[Double],_ v:[Double])->Bool {
        guard useWall else{return false}
        if u[0]==v[0] {return u[0]==w[0] && min(u[1],v[1])<=w[1]}
        let t=(w[0]-u[0])/(v[0]-u[0])
        return (0...1).contains(t) && u[1]+t*(v[1]-u[1])<=w[1]
    }
    func visible(_ v:[Double])->String {
        guard c != p && c != v else{return "点位重合"}
        let diff=atan2(v[1]-c[1],v[0]-c[0])-direction
        if cos(diff)<cos(half)-1e-9 {return "画外"}
        return blocked(c,v) ? "被挡" : "入画"
    }
    var relation:String {
        if a==b {return "两人重合"}
        return blocked(a,b) ? "两人之间有遮挡" : "两人之间无遮挡"
    }
    var side:Double {(b[0]-a[0])*(c[1]-a[1]) - (b[1]-a[1])*(c[0]-a[0])}
    func crossed(from previous:Layout)->Bool {
        previous.a==a && previous.b==b && side*previous.side < 0
    }
}

struct Mark:Codable {
    let file,side,note:String
    let time:Double
}

extension Shot {
    var next:Int {nextNumber ?? ((takes.map(\.number).max() ?? 0)+1)}
    mutating func record(_ rating:String) {
        let number=next
        let path=(draftClip ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        takes.append(Take(file:path,rate:rating,note:draftNote ?? "",number:number))
        nextNumber=number+1
        draftClip="";draftNote=""
    }
    mutating func remove(number:Int) {
        nextNumber=next
        takes.removeAll{$0.number==number}
    }
}
extension Ledger {
    static var empty:Ledger {
        Ledger(format:"shotdesk-1",shots:[Shot(code:"S01-01",intent:"",pickup:"",takes:[],nextNumber:1)],rows:[])
    }
    mutating func add(copying index:Int?=nil){
        var n=shots.count+1
        func code()->String {String(format:"S01-%02d",n)}
        let existing=Set(shots.map(\.code))
        while existing.contains(code()){n+=1}
        var s=Shot(code:code(),intent:"",pickup:"",takes:[],nextNumber:1)
        if let index {s.geo=shots[index].geo}
        shots.append(s)
    }
    mutating func importTrace(_ data:Data)throws{
        let incoming=try Trace.load(data)
        func collisions(_ names:[String])->Set<String> {
            Set(Dictionary(grouping:Set(names),by:basename).filter{$0.value.count>1}.keys)
        }
        let sources=collisions(incoming.map(\.source)),refs=collisions(incoming.map(\.reference))
        rows=incoming.map { item in
            var r=item
            r.source=basename(item.source);r.reference=basename(item.reference)
            r.duplicate=sources.contains(r.source) || refs.contains(r.reference)
            return r
        }
    }
    func encoded()throws->Data {
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.sortedKeys,.withoutEscapingSlashes]
        let data=try encoder.encode(self)
        guard data.count<=12_000_000 else{throw Problem("记录超出 12 MB，请减小反查表后再保存。")}
        _=try Ledger.load(data)
        return data
    }
    func slateCSV()->String {
        func quote(_ s:String)->String {
            let prefix="=+-@".contains(s.trimmingCharacters(in:.whitespacesAndNewlines).first ?? " ") ? "'" : ""
            return "\""+prefix+s.replacingOccurrences(of:"\"",with:"\"\"")+"\""
        }
        var records=[["场镜","任务","动作与衔接","待补","条次","原片","评价","备注","视角","甲","乙","两人视线"]]
        for s in shots {
            let first=[s.code,s.intent,s.action,s.pickup]
            let last=[String(s.geo.angle),s.geo.visible(s.geo.a),s.geo.visible(s.geo.b),s.geo.relation]
            if s.takes.isEmpty { records.append(first+["","","未记条",""]+last) }
            for t in s.takes { records.append(first+[String(t.number),basename(t.file),t.rate,t.note]+last) }
        }
        return "\u{feff}"+records.map{$0.map(quote).joined(separator:",")}.joined(separator:"\r\n")
    }
}
