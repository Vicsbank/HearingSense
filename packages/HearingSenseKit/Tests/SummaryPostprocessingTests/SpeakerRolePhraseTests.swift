import Testing
@testable import SummaryPostprocessing

/// Window 10: "the person", "this person", "that person", "another person", "the other one" pick out
/// one of the people talking without a name (the completion step wrote "The person works until 4 on
/// Wednesdays."). Synthetic sentences only (a plumber visit, a cake order); none is from an
/// evaluation dialog or a real conversation.
@Suite struct SpeakerRolePhraseTests {
    private let lines = ["The plumber can come on Friday.", "I teach until four on Wednesdays."]
    private var speakers: SpeakerAttributionGuard { SpeakerAttributionGuard(participantNames: [], transcriptLines: lines) }

    @Test func aPersonPickedOutWithoutANameIsAReference() {
        for statement in ["The person works until 4 on Wednesdays.", "This person teaches until 4.", "That person pays the deposit.",
                          "The other one brings the candles.", "Another person handles the cake.", "The person's car is in the garage."]
        {
            #expect(speakers.reference(in: statement) == .speakerRole, "\(statement)")
        }
        #expect(speakers.neutralized("The person works until 4 on Wednesdays.") == "Someone works until 4 on Wednesdays.")
        #expect(speakers.neutralized("The person's car is in the garage.") == "Someone's car is in the garage.")
    }

    @Test func aPhraseTheConversationUsesAndOtherPeopleStay() {
        let desk = SpeakerAttributionGuard(participantNames: [], transcriptLines: ["the person at the front desk has the key",
                                                                                  "the other one is cheaper"])
        #expect(desk.reference(in: "The person at the front desk has the key.") == nil)
        #expect(desk.reference(in: "The other one is cheaper.") == nil)
        for statement in ["Each person brings a dish.", "A person from the bank will call.", "Personal items stay in the locker.",
                          "The plumber comes on Friday."]
        {
            #expect(speakers.reference(in: statement) == nil, "\(statement)")
        }
        // "Someone" picks out nobody and stays (a restatement still may not keep it as the stand-in).
        #expect(speakers.reference(in: "Someone will bring the cake.") == nil)
    }

    @Test func thePostprocessorOffersTheStatementForRestating() {
        let output = SummaryPostprocessor().process(
            DraftText(title: "", summary: "The person works until 4 on Wednesdays. The plumber comes on Friday."),
            transcriptLines: lines, participants: [])
        #expect(output.summaryStatements == ["The plumber comes on Friday."])
        #expect(output.speakerNeedingRestatement.map(\.prompt) == ["Someone works until 4 on Wednesdays."])
        #expect(output.corrections.contains(ReasonCode.unverifiableSpeaker.rawValue))
    }
}
