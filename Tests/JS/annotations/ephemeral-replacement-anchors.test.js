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
