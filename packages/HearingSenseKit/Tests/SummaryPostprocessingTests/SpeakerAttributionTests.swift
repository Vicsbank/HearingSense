import Testing
@testable import SummaryPostprocessing

/// Window 10: names used only to address someone, and the guard that keeps a recap from saying
/// which participant said, does or owns something. Every sentence here is synthetic, written for
/// these tests (a bakery order, a bike, a market): none is from an evaluation dialog.

@Suite struct SpeakerAddressTermsTests {
    private func strip(_ lines: [String]) -> SpeakerAddressTerms.Result { SpeakerAddressTerms.removingAddressTerms(from: lines) }

    @Test func greetingsAnswersAndCourtesiesAddressSomeone() {
        let lines = ["Hi Nell, did the bakery confirm the cake?",
                     "Almost, Bram. The deposit is due on Thursday.",
                     "Hey, Nell, the oven timer is broken again.",
                     "Happy to help, Bram.",
                     "Thanks, Nell, see you at the market.",
                     "Are you ready, Bram?"]
        let result = strip(lines)
        #expect(result.participants == ["nell", "bram"])
        #expect(result.lines == ["Hi, did the bakery confirm the cake?",
                                 "Almost. The deposit is due on Thursday.",
                                 "Hey, the oven timer is broken again.",
                                 "Happy to help.",
                                 "Thanks, see you at the market.",
                                 "Are you ready?"])
    }

    @Test func aNameBeforeARequestOrAQuestionAddressesSomeone() {
        let result = strip(["Bram, what time does the market open?", "Nell, can you bring the receipt?", "Ivo, please lock the side gate."])
        #expect(result.participants == ["bram", "nell", "ivo"])
        #expect(result.lines == ["what time does the market open?", "can you bring the receipt?", "please lock the side gate."])
    }

    @Test func daysTitlesAppositionsAndPeopleTalkedAboutStay() {
        let lines = ["Yes, Monday.", "Call the dentist, Dr. Varga.", "Thanks, Pim.", "Pim fixes the brakes on Friday.",
                     "No, Ivo opens the shop on Sundays.", "My neighbour, Ada, has a spare key.", "Ask my cousin, Rui."]
        let result = strip(lines)
        // "Pim" is also said in the third person: a person talked about, not stripped anywhere.
        #expect(result.participants.isEmpty)
        #expect(result.lines == lines)
    }

    @Test func answersAsidesAndTopicsAreNoAddress() {
        let lines = ["Who signs the order form?", "Sure, Ada.", "Do I bring the ladder?", "No, Rui.",
                     "Ivo, I think, takes the late bus.", "Pim, he always brings the snacks."]
        let result = strip(lines)
        #expect(result.participants.isEmpty)
        #expect(result.lines == lines)
    }

    @Test func kinshipWordsAndPossessivesAreNoParticipants() {
        let lines = ["Thanks, Mom.", "Hi Pim, ready?", "Is that Pim's bike?"]
        let result = strip(lines)
        #expect(result.participants.isEmpty)
        #expect(result.lines == lines)
    }

    @Test func aSecondCallChangesNothing() {
        let once = strip(["Thanks Nell, Bram.", "The cake is ready."])
        // Removing one name left the other after "Thanks": both go in the same call.
        #expect(once.participants == ["nell", "bram"])
        #expect(once.lines == ["Thanks.", "The cake is ready."])
        let twice = strip(once.lines)
        #expect(twice.lines == once.lines)
        #expect(twice.participants.isEmpty)
    }

    @Test func everyOtherCharacterStaysAsItWas() {
        let text = "the oven is fixed\r\nHi Nell, the cake is ready\nsee you soon"
        #expect(strip([text]).lines == ["the oven is fixed\r\nHi, the cake is ready\nsee you soon"])
        #expect(strip([]).lines.isEmpty)
        #expect(strip([""]).lines == [""])
        #expect(SpeakerAddressTerms.participantNames(in: ["Hi Nell, the cake is ready."]) == ["nell"])
    }
}

