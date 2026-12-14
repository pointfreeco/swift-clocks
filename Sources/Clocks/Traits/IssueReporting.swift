#if IssueReporting
  import IssueReporting
#elseif canImport(os)
  import Foundation
  import os

  nonisolated(unsafe) private let dso: UnsafeRawPointer = {
    for index in 0..<_dyld_image_count() {
      guard
        let name = _dyld_get_image_name(index),
        String(cString: name).hasSuffix("/SwiftUI"),
        let header = _dyld_get_image_header(index)
      else { continue }
      return UnsafeRawPointer(header)
    }
    return UnsafeRawPointer(#dsohandle)
  }()
#endif

@_transparent
package func reportIssue(
  _ message: @autoclosure () -> String? = nil,
  fileID: StaticString = #fileID,
  filePath: StaticString = #filePath,
  line: UInt = #line,
  column: UInt = #column
) {
  guard let message = message() else { return }
  #if IssueReporting
    IssueReporting.reportIssue(
      message,
      fileID: fileID,
      filePath: filePath,
      line: line,
      column: column
    )
  #elseif canImport(os)
    guard ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1"
    else {
      print("🟣 \(fileID):\(line): \(message)")
      return
    }
    let moduleName = String(
      Substring("\(fileID)".utf8.prefix(while: { $0 != UTF8.CodeUnit(ascii: "/") }))
    )
    os_log(
      .fault,
      dso: dso,
      log: OSLog(subsystem: "com.apple.runtime-issues", category: moduleName),
      "%@",
      message
    )
  #else
    print("\(fileID):\(line): \(message)")
  #endif
}
