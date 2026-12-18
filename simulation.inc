    sleep()
    precondition(gate != nil && covers.count == NSScreen.screens.count && !active)
    screens()
    lock()
    wake()
    gate!.first.stringValue="731954"
    enterPIN()
    precondition(systemLocked && gate != nil && !active)
    unlock()
    gate!.first.stringValue="000000"
    enterPIN()
    precondition(failures==1 && gate != nil)
    gate!.first.stringValue="731954"
    enterPIN()
    precondition(failures==0)
    DispatchQueue.main.asyncAfter(deadline:.now()+0.8) {
      precondition(self.gate == nil && self.covers.isEmpty)
      print("Sleep, screens, system lock, wake, wrong PIN, correct PIN and dismissal OK")
      exit(0)
    }
