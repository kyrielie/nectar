// Behavioral regression tests for main_ios.js Table of Contents discovery,
// heading jump, same-document anchor jump, scroll-back restoration, and
// inline series link repainting.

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

function loadMainIOS(bodyHTML) {
	const dom = new JSDOM(`<!doctype html><html><body>${bodyHTML}</body></html>`, {
		url: "https://example.com/"
	});
	const { window } = dom;
	const scrollCalls = [];
	window.scrollTo = (arg1, arg2) => {
		if (typeof arg1 === "object" && arg1 !== null) {
			scrollCalls.push({ kind: "window.scrollTo", top: arg1.top, behavior: arg1.behavior });
			window.scrollY = arg1.top;
		} else {
			scrollCalls.push({ kind: "window.scrollTo", top: arg2, behavior: undefined });
			window.scrollY = arg2;
		}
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
	return { context, window, document: window.document, scrollCalls };
}

test("getTableOfContents filters out AO3 author headings inside #workskin while keeping chapter headings", () => {
	const html = `
		<div class="articleTitle"><h1>Work Title</h1></div>
		<div id="workskin">
			<div class="chapter preface group">
				<h2 class="heading">Chapter 1: Beginning</h2>
			</div>
			<div class="userstuff">
				<h1>In-Story Newspaper Headline</h1>
				<h2 class="heading">Author Subheading</h2>
			</div>
			<div class="chapter preface group">
				<h2 class="heading">Chapter 2: Middle</h2>
			</div>
			<div class="chapter preface group">
				<h2 class="heading">Chapter 3: End</h2>
			</div>
		</div>
	`;
	const { context } = loadMainIOS(html);
	const response = decodeResult(context.getTableOfContents(encodeArg({})));

	assert.equal(response.entries.length, 4);
	assert.deepEqual(
		response.entries.map((e) => e.text),
		["Work Title", "Chapter 1: Beginning", "Chapter 2: Middle", "Chapter 3: End"]
	);
	assert.deepEqual(
		response.entries.map((e) => e.tocIndex),
		[0, 1, 2, 3]
	);
});

test("getTableOfContents computes currentTocIndex from heading geometry and window.scrollY", () => {
	const html = `
		<h2 class="heading" id="c1">Chapter 1</h2>
		<h2 class="heading" id="c2">Chapter 2</h2>
		<h2 class="heading" id="c3">Chapter 3</h2>
	`;
	const { context, window, document } = loadMainIOS(html);
	const positions = { c1: 100, c2: 1500, c3: 3200 };
	window.scrollY = 1800;
	for (const [id, docTop] of Object.entries(positions)) {
		document.getElementById(id).getBoundingClientRect = () => ({
			top: docTop - window.scrollY,
			bottom: docTop - window.scrollY + 30,
			left: 0,
			right: 390,
			width: 390,
			height: 30
		});
	}

	const response = decodeResult(context.getTableOfContents(encodeArg({})));
	assert.equal(response.currentTocIndex, 1);
});

test("scrollToHeading targets the requested arbitrary chapter index and ignores out-of-bounds indices", () => {
	const html = `
		<h2 class="heading" id="c1">Chapter 1</h2>
		<h2 class="heading" id="c2">Chapter 2</h2>
		<h2 class="heading" id="c3">Chapter 3</h2>
		<h2 class="heading" id="c4">Chapter 4</h2>
	`;
	const { context, document } = loadMainIOS(html);
	const scrolled = [];
	for (const id of ["c1", "c2", "c3", "c4"]) {
		const el = document.getElementById(id);
		el.scrollIntoView = (opts) => {
			scrolled.push({ id, opts });
		};
	}

	context.scrollToHeading(encodeArg({ tocIndex: 3 }));
	assert.equal(scrolled.length, 1);
	assert.equal(scrolled[0].id, "c4");

	context.scrollToHeading(encodeArg({ tocIndex: 1 }));
	assert.equal(scrolled.length, 2);
	assert.equal(scrolled[1].id, "c2");

	assert.doesNotThrow(() => context.scrollToHeading(encodeArg({ tocIndex: 99 })));
	assert.doesNotThrow(() => context.scrollToHeading(encodeArg({ tocIndex: -1 })));
	assert.equal(scrolled.length, 2);
});

test("scrollToAnchor scrolls to an existing id and returns false when missing", () => {
	const html = `<p id="notes">Author notes</p>`;
	const { context, document } = loadMainIOS(html);
	let scrolledIntoView = false;
	document.getElementById("notes").scrollIntoView = () => {
		scrolledIntoView = true;
	};

	assert.equal(context.scrollToAnchor(encodeArg({ id: "notes" })), true);
	assert.equal(scrolledIntoView, true);
	assert.equal(context.scrollToAnchor(encodeArg({ id: "does-not-exist" })), false);
});

test("scrollToWindowY scrolls window instantly to the saved Y position", () => {
	const { context, scrollCalls } = loadMainIOS("<p>Body</p>");
	context.scrollToWindowY(encodeArg({ y: 2450 }));
	assert.equal(scrollCalls.length, 1);
	assert.equal(scrollCalls[0].top, 2450);
	assert.equal(scrollCalls[0].behavior, "instant");
});

test("updateNectarSeriesLink repaints all matching preface and footer links together", () => {
	const html = `
		<div class="preface"><a data-nectar-series-key="42|next">Next Work</a></div>
		<div class="footer"><a data-nectar-series-key="42|next">Next Work</a></div>
		<div class="footer"><a data-nectar-series-key="42|prev">Previous Work</a></div>
	`;
	const { context, document } = loadMainIOS(html);
	context.updateNectarSeriesLink(encodeArg({
		seriesKey: "42|next",
		label: "Loading...",
		disabled: true
	}));

	const nextLinks = document.querySelectorAll('[data-nectar-series-key="42|next"]');
	assert.equal(nextLinks.length, 2);
	for (const el of nextLinks) {
		assert.equal(el.textContent, "Loading...");
		assert.equal(el.getAttribute("aria-disabled"), "true");
		assert.equal(el.classList.contains("nectarSeriesLinkLoading"), true);
	}
	const prevLink = document.querySelector('[data-nectar-series-key="42|prev"]');
	assert.equal(prevLink.textContent, "Previous Work");
	assert.equal(prevLink.getAttribute("aria-disabled"), null);
});
