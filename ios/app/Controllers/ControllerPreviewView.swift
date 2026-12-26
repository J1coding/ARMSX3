// SPDX-License-Identifier: GPL-2.0-only
// Controller Preview: a picture of the pad that lights up and moves as the controller is used, through the player's mapping.

import GameController
import QuartzCore
import SwiftUI

@MainActor @Observable final class ControllerPreviewModel: NSObject {
    // nil while no controller is connected.
    private(set) var name: String?
    private(set) var player: Int?
    private(set) var snapshot = PadPreview<ObjectIdentifier>().snapshot
    // Set once Circle was held long enough.
    private(set) var leaving = false
    @ObservationIgnored private let mappings: [PlayerMapping]
    @ObservationIgnored private var preview = PadPreview<ObjectIdentifier>()
    @ObservationIgnored private var link: CADisplayLink?

    init(mappings: [PlayerMapping]) {
        self.mappings = mappings
    }

    // The display link keeps this object alive until stop().
    func start() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    // Every property is written only when it changed, since each write redraws the pad.
    @objc private func tick() {
        let poller = GamepadPoller.shared
        let controllers = poller.controllersProvider().filter { $0.extendedGamepad != nil }
        let pads = controllers.map { controller in
            let reading = GamepadPoller.reading(controller)
            // One no player has claimed yet is shown with player 1's mapping.
            let slot = poller.slot(of: controller) ?? 0
            let snapshot = GamepadMapping.snapshot(reading: reading, mapping: mappings.indices.contains(slot) ? mappings[slot] : PlayerMapping())
            return PadPreview.Pad(id: ObjectIdentifier(controller), snapshot: snapshot,
                                  circle: snapshot.mask & (1 << 5) != 0 || (reading["Button B"] ?? 0) >= 0.5)
        }
        let leave = preview.update(pads, at: CACurrentMediaTime())
        let shown = controllers.first { ObjectIdentifier($0) == preview.shown }
        let name = shown.map { $0.vendorName ?? $0.productCategory }
        let player = shown.flatMap { poller.slot(of: $0) }
        if self.name != name { self.name = name }
        if self.player != player { self.player = player }
        if snapshot != preview.snapshot { snapshot = preview.snapshot }
        if leave, !leaving { leaving = true }
    }
}

struct ControllerPreviewView: View {
    let router: MenuControllerInputRouter?
    let onClose: () -> Void
    @State private var model: ControllerPreviewModel

