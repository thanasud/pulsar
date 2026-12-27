import Foundation

/// The output-token ceiling for one coach reply, shared by every provider client (Anthropic, Gemini,
/// OpenAI, Custom, and any gateway fronting them: OpenRouter and friends).
///
/// This is a **ceiling, not a target**. A model stops as soon as it has finished answering, so a larger
/// number does not make an ordinary reply longer, slower, or dearer; it only stops a runaway from
/// costing without bound. A coach answer itself needs roughly 900 tokens; a detailed letter or a long
/// answer in Spanish or German with the Training Studio's context needs two to three times that.
///
/// It sits far above that for one reason: on a **reasoning model** the internal reasoning is emitted as
/// output tokens, billed at the output rate, and spent *before* the first visible word. At 900 the whole
/// budget could be gone before the answer began. That is not hypothetical: it is how this constant came
/// to exist. Google's Gemini 2.5 Pro (which reasons *mandatorily*; it cannot be turned off) cut off
/// mid-sentence about 40 visible tokens in, having burnt the rest on thinking the user paid for and
/// never saw. The ceiling then went to 4096, which a tester's long Spanish answer on Android overran
/// again on 2026-12-16 (the reply stopped mid-sentence with no note). So the ceiling is now 8192 and
/// Gemini 2.5's thinking gets a budget of its own below it (`geminiGenerationConfig`), which leaves the
/// visible answer at least 6000 tokens whatever the model decides to think.
///
/// Kept in its own file, referenced from the per-provider clients, so the reasoning above lives in one
/// place rather than being re-derived at each call site.
enum CoachOutputBudget {
    static var reasoningWithoutAnswerNote: String {
        "*The model spent its whole reply budget on internal reasoning and never got to an answer. "
            + "Ask something narrower, or pick a model that reasons less.*"
    }

    /// Ceiling sent as `max_tokens` / `max_completion_tokens` / `maxOutputTokens`. Leaves a reasoning
    /// model room to think and still answer, while capping a runaway at cents rather than dollars.
    static let maxTokens = 8192

    /// Thinking budget for Gemini 2.5 Pro and Flash, whose default ("dynamic") thinking can spend most of
    /// `maxTokens` before the answer starts. Flash-Lite thinks only when given a budget, so it is left
    /// alone; other Gemini generations take their own default under the larger ceiling.
    static let geminiThinkingBudget = 2048

    /// `generationConfig` for one Gemini request. Annotated `[String: Any]` so the token cap stays an Int
    /// when serialised (an inferred literal becomes `[String: Double]`).
    static func geminiGenerationConfig(model: String, temperature: Double) -> [String: Any] {
        var config: [String: Any] = ["temperature": temperature, "maxOutputTokens": maxTokens]
        if geminiTakesThinkingBudget(model: model) {
            config["thinkingConfig"] = ["thinkingBudget": geminiThinkingBudget]
        }
        return config
    }

    /// Gemini 2.5 Pro and Flash accept a thinking budget; Flash-Lite would start thinking because of one,
    /// and other generations are not assumed to accept the field. Pure.
    static func geminiTakesThinkingBudget(model: String) -> Bool {
        let id = model.lowercased()
        return id.contains("gemini-2.5") && !id.contains("lite")
    }

    /// Appended to a reply that a provider stopped at its output limit, so a cutoff is never silent.
    /// Uses the same words as the ChatGPT path's `response.incomplete` note.
    static var cutoffNote: String {
        "\n\n*" + String(localized: "The reply stopped early") + ".*"
    }

    /// `text` with the cutoff note added when `stoppedAtLimit`. Pure apart from the localised note.
    static func marked(_ text: String, stoppedAtLimit: Bool) -> String {
        stoppedAtLimit ? text + cutoffNote : text
    }
}
