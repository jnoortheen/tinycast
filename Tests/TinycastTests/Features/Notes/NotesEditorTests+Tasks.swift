import AppKit
import Testing
@testable import Tinycast

extension NotesSuite.NotesEditorTests {
    private static let fencedTasks = "- [ ] 🧑🏽‍💻 first\n* [X] done\n```md\n- [ ] code\n```\n~~~\n- [x] code\n~~~"

    @Test func fencedTasksStayLiteralAndTaskContentPreservesUnicode() throws {
        let source = Self.fencedTasks
        let tasks = NoteMarkdownParser.parse(source).lines.filter {
            if case .task = $0.kind { return true }
            return false
        }

        try #require(tasks.count == 2)
        #expect(tasks.last?.kind == .task(checked: true))
        let first = try #require(tasks.first)
        #expect((source as NSString).substring(with: first.contentRange) == "🧑🏽‍💻 first")
    }

    private static var todayISO: String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        return String(format: "%04d-%02d-%02d", parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1)
    }

    @Test func incompleteAndInlineBoxesStayLiteralWhileCompactTasksParse() {
        let literal = NoteMarkdownParser.parse("inline - [ ] task\n-[]noSpace\n- [q] task")
        #expect(
            literal.lines.allSatisfy {
                if case .task = $0.kind { return false }
                return true
            })
        let compact = NoteMarkdownParser.parse("-[] task\n- [] task")
        #expect(compact.lines.map(\.kind) == [.task(checked: false), .task(checked: false)])
    }

    @Test func indentedCRLFTaskKeepsItsCheckboxOffset() throws {
        let lines = NoteMarkdownParser.parse("hello\r\n  + [ ] task\r\n").lines
        try #require(lines.count == 3)
        #expect(lines[1].checkboxRange == NSRange(location: 11, length: 3))
    }

    @Test func copyingRenderedTasksPreservesTheirOriginalMarkdown() throws {
        let source = Self.fencedTasks
        let editor = try EditorFixture(source: source, rendering: true, id: "Tasks.md")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        #expect(editor.text.string == source)
        editor.text.selectAll(nil)

        #expect(editor.copy(to: board))
        #expect(board.string(forType: .string) == source)
    }

    @Test func clickingATaskCheckboxIsUndoableAndReturnContinuesItUnchecked() throws {
        let source = Self.fencedTasks
        let today = Self.todayISO
        let editor = try EditorFixture(source: source, rendering: true, id: "Tasks.md")
        let caret = try editor.range(of: "* [X] done").upperBound
        editor.caret(at: caret)
        let fragments = try editor.fragments()
        let first = try #require(fragments[0] as? NoteBlockLayoutFragment)
        let box = editor.checkboxFrame(first)

        #expect(editor.text.toggleTask(atContainerPoint: CGPoint(x: box.midX, y: box.midY)))
        let expectedFirstChecked = "* [X] done\n- [x] 🧑🏽‍💻 first (closed: \(today))"
        #expect(editor.changes.sources.last?.hasPrefix(expectedFirstChecked) == true)
        #expect(editor.text.selectedRange() == NSRange(location: "* [X] done".utf16.count, length: 0))
        editor.undo.undo()
        #expect(editor.text.string == source)
        editor.undo.redo()
        #expect(editor.text.string.hasPrefix(expectedFirstChecked))

        editor.caret(at: try editor.range(of: "first").upperBound)
        editor.text.insertNewline(nil)
        #expect(editor.text.string.contains("first (closed: \(today))\n- [ ]  (created: \(today))\n"))
        editor.text.insertNewline(nil)
        #expect(editor.text.string.contains("first (closed: \(today))\n\n"))
    }

    @Test func secondCheckboxChangesOnlyItsStateAndLeavesCaretAndRevealAlone() throws {
        let source = "- [ ] first\n- [ ] second\nend"
        let today = Self.todayISO
        let editor = try EditorFixture(source: source, rendering: true, id: "Boxes.md", epoch: 2)
        let caret = NSRange(location: source.utf16.count, length: 0)
        editor.caret(at: caret.location)
        let fragments = try editor.fragments()
        let secondOffset = try editor.range(of: "- [ ] second").location
        let second = try #require(fragments[secondOffset] as? NoteBlockLayoutFragment)
        let frame = editor.checkboxFrame(second)
        let center = CGPoint(x: frame.midX, y: frame.midY)

        let closedSuffix = " (closed: \(today))"
        #expect(editor.text.toggleTask(atContainerPoint: center))
        #expect(editor.text.string == "- [ ] first\n- [x] second\(closedSuffix)\nend")
        #expect(
            editor.text.selectedRange()
                == NSRange(location: caret.location + closedSuffix.utf16.count, length: 0))
        #expect(!editor.coordinator.renderer.revealed.contains(1))
        editor.undo.undo()
        #expect(editor.text.string == source)
        #expect(!editor.text.toggleTask(atContainerPoint: CGPoint(x: center.x + 60, y: center.y)))
    }

    @Test func spaceAfterPreloadedBracketsPublishesTaskMarkdown() throws {
        let today = Self.todayISO
        let editor = try EditorFixture(source: "[]", rendering: true, id: "Tasks.md")
        editor.caret(at: 2)

        editor.type(" ")

        let expected = "- [ ]  (created: \(today))"
        #expect(editor.text.string == expected)
        #expect(editor.changes.sources.last == expected)
    }

    @Test func spaceAfterBracketsPublishesTaskMarkdownAndKeepsFollowingTextVisible() throws {
        let today = Self.todayISO
        let editor = try EditorFixture(rendering: true, id: "Tasks.md")
        editor.type("[]")
        editor.type(" ")
        let emptyTask = "- [ ]  (created: \(today))"
        #expect(editor.text.string == emptyTask)
        #expect(editor.changes.sources.last == emptyTask)

        editor.type("new")
        #expect(editor.text.string == "- [ ] new (created: \(today))")
        #expect(editor.color(at: 6) == NoteMarkdownStyler.literal[.foregroundColor] as? NSColor)
    }

    @Test func compactDashBracketsTodoWorkflowAndLiteralMode() throws {
        let today = Self.todayISO
        let editor = try EditorFixture(rendering: true, id: "Todo.md")
        editor.type("-[]")
        editor.type(" ")
        editor.type("first")
        editor.text.insertNewline(nil)
        editor.type("second")

        #expect(
            editor.text.string
                == "- [ ] first (created: \(today))\n- [ ] second (created: \(today))")

        editor.undo.endUndoGrouping()
        editor.undo.beginUndoGrouping()

        let fragments = try editor.fragments()
        let first = try #require(fragments[0] as? NoteBlockLayoutFragment)
        let box = editor.checkboxFrame(first)
        #expect(editor.text.toggleTask(atContainerPoint: CGPoint(x: box.midX, y: box.midY)))
        #expect(
            editor.text.string
                == "- [ ] second (created: \(today))\n- [x] first (created: \(today), closed: \(today))"
        )

        editor.undo.undo()
        #expect(
            editor.text.string
                == "- [ ] first (created: \(today))\n- [ ] second (created: \(today))")

        let literalEditor = try EditorFixture(rendering: false, id: "Literal.md")
        literalEditor.type("-[] raw")
        #expect(literalEditor.text.string == "-[] raw")
    }

    @Test func bracketsInsideAnOpenFenceStayLiteralAndSwitchingNotesClearsUndo() throws {
        let editor = try EditorFixture(source: Self.fencedTasks, rendering: true, id: "Tasks.md")
        editor.text.selectAll(nil)
        editor.type("```\n[]")
        editor.type(" ")
        #expect(editor.text.string == "```\n[] ")

        editor.install(source: "plain", id: "Other.md", epoch: 2)
        #expect(!editor.undo.canUndo)
    }

    @Test func editingTaskAndCodeLinesKeepsTheCorrectDecorations() throws {
        let editor = try EditorFixture(source: Self.taskEditsSource, rendering: true, id: "Edits.md")
        editor.caret(at: 11)
        editor.type(" longer")
        editor.caret(at: editor.length)

        #expect(try editor.hasTaskDecoration(for: "- [ ]    "))
        #expect(try !editor.hasTaskDecoration(for: "literal"))

        editor.text.insertText("code", replacementRange: try editor.range(of: "literal"))
        #expect(try !editor.hasTaskDecoration(for: "- [ ] code"))
        editor.undo.undo()
        #expect(editor.text.string.contains("literal"))

        editor.text.insertText("plain", replacementRange: try editor.range(of: "```"))
        editor.caret(at: 0)
        #expect(try editor.hasTaskDecoration(for: "- [ ] literal"))
        editor.undo.undo()
        editor.caret(at: 0)
        #expect(try !editor.hasTaskDecoration(for: "- [ ] literal"))
    }

    @Test func typingATaskAtTheEndOfAnOpenFenceStaysLiteral() throws {
        let editor = try EditorFixture(source: Self.taskEditsSource, rendering: true, id: "Edits.md")
        editor.text.selectAll(nil)
        editor.type("```\n")
        editor.type("- [ ] hidden")
        editor.caret(at: 0)
        #expect(try !editor.hasTaskDecoration(for: "hidden"))
    }

    private static let taskEditsSource = "- [ ] first\n- [ ]    \n```\n- [ ] literal\n```\n- [x] last"
}

private extension EditorFixture {
    func hasTaskDecoration(for string: String) throws -> Bool {
        let lineStart = try (text.string as NSString).lineRange(for: range(of: string)).location
        if case .task = decoration(at: lineStart)?.shape { return true }
        return false
    }
}
