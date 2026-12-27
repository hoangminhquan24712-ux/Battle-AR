import ARKit
import SwiftUI

@main
struct BattleARApp: App {
    @StateObject private var game = Game()

    var body: some Scene {
        WindowGroup {
            RootView(game: game)
                .preferredColorScheme(.dark)
                .statusBarHidden()
                .persistentSystemOverlays(.hidden)
        }
    }
}

private let accent = Color(red: 0.1, green: 0.95, blue: 0.85)

struct RootView: View {
    @ObservedObject var game: Game

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if game.phase != .menu {
                CameraView(game: game)
                    .scaleEffect(game.aiming ? game.weapon.zoom : 1)
                    .animation(.easeOut(duration: 0.15), value: game.aiming)
                    .ignoresSafeArea()
            }
            switch game.phase {
            case .menu: MenuView(game: game)
            case .lobby: LobbyView(game: game)
            case .playing: HUDView(game: game)
            case .ended: ResultView(game: game)
            }
        }
    }
}

struct CameraView: UIViewRepresentable {
    let game: Game
    func makeUIView(context: Context) -> ARSCNView { game.view }
    func updateUIView(_ view: ARSCNView, context: Context) {}
}

// MARK: Menus

struct MenuView: View {
    let game: Game
    @AppStorage("name") private var name = ""
    @AppStorage("room") private var room = "1"

    var body: some View {
        HStack(spacing: 48) {
            VStack(alignment: .leading, spacing: 6) {
                Text("BATTLE").font(.system(size: 60, weight: .black)).foregroundColor(.white)
                Text("AR").font(.system(size: 60, weight: .black)).foregroundColor(accent)
                Text("Nhìn đường khi di chuyển. Không chơi gần cầu thang hoặc xe cộ.")
                    .font(.footnote).foregroundColor(.gray).frame(maxWidth: 260, alignment: .leading)
            }
            VStack(spacing: 14) {
                if ARWorldTrackingConfiguration.isSupported {
                    WideButton("Chơi một mình", filled: true) { game.startSolo() }
                    Divider().frame(width: 260)
                    TextField("Tên của bạn", text: $name).field()
                    TextField("Số phòng", text: $room).field()
                    WideButton("Chơi với bạn bè", filled: false) { game.openLobby(name: name, room: room) }
                } else {
                    Text("Máy này không hỗ trợ ARKit.")
                }
            }
        }
        .padding()
    }
}

struct LobbyView: View {
    @ObservedObject var game: Game

    var body: some View {
        VStack(spacing: 14) {
            Text("PHÒNG CHỜ").font(.title2.bold())
            Text("Đứng cạnh nhau, cùng chĩa camera vào một góc phòng và lia chậm cho tới khi mọi người hiện “Đã khớp”.")
                .font(.callout).multilineTextAlignment(.center).frame(maxWidth: 460)
            if !game.trackingHint.isEmpty { Text(game.trackingHint).foregroundColor(.yellow) }
            if game.players.isEmpty {
                HStack { ProgressView(); Text("Đang tìm người chơi cùng số phòng…") }
            }
            ForEach(game.players) { player in
                HStack {
                    Text(player.name).bold()
                    Spacer()
                    Text(player.synced ? "Đã khớp" : "Đang khớp…").foregroundColor(player.synced ? accent : .yellow)
                }
                .frame(width: 280)
            }
            HStack {
                WideButton("Rời phòng", filled: false) { game.leave() }
                WideButton("Bắt đầu", filled: true) { game.startMultiplayer() }
                    .disabled(game.players.isEmpty)
                    .opacity(game.players.isEmpty ? 0.4 : 1)
            }
        }
        .foregroundColor(.white)
        .padding(20)
        .background(Color.black.opacity(0.6))
        .cornerRadius(18)
    }
}

struct ResultView: View {
    @ObservedObject var game: Game

    private var rows: [(String, Int, Int)] {
        let me = [("Bạn", game.kills, game.deaths)]
        return (me + game.players.map { ($0.name, $0.kills, $0.deaths) }).sorted { $0.1 > $1.1 }
    }