@Suite struct SpeakerAttributionGuardTests {
    private let lines = ["Hi, did the bakery confirm the cake?", "Almost. The deposit is due on Thursday and pickup is Friday at noon.",
                         "Pim will bring the candles."]
    private var speakers: SpeakerAttributionGuard { SpeakerAttributionGuard(participantNames: ["bram", "nell"], transcriptLines: lines) }

    @Test func participantsRolesAndFirstOrSecondPersonAreReferences() {
        #expect(speakers.reference(in: "Bram will pick up the cake on Friday.") == .participantName)
        #expect(speakers.reference(in: "The cake is Nell's idea.") == .participantName)
        #expect(speakers.reference(in: "The speaker will pick up the cake.") == .speakerRole)
        #expect(speakers.reference(in: "The listener's deposit is due on Thursday.") == .speakerRole)
        #expect(speakers.reference(in: "Both parties agreed on the cake.") == .speakerRole)
        #expect(speakers.reference(in: "The other person brings the candles.") == .speakerRole)
        #expect(speakers.reference(in: "You need to pay the deposit by Thursday.") == .firstOrSecondPerson)
        #expect(speakers.reference(in: "I will collect the cake.") == .firstOrSecondPerson)
        #expect(speakers.reference(in: "We meet at the bakery at noon.") == .firstOrSecondPerson)
    }

    @Test func factsAndPeopleTalkedAboutAreNoReferences() {
        #expect(speakers.reference(in: "Pim will bring the candles.") == nil)
        #expect(speakers.reference(in: "The deposit is due on Thursday.") == nil)
        #expect(speakers.reference(in: "The bakery sent a thank you note to the US office.") == nil)
        // A word in lower case that is spelled like a participant's name is no name.
        let will = SpeakerAttributionGuard(participantNames: ["will"], transcriptLines: lines)
        #expect(will.reference(in: "Pim will bring the candles.") == nil)
        #expect(will.reference(in: "Will brings the candles.") == .participantName)
    }

    @Test func aRoleTheConversationItselfNamesIsNoReference() {
        let talk = SpeakerAttributionGuard(participantNames: [], transcriptLines: ["our guest speaker starts at nine in the main hall"])
        #expect(talk.reference(in: "The speaker starts at 9 in the main hall.") == nil)
        #expect(talk.reference(in: "The listener should sit in the main hall.") == .speakerRole)
    }

    @Test func aPronounAfterAReferenceIsOneUnlessAPersonIsNamedBeforeIt() {
        #expect(speakers.reference(in: "She also pays the deposit.") == nil)
        #expect(speakers.reference(in: "She also pays the deposit.", afterAttribution: true) == .unresolvedPronoun)
        #expect(speakers.reference(in: "Pim said he will bring the candles.", afterAttribution: true) == nil)
        #expect(speakers.reference(in: "His sister Ada will collect the cake.", afterAttribution: true) == .unresolvedPronoun)
    }

