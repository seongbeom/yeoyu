import Foundation
import XCTest

@testable import orm

final class ShellSelectionTests: XCTestCase {
  func testSelectionWithoutExecutingInput() throws {
    let fixtures: [(String, Bool)] = [
      ("make --help", false), ("xcodebuild -version", false), ("swift test --help", false),
      ("git log --grep='npm test'", false), ("pnpm --filter web lint", false),
      ("make --help && go test ./...", true), ("pnpm --filter web build", true),
      ("npm run build:prod", true), ("npm --prefix app run build", true),
      ("./gradlew :app:assembleDebug", true), ("./gradlew assembleRelease", true),
      ("docker compose up -d --build", true), ("yarn workspace app build", true),
      ("pnpm exec vitest run", true), ("cd ui && npx vite build", true),
    ]
    let script = ShellAdmission.selectiveCheck("exit 42", variable: "EXAMPLE")
    for shell in ["/bin/bash", "/bin/zsh"] {
      for (text, heavy) in fixtures {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: shell)
        child.arguments = [shell == "/bin/zsh" ? "-f" : "--norc", "-c", script]
        child.environment = ["EXAMPLE": text, "PATH": "/usr/bin:/bin"]
        try child.run()
        child.waitUntilExit()
        XCTAssertEqual(child.terminationStatus, heavy ? 42 : 0, shell + " " + text)
      }
    }
  }
}
