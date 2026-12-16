import Foundation

let binaryPath = Bundle.main.executableURL!.resolvingSymlinksInPath().path
func quote(_ path: String) -> String {
  "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
}
let patterns = [
  "npx jest": "jest", "./node_modules/.bin/jest": "jest", "npx playwright test": "playwright",
  "./node_modules/.bin/playwright test": "playwright",
]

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
  let rules: [[String: Any]] = patterns.keys.sorted().map { literal in
    [
      "type": "command", "if": "Bash(" + literal + ")", "command": command + " hook bash",
      "timeout": 5,
    ]
  }
  return [
    "hooks": [
      "SessionStart": [
        ["hooks": [["type": "command", "command": command + " hook start", "timeout": 5]]]
      ],
      "PreToolUse": [["matcher": "Bash", "hooks": rules]],
    ]
  ]
}
func printObject(_ obj: [String: Any]) throws {
  let bytes = try JSONSerialization.data(
    withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes])
  print(String(decoding: bytes, as: UTF8.self))
}

func hook(_ mode: String, broker: Broker) throws {
  if mode == "agy-start" {
    let state = try broker.turn()
    guard state.enabled else { return }
    // Antigravity's SessionStart uses injectSteps, not hookSpecificOutput.
    // Do not inspect the conversation, workspace or transcript on stdin.
    let message =
      "YEOYU · \(state.reason) · 배정 \(state.reserved)/\(state.capacity) · 대기 \(state.waiting). 자원이 부족하면 무거운 작업의 동시 실행을 줄이세요."
    try printObject(["injectSteps": [["systemMessage": ["systemMessage": message]]]])
    return
  }
  if mode == "start" {
    let state = try broker.turn()
    guard state.enabled else { return }
    let msg =
      "YEOYU · \(state.reason) · 목표 \(state.capacity), 배정 \(state.reserved), 대기 \(state.waiting). 작업 전에 \(quote(binaryPath)) check 로 갱신하세요. 테스트는 \(quote(binaryPath)) run jest -- 또는 \(quote(binaryPath)) run playwright -- 뒤에 인자를 붙이세요. 일반 명령은 run job -- 뒤에 붙이고 독립 작업은 batch로 나누세요."
    try printObject([
      "hookSpecificOutput": ["hookEventName": "SessionStart", "additionalContext": msg]
    ])
    return
  }
  // Only exact allowlisted literals. Never parse shell syntax, execute
  // the hook input, log the payload, or automatically grant permission.
  guard mode == "bash",
    let data = try FileHandle.standardInput.read(upToCount: 65536),
    let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
    obj["hook_event_name"] as? String == "PreToolUse", obj["tool_name"] as? String == "Bash",
    var input = obj["tool_input"] as? [String: Any], let literal = input["command"] as? String,
    let kind = patterns[literal],
    Set(input.keys).isSubset(of: ["command", "description", "timeout", "run_in_background"]),
    access("./node_modules/.bin/" + kind, X_OK) == 0, try broker.turn().enabled
  else { return }
  input["command"] = quote(binaryPath) + " run " + kind + " --"
  try printObject([
    "hookSpecificOutput": [
      "hookEventName": "PreToolUse", "permissionDecision": "ask",
      "permissionDecisionReason": "Mac 여유에 맞춰 테스트 병렬도를 배정합니다.", "updatedInput": input,
    ]
  ])
}
