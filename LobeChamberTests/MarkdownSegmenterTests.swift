import XCTest
@testable import LobeChamber

final class MarkdownSegmenterTests: XCTestCase {
    func testSplitsCRLFFencesAndPlainCodeBlocks() {
        let raw = "Hello\r\n```swift\r\nlet x = 1\r\n```\r\nWorld"
        let segments = MarkdownSegmenter.split(raw, isStreaming: false)
        XCTAssertEqual(segments.count, 3)

        if case .markdown(_, let text) = segments[0] {
            XCTAssertEqual(text, "Hello")
        } else { XCTFail("Expected markdown") }

        if case .codeBlock(_, let lang, let code, let incomplete) = segments[1] {
            XCTAssertEqual(lang, "swift")
            XCTAssertEqual(code, "let x = 1")
            XCTAssertFalse(incomplete)
        } else { XCTFail("Expected codeBlock") }

        if case .markdown(_, let text) = segments[2] {
            XCTAssertEqual(text, "World")
        } else { XCTFail("Expected markdown") }
    }

    func testRespectsNestedFourBacktickFenceAndArtifactInsideFence() {
        let raw = """
        ````markdown
        <lobeArtifact type="text/html" title="Demo"><h1>Not rendered</h1></lobeArtifact>
        ```mermaid
        graph TD; A-->B;
        ```
        ````
        """
        let segments = MarkdownSegmenter.split(raw, isStreaming: false)
        XCTAssertEqual(segments.count, 1)
        if case .codeBlock(_, let lang, let code, let incomplete) = segments[0] {
            XCTAssertEqual(lang, "markdown")
            XCTAssertTrue(code.contains("<lobeArtifact"))
            XCTAssertTrue(code.contains("graph TD"))
            XCTAssertFalse(incomplete)
        } else {
            XCTFail("Expected single codeBlock preserving nested fence")
        }
    }

    func testCaseInsensitiveArtifactAndStreamingUnclosed() {
        let closed = #"<LobeArtifact type="image/svg+xml" title="Logo"><svg><circle r="5"/></svg></lobeartifact>"#
        let segments = MarkdownSegmenter.split(closed, isStreaming: false)
        XCTAssertEqual(segments.count, 1)
        if case .widget(_, let kind, let code, let title, let incomplete) = segments[0] {
            XCTAssertEqual(kind, .svg)
            XCTAssertEqual(title, "Logo")
            XCTAssertEqual(code, #"<svg><circle r="5"/></svg>"#)
            XCTAssertFalse(incomplete)
        } else {
            XCTFail("Expected svg widget")
        }

        let unclosed = #"<lobeArtifact type="text/html" title="Chart"><div>loading"#
        let streamingSegs = MarkdownSegmenter.split(unclosed, isStreaming: true)
        XCTAssertEqual(streamingSegs.count, 1)
        if case .widget(_, let kind, _, let title, let incomplete) = streamingSegs[0] {
            XCTAssertEqual(kind, .html)
            XCTAssertEqual(title, "Chart")
            XCTAssertTrue(incomplete)
        } else {
            XCTFail("Expected incomplete html widget")
        }
    }

    func testExtractsDisplayMathOutsideFencesAndSkipsInlineCode() {
        let raw = """
        Inline `$$not_math$$` stays text.

        $$
        E = mc^2
        $$

        And bracket form: \\[a^2 + b^2 = c^2\\]
        """
        let segments = MarkdownSegmenter.split(raw, isStreaming: false)
        let mathWidgets = segments.compactMap { seg -> String? in
            if case .widget(_, .math, let code, _, false) = seg { return code }
            return nil
        }
        XCTAssertEqual(mathWidgets, ["E = mc^2", "a^2 + b^2 = c^2"])
    }

    func testVisualHTMLVsPlainHTMLSnippet() {
        let snippet = "```html\n<span class=\"tag\">hi</span>\n```"
        let snippetSegs = MarkdownSegmenter.split(snippet, isStreaming: false)
        if case .codeBlock(_, let lang, _, _)? = snippetSegs.first {
            XCTAssertEqual(lang, "html")
        } else {
            XCTFail("Small HTML snippet should stay a code block")
        }

        let fullDoc = "```html\n<!DOCTYPE html><html><head><title>Calc</title></head><body>OK</body></html>\n```"
        let docSegs = MarkdownSegmenter.split(fullDoc, isStreaming: false)
        if case .widget(_, .html, _, let title, false)? = docSegs.first {
            XCTAssertEqual(title, "Calc")
        } else {
            XCTFail("Full HTML document should become an html widget")
        }
    }
}
