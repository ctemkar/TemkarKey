using Microsoft.Data.Sqlite;

namespace AIKeyboard.Core;

/// Round 5/6 accuracy features ported from the Mac/iOS/Android keyboards: general typo
/// correction, autocorrect support, corrected-word context, personal-history leak gate.
public sealed partial class PersonalHistoryStore
{
    private static readonly Dictionary<string, string> CommonTypoCorrections = new(StringComparer.OrdinalIgnoreCase)
    {
        ["teh"] = "the", ["hte"] = "the", ["becuase"] = "because", ["recieve"] = "receive",
        ["definately"] = "definitely", ["seperate"] = "separate", ["untill"] = "until", ["wich"] = "which",
        ["tommorow"] = "tomorrow", ["beleive"] = "believe", ["freind"] = "friend", ["wiht"] = "with"
    };

    private static readonly Dictionary<string, string> ContractionFixes = new(StringComparer.OrdinalIgnoreCase)
    {
        ["dont"] = "don't", ["didnt"] = "didn't", ["doesnt"] = "doesn't", ["isnt"] = "isn't", ["wasnt"] = "wasn't",
        ["werent"] = "weren't", ["arent"] = "aren't", ["havent"] = "haven't", ["hasnt"] = "hasn't", ["hadnt"] = "hadn't",
        ["couldnt"] = "couldn't", ["shouldnt"] = "shouldn't", ["wouldnt"] = "wouldn't", ["cant"] = "can't", ["wont"] = "won't",
        ["im"] = "I'm", ["ive"] = "I've", ["youre"] = "you're", ["youve"] = "you've", ["youll"] = "you'll",
        ["theyre"] = "they're", ["theyve"] = "they've", ["thats"] = "that's", ["whats"] = "what's", ["theres"] = "there's",
        ["aint"] = "ain't", ["alot"] = "a lot"
    };

    private static readonly HashSet<string> ProtectedWords = new(StringComparer.OrdinalIgnoreCase)
    {
        "lol", "lmao", "omg", "btw", "idk", "tbh", "imo", "brb", "ttyl", "pls", "plz", "ok", "okay", "ya", "yea", "nah",
        "haha", "hehe", "hmm", "gonna", "wanna", "gotta", "kinda", "dunno", "yep", "nope", "bro", "wifi", "app", "apps",
        "emoji", "ios", "android", "mac", "iphone", "google", "gmail", "whatsapp", "zoom", "uber", "grab", "ai", "api",
        "url", "github", "danang", "pattaya", "jomtien", "binance", "crypto", "windows", "outlook",
        "kya", "hai", "nahi", "haan", "acha", "theek", "kaise", "kuch", "bhi", "aur", "yaar", "bhai", "abhi", "tha", "thi"
    };

    public static readonly HashSet<string> ValidTwoLetterWords = new(StringComparer.OrdinalIgnoreCase)
    {
        "a", "i", "am", "an", "as", "at", "be", "by", "do", "go", "he", "hi", "if", "in", "is", "it", "me",
        "my", "no", "of", "oh", "ok", "on", "or", "so", "to", "up", "us", "we", "ya", "yo", "ah", "eh", "uh"
    };

    // Lazy: CommonEnglishWords lives in the other partial file and may not be initialised yet.
    private static HashSet<string>? _commonWordsSet;
    private static HashSet<string> CommonWordsSet => _commonWordsSet ??= new(CommonEnglishWords, StringComparer.OrdinalIgnoreCase);

    private readonly object _rejectLock = new();
    private HashSet<string>? _rejected;
    private string RejectedPath => Path.Combine(Path.GetDirectoryName(DatabasePath) ?? ".", "rejected_autocorrections.txt");

    private HashSet<string> Rejected
    {
        get
        {
            lock (_rejectLock)
            {
                if (_rejected == null)
                {
                    _rejected = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                    try { if (File.Exists(RejectedPath)) foreach (var l in File.ReadAllLines(RejectedPath)) if (l.Trim().Length > 0) _rejected.Add(l.Trim()); } catch { }
                }
                return _rejected;
            }
        }
    }

