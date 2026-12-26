namespace AIKeyboard.Core;

public static class ReplyComposer
{
    private static readonly string[] TranslatorLabels = ["translator:", "translation:", "en:", "english:"];

    public static string? LatestIncoming(string context)
    {
        var lines = context.Replace("Visible: ", "\n", StringComparison.OrdinalIgnoreCase)
            .Replace(" | ", "\n").Split('\n', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries);
        for (var i = lines.Length - 1; i >= 0; i--)
        {
            var line = lines[i];
            if (line.StartsWith("me:", StringComparison.OrdinalIgnoreCase) ||
                line.StartsWith("you:", StringComparison.OrdinalIgnoreCase) ||
                TranslatorLabels.Any(label => line.StartsWith(label, StringComparison.OrdinalIgnoreCase)))
                continue;
            if (line.StartsWith("them:", StringComparison.OrdinalIgnoreCase))
            {
                var text = line[5..].Trim();
                if (i + 1 < lines.Length)
                {
                    var label = TranslatorLabels.FirstOrDefault(x => lines[i + 1].StartsWith(x, StringComparison.OrdinalIgnoreCase));
                    if (label != null && !string.IsNullOrWhiteSpace(lines[i + 1][label.Length..]))
                        text = lines[i + 1][label.Length..].Trim();
                }
                return string.IsNullOrWhiteSpace(text) ? null : text;
            }
            if (line.StartsWith("[field:", StringComparison.OrdinalIgnoreCase) ||
                new[] { "app:", "window:", "field:", "focused:", "time:", "timezone:", "location:" }.Any(x => line.StartsWith(x, StringComparison.OrdinalIgnoreCase)))
                continue;
            var colon = line.IndexOf(':');
            if (colon is > 0 and <= 30 && line[..colon].Split(' ').Length <= 3 && !line[..colon].Any(char.IsDigit))
                line = line[(colon + 1)..].Trim();
            if (string.IsNullOrWhiteSpace(line)) continue;
            return line;
        }
        return null;
    }

    public static List<string> Suggestions(string message)
    {
        var m = message.Trim().ToLowerInvariant().Replace('’', '\'');
        if (m.Length == 0) return [];
        bool Has(params string[] values) => values.Any(m.Contains);
        if (m.Contains("money") && Has("food", "eat", "meal"))
            return ["Do you have food now?", "What do you need?", "How much do you need?"];
        if (m.Contains("money") && Has("short", "no money", "not enough", "don't have", "do not have", "need money"))
            return ["I'm sorry to hear that", "What do you need?", "How can I help?"];
        if (Has("like other people", "everyone else is doing", "other people are doing well"))
            return ["Don't compare yourself to them", "You're doing well in your own way", "What do you wish was different?"];
        if (Has("thank you", "thanks", "thx")) return ["You're welcome!", "Anytime!", "No problem"];
        if (m.Contains("good morning")) return ["Good morning", "How did you sleep?", "Hope you slept well"];
        if (Has("where are you", "where should we")) return ["Where do you mean?", "I'm not sure yet", "Can I tell you later?"];
        if (Has("what time", "when should")) return ["What time suits you?", "Let me check", "Can we decide later?"];
        if (Has("are you free")) return ["Yes, I'm free!", "Sorry, I'm busy then.", "What time?"];
        if (m.StartsWith("did ")) return ["Yes, I did", "Not yet", "Let me check"];
        if (m.StartsWith("sorry") || m.Contains("i am sorry")) return ["No worries", "All good", "No problem"];
        if (m is "hello" or "hi" or "hey") return ["Hi! How are you?", "Hey!", "Hi, what's up?"];
        if (m.Contains('?')) return ["Yes", "No", "Not sure"];
        return ["I see", "What do you mean?", "Tell me more"];
    }
}
