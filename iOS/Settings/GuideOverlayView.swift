//
//  GuideOverlayView.swift
//  NetNewsWire-iOS
//
//  Interactive guided tour overlay driven by `GuideTourCoordinator`.
//  Preserves the visual-novel dialogue box palette (cream card, brown border
//  with flat 3D offset bottom edge, green speaker pill, typewriter reveal)
//  while adding an `evenOdd` spotlight cutout over live UI controls,
//  adaptive top/bottom placement, and Back/Next navigation.
//

import SwiftUI
import HexColor

// MARK: - Theme

private enum GuideTheme {
	static let boxCream = Color(light: "#FFF7E6", dark: "#3A2F22")
	static let boxBorder = Color(light: "#A8703F", dark: "#C99A5E")
	static let boxBorderDark = Color(light: "#7A4E28", dark: "#E3B878")
	static let textBrown = Color(light: "#4A3423", dark: "#F3E6D0")
	static let accent = Color(light: "#5E9C5E", dark: "#7FC97F")
	static let accentDark = Color(light: "#3F7A3F", dark: "#A3E0A3")
	static let dotInactive = Color(light: "#4A3423", dark: "#F3E6D0", opacity: 0.25)
	static let scrim = Color.black.opacity(0.42)
}

private extension Color {
	init(light: String, dark: String, opacity: Double = 1) {
		let uiColor = UIColor { traitCollection in
			let hex = traitCollection.userInterfaceStyle == .dark ? dark : light
			return UIColor(cssHex: hex)?.withAlphaComponent(opacity) ?? .clear
		}
		self.init(uiColor: uiColor)
	}
}

// MARK: - Spotlight Cutout Shape

private struct SpotlightMaskShape: Shape {
	let cutoutRect: CGRect?
	let cornerRadius: CGFloat

	func path(in rect: CGRect) -> Path {
		var path = Path()
		path.addRect(rect)
		if let cutoutRect, !cutoutRect.isEmpty {
			path.addRoundedRect(in: cutoutRect, cornerSize: CGSize(width: cornerRadius, height: cornerRadius))
		}
		return path
	}
}

// MARK: - GuideOverlayView

struct GuideOverlayView: View {

	@ObservedObject var tour: GuideTourCoordinator
	@Environment(\.accessibilityReduceMotion) private var reduceMotion

	@State private var revealedCharacterCount = 0
	@State private var typewriterTask: Task<Void, Never>?

	init(tour: GuideTourCoordinator) {
		self.tour = tour
	}

	private var currentPage: GuidePage { tour.currentPage }
	private var isFullyRevealed: Bool { revealedCharacterCount >= currentPage.body.count }

	private func paddedSpotlightRect(in size: CGSize) -> CGRect? {
		guard let raw = tour.spotlightRect, !raw.isEmpty else { return nil }
		let inset = raw.insetBy(dx: -8, dy: -8)
		let clamped = inset.intersection(CGRect(origin: .zero, size: size))
		return clamped.isEmpty ? nil : clamped
	}

	var body: some View {
		ZStack {
			// Full-screen spotlight layer matching rootSplit.view.bounds (origin at screen top)
			GeometryReader { fullGeo in
				let cutout = paddedSpotlightRect(in: fullGeo.size)
				ZStack {
					// Dim scrim with rounded evenOdd cutout around the active UI control
					SpotlightMaskShape(cutoutRect: cutout, cornerRadius: 14)
						.fill(GuideTheme.scrim, style: FillStyle(eoFill: true))
						.animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: cutout)

					// Accent ring around the spotlighted control
					if let cutout {
						RoundedRectangle(cornerRadius: 14, style: .continuous)
							.strokeBorder(GuideTheme.accent, lineWidth: 2.5)
							.frame(width: cutout.width, height: cutout.height)
							.position(x: cutout.midX, y: cutout.midY)
							.allowsHitTesting(false)
							.animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: cutout)
					}
				}
				.frame(width: fullGeo.size.width, height: fullGeo.size.height)
			}
			.ignoresSafeArea()