    @Test func theRestatementPromptLeavesThePersonOut() {
        #expect(speakers.neutralized("Bram will pick up the cake on Friday at noon.") == "Someone will pick up the cake on Friday at noon.")
        #expect(speakers.neutralized("The speaker's deposit is due on Thursday.") == "Someone's deposit is due on Thursday.")
        #expect(speakers.neutralized("Pim will bring the candles for Nell.") == "Pim will bring the candles for someone.")
        #expect(speakers.neutralized("I have rehearsal on Monday, so my sister Ada will collect the cake.")
            == "Someone have rehearsal on Monday, so someone's sister Ada will collect the cake.")
        #expect(speakers.neutralized("Both speakers agreed on the cake.") == "Someone agreed on the cake.")
        #expect(speakers.neutralized("The deposit is due on Thursday.") == "The deposit is due on Thursday.")
    }

    @Test func aRestatementMustLeaveThePersonOutAndKeepTheFacts() {
        let original = "Bram will pick up the cake on Friday at noon."
        #expect(speakers.restatementProblem("The cake will be picked up on Friday at noon.", of: original) == nil)
        // The stand-in the model was given is no way of leaving the person out.
        #expect(speakers.restatementProblem("Someone will pick up the cake on Friday at noon.", of: original) == .restatementPlaceholder)
        #expect(speakers.restatementProblem("Bram will collect the cake on Friday at noon.", of: original) == .unverifiableSpeaker)
        #expect(speakers.restatementProblem("The speaker will collect the cake on Friday at noon.", of: original) == .unverifiableSpeaker)
        #expect(speakers.restatementProblem("The cake will be picked up on Saturday at noon.", of: original) == .restatementChangedNumberOrTime)
        #expect(speakers.restatementProblem("The cake will not be picked up on Friday at noon.", of: original) == .restatementChangedNegation)
        #expect(speakers.restatementProblem("Something happens on Friday at noon.", of: original) == .restatementLostContent)
    }

    @Test func aPlaceholderInARestatementIsRefusedUnlessItWasSaid() {
        let original = "The speaker's sister will bring the candles."
        #expect(speakers.neutralized(original) == "Someone's sister will bring the candles.")
        #expect(speakers.restatementProblem("Someone's sister will bring the candles on time.", of: original) == .restatementPlaceholder)
        #expect(speakers.restatementProblem("SOMEBODY will bring the candles.", of: original) == .restatementPlaceholder)
        #expect(speakers.restatementProblem("A sister will bring the candles.", of: original) == nil)
        // Said in the conversation, the word is the speakers' own and may stay.
        let said = SpeakerAttributionGuard(participantNames: [], transcriptLines: lines + ["someone left a bag at the bakery"])
        #expect(said.restatementProblem("Someone will bring the candles.", of: "The speaker will bring the candles.") == nil)
    }

    @Test func aWordAfterATitleIsPartOfAName() {
        // The recognizer's spelling of a name ("Dr. Her dad") is no pronoun, and is never replaced.
        #expect(speakers.reference(in: "Call Dr. Her dad if the oven breaks.", afterAttribution: true) == nil)
        #expect(speakers.reference(in: "Ask Ms. Her about the deposit.", afterAttribution: true) == nil)
        #expect(speakers.neutralized("The speaker will call Dr. Her dad about the oven.") == "Someone will call Dr. Her dad about the oven.")
        // A participant's name after a title still says who it was, and never becomes "Dr. someone".
        #expect(speakers.reference(in: "Dr. Bram checks the oven.") == .participantName)
        #expect(speakers.neutralized("Dr. Bram checks the oven.") == nil)
    }

    @Test func aRestatementMayNotGiveTheActionToSomeoneElse() {
        let email = "The speaker will email Pim the receipt today."
        #expect(speakers.restatementProblem("Pim will email the receipt today.", of: email) == .restatementChangedAgent)
        #expect(speakers.restatementProblem("Pim will be emailed the receipt today.", of: email) == nil)
        // A verb without a subject after "and" takes the subject before it: here, Pim.
        let plan = "Pim must sign the order, and the speaker plans to email her today."
        #expect(speakers.restatementProblem("Pim must sign the order, and plans to email her today.", of: plan) == .restatementChangedAgent)
        #expect(speakers.restatementProblem("Pim must sign the order, and an email to her is planned for today.", of: plan) == nil)
    }
}

@Suite struct SpeakerAttributionPostprocessingTests {
    private let lines = ["Hi, did the bakery confirm the cake?", "Almost. The deposit is due on Thursday and pickup is Friday at noon.",
                         "Pim will bring the candles."]
    private let postprocessor = SummaryPostprocessor()
    private let draft = DraftText(title: "Cake order",
                                  summary: "The cake deposit is due on Thursday. Bram will pick up the cake on Friday at noon. Pim will bring the candles.")
    private let statement = "Bram will pick up the cake on Friday at noon."

