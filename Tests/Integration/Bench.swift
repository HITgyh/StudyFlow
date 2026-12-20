import Foundation

@main struct Bench {
    static func time(_ label: String, _ work: () throws -> Void) throws {
        var samples = [Double]()
        for _ in 0..<3 {
            let start = DispatchTime.now().uptimeNanoseconds
            try work()
            samples.append(Double(DispatchTime.now().uptimeNanoseconds - start)/1e6)
        }
        samples.sort()
        print(label, String(format:"%.2f %.2f ms",samples[1],samples[2]))
        fflush(stdout)
    }

    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(uniqueID(),isDirectory:true)
        try fm.createDirectory(at:root,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:root) }
        let w = Workspace(root:root)
        try w.initialize()
        let store = Store(w)
        let arg = CommandLine.arguments[1]
        if let n = Int(arg) {
            let d = Days()
            let dates = (0..<365).map { d.key(d.shift(d.today,-$0)) }
            let rows = (0..<n).map { i in
                Record(id:String(i),date:dates[i%365],subject:"行测",category:"模块",duration_minutes:5,content:"模拟",notes:"")
            }
            func submit(_ added: [String]) throws {
                let base = try store.baseline().version
                let p = Proposal(proposal_schema_version:2,proposal_id:uniqueID(),created_at:timestamp(),
                    base_version:base.data_version,base_hash:base.base_hash,
                    change_scope:.init(added_ids:added,modified_ids:[],deleted_ids:[]),
                    operation_description:"基准",data:Snapshot(schema_version:1,records:rows))
                let bytes = try encoded(p)
                try store.write(bytes,Workspace.inbox+"/bench.json")
                let result = try store.process("bench.json",bytes:bytes)
                precondition(result.status == "ACCEPTED")
            }
            try submit(rows.map(\.id))
            try time("submit") { try submit([]) }
            let a = try store.openLibrary().analytics
            print("bytes",try store.baseline().bytes.count)
            try time("filter") { precondition(a.query(Query(text:"模拟")).rows.count == n) }
            try time("metrics") { precondition(a.metrics().total == n*5) }
        } else {
            precondition(arg == "backups")
            let base = try store.baseline()
            let items = (0..<10000).map { _ in Backup(base,uniqueID()) }
            for item in items { try base.bytes.write(to:w.file(item.path)) }
            try store.write(encoded(items),Store.manifest)
        }
        try time("open") { _ = try Store(w).openLibrary() }
        try time("health") {
            let items = try store.backupHealth()
            precondition(items.count == (arg == "backups" ? 10000 : 4) && items.allSatisfy { $0.available })
        }
        try time("export") {
            let parent = root.deletingLastPathComponent().appendingPathComponent(uniqueID(),isDirectory:true)
            try fm.createDirectory(at:parent,withIntermediateDirectories:false)
            defer { try? fm.removeItem(at:parent) }
            _ = try store.export(to:parent)
        }
    }
}
