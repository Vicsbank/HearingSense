import Testing
@testable import SummaryPostprocessing

/// Synthetic school announcement, spoken numbers as a recognizer writes them, no punctuation.
let schoolLines = [
    "okay a few announcements before we start",
    "the science quiz is now on Thursday the sixteenth in room two twelve",
    "it starts at nine fifteen so please be on time",
    "lab reports are due Monday by four p.m.",
    "can we email the lab report",
    "no paper copies only and please staple them",
    "the museum trip costs eighteen dollars and the bus leaves at seven forty five sharp",
    "what time do we get back",
    "around three thirty maybe a little later",
    "there is no cafeteria at the museum so bring a packed lunch",
    "Priya is leading the study group on Wednesday in the library",
]

/// Component B: claim-level grounding with local evidence.
@Suite struct ClaimGrounderTests {
    let grounder = ClaimGrounder(lines: schoolLines)

    @Test func aParaphraseWithWrittenNumbersIsSupportedWithItsLines() {
        let result = grounder.ground("The science quiz is on Thursday the 16th in Room 212 at 9:15.")
        #expect(result.verdict == .supported)
        #expect(result.evidenceLines.contains(1))
        #expect(grounder.ground("The museum trip costs $18 and the bus leaves at 7:45.").verdict == .supported)
        #expect(grounder.ground("Lab reports are due Monday by 4 PM.").verdict == .supported)
    }

    @Test func anInventedValueOrNameIsUnsupported() {
        #expect(grounder.ground("The science quiz starts at 10:15.").reason == .inventedValue)
        #expect(grounder.ground("The museum trip costs $20.").reason == .inventedValue)
        #expect(grounder.ground("The study group is led by Marcus on Wednesday.").reason == .inventedName)
        #expect(grounder.ground("The science quiz is on Friday.").verdict == .unsupported)
    }

    @Test func aFlippedNegationIsUnsupported() {
        // "Can we email it?" — "No, paper copies only."
        let emailed = grounder.ground("Lab reports can be emailed.")
        #expect(emailed.verdict == .unsupported)
        #expect(emailed.reason == .deniedQuestion)
        let noPaper = grounder.ground("No paper copies are accepted.")
        #expect(noPaper.verdict == .unsupported)
        #expect(noPaper.reason == .negationFlip)
        // A dropped "no": the museum has no cafeteria.
        #expect(grounder.ground("Lunch is available at the museum cafeteria.").reason == .negationFlip)
        // The faithful versions stay.
        #expect(grounder.ground("Only stapled paper copies are accepted, not email.").verdict != .unsupported)
        #expect(grounder.ground("There is no cafeteria at the museum, so a packed lunch is needed.").verdict == .supported)
    }

    @Test func aHedgedValueMayNotBecomeExact() {
        #expect(grounder.ground("The bus should be back around 3:30.").verdict == .supported)
        let exact = grounder.ground("The bus is back at 3:30 exactly.")
        #expect(exact.verdict == .unsupported)
        #expect(exact.reason == .certaintyAdded)
        let dropped = grounder.ground("The bus is back at 3:30.")
        #expect(dropped.verdict == .uncertain)
        #expect(dropped.reason == .hedgeDropped)
    }

    @Test func anUnstatedMeridiemIsUncertainWithoutRejectingTheClockTime() {
        let grounder = ClaimGrounder(lines: ["the pickup is at five fifteen"])
        let qualified = grounder.ground("The pickup is at 5:15 PM.")
        #expect(qualified.verdict == .uncertain)
        #expect(qualified.reason == .timeQualifierAdded)
        #expect(grounder.ground("The pickup is at 5:15.").verdict == .supported)
        #expect(EnglishNormalizer().areEquivalent("five fifteen", "5:15 PM"))
        // Window 10: the postprocessor no longer keeps the unsaid half of the day flagged; it
        // deletes it (`UnsaidMeridiemRepair`) and keeps the clock time that was said.
        let output = SummaryPostprocessor().process(DraftText(title: "", summary: "The pickup is at 5:15 PM."),
                                                   transcriptLines: ["the pickup is at five fifteen"])
        #expect(output.summary == "The pickup is at 5:15.")
        #expect(output.unverifiedStatements.isEmpty)
        #expect(output.removedCount == 0)
        #expect(output.corrections == [ReasonCode.removedUnsaidMeridiem.rawValue])
        #expect(ClaimGrounder(lines: ["the pickup is at five fifteen p m"]).ground("The pickup is at 5:15 PM.").verdict == .supported)
    }

