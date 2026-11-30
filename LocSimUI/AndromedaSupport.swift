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
            currentUIAlertController = UIAlertController(title: title, message: body, preferredStyle: .alert)
            if withButton { currentUIAlertController?.addAction(.init(title: "OK", style: .cancel)) }
            self.present(alert: currentUIAlertController!)
        }
    }
    func confirmAlert(title: String = "Error", body: String, onOK: @escaping () -> (), noCancel: Bool, onCancel: (() -> ())? = nil, yes: Bool = false) {
        DispatchQueue.main.async {
            currentUIAlertController = UIAlertController(title: title, message: body, preferredStyle: .alert)
            if !noCancel {
                currentUIAlertController?.addAction(.init(title: "Cancel", style: .cancel, handler: { _ in
                    onCancel?()
                }))
            }
            
            let okActionTitle = yes ? "Yes" : "OK"
            currentUIAlertController?.addAction(.init(title: okActionTitle, style: noCancel ? .cancel : .default, handler: { _ in
                onOK()
            }))
            
            self.present(alert: currentUIAlertController!)
        }
    }
    
    func TextFieldAlert(title: String, message: String? = nil, textFieldPlaceHolder: String, secondTextFieldPlaceHolder: String? = nil, completion: @escaping (String?, String?) -> Void) {
        let alertController = UIAlertController(title: title, message: message, preferredStyle: .alert)
        
        alertController.addTextField { (textField) in
            textField.placeholder = textFieldPlaceHolder
        }
        
        if let secondPlaceholder = secondTextFieldPlaceHolder {
            alertController.addTextField { (textField) in
                textField.placeholder = secondPlaceholder
            }
        }
        
        let okAction = UIAlertAction(title: "OK", style: .default) { _ in
            let firstText = alertController.textFields?.first?.text
            let secondText = secondTextFieldPlaceHolder != nil ? alertController.textFields?[1].text : nil
            completion(firstText, secondText)
        }
        
        let cancelAction = UIAlertAction(title: "Cancel", style: .cancel, handler: nil)
        alertController.addAction(okAction)
        alertController.addAction(cancelAction)
        
        present(alert: alertController)
    }
    
    func change(title: String = "Error", body: String) {
        DispatchQueue.main.async {
            currentUIAlertController?.title = title
            currentUIAlertController?.message = body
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
