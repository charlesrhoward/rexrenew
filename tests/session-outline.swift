// Run with tests/session-outline.zsh. Decoding a synthetic plan never starts the app or Rex.
import Foundation
@testable import Rexrenew

func pane(_ session: String?, _ tab: String?, _ block: String) -> [String: String] {
    var row = ["blockId": block, "sessionLabel": "Work", "windowLabel": "Review",
               "program": "shell", "source": "shell", "command": "", "action": "skip",
               "detail": "No program to resume"]
    row["sessionId"] = session
    row["windowId"] = tab
    return row
}

func decode(_ items: [[String: String]]) throws -> RestoreResult {
    let json: [String: Any] = ["file": "sample", "savedAt": "2026-01-01T00:00:00.000Z",
                               "applied": false, "items": items]
    return try JSONDecoder().decode(RestoreResult.self, from: JSONSerialization.data(withJSONObject: json))
}

let plan = try decode([
    pane("b", "two", "1"), pane("a", "one", "2"), pane("b", "one", "3"), pane("b", "two", "4"),
])
precondition(plan.sessions.map(\.id) == ["b", "a"])
precondition(plan.tabCount == 3)
precondition(plan.sessions[0].tabs.map(\.id) == ["two", "one"])
precondition(plan.sessions[0].tabs[0].panes.map(\.blockId) == ["1", "4"])
precondition(plan.items.map(\.blockId) == ["1", "2", "3", "4"])
let legacy = try decode([pane(nil, nil, "1"), pane(nil, nil, "2")])
precondition(legacy.sessions.count == 1 && legacy.tabCount == 2)
print("PASS session order, repeated labels, nonadjacent splits and legacy plans")

func candidate(_ id: String, _ program: String, _ reason: String? = nil) -> [String:String] {
    var row = pane("s", "split", id)
    row["program"] = program
    row["source"] = program == "vim" ? "relaunch" : "codex-title"
    row["action"] = reason == nil ? "run" : "skip"
    row["reason"] = reason
    return row
}
let preview = try decode([candidate("1", "codex"), candidate("2", "claude"),
    candidate("3", "codex", "closed"), candidate("4", "codex", "busy"), candidate("5", "vim")])
var choices = OutlineSelection(preview.items)
precondition(choices.selected == ["1", "2"])
choices.query = "CODEX"
precondition(choices.chosen(preview.items).map(\.blockId) == ["1"])
choices.toggle(choices.visible(preview.items))
precondition(choices.chosen(preview.items).map(\.blockId) == ["1", "3"])
choices.toggle(choices.visible(preview.items))
precondition(choices.selected == ["2"])
choices.query = ""
choices.toggle(preview.sessions[0].tabs[0].panes)
precondition(choices.selected == ["1", "2", "3", "5"])
choices.toggle(preview.items)
precondition(choices.chosen(preview.items).isEmpty)
print("PASS visible-only selection, explicit closed/relaunch opt-in and busy pane exclusion")

var unknown: [String: Any] = candidate("6", "kimi")
unknown["source"] = "rex"
unknown["requiresReview"] = true
let unverified = try JSONDecoder().decode(PlanItem.self, from: JSONSerialization.data(withJSONObject: unknown))
precondition(unverified.needsReview && OutlineSelection([unverified]).selected.isEmpty)
print("PASS unverified conversation reported by CLI requires explicit selection")

choices = OutlineSelection(preview.items)
choices.collapsed.insert("s")
precondition(choices.chosen(preview.items).count == 2)
choices.selected.formIntersection(["2", "3", "5"])
precondition(choices.chosen(preview.items).map(\.blockId) == ["2"])
let check = try JSONDecoder().decode(Preflight.self, from: Data("""
{"checkedAt":"2026-10-10T12:00:00.000Z","ready":1,"review":1,"held":false,"excluded":0,"items":[
{"session":"a","tab":"x","blockId":"1","program":"pi","state":"ready","detail":"ok"},
{"session":"a","tab":"y","blockId":"2","program":"codex","state":"blocked","detail":"Missing folder"}]}
""".utf8))
precondition(check.prioritized.map(\.blockId) == ["2","1"])
let missing = try JSONDecoder().decode(HostSummary.self, from: Data(#"{"label":"Test","state":"No report","local":false}"#.utf8))
precondition(missing.advice.contains("Save Now") && missing.verified == nil)
print("PASS history preselection, collapse independence, readiness ordering and missing host report")
