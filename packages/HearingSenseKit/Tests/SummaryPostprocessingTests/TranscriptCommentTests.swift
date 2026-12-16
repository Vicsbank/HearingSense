import Testing
@testable import SummaryPostprocessing

/// Window 10, rule of 2026-11-09, narrowed to fixed shapes (the student's decision of 2026-12-15): a
/// recap statement that as written is only a remark on the recording, in one of a few fixed shapes
/// ("The beginning of the conversation is missing."), is left out as filler (`transcript_commentary`).
/// The app's own caveats name a missing beginning, and missing speech that reaches the policy's notice
/// threshold; otherwise nothing is shown. Nothing is cut inside a sentence, and a remark in other words
/// is left in: a fact left out is worse than a remark left in. Every sentence here was written for
/// these tests (a pottery class, a court clerk, a band, a toast …); none is taken from an evaluation
/// dialog, a device run or a real conversation.

private let pottery = [
    "the pottery class meets on Thursday at six",
    "bring an apron and old shoes",
    "[some speech here could not be transcribed]",
    "the kiln room stays locked on weekends",
]

/// Said in other words than the lines above, each supported by one of them.
private let grounded = ["The pottery class meets Thursday at 6.", "An apron and old shoes are needed.", "The kiln room is locked on weekends."]

/// Two shapes behind a frame, as a model wrote such a remark on the iPhone, in other words.
private let framed =
    "The transcript shows that the start of the conversation is missing, and the last sentence has unclear speech that was not transcribed."

/// The shape the verification of 2026-12-15 saw on the device (frame "mentions", shape G, ", and", the
/// final line), in other words.
private let observed =
    "The transcript mentions that the start of the conversation was missing, and the final line has unclear speech that could not be transcribed."

@Suite struct TranscriptCommentTests {
    private let processor = SummaryPostprocessor()
    private let code = ReasonCode.transcriptCommentary.rawValue

    private func isComment(_ text: String, _ lines: [String] = pottery) -> Bool {
        SummaryQualityEditor.isTranscriptCommentary(text, spokenLines: lines)
    }

    @Test func eachFixedShapeIsARemark() {
        let remarks = [
            // A part of the conversation or the recording missing.
            "The beginning of the conversation is missing.", "The start of this conversation was cut off.",
            "Part of the recording is missing.", "The end of the audio was not included.", "Some of the transcript is missing.",
            // Speech that could not be made out.
            "Some speech could not be transcribed.", "About twelve seconds of speech could not be transcribed.",
            "About 12 seconds of speech could not be transcribed.", "Some words were not heard.", "Part of the recording was inaudible.",
            "Parts of the conversation were garbled.", "Some of the audio couldn\u{2019}t be understood.", "Some speech was garbled.",
            "Some words could not be heard.", "Part of the audio was garbled.",
            // The last line.
            "The last line is unclear and could not be transcribed.", "The final sentence contains unclear speech.",
            "The last part was unclear speech that could not be transcribed.", "The last line could not be transcribed.",
            // A frame; two or three shapes; as a model writes key points; spacing and an exclamation mark.
            framed, observed, "The recording notes that part of the audio was inaudible.",
            "The beginning of the conversation is missing; some speech was garbled and the last line could not be transcribed.",
            "Beginning of the conversation is missing", "  The beginning of  the conversation is missing!",
            // The same remarks in other typography: a list marker, "*", quotes or brackets around it.
            "- The beginning of the conversation is missing.", "\u{2022} Some speech could not be transcribed.",
            "\u{2013} Part of the audio was garbled.", "\u{2014} Some words were not heard.", "1. The last line could not be transcribed.",
            "2) Part of the recording was inaudible", "* Some speech was garbled.", "**The beginning of the conversation is missing.**",
            "Some speech could not be **transcribed**.", "**The transcript shows that** some speech could not be heard.",
            "\"The beginning of the conversation is missing.\"", "\u{201C}Some speech could not be transcribed.\u{201D}",
            "\u{2018}The last line could not be transcribed.\u{2019}", "(Some speech could not be transcribed.)",
            "[Part of the recording was inaudible.]", "(Part of the audio was garbled!)", "\"Some speech was garbled\u{2026}\"",
            "- \"The beginning of the conversation is missing.\"",
            // Other apostrophes, "cannot" or "can't" before "transcribed", "cut-off".
            "Some of the audio couldn\u{2018}t be understood.", "Some of the audio couldn\u{02BC}t be understood.",
            "Some speech cannot be transcribed.", "Some speech can\u{2019}t be transcribed.",
            "The last line cannot be transcribed.", "The last line is unclear and cannot be transcribed.",
            "The start of this conversation was cut-off.", "Part of the recording was cut-off.",
            "- The beginning of the conversation is missing, and some speech cannot be transcribed.",
        ]
        for text in remarks {
            #expect(isComment(text), "\(text)")
            #expect(isComment(text, []), "\(text)")
        }
    }

