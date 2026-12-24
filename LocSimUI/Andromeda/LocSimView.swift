//
//  LocSimView.swift
//  Andromeda (simplified for TrollBox)
//
//  Developed by son3ra1n; trimmed by TrollBox to a single, focused job:
//  spoof ONE fixed location. Pick a point on the map (tap or long-press),
//  the blue arrow becomes a red square while the spoof runs. A star opens
//  saved favourites; the + saves the current point; the search bar at the
//  top finds a city, an address or a place. Faking a moving route
//  (joystick, routes, GPX, altitude, timer) is a very specific need that
//  Andromeda itself does well — use Andromeda for that.
//

import SwiftUI
import MapKit
import CoreLocation

struct LocSimView: View {
    @State private var tappedCoordinate: EquatableCoordinate? = nil   // map (GCJ) space
    @State private var mapRegion: MKCoordinateRegion? = nil
    @State private var isSpoofing: Bool = false
    @State private var lat: Double = 0.0     // WGS84, what we actually spoof / save
    @State private var long: Double = 0.0
    @State private var showFavorites: Bool = false
    @State private var query: String = ""       // search bar
    @State private var searching: Bool = false
    private let realLocManager = CLLocationManager()   // for "recenter on real location"

    // TrollBox: pinned to the top of the screen. With the keyboard up, the
    // column of buttons is taller than what is left; the whole screen was then
    // centred on it, and the search bar went behind the navigation bar.
    var body: some View {
        GeometryReader { _ in screen }
            .ignoresSafeArea(.keyboard, edges: .bottom)
    }

