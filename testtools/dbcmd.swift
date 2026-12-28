import Foundation
// Optional local diagnostics: launch DuckBuddy with --debug, then run:
// swift testtools/dbcmd.swift quack|squeak|land|fall
let cmd = CommandLine.arguments.dropFirst().first ?? "quack"
guard ["quack", "squeak", "land", "fall"].contains(cmd) else { exit(2) }
DistributedNotificationCenter.default().postNotificationName(Notification.Name("com.zhurakov.duckbuddy.debug"), object: nil, userInfo: ["cmd": cmd], deliverImmediately: true)
