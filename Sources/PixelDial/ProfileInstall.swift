import AppKit
import DisplayBridge

private struct ProfileRecord: Codable {
    let original: URL, custom: URL?, candidate: URL, table: RGBTable
    var pending: Bool
}

final class ProfileInstall {
    let target: ScreenInfo, reference: ScreenInfo
    private let baseURL: URL, refURL: URL, customURL: URL?
    private let original: YellowICC
    private(set) var file: URL?
    private static func key(_ screen: ScreenInfo) -> String { "yellowICC."+screen.key }
    private static func record(_ s: ScreenInfo) -> ProfileRecord? {
        UserDefaults.standard.data(forKey:key(s)).flatMap { try? JSONDecoder().decode(ProfileRecord.self,from:$0) }
    }
    private static func store(_ info:ProfileRecord, on s:ScreenInfo) throws {
        UserDefaults.standard.set(try JSONEncoder().encode(info),forKey:key(s))
    }
    private static func active(_ s: ScreenInfo) -> URL? {
        guard displayKey(s.id)==s.key else {return nil}
        return PDProfileURLs(s.id)?["active"]?.standardizedFileURL
    }
    init(target:ScreenInfo, reference:ScreenInfo) throws {
        guard !target.isBuiltIn,target.key != reference.key,displayKey(target.id)==target.key,
              let info=PDProfileURLs(target.id),let base=info["active"],let ref=Self.active(reference) else {
            throw ScaleFailure(text:L("请连接参照屏和独立的外接调整屏。"))
        }
        self.target=target;self.reference=reference;baseURL=base.standardizedFileURL;refURL=ref;customURL=info["custom"]
        original=try YellowICC(Data(contentsOf:base))
    }

    func stage(_ samples:ProfileSamples?, existing:URL?) throws {
        guard Self.active(target)==baseURL,Self.active(reference)==refURL,let table=RGBTable.read(target.id) else {
            throw ScaleFailure(text:L("屏幕或原始 ICC 已变化，请重新测量。"))
        }
        let url:URL
        if let existing {
            url=existing.standardizedFileURL
            let bytes=try Data(contentsOf:url)
            try original.check(bytes)
        } else {
            guard let samples else {throw ScaleFailure(text:L("缺少黄色训练色表。"))}
            let nodes=try original.nodes(from:samples)
            let name="PixelDial "+target.name+" Yellow "+String(UUID().uuidString.prefix(8))
            let bytes=original.make(nodes:nodes,name:name)
            try original.check(bytes)
            let library=FileManager.default.urls(for:.libraryDirectory,in:.userDomainMask)[0]
            let folder=library.appendingPathComponent("ColorSync/Profiles/PixelDial",isDirectory:true)
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            url=folder.appendingPathComponent(name.replacingOccurrences(of:"/",with:"-")+".icc")
            try bytes.write(to:url,options:.atomic)
        }
        file=url
        let record=ProfileRecord(original:baseURL,custom:customURL,candidate:url,table:table,pending:true)
        try Self.store(record,on:target)
        guard PDSetProfileURL(target.id,url) else {throw ScaleFailure(text:L("ColorSync 未接受竖屏的候选描述文件。"))}
    }

    func ready() -> Bool {
        guard let file,Self.active(target)==file,Self.active(reference)==refURL,let info=Self.record(target),
              let live=RGBTable.read(target.id) else {return false}
        if !live.matches(info.table) { _ = info.table.apply(target.id);return false }
        return true
    }

    func keep() throws {
        guard ready(),var record=Self.record(target) else {throw ScaleFailure(text:L("无法确认候选 ICC 仍在竖屏生效。"))}
        record.pending=false; try Self.store(record,on:target)
    }

    static func hasAccepted(_ s: ScreenInfo) -> Bool {
        guard let r=record(s),!r.pending else {return false}
        return active(s)==r.candidate
    }
    @discardableResult static func restore(_ s:ScreenInfo,onlyPending:Bool) -> Bool {
        guard let r=record(s),!onlyPending || r.pending else {return true}
        guard let current=active(s) else {return false} // Retry when this UUID reconnects.
        if current==r.candidate {
            let curve=r.pending ? r.table : (RGBTable.read(s.id) ?? r.table)
            guard PDSetProfileURL(s.id,r.custom),active(s)==r.original,
                  curve.apply(s.id) else {return false}
        } else if current==r.original && r.pending {
            if let live=RGBTable.read(s.id),!live.matches(r.table),!r.table.apply(s.id) {return false}
        }
        // A third-party profile selection supersedes this record.
        UserDefaults.standard.removeObject(forKey:key(s));return true
    }
    func cancel() -> Bool { Self.restore(target,onlyPending:true) }
}