    public int UserWordCount(string word)
    {
        lock (_dbLock)
        {
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "SELECT COALESCE(SUM(count), 0) FROM ngrams WHERE lower(word) = $w;";
            cmd.Parameters.AddWithValue("$w", word.ToLowerInvariant());
            return Convert.ToInt32(cmd.ExecuteScalar());
        }
    }

    private bool IsDictionaryOrProtected(string lower) =>
        CommonWordsSet.Contains(lower) || TypoCorrector.Shared.Contains(lower) || ProtectedWords.Contains(lower) || Rejected.Contains(lower);

    public bool IsOverrideCorrection(string word) =>
        CommonTypoCorrections.ContainsKey(word) || ContractionFixes.ContainsKey(word);

    /// <summary>A real word the user meant: dictionary, protected, refused correction, or typed twice.</summary>
    public bool IsValidWord(string word)
    {
        var lower = word.Trim().ToLowerInvariant();
        if (lower.Length > 0 && UserVocabHas(lower)) return true;
        if (lower.Length == 0 || IsOverrideCorrection(lower)) return false;
        if (IsDictionaryOrProtected(lower)) return true;
        return UserWordCount(lower) >= 2;
    }

    /// <summary>Known word for suggestion purposes: common dictionary words ("quite") count even
    /// if never typed; typos the history learned by mistake ("adn") do not.</summary>
    /// <summary>Whether to offer the typed letters themselves as the first suggestion: only a real
    /// word being finished ("be", "quite"), never a fragment from the frequency list ("th", "wh",
    /// "hel", "pro", "bec") when a longer word is more common.</summary>
    public bool ShouldEchoTypedWord(string word)
    {
        var lower = word.Trim().ToLowerInvariant();
        if (lower.Length == 0 || !IsKnownWord(lower)) return false;
        var inCommonSet = CommonWordsSet.Contains(lower);
        if (lower.Length <= 3 && !inCommonSet && !ValidTwoLetterWords.Contains(lower)) return false;
        var own = TypoCorrector.Shared.Rank(lower) ?? int.MaxValue;
        if (inCommonSet || (lower.Length >= 4 && own < 1500)) return true; // "than" even though "thanks" is common
        var longer = TypoCorrector.Shared.BestCompletionRank(lower);
        if (longer.HasValue && longer.Value < own) return false;
        return true;
    }

    public bool IsKnownWord(string word)
    {
        var lower = word.Trim().ToLowerInvariant();
        if (lower.Length > 0 && UserVocabHas(lower)) return true;
        if (lower.Length == 0 || CommonTypoCorrections.ContainsKey(lower)) return false;
        if (CommonWordsSet.Contains(lower) || TypoCorrector.Shared.IsCommonWord(lower) || ProtectedWords.Contains(lower)) return true;
        if (TypoCorrection(lower) != null) return false;
        return UserWordCount(lower) > 0;
    }

    /// <summary>Typo fix: override map, then contractions (finished words only), then the general
    /// corrector when the word is not a real word and the best candidate is a clear winner.</summary>
    public string? TypoCorrection(string word, bool isPartial = false)
    {
        var lower = word.Trim().ToLowerInvariant();
        // Never autocorrect a word he has typed before.
        if (UserVocabHas(lower)) return null;
        if (CommonTypoCorrections.TryGetValue(lower, out var mapped)) return mapped;
        if (!isPartial && ContractionFixes.TryGetValue(lower, out var contraction)) return contraction;
        if (lower.Length < 3 || !lower.All(c => c >= 'a' && c <= 'z')) return null;
        if (IsDictionaryOrProtected(lower)) return null;
        var best = TypoCorrector.Shared.BestCorrection(lower);
        if (best is not { Confident: true } b) return null;
        if (isPartial)
        {
            var completion = TypoCorrector.Shared.BestCompletionRank(lower);
            if (completion != null && !(b.Distance <= 0.6 && b.Rank < 1000 && completion > 20000)) return null;
        }
        // A typo learned a few times by mistake ("acheive") still gets fixed; only a word typed many
        // times is treated as deliberate.
        var uses = UserWordCount(lower);
        if (uses >= 2 && !(b.Distance <= 0.6 && (b.Rank < 1000 || (b.Rank < 10000 && uses < 6)))) return null;
        return b.Word;
    }