			// Safe-area-respecting dialogue box and close button
			GeometryReader { safeGeo in
				let placeBoxAtTop: Bool = {
					guard let raw = tour.spotlightRect, !raw.isEmpty else { return false }
					return raw.midY > safeGeo.size.height * 0.54
				}()

				ZStack(alignment: placeBoxAtTop ? .top : .bottom) {
					Color.clear
					dialogueBox
						.frame(maxWidth: 520)
						.padding(.horizontal, 14)
						.padding(.top, placeBoxAtTop ? 64 : 0)
						.padding(.bottom, placeBoxAtTop ? 0 : 28)
						.animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: placeBoxAtTop)
				}
				.frame(width: safeGeo.size.width, height: safeGeo.size.height)
				.overlay(alignment: .topTrailing) {
					closeButton
						.padding(.top, 12)
						.padding(.trailing, 14)
				}
			}
		}
		.onAppear { startPage() }
		.onDisappear { typewriterTask?.cancel() }
		.onChange(of: tour.pageIndex) { _ in
			startPage()
		}
	}

	// MARK: Dialogue box

	private var dialogueBox: some View {
		VStack(alignment: .leading, spacing: 10) {
			HStack(alignment: .firstTextBaseline) {
				Text(currentPage.title)
					.font(.subheadline.weight(.bold))
					.foregroundStyle(GuideTheme.textBrown)
				Spacer(minLength: 8)
				Text("\(tour.pageIndex + 1) / \(tour.pages.count)")
					.font(.caption2.weight(.semibold))
					.foregroundStyle(GuideTheme.textBrown.opacity(0.65))
					.monospacedDigit()
			}

			revealedBody
				.font(.subheadline)
				.foregroundStyle(GuideTheme.textBrown)
				.frame(minHeight: 66, alignment: .topLeading)
				.fixedSize(horizontal: false, vertical: true)

			HStack(spacing: 12) {
				if !tour.isFirstPage {
					Button {
						tour.previousStep()
					} label: {
						HStack(spacing: 3) {
							Image(systemName: "chevron.left")
								.font(.caption2.weight(.bold))
							Text("back", comment: "Guide overlay: previous step button")
						}
						.font(.caption.weight(.bold))
						.foregroundStyle(GuideTheme.textBrown.opacity(0.75))
						.padding(.vertical, 4)
						.padding(.trailing, 4)
					}
					.buttonStyle(.plain)
				}

				pageDots
				Spacer()
				advanceHint
			}
		}
		.padding(.horizontal, 20)
		.padding(.top, 18)
		.padding(.bottom, 16)
		.background(dialogueBoxBackground)
		.overlay(alignment: .topLeading) {
			speakerTag
				.offset(x: 22, y: -16)
		}
		.contentShape(Rectangle())
		.onTapGesture { onTap() }
	}

	private var dialogueBoxBackground: some View {
		ZStack {
			RoundedRectangle(cornerRadius: 22, style: .continuous)
				.fill(GuideTheme.boxBorderDark)
				.offset(y: 8)
			RoundedRectangle(cornerRadius: 22, style: .continuous)
				.fill(GuideTheme.boxCream)
				.overlay(
					RoundedRectangle(cornerRadius: 22, style: .continuous)
						.strokeBorder(GuideTheme.boxBorder, lineWidth: 3)
				)
		}
	}

	private var speakerTag: some View {
		HStack(spacing: 6) {
			Text("Nectar")
				.font(.caption.weight(.heavy))
			Text("· \(currentPage.actLabel)")
				.font(.caption.weight(.semibold))
				.opacity(0.9)
		}
		.foregroundStyle(.white)
		.padding(.horizontal, 14)
		.padding(.vertical, 4)
		.background(
			Capsule()
				.fill(GuideTheme.accent)
				.overlay(Capsule().strokeBorder(GuideTheme.accentDark, lineWidth: 2))
		)
	}

	private var revealedBody: some View {
		let revealed = String(currentPage.body.prefix(revealedCharacterCount))
		return HStack(alignment: .bottom, spacing: 2) {
			Text(revealed)
			if !isFullyRevealed {
				TypewriterCursor(color: GuideTheme.textBrown)
			}
		}
	}

	private var pageDots: some View {
		HStack(spacing: 5) {
			ForEach(tour.pages.indices, id: \.self) { index in
				Capsule()
					.fill(index == tour.pageIndex ? GuideTheme.accentDark : GuideTheme.dotInactive)
					.frame(width: index == tour.pageIndex ? 14 : 6, height: 6)
					.animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: tour.pageIndex)
			}
		}
	}

	private var advanceHint: some View {
		HStack(spacing: 4) {
			if tour.isLastPage && isFullyRevealed {
				Text("done", comment: "Guide overlay: advance hint, last page fully revealed")
			} else {
				Text("next", comment: "Guide overlay: advance hint, more pages remain")
			}
			Image(systemName: "chevron.right")
				.font(.caption2.weight(.bold))
		}
		.font(.caption.weight(.bold))
		.foregroundStyle(GuideTheme.accentDark)
	}

	private var closeButton: some View {
		Button {
			tour.endTour(completed: false)
		} label: {
			Image(systemName: "xmark")
				.font(.footnote.weight(.semibold))
				.foregroundStyle(GuideTheme.textBrown)
				.frame(width: 32, height: 32)
				.background(
					Circle()
						.fill(GuideTheme.boxCream.opacity(0.95))
						.overlay(Circle().strokeBorder(GuideTheme.boxBorder.opacity(0.6), lineWidth: 1))
				)
				.frame(minWidth: 44, minHeight: 44)
				.contentShape(Circle())
		}
		.accessibilityLabel(Text("Close", comment: "Guide overlay: close button accessibility label"))
	}

	// MARK: Interaction

	private func onTap() {
		if !isFullyRevealed {
			typewriterTask?.cancel()
			revealedCharacterCount = currentPage.body.count
			return
		}
		tour.nextStep()
	}

	private func startPage() {
		typewriterTask?.cancel()
		let targetCount = currentPage.body.count
		if reduceMotion {
			revealedCharacterCount = targetCount
			return
		}
		revealedCharacterCount = 0
		typewriterTask = Task {
			for count in 1...max(targetCount, 1) where !Task.isCancelled {
				try? await Task.sleep(for: .milliseconds(20))
				guard !Task.isCancelled else { return }
				await MainActor.run { revealedCharacterCount = count }
			}
		}
	}
}

private struct TypewriterCursor: View {
	let color: Color
	@State private var isVisible = true

	var body: some View {
		Rectangle()
			.fill(color)
			.frame(width: 2, height: 14)
			.opacity(isVisible ? 1 : 0)
			.task {
				while !Task.isCancelled {
					try? await Task.sleep(for: .milliseconds(400))
					isVisible.toggle()
				}
			}
	}
}

#Preview("Light") {
	GuideOverlayView(tour: GuideTourCoordinator.preview(pageIndex: 0, spotlightRect: CGRect(x: 24, y: 120, width: 340, height: 110)))
		.preferredColorScheme(.light)
}

#Preview("Dark") {
	GuideOverlayView(tour: GuideTourCoordinator.preview(pageIndex: 4, spotlightRect: CGRect(x: 280, y: 740, width: 44, height: 44)))
		.preferredColorScheme(.dark)
}
