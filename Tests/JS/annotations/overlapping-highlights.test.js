const { test } = require("node:test");
const assert = require("node:assert/strict");
const { loadAnnotations } = require("./setup");

function collectAnnotatedTextForID(document, annotationID) {
	const marks = document.querySelectorAll(`mark.nnw-highlight[data-annotation-id="${annotationID}"]`);
	return Array.from(marks).map((el) => el.textContent).join("");
}

test("overlapping highlights in the same text node wrap every character of both ranges", () => {
	// 50-char single text node:
	// "01234567890123456789012345678901234567890123456789"
	const text = "01234567890123456789012345678901234567890123456789";
	const { Annotations, document } = loadAnnotations(`<div class="articleBody"><p>${text}</p></div>`);

	const first = {
		annotationID: "hl-outer",
		startOffset: 10,
		endOffset: 35,
		quoteExact: text.slice(10, 35),
		color: "yellow",
		hasHighlight: true
	};
	const second = {
		annotationID: "hl-inner",
		startOffset: 20,
		endOffset: 40,
		quoteExact: text.slice(20, 40),
		color: "blue",
		hasHighlight: true
	};

	const report = Annotations.renderAnnotations([first, second]);
	assert.deepEqual(report, { moved: [], orphanedIDs: [] });

	assert.equal(collectAnnotatedTextForID(document, "hl-outer"), text.slice(10, 35));
	assert.equal(collectAnnotatedTextForID(document, "hl-inner"), text.slice(20, 40));

	// Shorter range ([20,40), length 20) gets data-overlap="underline"; longer ([10,35), length 25) does not.
	const innerMarks = document.querySelectorAll('mark.nnw-highlight[data-annotation-id="hl-inner"]');
	assert.ok(innerMarks.length > 0);
	for (const mark of innerMarks) {
		assert.equal(mark.getAttribute("data-overlap"), "underline");
	}
	const outerMarks = document.querySelectorAll('mark.nnw-highlight[data-annotation-id="hl-outer"]');
	assert.ok(outerMarks.length > 0);
	for (const mark of outerMarks) {
		assert.equal(mark.getAttribute("data-overlap"), null);
	}
});

test("overlapping highlights still render accurately when an edit-only annotation is present", () => {
	const prefix = "0123456789012345678901234567890123456789"; // 40 chars
	const html = `<div class="articleBody"><p>${prefix} oldword.</p></div>`;
	const { Annotations, document } = loadAnnotations(html);

	const editOnly = {
		annotationID: "edit-later",
		startOffset: 41,
		endOffset: 48,
		quoteExact: "oldword",
		color: "yellow",
		hasHighlight: false,
		originalText: "oldword",
		replacementText: "newword"
	};
	const hlA = {
		annotationID: "hl-a",
		startOffset: 5,
		endOffset: 25,
		quoteExact: prefix.slice(5, 25),
		color: "green",
		hasHighlight: true
	};
	const hlB = {
		annotationID: "hl-b",
		startOffset: 15,
		endOffset: 30,
		quoteExact: prefix.slice(15, 30),
		color: "pink",
		hasHighlight: true
	};

	const report = Annotations.renderAnnotations([hlA, hlB, editOnly]);
	assert.deepEqual(report, { moved: [], orphanedIDs: [] });

	assert.equal(collectAnnotatedTextForID(document, "hl-a"), prefix.slice(5, 25));
	assert.equal(collectAnnotatedTextForID(document, "hl-b"), prefix.slice(15, 30));
	assert.ok(document.querySelector("p").textContent.includes("newword."));
});
