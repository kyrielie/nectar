//
//  RSTreeTests.swift
//  RSTreeTests
//

import Testing
import Foundation
@testable import RSTree

private final class TestItem: NSObject {
	let name: String
	let children: [TestItem]
	let canHaveChildren: Bool

	init(name: String, children: [TestItem] = [], canHaveChildren: Bool = false) {
		self.name = name
		self.children = children
		self.canHaveChildren = canHaveChildren
	}
}

@MainActor
private final class TestTreeDelegate: TreeControllerDelegate {
	var topLevelItems: [TestItem]

	init(topLevelItems: [TestItem]) {
		self.topLevelItems = topLevelItems
	}

	func treeController(treeController: TreeController, childNodesFor node: Node) -> [Node]? {
		let items: [TestItem]
		if node.isRoot {
			items = topLevelItems
		} else if let item = node.representedObject as? TestItem {
			items = item.children
		} else {
			return nil
		}
		return items
			.sorted { $0.name < $1.name }
			.map { item in
				if let existing = node.childNodeRepresentingObject(item) {
					return existing
				}
				let newNode = Node(representedObject: item, parent: node)
				newNode.canHaveChildNodes = item.canHaveChildren
				return newNode
			}
	}
}

@Suite("RSTree")
@MainActor
struct RSTreeTests {

	@Test("TreeController.rebuild, descendantNode, and NodePath")
	func rebuildDescendantAndNodePath() throws {
		let leaf = TestItem(name: "BetaLeaf")
		let folder = TestItem(name: "AlphaFolder", children: [leaf], canHaveChildren: true)
		let delegate = TestTreeDelegate(topLevelItems: [folder])
		let controller = TreeController(delegate: delegate)

		let foundLeafNode = try #require(controller.rootNode.descendantNodeRepresentingObject(leaf))
		let foundByPredicate = controller.rootNode.descendantNode { ($0.representedObject as? TestItem)?.name == "BetaLeaf" }
		#expect(foundByPredicate === foundLeafNode)

		let path = try #require(NodePath(representedObject: leaf, treeController: controller))
		#expect(path.components.count == 3) // root -> folder -> leaf
		#expect(path.components.last === foundLeafNode)

		let secondLeaf = TestItem(name: "GammaLeaf")
		delegate.topLevelItems.append(secondLeaf)
		let changed = controller.rebuild()
		#expect(changed)
		#expect(controller.rootNode.descendantNodeRepresentingObject(secondLeaf) != nil)
	}
}
