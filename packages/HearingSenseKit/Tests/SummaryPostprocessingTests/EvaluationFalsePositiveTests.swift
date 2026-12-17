import Testing
@testable import SummaryPostprocessing

/// Window 10 (2026-12-16): true statements of the Apple-model recap evaluation that the checks
/// removed or flagged, and the hallucinations next to them that must still go. The transcripts of
/// the first three suites are the synthetic dev-split scenes c01-c03 of
/// `SemanticEvaluation/Resources/conversations.txt` (written for the project; the dev split is the
/// one that may be tuned on); the statements are the shapes the model wrote. Every counter-example
/// is a synthetic sentence written for these tests. No real conversation is used.

/// c01: a study group plans a meeting.
private let studyGroup = [
    "So for the chemistry project, are we still meeting on Thursday?",
    "No, Thursday doesn't work, the library closes at five that day.",
    "What about Saturday morning then, around ten?",
    "Saturday at ten works for me, but not at the library, it's closed on weekends.",
    "We could use the study room in the science building, room 204.",
    "Okay, room 204, Saturday at ten. Who is bringing the lab data?",
    "I have the data on my laptop, but the graphs are not finished.",
    "Then please finish the graphs by Friday night so we can write the report on Saturday.",
]

/// c02: a pharmacist explains a medicine.
private let pharmacy = [
    "Here is your prescription. Take one tablet twice a day with food.",
    "Twice a day, so morning and evening?",
    "Yes, and do not take it together with grapefruit juice.",
    "How long do I need to take it?",
    "For ten days. Finish all of them even if you feel better after three days.",
]

/// c03: a school trip with missing speech and a correction.
private let schoolTrip = [
    "The bus to the museum leaves at nine fifteen from the main entrance.",
    "Bring a packed lunch, there is no cafeteria at the museum.",
    "[some speech here could not be transcribed]",
    "Sorry, correction, the bus leaves at nine thirty, not nine fifteen.",
    "And we will be back at school by three.",
    "Permission slips have to be signed by tomorrow.",
]

@Suite struct GroundingFalsePositiveTests {
    // MARK: Negation (c02)

    @Test func aDenialSaidWithEveryWordIsKeptNextToAQuestionThatNeedsTheVerb() {
        // "How long do I need to take it?" needs taking it at all; the denial is about grapefruit juice.
        let result = ClaimGrounder(lines: pharmacy).ground("do not take with grapefruit juice")
        #expect(result.verdict != .unsupported)
        #expect(result.reason != .negationFlip)
    }

    @Test func aDenialOfWhatWasRequiredIsStillAFlip() {
        let food = ClaimGrounder(lines: ["Here is your prescription.", "You must take it with food every morning."])
        #expect(food.ground("Do not take it with food.").reason == .negationFlip)
        // A denial of the same verb about another matter does not cover it.
        let mixed = ClaimGrounder(lines: ["Yes, and do not take it together with grapefruit juice.", "You must take it with food."])
        #expect(mixed.ground("Do not take it with food.").reason == .negationFlip)
    }

    // MARK: A correction said in one utterance (c03)

    @Test func theCorrectedValueOfAnEarlierUtteranceIsKept() {
        let grounder = ClaimGrounder(lines: schoolTrip)
        let statement = "The bus to the museum leaves at nine thirty from the main entrance, not nine fifteen, and a packed lunch must "
            + "be brought because there is no cafeteria at the museum."
        let result = grounder.ground(statement)
        #expect(result.verdict != .unsupported)
        #expect(result.reason != .valueMismatch)
        #expect(grounder.ground("The bus to the museum leaves at nine thirty from the main entrance.").verdict != .unsupported)
    }

    @Test func theValueCorrectedAwayOrAnotherMattersValueIsStillRemoved() {
        // The old value given as current.
        let trip = ClaimGrounder(lines: schoolTrip)
        #expect(trip.ground("The bus to the museum leaves at nine fifteen from the main entrance.").reason == .supersededValue)
        // The correction is about the shop, not the bus: the bus never left at nine thirty.
        let shop = ClaimGrounder(lines: ["The bus to the museum leaves at nine fifteen from the main entrance.",
                                         "Sorry, correction, the museum shop opens at nine thirty, not nine fifteen."])
        #expect(shop.ground("The bus to the museum leaves at nine thirty from the main entrance.").reason == .valueMismatch)
    }

    // MARK: A statement before an open question (c01)

    @Test func whatAnUtteranceStatesBeforeAnOpenQuestionIsNoQuestion() {
        let result = ClaimGrounder(lines: studyGroup).ground("The meeting is now on Saturday at ten in room 204.")
        #expect(result.verdict != .unsupported)
        #expect(result.reason != .questionOnly)
    }

    @Test func aStatementAskedAboutWithAYesNoQuestionStaysOpen() {
        var lines = studyGroup
        lines[5] = "Okay, room 204, Saturday at ten. Is that okay?"
        let result = ClaimGrounder(lines: lines).ground("The meeting is now on Saturday at ten in room 204.")
        #expect(result.verdict == .uncertain)
        #expect(result.reason == .questionOnly)
    }
}

