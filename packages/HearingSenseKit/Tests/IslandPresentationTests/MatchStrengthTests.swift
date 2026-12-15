import AttentionReplay
import Foundation
import HearingSenseDomain
import IslandPresentation
import Testing

/// The match level: an ordinal level from an uncalibrated score, never a percent or probability.
@Suite struct MatchStrengthTests {
    private func evidence(_ peak: Double, _ windows: Int) -> EventEvidence {
        EventEvidence(supportingWindows: windows, observedWindows: windows, peakScore: ClassifierScore(peak),
                      scoreSum: peak * Double(windows))
    }

    // MARK: - Level

    @Test func thresholds() {
        #expect(MatchStrength.assess(evidence(0.49, 2)) == .faint)
        #expect(MatchStrength.assess(evidence(0.49, 3)) == .moderate)
        #expect(MatchStrength.assess(evidence(0.5, 1)) == .moderate)
        #expect(MatchStrength.assess(evidence(0.69, 9)) == .moderate)
        #expect(MatchStrength.assess(evidence(0.7, 1)) == .strong)
    }

    @Test func theLevelAgreesWithEventQualityAndNeverFallsWithMoreEvidence() {
        let peaks = stride(from: 0.0, through: 1.0, by: 0.05).map { ($0 * 100).rounded() / 100 }
        for (index, peak) in peaks.enumerated() {
            for windows in 0...8 {
                let level = MatchStrength.assess(evidence(peak, windows))
                let quality = EventQuality.assess(evidence(peak, windows))
                #expect((level == .faint) == (quality == .weak), "peak \(peak), \(windows) windows")
                if quality == .strong { #expect(level == .strong) }
                #expect(MatchStrength.assess(evidence(peak, windows + 1)) >= level)
                if index + 1 < peaks.count { #expect(MatchStrength.assess(evidence(peaks[index + 1], windows)) >= level) }
            }
        }
    }

    @Test func wordsAndSegmentsCarryNoNumber() {
        #expect(MatchStrength.allCases.map(\.displayName) == ["Faint match", "Moderate match", "Strong match"])
        #expect(MatchStrength.allCases.map(\.level) == [1, 2, 3])
        #expect(MatchStrength.faint < .moderate && MatchStrength.moderate < .strong)
        for text in MatchStrength.allCases.map(\.displayName) {
            #expect(!text.contains("%"))
            #expect(!text.contains { $0.isNumber })
        }
        #expect(MatchStrength.accessibilityHint.contains("not a probability"))
    }

    @Test func rawValuesRoundTripAndOutOfRangeValuesAreClamped() throws {
        for level in MatchStrength.allCases {
            let data = try JSONEncoder().encode([level])
            #expect(String(decoding: data, as: UTF8.self) == "[\(level.rawValue)]")
            #expect(try JSONDecoder().decode([MatchStrength].self, from: data) == [level])
        }
        #expect(try JSONDecoder().decode([MatchStrength].self, from: Data("[0,9,-4]".utf8)) == [.faint, .strong, .faint])
    }

    // MARK: - Content state

    @Test func contentWithoutALevelKeepsItsFormat() throws {
        var content = IslandContent.listening(since: T.origin)
        let plain = try JSONEncoder().encode(content)
        // Nil is not encoded: plain listening content has the bytes of a build without the field,
        // and such a payload decodes to nil.
        #expect(!String(decoding: plain, as: UTF8.self).contains("matchStrength"))
        #expect(try JSONDecoder().decode(IslandContent.self, from: plain).matchStrength == nil)

        content.mode = .ambient
        content.matchStrength = .moderate
        let encoded = try JSONEncoder().encode(content)
        #expect(String(decoding: encoded, as: UTF8.self).contains(#""matchStrength":2"#))
        #expect(try JSONDecoder().decode(IslandContent.self, from: encoded) == content)

        content.conversation = IslandConversation(phase: .following, title: "Following the conversation",
                                                  detail: String(repeating: "w", count: IslandPolicy.standard.maximumSummaryLength),
                                                  message: "note", since: T.date(3))
        content.sceneTitle = "Music playing"
        #expect(try JSONEncoder().encode(content).count < 1_500)
    }

    // MARK: - Ambient icons

    @Test func theIconStreamFollowsTheLevelWithoutPublishingAChange() {
        var driver = AmbientDriver()
        #expect(driver.stream.currentStrength == nil)
        var dog = sound("dog", 1, at: 2, quality: .moderate)
        driver.send(dog.started())
        #expect(driver.stream.currentStrength == .moderate)
        #expect(driver.changes.count == 1)

        // Better evidence: the level rises, the icon is the same one.
        driver.send(dog.updated(at: T.date(7), quality: .strong))
        #expect(driver.stream.currentStrength == .strong)
        #expect(driver.changes.count == 1)
        #expect(driver.stream.statistics.changes == 1)

        // The icon lingers after its event is gone, and its level with it.
        driver.send(dog.ended(at: T.date(9)))
        var lingered = false
        while let deadline = driver.stream.nextDeadline, driver.stream.current != nil {
            driver.advance(to: T.seconds(deadline))
            if driver.stream.current != nil, driver.stream.trackedCount == 0 {
                lingered = true
                #expect(driver.stream.currentStrength == .strong)
            }
        }
        driver.advance(to: 120)
        #expect(driver.stream.current == nil)
        #expect(driver.stream.currentStrength == nil)
        #expect(lingered)
    }

    @Test func aWeakerSoundOfTheSameKindTakesTheIconWithoutLoweringItsLevel() {
        // Two barks are two events with one icon. The second takes the icon over without a
        // `Change`, so a fall of the level would never be sent to the island.
        var driver = AmbientDriver()
        var first = sound("dog", 1, at: 2)
        driver.send(first.started())
        #expect(driver.stream.currentStrength == .strong)
        driver.send(first.ended(at: T.date(4)))
        // Within the linger of the first.
        var second = sound("dog", 2, at: 6, quality: .moderate)
        driver.send(second.started())
        #expect(driver.changes.count == 1)
        #expect(driver.stream.currentStrength == .strong)
        // Also once the first event is forgotten and only the weaker one is tracked.
        driver.advance(to: 12)
        #expect(driver.stream.trackedCount == 1)
        #expect(driver.stream.current?.kindID == "dog")
        #expect(driver.changes.count == 1)
        #expect(driver.stream.currentStrength == .strong)

        // A new display of the icon starts from its own sound's level.
        driver.send(second.ended(at: T.date(13)))
        driver.advance(to: 120)
        #expect(driver.stream.current == nil)
        #expect(driver.stream.currentStrength == nil)
        driver.send(sound("dog", 3, at: 200, quality: .moderate).started())
        #expect(driver.changes.count == 3)
        #expect(driver.stream.currentStrength == .moderate)
    }

    @Test func aStrongerSoundOfTheSameKindRaisesTheLevelWithoutAChange() {
        var driver = AmbientDriver()
        var first = sound("dog", 1, at: 2, quality: .moderate)
        driver.send(first.started())
        driver.send(first.ended(at: T.date(4)))
        driver.send(sound("dog", 2, at: 6).started())
        #expect(driver.changes.count == 1)
        #expect(driver.stream.currentStrength == .strong)
    }

    @Test func anotherIconStartsFromItsOwnLevel() {
        var driver = AmbientDriver()
        var rain = sound("rain", 1, at: 2)
        driver.send(rain.started())
        #expect(driver.stream.currentStrength == .strong)
        // A newer sound of another kind takes the icon: its level, not the strongest so far.
        driver.send(sound("dog", 2, at: 20, quality: .moderate).started())
        #expect(driver.stream.current?.kindID == "dog")
        #expect(driver.stream.currentStrength == .moderate)
    }

    @Test func theClassifiersSpeechKindGetsAnIconButNoLevel() {
        var driver = AmbientDriver()
        var speech = sound("speech", 1, at: 2)
        driver.send(speech.started())
        #expect(driver.stream.current?.kindID == MatchStrength.speechKindID)
        #expect(driver.stream.currentStrength == nil)
        driver.send(speech.updated(at: T.date(6)))
        #expect(driver.stream.currentStrength == nil)

        // Shouting is a sound of the speech category, matched like any other: it has a level.
        var other = AmbientDriver()
        other.send(sound("shouting", 2, at: 2, quality: .moderate).started())
        #expect(other.stream.current?.category == .speech)
        #expect(other.stream.currentStrength == .moderate)
    }

    @Test func noLevelWithoutAnIconAndNoneAfterTheSession() {
        var never = AmbientDriver()
        var click = sound("small_objects", 1, at: 0, quality: .weak)
        never.send(click.started())
        #expect(never.stream.currentStrength == nil)
        never.send(click.ended(at: T.date(2)))
        never.advance(to: 30)
        #expect(never.stream.currentStrength == nil)

        var driver = AmbientDriver()
        driver.send(sound("rain", 2, at: 1).started())
        #expect(driver.stream.currentStrength == .strong)
        driver.stream.process(.sessionEnded(at: T.date(5)))
        #expect(driver.stream.current == nil)
        #expect(driver.stream.currentStrength == nil)
        driver.stream.process(.sessionStarted(at: T.date(6)))
        #expect(driver.stream.currentStrength == nil)
    }

    // MARK: - Pipeline

    @Test func aRisingLevelIsNeverAnUpdateOfItsOwn() throws {
        var driver = IslandDriver()
        #expect(driver.shown?.matchStrength == nil)  // listening
        var dog = sound("dog", 1, at: 2, quality: .moderate)
        driver.send(.sound(dog.started()))
        // The first ambient update carries the level.
        #expect(driver.updates.count == 1)
        #expect(driver.shown?.mode == .ambient)
        #expect(driver.shown?.matchStrength == .moderate)
        #expect(driver.shown?.redactedSummary.contains("match:moderate") == true)

        let updates = driver.pipeline.statistics.updates
        let notSent = driver.pipeline.statistics.secondaryChangesNotSent
        #expect(driver.send(.sound(dog.updated(at: T.date(7), quality: .strong))).isEmpty)
        driver.advance(to: 12)
        #expect(driver.updates.count == 1)
        #expect(driver.pipeline.statistics.updates == updates)
        #expect(driver.pipeline.statistics.secondaryChangesNotSent > notSent)
        // What the island shows lags, downward only.
        #expect(driver.shown?.matchStrength == .moderate)

        // The next update that is sent anyway carries the current level.
        let state = IslandConversation(phase: .following, title: "Following the conversation", since: T.date(13))
        let next = driver.send(.conversation(state, at: T.date(13)))
        guard case .update(let content, _) = try #require(next.first) else {
            Issue.record("expected an update")
            return
        }
        #expect(content.mode == .ambient)
        #expect(content.matchStrength == .strong)
    }

    @Test func theIslandNeverShowsAHigherLevelThanTheIconHas() throws {
        var driver = IslandDriver()
        var first = sound("dog", 1, at: 2)
        driver.send(.sound(first.started()))
        #expect(driver.shown?.matchStrength == .strong)
        driver.send(.sound(first.ended(at: T.date(4))))
        // A weaker bark takes the icon over within the linger: nothing is sent, and the level of
        // the icon on display is still the one the island shows.
        let second = sound("dog", 2, at: 6, quality: .moderate)
        #expect(driver.send(.sound(second.started())).isEmpty)
        driver.advance(to: 12)
        #expect(driver.updates.count == 1)
        #expect(driver.shown?.mode == .ambient)
        #expect(driver.shown?.matchStrength == .strong)

        // What the next update carries is what the pipeline holds now: the same level.
        let state = IslandConversation(phase: .following, title: "Following the conversation", since: T.date(13))
        guard case .update(let content, _) = try #require(driver.send(.conversation(state, at: T.date(13))).first) else {
            Issue.record("expected an update")
            return
        }
        #expect(content.mode == .ambient)
        #expect(content.symbolName == SoundSymbolCatalog.symbol(for: second.event).name)
        #expect(content.matchStrength == .strong)
    }

