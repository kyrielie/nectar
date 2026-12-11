//
//  NotificationBanner.swift
//  Nectar
//
//  Unified transient floating notification banner used across UIKit reader
//  controllers and SwiftUI sheets. Always dismissible on tap (with optional
//  action callback) and auto-dismissing after a configurable timeout.
//

import SwiftUI
import UIKit

enum NotificationBannerStyle: Equatable, Sendable {
	case info
	case success
	case warning
	case error

	var defaultSystemImage: String {
		switch self {
		case .info:
			return "info.circle.fill"
		case .success:
			return "checkmark.circle.fill"
		case .warning, .error:
			return "exclamationmark.triangle.fill"
		}
	}

	var iconColor: Color {
		switch self {
		case .info, .success:
			return Color.accentColor
		case .warning, .error:
			return Color.orange
		}
	}
}

struct NotificationBannerView: View {

	let message: String
	let style: NotificationBannerStyle
	let systemImage: String?
	let hasAction: Bool
	let accessibilityHintText: String?
	let onTap: () -> Void

	init(
		message: String,
		style: NotificationBannerStyle = .info,
		systemImage: String? = nil,
		hasAction: Bool = false,
		accessibilityHintText: String? = nil,
		onTap: @escaping () -> Void
	) {
		self.message = message
		self.style = style
		self.systemImage = systemImage
		self.hasAction = hasAction
		self.accessibilityHintText = accessibilityHintText
		self.onTap = onTap
	}

	var body: some View {
		Button(action: onTap) {
			HStack(spacing: 8) {
				Image(systemName: systemImage ?? style.defaultSystemImage)
					.foregroundStyle(style.iconColor)
				Text(message)
					.font(.subheadline.weight(.medium))
					.foregroundStyle(.primary)
					.lineLimit(2)
					.multilineTextAlignment(.leading)
				if hasAction {
					Image(systemName: "chevron.right")
						.font(.caption.weight(.semibold))
						.foregroundStyle(.tertiary)
				}
			}
			.padding(.horizontal, 14)
			.padding(.vertical, 10)
			.background(.regularMaterial, in: Capsule())
			.overlay(
				Capsule()
					.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
			)
			.shadow(color: Color.black.opacity(0.15), radius: 8, y: 3)
		}
		.buttonStyle(.plain)
		.accessibilityHint(accessibilityHintText.map(Text.init) ?? Text("Dismiss notification"))
	}
}

/// Presents and dismisses a floating `NotificationBannerView` pinned below the
/// top safe area of a UIKit `hostView`. Holds a strong reference to its
/// `UIHostingController` until dismissal so tap-to-dismiss and auto-dismiss
/// timers always remove the view reliably.
@MainActor final class NotificationBannerPresenter {

	private var hostingController: UIHostingController<NotificationBannerView>?
	private var dismissTask: Task<Void, Never>?

	var isPresenting: Bool {
		hostingController != nil
	}

	func show(
		message: String,
		style: NotificationBannerStyle = .info,
		systemImage: String? = nil,
		duration: Duration = .seconds(4),
		accessibilityHint: String? = nil,
		in hostView: UIView,
		onTap: (() -> Void)? = nil
	) {
		dismiss(animated: false)

		let bannerView = NotificationBannerView(
			message: message,
			style: style,
			systemImage: systemImage,
			hasAction: onTap != nil,
			accessibilityHintText: accessibilityHint
		) { [weak self] in
			self?.dismiss(animated: true)
			onTap?()
		}

		let hostingController = UIHostingController(rootView: bannerView)
		hostingController.view.backgroundColor = .clear
		hostingController.view.translatesAutoresizingMaskIntoConstraints = false
		hostView.addSubview(hostingController.view)
		NSLayoutConstraint.activate([
			hostingController.view.topAnchor.constraint(equalTo: hostView.safeAreaLayoutGuide.topAnchor, constant: 8),
			hostingController.view.centerXAnchor.constraint(equalTo: hostView.centerXAnchor),
			hostingController.view.widthAnchor.constraint(lessThanOrEqualTo: hostView.layoutMarginsGuide.widthAnchor)
		])
		hostingController.view.alpha = 0
		UIView.animate(withDuration: 0.25) {
			hostingController.view.alpha = 1
		}
		self.hostingController = hostingController

		UIAccessibility.post(notification: .announcement, argument: message)

		dismissTask = Task { [weak self] in
			try? await Task.sleep(for: duration)
			guard !Task.isCancelled else { return }
			self?.dismiss(animated: true)
		}
	}

	func dismiss(animated: Bool = true) {
		dismissTask?.cancel()
		dismissTask = nil
		guard let controller = hostingController, let view = controller.view else { return }
		hostingController = nil
		if animated {
			UIView.animate(withDuration: 0.2, animations: {
				view.alpha = 0
			}, completion: { _ in
				view.removeFromSuperview()
			})
		} else {
			view.removeFromSuperview()
		}
	}
}

extension View {
	/// Overlays a unified `NotificationBannerView` on a SwiftUI screen when
	/// `message` is non-nil. Tapping the banner invokes `onDismiss`.
	func notificationBanner(
		message: String?,
		style: NotificationBannerStyle = .info,
		systemImage: String? = nil,
		alignment: Alignment = .top,
		onDismiss: @escaping () -> Void
	) -> some View {
		overlay(alignment: alignment) {
			if let message {
				NotificationBannerView(
					message: message,
					style: style,
					systemImage: systemImage,
					hasAction: false,
					onTap: onDismiss
				)
				.padding(.horizontal, 16)
				.padding(alignment == .bottom ? .bottom : .top, alignment == .bottom ? 16 : 8)
				.transition(.move(edge: alignment == .bottom ? .bottom : .top).combined(with: .opacity))
			}
		}
		.animation(.easeInOut(duration: 0.2), value: message)
	}
}
