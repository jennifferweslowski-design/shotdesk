import Foundation

enum TimelineMode:String,CaseIterable {case ranges="合并片段",windows="逐秒窗口",diff="版本差异",issues="连续复核"}

struct RangeClip: Identifiable {
    let first:Item
    var last:Item
    var count=1
    var id:Int {first.id}
    var start:Double {Double(first.trace.in_s)!}
    var end:Double {Double(last.trace.out_s)!}
    var a:Double {Double(first.trace.source_in_s) ?? 0}
    var b:Double {Double(last.trace.source_out_s) ?? 0}
    var source:String {basename(first.trace.source)}
    var speed:Double {
        let row=first.trace
        return ((Double(row.source_out_s) ?? 0)-a)/(Double(row.out_s)!-start)
    }
    var usable:Bool {first.comparable}
    var item:Item {
        var trace=first.trace
        trace.out_s=last.trace.out_s
        trace.source_out_s=last.trace.source_out_s
        let prefix=count>1 ? "\(count) 个连续窗口 · " : ""
        return Item(id:id,trace:trace,verdict:first.verdict,detail:prefix+first.detail,canSeek:first.canSeek)
    }
    func accepts(_ next:RangeClip)->Bool {
        guard usable,next.usable,first.cut==next.first.cut,first.trace.source==next.first.trace.source,
              first.trace.selected==next.first.trace.selected,first.trace.decision==next.first.trace.decision,
              abs(end-next.start)<0.00001,abs(next.a-b)<=0.10001,
              abs(next.speed-speed)<0.001, next.b>b, next.a>=a else{return false}
        // Allow one sampling interval of jitter, never cumulative drift.
        return abs(next.b-a-(next.end-start)*speed)<=0.10001
    }
    static func group(_ rows:[Item])->[RangeClip]{
        let sorted=rows.sorted {l,r in
            if l.cut != r.cut {return l.cut<r.cut}
            if l.trace.in_s==r.trace.in_s {return l.id<r.id}
            return Double(l.trace.in_s)!<Double(r.trace.in_s)!
        }
        var clips=[RangeClip]()
        for row in sorted {
            let next=RangeClip(first:row,last:row)
            if let prior=clips.last,prior.accepts(next){
                let i=clips.count-1
                clips[i].last=row; clips[i].count+=1
            }else{clips.append(next)}
        }
        return clips
    }
    func correspondence(_ other:RangeClip)->Double {
        guard usable,other.usable,source==other.source else{return 0}
        let overlap=min(b,other.b)-max(a,other.a)
        guard overlap>0,overlap>=min(b-a,other.b-other.a)*0.45 else{return 0}
        return 0.3+overlap/max(b-a,other.b-other.a)
    }
    var summary:String {item.span+" · "+(usable ? item.source : item.label)}
}

struct EditChange:Identifiable {
    let old,new:RangeClip?
    let moved:Bool
    var id:String {"\(old?.id ?? -1):\(new?.id ?? -1)"}
    var kind:String {
        if old?.usable==false || new?.usable==false {return "待核对"}
        guard let l=old else{return "新增"}
        guard let r=new else{return "删除"}
        if l.correspondence(r)==0 {return "替换"}
        var result=[String]()
        if moved {result.append("调序")}
        if abs(l.a-r.a)>0.10001 || abs(l.b-r.b)>0.10001 {result.append("修剪")}
        if abs(l.speed-r.speed)>0.01 {result.append("变速")}
        if result.isEmpty && abs(l.start-r.start)>0.10001 {return "移位"}
        return result.isEmpty ? "一致" : result.joined(separator:" · ")
    }
    var line:String {"\(kind)    A  \(old?.summary ?? "—")    B  \(new?.summary ?? "—")"}
    static func align(_ a:[RangeClip],_ b:[RangeClip])->[EditChange]? {
        // Weighted, order-preserving alignment by source interval, not by record time.
        let n=a.count,m=b.count,w=m+1
        guard (n+1)*w<=2_000_000 else{return nil}
        var scores=[Double](repeating:0,count:(n+1)*w)
        for i in (0..<n).reversed(){
            for j in (0..<m).reversed(){
                let k=i*w+j,hit=a[i].correspondence(b[j])
                scores[k]=max(scores[k+w],scores[k+1],scores[k+w+1]+hit)
            }
        }
        var i=0,j=0,anchors=[(Int,Int)]()
        while i<n && j<m {
            let k=i*w+j,hit=a[i].correspondence(b[j])
            if hit>0 && scores[k]==scores[k+w+1]+hit {anchors.append((i,j));i+=1;j+=1}
            else if scores[k+w]>=scores[k+1] {i+=1}else{j+=1}
        }
        let pairedA=Set(anchors.map{$0.0})
        var usedB=Set(anchors.map{$0.1}),moved=[Int:Int]()
        for x in a.indices where !pairedA.contains(x) && a[x].usable {
            var best=0.0,index:Int?
            for y in b.indices where !usedB.contains(y) {
                let s=a[x].correspondence(b[y])
                if s>best {best=s;index=y}
            }
            if let y=index {moved[x]=y;usedB.insert(y)}
        }
        var result=[EditChange]()
        i=0;j=0
        for (l,r) in anchors+[(n,m)] {
            while i<l || j<r {
                if j<r && usedB.contains(j){j+=1;continue}
                if i<l,let y=moved[i] {result.append(EditChange(old:a[i],new:b[y],moved:true));i+=1;continue}
                let x=i<l ? a[i] : nil, y=j<r ? b[j] : nil
                result.append(EditChange(old:x,new:y,moved:false))
                if i<l{i+=1};if j<r{j+=1}
            }
            if l<n {result.append(EditChange(old:a[l],new:b[r],moved:false))}
            i=l+1;j=r+1
        }
        return result
    }
}

struct XMLPlan:Encodable {
    struct Entry:Encodable {
        let start,end,a,b,speed:Double
        let file:String?
        let label:String
    }
    let reference:String
    let entries:[Entry]
    init(clips:[RangeClip],ref:URL,sources:[URL])throws{
        guard !clips.isEmpty,clips.allSatisfy({$0.first.cut==ref.lastPathComponent && $0.first.trace.duplicate != true}) else{throw Problem("需要同一版本且无重名冲突的记录。")}
        reference=ref.path
        entries=try clips.map { segment in
            let urls=sources.filter{$0.lastPathComponent==segment.source}
            if segment.usable && urls.count != 1 {throw Problem("请先关联同名素材 "+segment.source)}
            return Entry(start:segment.start,end:segment.end,a:segment.a,b:segment.b,speed:segment.usable ? segment.speed : 0,
                file:segment.usable ? urls[0].path : nil,label:segment.item.label)
        }
    }
}
