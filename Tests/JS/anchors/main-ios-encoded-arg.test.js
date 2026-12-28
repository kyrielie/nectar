// Regression coverage for Pass 2.1: withEncodedArg must decode UTF-8 base64
// payloads without Latin-1 mojibake, and updateNectarSeriesLink must escape
// special characters in seriesKey before querying the DOM.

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

function loadMainIOS(bodyHTML) {
	const dom = new JSDOM(`<!doctype html><html><body>${bodyHTML}</body></html>`, {
		url: "https://example.com/"
	});
	const { window } = dom;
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
	return { context, document: window.document };
}

test("withEncodedArg decodes UTF-8 non-ASCII strings cleanly", () => {
	const { context } = loadMainIOS("<p>Caf\u00e9 \u201chello\u201d \u2014 \u65e5\u672c\u8a9e</p>");
	let received = null;
	const wrapped = context.withEncodedArg((payload) => {
		received = payload;
	});
	const original = { query: "Caf\u00e9 \u201chello\u201d \u2014 \u65e5\u672c\u8a9e" };
	const b64 = Buffer.from(JSON.stringify(original), "utf8").toString("base64");
	wrapped(b64);
	assert.deepEqual({ ...received }, original);
});

test("updateNectarSeriesLink escapes special characters in seriesKey without throwing", () => {
	const { context, document } = loadMainIOS(
		'<a data-nectar-series-key=\'s1"bad]key\'>Loading</a>'
	);
	const payload = { seriesKey: 's1"bad]key', label: "Caf\u00e9 Series", disabled: true };
	const b64 = Buffer.from(JSON.stringify(payload), "utf8").toString("base64");
	assert.doesNotThrow(() => context.updateNectarSeriesLink(b64));
	const link = document.querySelector("a");
	assert.equal(link.textContent, "Caf\u00e9 Series");
	assert.equal(link.getAttribute("aria-disabled"), "true");
});
