import SwiftUI
import PencilKit
import MultipeerConnectivity

@main
struct LumoraInkCompanionApp: App {
    var body: some Scene {
        WindowGroup {
            InkCompanionRootView()
        }
    }
}

@MainActor
private struct InkCompanionRootView: View {
    @StateObject private var connection = CompanionConnection()
    @State private var drawing = PKDrawing()
    @State private var canvasView: PKCanvasView?
    @State private var drawingRevision: UInt64 = 0
    @State private var applyingRemoteDrawing = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    Circle()
                        .fill(connection.isConnected ? Color.green : Color.orange)
                        .frame(width: 9, height: 9)
                    Text(connection.status)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if connection.isConnected {
                        Button("断开") { connection.disconnect() }
                            .buttonStyle(.bordered)
                    } else {
                        Button("连接 Mac") { connection.startBrowsing() }
                            .buttonStyle(.borderedProminent)
                    }
                }
                .padding(.horizontal)

                ZStack(alignment: .topLeading) {
                    Color(uiColor: .secondarySystemBackground)
                    PencilCanvas(drawing: $drawing,
                                 canvasView: $canvasView,
                                 applyingRemoteDrawing: $applyingRemoteDrawing,
                                 onChange: sendDrawing)
                    if drawing.strokes.isEmpty {
                        Text("用 Apple Pencil 在这里书写\n连接 Lumora Mac 后会实时同步到手稿面板")
                            .font(.title3)
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                            .allowsHitTesting(false)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 12)

                HStack {
                    Text("PencilKit · Apple Pencil · MultipeerConnectivity")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Button("清空") {
                        drawing = PKDrawing()
                        sendDrawing(drawing)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
            .navigationTitle("Lumora 手稿同步")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                connection.onDrawing = receiveDrawing
                connection.startBrowsing()
                if ProcessInfo.processInfo.environment["LUMORA_SELF_TEST"] == "1" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                        self.selfTestDraw()
                    }
                }
            }
            .onDisappear { connection.disconnect() }
        }
        .tint(.blue)
    }

    private func sendDrawing(_ drawing: PKDrawing) {
        guard !applyingRemoteDrawing else { return }
        drawingRevision &+= 1
        let strokes = Self.coreStrokes(from: drawing, size: canvasView?.bounds.size ?? CGSize(width: 900, height: 1200))
        connection.send(strokes: strokes, revision: drawingRevision,
                        kind: drawing.strokes.isEmpty ? .clear : .drawing)
    }

    /// 自测：连上 Mac 后主动画两笔发过去，验证「PencilKit 笔迹 → Mac 手稿」整条链路。
    private func selfTestDraw() {
        guard connection.isConnected else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.selfTestDraw() }
            return
        }
        func makeStroke(_ p1: CGPoint, _ p2: CGPoint, _ color: UIColor, _ width: CGFloat) -> PKStroke {
            let path = PKStrokePath(controlPoints: [
                PKStrokePoint(location: p1, timeOffset: 0,
                              size: CGSize(width: width, height: width), opacity: 1,
                              force: 0.6, azimuth: 0, altitude: .pi / 2),
                PKStrokePoint(location: p2, timeOffset: 1.0 / 60,
                              size: CGSize(width: width, height: width), opacity: 1,
                              force: 0.6, azimuth: 0, altitude: .pi / 2),
            ], creationDate: Date())
            return PKStroke(ink: PKInk(.pen, color: color), path: path)
        }
        let testDrawing = PKDrawing(strokes: [
            makeStroke(CGPoint(x: 90, y: 300), CGPoint(x: 400, y: 500), .systemRed, 5),
            makeStroke(CGPoint(x: 120, y: 700), CGPoint(x: 380, y: 420), .systemBlue, 3),
        ])
        self.drawing = testDrawing
        sendDrawing(testDrawing)
    }

    private func receiveDrawing(_ packet: InkSyncPacket) {
        guard packet.senderID != CompanionConnection.peerIdentifier,
              packet.revision > drawingRevision else { return }
        drawingRevision = packet.revision
        applyingRemoteDrawing = true
        drawing = Self.pencilDrawing(from: packet.strokes,
                                     size: canvasView?.bounds.size ?? CGSize(width: 900, height: 1200))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            applyingRemoteDrawing = false
        }
    }

    private static func coreStrokes(from drawing: PKDrawing, size: CGSize) -> [Stroke] {
        guard size.width > 0, size.height > 0 else { return [] }
        return drawing.strokes.compactMap { (stroke: PKStroke) -> Stroke? in
            let points = stroke.path.interpolatedPoints(by: .distance(2)).map { sample in
                let location = sample.location
                return Point(x: Double(location.x / size.width).clamped01,
                                        y: Double(location.y / size.height).clamped01)
            }
            guard points.count > 1 else { return nil }
            let color = stroke.ink.color   // PKInk.color 就是 UIColor
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 1
            color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            let hex = String(format: "#%02X%02X%02X", Int(red * 255), Int(green * 255), Int(blue * 255))
            return Stroke(points: points, colorHex: hex,
                                     lineWidth: Double((stroke.path.first?.size.width ?? 4) / max(size.width, 1)))
        }
    }

    private static func pencilDrawing(from strokes: [Stroke], size: CGSize) -> PKDrawing {
        let pkStrokes = strokes.compactMap { stroke -> PKStroke? in
            guard stroke.points.count > 1 else { return nil }
            let pathPoints = stroke.points.enumerated().map { index, point in
                let location = CGPoint(x: point.x * size.width, y: point.y * size.height)
                let pressure: CGFloat = 0.6
                let point = PKStrokePoint(location: location,
                                          timeOffset: Double(index) / 60,
                                          size: CGSize(width: max(1, stroke.lineWidth * size.width),
                                                       height: max(1, stroke.lineWidth * size.width)),
                                          opacity: 1, force: pressure,
                                          azimuth: 0, altitude: .pi / 2)
                return point
            }
            let ink = PKInk(.pen, color: UIColor(hex: stroke.colorHex) ?? .label)
            return PKStroke(ink: ink, path: PKStrokePath(controlPoints: pathPoints,
                                                          creationDate: Date()))
        }
        return PKDrawing(strokes: pkStrokes)
    }
}

private extension Double {
    var clamped01: Double { min(max(self, 0), 1) }
}

private extension UIColor {
    convenience init?(hex: String) {
        let value = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard value.count == 6, let rgb = UInt32(value, radix: 16) else { return nil }
        self.init(red: CGFloat((rgb >> 16) & 0xff) / 255,
                  green: CGFloat((rgb >> 8) & 0xff) / 255,
                  blue: CGFloat(rgb & 0xff) / 255, alpha: 1)
    }
}
