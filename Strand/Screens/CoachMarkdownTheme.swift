import SwiftUI
@preconcurrency import MarkdownUI
import StrandDesign

/// The MarkdownUI theme for Coach replies.
///
/// LLM chat replies (OpenAI / Anthropic / Gemini) arrive as GitHub-flavored
/// Markdown — overwhelmingly bold, bullet/numbered lists, `###` headings, and the
/// occasional table for a weekly plan. This theme renders that set in the Strand look.
///
/// SIZED FOR A PAGE, NOT A BUBBLE. A coach reply is usually several paragraphs, and it is now laid out
/// as content in a reading column rather than inside a speech bubble. That changes what the type has to
/// do: the old sizing kept every heading near body size so a `#` could not shout inside a 560pt bubble,
/// which also meant a structured answer read as one undifferentiated block. With room to breathe, the
/// heading levels are allowed to actually differ, line spacing is set for reading rather than for
/// fitting, and the space between blocks is what carries the structure.
extension Theme {
    /// Builds the coach reply theme from scaled Dynamic Type metrics.
    static func strand(bodySize: CGFloat = 17, headingSize: CGFloat = 20) -> Theme {
        Theme()
            .text {
                ForegroundColor(StrandPalette.textPrimary)
                FontSize(bodySize)
            }
            .strong {
                FontWeight(.semibold)
            }
            .emphasis {
                FontStyle(.italic)
            }
            .code {
                FontFamilyVariant(.monospaced)
                FontSize(.em(0.88))
                ForegroundColor(StrandPalette.accentHover)
                BackgroundColor(StrandPalette.surfaceInset)
            }
            .link {
                ForegroundColor(StrandPalette.accent)
            }
            .heading1 { configuration in
                configuration.label
                    .markdownMargin(top: 20, bottom: 8)
                    .markdownTextStyle {
                        FontWeight(.semibold)
                        FontSize(headingSize)
                        ForegroundColor(StrandPalette.textPrimary)
                    }
            }
            .heading2 { configuration in
                configuration.label
                    .markdownMargin(top: 18, bottom: 6)
                    .markdownTextStyle {
                        FontWeight(.semibold)
                        FontSize(headingSize)
                        ForegroundColor(StrandPalette.textPrimary)
                    }
            }
            .heading3 { configuration in
                configuration.label
                    .markdownMargin(top: 16, bottom: 6)
                    .markdownTextStyle {
                        FontWeight(.semibold)
                        FontSize(bodySize)
                        ForegroundColor(StrandPalette.textPrimary)
                    }
            }
            .heading4 { configuration in
                configuration.label
                    .markdownMargin(top: 14, bottom: 4)
                    .markdownTextStyle {
                        FontWeight(.semibold)
                        FontSize(bodySize)
                        ForegroundColor(StrandPalette.textPrimary)
                    }
            }
            .heading5 { configuration in
                configuration.label
                    .markdownMargin(top: 12, bottom: 4)
                    .markdownTextStyle {
                        FontWeight(.semibold)
                        FontSize(bodySize)
                        ForegroundColor(StrandPalette.textPrimary)
                    }
            }
            .heading6 { configuration in
                configuration.label
                    .markdownMargin(top: 12, bottom: 4)
                    .markdownTextStyle {
                        FontWeight(.semibold)
                        FontSize(bodySize)
                        ForegroundColor(StrandPalette.textPrimary)
                    }
            }
            // Extra line spacing keeps Thai vowel and tone marks clear of neighbouring lines.
            .paragraph { configuration in
                configuration.label
                    .relativeLineSpacing(.em(0.35))
                    .markdownMargin(top: 0, bottom: 12)
            }
            .listItem { configuration in
                configuration.label
                    .relativeLineSpacing(.em(0.30))
                    .markdownMargin(top: 8)
            }
            .blockquote { configuration in
                configuration.label
                    .padding(.leading, 12)
                    .markdownTextStyle {
                        ForegroundColor(StrandPalette.textSecondary)
                    }
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(StrandPalette.accent.opacity(0.6))
                            .frame(width: 3)
                    }
                    .markdownMargin(top: 4, bottom: 8)
            }
            .codeBlock { configuration in
                ScrollView(.horizontal) {
                    configuration.label
                        .relativeLineSpacing(.em(0.2))
                        .markdownTextStyle {
                            FontFamilyVariant(.monospaced)
                            FontSize(.em(0.88))
                        }
                        .padding(10)
                }
                .scrollIndicators(.hidden)
                .background(StrandPalette.surfaceInset)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .noopRestingRim())
                .markdownMargin(top: 4, bottom: 8)
            }
            .thematicBreak {
                StrandPalette.hairline
                    .frame(height: 1)
                    .markdownMargin(top: 10, bottom: 10)
            }
            .table { configuration in
                let wide = Self.markdownTableColumnCount(configuration.content.renderMarkdown()) >= 3
                Group {
                    if wide {
                        ScrollView(.horizontal, showsIndicators: true) {
                            configuration.label
                                .fixedSize(horizontal: true, vertical: true)
                        }
                    } else {
                        configuration.label
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .markdownTableBorderStyle(.init(color: StrandPalette.hairline))
                .markdownTableBackgroundStyle(
                    .alternatingRows(Color.clear, StrandPalette.surfaceInset)
                )
                .markdownMargin(top: 4, bottom: 8)
            }
            .tableCell { configuration in
                configuration.label
                    .markdownTextStyle {
                        if configuration.row == 0 {
                            FontWeight(.semibold)
                        }
                        FontSize(.em(0.9))
                    }
                    .frame(minWidth: 96, maxWidth: 220, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 5)
                    .padding(.horizontal, 10)
                    .relativeLineSpacing(.em(0.2))
            }
    }

    private static func markdownTableColumnCount(_ markdown: String) -> Int {
        guard let firstLine = markdown.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true).first else {
            return 0
        }
        var line = firstLine.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("|") { line.removeFirst() }
        if line.hasSuffix("|") { line.removeLast() }
        guard !line.isEmpty else { return 0 }
        return line.split(separator: "|", omittingEmptySubsequences: false).count
    }
}