    @Test func aStatementThatSaysWhoIsLeftOutAndOfferedForRestating() {
        let output = postprocessor.process(draft, transcriptLines: lines, participants: ["bram"])
        #expect(output.summaryStatements == ["The cake deposit is due on Thursday.", "Pim will bring the candles."])
        #expect(output.title == "Cake order")
        #expect(output.corrections.contains(ReasonCode.unverifiableSpeaker.rawValue))
        #expect(output.speakerRemovedCount == 1)
        #expect(output.removedCount == 0)
        #expect(output.judgedCount == output.statementCount - 1)
        #expect(output.speakerNeedingRestatement == [SpeakerRestatementRequest(statement: statement,
                                                                               prompt: "Someone will pick up the cake on Friday at noon.")])
    }

    @Test func aCheckedRestatementWithoutThePersonTakesItsPlace() {
        let output = postprocessor.process(draft, transcriptLines: lines,
                                           restatements: [statement: "The cake will be picked up on Friday at noon."], participants: ["bram"])
        #expect(output.summaryStatements.contains("The cake will be picked up on Friday at noon."))
        #expect(output.corrections.contains(ReasonCode.restatedSpeaker.rawValue))
        #expect(!output.summary.contains("Bram"))
        #expect(output.speakerNeedingRestatement.isEmpty)
        // An answer that still says who it was is not taken.
        let named = postprocessor.process(draft, transcriptLines: lines,
                                          restatements: [statement: "Bram collects the cake on Friday at noon."], participants: ["bram"])
        #expect(!named.summary.contains("Bram"))
        #expect(named.corrections.contains(ReasonCode.unverifiableSpeaker.rawValue))
    }

    @Test func aRestatementThatKeepsThePlaceholderIsNotTaken() {
        let sister = "The speaker's sister will bring the candles."
        let draft = DraftText(title: "", summary: "The deposit is due on Thursday. " + sister)
        let leaked = postprocessor.process(draft, transcriptLines: lines, restatements: [sister: "Someone's sister will bring the candles."],
                                           participants: [])
        #expect(!leaked.summary.lowercased().contains("someone"))
        #expect(leaked.corrections.contains(ReasonCode.unverifiableSpeaker.rawValue))
        let clean = postprocessor.process(draft, transcriptLines: lines, restatements: [sister: "A sister will bring the candles."],
                                          participants: [])
        #expect(clean.summary.contains("A sister will bring the candles."))
        #expect(clean.corrections.contains(ReasonCode.restatedSpeaker.rawValue))
    }

    @Test func aParticipantAfterATitleIsLeftOutWithoutAPrompt() {
        let output = postprocessor.process(DraftText(title: "", summary: "The deposit is due on Thursday. Dr. Bram checks the oven."),
                                           transcriptLines: lines, participants: ["bram"])
        #expect(output.summaryStatements == ["The deposit is due on Thursday."])
        #expect(output.speakerRemovedCount == 1)
        #expect(output.speakerNeedingRestatement.isEmpty)
    }

    @Test func withoutTheGuardNothingChanges() {
        let roles = DraftText(title: "", summary: "The speaker will bring the candles. The deposit is due on Thursday.")
        let plain = postprocessor.process(roles, transcriptLines: lines)
        #expect(plain.summary.contains("The speaker will bring the candles."))
        #expect(plain.speakerRemovedCount == 0)
        let guarded = postprocessor.process(roles, transcriptLines: lines, participants: [])
        #expect(!guarded.summary.contains("speaker"))
        #expect(guarded.summary.contains("The deposit is due on Thursday."))
    }

    @Test func aPronounThatContinuesARemovedAttributionGoesWithIt() {
        let continued = DraftText(title: "", summary: "The deposit is due on Thursday. The listener will pick up the cake on Friday. She also brings the candles.")
        let output = postprocessor.process(continued, transcriptLines: lines, participants: [])
        #expect(output.summaryStatements == ["The deposit is due on Thursday."])
        #expect(output.speakerRemovedCount == 2)
        // With nobody named before it, "she" can only mean one of the people talking.
        let opening = postprocessor.process(DraftText(title: "", summary: "She brings the candles. The deposit is due on Thursday."),
                                            transcriptLines: lines, participants: [])
        #expect(opening.summaryStatements == ["The deposit is due on Thursday."])
        #expect(opening.speakerNeedingRestatement.map(\.prompt) == ["Someone brings the candles."])
        // After a person talked about by name, "he" refers to that person and stays.
        let named = DraftText(title: "", summary: "The deposit is due on Thursday. Pim will bring the candles. He also checks the cake.")
        let kept = postprocessor.process(named, transcriptLines: lines, participants: [])
        #expect(kept.summaryStatements.count == 3)
        #expect(kept.speakerRemovedCount == 0)
    }

    @Test func aStatementThatIsAlsoFalseIsRemovedForThat() {
        let output = postprocessor.process(DraftText(title: "", summary: "You can pay by card at the bakery."),
                                           transcriptLines: ["you cannot pay by card at the bakery, cash only"], participants: [])
        #expect(output.corrections == [ReasonCode.negationFlip.rawValue])
        #expect(output.removedCount == 1)
        #expect(output.speakerNeedingRestatement.isEmpty)
    }

    @Test func aTitleThatSaysWhoIsReplaced() {
        let named = postprocessor.process(DraftText(title: "Bram's cake order", summary: "The deposit is due on Thursday."),
                                          transcriptLines: lines, participants: ["bram"])
        #expect(named.title.isEmpty)
        #expect(named.corrections.contains(ReasonCode.titleReplaced.rawValue))
        let plain = postprocessor.process(DraftText(title: "Cake order", summary: "The deposit is due on Thursday."),
                                          transcriptLines: lines, participants: ["bram"])
        #expect(plain.title == "Cake order")
    }

    @Test func anUpdateIsCheckedTheSameWay() {
        let earlier = DraftText(title: "Cake order", summary: "The deposit is due on Thursday.")
        let addition = DraftText(title: "Cake order", summary: "You should bring the receipt to the bakery. Pim will bring the candles.")
        let merged = postprocessor.merge(earlier: earlier, addition: addition,
                                         newLines: ["bring the receipt to the bakery please", "Pim will bring the candles."],
                                         earlierLines: Array(lines.prefix(2)), participants: [])
        #expect(merged.summary == "The deposit is due on Thursday. Pim will bring the candles.")
        #expect(merged.corrections.contains(ReasonCode.unverifiableSpeaker.rawValue))
        #expect(merged.speakerNeedingRestatement.map(\.prompt) == ["Someone should bring the receipt to the bakery."])
    }

    @Test func statementsWithoutAnyPersonAreUntouched() {
        let facts = DraftText(title: "Cake order", summary: "The cake deposit is due on Thursday. Pim will bring the candles.")
        let plain = postprocessor.process(facts, transcriptLines: lines)
        let guarded = postprocessor.process(facts, transcriptLines: lines, participants: ["bram"])
        #expect(guarded == plain)
        #expect(SummaryPostprocessor().process(DraftText(title: "", summary: ""), transcriptLines: [], participants: []).statementCount == 0)
    }

    /// Privacy: what leaves the postprocessor for diagnostics is codes and counts only.
    @Test func reportsAndCorrectionsHoldCodesOnly() {
        let draft = DraftText(title: "Bram's cake", summary: "Bram will pick up the cake on Friday at noon. The speaker pays the deposit on Thursday.",
                              keyPoints: ["You bring the candles."])
        let output = postprocessor.process(draft, transcriptLines: lines, participants: ["bram"])
        let codes = Set(ReasonCode.allCases.map(\.rawValue))
        #expect(output.corrections.allSatisfy(codes.contains))
        #expect(output.reports.allSatisfy { codes.contains($0.reason) })
        #expect(output.reasonCounts.keys.allSatisfy(codes.contains))
        let spoken = Set((lines + ["bram"]).flatMap { SummaryText.words(in: $0) })
        for code in output.corrections + SpeakerAttributionGuard.Reference.allCases.map(\.rawValue) {
            #expect(!code.split(separator: "_").contains { spoken.contains(String($0)) && $0.count > 4 })
        }
    }
}