    public string? Autocorrection(string word) => TypoCorrection(word, isPartial: false);

    /// <summary>Correct a finished word using its preceding text, including clear number-agreement errors.</summary>
    public string? Autocorrection(string word, string precedingText)
    {
        if (Rejected.Contains(word)) return null;
        var corrected = TypoCorrection(word, isPartial: false) ?? word;
        var agreed = NumberAgreement.Apply(precedingText, corrected);
        return agreed.Equals(word, StringComparison.Ordinal) ? null : agreed;
    }

    /// <summary>The user undid an autocorrect: keep their word from now on.</summary>
    public void RejectAutocorrection(string original)
    {
        // Kept for the rest of this session; kept for good (and learned) only when the same fix is
        // undone again in a later session, so one stray backspace doesn't disable a correction.
        var lower = original.ToLowerInvariant();
        bool second;
        lock (_rejectLock)
        {
            Rejected.Add(lower);
            var oncePath = Path.Combine(Path.GetDirectoryName(RejectedPath) ?? "", "undone_once_autocorrections.txt");
            var once = new List<string>();
            try { if (File.Exists(oncePath)) once.AddRange(File.ReadAllLines(oncePath)); } catch { }
            second = once.Contains(lower);
            if (second)
            {
                once.RemoveAll(w => w == lower);
                var persisted = new List<string>();
                try { if (File.Exists(RejectedPath)) persisted.AddRange(File.ReadAllLines(RejectedPath)); } catch { }
                if (!persisted.Contains(lower)) persisted.Add(lower);
                try { File.WriteAllLines(RejectedPath, persisted.TakeLast(500)); } catch { }
            }
            else once.Add(lower);
            try { File.WriteAllLines(oncePath, once.TakeLast(500)); } catch { }
        }
        if (second) RecordWord(original, "", force: true);
    }

    /// <summary>Sentence with finished typos fixed ("becasue " -> "because "), so next-word
    /// prediction uses the word the user meant. The word still being typed is left alone.</summary>
    public string CorrectedContext(string sentence)
    {
        if (!sentence.Contains(' ')) return sentence;
        var parts = sentence.Split(' ');
        for (int i = Math.Max(0, parts.Length - 4); i < parts.Length - 1; i++)
        {
            var raw = parts[i];
            var core = raw.Trim('.', ',', '!', '?', ';', ':', '"', '(', ')');
            if (core.Length < 2 || !core.All(char.IsAsciiLetter)) continue;
            var fix = TypoCorrection(core);
            if (fix == null || fix.Equals(core, StringComparison.OrdinalIgnoreCase)) continue;
            var cased = char.IsUpper(core[0]) ? char.ToUpperInvariant(fix[0]) + fix[1..] : fix;
            parts[i] = raw.Replace(core, cased);
        }
        return string.Join(' ', parts);
    }

    public static List<string> ContextualNextWords(string sentence)
    {
        var words = sentence.Trim().ToLowerInvariant().Split(' ', StringSplitOptions.RemoveEmptyEntries)
            .Select(w => w.Trim('.', ',', '!', '?', ';', ':', '"')).Where(w => w.Length > 0).ToList();
        if (words.Count >= 3 && ThreeWordNext.TryGetValue(string.Join(' ', words.TakeLast(3)), out var t)) return t.ToList();
        if (words.Count >= 2 && TwoWordNext.TryGetValue(string.Join(' ', words.TakeLast(2)), out var two)) return two.ToList();
        if (words.Count >= 1 && OneWordNext.TryGetValue(words[^1], out var one)) return one.ToList();
        return [];
    }

