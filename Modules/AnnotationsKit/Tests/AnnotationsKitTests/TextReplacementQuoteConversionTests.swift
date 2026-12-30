//
//  TextReplacementQuoteConversionTests.swift
//  ArticlesTests
//
//  Category 2's own dedicated test corpus, per the plan's "Docs and
//  tests" list: "balanced-pair detection correctly converts genuine
//  dialogue spans and correctly leaves contractions/possessives
//  untouched -- needs its own dedicated test corpus of tricky cases
//  (nested quotes, a contraction immediately adjacent to a real quote
//  boundary, an unpaired `'` with no matching close)."
//

import Foundation
import Testing

@testable import AnnotationsKit

@Suite struct TextReplacementQuoteConversionTests {

	@Test func convertsSimpleDialogueSpan() {
		let text = "She said 'hello there' and smiled."
		let matches = TextReplacementQuoteConversion.findMatches(in: text)

		#expect(matches.count == 1)
		#expect(matches[0].originalText == "'hello there'")
		#expect(matches[0].replacementText == "\"hello there\"")
	}

	@Test func leavesLoneContractionUntouched() {
		let text = "I don't think that's going to work."
		let matches = TextReplacementQuoteConversion.findMatches(in: text)

		#expect(matches.isEmpty)
	}

	@Test func leavesLonePossessiveUntouched() {
		let text = "Sarah's coat was on the chair."
		let matches = TextReplacementQuoteConversion.findMatches(in: text)

		#expect(matches.isEmpty)
	}

	/// The plan's own named tricky case: a contraction sitting inside a
	/// real dialogue span, immediately adjacent to the span's own
	/// closing boundary reasoning shouldn't misfire on. The contraction
	/// apostrophe is followed by a letter (not whitespace/punctuation),
	/// so it's never treated as a closing-candidate; only the genuine
	/// trailing `'` after "happy" is.
	@Test func convertsDialogueContainingAnInternalContraction() {
		let text = "'She's happy' said Tom."
		let matches = TextReplacementQuoteConversion.findMatches(in: text)

		#expect(matches.count == 1)
		#expect(matches[0].originalText == "'She's happy'")
		#expect(matches[0].replacementText == "\"She's happy\"")
	}

	/// A contraction immediately adjacent to a real quote boundary --
	/// the closing quote of one span sits right next to an unrelated
	/// contraction in the surrounding prose, and the two must not be
	/// confused for each other.
	@Test func leavesAdjacentContractionAloneNextToARealClosingQuote() {
		let text = "'Go home,' she said, 'it's late.'"
		let matches = TextReplacementQuoteConversion.findMatches(in: text)

		#expect(matches.count == 2)
		#expect(matches[0].originalText == "'Go home,'")
		#expect(matches[1].originalText == "'it's late.'")
		#expect(matches[1].replacementText == "\"it's late.\"")
	}

	@Test func leavesUnpairedOpeningQuoteUntouched() {
		let text = "She started, 'but never finished the thought."
		let matches = TextReplacementQuoteConversion.findMatches(in: text)

		#expect(matches.isEmpty)
	}

	/// Nested quotes: a quote-within-a-quote, conventionally rendered
	/// with double marks inside a single-quote dialogue span in British
	/// typesetting. Only the outer `'...'` pair is a candidate; the
	/// literal `"..."` content inside it is left untouched as content,
	/// never treated as a boundary.
	@Test func convertsOuterSpanOfANestedQuoteLeavingInnerDoubleQuotesIntact() {
		let text = "'She said \"hello\" to me' Tom recalled."
		let matches = TextReplacementQuoteConversion.findMatches(in: text)

		#expect(matches.count == 1)
		#expect(matches[0].originalText == "'She said \"hello\" to me'")
		#expect(matches[0].replacementText == "\"She said \"hello\" to me\"")
	}

	@Test func rejectsSingleWordSpanWithNoWhitespaceAsImplausibleDialogue() {
		let text = "The word 'yes' was all he said."
		let matches = TextReplacementQuoteConversion.findMatches(in: text)

		#expect(matches.isEmpty)
	}