    @Test func theSpeechIconCarriesNoLevelOnTheIsland() {
        var driver = IslandDriver()
        driver.send(.sound(sound("speech", 1, at: 2).started()))
        #expect(driver.shown?.mode == .ambient)
        #expect(driver.shown?.symbolName == SoundSymbolCatalog.kindSymbols[MatchStrength.speechKindID])
        #expect(driver.shown?.matchStrength == nil)
        #expect(driver.shown?.redactedSummary.contains("match:") == false)
    }

    @Test func theKeepAliveCarriesTheCurrentLevel() {
        var driver = IslandDriver()
        var rain = sound("rain", 1, at: 5, quality: .moderate)
        driver.send(.sound(rain.started()))
        #expect(driver.shown?.matchStrength == .moderate)
        driver.send(.sound(rain.updated(at: T.date(10), quality: .strong)))
        for time in stride(from: 15.0, through: 700, by: 5) {
            driver.send(.sound(rain.updated(at: T.date(time))))
        }
        #expect(driver.updates.count == 2)
        #expect(driver.pipeline.statistics.keepAlives == 1)
        #expect(driver.shown?.matchStrength == .strong)
    }

    @Test func listeningAndPausedContentCarryNoLevel() {
        var driver = IslandDriver()
        #expect(driver.commands.map(\.content.matchStrength) == [nil])
        driver.send(.sound(sound("rain", 1, at: 2).started()))
        #expect(driver.shown?.matchStrength == .strong)
        driver.send(.sessionPaused(at: T.date(4)))
        #expect(driver.shown?.mode == .paused)
        #expect(driver.shown?.matchStrength == nil)
        driver.send(.sessionStarted(at: T.date(8)))
        #expect(driver.shown?.mode == .listening)
        #expect(driver.shown?.matchStrength == nil)
    }

