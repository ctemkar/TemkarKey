namespace AIKeyboard.Core;

public sealed partial class PersonalHistoryStore
{
    private static string[] SeedSentences() =>
    [
        "I am heading to the office now.",
        "On my way there soon.",
        "Let me know when you are free.",
        "Let me know if you need anything else.",
        "Thanks, sounds good to me!",
        "I'll check and get back to you.",
        "I'm on it, give me a few minutes.",
        "Can you share the latest status?",
        "What is the current status?",            "My WhatsApp number is",
        "Everything looks good on my end.",
        "I'll take a look right now.",
        "Sounds like a good plan.",
        "Sorry for the delay, checking now.",
        "Could you send me the details?",
        "Thank you for the update!"
    ];

    internal List<string> PhraseRowSentences()
    {
        var seeds = new HashSet<string>(SeedSentences(), StringComparer.Ordinal);
        var sentences = new Dictionary<string, (string Display, long Count, double LastUsed)>(StringComparer.OrdinalIgnoreCase);
        lock (_dbLock)
        {
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "SELECT sentence, count, last_used FROM style_sentences;";
            using var reader = cmd.ExecuteReader();
            while (reader.Read())
            {
                var sentence = reader.GetString(0);
                var count = reader.GetInt64(1) - (seeds.Contains(sentence) ? 1 : 0);
                if (count <= 0) continue;
                var lastUsed = reader.GetDouble(2);
                if (sentences.TryGetValue(sentence, out var existing))
                    sentences[sentence] = (lastUsed > existing.LastUsed ? sentence : existing.Display,
                        existing.Count + count, Math.Max(lastUsed, existing.LastUsed));
                else
                    sentences.Add(sentence, (sentence, count, lastUsed));
            }
        }

        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        return sentences.Values.OrderByDescending(s => s.Count).ThenByDescending(s => s.LastUsed)
            .ThenBy(s => s.Display, StringComparer.Ordinal)
            .Select(s => s.Display).Concat(CommonSentences)
            .Where(s => seen.Add(PhraseRowKey(s))).Take(5).ToList();
    }

    private static string PhraseRowKey(string sentence)
    {
        var text = new System.Text.StringBuilder();
        var space = false;
        foreach (var c in sentence.Normalize())
        {
            if (char.IsWhiteSpace(c)) space = text.Length > 0;
            else if (!char.IsPunctuation(c))
            {
                if (space) text.Append(' ');
                text.Append(c);
                space = false;
            }
        }
        return text.ToString();
    }
}
