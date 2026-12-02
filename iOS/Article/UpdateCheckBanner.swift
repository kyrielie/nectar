//
//  UpdateCheckBanner.swift
//  Nectar
//
//  Transient floating banner showing the outcome of an explicit AO3 update
//  check in the reader, modeled on TextReplacementSummaryBanner.
//

import SwiftUI
import UIKit

struct UpdateCheckBannerView: View {

	let message: String
	let isError: Bool
	let onTap: () -> Void

	var body: some View {
		Button(action: onTap) {
			HStack(spacing: 8) {
				Image(systemName: isError ? "exclamationmark.triangle.fill" : "arrow.clockwise.circle.fill")
					.foregroundStyle(isError ? Color.orange : Color.accentColor)
				Text(message)
					.font(.subheadline.weight(.medium))
					.foregroundStyle(.primary)
					.lineLimit(2)
			}
			.padding(.horizontal, 14)
			.padding(.vertical, 10)
			.background(.regularMaterial, in: Capsule())
			.shadow(color: Color.black.opacity(0.15), radius: 8, y: 3)
		}
		.buttonStyle(.plain)
	}
}

@MainActor final class UpdateCheckBannerPresenter {

	private weak var hostingController: UIHostingController<UpdateCheckBannerView>?
	private var dismissTask: Task<Void, Never>?

	func show(message: String, isError: Bool = false, in hostView: UIView) {
		dismiss(animated: false)

		let bannerView = UpdateCheckBannerView(message: message, isError: isError) { [weak self] in
			self?.dismiss(animated: true)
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

		dismissTask = Task { [weak self] in
			try? await Task.sleep(for: .seconds(4))
			guard !Task.isCancelled else { return }
			self?.dismiss(animated: true)
		}
	}

	func dismiss(animated: Bool = true) {
		dismissTask?.cancel()
		dismissTask = nil
		guard let view = hostingController?.view else { return }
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