    @Test func attentionContentTakesTheIntentsLevelButASpeechHeadlineHasNone() {
        var door = intent(1, "Door or knock", priority: .high, at: 3)
        door.matchStrength = .faint
        var driver = IslandDriver()
        driver.send(.intent(door))
        #expect(driver.shown?.mode == .attention)
        #expect(driver.shown?.matchStrength == .faint)
        #expect(driver.shown?.redactedSummary.contains("match:faint") == true)

        // The same episode with a summary beside its icon: the headline is speech, not a
        // classifier match.
        var spoken = intent(2, "Door or knock", priority: .high, at: 3, summary: "Zebra Parade Tonight")
        spoken.matchStrength = .strong
        var settings = IslandSettings.default
        settings.showsSpeechSummaries = true
        var speech = IslandDriver(settings: settings)
        speech.send(.intent(spoken))
        #expect(speech.shown?.headlineIsSpeech == true)
        #expect(speech.shown?.matchStrength == nil)
        let line = speech.shown?.redactedSummary ?? ""
        #expect(!line.contains("match:"))
        #expect(!line.contains("Zebra") && !line.contains("Parade"))

        // With summaries off the generic title is the headline again, and the level applies.
        settings.showsSpeechSummaries = false
        var generic = IslandDriver(settings: settings)
        generic.send(.intent(spoken))
        #expect(generic.shown?.headlineIsSpeech == false)
        #expect(generic.shown?.matchStrength == .strong)
    }

    @Test func theLogLineNamesTheLevelAndNoSpeechText() {
        var settings = IslandSettings.default
        settings.showsSpeechSummaries = true
        var driver = IslandDriver(settings: settings)
        driver.send(.intent(intent(1, "Nearby Speech", priority: .normal, at: 2, expires: 4, category: .speech,
                                   summary: "Zebra Parade Tonight")))
        driver.send(.sound(sound("dog", 1, at: 30, quality: .moderate).started()))
        driver.advance(to: 40)
        let line = driver.shown?.redactedSummary ?? ""
        #expect(driver.shown?.mode == .ambient)
        #expect(line.contains("match:moderate"))
        #expect(!line.contains("Zebra") && !line.contains("Parade") && !line.contains("Tonight"))
        #expect(!line.contains("%"))
    }
}