    var body: some View {
        VStack(spacing: 14) {
            Text("KẾT THÚC").font(.largeTitle.bold())
            if game.solo {
                Text("\(game.score) điểm").font(.title.bold()).foregroundColor(accent)
                Text("Đợt \(game.wave) · Hạ \(game.kills) drone")
            } else {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    HStack {
                        Text("\(index + 1). \(row.0)").bold()
                        Spacer()
                        Text("Hạ \(row.1) · Chết \(row.2)")
                    }
                    .frame(width: 300)
                }
            }
            HStack {
                WideButton("Về menu", filled: false) { game.leave() }
                WideButton("Chơi lại", filled: true) { game.playAgain() }
            }
        }
        .foregroundColor(.white)
        .padding(24)
        .background(Color.black.opacity(0.7))
        .cornerRadius(18)
    }
}

// MARK: HUD

struct HUDView: View {
    @ObservedObject var game: Game
    @State private var hitFlash = false
    @State private var hurtFlash = false

    private var healthFraction: CGFloat { CGFloat(game.health) / CGFloat(Rules.maxHealth) }
    private var ammoFraction: CGFloat { CGFloat(game.magazine) / CGFloat(game.weapon.magazine) }

    var body: some View {
        ZStack {
            Color.red.opacity(hurtFlash ? 0.35 : 0).ignoresSafeArea().allowsHitTesting(false)
            crosshair
            VStack {
                topBar
                Spacer()
            }
            HStack {
                leftControls
                Spacer()
                rightControls
            }
            messages
            if game.paused { pauseMenu }
        }
        .foregroundColor(.white)
        .padding(.vertical, 14)
        .onChange(of: game.hitMarks) { _ in flash($hitFlash, 0.12) }
        .onChange(of: game.hurtMarks) { _ in flash($hurtFlash, 0.2) }
    }

    private func flash(_ value: Binding<Bool>, _ seconds: Double) {
        value.wrappedValue = true
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { value.wrappedValue = false }
    }

    // Must sit at the exact centre of the screen: that is where shots go.
    private var crosshair: some View {
        ZStack {
            if !(game.aiming && Models.hasRedDot(game.weapon.id)) {
                Circle().fill(game.onTarget ? Color.red : accent).frame(width: 5, height: 5)
            }
            if !game.aiming {
                Circle().stroke(game.onTarget ? Color.red : Color.white.opacity(0.7), lineWidth: 1.5)
                    .frame(width: 28, height: 28)
            }
            if hitFlash { Image(systemName: "xmark").font(.system(size: 26, weight: .light)) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, -14)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var topBar: some View {
        HStack(spacing: 14) {
            RoundButton(icon: "pause.fill", size: 38) { game.togglePause() }
            if game.solo {
                Text("ĐỢT \(game.wave)   \(game.score) điểm").font(.headline.monospacedDigit())
            } else {
                Text(String(format: "%d:%02d", game.secondsShown / 60, game.secondsShown % 60))
                    .font(.headline.monospacedDigit())
                Text("Hạ \(game.kills) · Chết \(game.deaths)").font(.subheadline)
            }
            Spacer()
            RoundButton(icon: game.torch ? "flashlight.on.fill" : "flashlight.off.fill", size: 38) { game.toggleTorch() }
        }
    }

    private var leftControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            HStack(spacing: 8) {
                Image(systemName: "heart.fill")
                Bar(fraction: healthFraction, color: game.health > 30 ? .green : .red).frame(width: 110, height: 8)
                Text("\(game.health)").font(.headline.monospacedDigit())
            }
            Button { game.toggleAim() } label: {
                CircleLabel(text: "NGẮM", size: 78, active: game.aiming)
            }
        }
    }