    @Test func oneWordOffIsNotARemark() {
        let content = [
            // A noun, a verb, a person, a possessive, a plan, a question or a joint outside the slots.
            "The beginning of the speech is missing.", "The beginning of Maya's conversation is missing.",
            "The beginning of the conversation will be missing.", "The beginning of the conversation is lost.",
            "The beginning of the conversation is missing for Ben.", "Is the beginning of the conversation missing?",
            "The beginning of the conversation is missing?", "No part of the conversation is missing.",
            "Ben says that the beginning of the conversation is missing.", "The transcript shows the beginning of the conversation is missing.",
            "Some speech could not be translated.", "Some speech could not be transcribed yet.", "Maya's speech could not be heard.",
            "Part of the recording will be inaudible.", "Part of the recording was inaudible to Ben.", "Part of the song was inaudible.",
            // The speech or words after "part of the": mostly a toast or a talk.
            "Part of the speech was inaudible.", "Parts of the speech were garbled.", "Some of the words were not heard.",
            "The last line is unclear to me.", "The last line of the poem is unclear and could not be transcribed.",
            "The last sentence is unclear.", "The last line could not be read.", "The last line could not be transcribed by Ben.",
            "The beginning of the conversation is missing, but the last line could not be transcribed.",
            // The bare forms are not shapes.
            "The transcript is incomplete.", "The recording is missing.", "Some parts are missing.", "The beginning is missing.",
            // Typography is taken off only at the ends: a question, a fact, a word outside the slots, a
            // quote inside a sentence or a bracket at its end stays what it is.
            "- The beginning of the speech is missing.", "- Is the beginning of the conversation missing?",
            "\u{2022} The beginning of the conversation is missing?", "\"The beginning of the conversation is missing?\"",
            "(Some speech could not be transcribed?)", "**Note:** the beginning of the conversation is missing.",
            "1. The pottery class meets Thursday at 6.", "\u{2022} The kiln room is locked on weekends.",
            "\"The beginning of Maya's conversation is missing.\"", "\u{201C}Some speech could not be translated.\u{201D}",
            "- They missed the start of the speech.", "Ben says that \"some speech could not be transcribed.\"",
            "The beginning of the conversation is missing (for Ben).", "Some speech cannot be translated.",
            "Some speech can't be transcribed yet.", "The last line cannot be read.", "The recording was cut-off.",
            // Nothing at all.
            "", "   ", ".", "\u{2026}",
        ]
        for text in content {
            #expect(!isComment(text), "\(text)")
            #expect(!isComment(text, []), "\(text)")
        }
    }

