"use strict";

const { describe, it } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { JSDOM } = require("jsdom");

const MAIN_JS_PATH = path.resolve(__dirname, "../../../Shared/Article Rendering/main.js");
const MAIN_JS = fs.readFileSync(MAIN_JS_PATH, "utf8");

function loadMainInDOM(bodyHTML) {
	const dom = new JSDOM(`<!doctype html><html><body>${bodyHTML}</body></html>`, {
		runScripts: "outside-only",
		url: "https://archiveofourown.org/works/12345"
	});
	dom.window.eval(MAIN_JS);
	return dom.window.document;
}

describe("injectAO3ChapterCommentLinks", () => {
	it("injects ao3ChapterCommentBox with nectarButton and ao3ChapterCommentButton when enabled", () => {
		const doc = loadMainInDOM(`
			<span id="nectarState" hidden data-chapter-comment-links="true"></span>
			<div id="workskin">
				<div class="chapter" id="chapter-1">
					<div class="chapter preface group"><h3 class="title"><a href="/works/12345/chapters/101">Chapter 1</a></h3></div>
					<div class="userstuff"><p>Body 1</p></div>
				</div>
				<div class="chapter" id="chapter-2">
					<div class="chapter preface group"><h3 class="title"><a href="https://archiveofourown.org/works/12345/chapters/102#workskin">Chapter 2</a></h3></div>
					<div class="userstuff"><p>Body 2</p></div>
				</div>
			</div>
		`);

		doc.defaultView.injectAO3ChapterCommentLinks();

		const boxes = doc.querySelectorAll(".ao3ChapterCommentBox");
		assert.equal(boxes.length, 2);

		const firstLink = boxes[0].querySelector("a");
		assert.ok(firstLink);
		assert.equal(firstLink.className, "nectarButton ao3ChapterCommentButton");
		assert.equal(firstLink.getAttribute("href"), "https://archiveofourown.org/works/12345/chapters/101#comments");
		assert.equal(firstLink.textContent, "Leave a comment on Chapter 1");

		const secondLink = boxes[1].querySelector("a");
		assert.ok(secondLink);
		assert.equal(secondLink.className, "nectarButton ao3ChapterCommentButton");
		assert.equal(secondLink.getAttribute("href"), "https://archiveofourown.org/works/12345/chapters/102#comments");
		assert.equal(secondLink.textContent, "Leave a comment on Chapter 2");
	});

	it("does not inject comment boxes when data-chapter-comment-links is absent", () => {
		const doc = loadMainInDOM(`
			<span id="nectarState" hidden></span>
			<div id="workskin">
				<div class="chapter" id="chapter-1">
					<div class="chapter preface group"><h3 class="title"><a href="/works/12345/chapters/101">Chapter 1</a></h3></div>
				</div>
			</div>
		`);

		doc.defaultView.injectAO3ChapterCommentLinks();
		assert.equal(doc.querySelectorAll(".ao3ChapterCommentBox").length, 0);
	});
});
