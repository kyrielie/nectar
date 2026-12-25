//
//  CrossScreenNavigationTests.swift
//  NetNewsWire-iOSTests
//
//  Unit tests for SceneCoordinator's cross-screen column presentation and
//  modal navigation routing policies.
//

import Testing
@testable import Nectar

@Suite struct CrossScreenNavigationTests {

	@Test @MainActor func columnPresentationPolicyControlsShowAndAnimation() {
		#expect(SceneCoordinator.shouldShowColumn(for: .animated) == true)
		#expect(SceneCoordinator.shouldWrapColumnShowWithoutAnimation(for: .animated) == false)

		#expect(SceneCoordinator.shouldShowColumn(for: .withoutAnimation) == true)
		#expect(SceneCoordinator.shouldWrapColumnShowWithoutAnimation(for: .withoutAnimation) == true)

		#expect(SceneCoordinator.shouldShowColumn(for: .deferred) == false)
		#expect(SceneCoordinator.shouldWrapColumnShowWithoutAnimation(for: .deferred) == false)
	}

	@Test @MainActor func modalNavigationStyleDependsOnUnderlyingChange() {
		#expect(SceneCoordinator.resolvedModalNavigationStyle(changesUnderlyingScreen: true) == .revealDestinationUnderModal)
		#expect(SceneCoordinator.resolvedModalNavigationStyle(changesUnderlyingScreen: false) == .dismissThenAct)
	}
}