    /// "Cannot be" / "can't be" makes a remark only before "transcribed". Before "heard" or
    /// "understood" it says what someone can hear or follow now, a fact: kept (any apostrophe). The
    /// past forms there stay remarks.
    @Test func thePresentCannotIsARemarkOnlyBeforeTranscribed() {
        let facts = ["Some words can't be heard.", "Some words can\u{2019}t be heard.", "Some words cannot be heard.",
                     "Some of the conversation can't be understood.", "Some of the audio cannot be understood.",
                     "Part of the recording can't be heard."]
        for text in facts {
            #expect(!isComment(text), "\(text)")
            #expect(!isComment(text, []), "\(text)")
            let output = processor.process(DraftText(title: "", summary: text), transcriptLines: pottery)
            #expect(!output.reports.contains { $0.reason == code }, "\(text)")
        }
        let remarks = ["Some speech cannot be transcribed.", "Some speech can't be transcribed.", "Some words could not be heard.",
                       "Some of the conversation couldn't be understood.", "Part of the recording was not heard."]
        for text in remarks {
            #expect(isComment(text), "\(text)")
        }
        let dropped = processor.process(DraftText(title: "", summary: (grounded + ["Some speech cannot be transcribed."]).joined(separator: " ")),
                                        transcriptLines: pottery)
        #expect(dropped.summaryStatements == grounded)
        #expect(dropped.reports.filter { $0.reason == code && $0.verdict == .filler }.count == 1)
    }

    /// Every statement the three reviews found left out or cut, with the utterances it came with: no
    /// remark, in the summary or the key points, and nothing cut from it (what the grounder then
    /// decides is its own matter).
    @Test func whatTheReviewsFoundLeftOutIsNotARemark() {
        let cases: [(String, [String])] = [
            ("Lena applied to the college, but the transcript is incomplete.", ["Lena applied to the college in March", "they still need her final grades"]),
            ("The transcript is incomplete.", ["the college says my transcript is missing a semester", "they want the fall grades first"]),
            ("The court reporter is behind, and the transcript is incomplete.",
             ["the court reporter is way behind", "she still hasn't typed up Tuesday's hearing"]),
            ("The band played the new song, but part of the recording was lost.",
             ["the band played the new song last night", "my phone deleted half the video"]),
            ("The concert video (part of the recording is lost) goes online Friday.",
             ["the concert video goes online Friday", "but the first half got deleted"]),
            ("Ben finished the slides \u{2014} the speech is still incomplete.", ["Ben finished the slides", "he still needs to write the closing"]),
            ("They missed the start of the speech.", ["we only got there after the talk was well underway", "the traffic on the bridge was awful"]),
            ("The recording is not available.", ["the lecture video still isn't posted", "maybe next week"]),
            ("The doctor gave instructions, but they were inaudible.",
             ["the doctor told us what to do next", "but I could not hear a word over the alarm"]),
            ("Nobody could hear the speech.", ["nobody at the back could hear the talk", "the microphone kept cutting out"]),
            ("The final speech was cut.", ["they cut the last talk from the schedule", "the dinner starts at eight"]),
            ("The speech was cut, and the recording is missing.",
             ["they dropped the closing talk from the program", "and nobody can find the video of the concert"]),
            ("The discussion was unclear.", ["so what did we actually decide", "no idea, we just went in circles"]),
            ("This call may be recorded.", ["this call may be recorded for quality and training", "please hold for the next agent"]),
            ("The speech was recorded, although the audio was garbled.", ["we filmed the whole talk", "but the sound came out all distorted"]),
            ("The conversation was cut off, and the rest was inaudible.", ["the call dropped twice", "I will ring her back tonight"]),
            ("Ben gave his toast. Half of it was inaudible.", ["the toast was lovely", "shame the music drowned out most of it"]),
            // Narration stays part of the statement as written: this one is about what was said.
            ("They said that part of the recording was inaudible.", ["did anyone film the encore", "yes but half the concert video got wiped"]),
            ("The speech is missing an ending.", ["the gala is on Friday", "she still needs a strong closing line"]),
            ("The recording was cut short.", ["my phone stopped recording halfway through the recital"]),
            ("The first part of the show could not be heard.", ["the first part of the show was far too quiet", "the mics kept failing"]),
        ]
        for (text, lines) in cases {
            #expect(!isComment(text, lines), "\(text)")
            #expect(!isComment(text, []), "\(text)")
            for draft in [DraftText(title: "", summary: text), DraftText(title: "", summary: "", keyPoints: [text])] {
                let output = processor.process(draft, transcriptLines: lines)
                #expect(!output.reports.contains { $0.reason == code }, "\(text)")
                #expect(!output.corrections.contains(ReasonCode.removedCommentaryClause.rawValue), "\(text)")
            }
        }
        // Unchanged as written: the clause the rest leans on is not cut.
        let doctor = cases[8]
        let output = processor.process(DraftText(title: "", summary: doctor.0), transcriptLines: doctor.1)
        #expect(output.summaryStatements.allSatisfy { $0 == doctor.0 })
        #expect(!output.summaryStatements.contains("The doctor gave instructions."))
    }

