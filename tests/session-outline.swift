// Run with tests/session-outline.zsh. Decoding a synthetic plan never starts the app or Rex.
import Foundation
@testable import Rexurrect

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
