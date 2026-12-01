//
//  LocSimView.swift
//  Andromeda (simplified for TrollBox)
//
//  Developed by son3ra1n; trimmed by TrollBox to a single, focused job:
//  spoof ONE fixed location. Pick a point on the map (tap or long-press),
//  the blue arrow becomes a red square while the spoof runs. A star opens
//  saved favourites; the + saves the current point. Faking a moving route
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

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            CustomMapView(tappedCoordinate: $tappedCoordinate, moveToRegion: $mapRegion)
                .ignoresSafeArea(.all, edges: [.top, .leading, .trailing])
                .onChange(of: tappedCoordinate) { newCoord in
                    // A tap / long-press on the map starts the spoof at that spot.
                    guard let coord = newCoord else { return }
                    beginSpoof(gcj: coord.coordinate)
                }

            // Floating controls — SwiftUI buttons ABOVE the map, so they consume
            // their own taps and never register as a map tap.
            VStack(spacing: 14) {
                pastille(system: "star.fill") { showFavorites = true }
                pastille(system: "plus") { addCurrentToFavorites() }
                // Main spoof toggle: blue arrow → red square.
                Button(action: toggleSpoof) {
                    Image(systemName: isSpoofing ? "stop.fill" : "location.fill")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 60, height: 60)
                        .background(isSpoofing ? Color.red : Color.blue)
                        .clipShape(Circle())
                        .shadow(color: (isSpoofing ? Color.red : Color.blue).opacity(0.35),
                                radius: 8, x: 0, y: 4)
                        .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))
                }
            }
            .padding(.trailing, 16)
            .padding(.bottom, 32)
        }
        .sheet(isPresented: $showFavorites) {
            FavoritesView(isPresented: $showFavorites, currentLat: lat, currentLong: long) { favLat, favLong, _ in
                let wgs = CLLocationCoordinate2D(latitude: favLat, longitude: favLong)
                beginSpoofWGS(wgs)
                let gcj = CoordTransform.wgs84ToGcj02(wgs)
                mapRegion = MKCoordinateRegion(center: gcj,
                    span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01))
            }
        }
    }

    // Uniform round control (same style for star / + ; big circle for the toggle).
    private func pastille(system: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 44, height: 44)
                .background(Color.indigo.opacity(0.9))
                .clipShape(Circle())
                .shadow(color: Color.indigo.opacity(0.3), radius: 6, x: 0, y: 3)
                .overlay(Circle().stroke(Color.white.opacity(0.2), lineWidth: 1))
        }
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
        successVibrate()
    }

    private func toggleSpoof() {
        if isSpoofing {
            LocSimManager.stopLocSim()
            isSpoofing = false
            tappedCoordinate = nil   // clears the map pin (CustomMapView)
            successVibrate()
        } else if let coord = tappedCoordinate?.coordinate {
            beginSpoof(gcj: coord)
        } else {
            UIApplication.shared.alert(title: "Pick a point",
                body: "Tap or long-press the map to choose where to spoof.")
        }
    }

    // MARK: - Favourites

    private func addCurrentToFavorites() {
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

// TrollBox: Xcode-only preview, compiled out for the command-line build.
#if TROLLBOX_XCODE_PREVIEWS
#Preview {
    LocSimView()
}
#endif
