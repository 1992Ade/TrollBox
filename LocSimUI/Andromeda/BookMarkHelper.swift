//
//  BookMarkHelper.swift
//  Andromeda
//
//  Developed by son3ra1n.
//

import Foundation
import SwiftUI

// Andromeda stored favourites in Geranium's app group
// ("group.live.cclerc.geraniumBookmarks"), which TrollBox doesn't own — so
// UserDefaults(suiteName:) returned a container that never persisted and the
// favourites silently did nothing. Use TrollBox's standard defaults instead.
private let bookmarkDefaults = UserDefaults.standard
private let bookmarkKey = "TBLocSimBookmarks"

func BookMarkSave(lat: Double, long: Double, name: String) -> Bool {
    let bookmark: [String: Any] = ["name": name, "lat": lat, "long": long]
    var bookmarks = BookMarkRetrieve()
    bookmarks.append(bookmark)
    bookmarkDefaults.set(bookmarks, forKey: bookmarkKey)
    successVibrate()
    return true
}

func BookMarkRetrieve() -> [[String: Any]] {
    if let bookmarks = bookmarkDefaults.array(forKey: bookmarkKey) as? [[String: Any]] {
        return bookmarks
    } else {
        return []
    }
}

func BookMarkDeleteAt(_ index: Int) {
    var bookmarks = BookMarkRetrieve()
    guard index >= 0 && index < bookmarks.count else { return }
    bookmarks.remove(at: index)
    bookmarkDefaults.set(bookmarks, forKey: bookmarkKey)
}

func isThereAnyMika() -> Bool {
    let plistPath = "/var/mobile/Library/Preferences/com.mika.LocationSimulation.plist"
    guard FileManager.default.fileExists(atPath: plistPath) else {
        return false
    }

    do {
        let data = try Data(contentsOf: URL(fileURLWithPath: plistPath))
        var format: PropertyListSerialization.PropertyListFormat = .xml
        let plist = try PropertyListSerialization.propertyList(from: data, options: .mutableContainersAndLeaves, format: &format)
        guard let plistDict = plist as? [String: Any] else {
            print("Plist is not a dictionary.")
            return false
        }
        if let datasArray = plistDict["datas"] as? [Any] {
            return true
        } else {
            return false
        }

    } catch {
        return false
    }
}


func importMika() {
    let plistPath = "/var/mobile/Library/Preferences/com.mika.LocationSimulation.plist"

    do {
        let data = try Data(contentsOf: URL(fileURLWithPath: plistPath))
        var format: PropertyListSerialization.PropertyListFormat = .xml
        let plist = try PropertyListSerialization.propertyList(from: data, options: .mutableContainersAndLeaves, format: &format)
        guard let plistDict = plist as? [String: Any] else {
            print("not a dictionary")
            return
        }
        if let datasArray = plistDict["datas"] as? [[String: Any]] {
            for dataDict in datasArray {
                if let la = dataDict["la"] as? Double,
                   let lo = dataDict["lo"] as? Double,
                   let remark = dataDict["remark"] as? String {
                    BookMarkSave(lat: la, long: lo, name: remark)
                }
            }
        } else {
            print("datas not there")
        }
        UIApplication.shared.alert(title:"Done !",body:"Your saved bookmarks/records from Mika's LocSim were imported.")
    } catch {
        print("cant read file \(error)")
    }
}