    private var rightControls: some View {
        VStack(alignment: .trailing, spacing: 12) {
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 8) {
                    ForEach(Weapon.all, id: \.id) { weapon in
                        WeaponSlot(name: weapon.name, active: weapon.id == game.selected) { game.select(weapon.id) }
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(game.magazine)").font(.title2.bold().monospacedDigit())
                    Text("/\(game.reserve)").font(.subheadline.monospacedDigit()).opacity(0.7)
                }
                Bar(fraction: ammoFraction, color: ammoFraction > 0.25 ? accent : .red).frame(width: 90, height: 6)
            }
            HStack(alignment: .bottom, spacing: 12) {
                RoundButton(icon: "arrow.clockwise", size: 48) { game.reload() }
                CircleLabel(text: "BẮN", size: 92, active: false)
                    .overlay(TouchPad { game.trigger($0) })
            }
        }
    }

    private var messages: some View {
        VStack(spacing: 6) {
            Spacer().frame(height: 50)
            if !game.trackingHint.isEmpty { Text(game.trackingHint).foregroundColor(.yellow) }
            if !game.notice.isEmpty { Text(game.notice).font(.title3.bold()) }
            if game.reloading { Text("ĐANG NẠP ĐẠN").font(.caption.bold()) }
            if !game.alive && !game.solo { Text("Hồi sinh sau \(game.respawnIn)").font(.title.bold()) }
            Spacer()
        }
        .shadow(color: .black, radius: 3)
        .allowsHitTesting(false)
    }

    private var pauseMenu: some View {
        VStack(spacing: 12) {
            Text(game.solo ? "TẠM DỪNG" : "Trận đấu vẫn đang tiếp tục").font(.title2.bold())
            WideButton("Tiếp tục", filled: true) { game.togglePause() }
            WideButton("Thoát trận", filled: false) { game.leave() }
        }
        .padding(24)
        .background(Color.black.opacity(0.8))
        .cornerRadius(18)
    }
}

// MARK: Pieces

struct Bar: View {
    let fraction: CGFloat
    let color: Color
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.25))
                Capsule().fill(color).frame(width: geo.size.width * min(1, max(0, fraction)))
            }
        }
    }
}

struct CircleLabel: View {
    let text: String
    let size: CGFloat
    let active: Bool
    var body: some View {
        Text(text).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(active ? accent.opacity(0.45) : Color.black.opacity(0.3)))
            .overlay(Circle().stroke(Color.white.opacity(0.8), lineWidth: 2))
    }
}

struct WeaponSlot: View {
    let name: String
    let active: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(name).font(.system(size: 13, weight: .bold)).foregroundColor(active ? .black : .white)
                .frame(width: 78, height: 40)
                .background(RoundedRectangle(cornerRadius: 10).fill(active ? accent : Color.black.opacity(0.35)))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.6), lineWidth: 1.5))
        }
        .animation(.easeOut(duration: 0.15), value: active)
    }
}

struct RoundButton: View {
    let icon: String
    let size: CGFloat
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).foregroundColor(.white)
                .frame(width: size, height: size)
                .background(Circle().fill(Color.black.opacity(0.35)))
                .overlay(Circle().stroke(Color.white.opacity(0.6), lineWidth: 1.5))
        }
    }
}

struct WideButton: View {
    let title: String
    let filled: Bool
    let action: () -> Void
    init(_ title: String, filled: Bool, action: @escaping () -> Void) {
        self.title = title
        self.filled = filled
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            Text(title).bold().foregroundColor(filled ? .black : .white)
                .padding(.vertical, 12).frame(minWidth: 150, maxWidth: 260)
                .background(RoundedRectangle(cornerRadius: 12).fill(filled ? accent : Color.white.opacity(0.18)))
        }
    }
}

extension View {
    func field() -> some View {
        self.padding(10).frame(width: 260).background(Color.white.opacity(0.12)).cornerRadius(10)
            .foregroundColor(.white).autocorrectionDisabled()
    }
}

/// UIKit touches: hold-to-fire keeps working while other fingers use other buttons,
/// and a cancelled touch always releases the trigger.
struct TouchPad: UIViewRepresentable {
    let onChange: (Bool) -> Void

    final class Pad: UIView {
        var onChange: ((Bool) -> Void)?
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { onChange?(true) }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { onChange?(false) }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { onChange?(false) }
    }

    func makeUIView(context: Context) -> Pad {
        let pad = Pad()
        pad.backgroundColor = .clear
        pad.onChange = onChange
        return pad
    }
    func updateUIView(_ pad: Pad, context: Context) { pad.onChange = onChange }
}