    @Test func aSentenceJoiningTwoMattersIsNotSupported() {
        let errands = ClaimGrounder(lines: [
            "Maya has a dentist appointment on Tuesday at nine",
            "the soccer game is on Saturday at ten at Riverside field",
            "Leo needs new cleats before the game",
        ])
        let mixed = errands.ground("The soccer game is on Tuesday.")
        #expect(mixed.verdict == .unsupported)
        #expect(mixed.reason == .valueMismatch)
        #expect(errands.ground("The dentist appointment for Maya is on Saturday.").reason == .valueMismatch)
        // Each matter on its own is fine, and so is a true link between two lines.
        #expect(errands.ground("Maya's dentist appointment is on Tuesday at nine.").verdict == .supported)
        #expect(errands.ground("The soccer game is on Saturday at ten at Riverside field.").verdict == .supported)
        #expect(errands.ground("Leo needs new cleats before the Saturday game.").verdict != .unsupported)
    }

    @Test func aPronounInTheTranscriptDoesNotRejectAName() {
        let draft = ClaimGrounder(lines: ["Priya said she would send the final draft", "she will send it by Friday"])
        #expect(draft.ground("The final draft will come from Priya by Friday.").verdict == .supported)
    }

    /// Round 2: the app has no speaker labels and people are often named away from their words,
    /// so an attribution to a name that was said, but not near the words, is uncertain (kept,
    /// listed for a verifier), not removed. A name never said is still removed.
    @Test func wordsAttributedToSomeoneNamedFarAwayAreUncertain() {
        let call = ClaimGrounder(lines: [
            "Maya called this morning about the car",
            "we talked about the weather for a bit",
            "the rain should stop tomorrow",
            "my brother is visiting next month",
            "he wants to see the old harbor",
            "anyway the mechanic looked at it",
            "the repair will cost three hundred dollars",
        ])
        let attributed = call.ground("Later Maya said the repair will cost $300.")
        #expect(attributed.verdict == .uncertain)
        #expect(attributed.reason == .attributionUnclear)
        #expect(call.ground("The repair will cost $300.").verdict == .supported)
        #expect(call.ground("Later Priya said the repair will cost $300.").reason == .inventedName)
    }

    @Test func aParaphraseWithoutSharedWordsIsUncertainNotRemoved() {
        let result = grounder.ground("Pupils were reminded about punctuality.")
        #expect(result.verdict == .uncertain)
    }

    @Test func aClaimOfAbsenceIsUncertain() {
        #expect(grounder.ground("No return time was given.").verdict == .uncertain)
        #expect(grounder.ground("The location of the study group is unclear.").reason == .absenceClaim)
    }

    @Test func missingSpeechIsSupportedByTheMarker() {
        let gap = ClaimGrounder(lines: ["the bus leaves at nine", "[some speech here could not be transcribed]", "bring a coat"])
        #expect(gap.ground("Part of the speech could not be transcribed.").reason == .missingSpeechMarker)
        #expect(ClaimGrounder(lines: ["the bus leaves at nine"]).ground("Part of the speech could not be transcribed.").verdict == .uncertain)
    }
}

/// Window 10: a "not" added to, or dropped from, what one plain utterance says
/// (`ClaimGrounder.hasPolarityConflict`). Only ever flagged (kept, listed as uncertain), never
/// removed: a faithful sentence lost is worse than a doubtful one kept. Not flagged (the other checks
/// decide) for a question or the answer to one, a contrast, an exception, a condition, "no longer",
/// "not only", a hedge, another modal, or a later utterance that says it the statement's way. Where a
/// guard decides between flagged and supported, the test asserts exactly that, with the same words
/// flagged without the guard. Synthetic sentences only.
@Suite struct PolarityAgainstEvidenceTests {
    let kiln = ["the kiln room stays locked on weekends"]
    let notLocked = "The kiln room is not locked on weekends."

