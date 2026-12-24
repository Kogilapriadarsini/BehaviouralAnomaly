import SwiftUI

extension Color {
  static let bankRed = Color(red: 0.71, green: 0.045, blue: 0.14)
  static let bankGold = Color(red: 1, green: 0.78, blue: 0.22)
  static let paper = Color(red: 0.97, green: 0.962, blue: 0.949)
}

struct BankButton: ButtonStyle {
  @Environment(\.isEnabled) var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity)
      .padding(.vertical, 15).background(Color.bankRed, in: Capsule())
      .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.78 : 1)
  }
}

struct BrandBar: View {
  var body: some View {
    HStack(spacing: 9) {
      Image(systemName: "mountain.2.fill").foregroundStyle(Color.bankGold)
      Text("CANYON BANK").font(.system(.title3, design: .serif, weight: .bold)).tracking(1.1)
      Spacer()
      Text("DEMO").font(.caption2.bold()).tracking(1).padding(.horizontal, 8).padding(.vertical, 4)
        .overlay(Capsule().stroke(.white.opacity(0.65)))
    }.foregroundStyle(.white).padding(.horizontal, 20).frame(height: 58)
      .background(Color.bankRed.ignoresSafeArea(edges: .top))
      .overlay(alignment: .bottom) { Color.bankGold.frame(height: 3) }
  }
}

struct ProfileRow: View {
  var body: some View {
    HStack(spacing: 14) {
      Text("AM").font(.headline).foregroundStyle(Color.bankRed).frame(width: 50, height: 50)
        .background(Color.bankRed.opacity(0.08), in: Circle())
      VStack(alignment: .leading, spacing: 4) {
        Text("Alex Morgan").font(.headline)
        Text("Demo profile").font(.subheadline).foregroundStyle(.secondary)
      }
    }
  }
}

/// Layered sandstone silhouettes drawn in normalized coordinates.
struct Canyon: View {
  var body: some View {
    Canvas { context, size in
      let w = size.width
      let h = size.height
      func layer(_ points: [(CGFloat, CGFloat)], _ color: Color) {
        var p = Path()
        p.move(to: .init(x: 0, y: h))
        for (x, y) in points { p.addLine(to: .init(x: x * w, y: y * h)) }
        p.addLine(to: .init(x: w, y: h))
        p.closeSubpath()
        context.fill(p, with: .color(color))
      }
      let sun = CGRect(x: w * 0.65 - h * 0.22, y: h * 0.16, width: h * 0.44, height: h * 0.44)
      context.fill(Path(ellipseIn: sun), with: .color(Color(red: 1, green: 0.94, blue: 0.68)))
      layer(
        [
          (0, 0.35), (0.28, 0.55), (0.4, 0.52), (0.52, 0.63), (0.68, 0.48), (0.79, 0.55), (1, 0.32),
        ], Color(red: 0.95, green: 0.53, blue: 0.29))
      layer(
        [
          (0, 0.22), (0.18, 0.24), (0.2, 0.38), (0.26, 0.42), (0.29, 0.58), (0.52, 0.76),
          (0.72, 0.68), (0.77, 0.6), (0.79, 0.35), (0.84, 0.34), (0.87, 0.49), (1, 0.45),
        ], Color(red: 0.8, green: 0.27, blue: 0.17))
      layer(
        [
          (0, 0.42), (0.1, 0.47), (0.14, 0.6), (0.32, 0.68), (0.46, 0.83), (0.56, 0.84),
          (0.85, 0.61), (0.9, 0.28), (1, 0.21),
        ], Color(red: 0.56, green: 0.1, blue: 0.15))
      layer(
        [(0, 0.62), (0.23, 0.77), (0.4, 0.94), (0.63, 0.87), (0.87, 0.76), (1, 0.52)],
        Color(red: 0.32, green: 0.075, blue: 0.14))
      layer(
        [
          (0, 1), (0.37, 1), (0.54, 0.89), (0.49, 0.85), (0.56, 0.82), (0.52, 0.85), (0.61, 0.9),
          (0.55, 1), (1, 1),
        ], Color.bankGold)
    }.background(
      LinearGradient(
        colors: [Color(red: 1, green: 0.73, blue: 0.43), Color(red: 1, green: 0.91, blue: 0.69)],
        startPoint: .top, endPoint: .bottom)
    ).accessibilityHidden(true)
  }
}

struct SignOnScreen: View {
  @EnvironmentObject var bank: DemoBank
  var body: some View {
    VStack(spacing: 0) {
      BrandBar()
      ScrollView {
        VStack(spacing: 0) {
          Canyon().frame(height: 224)
          VStack(alignment: .leading, spacing: 22) {
            Text("Welcome back").font(.system(.largeTitle, design: .serif, weight: .semibold))
            ProfileRow()
            Divider()
            Label {
              Text(
                "Signing on starts motion and touch monitoring. This device keeps samples in Keychain after sign-off to compare future sessions. Stop monitoring in Menu → Behavioral Anomaly."
              ).font(.subheadline).foregroundStyle(.secondary)
            } icon: {
              Image(systemName: "shield.lefthalf.filled").foregroundStyle(Color.bankRed)
            }
            Button("Sign on to demo") { bank.signIn() }.buttonStyle(BankButton())
              .accessibilityIdentifier("signOn")
          }.padding(24).background(.white, in: RoundedRectangle(cornerRadius: 20))
            .shadow(color: .black.opacity(0.08), radius: 12, y: 4).padding(.horizontal, 18).padding(
              .top, -24)
          Text("Practice banking with fictional accounts.\nNo credentials or real money involved.")
            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(24)
        }.frame(maxWidth: 650).frame(maxWidth: .infinity)
      }.background(Color.paper)
    }
  }
}
