import Foundation
let a = CommandLine.arguments
let u = URL(fileURLWithPath: a[2])
do {
  if a[1] == "evict" { try FileManager.default.evictUbiquitousItem(at: u) }
  else { try FileManager.default.startDownloadingUbiquitousItem(at: u) }
  print("ok")
} catch { print("ERR", error) }
