import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, UIDocumentPickerDelegate {
  private var pendingSave: FlutterResult?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "QingjiBackup") else { return }
    FlutterMethodChannel(name: "qingji/files", binaryMessenger: registrar.messenger())
      .setMethodCallHandler { [weak self] call, reply in
        guard call.method == "save", let path = call.arguments as? String else {
          reply(FlutterMethodNotImplemented)
          return
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let self, self.pendingSave == nil,
              var presenter = scenes.first(where: { $0.activationState == .foregroundActive })?
                .windows.first(where: { $0.isKeyWindow })?.rootViewController else {
          reply(FlutterError(code: "unavailable", message: "无法打开文件选择器", details: nil))
          return
        }
        while let next = presenter.presentedViewController { presenter = next }
        let picker = UIDocumentPickerViewController(forExporting: [URL(fileURLWithPath: path)], asCopy: true)
        picker.delegate = self
        self.pendingSave = reply
        presenter.present(picker, animated: true)
      }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    pendingSave?(false)
    pendingSave = nil
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    pendingSave?(!urls.isEmpty)
    pendingSave = nil
  }
}
