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

    func testEscapedBackslashDoesNotCloseDisplayMath() {
        let raw = #"\[ x \\] + y \]"#
        let segments = MarkdownSegmenter.split(raw, isStreaming: false)
        XCTAssertEqual(segments.count, 1)
        if case .widget(_, .math, let code, _, false) = segments[0] {
            XCTAssertEqual(code, #"x \\] + y"#)
        } else {
            XCTFail("Expected single math widget preserving escaped \\\\]")
        }
    }

    func testProtectInlineMathRespectsCodeAndIgnoresDollarSigns() {
        let raw = """
        Price is $5 or US$10 and ${val}. Math \\(x^2 + 1\\), escaped \\\\(lit\\\\), empty \\(\\), code `\\(in_code\\)`, nested \\(a \\\\) b\\).
        ```tex
        \\(fenced\\)
        ```
        """
        let result = MarkdownSegmenter.protectInlineMath(raw)
        XCTAssertEqual(result.tokens.count, 2)
        XCTAssertTrue(result.tokens.values.contains("x^2 + 1"))
        XCTAssertTrue(result.tokens.values.contains(#"a \\) b"#))
        XCTAssertTrue(result.protected.contains("$5"))
        XCTAssertTrue(result.protected.contains("US$10"))
        XCTAssertTrue(result.protected.contains("${val}"))
        XCTAssertTrue(result.protected.contains(#"\\(lit\\)"#))
        XCTAssertTrue(result.protected.contains(#"\(\)"#))
        XCTAssertTrue(result.protected.contains(#"`\(in_code\)`"#))
        XCTAssertTrue(result.protected.contains("\n```tex\n\\(fenced\\)\n```"))
        for (token, _) in result.tokens {
            XCTAssertTrue(result.protected.contains(token))
        }
    }

    func testHtmFenceAliasLowercaseAttrsAndCJKBold() {
        let htm = "```htm\n<!DOCTYPE html><html><head><title>Alias</title></head><body>Hi</body></html>\n```"
        let htmSegs = MarkdownSegmenter.split(htm, isStreaming: false)
        if case .widget(_, .html, _, let title, false)? = htmSegs.first {
            XCTAssertEqual(title, "Alias")
        } else {
            XCTFail("Expected htm fence alias to become an html widget")
        }

        let upperAttrs = #"<lobeArtifact TYPE="image/svg+xml" TITLE="Badge"><svg/></lobeArtifact>"#
        let attrSegs = MarkdownSegmenter.split(upperAttrs, isStreaming: false)
        if case .widget(_, .svg, _, let title, false)? = attrSegs.first {
            XCTAssertEqual(title, "Badge")
        } else {
            XCTFail("Expected lowercase attribute keys to parse TYPE and TITLE")
        }

        let s = MarkdownSegmenter.emphasisBoundarySentinel
        let boldFixed = MarkdownSegmenter.normalizeCJKBoldBoundaries("前文**「中文」**后续 `**「代码」**`")
        XCTAssertTrue(boldFixed.contains("前文\(s) **「中文」** \(s)后续"))
        XCTAssertTrue(boldFixed.contains("`**「代码」**`"))
    }

    func testCJKBoldBoundariesParseToStrongInSwiftMarkdown() {
        let cases: [(input: String, expectedStrongs: [String], expectedPlain: String)] = [
            (
                "我的结论：**“双骄”是成立的，但它是一个时代叙事，不是一场平局。** 梅西更强在质量与全能",
                ["“双骄”是成立的，但它是一个时代叙事，不是一场平局。"],
                "我的结论：“双骄”是成立的，但它是一个时代叙事，不是一场平局。 梅西更强在质量与全能"
            ),
            (
                "前文**「中文」**后续",
                ["「中文」"],
                "前文「中文」后续"
            ),
            (
                "所谓**“双骄”**是指",
                ["“双骄”"],
                "所谓“双骄”是指"
            ),
            (
                "- **核心结论（2026）：**梅西领先",
                ["核心结论（2026）："],
                "核心结论（2026）：梅西领先"
            ),
            (
                "达到**100%**纯度与**C++**性能",
                ["100%", "C++"],
                "达到100%纯度与C++性能"
            ),
            (
                "多个**“A”**和**《B》**并行",
                ["“A”", "《B》"],
                "多个“A”和《B》并行"
            ),
            (
                "保留`**“代码”**`与\\*\\*转义\\*\\*",
                [],
                "保留**“代码”**与**转义**"
            ),
            (
                "测试**“含`code`引用”**后续",
                ["“含code引用”"],
                "测试“含code引用”后续"
            ),
        ]

        for item in cases {
            let parsed = MarkdownProseProbe.parseStrongTextsAndPlain(item.input)
            XCTAssertEqual(parsed.strongs, item.expectedStrongs, "Failed strong AST for: \(item.input)")
            XCTAssertEqual(parsed.plain, item.expectedPlain, "Failed plain text for: \(item.input)")
            XCTAssertFalse(parsed.plain.contains(MarkdownSegmenter.emphasisBoundarySentinel))
            if !item.expectedStrongs.isEmpty {
                XCTAssertFalse(parsed.plain.contains("**"), "Raw ** leaked for: \(item.input)")
            }
        }
    }
}
