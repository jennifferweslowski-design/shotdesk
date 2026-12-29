import SwiftUI
import AVKit

enum Ink {
    static let base=Color(red:0.064,green:0.069,blue:0.081)
    static let sidebar=Color(red:0.096,green:0.103,blue:0.119)
    static let panel=Color(red:0.125,green:0.134,blue:0.15)
    static let hover=Color.white.opacity(0.075)
    static let edge=Color.white.opacity(0.095)
    static let text=Color(red:0.95,green:0.95,blue:0.96)
    static let light=Color(red:0.7,green:0.725,blue:0.77)
    static let muted=Color(red:0.56,green:0.585,blue:0.65)
    static let amber=Color(red:1,green:0.673,blue:0.365)
    static let mint=Color(red:0.42,green:0.835,blue:0.795)
    static var line:some View {Rectangle().fill(edge).frame(height:1)}
    static func mono(_ s:CGFloat)->Font {.system(size:s,weight:.medium,design:.monospaced)}
}
func stamp(_ seconds:Double)->String {
    guard seconds.isFinite,seconds>=0,seconds<36000000 else{return "--:--.--"}
    let t=Int((seconds*100).rounded())
    let value=String(format:"%02d:%02d.%02d",t/6000%60,t/100%60,t%100)
    return t>=360000 ? String(format:"%02d:",t/360000)+value : value
}
struct StudioButton:ButtonStyle {
    var selected=false
    var primary=false
    var tight=false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration:Configuration)->some View{
        Face(config:configuration,selected:selected,primary:primary,tight:tight).opacity(enabled ? 1:0.42)
    }
    struct Face:View{
        let config:Configuration
        let selected,primary,tight:Bool
        @State private var hovering=false
        var body:some View{
            config.label.font(.system(size:tight ? 12:13,weight:.medium))
                .foregroundStyle(primary ? Ink.base : selected ? Ink.amber : hovering ? Ink.text : Ink.light)
                .padding(.horizontal,tight ? 8:12).frame(height:tight ? 26:32)
                .background(RoundedRectangle(cornerRadius:7).fill(primary ? Ink.amber : selected ? Ink.amber.opacity(0.13):hovering ? Ink.hover:Color.clear))
                .contentShape(Rectangle()).opacity(config.isPressed ? 0.6:1).onHover{hovering=$0}
        }
    }
}
struct SymbolAction:View{
    var icon:String
    var hint:String
    var action:()->Void
    var body:some View{
        Button(action:action){Image(systemName:icon).frame(width:16,height:18)}
            .buttonStyle(StudioButton(tight:true)).help(hint).accessibilityLabel(hint)
    }
}
struct SwitchBar<T:Hashable>:View {
    let values:[T]
    @Binding var selected:T
    let label:(T)->String
    var body:some View {
        HStack(spacing:2){
            ForEach(values,id:\.self){value in
                Button{selected=value}label:{
                    Text(label(value)).font(.system(size:12,weight:selected==value ? .semibold:.regular))
                        .lineLimit(1).frame(maxWidth:.infinity).frame(height:27)
                        .foregroundStyle(selected==value ? Ink.text:Ink.light)
                        .background(RoundedRectangle(cornerRadius:6).fill(selected==value ? Color.white.opacity(0.13):.clear))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.padding(3).background(Ink.base,in:RoundedRectangle(cornerRadius:8))
    }
}
struct DeskMark:Shape {
    func path(in rect:CGRect)->Path {
        var p=Path()
        for index in 0..<3{
            let x=CGFloat(index)*0.29
            let h=CGFloat(index)*0.11
            p.move(to:CGPoint(x:x,y:0.88-h))
            p.addLine(to:CGPoint(x:x+0.19,y:0.88-h))
            p.addLine(to:CGPoint(x:x+0.43,y:0.34-h))
            p.addLine(to:CGPoint(x:x+0.24,y:0.34-h))
            p.closeSubpath()
        }
        return p.applying(CGAffineTransform(scaleX:rect.width,y:rect.height))
    }
}
struct StudioHeader:View{
    @ObservedObject var project:Project
    let fresh,example,frameDemo,issueDemo,open,save,lookup,csv,reconnect,forget:()->Void
    var body:some View{
        HStack(spacing:9){
            HStack(spacing:8){
                DeskMark().fill(Ink.amber).frame(width:30,height:30)
                Text("ShotDesk").font(.system(size:18,weight:.bold)).tracking(-0.55)
            }
            Rectangle().fill(Ink.edge).frame(width:1,height:21).padding(.horizontal,5)
            Menu {
                Button("新项目",action:fresh)
                Button("打开场记 JSON…",action:open)
                Button("保存记录…",action:save)
                Divider()
                Button("载入换条示例",action:example)
                Button("载入同帧示例",action:frameDemo)
                Button("载入疑难示例",action:issueDemo)
                if project.stage==2 {
                    Button("导入反查 CSV…",action:csv)
                    Button("补齐素材…",action:reconnect)
                    Button("清除本项目的本机关联",action:forget)
                }
            }label:{
                HStack(spacing:6){
                    if project.dirty{Circle().fill(Ink.amber).frame(width:6,height:6).help("未保存")}
                    Text(project.title.replacingOccurrences(of:".json",with:"")).lineLimit(1).truncationMode(.middle)
                    Image(systemName:"chevron.down").font(.system(size:9,weight:.medium))
                }.foregroundStyle(Ink.light)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(maxWidth:160,alignment:.leading)
            Spacer(minLength:4)
            HStack(spacing:3){
                ForEach(0..<3,id:\.self){i in
                    let names=["机位预演","现场记条","粗剪复核"]
                    Button{project.stage=i}label:{
                        HStack(spacing:7){
                            Image(systemName:["viewfinder","list.bullet.rectangle","rectangle.split.2x1"][i])
                            Text(names[i])
                        }.fixedSize()
                    }.buttonStyle(StudioButton(selected:project.stage==i))
                }
            }
            Spacer(minLength:4)
            SymbolAction(icon:"folder",hint:"打开场记 JSON",action:open)
            SymbolAction(icon:"square.and.arrow.down",hint:"保存记录  ⌘S",action:save)
            if project.stage==2{
                Button(action:lookup){Label("本地反查",systemImage:"magnifyingglass")}.buttonStyle(StudioButton(primary:true))
            }
        }.padding(.horizontal,19).frame(height:61).background(Ink.sidebar)
    }
}
struct Tag:View {
    let name:String
    var color:Color=Ink.amber
    var body:some View {
        Text(name).font(.system(size:11,weight:.medium)).foregroundStyle(color)
            .padding(.horizontal,7).padding(.vertical,3).background(color.opacity(0.115),in:RoundedRectangle(cornerRadius:5))
    }
}
struct SegmentRow:View {
    let item:Item
    let key:String
    let selected:Bool
    let action:()->Void
    @State private var over=false
    var body:some View{
        Button(action:action){
            HStack(spacing:10){
                if !key.isEmpty {Tag(name:key,color:key=="A" ? Ink.amber : Ink.mint)}
                VStack(alignment:.leading,spacing:5){
                    Text(stamp(Double(item.trace.in_s)!)+" – "+stamp(Double(item.trace.out_s)!)).font(Ink.mono(12))
                        .foregroundStyle(selected ? Ink.amber:Ink.text)
                    Text(item.comparable ? basename(item.trace.source):item.label).lineLimit(1).truncationMode(.middle)
                        .font(.system(size:12)).foregroundStyle(Ink.light)
                }
                Spacer(minLength:2)
                Image(systemName:selected ? "play.circle.fill" : "play.circle").font(.system(size:16)).foregroundStyle(selected ? Ink.amber : Ink.muted)
            }.padding(.horizontal,10).padding(.vertical,9).background(selected ? Ink.amber.opacity(0.095) : over ? Ink.hover:.clear,in:RoundedRectangle(cornerRadius:7)).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!item.canSeek).onHover{over=$0}.help(item.source+"  "+item.detail)
    }
}
