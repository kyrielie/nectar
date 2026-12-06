// Coverage for annotations.js's manual-edit application path: an
// annotation row with originalText/replacementText set is rendered by
// replacing its span in the DOM (applyTextEdit), and a row that is both
// a highlight and an edit (hasHighlight == true, originalText set) gets
// the freshly-edited span wrapped in <mark> immediately after, without
// re-resolving offsets against the post-edit DOM a second time. See
// docs/annotations.md, "Applying edits".

const { test } = require("node:test");
const assert = require("node:assert/strict");
const { loadAnnotations, encodeArgs } = require("./setup");

test("edit-only row (hasHighlight false) replaces text with no <mark>, but still wraps a tappable span", () => {
	const { Annotations, document } = loadAnnotations(
		'<div class="articleBody"><p>She sat by the wall.</p></div>'
	);
	const annotation = {
		annotationID: "edit-1",
		startOffset: 15,
		endOffset: 19, // "wall"
		quoteExact: "wall",
		color: "yellow",
		hasHighlight: false,
		originalText: "wall",
		replacementText: "door"
	};

	const report = Annotations.renderAnnotations([annotation]);

	assert.deepEqual(report, { moved: [], orphanedIDs: [] });
	const paragraph = document.querySelector("p");
	assert.equal(paragraph.textContent, "She sat by the door.");
	assert.equal(document.querySelector("mark"), null, "an edit-only row should not draw a <mark>");

	// It's not a bare Text node, though -- there must still be a real
	// node to tap back into (see wrapEditOnlyTextNode).
	const span = document.querySelector(`span.${Annotations._internal.EDIT_ONLY_CLASS}[data-annotation-id="edit-1"]`);
	assert.ok(span, "expected the corrected text to be wrapped in an edit-only span");
	assert.equal(span.textContent, "door");
	assert.equal(span.getAttribute("data-annotation-color"), null, "an edit-only span carries no color attribute");
});

test("edit + highlight row wraps the freshly-edited text in <mark>", () => {
	const { Annotations, document } = loadAnnotations(
		'<div class="articleBody"><p>She sat by the wall.</p></div>'
	);
	const annotation = {
		annotationID: "edit-2",
		startOffset: 15,
		endOffset: 19, // "wall"
		quoteExact: "wall",
		color: "blue",
		hasHighlight: true,
		originalText: "wall",
		replacementText: "door"
	};

	const report = Annotations.renderAnnotations([annotation]);

	assert.deepEqual(report, { moved: [], orphanedIDs: [] });
	const paragraph = document.querySelector("p");
	assert.equal(paragraph.textContent, "She sat by the door.");

	const mark = document.querySelector('mark[data-annotation-id="edit-2"]');
	assert.ok(mark, "expected the corrected text to be wrapped in a <mark>");
	assert.equal(mark.textContent, "door");
	assert.equal(mark.getAttribute("data-annotation-color"), "blue");
});

test("a lengthening replacement shifts a later, unrelated highlight's rendered position", () => {
	// Confirms edits and highlights coexist correctly in one render pass:
	// the edit row is applied first (mutating the DOM), then the later
	// row's own stored offsets -- already correct for the post-edit text,
	// since the caller is responsible for having shifted them via
	// TextReplacementOffsetShift/computeTextEditPlan before persisting --
	// still resolve to the right span.
	const { Annotations, document } = loadAnnotations(
		'<div class="articleBody"><p>Once upon a time there was a fox in the garden.</p></div>'
	);
	const editAnnotation = {
		annotationID: "edit-1",
		startOffset: 0,
		endOffset: 4, // "Once"
		quoteExact: "Once",
		color: "yellow",
		hasHighlight: false,
		originalText: "Once",
		replacementText: "A long while"
	};
	// "garden" originally starts at offset 40 (verified via
	// text.indexOf in isolation, not hand-computed). "Once" (4 chars)
	// becomes "A long while" (12 chars), a delta of +8, so the
	// already-shifted stored offset for "garden" is 40 + 8 = 48.
	const laterHighlight = {
		annotationID: "highlight-1",
		startOffset: 48,
		endOffset: 54,
		quoteExact: "garden",
		color: "green"
	};

	const report = Annotations.renderAnnotations([editAnnotation, laterHighlight]);

	assert.equal(report.orphanedIDs.length, 0);
	const mark = document.querySelector('mark[data-annotation-id="highlight-1"]');
	assert.ok(mark, "expected the later highlight to still resolve correctly");
	assert.equal(mark.textContent, "garden");
});

test("applyTextEdit (internal) returns a collapsed Range around the new text", () => {
	const { Annotations, document } = loadAnnotations(
		'<div class="articleBody"><p>Hello world.</p></div>'
	);
	const root = document.querySelector(".articleBody");
	const index = Annotations._internal.buildTextIndex(root);

	const range = Annotations._internal.applyTextEdit(index.entries, 0, 5, "Howdy");

	assert.ok(range, "expected a Range to be returned");
	assert.equal(range.toString(), "Howdy");
	assert.equal(document.querySelector("p").textContent, "Howdy world.");
});