@Suite struct RelayedWeTests {
    private let trip = SpeakerAttributionGuard(participantNames: [], transcriptLines: schoolTrip)

    @Test func aWeThatPassesOnOneSpokenSentenceIsNoReference() {
        #expect(trip.reference(in: "We will be back at school by three, and permission slips have to be signed by tomorrow.") == nil)
        #expect(trip.reference(in: "We'll be back at school by three.") == nil)
        let bus = SpeakerAttributionGuard(participantNames: [], transcriptLines: ["Our bus leaves at nine thirty."])
        #expect(bus.reference(in: "Our bus leaves at nine thirty.") == nil)
    }

    @Test func aWeThatChangesWhatWasSaidStaysAReference() {
        // A "not" or a modal of its own, another place or value, or a word nobody said with "we".
        #expect(trip.reference(in: "We will not be back at school by three.") == .firstOrSecondPerson)
        #expect(trip.reference(in: "We might be back at school by three.") == .firstOrSecondPerson)
        #expect(trip.reference(in: "We will be back at the museum by three.") == .firstOrSecondPerson)
        #expect(trip.reference(in: "We will be back at school by four.") == .firstOrSecondPerson)
        let bus = SpeakerAttributionGuard(participantNames: [], transcriptLines: ["Our bus leaves at nine thirty."])
        #expect(bus.reference(in: "Your bus leaves at nine thirty.") == .firstOrSecondPerson)
        // A hedge of the spoken sentence has to stay.
        let maybe = SpeakerAttributionGuard(participantNames: [], transcriptLines: ["Maybe we will be back at school by three."])
        #expect(maybe.reference(in: "We will be back at school by three.") == .firstOrSecondPerson)
    }

    @Test func aWeNobodySaidOrMadeOfTwoSentencesStaysAReference() {
        let invented = SpeakerAttributionGuard(participantNames: [], transcriptLines: ["The class will be back at school by three."])
        #expect(invented.reference(in: "We will be back at school by three.") == .firstOrSecondPerson)
        let merged = SpeakerAttributionGuard(participantNames: [], transcriptLines: ["We will be back by three.", "Lunch is at school today."])
        #expect(merged.reference(in: "We will be back at school by three.") == .firstOrSecondPerson)
        let asked = SpeakerAttributionGuard(participantNames: [], transcriptLines: ["Will we be back at school by three?"])
        #expect(asked.reference(in: "We will be back at school by three.") == .firstOrSecondPerson)
    }

    @Test func iYouAndUsAreNeverPassedOn() {
        let said = SpeakerAttributionGuard(participantNames: [], transcriptLines: ["I will be back at school by three.",
                                                                                  "The coach will meet us at the gym at noon."])
        #expect(said.reference(in: "I will be back at school by three.") == .firstOrSecondPerson)
        #expect(said.reference(in: "The coach will meet us at the gym at noon.") == .firstOrSecondPerson)
        #expect(said.reference(in: "") == nil)
    }
}

@Suite struct SpeakerPartTests {
    private let group = SpeakerAttributionGuard(participantNames: [], transcriptLines: studyGroup)
    private let dataPoint = "The person with the lab data has it on a laptop but the graphs are not finished."

    @Test func thePartsWithoutThePersonStandInItsPlace() {
        #expect(group.withoutReferringParts(dataPoint) == "The graphs are not finished.")
        let summary = "The meeting is on Saturday at ten in room 204 because the library is closed on weekends; the graphs must be "
            + "finished by Friday night so the report can be written on Saturday; the person with the lab data has it on a laptop but "
            + "the graphs are not finished."
        #expect(group.withoutReferringParts(summary)
            == "The meeting is on Saturday at ten in room 204 because the library is closed on weekends; the graphs must be "
            + "finished by Friday night so the report can be written on Saturday; the graphs are not finished.")
    }

    @Test func nothingIsKeptThatCouldDependOnThePartThatWent() {
        let bakery = SpeakerAttributionGuard(participantNames: ["bram"], transcriptLines: ["the bakery closes at six", "the cake is ready"])
        // One clause that names a participant: nothing to keep.
        #expect(bakery.withoutReferringParts("Bram will pick up the cake on Friday at noon.") == nil)
        // What is left points back ("it", "she") or is no clause.
        #expect(bakery.withoutReferringParts("Bram will call the bakery tonight; it closes at six.") == nil)
        #expect(bakery.withoutReferringParts("Bram will call the bakery tonight, and she will bring the cake on Friday.") == nil)
        #expect(bakery.withoutReferringParts("Bram's order; the cake, the candles and the deposit.") == nil)
        // A hedge in the part that goes could make the rest uncertain.
        #expect(bakery.withoutReferringParts("The speaker is not sure, but the cake is ready on Friday.") == nil)
        // A statement without a reference, and an empty one, are not this function's.
        #expect(bakery.withoutReferringParts("The cake is ready on Friday.") == nil)
        #expect(bakery.withoutReferringParts("") == nil)
    }
}