    private var screen: some View {
        ZStack(alignment: .bottomTrailing) {
            CustomMapView(tappedCoordinate: $tappedCoordinate, moveToRegion: $mapRegion)
                .ignoresSafeArea(.all, edges: [.top, .leading, .trailing])
            // A tap / long-press only CHOOSES the point (drops a pin). The
            // play button starts the spoof — no auto-start.

            // Floating controls — SwiftUI buttons ABOVE the map, so they consume
            // their own taps and never register as a map tap. Order bottom→top:
            // recenter-real (lowest), play/stop, recenter-chosen, then + and star.
            VStack(spacing: 14) {
                pastille(system: "star.fill") { showFavorites = true }
                pastille(system: "plus") { addCurrentToFavorites() }
                // TrollBox: forget the remembered pin (only when one is set
                // and no spoof is running).
                if tappedCoordinate != nil && !isSpoofing {
                    pastille(system: "mappin.slash") { tappedCoordinate = nil }
                }
                // Recenter on the chosen / spoofed point.
                pastille(system: "scope") { recenterChosen() }
                // Play / stop the spoof: ▶ blue → ⏹ red.
                Button(action: toggleSpoof) {
                    Image(systemName: isSpoofing ? "stop.fill" : "play.fill")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 60, height: 60)
                        .background(isSpoofing ? Color.red : Color.green)
                        .clipShape(Circle())
                        .shadow(color: (isSpoofing ? Color.red : Color.green).opacity(0.35),
                                radius: 8, x: 0, y: 4)
                        .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))
                }
                // Recenter on the REAL location (always the lowest button).
                // Same size as the play button.
                pastille(system: "location.fill", color: .blue, size: 60, iconSize: 24) { recenterReal() }
            }
            .padding(.trailing, 16)
            .padding(.bottom, 32)
        }
        .overlay(searchBar, alignment: .top)
        .onAppear(perform: restoreSpoofState)
        // TrollBox: remember the last pin (WGS84) across screens / launches.
        .onChange(of: tappedCoordinate) { pin in
            if let gcj = pin?.coordinate {
                let wgs = CoordTransform.gcj02ToWgs84(gcj)
                LocSimPersistedState.savePin(lat: wgs.latitude, long: wgs.longitude)
            } else {
                LocSimPersistedState.clearPin()
            }
        }
        .sheet(isPresented: $showFavorites) {
            FavoritesView(isPresented: $showFavorites, currentLat: lat, currentLong: long) { favLat, favLong, _ in
                // Choose the favourite (pin + center); the user presses play to spoof.
                let gcj = CoordTransform.wgs84ToGcj02(CLLocationCoordinate2D(latitude: favLat, longitude: favLong))
                tappedCoordinate = EquatableCoordinate(coordinate: gcj)
                mapRegion = MKCoordinateRegion(center: gcj,
                    span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01))
            }
        }
    }

    // MARK: - Search (TrollBox)

    // Like Free Grind Retro's location screen: a city, an address or a place
    // name; the first result gets the pin and the map goes there. Play still
    // starts the spoof. TextField + onCommit: iOS 14 has no onSubmit.
    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundColor(.secondary)
            TextField(tbl("Search a place…"), text: $query, onCommit: search)
                .disableAutocorrection(true)
                .foregroundColor(.primary)
            if searching {
                ProgressView()
            } else if !query.isEmpty {
                Button(action: { query = "" }) {
                    Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(Color(.secondarySystemBackground).opacity(0.96))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .shadow(color: Color.black.opacity(0.2), radius: 5, x: 0, y: 2)
        .padding(.horizontal, 12)
        .padding(.top, 10)
    }

    private func search() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !searching else { return }
        searching = true
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        MKLocalSearch(request: request).start { response, _ in
            DispatchQueue.main.async {
                searching = false
                guard let item = response?.mapItems.first else {
                    UIApplication.shared.alert(title: "Nothing found",
                        body: "Check the spelling and the Internet connection, or tap the map.")
                    return
                }
                // Already in map space, like a tap on the map.
                let point = item.placemark.coordinate
                tappedCoordinate = EquatableCoordinate(coordinate: point)
                mapRegion = MKCoordinateRegion(center: point,
                    span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02))
            }
        }
    }

    // Uniform round control; default indigo, overridable (blue for recenter-real).
    // TrollBox: 52 pt (was 44 — too easy to miss).
    private func pastille(system: String, color: Color = .tbIndigo, size: CGFloat = 52,
                          iconSize: CGFloat = 20, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: iconSize, weight: .bold))
                .foregroundColor(.white)
                .frame(width: size, height: size)
                .background(color.opacity(0.9))
                .clipShape(Circle())
                .shadow(color: color.opacity(0.3), radius: 6, x: 0, y: 3)
                .overlay(Circle().stroke(Color.white.opacity(0.2), lineWidth: 1))
        }
    }

    // MARK: - Recenter

    private func recenterReal() {
        guard let wgs = realLocManager.location?.coordinate else {
            UIApplication.shared.alert(title: "No location yet",
                body: "Your real position isn't available yet — make sure Location access is allowed.")
            return
        }
        let gcj = CoordTransform.wgs84ToGcj02(wgs)
        mapRegion = MKCoordinateRegion(center: gcj,
            span: MKCoordinateSpan(latitudeDelta: 0.005, longitudeDelta: 0.005))
    }

    private func recenterChosen() {
        var gcj: CLLocationCoordinate2D? = tappedCoordinate?.coordinate
        if gcj == nil && isSpoofing {
            gcj = CoordTransform.wgs84ToGcj02(CLLocationCoordinate2D(latitude: lat, longitude: long))
        }
        guard let center = gcj else {
            UIApplication.shared.alert(title: "No point chosen",
                body: "Tap the map or pick a favourite first.")
            return
        }
        mapRegion = MKCoordinateRegion(center: center,
            span: MKCoordinateSpan(latitudeDelta: 0.005, longitudeDelta: 0.005))
    }

    // MARK: - Spoof control

    private func beginSpoof(gcj: CLLocationCoordinate2D) {
        beginSpoofWGS(CoordTransform.gcj02ToWgs84(gcj))
    }

    private func beginSpoofWGS(_ wgs: CLLocationCoordinate2D) {
        lat = wgs.latitude
        long = wgs.longitude
        let location = CLLocation(coordinate: wgs, altitude: 0,
                                  horizontalAccuracy: 5, verticalAccuracy: 5, timestamp: Date())
        LocSimManager.startLocSim(location: location)
        isSpoofing = true
        LocSimPersistedState.save(lat: wgs.latitude, long: wgs.longitude)
        successVibrate()
    }

    private func toggleSpoof() {
        if isSpoofing {
            LocSimManager.stopLocSim()
            isSpoofing = false
            LocSimPersistedState.clear()
            // The pin stays (remembered); the "pin slash" button removes it.
            successVibrate()
        } else if let coord = tappedCoordinate?.coordinate {
            beginSpoof(gcj: coord)
        } else {
            UIApplication.shared.alert(title: "Pick a point",
                body: "Tap or long-press the map to choose where to spoof.")
        }
    }

    // MARK: - Persisted state (TrollBox)

    // The simulation keeps running in locationd after this screen is left;
    // only the SwiftUI @State was lost. Bring the pin, the map position and
    // the red stop button back when LocSim reopens.
    private func restoreSpoofState() {
        guard !isSpoofing else { return }
        guard let wgs = LocSimPersistedState.activeCoordinate() else {
            // No running spoof: bring back the last pin, if any.
            guard tappedCoordinate == nil, let pin = LocSimPersistedState.lastPin() else { return }
            let gcj = CoordTransform.wgs84ToGcj02(pin)
            tappedCoordinate = EquatableCoordinate(coordinate: gcj)
            mapRegion = MKCoordinateRegion(center: gcj,
                span: MKCoordinateSpan(latitudeDelta: 0.005, longitudeDelta: 0.005))
            return
        }
        lat = wgs.latitude
        long = wgs.longitude
        isSpoofing = true
        let gcj = CoordTransform.wgs84ToGcj02(wgs)
        tappedCoordinate = EquatableCoordinate(coordinate: gcj)
        mapRegion = MKCoordinateRegion(center: gcj,
            span: MKCoordinateSpan(latitudeDelta: 0.005, longitudeDelta: 0.005))
    }

    // MARK: - Favourites

    private func addCurrentToFavorites() {
        // The pin on the map (tapped or searched), else the running spoof.
        var lat = self.lat, long = self.long
        if !isSpoofing, let gcj = tappedCoordinate?.coordinate {
            let wgs = CoordTransform.gcj02ToWgs84(gcj)
            lat = wgs.latitude
            long = wgs.longitude
        }
        guard lat != 0 || long != 0 else {
            UIApplication.shared.alert(title: "No point chosen",
                body: "Choose a point on the map (or start a spoof) first.")
            return
        }
        UIApplication.shared.TextFieldAlert(
            title: "Save favourite",
            message: String(format: "%.6f, %.6f", lat, long),
            textFieldPlaceHolder: "Name (e.g. Home, Work)"
        ) { name, _ in
            guard let name = name, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            _ = BookMarkSave(lat: lat, long: long, name: name)
        }
    }
}

