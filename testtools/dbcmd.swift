import Foundation
// usage: dbcmd invite|chase|chasenow|ballchase|tour|fall|beep|hop|land|happy  -> debug hook in DuckBuddy
// (ballchase: go to the Beachball ball now even if it rests; ball state is in $TMPDIR/duckbuddy-debug.txt, line "ball ...")
let cmd = CommandLine.arguments.dropFirst().first ?? "invite"
DistributedNotificationCenter.default().postNotificationName(Notification.Name("com.zhurakov.duckbuddy.debug"), object: nil, userInfo: ["cmd": cmd], deliverImmediately: true)
RunLoop.current.run(until: Date().addingTimeInterval(0.2))