test("revertTextEdit puts originalText back and removes the edit-only wrapper (delete on an edit-only row)", () => {
	const { Annotations, document } = loadAnnotations(
		'<div class="articleBody"><p>She sat by the wall.</p></div>'
	);
	const annotation = {
		annotationID: "edit-1",
		startOffset: 15,
		endOffset: 19, // "wall"
		quoteExact: "wall",
		color: "yellow",
		hasHighlight: false,
		originalText: "wall",
		replacementText: "door"
	};

	Annotations.renderAnnotations([annotation]);
	const paragraph = document.querySelector("p");
	assert.equal(paragraph.textContent, "She sat by the door.", "sanity check: the edit rendered before we try to revert it");

	Annotations.revertTextEdit(encodeArgs({ annotationID: "edit-1", originalText: "wall" }));

	assert.equal(paragraph.textContent, "She sat by the wall.", "expected the original text to be restored");
	assert.equal(
		document.querySelector(`span.${Annotations._internal.EDIT_ONLY_CLASS}[data-annotation-id="edit-1"]`),
		null,
		"expected the edit-only wrapper to be gone"
	);
});

test("revertTextEdit puts originalText back and removes the <mark> (delete on a highlight + edit row)", () => {
	const { Annotations, document } = loadAnnotations(
		'<div class="articleBody"><p>She sat by the wall.</p></div>'
	);
	const annotation = {
		annotationID: "edit-2",
		startOffset: 15,
		endOffset: 19, // "wall"
		quoteExact: "wall",
		color: "blue",
		hasHighlight: true,
		originalText: "wall",
		replacementText: "door"
	};

	Annotations.renderAnnotations([annotation]);
	const paragraph = document.querySelector("p");
	assert.equal(paragraph.textContent, "She sat by the door.", "sanity check: the edit rendered before we try to revert it");

	Annotations.revertTextEdit(encodeArgs({ annotationID: "edit-2", originalText: "wall" }));

	assert.equal(paragraph.textContent, "She sat by the wall.", "expected the original text to be restored");
	assert.equal(document.querySelector('mark[data-annotation-id="edit-2"]'), null, "expected the <mark> to be gone");
});

test("revertTextEdit is a no-op for malformed base64/JSON input", () => {
	const { Annotations, document } = loadAnnotations(
		'<div class="articleBody"><p>She sat by the wall.</p></div>'
	);
	Annotations.revertTextEdit("not valid base64 json!!");
	assert.equal(document.querySelector("p").textContent, "She sat by the wall.");
});

test("applyTextEdit (internal) returns null when the span can't be resolved", () => {
	const { Annotations, document } = loadAnnotations(
		'<div class="articleBody"><p>Short.</p></div>'
	);
	const root = document.querySelector(".articleBody");
	const index = Annotations._internal.buildTextIndex(root);

	// Way past the end of the text.
	const range = Annotations._internal.applyTextEdit(index.entries, 500, 510, "anything");

	assert.equal(range, null);
});

test("applyEphemeralReplacementsEncoded applies multiple length-changing replacements without corrupting offsets or existing highlights", () => {
	const { Annotations, document } = loadAnnotations(
		'<div class="articleBody"><p>The quick brown fox jumps over the lazy dog.</p></div>'
	);

	// Pre-render a highlight in the middle of the paragraph before ephemeral replacements run.
	Annotations.renderAnnotations([
		{
			annotationID: "hl-1",
			startOffset: 10,
			endOffset: 15, // "brown"
			quoteExact: "brown",
			color: "yellow",
			hasHighlight: true
		}
	]);

	const payload = [
		{ startOffset: 4, endOffset: 9, replacementText: "extremely agile" }, // lengthening: "quick" -> "extremely agile"
		{ startOffset: 35, endOffset: 39, replacementText: "old" } // shortening: "lazy" -> "old"
	];

	const appliedCount = Annotations.applyEphemeralReplacementsEncoded(encodeArgs(payload));

	assert.equal(appliedCount, 2);
	assert.equal(
		document.querySelector("p").textContent,
		"The extremely agile brown fox jumps over the old dog."
	);
	const mark = document.querySelector('mark[data-annotation-id="hl-1"]');
	assert.ok(mark, "expected pre-existing <mark> highlight to remain intact");
	assert.equal(mark.textContent, "brown");
});

test("applyEphemeralReplacementsEncoded preserves <mark> highlights on overlapping replacements", () => {
	const { Annotations, document } = loadAnnotations(
		'<div class="articleBody"><p>The quick brown fox jumps.</p></div>'
	);

	// Highlight "quick brown" (4..15).
	Annotations.renderAnnotations([
		{
			annotationID: "hl-overlap",
			startOffset: 4,
			endOffset: 15,
			quoteExact: "quick brown",
			color: "yellow",
			hasHighlight: true
		}
	]);

	// One replacement completely inside <mark> ("brown" -> "red"), one crossing boundary ("The quick" -> "A fast").
	const payload = [
		{ startOffset: 10, endOffset: 15, replacementText: "red" },
		{ startOffset: 0, endOffset: 9, replacementText: "A fast" }
	];

	const appliedCount = Annotations.applyEphemeralReplacementsEncoded(encodeArgs(payload));

	assert.equal(appliedCount, 1);
	assert.equal(document.querySelector("p").textContent, "The quick red fox jumps.");
	const mark = document.querySelector('mark[data-annotation-id="hl-overlap"]');
	assert.ok(mark, "expected overlapping <mark> to stay intact");
	assert.equal(mark.textContent, "quick red");
});