    @Test func aNotAddedAgainstOnePlainUtteranceIsFlaggedNotRemoved() {
        let grounder = ClaimGrounder(lines: kiln)
        let flipped = grounder.ground(notLocked)
        #expect(flipped.verdict == .uncertain)
        #expect(flipped.reason == .weakLocalSupport)
        #expect(flipped.evidenceLines == [0])
        let never = grounder.ground("The kiln room is never locked on weekends.")
        #expect(never.verdict == .uncertain)
        #expect(never.reason == .weakLocalSupport)
        // The faithful version is supported.
        #expect(grounder.ground("The kiln room stays locked on weekends.").verdict == .supported)
        // "Locked" also said of something else: the same.
        let closet = ClaimGrounder(lines: kiln + ["the supply closet is locked too"])
        #expect(closet.ground(notLocked).verdict == .uncertain)
    }

    @Test func thePostprocessorKeepsItListedWithCodesOnly() {
        let output = SummaryPostprocessor().process(DraftText(title: "", summary: notLocked), transcriptLines: kiln)
        #expect(output.summaryStatements == [notLocked])
        #expect(output.uncertainStatements == [notLocked])
        #expect(output.removedCount == 0)
        // No negation_flip, and no other correction.
        #expect(output.corrections.isEmpty)
        #expect(output.reports.map(\.reason) == [ReasonCode.weakLocalSupport.rawValue])
        // Reports and corrections hold codes, never a word of the conversation.
        let codes = Set(ReasonCode.allCases.map(\.rawValue))
        #expect(output.reports.allSatisfy { codes.contains($0.reason) })
        for code in output.corrections + output.reports.map(\.reason) {
            #expect(!code.contains("kiln") && !code.contains("lock") && !code.contains("weekend"))
        }
    }

    /// The adversarial review: an exception in other words, which the check does not read, makes the
    /// "not" faithful. Kept and listed.
    @Test func anExceptionInOtherWordsIsKept() {
        let bus = ["everyone other than the seniors takes the bus"]
        let statement = "The seniors do not take the bus."
        #expect(ClaimGrounder(lines: bus).ground(statement).verdict == .uncertain)
        let output = SummaryPostprocessor().process(DraftText(title: "", summary: statement), transcriptLines: bus)
        #expect(output.summaryStatements == [statement])
        #expect(output.removedCount == 0)
        #expect(!output.corrections.contains(ReasonCode.negationFlip.rawValue))
    }

    /// The adversarial review: a short reply right after the utterance disputes it. Kept and listed.
    @Test func aDisputingReplyAfterTheUtteranceKeepsTheStatement() {
        for reply in ["incorrect", "I disagree"] {
            let result = ClaimGrounder(lines: kiln + [reply]).ground(notLocked)
            #expect(result.verdict == .uncertain, "\(reply)")
        }
    }

    /// The adversarial review: a later change of state in other words, and "now" in the statement.
    /// Kept and listed.
    @Test func aLaterChangeInOtherWordsKeepsTheStatement() {
        let changed = ClaimGrounder(lines: kiln + ["since the new caretaker started the kiln stays open on saturdays and sundays"])
        #expect(changed.ground("The kiln room is not locked on weekends now.").verdict == .uncertain)
    }

    @Test func aNotDroppedIsFlaggedWhenTheWordIsAlsoSaidOfSomethingElse() {
        // Every mention denies it: the dropped-"not" check removes it, as before.
        let denied = ClaimGrounder(lines: ["the kiln room is not locked on weekends"])
        #expect(denied.ground("The kiln room is locked on weekends.").reason == .negationFlip)
        // "Locked" is also said of the closet, so that check lets it pass: now it is kept and listed.
        let mirror = ClaimGrounder(lines: ["the kiln room is not locked on weekends", "the supply closet is locked"])
        #expect(mirror.ground("The kiln room is locked on weekends.").verdict == .uncertain)
        #expect(mirror.ground("The supply closet is locked.").verdict == .supported)
    }