	@Test func handlesMultipleDialogueSpansInOneParagraph() {
		let text = "'Come here,' she said. 'I need to tell you something.'"
		let matches = TextReplacementQuoteConversion.findMatches(in: text)

		#expect(matches.count == 2)
		#expect(matches[0].originalText == "'Come here,'")
		#expect(matches[1].originalText == "'I need to tell you something.'")
	}

	@Test func returnsNoMatchesForEmptyText() {
		#expect(TextReplacementQuoteConversion.findMatches(in: "").isEmpty)
	}

	@Test func returnsNoMatchesForTextWithNoApostrophes() {
		let text = "Plain prose with no quotes at all."
		#expect(TextReplacementQuoteConversion.findMatches(in: text).isEmpty)
	}

	@Test func dialogueOpeningAtStartOfTextIsRecognized() {
		let text = "'Wait for me,' he called out."
		let matches = TextReplacementQuoteConversion.findMatches(in: text)

		#expect(matches.count == 1)
		#expect(matches[0].startOffset == 0)
	}

	// MARK: - Leading elisions (Part 6)

	@Test func leavesLeadingElisionCauseUntouched() {
		let text = "I stayed 'cause I said so."
		#expect(TextReplacementQuoteConversion.findMatches(in: text).isEmpty)
	}

	@Test func leavesLeadingElisionTilUntouched() {
		let text = "Wait 'til tomorrow."
		#expect(TextReplacementQuoteConversion.findMatches(in: text).isEmpty)
	}

	@Test func leavesLeadingElisionEmUntouched() {
		let text = "Bring 'em on."
		#expect(TextReplacementQuoteConversion.findMatches(in: text).isEmpty)
	}

	@Test func leavesLeadingElisionTwasUntouched() {
		let text = "'Twas the night before Christmas."
		#expect(TextReplacementQuoteConversion.findMatches(in: text).isEmpty)
	}

	@Test func leavesLeadingElisionTisUntouched() {
		let text = "'Tis a shame, truly."
		#expect(TextReplacementQuoteConversion.findMatches(in: text).isEmpty)
	}

	@Test func leavesLeadingElisionNUntouched() {
		let text = "Fish 'n' chips for dinner."
		#expect(TextReplacementQuoteConversion.findMatches(in: text).isEmpty)
	}

	@Test func leavesLeadingElisionRoundUntouched() {
		let text = "They gathered 'round midnight."
		#expect(TextReplacementQuoteConversion.findMatches(in: text).isEmpty)
	}

	@Test func leavesLeadingElisionBoutUntouched() {
		let text = "Talk to me 'bout time."
		#expect(TextReplacementQuoteConversion.findMatches(in: text).isEmpty)
	}

	@Test func leavesLeadingElisionFraidUntouched() {
		let text = "I'm 'fraid not."
		#expect(TextReplacementQuoteConversion.findMatches(in: text).isEmpty)
	}

	@Test func leavesLeadingElisionCourseUntouched() {
		let text = "Of 'course, she agreed."
		#expect(TextReplacementQuoteConversion.findMatches(in: text).isEmpty)
	}

	@Test func leavesLeadingElisionKayUntouched() {
		let text = "'Kay then, let's go."
		#expect(TextReplacementQuoteConversion.findMatches(in: text).isEmpty)
	}

	@Test func leavesDecadeElisionUntouched() {
		let text = "It happened back in the '80s."
		#expect(TextReplacementQuoteConversion.findMatches(in: text).isEmpty)
	}

	/// The elision check must not swallow genuine dialogue whose opening
	/// word happens to share no overlap with the exception list -- a
	/// sanity check that the new check is scoped to the fixed word list,
	/// not accidentally broadened to reject dialogue generally.
	@Test func stillConvertsGenuineDialogueAfterElisionCheckIsAdded() {
		let text = "She said 'hello there' and smiled."
		let matches = TextReplacementQuoteConversion.findMatches(in: text)

		#expect(matches.count == 1)
		#expect(matches[0].originalText == "'hello there'")
		#expect(matches[0].replacementText == "\"hello there\"")
	}

	// MARK: - Bounded closing search (Part 7)

