//
//  AndromedaSupport.swift
//  Helpers the Andromeda LocSim files depend on, copied verbatim from
//  Andromeda (github.com/Son3ra1n/Andromeda, GPL-3.0):
//    - AppSettings            ← Geranium/GeraniumApp.swift
//    - UIApplication alerts   ← Geranium/Libs/Addon.swift
//    - successVibrate()       ← Geranium/Libs/Addon.swift
//

import SwiftUI
import UIKit

// TrollBox i18n bridge (agreed addition on top of the Andromeda port).
// LocSimUI.dylib is dlopen()ed inside TrollBox, so the app's TBL10n class is
// already loaded: resolve each string in the language picked in TrollBox's
// settings. Falls back to the English key if TBL10n isn't there.
func tbl(_ key: String) -> String {
    let sel = NSSelectorFromString("s:")
    guard let cls: AnyClass = NSClassFromString("TBL10n"),
          let m = class_getClassMethod(cls, sel) else { return key }
    typealias Fn = @convention(c) (AnyClass, Selector, NSString) -> Unmanaged<NSString>
    let fn = unsafeBitCast(method_getImplementation(m), to: Fn.self)
    return fn(cls, sel, key as NSString).takeUnretainedValue() as String
}

// TrollBox: LocSimUI is built for iOS 14 too, and Color.indigo is iOS 15+.
// Same colour from UIKit's systemIndigo (iOS 13+).
extension Color {
    static let tbIndigo = Color(UIColor.systemIndigo)
}

class AppSettings: ObservableObject {
    @AppStorage("TSBypass") var tsBypass: Bool = false
    @AppStorage("UPDBypass") var updBypass: Bool = false
    @AppStorage("isLoggingAllowed") var loggingAllowed: Bool = true
    @AppStorage("isFirstRun") var isFirstRun: Bool = true
    @AppStorage("minimSizeC") var minimSizeC: Double = 50.0
    @AppStorage("keepCheckBoxesC") var keepCheckBoxesC: Bool = true
    @AppStorage("LocSimAttempts") var locSimAttemptNB: Int = 1
    @AppStorage("locSimMultipleAttempts") var locSimMultipleAttempts: Bool = false
    @AppStorage("usrUUID") var usrUUID: String = UIDevice.current.identifierForVendor?.uuidString ?? "unknown"
    @AppStorage("languageCode") var languageCode: String = ""
    @AppStorage("defaultTab") var defaultTab: Int = 1
    @AppStorage("firstCleanerTime") var firstCleanerTime: Bool = true
    @AppStorage("tmpClean") var tmpClean: Bool = true
    @AppStorage("getSizes") var getSizes: Bool = false
}

var currentUIAlertController: UIAlertController?

extension UIApplication {
    func dismissAlert(animated: Bool) {
        DispatchQueue.main.async {
            currentUIAlertController?.dismiss(animated: animated)
        }
    }
    func alert(title: String = "Error", body: String, animated: Bool = true, withButton: Bool = true) {
        DispatchQueue.main.async {
            currentUIAlertController = UIAlertController(title: tbl(title), message: tbl(body), preferredStyle: .alert)
            if withButton { currentUIAlertController?.addAction(.init(title: tbl("OK"), style: .cancel)) }
            self.present(alert: currentUIAlertController!)
        }
    }
    func confirmAlert(title: String = "Error", body: String, onOK: @escaping () -> (), noCancel: Bool, onCancel: (() -> ())? = nil, yes: Bool = false) {
        DispatchQueue.main.async {
            currentUIAlertController = UIAlertController(title: tbl(title), message: tbl(body), preferredStyle: .alert)
            if !noCancel {
                currentUIAlertController?.addAction(.init(title: tbl("Cancel"), style: .cancel, handler: { _ in
                    onCancel?()
                }))
            }
            
            let okActionTitle = yes ? tbl("Yes") : tbl("OK")
            currentUIAlertController?.addAction(.init(title: okActionTitle, style: noCancel ? .cancel : .default, handler: { _ in
                onOK()
            }))
            
            self.present(alert: currentUIAlertController!)
        }
    }
    
    func TextFieldAlert(title: String, message: String? = nil, textFieldPlaceHolder: String, secondTextFieldPlaceHolder: String? = nil, completion: @escaping (String?, String?) -> Void) {
        let alertController = UIAlertController(title: tbl(title), message: message.map(tbl), preferredStyle: .alert)
        
        alertController.addTextField { (textField) in
            textField.placeholder = tbl(textFieldPlaceHolder)
        }
        
        if let secondPlaceholder = secondTextFieldPlaceHolder {
            alertController.addTextField { (textField) in
                textField.placeholder = tbl(secondPlaceholder)
            }
        }
        
        let okAction = UIAlertAction(title: tbl("OK"), style: .default) { _ in
            let firstText = alertController.textFields?.first?.text
            let secondText = secondTextFieldPlaceHolder != nil ? alertController.textFields?[1].text : nil
            completion(firstText, secondText)
        }
        
        let cancelAction = UIAlertAction(title: tbl("Cancel"), style: .cancel, handler: nil)
        alertController.addAction(okAction)
        alertController.addAction(cancelAction)
        
        present(alert: alertController)
    }
    
    func change(title: String = "Error", body: String) {
        DispatchQueue.main.async {
            currentUIAlertController?.title = tbl(title)
            currentUIAlertController?.message = tbl(body)
        }
    }
    
    func present(alert: UIAlertController) {
        if let windowScene = self.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene,
           var topController = windowScene.windows.first?.rootViewController {
            while let presentedViewController = topController.presentedViewController {
                topController = presentedViewController
            }
            topController.present(alert, animated: true)
        }
    }
}

func successVibrate() {
    let generator = UINotificationFeedbackGenerator()
    generator.notificationOccurred(.success)
}
