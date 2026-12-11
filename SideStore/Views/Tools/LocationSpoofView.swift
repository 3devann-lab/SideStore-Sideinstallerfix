//
//  LocationSpoofView.swift
//  SideStore
//

#if os(iOS)
import SwiftUI
import MapKit

struct SavedPlace: Codable, Identifiable, Equatable {
    var name: String
    var latitude: Double
    var longitude: Double
    var id: String { "\(name)|\(latitude)|\(longitude)" }
}

@MainActor
final class LocationSpoofModel: ObservableObject {
    @Published var coordinate = CLLocationCoordinate2D(latitude: 37.3349, longitude: -122.0090)
    @Published var latitudeText = "37.3349"
    @Published var longitudeText = "-122.0090"
    @Published var query = ""
    @Published var results: [MKMapItem] = []
    @Published var isWorking = false
    @Published var status: String?
    @Published var errorMessage: String?
    @Published var isActive = LocationSimulator.shared.isActive
    @Published var places: [SavedPlace] = []
    @Published var recenterToken = 0

    private let placesKey = "locationSpoofPlaces"

    init() {
        if let data = UserDefaults.standard.data(forKey: placesKey),
           let saved = try? JSONDecoder().decode([SavedPlace].self, from: data) {
            places = saved
        }
    }

    func pick(_ coordinate: CLLocationCoordinate2D, recenter: Bool = false) {
        self.coordinate = coordinate
        latitudeText = String(format: "%.6f", coordinate.latitude)
        longitudeText = String(format: "%.6f", coordinate.longitude)
        if recenter { recenterToken += 1 }
    }

    func applyTypedCoordinates() {
        guard let lat = Double(latitudeText.replacingOccurrences(of: ",", with: ".")),
              let lon = Double(longitudeText.replacingOccurrences(of: ",", with: ".")),
              (-90...90).contains(lat), (-180...180).contains(lon) else {
            errorMessage = NSLocalizedString("Enter a latitude between -90 and 90 and a longitude between -180 and 180.", comment: "")
            return
        }
        pick(CLLocationCoordinate2D(latitude: lat, longitude: lon), recenter: true)
    }

    func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { results = []; return }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        do {
            results = try await MKLocalSearch(request: request).start().mapItems
        } catch {
            results = []
            errorMessage = error.localizedDescription
        }
    }

    func choose(_ item: MKMapItem) {
        pick(item.placemark.coordinate, recenter: true)
        query = item.name ?? query
        results = []
    }

    func savePlace(named name: String) {
        places.insert(SavedPlace(name: name, latitude: coordinate.latitude, longitude: coordinate.longitude), at: 0)
        persist()
    }

    func delete(_ place: SavedPlace) {
        places.removeAll { $0 == place }
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(try? JSONEncoder().encode(places), forKey: placesKey)
    }

    func simulate() async {
        isWorking = true
        status = NSLocalizedString("Connecting to your device…", comment: "")
        defer { isWorking = false }
        do {
            try await LocationSimulator.shared.set(latitude: coordinate.latitude, longitude: coordinate.longitude)
            isActive = true
            status = String(format: NSLocalizedString("Location set to %.5f, %.5f", comment: ""), coordinate.latitude, coordinate.longitude)
        } catch {
            status = nil
            errorMessage = error.localizedDescription
        }
    }

    func stop() async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await LocationSimulator.shared.clear()
            status = NSLocalizedString("Your real location is back.", comment: "")
        } catch {
            errorMessage = error.localizedDescription
        }
        isActive = LocationSimulator.shared.isActive
    }
}

struct LocationSpoofView: View {
    @StateObject private var model = LocationSpoofModel()

    init() {}