    private static readonly Dictionary<string, string[]> ThreeWordNext = new()
    {
        ["where did you"] = ["go", "disappear", "put", "find", "get"],
        ["what are you"] = ["doing", "thinking", "eating", "saying"],
        ["let me know"] = ["when", "if", "what", "how"],
        ["be there in"] = ["five", "a", "10", "an", "the"],
        ["be back in"] = ["five", "a", "10", "an", "the"],
        ["be home in"] = ["five", "a", "10", "an", "the"],
        ["be ready in"] = ["five", "a", "10", "an", "the"],
        ["see you in"] = ["a", "the", "five", "an"]
    };

    private static readonly Dictionary<string, string[]> TwoWordNext = new()
    {
        ["did you"] = ["go", "get", "see", "find"],
        ["do you"] = ["want", "know", "have", "need", "think"],
        ["are you"] = ["going", "free", "here", "ready", "coming"],
        ["can you"] = ["send", "check", "help", "tell", "let"],
        ["how are"] = ["you", "things", "your", "we"],
        ["see you"] = ["soon", "later", "there", "tomorrow", "then"],
        ["i love"] = ["you", "it", "that", "this", "the"]
    };

    private static readonly Dictionary<string, string[]> OneWordNext = new()
    {
        ["because"] = ["I", "of", "it", "you", "the", "we"],
        ["their"] = ["own", "new", "house", "way", "work", "family"],
        ["quite"] = ["a", "good", "well", "sure", "nice", "busy"],
        ["thanks"] = ["for", "so", "a", "again"],
        ["good"] = ["morning", "night", "luck", "job", "idea"],
        ["really"] = ["good", "nice", "want", "need", "like"],
        ["just"] = ["a", "wanted", "got", "the"],
        ["know"] = ["what", "if", "how", "that"],
        ["with"] = ["the", "you", "me", "a"]
    };

    /// <summary>Personal-history leak gate: a word that is not common English (e.g. "vietnam") is
    /// only suggested as the next word when the user's own saved sentences contain the last two
    /// typed words followed by it.</summary>
    public bool PersonalNextWordAllowed(string word, string? contextBefore)
    {
        var lower = word.ToLowerInvariant();
        if (lower.Contains('\'')) return true;
        if (CommonWordsSet.Contains(lower) || TypoCorrector.Shared.IsCommonWord(lower, 1500)) return true;
        if (lower.Length <= 2 && !ValidTwoLetterWords.Contains(lower)) return false;
        if (!TypoCorrector.Shared.Contains(lower) && !ProtectedWords.Contains(lower) && UserWordCount(lower) < 3) return false;
        var ctx = ContextTokens(contextBefore ?? "");
        if (ctx.Count < 2) return false;
        var needle = $"{ctx[^2]} {ctx[^1]} {lower}";
        foreach (var s in SavedSentenceTokens())
        {
            if ((" " + string.Join(' ', s) + " ").Contains(" " + needle + " ")) return true;
        }
        return false;
    }

    private static List<string> ContextTokens(string text) =>
        text.ToLowerInvariant().Split(' ', StringSplitOptions.RemoveEmptyEntries)
            .Select(w => new string(w.Where(c => char.IsLetter(c) || c == '\'').ToArray())).Where(w => w.Length > 0).ToList();

    private List<List<string>> SavedSentenceTokens()
    {
        var result = new List<List<string>>();
        lock (_dbLock)
        {
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "SELECT sentence FROM style_sentences ORDER BY last_used DESC LIMIT 200;";
            using var r = cmd.ExecuteReader();
            while (r.Read()) result.Add(ContextTokens(r.GetString(0)));
        }
        return result;
    }

    /// <summary>A phrase containing a junk fragment ("th", "fo") or a known typo is never offered.</summary>
    private bool IsJunkPhrase(string phrase)
    {
        foreach (var raw in phrase.Split(' ', StringSplitOptions.RemoveEmptyEntries))
        {
            var t = new string(raw.Where(c => char.IsLetter(c) || c == '\'').ToArray()).ToLowerInvariant();
            if (t.Length == 0) continue;
            if (t.Length <= 2 && !ValidTwoLetterWords.Contains(t)) return true;
            if (CommonTypoCorrections.ContainsKey(t)) return true;
        }
        return false;
    }
}
