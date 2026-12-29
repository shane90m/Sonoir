import AppKit
@main struct SettingsTests {
    static func main(){
        _ = NSApplication.shared
        let window=SettingsWindow(contentRect:NSRect(x:0,y:0,width:320,height:240),styleMask:[.titled,.closable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        var closed=false
        let observer=NotificationCenter.default.addObserver(forName:NSWindow.willCloseNotification,object:window,queue:nil){_ in closed=true}
        defer {NotificationCenter.default.removeObserver(observer)}
        let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,characters:"\u{1B}",charactersIgnoringModifiers:"\u{1B}",isARepeat:false,keyCode:53)!
        window.interpretKeyEvents([event])
        precondition(closed)
        print("PASS: Escape closes Settings")
    }
}
