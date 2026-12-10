import AudioToolbox
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // Eigene Toene der offenen App (lib/plattform/toene.dart): kurze WAV aus dem Cache
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "RosenwegToene") {
      let kanal = FlutterMethodChannel(name: "ch.rosenweg4303.messenger/toene", binaryMessenger: registrar.messenger())
      kanal.setMethodCallHandler { call, result in
        guard call.method == "spielen", let a = call.arguments as? [String: Any], let pfad = a["pfad"] as? String else {
          result(FlutterMethodNotImplemented)
          return
        }
        var ton: SystemSoundID = 0
        guard AudioServicesCreateSystemSoundID(URL(fileURLWithPath: pfad) as CFURL, &ton) == kAudioServicesNoError else {
          result(false)
          return
        }
        AudioServicesPlaySystemSoundWithCompletion(ton) { AudioServicesDisposeSystemSoundID(ton) }
        result(true)
      }
    }
  }
}