	/// The named scenario Part 7 exists to fix: a genuinely missing
	/// closing `'` in one paragraph must not pair with an unrelated `'`
	/// far away in a later paragraph, silently converting everything in
	/// between. With the paragraph-boundary cap, the unclosed opening in
	/// the first paragraph is left untouched; the second paragraph's own
	/// well-formed pair still converts normally.
	@Test func doesNotPairAnUnclosedOpeningWithAFarAwayClosingQuoteAcrossAParagraphBreak() {
		let text = "She began, 'but never finished the thought.\n\nLater, 'this is fine,' he said."
		let matches = TextReplacementQuoteConversion.findMatches(in: text)

		#expect(matches.count == 1)
		#expect(matches[0].originalText == "'this is fine,'")
	}

	/// Same shape as the elision-check sanity test above: adding a bound
	/// must not break the common, well-formed, same-paragraph case.
	@Test func stillConvertsGenuineDialogueWithinTheSameParagraph() {
		let text = "'Come here,' she said. 'I need to tell you something.'"
		let matches = TextReplacementQuoteConversion.findMatches(in: text)

		#expect(matches.count == 2)
	}

	/// A closing quote that exists but sits beyond maxClosingSearchDistance
	/// (with no paragraph break in between) is still out of reach --
	/// the character-count cap applies even within a single very long
	/// paragraph, not only across paragraph breaks.
	@Test func doesNotPairAnOpeningWithAClosingQuoteBeyondTheMaxSearchDistance() {
		let filler = String(repeating: "word ", count: 200) // 1000 code units of filler, well past the 500-unit cap
		let text = "'Unclosed at the start, \(filler)and closed too late,' she said."
		let matches = TextReplacementQuoteConversion.findMatches(in: text)

		#expect(matches.isEmpty)
	}

	// MARK: - Curly single-to-double and bidirectional normalization

	@Test func originalStyleReturnsNoMatches() {
		let text = "She said 'hello there' and \"goodbye now.\""
		#expect(TextReplacementQuoteConversion.findMatches(in: text, style: .original).isEmpty)
	}

	@Test func convertsCurlySingleQuotesToCurlyDoubleQuotesPreservingContractions() {
		let text = "\u{2018}Don\u{2019}t forget your coat,\u{2019} she said."
		let matches = TextReplacementQuoteConversion.findMatches(in: text, style: .double)

		#expect(matches.count == 1)
		#expect(matches[0].originalText == "\u{2018}Don\u{2019}t forget your coat,\u{2019}")
		#expect(matches[0].replacementText == "\u{201C}Don\u{2019}t forget your coat,\u{201D}")
	}

	@Test func convertsCurlyDoubleQuotesToCurlySingleQuotes() {
		let text = "\u{201C}No.\u{201D} She shook her head. \u{201C}Not tonight.\u{201D}"
		let matches = TextReplacementQuoteConversion.findMatches(in: text, style: .single)

		#expect(matches.count == 2)
		#expect(matches[0].replacementText == "\u{2018}No.\u{2019}")
		#expect(matches[1].replacementText == "\u{2018}Not tonight.\u{2019}")
	}

	@Test func convertsStraightDoubleQuotesToStraightSingleQuotesAndSwapsNestedQuotes() {
		let text = "He said, \"She told me 'wait here' before leaving.\""
		let matches = TextReplacementQuoteConversion.findMatches(in: text, style: .single)

		#expect(matches.count == 1)
		#expect(matches[0].replacementText == "'She told me \"wait here\" before leaving.'")
	}

	@Test func convertsCurlyDoubleQuotesWithNestedCurlySingleQuotesAndContraction() {
		let text = "\u{201C}He said \u{2018}don\u{2019}t move\u{2019} to us.\u{201D}"
		let matches = TextReplacementQuoteConversion.findMatches(in: text, style: .single)

		#expect(matches.count == 1)
		#expect(matches[0].replacementText == "\u{2018}He said \u{201C}don\u{2019}t move\u{201D} to us.\u{2019}")
	}

	@Test func leavesUnpairedInchMarksUntouchedInSingleQuoteMode() {
		let text = "The board measured 5\" across and 2\" thick."
		let matches = TextReplacementQuoteConversion.findMatches(in: text, style: .single)

		#expect(matches.isEmpty)
	}
}