    @Test func aRemarkAmongGroundedSummarySentencesIsLeftOut() {
        let baseline = processor.process(DraftText(title: "", summary: grounded.joined(separator: " ")), transcriptLines: pottery)
        #expect(baseline.summaryStatements == grounded)
        let remarks = [framed, observed, "The beginning of the conversation is missing.", "Some speech could not be transcribed.",
                       "Part of the recording was inaudible.", "The last line is unclear and could not be transcribed."]
        for remark in remarks {
            for summary in [grounded + [remark], [remark] + grounded] {
                let output = processor.process(DraftText(title: "", summary: summary.joined(separator: " ")), transcriptLines: pottery)
                #expect(output.summaryStatements == baseline.summaryStatements, "\(remark)")
                #expect(output.summary == baseline.summary, "\(remark)")
                #expect(output.reports.filter { $0.reason == code && $0.verdict == .filler && !$0.isKeyPoint }.count == 1, "\(remark)")
                #expect(output.fillerCount == baseline.fillerCount + 1, "\(remark)")
                #expect(output.removedCount == baseline.removedCount, "\(remark)")
                #expect(output.uncertainStatements == baseline.uncertainStatements, "\(remark)")
                // A report, never a correction (like empty_filler).
                #expect(output.corrections == baseline.corrections, "\(remark)")
            }
        }
        // The participants given, as the app always does: the same.
        let named = processor.process(DraftText(title: "", summary: (grounded + [framed]).joined(separator: " ")), transcriptLines: pottery,
                                      participants: [])
        #expect(named.summaryStatements == grounded)
        #expect(named.reports.filter { $0.reason == code }.count == 1)
    }

    @Test func aRemarkAmongTheKeyPointsIsLeftOut() {
        let baseline = processor.process(DraftText(title: "", summary: grounded[0], keyPoints: [grounded[2]]), transcriptLines: pottery)
        #expect(baseline.keyPoints == [grounded[2]])
        // As a model writes key points too: without a final period, with a list marker, "*" or quotes.
        let remarks = ["The beginning of the conversation is missing.", "Beginning of the conversation is missing",
                       "The last line could not be transcribed", "Some speech could not be transcribed.", observed,
                       "- The beginning of the conversation is missing.", "1. Some speech could not be transcribed.",
                       "\u{2022} The last line cannot be transcribed", "**Some speech can\u{2019}t be transcribed.**",
                       "\"The start of this conversation was cut-off.\""]
        for remark in remarks {
            for points in [[grounded[2], remark], [remark, grounded[2]]] {
                let output = processor.process(DraftText(title: "", summary: grounded[0], keyPoints: points), transcriptLines: pottery)
                #expect(output.keyPoints == baseline.keyPoints, "\(remark)")
                #expect(output.summaryStatements == baseline.summaryStatements, "\(remark)")
                #expect(output.reports.filter { $0.isKeyPoint && $0.reason == code && $0.verdict == .filler }.count == 1, "\(remark)")
                #expect(output.fillerCount == baseline.fillerCount + 1, "\(remark)")
                #expect(output.removedCount == baseline.removedCount, "\(remark)")
                #expect(output.corrections == baseline.corrections, "\(remark)")
            }
        }
    }

