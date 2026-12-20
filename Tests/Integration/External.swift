import Foundation

// One isolated, empty workspace per run. No access to user preferences or saved bookmarks.
@main struct External {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1],isDirectory:true)
        guard root.deletingLastPathComponent().resolvingSymlinksInPath().path == URL(fileURLWithPath:"/tmp").resolvingSymlinksInPath().path, root.lastPathComponent.hasPrefix("StudyFlow-Doubao."), try root.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink != true else { throw Issue("需要隔离的测试目录") }
        let workspace = Workspace(root:root)
        try workspace.initialize()
        let store = Store(workspace)
        let before = try store.baseline()
        let done = DispatchSemaphore(value:0)
        let monitor = Monitor(workspace,automatic:true) { result in
            switch result {
            case .failure(let error): print(error); done.signal()
            case .success(let rows):
                if !rows.isEmpty { print(rows); done.signal() }
            }
            fflush(stdout)
        }
        monitor.start()
        print("READY",root.path)
        fflush(stdout)
        guard done.wait(timeout:.now()+900) == .success else { monitor.stop(); print("NO_PROPOSAL"); exit(2) }
        monitor.stop()
        let after = try store.openLibrary()
        let receipt = try store.decode(Feedback.self,Store.latest)
        guard let id = receipt.proposal_id, receipt.status == "ACCEPTED",
              try store.decode(Feedback.self,Store.resultPath(id)) == receipt,
              after.version.data_version == 2, after.version.record_count == 1,
              after.analytics.metrics().total == 37,
              let backup = try store.backups().first, try store.verified(backup) == before.bytes
        else { throw Issue("外部交互未通过") }
        print("PASS",id,after.version.data_version)
    }
}
