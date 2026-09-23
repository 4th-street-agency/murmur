import Foundation
import Testing
@testable import Refinery

private func spoken(_ text: String) -> String {
    SpokenPunctuationRule.apply(text, commands: SpokenPunctuationRule.defaults)
}

@Test func periodBecomesAFullStopAttachedToTheWordBeforeIt() {
    #expect(spoken("ship it period") == "ship it.")
}

@Test func commaAttachesTooAndTheSentenceCarriesOn() {
    #expect(spoken("first comma then second") == "first, then second")
}

@Test func aTwoWordCommandIsMatchedWhole() {
    #expect(spoken("are we ready question mark") == "are we ready?")
}

@Test func newLineBreaksTheLine() {
    #expect(spoken("thanks new line Isaac") == "thanks \n Isaac")
}

@Test func severalCommandsInOneTake() {
    #expect(spoken("ship it period can you check question mark") == "ship it. can you check?")
}

// MARK: - The words that are not commands

@Test func aPeriodOfTimeIsNotAFullStop() {
    // The phrase this rule exists to not break.
    #expect(spoken("that took a period of time") == "that took a period of time")
}

@Test func aDeterminerInFrontMakesItANoun() {
    #expect(spoken("the comma is wrong") == "the comma is wrong")
    #expect(spoken("every colon matters") == "every colon matters")
}

@Test func ofBehindItMakesItANounToo() {
    #expect(spoken("a period of silence") == "a period of silence")
}

@Test func ofCatchesWhatTheDeterminerListDoesNot() {
    // A possessive is not in the determiner list and does not need to be: what follows
    // the word is enough to say it is a thing. Without this, "my period of leave" comes
    // out as "my. of leave".
    #expect(spoken("my period of leave was approved") == "my period of leave was approved")
    #expect(spoken("their colon of choice") == "their colon of choice")
}

@Test func aLongerCommandWinsOverOneThatStartsTheSameWay() {
    // Only matters once two commands share a first word, which happens as soon as anyone
    // adds one of their own. Shortest-first would take "new" and leave "line" behind.
    let commands = [
        PunctuationCommand(spoken: "new", mark: "*"),
        PunctuationCommand(spoken: "new line", mark: "\n"),
    ]
    #expect(SpokenPunctuationRule.apply("thanks new line Isaac", commands: commands)
        == "thanks \n Isaac")
}

@Test func theSameWordIsStillACommandWhenItIsUsedAsOne() {
    // The guard must not be so eager that it refuses the ordinary case.
    #expect(spoken("we are done period") == "we are done.")
}

@Test func anOrdinaryWordThatMerelyContainsACommandIsLeftAlone() {
    #expect(spoken("periodic checks") == "periodic checks")
    #expect(spoken("colonial history") == "colonial history")
}

// MARK: - What it refuses to do twice

@Test func aMarkIsNotStackedOnPunctuationThatIsAlreadyThere() {
    // A speaker who says "period" after the recogniser already heard one.
    #expect(spoken("we are done. period") == "we are done.")
}

@Test func twoCommandsInARowGiveOneMark() {
    #expect(spoken("done period period") == "done.")
}

// MARK: - Edges

@Test func aTakeThatIsOnlyACommandStillProducesTheMark() {
    #expect(spoken("period") == ".")
}

@Test func emptyTextIsUntouched() {
    #expect(spoken("") == "")
}

@Test func noCommandsMeansNoChange() {
    #expect(SpokenPunctuationRule.apply("ship it period", commands: []) == "ship it period")
}

@Test func aCommandAtTheVeryStartHasNoWordToAttachTo() {
    // Nothing in front of it, so the mark stands on its own rather than crashing.
    #expect(spoken("period ship it") == ". ship it")
}

@Test func everyDefaultCommandProducesItsOwnMark() {
    // The list and the rule have to agree, or a command in settings does nothing.
    for command in SpokenPunctuationRule.defaults {
        let result = SpokenPunctuationRule.apply("x \(command.spoken) y", commands: [command])
        #expect(result.contains(command.mark), "\(command.spoken) produced \(result)")
    }
}
