// Coverage for main.js applyVersalCaps: apparatus containers including
// .ao3ChapterFetchNotice and .preface/.summary must never receive a versalCap span.

const { test } = require("node:test");
const assert = require("node:assert/strict");
const { loadMain } = require("./setup");

test("applyVersalCaps skips .ao3ChapterFetchNotice and .summary.module on AO3 stubs", () => {
	const html = '<div id="bodyContainer" class="articleBody" data-versal-target>'
		+ '<div id="ao3SyntheticPreface"><dl class="tags"><dt>Rating:</dt><dd>General</dd></dl></div>'
		+ '<div id="workskin"><div class="preface group">'
		+ '<h2 class="title heading">Stub Work</h2>'
		+ '<div class="summary module"><h3 class="heading">Summary:</h3>'
		+ '<blockquote class="userstuff"><p>Summary sentence one. Summary sentence two.</p></blockquote></div>'
		+ '</div></div>'
		+ '<div class="ao3ChapterFetchNotice"><p>Showing feed summary stub. Full work text has not been fetched yet.</p></div>'
		+ '</div>';
	const { applyVersalCaps, document } = loadMain(html);
	applyVersalCaps();
	assert.equal(document.querySelectorAll(".versalCap").length, 0);
});

test("applyVersalCaps skips top update-failure notice on cached work and targets chapter prose", () => {
	const html = '<div id="bodyContainer" class="articleBody" data-versal-target>'
		+ '<div class="ao3ChapterFetchNotice"><p>Update check failed: HTTP 503.</p></div>'
		+ '<div id="ao3Preface"><dl class="tags"><dt>Rating:</dt><dd>General</dd></dl></div>'
		+ '<div id="workskin"><div class="preface group">'
		+ '<div class="summary module"><blockquote class="userstuff"><p>Summary line.</p></blockquote></div>'
		+ '</div><div id="chapters" role="article"><p>Opening prose sentence. Second sentence.</p></div></div>'
		+ '</div>';
	const { applyVersalCaps, document } = loadMain(html);
	applyVersalCaps();
	const caps = document.querySelectorAll(".versalCap");
	assert.equal(caps.length, 1);
	assert.equal(caps[0].textContent, "Opening prose sentence. ");
	assert.equal(document.querySelectorAll(".ao3ChapterFetchNotice .versalCap").length, 0);
});
