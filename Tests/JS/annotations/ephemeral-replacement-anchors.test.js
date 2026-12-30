// Regression coverage for Pass 1.3: length-changing ephemeral text replacements
// must be reverted before re-rendering annotations or computing edit plans so
// persisted canonical offsets are never shifted or falsely orphaned.

const { test } = require("node:test");
const assert = require("node:assert/strict");
const { loadAnnotations, encodeArgs } = require("./setup");

test("renderAnnotations reverts ephemeral replacements so downstream anchors stay canonical", () => {
	const { Annotations, document } = loadAnnotations(
		'<div class="articleBody"><p>Hello (Y/N), welcome to the archive.</p></div>'
	);
	// "welcome" sits at [13, 20) in canonical text "Hello (Y/N), welcome to the archive."
	const annotation = {
		annotationID: "a-1",
		startOffset: 13,
		endOffset: 20,
		quoteExact: "welcome",
		quotePrefix: "Hello (Y/N), ",
		quoteSuffix: " to the archive.",
		color: "yellow",
		hasHighlight: true
	};

	const firstReport = Annotations.renderAnnotations([annotation]);
	assert.deepEqual(firstReport, { moved: [], orphanedIDs: [] });

	// Apply a length-changing ephemeral replacement "(Y/N)" -> "Alexander" (+4 chars).
	const applied = Annotations.applyEphemeralReplacementsEncoded(
		encodeArgs([{ startOffset: 6, endOffset: 11, replacementText: "Alexander" }])
	);
	assert.equal(applied, 1);
	assert.equal(document.querySelectorAll("[data-ephemeral-replacement='1']").length, 1);

	// Re-rendering annotations must revert the ephemeral span first so offsets remain [13, 20).
	const secondReport = Annotations.renderAnnotations([annotation]);
	assert.deepEqual(secondReport, { moved: [], orphanedIDs: [] });
	assert.equal(document.querySelectorAll("[data-ephemeral-replacement='1']").length, 0);
});

test("revertEphemeralReplacements restores canonical offsets before computeTextEditPlanEncoded", () => {
	const { Annotations } = loadAnnotations(
		'<div class="articleBody"><p>Hello (Y/N), welcome to the archive.</p></div>'
	);
	Annotations.applyEphemeralReplacementsEncoded(
		encodeArgs([{ startOffset: 6, endOffset: 11, replacementText: "Alexander" }])
	);
	assert.equal(Annotations.revertEphemeralReplacements(), 1);

	const encodedPlan = Annotations.computeTextEditPlanEncoded(encodeArgs({
		annotationID: "edit-1",
		startOffset: 0,
		endOffset: 5,
		replacementLength: 2,
		replacementText: "Hi",
		otherAnnotations: [{ annotationID: "a-1", startOffset: 13, endOffset: 20 }],
		rootSelector: ".articleBody"
	}));
	const plan = JSON.parse(Buffer.from(encodedPlan, "base64").toString("utf8"));
	assert.equal(plan.status, "ok");
	assert.equal(plan.delta, -3);
	assert.equal(plan.shifted.length, 1);
	assert.equal(plan.shifted[0].startOffset, 10);
	assert.equal(plan.shifted[0].endOffset, 17);
	assert.equal(plan.shifted[0].quoteExact, "welcome");
});

test("applyEphemeralReplacementsEncoded skips manual text edits but allows plain highlights", () => {
	const { Annotations, document } = loadAnnotations(
		'<div class="articleBody"><p>Hello (Y/N), welcome (Y/N) friend.</p></div>'
	);
	// Plain highlight over "Hello (Y/N)" [0, 11)
	const plainHighlight = {
		annotationID: "hl-1",
		startOffset: 0,
		endOffset: 11,
		quoteExact: "Hello (Y/N)",
		quotePrefix: "",
		quoteSuffix: ", welcome (Y/N) friend.",
		color: "yellow",
		hasHighlight: true
	};
	// Manual edit-only annotation replacing second "(Y/N)" [21, 26) with "(Y/N) Prime"
	const manualEdit = {
		annotationID: "ed-1",
		startOffset: 21,
		endOffset: 26,
		quoteExact: "(Y/N)",
		quotePrefix: "Hello (Y/N), welcome ",
		quoteSuffix: " friend.",
		originalText: "(Y/N)",
		replacementText: "(Y/N) Prime",
		hasHighlight: false
	};

	const report = Annotations.renderAnnotations([plainHighlight, manualEdit]);
	assert.deepEqual(report, { moved: [], orphanedIDs: [] });

	const hlEl = document.querySelector('[data-annotation-id="hl-1"]');
	const edEl = document.querySelector('[data-annotation-id="ed-1"]');
	assert.equal(hlEl.getAttribute("data-text-edit"), null);
	assert.equal(edEl.getAttribute("data-text-edit"), "1");

	// Target both "(Y/N)" spans: the one inside plainHighlight [6, 11) should apply,
	// while the one inside manualEdit [21, 26) must be skipped.
	const applied = Annotations.applyEphemeralReplacementsEncoded(
		encodeArgs([
			{ startOffset: 6, endOffset: 11, replacementText: "Alex" },
			{ startOffset: 21, endOffset: 26, replacementText: "Alex" }
		])
	);
	assert.equal(applied, 1);
	assert.equal(hlEl.textContent, "Hello Alex");
	assert.equal(edEl.textContent, "(Y/N) Prime");
});

test("partial selection inside an ephemeral replacement span snaps to whole-span canonical boundaries", () => {
	const { Annotations, document, window } = loadAnnotations(
		'<div class="articleBody"><p>Hello (Y/N), welcome.</p></div>'
	);
	const applied = Annotations.applyEphemeralReplacementsEncoded(
		encodeArgs([{ startOffset: 6, endOffset: 11, replacementText: "Alexander" }])
	);
	assert.equal(applied, 1);

	const ephSpan = document.querySelector("[data-ephemeral-replacement='1']");
	const textNode = ephSpan.firstChild;
	const range = document.createRange();
	// Select "exa" (offsets 2..5 inside "Alexander")
	range.setStart(textNode, 2);
	range.setEnd(textNode, 5);
	const selection = window.getSelection();
	selection.removeAllRanges();
	selection.addRange(range);

	const encodedResult = Annotations.addHighlightFromSelection(
		encodeArgs({ annotationID: "hl-snap", color: "blue" })
	);
	const result = JSON.parse(Buffer.from(encodedResult, "base64").toString("utf8"));
	assert.equal(result.quoteExact, "(Y/N)");
	assert.equal(result.startOffset, 6);
	assert.equal(result.endOffset, 11);

	const mark = document.querySelector('mark[data-annotation-id="hl-snap"]');
	assert.ok(mark);
	assert.equal(mark.textContent, "Alexander");
});
