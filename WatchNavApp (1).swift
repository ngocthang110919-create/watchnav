import SwiftUI
import MapKit
import CoreLocation
import UserNotifications

@main
struct WatchNavApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}

final class Navigator: NSObject, ObservableObject, CLLocationManagerDelegate, UNUserNotificationCenterDelegate {
    @Published var status = "Nhập nơi muốn đến"
    @Published var wazeURL: URL?
    private let manager = CLLocationManager()
    private var steps: [MKRoute.Step] = []
    private var index = 0
    private var warned = false
    private var closest = Double.infinity

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        manager.requestWhenInUseAuthorization()
    }

    func testWatch() {
        DispatchQueue.main.asyncAfter(deadline: .now()) {
            self.notify("Thử đồng hồ", "200 m, rẽ trái", delay: 8)
            self.status = "Khóa màn hình ngay, 8 giây nữa có thông báo"
        }
    }

    @MainActor
    func start(to query: String) async {
        guard let here = manager.location else {
            status = "Chưa có GPS, đợi vài giây rồi bấm lại"
            manager.requestLocation()
            return
        }
        status = "Đang tìm đường..."
        wazeURL = nil
        do {
            let search = MKLocalSearch.Request()
            search.naturalLanguageQuery = query
            search.region = MKCoordinateRegion(center: here.coordinate,
                                               latitudinalMeters: 30000, longitudinalMeters: 30000)
            guard let place = try await MKLocalSearch(request: search).start().mapItems.first else {
                status = "Không tìm thấy địa điểm"
                return
            }
            let request = MKDirections.Request()
            request.source = MKMapItem(placemark: MKPlacemark(coordinate: here.coordinate))
            request.destination = place
            request.transportType = .automobile
            guard let route = try await MKDirections(request: request).calculate().routes.first else {
                status = "Không tìm được đường"
                return
            }
            let c = place.placemark.coordinate
            wazeURL = URL(string: "https://waze.com/ul?ll=\(c.latitude),\(c.longitude)&navigate=yes")
            steps = route.steps.filter { !$0.instructions.isEmpty }
            index = 0
            warned = false
            closest = .infinity
            manager.allowsBackgroundLocationUpdates = true
            manager.showsBackgroundLocationIndicator = true
            manager.startUpdatingLocation()
            status = "Đang đi đến \(place.name ?? query)"
        } catch {
            status = "Lỗi: \(error.localizedDescription)"
        }
    }

    func stop() {
        manager.stopUpdatingLocation()
        steps = []
        status = "Đã dừng"
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        if m.authorizationStatus == .authorizedWhenInUse || m.authorizationStatus == .authorizedAlways {
            m.requestLocation()
        }
    }

    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}

    func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let here = locations.last, index < steps.count else { return }
        let step = steps[index]
        let line = step.polyline
        guard line.pointCount > 0 else { return }
        // Điểm cuối của đoạn là chỗ cần thực hiện chỉ dẫn
        let end = line.points()[line.pointCount - 1].coordinate
        let d = here.distance(from: CLLocation(latitude: end.latitude, longitude: end.longitude))
        closest = min(closest, d)
        status = "\(Int(d)) m: \(step.instructions)"

        if !warned && d < 200 {
            warned = true
            notify("\(Int(d / 10) * 10) m", step.instructions)
        }
        // Đã tới chỗ rẽ, hoặc vừa đi qua
        if d < 35 || (closest < 60 && d > closest + 30) {
            notify("Ngay bây giờ", step.instructions)
            index += 1
            warned = false
            closest = .infinity
            if index == steps.count { stop(); status = "Đã đến nơi" }
        }
    }

    private func notify(_ title: String, _ body: String, delay: TimeInterval = 0) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = delay > 0 ? UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false) : nil
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: trigger))
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .sound])
    }
}

struct ContentView: View {
    @StateObject private var nav = Navigator()
    @State private var destination = ""

    var body: some View {
        VStack(spacing: 20) {
            Text(nav.status).font(.title2).multilineTextAlignment(.center)
            TextField("Địa chỉ hoặc tên địa điểm", text: $destination)
                .textFieldStyle(.roundedBorder)
            Button("Bắt đầu dẫn đường") { Task { await nav.start(to: destination) } }
                .buttonStyle(.borderedProminent)
                .disabled(destination.isEmpty)
            if let url = nav.wazeURL {
                Link("Mở Waze đến điểm này", destination: url)
                    .buttonStyle(.bordered)
            }
            Button("Dừng") { nav.stop() }
            Button("Thử thông báo lên đồng hồ") { nav.testWatch() }
        }
        .padding()
    }
}