    /// A remark in other typography on a line of its own, as a model writes a list: left out, with a
    /// reason code and nothing else; the sentences around it stay as they were.
    @Test func aRemarkInOtherTypographyOnALineOfItsOwnIsLeftOut() {
        let baseline = processor.process(DraftText(title: "", summary: grounded.joined(separator: "\n")), transcriptLines: pottery)
        #expect(baseline.summaryStatements == grounded)
        let codes = Set(ReasonCode.allCases.map(\.rawValue))
        let remarks = ["- The beginning of the conversation is missing.", "\u{2022} Some speech cannot be transcribed.",
                       "**Part of the recording was inaudible.**", "\"The last line could not be transcribed.\""]
        for remark in remarks {
            for lines in [grounded + [remark], [remark] + grounded] {
                let output = processor.process(DraftText(title: "", summary: lines.joined(separator: "\n")), transcriptLines: pottery)
                #expect(output.summaryStatements == baseline.summaryStatements, "\(remark)")
                #expect(output.summary == baseline.summary, "\(remark)")
                #expect(output.uncertainStatements == baseline.uncertainStatements, "\(remark)")
                #expect(output.reports.filter { $0.reason == code && $0.verdict == .filler && !$0.isKeyPoint }.count == 1, "\(remark)")
                #expect(output.corrections == baseline.corrections, "\(remark)")
                #expect(output.reports.allSatisfy { codes.contains($0.reason) }, "\(remark)")
                #expect(Set(output.reasonCounts.keys).isSubset(of: codes), "\(remark)")
            }
        }
    }

    /// The same typography around a fact, a question, a word outside the slots or a quote inside a
    /// sentence makes no remark of it; and with a list marker, speakers talking about a recording
    /// still keep a shape that names it.
    @Test func typographyAroundWhatIsNoRemarkChangesNothing() {
        let lecture = ["is anyone recording this lecture", "I can't hear the speaker at all"]
        let cases: [(String, [String])] = [
            ("- They missed the start of the speech.", ["we only got there after the talk was well underway", "the traffic on the bridge was awful"]),
            ("\u{2022} Is the beginning of the conversation missing?", pottery),
            ("- The kiln room is locked on weekends.", pottery),
            ("\"The beginning of Maya's conversation is missing.\"", pottery),
            ("Ben says that \"some speech could not be transcribed.\"", pottery),
            ("- Part of the recording was inaudible.", lecture),
            ("\"Part of the recording was cut-off.\"", lecture),
        ]
        for (text, lines) in cases {
            #expect(!isComment(text, lines), "\(text)")
            for draft in [DraftText(title: "", summary: text), DraftText(title: "", summary: "", keyPoints: [text])] {
                let output = processor.process(draft, transcriptLines: lines)
                #expect(!output.reports.contains { $0.reason == code }, "\(text)")
            }
        }
        // Without the recording talk, the last two are remarks.
        #expect(isComment("- Part of the recording was inaudible."))
        #expect(isComment("\"Part of the recording was cut-off.\""))
    }

    /// A shape and a fact in one sentence: not a remark, and nothing is cut from it.
    @Test func aRemarkAndAFactInOneSentenceStayAsWritten() {
        let mixed = ["The pottery class meets Thursday at 6, and part of the recording was inaudible.",
                     "Some speech could not be transcribed, and the kiln room is locked on weekends."]
        for text in mixed {
            #expect(!isComment(text), "\(text)")
            let output = processor.process(DraftText(title: "", summary: text), transcriptLines: pottery)
            #expect(output.summaryStatements == [text], "\(text)")
            #expect(!output.reports.contains { $0.reason == code }, "\(text)")
            #expect(!output.corrections.contains(ReasonCode.removedCommentaryClause.rawValue), "\(text)")
        }
    }

