import SwiftUI
import Network
import CoreMotion

class SonyTVController: ObservableObject {
    @Published var tvIP: String = "192.168.1.45"
    @Published var pskKey: String = "0000"
    @Published var statusMessage: String = "Bağlantı Hazır"
    @Published var isAirMouseActive: Bool = false
    @Published var keyboardText: String = ""
    
    private var cursorX: CGFloat = 960
    private var cursorY: CGFloat = 540
    private let motionManager = CMMotionManager()
    
    enum BraviaCommand: String {
        case power = "AAAAAQAAAAEAAAAVAw=="
        case home = "AAAAAQAAAAEAAABgAw=="
        case back = "AAAAAgAAAJcAAAAjAw=="
        case up = "AAAAAQAAAAEAAAB0Aw=="
        case down = "AAAAAQAAAAEAAAB1Aw=="
        case left = "AAAAAQAAAAEAAAA0Aw=="
        case right = "AAAAAQAAAAEAAAAzAw=="
        case confirm = "AAAAAQAAAAEAAABlAw=="
        case volUp = "AAAAAQAAAAEAAAASAw=="
        case volDown = "AAAAAQAAAAEAAAATAw=="
        case mute = "AAAAAQAAAAEAAAAUAw=="
    }
    
    enum BraviaApp: String {
        case netflix = "com.sony.dtv.com.netflix.ninja.com.netflix.ninja.MainActivity"
        case youtube = "com.sony.dtv.com.google.android.youtube.tv.com.google.android.apps.youtube.tv.activity.ShellActivity"
        case primeVideo = "com.sony.dtv.com.amazon.amazonvideo.livingroom.com.amazon.ignition.IgnitionActivity"
    }
    
    func sendKey(_ command: BraviaCommand) {
        guard let url = URL(string: "http://\(tvIP)/sony/ircc") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("text/xml; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("\"urn:schemas-sony-com:service:IRCC:1#X_SendIRCC\"", forHTTPHeaderField: "SOAPACTION")
        request.setValue(pskKey, forHTTPHeaderField: "X-Auth-PSK")
        
        let soapBody = """
        <?xml version="1.0"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
            <s:Body>
                <u:X_SendIRCC xmlns:u="urn:schemas-sony-com:service:IRCC:1">
                    <IRCCCode>\(command.rawValue)</IRCCCode>
                </u:X_SendIRCC>
            </s:Body>
        </s:Envelope>
        """
        request.httpBody = soapBody.data(using: .utf8)
        executeRequest(request, successMsg: "Tuş Gönderildi")
    }
    
    func launchApp(_ app: BraviaApp) {
        guard let url = URL(string: "http://\(tvIP)/sony/appControl") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(pskKey, forHTTPHeaderField: "X-Auth-PSK")
        
        let jsonBody: [String: Any] = [
            "method": "setActiveApp",
            "id": 601,
            "params": [["uri": app.rawValue]],
            "version": "1.0"
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: jsonBody)
        executeRequest(request, successMsg: "Uygulama Açılıyor...")
    }
    
    func sendTextToTV() {
        guard !keyboardText.isEmpty else { return }
        let escapedText = keyboardText.replacingOccurrences(of: " ", with: "%s")
        sendRawCommand("TEXT:\(escapedText)")
        self.statusMessage = "Metin Gönderildi"
        self.keyboardText = ""
    }
    
    func toggleAirMouse() {
        isAirMouseActive.toggle()
        if isAirMouseActive { startGyroscope() } else { stopGyroscope() }
    }
    
    private func startGyroscope() {
        guard motionManager.isGyroAvailable else {
            statusMessage = "Jiroskop kullanılamıyor"
            isAirMouseActive = false
            return
        }
        motionManager.gyroUpdateInterval = 1.0 / 60.0
        motionManager.startGyroUpdates(to: .main) { [weak self] data, _ in
            guard let self = self, let data = data else { return }
            let deltaX = CGFloat(-data.rotationRate.z) * 18.0
            let deltaY = CGFloat(-data.rotationRate.x) * 18.0
            if abs(deltaX) > 0.8 || abs(deltaY) > 0.8 {
                self.moveMouse(deltaX: deltaX, deltaY: deltaY, sensitivity: 1.0)
            }
        }
        statusMessage = "Air Mouse Aktif"
    }
    
