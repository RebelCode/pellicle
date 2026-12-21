import Testing
import Utilities

struct LineBreakTests {
    @Test func linesOfAParagraphJoinWithSpaces() {
        #expect(ReadingOrder.withoutLineBreaks("one two\nthree\n  four") == "one two three four")
    }

    @Test func paragraphsStayApart() {
        #expect(ReadingOrder.withoutLineBreaks("a\nb\n\nc\nd") == "a b\n\nc d")
    }

    @Test func hyphenatedWordsJoinBackUp() {
        #expect(ReadingOrder.withoutLineBreaks("a long recog-\nnition run") == "a long recognition run")
        #expect(ReadingOrder.withoutLineBreaks("Pellicle 2-\nGo") == "Pellicle 2- Go")
    }

    @Test func singleLineIsUnchanged() {
        #expect(ReadingOrder.withoutLineBreaks("just one line") == "just one line")
        #expect(ReadingOrder.withoutLineBreaks("") == "")
    }
}
