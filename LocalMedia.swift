import Foundation
import CryptoKit

// Only this Mac's explicit selections can populate this index. A project/CSV
// never supplies paths or a cache key. Changing project contents invalidates it.
struct LocalMedia {
    struct Entry:Codable,Equatable {
        let url:URL
        let size,device,inode:UInt64
        let modified:Date
        init?(_ url:URL) {
            guard url.isFileURL,Inputs.formats.contains(url.pathExtension.lowercased()),
                  let a=try? FileManager.default.attributesOfItem(atPath:url.path),
                  a[.type] as? FileAttributeType == .typeRegular,
                  let size=a[.size] as? NSNumber,let device=a[.systemNumber] as? NSNumber,
                  let inode=a[.systemFileNumber] as? NSNumber,let modified=a[.modificationDate] as? Date
            else{return nil}
            self.url=url;self.size=size.uint64Value;self.device=device.uint64Value
            self.inode=inode.uint64Value;self.modified=modified
        }
    }
    struct Snapshot:Codable {
        let digest:Data
        let refs,library:[Entry]
    }
    let file:URL
    let digest:Data
    init(project:URL,bytes:Data,base:URL?=nil){
        let folder=base ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("ShotDesk/Media",isDirectory:true)
        let id=SHA256.hash(data:Data(project.standardizedFileURL.path.utf8)).map{String(format:"%02x",$0)}.joined()
        file=folder.appendingPathComponent(id+".plist")
        digest=Data(SHA256.hash(data:bytes))
    }
    func remember(_ media:Inputs,rows:[Trace]) throws {
        let needed=media.relevant(to:rows)
        if needed.refs.isEmpty && needed.library.isEmpty {try forget();return}
        let doc=Snapshot(digest:digest,refs:needed.refs.compactMap(Entry.init),library:needed.library.compactMap(Entry.init))
        let bytes=try PropertyListEncoder().encode(doc)
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try bytes.write(to:file,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
    }
    func restore(rows:[Trace])->Inputs {
        guard let data=try? Data(contentsOf:file),let record=try? PropertyListDecoder().decode(Snapshot.self,from:data),
              record.digest==digest else{return Inputs()}
        func current(_ entries:[Entry])->[URL] {entries.compactMap{ Entry($0.url)==$0 ? $0.url:nil }}
        return Inputs(refs:current(record.refs),library:current(record.library)).relevant(to:rows)
    }
    func forget() throws {
        if FileManager.default.fileExists(atPath:file.path){try FileManager.default.removeItem(at:file)}
    }
}
extension Inputs {
    func relevant(to rows:[Trace])->Inputs {
        let cuts=Set(rows.map{basename($0.reference)})
        let sources=Set(rows.map{basename($0.source)})
        func accepted(_ files:[URL],_ names:Set<String>)->[URL] {
            let groups=Dictionary(grouping:files,by:\.lastPathComponent)
            return files.filter{names.contains($0.lastPathComponent) && groups[$0.lastPathComponent]?.count==1}
        }
        return Inputs(refs:accepted(refs,cuts),library:accepted(library,sources))
    }
    mutating func reconnect(_ files:[URL],rows:[Trace])->Int {
        let usable=rows.filter{$0.duplicate != true}
        let cuts=Set(usable.map{basename($0.reference)})
        let sources=Set(usable.map{basename($0.source)})
        let unique=Dictionary(grouping:files,by:\.lastPathComponent).filter{$0.value.count==1}
        var count=0
        for (name,group) in unique {
            guard cuts.contains(name) != sources.contains(name),!name.isEmpty else{continue}
            if cuts.contains(name),!refs.contains(where:{$0.lastPathComponent==name}) {refs.append(group[0]);count+=1}
            if sources.contains(name),!library.contains(where:{$0.lastPathComponent==name}) {library.append(group[0]);count+=1}
        }
        return count
    }
}