    func stopGyroscope() {
        motionManager.stopGyroUpdates()
        statusMessage = "Trackpad Modu"
    }
    
    func moveMouse(deltaX: CGFloat, deltaY: CGFloat, sensitivity: CGFloat = 1.8) {
        cursorX = min(max(0, cursorX + (deltaX * sensitivity)), 1920)
        cursorY = min(max(0, cursorY + (deltaY * sensitivity)), 1080)
        sendRawCommand("INPUT:MOVE:\(Int(cursorX)):\(Int(cursorY))")
    }
    
    func clickMouse() {
        sendRawCommand("INPUT:CLICK:\(Int(cursorX)):\(Int(cursorY))")
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
    
    private func sendRawCommand(_ payloadString: String) {
        let host = NWEndpoint.Host(tvIP)
        let port = NWEndpoint.Port(integerLiteral: 5555)
        let connection = NWConnection(host: host, port: port, using: .tcp)
        connection.stateUpdateHandler = { state in
            if case .ready = state {
                let payload = "\(payloadString)\n".data(using: .utf8)
                connection.send(content: payload, completion: .contentProcessed({ _ in connection.cancel() }))
            }
        }
        connection.start(queue: .global())
    }
    
    private func executeRequest(_ request: URLRequest, successMsg: String) {
        URLSession.shared.dataTask(with: request) { _, response, error in
            DispatchQueue.main.async {
                if let error = error {
                    self.statusMessage = "Hata: \(error.localizedDescription)"
                } else if let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 {
                    self.statusMessage = successMsg
                }
            }
        }.resume()
    }
}

struct ContentView: View {
    @StateObject private var controller = SonyTVController()
    @State private var showSettings = false
    @State private var showKeyboard = false
    @State private var lastDragPosition: CGPoint? = nil
    
    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 18) {
                    HStack {
                        Button(action: { controller.sendKey(.power) }) {
                            Image(systemName: "power").font(.title3).foregroundColor(.red).padding(12).background(Color(.systemGray6)).clipShape(Circle())
                        }
                        Spacer()
                        Text(controller.statusMessage).font(.caption).foregroundColor(.secondary)
                        Spacer()
                        Button(action: { withAnimation { showKeyboard.toggle() } }) {
                            Image(systemName: "keyboard").font(.title3).foregroundColor(showKeyboard ? .blue : .primary).padding(12).background(Color(.systemGray6)).clipShape(Circle())
                        }
                        Button(action: { showSettings.toggle() }) {
                            Image(systemName: "gearshape.fill").font(.title3).foregroundColor(.primary).padding(12).background(Color(.systemGray6)).clipShape(Circle())
                        }
                    }
                    .padding(.horizontal)
                    
                    if showKeyboard {
                        HStack {
                            TextField("TV'de aramak için yazın...", text: $controller.keyboardText)
                                .textFieldStyle(RoundedBorderTextFieldStyle())
                                .submitLabel(.send)
                                .onSubmit { controller.sendTextToTV() }
                            Button("Gönder") { controller.sendTextToTV() }.buttonStyle(.borderedProminent)
                        }
                        .padding(.horizontal)
                    }
                    
                    HStack(spacing: 12) {
                        AppShortcutButton(title: "Netflix", color: .red) { controller.launchApp(.netflix) }
                        AppShortcutButton(title: "YouTube", color: .pink) { controller.launchApp(.youtube) }
                        AppShortcutButton(title: "Prime", color: .cyan) { controller.launchApp(.primeVideo) }
                    }
                    .padding(.horizontal)
                    
                    ZStack {
                        RoundedRectangle(cornerRadius: 24)
                            .fill(LinearGradient(colors: controller.isAirMouseActive ? [Color.blue.opacity(0.25), Color.purple.opacity(0.2)] : [Color(.systemGray5), Color(.systemGray6)], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .overlay(RoundedRectangle(cornerRadius: 24).stroke(controller.isAirMouseActive ? Color.blue : Color.gray.opacity(0.3), lineWidth: 2))
                        
                        VStack(spacing: 10) {
                            Image(systemName: controller.isAirMouseActive ? "gyroscope" : "cursorarrow.motionlines").font(.system(size: 38)).foregroundColor(.blue)
                            Text(controller.isAirMouseActive ? "Air Mouse Aktif" : "Mouse Trackpad").font(.headline)
                            Text("Tıklamak için alana dokunun").font(.caption2).foregroundColor(.secondary)
                            Button(action: { controller.toggleAirMouse() }) {
                                Label(controller.isAirMouseActive ? "Air Mouse Durdur" : "Air Mouse Başlat", systemImage: "wand.and.rays")
                                    .font(.caption.bold()).padding(.horizontal, 14).padding(.vertical, 8)
                                    .background(controller.isAirMouseActive ? Color.red : Color.blue).foregroundColor(.white).clipShape(Capsule())
                            }
                            .padding(.top, 4)
                        }
                    }
                    .frame(height: 240)
                    .padding(.horizontal)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard !controller.isAirMouseActive else { return }
                                if let last = lastDragPosition {
                                    controller.moveMouse(deltaX: value.location.x - last.x, deltaY: value.location.y - last.y)
                                }
                                lastDragPosition = value.location
                            }
                            .onEnded { value in
                                if abs(value.translation.width) < 5 && abs(value.translation.height) < 5 { controller.clickMouse() }
                                lastDragPosition = nil
                            }
                    )
                    
                    HStack(spacing: 30) {
                        VStack(spacing: 12) {
                            Button(action: { controller.sendKey(.volUp) }) { Image(systemName: "plus").frame(width: 52, height: 52).background(Color(.systemGray6)).cornerRadius(16) }
                            Button(action: { controller.sendKey(.mute) }) { Image(systemName: "speaker.slash.fill").frame(width: 52, height: 42).background(Color(.systemGray6)).cornerRadius(16) }
                            Button(action: { controller.sendKey(.volDown) }) { Image(systemName: "minus").frame(width: 52, height: 52).background(Color(.systemGray6)).cornerRadius(16) }
                        }
                        VStack(spacing: 8) {
                            Button(action: { controller.sendKey(.up) }) { Image(systemName: "chevron.up").frame(width: 52, height: 52).background(Color(.systemGray6)).clipShape(Circle()) }
                            HStack(spacing: 8) {
                                Button(action: { controller.sendKey(.left) }) { Image(systemName: "chevron.left").frame(width: 52, height: 52).background(Color(.systemGray6)).clipShape(Circle()) }
                                Button(action: { controller.sendKey(.confirm) }) { Text("OK").fontWeight(.bold).frame(width: 58, height: 58).background(Color.blue).foregroundColor(.white).clipShape(Circle()) }
                                Button(action: { controller.sendKey(.right) }) { Image(systemName: "chevron.right").frame(width: 52, height: 52).background(Color(.systemGray6)).clipShape(Circle()) }
                            }
                            Button(action: { controller.sendKey(.down) }) { Image(systemName: "chevron.down").frame(width: 52, height: 52).background(Color(.systemGray6)).clipShape(Circle()) }
                        }
                    }
                    
                    HStack(spacing: 30) {
                        Button(action: { controller.sendKey(.back) }) { Label("Geri", systemImage: "arrow.uturn.backward").frame(width: 135, height: 48).background(Color(.systemGray6)).cornerRadius(16) }
                        Button(action: { controller.sendKey(.home) }) { Label("Ana Ekran", systemImage: "house.fill").frame(width: 135, height: 48).background(Color(.systemGray6)).cornerRadius(16) }
                    }
                }
                .padding(.vertical)
            }
            .navigationTitle("Bravia XE9005")
            .navigationBarTitleDisplayMode(.inline)
            .onDisappear { controller.stopGyroscope() }
            .sheet(isPresented: $showSettings) {
                Form {
                    Section(header: Text("Sony TV Bağlantı Ayarları")) {
                        TextField("TV IP Adresi (örn: 192.168.1.45)", text: $controller.tvIP).keyboardType(.decimalPad)
                        TextField("PSK Şifresi (örn: 0000)", text: $controller.pskKey)
                    }
                }
            }
        }
    }
}

struct AppShortcutButton: View {
    let title: String
    let color: Color
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.subheadline.bold()).foregroundColor(.white).frame(maxWidth: .infinity).padding(.vertical, 12).background(color.gradient).cornerRadius(12)
        }
    }
}
