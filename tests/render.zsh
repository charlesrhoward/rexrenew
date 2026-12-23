#!/bin/zsh
# Exercise the native SwiftUI views with synthetic rows only.
set -eu
cd "${0:A:h:h}"
mkdir -p build
sed -e '/^@main/,$d' -e 's/Task { await start() }//' -e 's/private(set) var checkpoints/var checkpoints/' app/Rexrenew.swift >build/fixture.swift
cat >> build/fixture.swift <<'SWIFT'
@main
struct Example {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.appearance = NSAppearance(named: .darkAqua)
        let model = CheckpointModel.shared
        let fixtures = [
          ["Website","API","Billing webhook tests","codex","run"],
          ["Website","API","Billing webhook tests","claude","run"],
          ["Website","Docs","Write API examples","claude","open"],
          ["Website","Search","Search results","agy","closed"],
          ["Mobile","App","Release checklist","claude","run"],
          ["Mobile","Logs","Development server","zsh","shell"],
          ["Mobile","Sync","Offline mode","codex","run"],
          ["Infrastructure","DB","Migration review","codex","busy"],
          ["Infrastructure","Ops","Service health","claude","open"],
          ["Infrastructure","Ops2","Audit alerts","codex","run"]
        ]
        let items:[[String:String]]=fixtures.enumerated().map { i,row in
            let run = row[4] == "run"
            return ["sessionId":row[0],"sessionLabel":row[0],"windowId":row[1],"windowLabel":row[2],"program":row[3],"blockId":"block-\(i)","action":run ? "run":"skip","source":row[4] == "shell" ? "shell":"rex","detail":run ? "Same pane":"Already open","reason":row[4],"command":"cd ~/Projects && \(row[3]) resume example"]
        }
        let stamp = "2026-12-22T15:45:00.000Z"
        let data = try JSONSerialization.data(withJSONObject:["items":items,"savedAt":stamp,"file":"example","applied":false])
        let plan=try JSONDecoder().decode(RestoreResult.self,from:data)
        model.checkpoints = [CheckpointSummary(file:"example",savedAt:stamp,panes:items.count,name:nil,beforeBoot:false)]
        model.plan = plan
        model.outline = OutlineSelection(plan.items)
        model.preflight = Preflight(checkedAt:stamp, savedAt:stamp, held:false, ready:3, review:2, excluded:1, items:[
            .init(blockId:"one", session:"Website", tab:"Billing webhook tests", program:"codex", state:"ready", detail:"Saved ID matches the live pane. Program and folder are accessible."),
            .init(blockId:"two", session:"Mobile", tab:"Release checklist", program:"claude", state:"unsaved", detail:"This conversation or its launch settings changed. Save now and recheck."),
            .init(blockId:"three", session:"Infrastructure", tab:"Audit alerts", program:"pi", state:"blocked", detail:"Reconnect the workspace or restore its folder, then recheck."),
            .init(blockId:"four", session:"Mobile", tab:"Offline mode", program:"gemini", state:"ready", detail:"Saved ID matches the live pane. Program and folder are accessible."),
            .init(blockId:"five", session:"Infrastructure", tab:"Migration review", program:"opencode", state:"ready", detail:"Saved ID matches the live pane. Program and folder are accessible.")
        ])
        model.autoRestoreEnabled = true
        model.autoSaveEnabled = true
        model.searched = "billing"
        model.historyQuery = "billing"
        model.historyHits = (1...4).map { i in
            HistoryHit(file:"\(i)",savedAt:"2026-12-2\(5-i)T15:45:00.000Z",session:"Website",tab:"Billing webhook tests",program:"codex",name:i==2 ? "Before release" : nil,blocks:["1","2"])
        }
        model.hosts = ["Current","Review","Unreachable","Stale"].enumerated().map { i,state in
            HostSummary(label:["This Mac","Build mini","Studio","Archive"][i],state:state,local:i==0,sessions:i==2 ? nil:3,panes:i==2 ? nil:8,verified:i==2 ? nil:6,review:i==1 ? 2:0,savedAt:stamp,checkedAt:stamp)
        }
        for section in SectionChoice.allCases {
        model.section = section
        let view = NSHostingView(rootView:RestoreView().environmentObject(model).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, .dark))
        let size=NSSize(width:860,height:640)
        let window=NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:[.borderless],backing:.buffered,defer:false)
        window.contentView=view
        view.appearance = app.appearance
        window.appearance=app.appearance
        view.frame=NSRect(origin:.zero,size:size)
        view.layoutSubtreeIfNeeded()
        RunLoop.current.run(until:Date(timeIntervalSinceNow:0.5))
        view.layoutSubtreeIfNeeded()
        let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
        view.cacheDisplay(in:view.bounds,to:bitmap)
        try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"build/\(section.rawValue).png"))
        window.orderOut(nil)
        }
    }
}
SWIFT
swiftc -parse-as-library build/fixture.swift -o build/fixture && build/fixture