    init(mappings: [PlayerMapping], router: MenuControllerInputRouter?, onClose: @escaping () -> Void) {
        self.router = router
        self.onClose = onClose
        _model = State(initialValue: ControllerPreviewModel(mappings: mappings))
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Controller Preview").font(.headline)
                Spacer()
                Button("Done", action: onClose)
            }
            if let name = model.name {
                Text(verbatim: [name, model.player.map { String(localized: "Player \($0 + 1)") }].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Text("No controller detected. Connect a controller and press a button.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            PreviewPad(snapshot: model.snapshot)
                .opacity(model.name == nil ? 0.4 : 1)
                .frame(maxHeight: 420)
            readings
            Text("Press buttons and move the sticks to see them as your games get them, through your button mapping. Hold Circle for two seconds to exit.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The pad keeps its room at the largest text sizes.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear {
            router?.beginControllerPreview()
            model.start()
        }
        .onDisappear {
            model.stop()
            router?.endControllerPreview()
        }
        .onChange(of: model.leaving) { _, leaving in
            if leaving { onClose() }
        }
    }

    private var readings: some View {
        let s = model.snapshot
        let pressed = PadPreview<ObjectIdentifier>.names(s.mask)
        return VStack(spacing: 4) {
            Text("Pressed: \(pressed.isEmpty ? "–" : pressed.joined(separator: ", "))")
            Text(verbatim: "\(String(localized: "Left Stick")) \(stick(s.lx, s.ly))   \(String(localized: "Right Stick")) \(stick(s.rx, s.ry))")
            Text(verbatim: String(format: "L2 %.2f   R2 %.2f", PadPreview<ObjectIdentifier>.travel(s.l2), PadPreview<ObjectIdentifier>.travel(s.r2)))
        }
        .font(.footnote.monospacedDigit())
    }

    private func stick(_ x: UInt8, _ y: UInt8) -> String {
        String(format: "%+.2f %+.2f", PadPreview<ObjectIdentifier>.axis(x), PadPreview<ObjectIdentifier>.axis(y))
    }
}

// Drawn at one size with the touch pad's art, then scaled to the room there is.
private struct PreviewPad: View {
    let snapshot: GamepadSnapshot

    private static let size = CGSize(width: 560, height: 250)
    private static let buttons: [(button: Rpcs3PadButton, x: CGFloat, y: CGFloat, size: CGSize)] = {
        let face = CGSize(width: 44, height: 44)
        let shoulder = VirtualControllerView.shoulder
        let small = VirtualControllerView.small
        return [
            (.L2, 80, 16, shoulder), (.L1, 80, 50, shoulder), (.R2, 480, 16, shoulder), (.R1, 480, 50, shoulder),
            (.up, 80, 98, face), (.left, 36, 142, face), (.right, 124, 142, face), (.down, 80, 186, face),
            (.triangle, 480, 98, face), (.square, 436, 142, face), (.circle, 524, 142, face), (.cross, 480, 186, face),
            (.select, 220, 90, small), (.PS, 280, 90, CGSize(width: 36, height: 36)), (.start, 340, 90, small),
        ]
    }()

    var body: some View {
        GeometryReader { area in
            ZStack {
                if PadArt.image(VirtualControllerView.control(.up).art) == nil {
                    DpadBacking(shape: DpadCross()).frame(width: 132, height: 132).position(x: 80, y: 142)
                }
                ForEach(Self.buttons, id: \.button) { item in
                    lit(item.button) { PadFace(control: VirtualControllerView.control(item.button), size: item.size) }
                        .frame(width: item.size.width, height: item.size.height)
                        .position(x: item.x, y: item.y)
                }
                stick(.L3, snapshot.lx, snapshot.ly).position(x: 205, y: 190)
                stick(.R3, snapshot.rx, snapshot.ry).position(x: 355, y: 190)
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .scaleEffect(min(area.size.width / Self.size.width, area.size.height / Self.size.height))
            .position(x: area.size.width / 2, y: area.size.height / 2)
        }
        .accessibilityHidden(true)
    }

    private func pressed(_ button: Rpcs3PadButton) -> Bool { snapshot.mask & (1 << UInt32(button.rawValue)) != 0 }

    private func lit<Content: View>(_ button: Rpcs3PadButton, @ViewBuilder _ content: () -> Content) -> some View {
        let on = pressed(button)
        return content()
            .scaleEffect(on ? 0.9 : 1)
            .brightness(on ? 0.25 : 0)
            .shadow(color: .white.opacity(on ? 0.9 : 0), radius: 10)
            .opacity(on ? 1 : 0.6)
    }

    // The knob travels half the base, as on the touch pad, and lights up for the stick's click.
    private func stick(_ click: Rpcs3PadButton, _ x: UInt8, _ y: UInt8) -> some View {
        let base: CGFloat = 104
        return ZStack {
            art(VirtualControllerView.stickBaseArt).opacity(0.6)
            lit(click) { art(VirtualControllerView.stickKnobArt) }
                .frame(width: base / 2, height: base / 2)
                .offset(x: PadPreview<ObjectIdentifier>.axis(x) * base / 2, y: PadPreview<ObjectIdentifier>.axis(y) * base / 2)
        }
        .frame(width: base, height: base)
    }

    @ViewBuilder private func art(_ name: String) -> some View {
        if let image = PadArt.image(name) {
            Image(uiImage: image).resizable().scaledToFit()
        } else {
            Circle().fill(.white.opacity(0.15)).overlay(Circle().stroke(.white.opacity(0.7), lineWidth: 1.5))
        }
    }
}
