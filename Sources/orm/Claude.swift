import Foundation

let binaryPath = Bundle.main.executableURL!.resolvingSymlinksInPath().path
func quote(_ path: String) -> String {
  "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

func settings(codex: Bool = false) -> [String: Any] {
  let command = quote(binaryPath)
  if codex {
    return [
      "hooks": [
        "SessionStart": [
          [
            "matcher": "startup|resume",
            "hooks": [["type": "command", "command": command + " hook start", "timeout": 5]],
          ]
        ]
      ]
    ]
  }
  return [
    "hooks": [
      "SessionStart": [
        ["hooks": [["type": "command", "command": command + " hook start", "timeout": 5]]]
      ]
    ]
  ]
}
func printObject(_ obj: [String: Any]) throws {
  let bytes = try JSONSerialization.data(
    withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes])
  print(String(decoding: bytes, as: UTF8.self))
}

func hook(_ mode: String, broker: Broker) throws {
  // Never consume stdin. Legacy tool-call hooks return no decision.
  guard mode == "start" || mode == "agy-start" else { return }
  let state = try broker.turn(preview: true)
  guard state.enabled else { return }
  let message = AgentAdvice.recommended(state).message
  if mode == "agy-start" {
    try printObject(["injectSteps": [["systemMessage": ["systemMessage": "YEOYU · " + message]]]])
  } else {
    try printObject([
      "hookSpecificOutput": [
        "hookEventName": "SessionStart", "additionalContext": "YEOYU · " + message,
      ]
    ])
  }
}
