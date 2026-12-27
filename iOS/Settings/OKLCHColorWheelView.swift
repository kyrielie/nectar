//
//  OKLCHColorWheelView.swift
//  Nectar
//
//  Interactive OKLCH polar hue/tint wheel for Surface Tint selection.
//

import SwiftUI
import UIKit
import AppChrome
import HexColor

struct OKLCHColorWheelView: View {

	@Binding var hue: Double
	@Binding var tintStrength: Double
	let isDark: Bool
	let pins: [MoodPin]
	let onSelectPin: (MoodPin) -> Void

	private let wheelSize: CGFloat = 196

	var body: some View {
		let radius = wheelSize / 2
		let handleOffset = OKLCHColorEngine.wheelToPolar(
			hue: hue,
			tintStrength: tintStrength,
			radius: Double(radius - 10)
		)
		let activeHandleHex = OKLCHColorEngine.oklchToHex(
			lightness: isDark ? 0.56 : 0.68,
			chroma: 0.015 + (tintStrength / 100.0) * 0.125,
			hueDegrees: hue
		)

		ZStack {
			Canvas { context, size in
				let center = CGPoint(x: size.width / 2, y: size.height / 2)
				let r = min(size.width, size.height) / 2
				let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
				let circlePath = Path(ellipseIn: rect)

				// Angular OKLCH hue ring at moderate chroma.
				let stops: [Gradient.Stop] = stride(from: 0.0, through: 360.0, by: 15.0).map { deg in
					let hex = OKLCHColorEngine.oklchToHex(
						lightness: isDark ? 0.52 : 0.76,
						chroma: isDark ? 0.11 : 0.12,
						hueDegrees: deg
					)
					let color = UIColor(cssHex: hex).map(Color.init(uiColor:)) ?? .gray
					return Gradient.Stop(color: color, location: deg / 360.0)
				}
				context.fill(
					circlePath,
					with: .conicGradient(
						Gradient(stops: stops),
						center: center,
						angle: .degrees(0)
					)
				)

				// Radial neutral center fade representing 0% tint strength.
				let neutralCenter = isDark ? Color(red: 0.14, green: 0.14, blue: 0.16) : Color(red: 0.96, green: 0.96, blue: 0.97)
				context.fill(
					circlePath,
					with: .radialGradient(
						Gradient(stops: [
							.init(color: neutralCenter, location: 0.0),
							.init(color: neutralCenter.opacity(0.65), location: 0.28),
							.init(color: neutralCenter.opacity(0.0), location: 0.92)
						]),
						center: center,
						startRadius: 0,
						endRadius: r
					)
				)

				// Subtle reference rings at 33% and 66% tint strength.
				for fraction in [0.33, 0.66] {
					let ringR = r * fraction
					let ringRect = CGRect(x: center.x - ringR, y: center.y - ringR, width: ringR * 2, height: ringR * 2)
					context.stroke(
						Path(ellipseIn: ringRect),
						with: .color(isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.07)),
						lineWidth: 0.75
					)
				}

				// Outer hairline border.
				context.stroke(
					circlePath,
					with: .color(isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.12)),
					lineWidth: 1
				)
			}
			.frame(width: wheelSize, height: wheelSize)
			.clipShape(Circle())

			// Subtle pin dots on the wheel surface.
			ForEach(pins) { pin in
				let pos = OKLCHColorEngine.wheelToPolar(
					hue: pin.hue,
					tintStrength: pin.tint,
					radius: Double(radius - 10)
				)
				let pinColor = UIColor(cssHex: pin.dotHex).map(Color.init(uiColor:)) ?? .gray
				Circle()
					.fill(pinColor)
					.frame(width: 8, height: 8)
					.overlay(
						Circle()
							.stroke(Color.white.opacity(0.85), lineWidth: 1.25)
					)
					.shadow(color: Color.black.opacity(0.18), radius: 1.5, x: 0, y: 0.5)
					.offset(x: CGFloat(pos.dx), y: CGFloat(pos.dy))
					.allowsHitTesting(false)
			}

			// Active handle puck.
			Circle()
				.fill(UIColor(cssHex: activeHandleHex).map(Color.init(uiColor:)) ?? .accentColor)
				.frame(width: 24, height: 24)
				.overlay(
					Circle()
						.stroke(Color.white, lineWidth: 3)
				)
				.shadow(color: Color.black.opacity(0.28), radius: 4, x: 0, y: 1.5)
				.offset(x: CGFloat(handleOffset.dx), y: CGFloat(handleOffset.dy))
				.allowsHitTesting(false)
		}
		.frame(width: wheelSize, height: wheelSize)
		.contentShape(Circle())
		.gesture(
			DragGesture(minimumDistance: 0)
				.onChanged { value in
					let dx = Double(value.location.x - radius)
					let dy = Double(value.location.y - radius)
					let result = OKLCHColorEngine.polarToWheel(dx: dx, dy: dy, radius: Double(radius - 10))
					hue = result.hue
					tintStrength = result.tintStrength
				}
		)
		.accessibilityElement(children: .ignore)
		.accessibilityLabel(Text("Surface Tint Wheel", comment: "Accessibility label for OKLCH surface tint wheel"))
		.accessibilityValue(
			tintStrength <= 1
				? Text("Off", comment: "Tint strength off")
				: Text("\(Int(tintStrength.rounded())) percent", comment: "Tint strength percentage")
		)
	}
}