    /// The shape seen on the device, pinned: left out in the summary and the key points; one word of
    /// the frame off ("mentioned"), it is left in.
    @Test func theObservedRemarkIsLeftOut() {
        #expect(isComment(observed))
        let output = processor.process(DraftText(title: "", summary: grounded[0] + " " + observed, keyPoints: [grounded[2], observed]),
                                       transcriptLines: pottery)
        #expect(output.summaryStatements == [grounded[0]])
        #expect(output.keyPoints == [grounded[2]])
        #expect(output.reports.filter { $0.reason == code && $0.verdict == .filler }.count == 2)
        let reworded =
            "The transcript mentioned that the start of the conversation was missing, and the final line has unclear speech that could not be transcribed."
        #expect(!isComment(reworded))
        #expect(!processor.process(DraftText(title: "", summary: reworded), transcriptLines: pottery).reports.contains { $0.reason == code })
    }

    /// Utterances about a recording (the noun of the shape, "'s" taken off, a video, a voicemail, a
    /// sound, captions …) keep a shape that names the recording, the transcript or the audio;
    /// utterances about a call, a chat, an email or a text keep one that names the conversation. Not
    /// the other way round, and the speech, words and lines have no such exemption.
    @Test func utterancesAboutWhatAShapeNamesKeepIt() {
        let recordingTalk = [["did you watch the video from Friday"], ["I left you a voicemail"], ["the sound in here is awful"],
                             ["she recorded the whole lecture"], ["turn on the captions please"], ["the transcription service is slow"],
                             ["play the voice memo again"]]
        let conversationTalk = [["I will call you after lunch"], ["check the group chat"], ["did you get my email"], ["read the thread"],
                                ["send me a text"], ["your messages came in late"]]
        for lines in recordingTalk {
            #expect(!isComment("Part of the recording was inaudible.", lines), "\(lines)")
            #expect(!isComment("Part of the transcript is missing.", lines), "\(lines)")
            #expect(!isComment("Some audio was garbled.", lines), "\(lines)")
            #expect(isComment("The beginning of the conversation is missing.", lines), "\(lines)")
            #expect(isComment("Some speech could not be transcribed.", lines), "\(lines)")
        }
        for lines in conversationTalk {
            #expect(!isComment("The beginning of the conversation is missing.", lines), "\(lines)")
            #expect(!isComment(observed, lines), "\(lines)")
            #expect(isComment("Part of the recording was inaudible.", lines), "\(lines)")
            #expect(isComment("The last line could not be transcribed.", lines), "\(lines)")
        }
        #expect(!isComment("Part of the recording was inaudible.", ["the recording's first half is silent"]))
        #expect(!isComment("Part of the transcript is missing.", ["the transcript's last page is blank"]))
        #expect(!isComment("Some of the audio was inaudible.", ["the audio's too quiet"]))
        // "'s" taken off a word that is no trigger leaves no trigger.
        #expect(isComment("Part of the recording was inaudible.", ["the boarding's late", "the bus leaves at nine"]))
        let kept = processor.process(DraftText(title: "", summary: "The beginning of the conversation is missing."),
                                     transcriptLines: ["I will call you after lunch", "the bus leaves at nine"])
        #expect(!kept.reports.contains { $0.reason == code })
    }

