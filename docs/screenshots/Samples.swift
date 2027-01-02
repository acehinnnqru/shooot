import SwiftUI

// Fictional documents for the capture surface. All Shooot controls come from the app.
private let ink = Color(red: 0.08, green: 0.14, blue: 0.29)

private struct SaltBay: View {
    var progress: CGFloat = 0

    var body: some View {
        Canvas { context, size in
            let width = size.width, height = size.height
            let horizon = height * 0.62
            func gradient(_ colors: [Color], from y: CGFloat, to end: CGFloat) {
                let fill = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: colors), startPoint: CGPoint(x: 0, y: y), endPoint: CGPoint(x: 0, y: end))
                context.fill(Path(CGRect(x: 0, y: y, width: width, height: end - y)), with: fill)
            }
            gradient([Color(red: 0.33, green: 0.36, blue: 0.87), Color(red: 1, green: 0.52, blue: 0.55),
                      Color(red: 1, green: 0.84, blue: 0.44)], from: 0, to: horizon + 1)
            let sun = min(height * 0.42, width * 0.17)
            let light = Color(red: 1, green: 0.96, blue: 0.77)
            context.fill(Path(ellipseIn: CGRect(x: width * 0.74 - sun / 2, y: horizon - sun * 0.92,
                                                width: sun, height: sun)), with: .color(light))
            func ridge(_ color: Color, _ heights: [CGFloat]) {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: height))
                for (i, y) in heights.enumerated() {
                    path.addLine(to: CGPoint(x: CGFloat(i) * width / CGFloat(heights.count - 1), y: y * height / 200))
                }
                path.addLine(to: CGPoint(x: width, y: height))
                context.fill(path, with: .color(color))
            }
            ridge(.purple.opacity(0.48), [46, 89, 59, 104, 89, 112, 94, 125, 112, 86, 72])
            ridge(.indigo, [21, 48, 40, 81, 71, 96, 121, 137, 127, 92, 85])
            gradient([.cyan, .blue, .indigo], from: horizon, to: height)
            for i in 0..<64 {
                let x = width * 0.74 + CGFloat(i * 53 % 67) - 46
                let y = horizon + 2 + CGFloat(i) * height / 166
                let line = CGRect(x: x, y: y, width: CGFloat(3 + i * 17 % 39), height: 0.9)
                context.fill(Path(line), with: .color(light.opacity(0.55)))
            }
            ridge(ink, [43, 69, 73, 113, 120, 151, 155, 196, 206, 235, 228, 244, 217, 201, 178, 159, 140])
            let boat = Text(Image(systemName: "sailboat.fill")).font(.system(size: height * 0.15)).foregroundStyle(.white)
            context.draw(context.resolve(boat), at: CGPoint(x: width * (0.64 + progress * 0.17), y: horizon))
            for (x, y) in [(0.57, 0.25), (0.6, 0.19), (0.63, 0.23)] {
                let bird = Text(Image(systemName: "bird.fill")).font(.system(size: width * 0.018)).foregroundStyle(ink)
                context.draw(context.resolve(bird), at: CGPoint(x: width * x, y: height * y))
            }
        }
        .clipped()
    }
}

private struct Ticket: View {
    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .leading) {
                SaltBay()
                LinearGradient(colors: [ink.opacity(0.88), ink.opacity(0.6), .clear],
                               startPoint: .leading, endPoint: UnitPoint(x: 0.72, y: 0.5))
                VStack(alignment: .leading, spacing: 12) {
                    Label("Coastal Express", systemImage: "tram.fill").font(.system(size: 17, weight: .medium))
                    Text("North Pier → Salt Bay").font(.system(size: 33, weight: .bold))
                    Text("Friday, July 18   ·   Train 206").font(.system(size: 16))
                }
                .foregroundStyle(.white).padding(.leading, 30)
            }
            .frame(height: 194).clipped()
            HStack(spacing: 0) {
                field("Departure", "09:42", width: 146)
                field("Platform", "4", width: 115)
                field("Coach", "C", width: 98)
                field("Seat", "12A", width: 92)
                field("Booking code", "BAY 4821", width: 129)
            }
            .frame(height: 102)
        }
        .frame(width: 640)
        .background(.white)
    }

    private func field(_ label: String, _ value: String, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 14, weight: .medium)).foregroundStyle(ink.opacity(0.65))
            Text(value).font(.system(size: 23, weight: .semibold)).foregroundStyle(ink)
        }
        .frame(width: width, alignment: .leading)
    }
}

private struct TripNotes: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Trip notes", systemImage: "note.text").font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.orange)
            Text("Friday in Salt Bay").font(.system(size: 27, weight: .bold))
            ForEach(["09:15   Meet at North Pier", "09:42   Take the Coastal Express",
                     "11:30   Walk to the marina", "12:00   Lunch by the lighthouse"], id: \.self) { text in
                Label(text, systemImage: "circle").font(.system(size: 16)).monospacedDigit()
            }
            Divider()
            Text("Sailing lesson").font(.system(size: 17, weight: .semibold))
            Text("hello@saltbay.example.com").font(.system(size: 18))
        }
        .foregroundStyle(ink)
        .padding(30)
        .frame(width: 400, alignment: .leading)
        .background(.white)
    }
}

@MainActor
private func sampleImage(_ view: some View) throws -> CGImage {
    let renderer = ImageRenderer(content: view.environment(\.colorScheme, .light))
    renderer.scale = 2
    guard let image = renderer.cgImage else { throw CocoaError(.fileWriteUnknown) }
    return image
}

private struct Message: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                Image(systemName: "sailboat.fill").font(.title).foregroundStyle(.white)
                    .frame(width: 48, height: 48).background(.blue.gradient, in: Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text("Salt Bay Boat Club").font(.system(size: 17, weight: .bold))
                    Text("Your sailing lesson").font(.system(size: 16))
                }
                Spacer()
                Text("Yesterday").foregroundStyle(.secondary)
            }
            Divider()
            Text("Hi Maya,")
            Text("Meet us at the lighthouse on Friday at 2 pm. Bring a warm layer and a pair of shoes you can wear on the boat.")
            Text("For changes to your booking, email us at")
            Text("hello@saltbay.example.com").fontWeight(.semibold).foregroundStyle(.blue)
        }
        .font(.system(size: 18))
        .foregroundStyle(ink)
        .padding(30)
        .frame(width: 628)
        .background(.white)
    }
}

private struct Bookings: View {
    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "chevron.left")
                Text("My tickets").fontWeight(.semibold)
                Spacer()
                Image(systemName: "square.and.arrow.up")
                Image(systemName: "ellipsis.circle")
            }
            .font(.system(size: 16))
            .foregroundStyle(ink)
            .frame(height: 24)
            Ticket().shadow(color: ink.opacity(0.15), radius: 6, y: 2)
        }
        .padding(24)
        .background(Color(red: 0.95, green: 0.96, blue: 1))
    }
}