@Suite struct EvaluationPostprocessingTests {
    private let processor = SummaryPostprocessor()

    @Test func aSummaryThatSaidWhoKeepsItsOtherParts() {
        let summary = "The meeting is on Saturday at ten in room 204 because the library is closed on weekends; the graphs must be "
            + "finished by Friday night so the report can be written on Saturday; the person with the lab data has it on a laptop but "
            + "the graphs are not finished."
        let output = processor.process(DraftText(title: "", summary: summary), transcriptLines: studyGroup, participants: [])
        #expect(output.summaryStatements == ["The meeting is on Saturday at ten in room 204 because the library is closed on weekends; "
                + "the graphs must be finished by Friday night so the report can be written on Saturday; the graphs are not finished."])
        #expect(output.corrections.contains(ReasonCode.removedSpeakerPart.rawValue))
        #expect(!output.corrections.contains(ReasonCode.unverifiableSpeaker.rawValue))
        #expect(output.speakerRemovedCount == 0)
        #expect(!output.summary.contains("person"))
        // Still offered for restating: a restatement that passes would keep the laptop too.
        #expect(output.speakerNeedingRestatement.map(\.statement) == [summary])
    }

    @Test func keyPointsThatSaidWhoOrStatedBeforeAQuestionAreKept() {
        let dataPoint = "The person with the lab data has it on a laptop but the graphs are not finished."
        let meetingPoint = "The meeting is now on Saturday at ten in room 204."
        let draft = DraftText(title: "", summary: "The graphs must be finished by Friday night so the report can be written on Saturday.",
                              keyPoints: [dataPoint, meetingPoint])
        let output = processor.process(draft, transcriptLines: studyGroup, participants: [])
        #expect(output.keyPoints == ["The graphs are not finished.", meetingPoint])
        #expect(output.corrections.contains(ReasonCode.removedSpeakerPart.rawValue))
        #expect(output.reports.first { $0.text == meetingPoint }?.reason != ReasonCode.questionOnly.rawValue)
        // The stand-in in a restatement is still refused; the parts without the person stay.
        let restated = processor.process(draft, transcriptLines: studyGroup,
                                         restatements: [dataPoint: "Someone with the lab data has it on a laptop, but the graphs are not finished."],
                                         participants: [])
        #expect(restated.keyPoints.first == "The graphs are not finished.")
        #expect(!restated.keyPoints.joined(separator: " ").lowercased().contains("someone"))
    }

    @Test func whatIsLeftIsCheckedForCopiesLikeAnyStatement() {
        let lines = ["The lab data is on a laptop.", "The graphs are not finished."]
        let output = processor.process(DraftText(title: "", summary: "",
                                                 keyPoints: ["The person with the lab data has it on a laptop, but the graphs are not finished."]),
                                       transcriptLines: lines, participants: [])
        #expect(output.keyPoints == ["The graphs are not finished."])
        #expect(output.reports.contains { $0.verdict == .keptShortCopy })
    }

    @Test func theSchoolTripSummaryIsKeptWhole() {
        let first = "The bus to the museum leaves at nine thirty from the main entrance, not nine fifteen, and a packed lunch must be "
            + "brought because there is no cafeteria at the museum."
        let second = "We will be back at school by three, and permission slips have to be signed by tomorrow."
        let output = processor.process(DraftText(title: "", summary: first + " " + second), transcriptLines: schoolTrip, participants: [])
        #expect(output.summaryStatements == [first, second])
        #expect(!output.corrections.contains(ReasonCode.unverifiableSpeaker.rawValue))
        #expect(!output.corrections.contains(ReasonCode.valueMismatch.rawValue))
        // The old time given as current still goes.
        let stale = processor.process(DraftText(title: "", summary: "The bus to the museum leaves at nine fifteen from the main entrance. " + second),
                                      transcriptLines: schoolTrip, participants: [])
        #expect(stale.summaryStatements == [second])
        #expect(stale.corrections.contains(ReasonCode.supersededValue.rawValue))
    }

    /// Privacy: what leaves the postprocessor for diagnostics is codes and counts only.
    @Test func reportsAndCorrectionsHoldCodesOnly() {
        let draft = DraftText(title: "", summary: "The graphs must be finished by Friday night so the report can be written on Saturday.",
                              keyPoints: ["The person with the lab data has it on a laptop but the graphs are not finished."])
        let output = processor.process(draft, transcriptLines: studyGroup, participants: [])
        let codes = Set(ReasonCode.allCases.map(\.rawValue))
        #expect(output.corrections.allSatisfy(codes.contains))
        #expect(output.reports.allSatisfy { codes.contains($0.reason) })
        #expect(output.reasonCounts.keys.allSatisfy(codes.contains))
        let spoken = Set(studyGroup.flatMap { SummaryText.words(in: $0) })
        for code in output.corrections {
            #expect(!code.split(separator: "_").contains { spoken.contains(String($0)) && $0.count > 4 })
        }
    }
}