    /// A shape that names the recording, the transcript or the audio is no remark when one utterance
    /// has that noun (the speakers were talking about a recording); "conversation" said by a speaker,
    /// the speech, words and lines are no exemption.
    @Test func speakersTalkingAboutARecordingMakeItNoRemark() {
        let lecture = ["is anyone recording this lecture", "I can't hear the speaker at all"]
        let court = ["the court transcript came back today", "it skips everything from Tuesday afternoon"]
        #expect(isComment("Part of the recording was inaudible."))
        #expect(!isComment("Part of the recording was inaudible.", lecture))
        #expect(!isComment("Part of the recording is missing.", ["the band's recordings are online", "my phone deleted half of one"]))
        #expect(isComment("Part of the transcript is missing."))
        #expect(!isComment("Part of the transcript is missing.", court))
        // Only the shape's nouns count, not the frame's; "transcript" is no trigger for the recording,
        // "conversation" none for the conversation.
        #expect(isComment("The transcript shows that some speech could not be transcribed.", court))
        #expect(isComment("Part of the recording was inaudible.", court))
        #expect(isComment("Some of the conversation was inaudible.", ["that was a long conversation", "the bus leaves at nine"]))
        #expect(isComment("Some speech could not be transcribed.", ["his speech was short"]))
        #expect(isComment("The last line could not be transcribed.", ["read me the last line again"]))

        let kept = processor.process(DraftText(title: "", summary: "Part of the recording was inaudible."), transcriptLines: lecture)
        #expect(!kept.reports.contains { $0.reason == code })
        let left = processor.process(DraftText(title: "", summary: "Part of the recording was inaudible."), transcriptLines: pottery)
        #expect(left.summaryStatements.isEmpty)
        #expect(left.reports.map(\.reason) == [code])
        // In an update, what was said before counts too.
        let update = processor.merge(earlier: DraftText(title: "", summary: "The lecture is on Monday."),
                                     addition: DraftText(title: "", summary: "Part of the recording was inaudible."),
                                     newLines: ["[some speech here could not be transcribed]"], earlierLines: lecture + ["the lecture is on Monday"])
        #expect(!update.reports.contains { $0.reason == code })
    }

    /// The addition's remarks are left out; the earlier recap is not checked again, its own remark
    /// stays.
    @Test func aRemarkInAnUpdateIsLeftOutAndTheEarlierRecapStays() {
        let earlierRemark = "Some speech could not be transcribed."
        let output = processor.merge(
            earlier: DraftText(title: "Pottery", summary: grounded[0], keyPoints: [earlierRemark]),
            addition: DraftText(title: "", summary: grounded[2] + " The last line is unclear and could not be transcribed.",
                                keyPoints: ["The beginning of the conversation is missing."]),
            newLines: Array(pottery[2...]), earlierLines: Array(pottery[..<2]))
        #expect(output.summaryStatements == [grounded[0], grounded[2]])
        #expect(output.keyPoints == [earlierRemark])
        #expect(output.reports.filter { $0.reason == code }.count == 2)
        #expect(!output.reports.contains { $0.reason == code && $0.text == earlierRemark })
    }

    /// Privacy: what is left out leaves a reason code and a count and nothing else: no code carries
    /// text, and no part of a remark reaches what may be shown, verified, restated or saved. (Its text
    /// stays in the in-memory `StatementReport.text`, like every report's, and is never logged.)
    @Test func whatIsLeftOutLeavesACodeAndNoText() {
        let baseline = processor.process(DraftText(title: "Pottery Class", summary: grounded.joined(separator: " ")), transcriptLines: pottery)
        let draft = DraftText(title: "Pottery Class", summary: (grounded + [framed]).joined(separator: " "),
                              keyPoints: ["The beginning of the conversation is missing."])
        let output = processor.process(draft, transcriptLines: pottery)
        #expect(output.summaryStatements == grounded)
        #expect(output.keyPoints.isEmpty)
        let codes = Set(ReasonCode.allCases.map(\.rawValue))
        #expect(output.corrections.allSatisfy { codes.contains($0) })
        #expect(output.reports.allSatisfy { codes.contains($0.reason) })
        #expect(Set(output.reasonCounts.keys).isSubset(of: codes))
        #expect(output.reasonCounts[code] == 2)
        #expect(output.corrections == baseline.corrections)
        let shown = output.summaryStatements + output.keyPoints + output.uncertainStatements + output.unverifiedStatements
            + output.copiedNeedingRestatement + output.speakerNeedingRestatement.map(\.statement) + [output.summary, output.title]
        for text in shown {
            let lowered = text.lowercased()
            for word in ["transcri", "conversation", "missing", "unclear", "speech"] {
                #expect(!lowered.contains(word), "\(word)")
            }
        }
    }
}