// TrollBox: remembers the running spoof across screens / app launches.
// Stored with the boot time: a reboot ends the simulation, so a state saved
// before the last boot is discarded instead of showing a stale red button.
enum LocSimPersistedState {
    private static let activeKey = "TBLocSimActive"
    private static let latKey    = "TBLocSimLat"
    private static let longKey   = "TBLocSimLong"
    private static let bootKey   = "TBLocSimBootTime"
    private static let pinLatKey  = "TBLocSimPinLat"
    private static let pinLongKey = "TBLocSimPinLong"
    private static let pinSetKey  = "TBLocSimPinSet"

    // Last chosen pin (kept until the user removes it, reboot or not).
    static func savePin(lat: Double, long: Double) {
        let d = UserDefaults.standard
        d.set(true, forKey: pinSetKey)
        d.set(lat, forKey: pinLatKey)
        d.set(long, forKey: pinLongKey)
    }

    static func clearPin() {
        UserDefaults.standard.set(false, forKey: pinSetKey)
    }

    static func lastPin() -> CLLocationCoordinate2D? {
        let d = UserDefaults.standard
        guard d.bool(forKey: pinSetKey) else { return nil }
        return CLLocationCoordinate2D(latitude: d.double(forKey: pinLatKey),
                                      longitude: d.double(forKey: pinLongKey))
    }

    private static func bootTime() -> Int {
        var tv = timeval()
        var size = MemoryLayout<timeval>.stride
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &tv, &size, nil, 0) == 0 else { return 0 }
        return Int(tv.tv_sec)
    }

    static func save(lat: Double, long: Double) {
        let d = UserDefaults.standard
        d.set(true, forKey: activeKey)
        d.set(lat, forKey: latKey)
        d.set(long, forKey: longKey)
        d.set(bootTime(), forKey: bootKey)
    }

    static func clear() {
        UserDefaults.standard.set(false, forKey: activeKey)
    }

    static func activeCoordinate() -> CLLocationCoordinate2D? {
        let d = UserDefaults.standard
        guard d.bool(forKey: activeKey) else { return nil }
        guard d.integer(forKey: bootKey) == bootTime() else { clear(); return nil }
        return CLLocationCoordinate2D(latitude: d.double(forKey: latKey),
                                      longitude: d.double(forKey: longKey))
    }
}

// TrollBox: Xcode-only preview, compiled out for the command-line build.
#if TROLLBOX_XCODE_PREVIEWS
#Preview {
    LocSimView()
}
#endif
