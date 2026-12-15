import Attention
import AttentionReplay
import Foundation
import HearingSenseDomain
import Testing

/// The match level in attention intents: supplied by the engine, because the intent reaches the
/// presentation pipeline before the sound update of the same event does.
@Suite struct MatchStrengthAttentionTests {
    @Test func aSoundLedEpisodeCarriesTheLevelOfItsEvidence() throws {
        for (quality, expected) in [(EventQuality.strong, MatchStrength.strong), (.moderate, .moderate), (.weak, .faint)] {
            var driver = EngineDriver(mode: .balanced)
            let (event, decisions) = driver.start("door", at: 0, quality: quality)
            #expect(MatchStrength.assess(event.event.evidence) == expected)
            let shown = try #require(decisions.last { $0.intent != nil }, "\(quality)")
            #expect(shown.intent?.action == .present)
            #expect(shown.intent?.matchStrength == expected)
            #expect(shown.event.matchStrength == expected)
            // Thin evidence is worded as uncertain; the level says "faint" beside it.
            #expect(shown.intent?.isUncertain == (quality == .weak))
        }
    }

    @Test func aRisingLevelCreatesNoIntentAndTravelsWithTheNextOne() throws {
        var driver = EngineDriver(mode: .balanced)
        var (event, decisions) = driver.start("door", at: 0, quality: .moderate)
        #expect(decisions.last?.intent?.matchStrength == .moderate)

        let better = driver.send(.sound(event.updated(at: EngineDriver.date(3), quality: .strong)))
        #expect(MatchStrength.assess(event.event.evidence) == .strong)
        #expect(better.allSatisfy { $0.intent == nil })

        var later = driver.send(.sound(event.ended(at: EngineDriver.date(5))))
        later += driver.advance(to: 120)
        let next = try #require(later.compactMap(\.intent).first)
        #expect(next.matchStrength == .strong)
    }

    @Test func speechLedAndGoalMatchEpisodesCarryNoLevel() throws {
        var driver = EngineDriver(mode: .balanced)
        var speech = driver.speech(at: 0)
        driver.send(.speech(speech.detected(at: EngineDriver.date(0))))
        driver.send(.speech(speech.final("we are out of milk", at: EngineDriver.date(3))))
        let shown = try #require(driver.send(.speech(speech.summary("Out Of Milk", at: EngineDriver.date(5),
                                                                    category: .casualConversation))).last)
        #expect(shown.intent?.action == .present)
        #expect(shown.intent?.matchStrength == nil)
        #expect(shown.event.matchStrength == nil)

        var goals = EngineDriver(mode: .balanced)
        let matched = goals.send(.semantic(SemanticAttentionSignal(
            goalID: UUID(), headline: "exam postponed until Friday", statement: "The exam has been postponed until Friday.",
            date: EngineDriver.date(5))))
        let intent = try #require(matched.compactMap(\.intent).first)
        #expect(intent.matchStrength == nil)
    }

    @Test func anEpisodesLevelDoesNotFallWhenItsOldestSoundsAreForgotten() throws {
        // One strong knock, then more moderate ones than an episode remembers
        // (`maximumSourcesPerEpisode`): the strong one is trimmed from the episode's sounds. A fall
        // would create no intent, so the island would keep the higher level.
        var driver = EngineDriver(mode: .balanced)
        let first = try #require(driver.brief("door", at: 0, quality: .strong).last { $0.intent != nil })
        #expect(first.event.matchStrength == .strong)
        let repeats = AttentionConfiguration.standard.maximumSourcesPerEpisode + 2
        for index in 1...repeats {
            driver.brief("door", at: TimeInterval(index) * 6, quality: .moderate)
        }
        let last = try #require(driver.decisions.last { $0.event.id == first.event.id })
        #expect(last.event.occurrences == repeats + 1)
        #expect(last.event.sources.count == AttentionConfiguration.standard.maximumSourcesPerEpisode)
        #expect(last.event.matchStrength == .strong)
    }

    @Test func theClassifiersSpeechKindIsTheOneTheEngineHandlesAsSpeech() {
        // The icon channel and the home screen give this kind no level; the id is written twice
        // because HearingSenseDomain cannot import Attention.
        #expect(MatchStrength.speechKindID == AttentionConfiguration.speechKindID)
    }

    @Test func theLevelIsNotEncoded() throws {
        var driver = EngineDriver(mode: .balanced)
        let shown = try #require(driver.start("door", at: 0).decisions.last { $0.intent != nil })
        #expect(shown.intent?.matchStrength == .strong)
        let encoder = JSONEncoder()
        for data in [try encoder.encode(shown), try encoder.encode(shown.event), try encoder.encode(shown.intent)] {
            #expect(!String(decoding: data, as: UTF8.self).contains("matchStrength"))
        }
        // Exported decisions keep their format; a decoded intent has no level.
        let decoded = try JSONDecoder().decode(AttentionPresentationIntent.self, from: encoder.encode(shown.intent))
        #expect(decoded.matchStrength == nil)
    }
}
