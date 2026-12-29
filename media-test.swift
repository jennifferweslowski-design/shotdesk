import Foundation
@main struct CheckMedia {
    static func main()throws {
        let folder=try FileManager.default.url(for:.itemReplacementDirectory,in:.userDomainMask,appropriateFor:FileManager.default.temporaryDirectory,create:true)
        defer{try? FileManager.default.removeItem(at:folder)}
        let file=folder.appendingPathComponent("A.json")
        let doc=try Ledger.load(Data(contentsOf:URL(fileURLWithPath:"Example.json")))
        let bytes=try doc.encoded()
        let store=LocalMedia(project:file,bytes:bytes,base:folder)
        let cut=folder.appendingPathComponent("CutA.mp4")
        let source=folder.appendingPathComponent("Take01.mp4")
        let copy=folder.appendingPathComponent("B/Take01.mp4")
        try FileManager.default.createDirectory(at:copy.deletingLastPathComponent(),withIntermediateDirectories:true)
        for file in [cut,source,copy] {try Data("a".utf8).write(to:file)}
        var selected=Inputs()
        precondition(selected.reconnect([cut,source,copy],rows:doc.rows)==1)
        precondition(selected.refs==[cut] && selected.library.isEmpty)
        precondition(selected.reconnect([source],rows:doc.rows)==1)
        try store.remember(selected,rows:doc.rows)
        let clean=LocalMedia(project:file,bytes:bytes,base:folder).restore(rows:doc.rows)
        guard clean.refs==[cut],clean.library==[source] else{throw Problem("未能重连")}
        precondition(LocalMedia(project:file,bytes:bytes+Data([32]),base:folder).restore(rows:doc.rows).refs.isEmpty)
        precondition(LocalMedia(project:folder.appendingPathComponent("B.json"),bytes:bytes,base:folder).restore(rows:doc.rows).refs.isEmpty)
        try Data("b".utf8).write(to:source,options:.atomic)
        precondition(store.restore(rows:doc.rows).library.isEmpty)
        try FileManager.default.removeItem(at:cut)
        precondition(store.restore(rows:doc.rows).refs.isEmpty)
        try store.forget()
        precondition(!FileManager.default.fileExists(atPath:store.file.path))
        print("PASS · local relink, duplicate skip, project identity, replaced/missing media, forget")
    }
}
