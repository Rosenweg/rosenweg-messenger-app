import Cocoa
import FlutterMacOS

/// Laufender Ton (NSSound braucht eine Referenz, solange er spielt).
private var rosenwegTon: NSSound?

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    // Kleiner geht die Bedienung nicht mehr sinnvoll (Handy-Layout ab 400 px).
    self.contentMinSize = NSSize(width: 400, height: 560)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // Eigene Toene der offenen App (lib/plattform/toene.dart): kurze WAV aus dem Cache
    let toene = FlutterMethodChannel(
      name: "ch.rosenweg4303.messenger/toene", binaryMessenger: flutterViewController.engine.binaryMessenger)
    toene.setMethodCallHandler { call, result in
      guard call.method == "spielen", let a = call.arguments as? [String: Any], let pfad = a["pfad"] as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      rosenwegTon = NSSound(contentsOfFile: pfad, byReference: false)
      result(rosenwegTon?.play() ?? false)
    }

    super.awakeFromNib()
  }
}