    var body: some View {
        ToolScreen(NSLocalizedString("Location", comment: "")) {
            if !LocationSimulator.isAvailable {
                warning(NSLocalizedString("This build can't reach the device's location service.", comment: ""))
            }
            searchCard
            PinMapView(coordinate: model.coordinate, recenterToken: model.recenterToken) { model.pick($0) }
                .frame(height: 320)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            coordinateCard
            actionCard
            placesCard
            ToolSection(NSLocalizedString("How it works", comment: ""), icon: "info.circle.fill") {
                Text(NSLocalizedString("SideStore mounts the Developer Disk Image, then tells iOS to use this location for every app. Keep the WireGuard tunnel on. The fake location lasts while SideStore keeps its connection open, so SideStore plays silent audio in the background to stay alive. Tap Stop or restart your iPhone to get your real location back.", comment: ""))
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
        }
        .alert(NSLocalizedString("Location", comment: ""),
               isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            SwiftUI.Button(NSLocalizedString("OK", comment: ""), role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.footnote)
            .foregroundColor(.orange)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(cornerRadius: 18, tint: .orange)
    }

    private var searchCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                TextField(NSLocalizedString("Search a place or address", comment: ""), text: $model.query)
                    .disableAutocorrection(true)
                    .onSubmit { Task { await model.search() } }
                    .submitLabel(.search)
            }
            .padding(12)
            .glassCard(cornerRadius: 16)

            ForEach(model.results, id: \.self) { item in
                SwiftUI.Button { model.choose(item) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name ?? "").font(.subheadline.weight(.semibold))
                        Text(item.placemark.title ?? "").font(.caption).foregroundColor(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .glassCard(cornerRadius: 14)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var coordinateCard: some View {
        ToolSection(NSLocalizedString("Coordinates", comment: ""), icon: "mappin.and.ellipse") {
            HStack(spacing: 10) {
                coordinateField(NSLocalizedString("Latitude", comment: ""), text: $model.latitudeText)
                coordinateField(NSLocalizedString("Longitude", comment: ""), text: $model.longitudeText)
            }
            SwiftUI.Button { model.applyTypedCoordinates() } label: {
                Label(NSLocalizedString("Move Pin", comment: ""), systemImage: "arrow.right.circle").frame(maxWidth: .infinity)
            }
            .glassButton()
            Text(NSLocalizedString("Tap or long-press the map to drop the pin.", comment: ""))
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    private func coordinateField(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundColor(.secondary)
            TextField(title, text: text)
                .keyboardType(.numbersAndPunctuation)
                .font(.system(.body, design: .monospaced))
                .padding(10)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private var actionCard: some View {
        VStack(spacing: 10) {
            if let status = model.status {
                Label(status, systemImage: model.isActive ? "location.fill" : "location")
                    .font(.footnote.weight(.semibold))
                    .foregroundColor(model.isActive ? .green : .secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 12) {
                SwiftUI.Button { Task { await model.simulate() } } label: {
                    Group {
                        if model.isWorking { ProgressView() } else { Label(NSLocalizedString("Spoof Here", comment: ""), systemImage: "location.fill") }
                    }
                    .frame(maxWidth: .infinity)
                }
                .glassButton(prominent: true)
                .disabled(model.isWorking)

                SwiftUI.Button { Task { await model.stop() } } label: {
                    Label(NSLocalizedString("Stop", comment: ""), systemImage: "location.slash").frame(maxWidth: .infinity)
                }
                .glassButton(tint: .red)
                .disabled(model.isWorking || !model.isActive)
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22, tint: model.isActive ? .green : nil)
    }

    private var placesCard: some View {
        ToolSection(NSLocalizedString("Saved Places", comment: ""), icon: "star.fill") {
            SwiftUI.Button {
                UIGlass.prompt(title: NSLocalizedString("Save Place", comment: ""), text: model.query,
                               placeholder: NSLocalizedString("Name", comment: ""),
                               action: NSLocalizedString("Save", comment: "")) { model.savePlace(named: $0) }
            } label: {
                Label(NSLocalizedString("Save Current Pin", comment: ""), systemImage: "star").frame(maxWidth: .infinity)
            }
            .glassButton()

            ForEach(model.places) { place in
                HStack {
                    SwiftUI.Button {
                        model.pick(CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude), recenter: true)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(place.name).font(.subheadline.weight(.semibold))
                            Text(String(format: "%.5f, %.5f", place.latitude, place.longitude))
                                .font(.caption.monospacedDigit())
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    SwiftUI.Button(role: .destructive) { model.delete(place) } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }
}

struct PinMapView: UIViewRepresentable {
    let coordinate: CLLocationCoordinate2D
    let recenterToken: Int
    let onPick: (CLLocationCoordinate2D) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.showsUserLocation = false
        map.pointOfInterestFilter = .includingAll
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handle(_:)))
        map.addGestureRecognizer(tap)
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handle(_:)))
        map.addGestureRecognizer(press)
        map.addAnnotation(context.coordinator.pin)
        context.coordinator.pin.coordinate = coordinate
        map.setRegion(MKCoordinateRegion(center: coordinate, latitudinalMeters: 4000, longitudinalMeters: 4000), animated: false)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.onPick = onPick
        context.coordinator.pin.coordinate = coordinate
        if context.coordinator.lastToken != recenterToken {
            context.coordinator.lastToken = recenterToken
            map.setCenter(coordinate, animated: true)
        }
    }

    final class Coordinator: NSObject {
        var onPick: (CLLocationCoordinate2D) -> Void
        let pin = MKPointAnnotation()
        var lastToken = 0

        init(onPick: @escaping (CLLocationCoordinate2D) -> Void) {
            self.onPick = onPick
        }

        @objc func handle(_ recognizer: UIGestureRecognizer) {
            guard let map = recognizer.view as? MKMapView else { return }
            if let press = recognizer as? UILongPressGestureRecognizer, press.state != .began { return }
            if recognizer is UITapGestureRecognizer, recognizer.state != .ended { return }
            onPick(map.convert(recognizer.location(in: map), toCoordinateFrom: map))
        }
    }
}
#endif