    @Test func aQuestionOrItsAnswerIsNotRemoved() {
        let asked = ClaimGrounder(lines: ["is the kiln room locked on weekends", "no it is open"])
        #expect(asked.ground(notLocked).verdict != .unsupported)
        // Said without a question mark and answered "no": kept and listed.
        let answered = ClaimGrounder(lines: ["the kiln room stays locked on weekends right", "no"])
        #expect(answered.ground(notLocked).verdict == .uncertain)
    }

    /// The utterance right after a question answers it and may say only part of it: not flagged (here
    /// the "not" is faithful). The same answer without the question is flagged.
    @Test func anAnswerAfterAQuestionIsNotFlagged() {
        let answer = "the kiln room is locked on weekdays, on weekends it's open"
        #expect(ClaimGrounder(lines: ["which days is the kiln room locked", answer]).ground(notLocked).verdict == .supported)
        #expect(ClaimGrounder(lines: [answer]).ground(notLocked).verdict == .uncertain)
    }

    /// A contrast in the utterance: not flagged (here the "not" is faithful); without it, flagged. A
    /// contrast in another utterance changes nothing: kept and listed. Split over two utterances, the
    /// one with "locked" lacks "weekends": not flagged.
    @Test func aContrastInTheUtteranceIsNotFlagged() {
        let sign = "the sign says the kiln room is locked on weekends"
        #expect(ClaimGrounder(lines: [sign + " but it is open"]).ground(notLocked).verdict == .supported)
        #expect(ClaimGrounder(lines: [sign]).ground(notLocked).verdict == .uncertain)
        #expect(ClaimGrounder(lines: kiln + ["but the studio is open on weekends"]).ground(notLocked).verdict == .uncertain)
        let split = ClaimGrounder(lines: ["the kiln room stays locked on weekdays", "on weekends it is open"])
        #expect(split.ground(notLocked).verdict == .supported)
    }

    /// An exception or a condition in the utterance: not flagged, the other checks decide (they find
    /// every word). The same words without it are flagged.
    @Test func anExceptionOrAConditionIsNotFlagged() {
        #expect(ClaimGrounder(lines: ["the kiln room stays locked except on weekends"]).ground(notLocked).verdict == .supported)
        #expect(ClaimGrounder(lines: ["the kiln room stays locked on weekends if the kiln is firing"]).ground(notLocked).verdict == .supported)
        #expect(ClaimGrounder(lines: ["the kiln room is locked on weekends once the term ends"]).ground(notLocked).verdict == .supported)
        #expect(ClaimGrounder(lines: kiln).ground(notLocked).verdict == .uncertain)
    }

    @Test func noLongerIsAChangeNotAnAddedNot() {
        #expect(ClaimGrounder(lines: kiln).ground("The kiln room is no longer locked on weekends.").verdict != .unsupported)
    }

    @Test func notOnlyAddsNoNot() {
        #expect(ClaimGrounder(lines: kiln).ground("The kiln room is locked not only on weekends.").verdict != .unsupported)
    }

    @Test func aLaterCorrectionKeepsTheStatement() {
        // Changed later in other words: kept, listed.
        let reopened = ClaimGrounder(lines: kiln + ["actually wait it is open on weekends now"])
        #expect(reopened.ground(notLocked).verdict == .uncertain)
        // Denied later in so many words: the statement follows the last word, not even flagged.
        let unlocked = ClaimGrounder(lines: kiln + ["no it's not locked on weekends anymore"])
        #expect(unlocked.ground(notLocked).verdict == .supported)
    }

    @Test func aHedgedUtteranceIsNotContradicted() {
        let hedged = ClaimGrounder(lines: ["I think the kiln room stays locked on weekends"])
        #expect(hedged.ground(notLocked).verdict != .unsupported)
    }

    @Test func onlyTheSameModalIsFlagged() {
        let future = ClaimGrounder(lines: ["the kiln room will stay locked on weekends"])
        // What will be says nothing of what is now.
        #expect(future.ground(notLocked).verdict != .unsupported)
        let flipped = future.ground("The kiln room will not be locked on weekends.")
        #expect(flipped.verdict == .uncertain)
        #expect(flipped.reason == .weakLocalSupport)
    }
}
