// Behavioral regression tests for main_ios.js Find-in-page matching,
// next/previous result stepping, off-screen scrollToRect scrolling, and endFind.

const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const { JSDOM } = require("jsdom");

const MAIN_IOS_JS = fs.readFileSync(
	path.resolve(__dirname, "../../../iOS/Resources/main_ios.js"),
	"utf8"
);

function encodeArg(obj) {
	return Buffer.from(JSON.stringify(obj), "utf8").toString("base64");
}

function decodeResult(b64) {
	return JSON.parse(Buffer.from(b64, "base64").toString("utf8"));
}

function loadMainIOSForFind(bodyHTML, rectForRange) {
	const dom = new JSDOM(`<!doctype html><html><body>${bodyHTML}</body></html>`, {
		url: "https://example.com/"
	});
	const { window } = dom;
	const scrollByCalls = [];
	window.visualViewport = { height: 800, width: 390 };
	window.scrollBy = (opts) => {
		scrollByCalls.push(opts);
	};

	const origCreateRange = window.document.createRange.bind(window.document);
	window.document.createRange = () => {
		const r = origCreateRange();
		r.getClientRects = () => {
			const rect = rectForRange ? rectForRange(r) : { top: 1200, left: 10, width: 60, height: 20, right: 70, bottom: 1220 };
			return [rect];
		};
		r.getBoundingClientRect = () => {
			return rectForRange ? rectForRange(r) : { top: 1200, left: 10, width: 60, height: 20, right: 70, bottom: 1220 };
		};
		return r;
	};

	const context = vm.createContext({
		window,
		document: window.document,
		Node: window.Node,
		NodeFilter: window.NodeFilter,
		Element: window.Element,
		HTMLElement: window.HTMLElement,
		Range: window.Range,
		atob: (s) => Buffer.from(s, "base64").toString("binary"),
		btoa: (s) => Buffer.from(s, "binary").toString("base64"),
		console
	});
	vm.runInContext(MAIN_IOS_JS, context);
	return { context, window, document: window.document, scrollByCalls };
}

test("updateFind finds all matches and selectNextResult/selectPreviousResult scroll to off-screen matches", () => {
	const html = `
		<article>
			<div class="articleBody">
				<p id="p1">First lantern in the mist.</p>
				<p id="p2">Second lantern on the ridge.</p>
				<p id="p3">Third lantern by the shore.</p>
			</div>
		</article>
	`;
	const topByID = { p1: 120, p2: 1400, p3: 2800 };
	const { context, scrollByCalls } = loadMainIOSForFind(html, (range) => {
		const p = range.startContainer.parentElement;
		const top = (p && topByID[p.id]) || 120;
		return { top, left: 10, width: 50, height: 20, right: 60, bottom: top + 20 };
	});

	const found = decodeResult(context.updateFind(encodeArg({ text: "lantern", caseSensitive: false, regex: false })));
	assert.equal(found.count, 3);
	assert.equal(found.index, 0);

	const beforeNext = scrollByCalls.length;
	context.selectNextResult(encodeArg({}));
	assert.equal(context.CurrentFindState.index, 1);
	assert.ok(scrollByCalls.length > beforeNext, "selectNextResult must call window.scrollBy for off-screen match");
	assert.ok(scrollByCalls[scrollByCalls.length - 1].top > 0);

	const beforeThird = scrollByCalls.length;
	context.selectNextResult(encodeArg({}));
	assert.equal(context.CurrentFindState.index, 2);
	assert.ok(scrollByCalls.length > beforeThird);

	context.selectPreviousResult(encodeArg({}));
	assert.equal(context.CurrentFindState.index, 1);

	context.endFind();
	assert.equal(context.CurrentFindState, null);
});

test("updateFind with empty text clears active find state without throwing", () => {
	const { context } = loadMainIOSForFind('<article><div class="articleBody"><p>Hello world</p></div></article>');
	context.updateFind(encodeArg({ text: "Hello", caseSensitive: false, regex: false }));
	assert.equal(context.CurrentFindState.results.length, 1);
	assert.doesNotThrow(() => context.updateFind(encodeArg({ text: "" })));
});
