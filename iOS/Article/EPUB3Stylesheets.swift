//
//  EPUB3Stylesheets.swift
//  Nectar
//

import Foundation

extension EPUB3Generator {

	// MARK: - Stylesheets

	static let pageStylesCSS = """
	@page {
	  margin-bottom: 5pt;
	  margin-top: 5pt;
	}
	"""

	static let coreCSS = """
	/* Standard Ebooks Core CSS Reset */
	html {
	  font-family: serif;
	}
	body {
	  margin: 0;
	  padding: 0;
	  color: #111;
	  background-color: #fff;
	  text-rendering: optimizeLegibility;
	}
	p {
	  margin: 0;
	  text-align: justify;
	  text-justify: inter-word;
	  hyphens: auto;
	  -webkit-hyphens: auto;
	}
	p + p {
	  text-indent: 1.5em;
	}
	h1, h2, h3, h4, h5, h6 {
	  font-family: sans-serif;
	  font-weight: 600;
	  line-height: 1.25;
	  text-align: center;
	  text-indent: 0;
	  break-after: avoid;
	  page-break-after: avoid;
	}
	h1 + p, h2 + p, h3 + p, h4 + p {
	  text-indent: 0;
	}
	blockquote {
	  margin: 1.25em 2em;
	  font-style: italic;
	}
	hr {
	  border: 0;
	  height: 1px;
	  background: #ccc;
	  margin: 2em auto;
	  width: 40%;
	}
	a {
	  color: inherit;
	  text-decoration: underline;
	}

	@media (prefers-color-scheme: dark) {
	  body {
	    background-color: #121212;
	    color: #e4e4e7;
	  }
	  hr {
	    background: #444;
	  }
	}
	"""

	static let seCSS = """
	/* Standard Ebooks Semantic Layout & Section Patterns */
	.byline {
	  display: block;
	  text-align: center;
	  font-style: italic;
	  margin: 0.5em 0 2em 0;
	}
	.title-header {
	  margin-top: 2em;
	  margin-bottom: 1em;
	}
	.fulltitle {
	  font-size: 1.8em;
	  margin-bottom: 0.25em;
	}
	.message {
	  display: block;
	  text-align: center;
	  margin: 1.5em 0;
	  font-style: italic;
	}
	.tags-dl {
	  margin: 1.5em 0;
	  padding: 0;
	  font-size: 0.9em;
	  line-height: 1.5;
	}
	.tags-dl dt {
	  font-weight: bold;
	  float: left;
	  clear: left;
	  width: 9em;
	  margin-bottom: 0.5em;
	}
	.tags-dl dd {
	  margin-left: 9.5em;
	  margin-bottom: 0.5em;
	}
	.tags-dl dd:after {
	  content: "";
	  display: table;
	  clear: both;
	}
	.stats-block {
	  border-top: 1px solid #ccc;
	  border-bottom: 1px solid #ccc;
	  padding: 0.75em 0;
	  margin: 1.5em 0;
	  font-size: 0.85em;
	  text-align: center;
	  line-height: 1.6;
	}
	.meta-section {
	  margin: 2em 0;
	}
	.meta-section h3 {
	  font-size: 1.1em;
	  text-transform: uppercase;
	  letter-spacing: 0.05em;
	  margin-bottom: 0.5em;
	  color: #555;
	}
	.chapter-header {
	  margin: 2em 0 1.5em 0;
	  text-align: center;
	}
	.chapter-title {
	  font-size: 1.4em;
	  margin: 0.25em 0;
	}
	.endnotes-section {
	  margin-top: 3em;
	  padding-top: 1.5em;
	  border-top: 1px dashed #ccc;
	}
	.chapter-comment-box {
	  margin: 2em 0 1em 0;
	  padding: 0.65em 0.9em;
	  background-color: #f4f4f5;
	  border: 1px solid #e4e4e7;
	  border-radius: 6px;
	  font-family: sans-serif;
	  font-size: 0.9em;
	  text-align: center;
	  text-indent: 0;
	}
	.chapter-comment-box a {
	  font-weight: 600;
	}
	.archive-comment-prompt {
	  margin: 2em 0 1em 0;
	  padding-top: 1em;
	  border-top: 1px solid #ddd;
	  text-align: center;
	  text-indent: 0;
	  font-style: italic;
	}
	#children.children {
	  margin: 1.5em 0;
	  padding: 0.75em 1em;
	  background-color: #f4f4f5;
	  border-radius: 6px;
	  font-size: 0.95em;
	}
	#children.children h3 {
	  text-align: left;
	  font-size: 1em;
	  margin: 0 0 0.5em 0;
	}
	#children.children ul {
	  margin: 0.25em 0 0 1.25em;
	  padding: 0;
	}

	@media (prefers-color-scheme: dark) {
	  .stats-block {
	    border-color: #333;
	  }
	  .tags-dl dt {
	    color: #a1a1aa;
	  }
	  .meta-section h3 {
	    color: #a1a1aa;
	  }
	  .endnotes-section {
	    border-color: #333;
	  }
	  .chapter-comment-box,
	  #children.children {
	    background-color: #1f1f23;
	    border-color: #333;
	  }
	  .archive-comment-prompt {
	    border-top-color: #333;
	  }
	}
	"""

	static let annotationsCSS = """
	/* Nectar Reader Highlights & Notes Styling */
	.annotations-header {
	  margin-top: 2em;
	  margin-bottom: 1.5em;
	}
	.annotation-summary {
	  font-size: 0.9em;
	  text-align: center;
	  color: #71717a;
	  margin-bottom: 2em;
	}
	.annotation-card {
	  margin: 1.5em 0;
	  padding: 1em 1.25em;
	  border-left: 4px solid #f59e0b;
	  background-color: #fbfbfb;
	  border-radius: 0 4px 4px 0;
	}
	.annotation-location {
	  font-size: 0.8em;
	  text-transform: uppercase;
	  letter-spacing: 0.05em;
	  color: #71717a;
	  margin-bottom: 0.5em;
	}
	.annotation-quote {
	  font-style: italic;
	  margin: 0.5em 0;
	  color: #27272a;
	  text-align: left;
	}
	.annotation-note {
	  font-weight: 500;
	  margin: 0.5em 0;
	  color: #18181b;
	  text-align: left;
	}
	.annotation-date {
	  display: block;
	  font-size: 0.75em;
	  color: #a1a1aa;
	  margin-top: 0.5em;
	}

	@media (prefers-color-scheme: dark) {
	  .annotation-card {
	    background-color: #1f1f23;
	  }
	  .annotation-quote {
	    color: #e4e4e7;
	  }
	  .annotation-note {
	    color: #f4f4f5;
	  }
	  .annotation-summary, .annotation-location {
	    color: #a1a1aa;
	  }
	}
	"""
}
