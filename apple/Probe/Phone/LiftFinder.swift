import AVFoundation
import SwiftUI

struct LiftFinder: View {
    let film: LiftFilming

    var body: some View {
        ZStack {
            Color(white: 0.39)
            #if !targetEnvironment(simulator)
                if film.phase != .waiting {
                    CameraPicture(preview: film.camera.preview)
                }
            #endif
            PlateGuides()
                .stroke(.black.opacity(0.65), lineWidth: 4)
                .overlay { PlateGuides().stroke(.white, lineWidth: 2) }
                .padding(12)
            if case .countdown(let seconds) = film.phase {
                Text("\(seconds)")
                    .font(.system(size: 96, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .frame(width: 144, height: 144)
                    .background(.black.opacity(0.8), in: .circle)
            }
        }
        .aspectRatio(film.aspect, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 12))
        .accessibilityElement()
        .accessibilityLabel("Fit the plate in the circle and leave room above the bar at the top.")
    }
}

private struct PlateGuides: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let span = rect.width * 0.58
        let side = (rect.width - span) / 2
        let top = rect.height * 0.1
        let diameter = rect.width * 0.3
        let center = CGPoint(x: rect.midX, y: rect.maxY - diameter * 0.75)
        path.move(to: CGPoint(x: side, y: top + 14))
        path.addLine(to: CGPoint(x: side, y: top))
        path.addLine(to: CGPoint(x: rect.width - side, y: top))
        path.addLine(to: CGPoint(x: rect.width - side, y: top + 14))
        path.addEllipse(
            in: CGRect(
                x: center.x - diameter / 2, y: center.y - diameter / 2,
                width: diameter, height: diameter))
        path.move(to: CGPoint(x: center.x - 7, y: center.y))
        path.addLine(to: CGPoint(x: center.x + 7, y: center.y))
        path.move(to: CGPoint(x: center.x, y: center.y - 7))
        path.addLine(to: CGPoint(x: center.x, y: center.y + 7))
        return path
    }
}

private struct CameraPicture: UIViewRepresentable {
    let preview: LiftPreview

    final class Picture: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    }

    func makeUIView(context: Context) -> Picture {
        let picture = Picture()
        if let layer = picture.layer as? AVCaptureVideoPreviewLayer {
            preview.attach(to: layer)
        }
        return picture
    }

    func updateUIView(_ view: Picture, context: Context) {}
}
