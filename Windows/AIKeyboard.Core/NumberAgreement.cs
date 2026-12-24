namespace AIKeyboard.Core;

/// <summary>Conservative number agreement for short, locally unambiguous continuations.</summary>
public static class NumberAgreement
{
    private enum GrammaticalNumber { Singular, Plural }

    private static readonly HashSet<string> SingularDeterminers = new(StringComparer.OrdinalIgnoreCase)
    {
        "a", "an", "one", "each", "every", "this", "that"
    };

    private static readonly HashSet<string> PluralDeterminers = new(StringComparer.OrdinalIgnoreCase)
    {
        "both", "few", "many", "multiple", "numerous", "several", "these", "those"
    };

    private static readonly HashSet<string> SingularSubjects = new(StringComparer.OrdinalIgnoreCase)
    {
        "he", "she", "it", "this", "that"
    };

    private static readonly HashSet<string> PluralSubjects = new(StringComparer.OrdinalIgnoreCase)
    {
        "i", "you", "we", "they", "these", "those", "many", "several"
    };

    // This is a deliberately bounded verb lexicon: without part-of-speech metadata, only
    // inflect forms that are known to be verbs rather than guessing from an arbitrary -s.
    private static readonly HashSet<string> VerbBases = new(StringComparer.OrdinalIgnoreCase)
    {
        "add", "agree", "allow", "answer", "appear", "ask", "be", "become", "begin", "believe", "bring",
        "build", "buy", "call", "care", "carry", "catch", "change", "check", "choose", "clean",
        "close", "come", "consider", "continue", "cook", "create", "cut", "dance", "decide", "describe",
        "die", "do", "draw", "drink", "drive", "eat", "end", "enjoy", "expect", "explain", "fall",
        "feel", "fight", "find", "finish", "follow", "forget", "get", "give", "go", "grow", "happen",
        "hate", "have", "hear", "help", "hope", "keep", "know", "learn", "leave", "let",
        "like", "live", "look", "lose", "love", "make", "mean", "meet", "move", "need", "open",
        "own", "pay", "play", "put", "read", "remember", "run", "say", "see", "seem", "sell",
        "send", "set", "share", "show", "sing", "sit", "sleep", "speak", "spend", "stand", "start",
        "stay", "stop", "study", "take", "talk", "teach", "tell", "think", "try", "turn", "understand",
        "use", "wait", "walk", "want", "watch", "win", "wish", "work", "write"
    };

    private static readonly Dictionary<string, string> IrregularSingularNouns = new(StringComparer.OrdinalIgnoreCase)
    {
        ["children"] = "child", ["men"] = "man", ["women"] = "woman", ["people"] = "person",
        ["mice"] = "mouse", ["geese"] = "goose", ["teeth"] = "tooth", ["feet"] = "foot",
        ["leaves"] = "leaf", ["knives"] = "knife", ["wolves"] = "wolf", ["lives"] = "life",
        ["wives"] = "wife", ["selves"] = "self", ["halves"] = "half", ["loaves"] = "loaf"
    };

    private static readonly Dictionary<string, string> IrregularPluralNouns = new(StringComparer.OrdinalIgnoreCase)
    {
        ["child"] = "children", ["man"] = "men", ["woman"] = "women", ["person"] = "people",
        ["mouse"] = "mice", ["goose"] = "geese", ["tooth"] = "teeth", ["foot"] = "feet",
        ["leaf"] = "leaves", ["knife"] = "knives", ["wolf"] = "wolves", ["life"] = "lives",
        ["wife"] = "wives", ["self"] = "selves", ["half"] = "halves", ["loaf"] = "loaves"
    };

    private static readonly Dictionary<string, string> IrregularThirdPerson = new(StringComparer.OrdinalIgnoreCase)
    {
        ["be"] = "is", ["do"] = "does", ["have"] = "has", ["go"] = "goes"
    };

    private static readonly Dictionary<string, string> IrregularVerbBase = new(StringComparer.OrdinalIgnoreCase)
    {
        ["is"] = "be", ["are"] = "be", ["am"] = "be",
        ["does"] = "do", ["has"] = "have", ["goes"] = "go"
    };

    private static readonly HashSet<string> InvariantNouns = new(StringComparer.OrdinalIgnoreCase)
    {
        "clothes", "economics", "mathematics", "means", "news", "physics", "scissors", "series",
        "species", "thanks"
    };

    private static readonly HashSet<string> Modals = new(StringComparer.OrdinalIgnoreCase)
    {
        "can", "could", "will", "would", "shall", "should", "may", "might", "must",
        "do", "does", "did", "can't", "cannot", "couldn't", "won't", "wouldn't", "shouldn't"
    };

    private static readonly HashSet<string> FunctionWords = new(StringComparer.OrdinalIgnoreCase)
    {
        "a", "an", "and", "as", "at", "be", "because", "but", "by", "can", "could", "do", "does",
        "for", "from", "had", "has", "have", "he", "her", "here", "him", "his", "i", "if", "in",
        "is", "it", "its", "may", "might", "must", "not", "of", "on", "or", "our", "she", "should",
        "so", "than", "that", "the", "their", "them", "then", "there", "these", "they", "this",
        "those", "to", "was", "we", "were", "what", "when", "where", "which", "who", "will",
        "with", "would", "you", "your"
    };

    private static readonly HashSet<string> PhraseBoundaries = new(StringComparer.OrdinalIgnoreCase)
    {
        "about", "after", "against", "along", "among", "and", "around", "as", "at", "before",
        "behind", "below", "beside", "between", "but", "by", "during", "except", "for", "from",
        "in", "inside", "into", "near", "nor", "of", "on", "onto", "or", "out", "over", "since",
        "through", "to", "under", "until", "upon", "with", "without", "yet"
    };

    private static readonly Dictionary<string, int> NumberWords = BuildNumberWords();

    public static string Apply(string precedingText, string candidate)
    {
        if (string.IsNullOrWhiteSpace(candidate)) return candidate;
        var context = Tokenize(precedingText);
        var words = Tokenize(candidate);
        if (words.Count == 0) return candidate;

        var matches = System.Text.RegularExpressions.Regex.Matches(candidate, @"[\p{L}\p{N}]+(?:['’][\p{L}\p{N}]+)?");
        var pendingNoun = NumberFromTrailingDeterminer(context);
        var pendingVerb = SubjectNumber(context);
        if (precedingText.TrimEnd().LastOrDefault() is '.' or '!' or '?' or ',' or ';' or ':')
            pendingNoun = pendingVerb = null;
        for (var i = 0; i < words.Count; i++)
        {
            var raw = words[i];
            var lower = raw.ToLowerInvariant();
            var between = candidate[(i == 0 ? 0 : matches[i - 1].Index + matches[i - 1].Length)..matches[i].Index];
            if (between.Any(c => c is '.' or '!' or '?' or ',' or ';' or ':') || PhraseBoundaries.Contains(lower))
                break;

            if (i == 0 && HasModalBeforeSubject(context) && TryGetVerbBase(lower, out var modalBase))
            {
                words[i] = MatchCase(raw, modalBase);
                break;
            }
            if (pendingVerb != null && TryInflectVerb(raw, pendingVerb.Value, out var verb))
            {
                if (context.Count > 0 && context[^1].Equals("i", StringComparison.OrdinalIgnoreCase) &&
                    TryGetVerbBase(lower, out var beBase) && beBase == "be")
                    verb = "am";
                words[i] = MatchCase(raw, verb);
                break;
            }
            if (pendingNoun == null && i == 0 && NumberFromDeterminer(lower) is { } determinerNumber)
            {
                pendingNoun = determinerNumber;
                pendingVerb = null;
                continue;
            }
            if (pendingNoun == null) break;
            if (LooksAdjectival(raw)) continue;
            if (!IsLikelyNoun(raw)) break;
            words[i] = InflectNoun(raw, pendingNoun.Value);
            pendingVerb = pendingNoun;
            pendingNoun = null;
        }

        return ReplaceTokens(candidate, words);
    }

    private static List<string> Tokenize(string text) =>
        System.Text.RegularExpressions.Regex.Matches(text, @"[\p{L}\p{N}]+(?:['’][\p{L}\p{N}]+)?")
            .Select(m => m.Value).ToList();

    private static string ReplaceTokens(string original, IReadOnlyList<string> words)
    {
        var index = 0;
        return System.Text.RegularExpressions.Regex.Replace(original, @"[\p{L}\p{N}]+(?:['’][\p{L}\p{N}]+)?",
            match => index < words.Count ? words[index++] : match.Value);
    }

    private static GrammaticalNumber? NumberFromTrailingDeterminer(IReadOnlyList<string> context)
    {
        if (context.Count == 0) return null;
        for (var length = Math.Min(8, context.Count); length > 0; length--)
        {
            if (TryParseNumberWords(context.Skip(context.Count - length).ToList(), out var numeric))
                return numeric == 1 ? GrammaticalNumber.Singular : GrammaticalNumber.Plural;
        }
        var last = context[^1];
        var direct = NumberFromDeterminer(last);
        if (direct != null) return direct;

        return null;
    }

    private static GrammaticalNumber? NumberFromDeterminer(string token)
    {
        if (SingularDeterminers.Contains(token)) return GrammaticalNumber.Singular;
        if (PluralDeterminers.Contains(token)) return GrammaticalNumber.Plural;
        if (long.TryParse(token, out var value)) return value == 1
            ? GrammaticalNumber.Singular
            : value >= 2 ? GrammaticalNumber.Plural : null;
        if (NumberWords.TryGetValue(token, out var wordValue))
            return wordValue == 1 ? GrammaticalNumber.Singular : GrammaticalNumber.Plural;
        return null;
    }

    private static Dictionary<string, int> BuildNumberWords()
    {
        var words = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase)
        {
            ["zero"] = 0, ["one"] = 1, ["two"] = 2, ["three"] = 3, ["four"] = 4,
            ["five"] = 5, ["six"] = 6, ["seven"] = 7, ["eight"] = 8, ["nine"] = 9,
            ["ten"] = 10, ["eleven"] = 11, ["twelve"] = 12, ["thirteen"] = 13,
            ["fourteen"] = 14, ["fifteen"] = 15, ["sixteen"] = 16, ["seventeen"] = 17,
            ["eighteen"] = 18, ["nineteen"] = 19, ["twenty"] = 20, ["thirty"] = 30,
            ["forty"] = 40, ["fifty"] = 50, ["sixty"] = 60, ["seventy"] = 70,
            ["eighty"] = 80, ["ninety"] = 90
        };
        return words;
    }

    private static bool TryParseNumberWords(IReadOnlyList<string> words, out long value)
    {
        value = 0;
        long total = 0, current = 0;
        var sawNumber = false;
        foreach (var raw in words)
        {
            var word = raw.ToLowerInvariant();
            if (word == "and") continue;
            if (NumberWords.TryGetValue(word, out var part))
            {
                current += part;
                sawNumber = true;
            }
            else if (word == "hundred")
            {
                current = Math.Max(1, current) * 100;
                sawNumber = true;
            }
            else if (word is "thousand" or "million" or "billion" or "trillion")
            {
                var scale = word switch
                {
                    "thousand" => 1_000L,
                    "million" => 1_000_000L,
                    "billion" => 1_000_000_000L,
                    _ => 1_000_000_000_000L
                };
                total += Math.Max(1, current) * scale;
                current = 0;
                sawNumber = true;
            }
            else return false;
        }
        value = total + current;
        return sawNumber;
    }

    private static bool LooksAdjectival(string word)
    {
        var lower = word.ToLowerInvariant();
        return lower is "bad" or "beautiful" or "big" or "different" or "easy" or "famous" or "good" or
            "great" or "important" or "large" or "little" or "long" or "new" or "old" or "same" or
            "short" or "small" or "tall" or "young" ||
            lower.EndsWith("ful", StringComparison.Ordinal) || lower.EndsWith("less", StringComparison.Ordinal) ||
            lower.EndsWith("ous", StringComparison.Ordinal) || lower.EndsWith("ive", StringComparison.Ordinal) ||
            lower.EndsWith("able", StringComparison.Ordinal) || lower.EndsWith("ible", StringComparison.Ordinal) ||
            lower.EndsWith("al", StringComparison.Ordinal) || lower.EndsWith("ic", StringComparison.Ordinal) ||
            lower.EndsWith("ed", StringComparison.Ordinal) || lower.EndsWith("ing", StringComparison.Ordinal);
    }

    private static bool HasModalBeforeSubject(IReadOnlyList<string> context) =>
        context.Count >= 2 && Modals.Contains(context[^2]) &&
        (SingularSubjects.Contains(context[^1]) || PluralSubjects.Contains(context[^1]));

    private static GrammaticalNumber? SubjectNumber(IReadOnlyList<string> context)
    {
        if (context.Count == 0) return null;
        var last = context[^1];
        if (SingularSubjects.Contains(last)) return GrammaticalNumber.Singular;
        if (PluralSubjects.Contains(last)) return GrammaticalNumber.Plural;

        if (context.Count >= 2)
        {
            var determiner = context[^2];
            for (var length = Math.Min(8, context.Count - 1); length > 0; length--)
            {
                var numberWords = context.Skip(context.Count - length - 1).Take(length).ToList();
                if (TryParseNumberWords(numberWords, out var quantity))
                    return quantity == 1 ? GrammaticalNumber.Singular : GrammaticalNumber.Plural;
            }
            if (determiner.Equals("a", StringComparison.OrdinalIgnoreCase) ||
                determiner.Equals("an", StringComparison.OrdinalIgnoreCase) ||
                determiner.Equals("one", StringComparison.OrdinalIgnoreCase) ||
                determiner.Equals("each", StringComparison.OrdinalIgnoreCase) ||
                determiner.Equals("every", StringComparison.OrdinalIgnoreCase))
                return GrammaticalNumber.Singular;
            if (PluralDeterminers.Contains(determiner))
                return GrammaticalNumber.Plural;
            if (determiner.Equals("the", StringComparison.OrdinalIgnoreCase) ||
                determiner.Equals("this", StringComparison.OrdinalIgnoreCase) ||
                determiner.Equals("that", StringComparison.OrdinalIgnoreCase))
                return IsPluralNoun(last) ? GrammaticalNumber.Plural : IsKnownNoun(last) ? GrammaticalNumber.Singular : null;
        }
        return null;
    }

    private static string InflectNoun(string word, GrammaticalNumber desired)
    {
        var lower = word.ToLowerInvariant();
        if (InvariantNouns.Contains(lower)) return word;
        if (!IsKnownNoun(lower)) return word;

        if (desired == GrammaticalNumber.Singular)
        {
            if (IrregularSingularNouns.TryGetValue(lower, out var irregular)) return MatchCase(word, irregular);
            if (lower.EndsWith("ies", StringComparison.Ordinal) && lower.Length > 4)
            {
                var singular = lower[..^3] + "y";
                return IsKnownNoun(singular) ? MatchCase(word, singular) : word;
            }
            if (lower.EndsWith("es", StringComparison.Ordinal) && lower.Length > 3)
            {
                var stem = lower[..^2];
                if ((stem.EndsWith("ch", StringComparison.Ordinal) || stem.EndsWith("sh", StringComparison.Ordinal) ||
                     stem.EndsWith("x", StringComparison.Ordinal) || stem.EndsWith("z", StringComparison.Ordinal) ||
                     stem.EndsWith("s", StringComparison.Ordinal)) && IsKnownNoun(stem))
                    return MatchCase(word, stem);
            }
            if (lower.EndsWith("s", StringComparison.Ordinal) && !lower.EndsWith("ss", StringComparison.Ordinal) &&
                !lower.EndsWith("us", StringComparison.Ordinal) && !lower.EndsWith("is", StringComparison.Ordinal))
            {
                var singular = lower[..^1];
                if (IsKnownNoun(singular) && !IsVerbForm(lower)) return MatchCase(word, singular);
            }
            return word;
        }

        if (IsPluralNoun(lower)) return word;
        if (IrregularPluralNouns.TryGetValue(lower, out var plural)) return MatchCase(word, plural);
        string form;
        if (lower.EndsWith("y", StringComparison.Ordinal) && lower.Length > 1 &&
            !"aeiou".Contains(lower[^2]))
            form = lower[..^1] + "ies";
        else if (lower.EndsWith("s", StringComparison.Ordinal) || lower.EndsWith("x", StringComparison.Ordinal) ||
                 lower.EndsWith("z", StringComparison.Ordinal) || lower.EndsWith("ch", StringComparison.Ordinal) ||
                 lower.EndsWith("sh", StringComparison.Ordinal))
            form = lower + "es";
        else
            form = lower + "s";
        return IsKnownNoun(form) ? MatchCase(word, form) : word;
    }

    private static bool IsKnownNoun(string word)
    {
        var lower = word.ToLowerInvariant();
        return TypoCorrector.Shared.Contains(lower) || IrregularSingularNouns.ContainsKey(lower) ||
               IrregularPluralNouns.ContainsKey(lower);
    }

    private static bool IsPluralNoun(string word) =>
        !InvariantNouns.Contains(word) && (IrregularSingularNouns.ContainsKey(word) ||
        (word.Length > 2 && word.EndsWith("s", StringComparison.OrdinalIgnoreCase) &&
         TrySingularNoun(word, out _)));

    private static bool TrySingularNoun(string word, out string singular)
    {
        if (IrregularSingularNouns.TryGetValue(word, out singular!)) return true;
        var lower = word.ToLowerInvariant();
        singular = "";
        if (lower.EndsWith("ies", StringComparison.Ordinal) && lower.Length > 4)
            singular = lower[..^3] + "y";
        else if (lower.EndsWith("es", StringComparison.Ordinal) && lower.Length > 3)
        {
            var stem = lower[..^2];
            if (stem.EndsWith("ch", StringComparison.Ordinal) || stem.EndsWith("sh", StringComparison.Ordinal) ||
                stem.EndsWith("x", StringComparison.Ordinal) || stem.EndsWith("z", StringComparison.Ordinal) ||
                stem.EndsWith("s", StringComparison.Ordinal))
                singular = stem;
        }
        else if (lower.EndsWith("s", StringComparison.Ordinal) && !lower.EndsWith("ss", StringComparison.Ordinal) &&
                 !lower.EndsWith("us", StringComparison.Ordinal) && !lower.EndsWith("is", StringComparison.Ordinal))
            singular = lower[..^1];
        return singular.Length > 0 && IsKnownNoun(singular);
    }

    private static bool IsLikelyNoun(string word) =>
        !FunctionWords.Contains(word) && IsKnownNoun(word) && !IsVerbForm(word);

    private static bool IsVerbForm(string word) =>
        TryInflectVerb(word, GrammaticalNumber.Singular, out _) ||
        TryInflectVerb(word, GrammaticalNumber.Plural, out _);

    private static bool TryInflectVerb(string word, GrammaticalNumber number, out string result)
    {
        result = word;
        var lower = word.ToLowerInvariant();
        if (!TryGetVerbBase(lower, out var baseForm)) return false;
        if (number == GrammaticalNumber.Plural)
        {
            result = baseForm == "be" ? "are" : baseForm;
            return true;
        }
        if (IrregularThirdPerson.TryGetValue(baseForm, out var third))
        {
            result = third;
            return true;
        }
        if (baseForm.EndsWith("y", StringComparison.Ordinal) && baseForm.Length > 1 &&
            !"aeiou".Contains(baseForm[^2]))
            result = baseForm[..^1] + "ies";
        else if (baseForm.EndsWith("s", StringComparison.Ordinal) || baseForm.EndsWith("x", StringComparison.Ordinal) ||
                 baseForm.EndsWith("z", StringComparison.Ordinal) || baseForm.EndsWith("ch", StringComparison.Ordinal) ||
                 baseForm.EndsWith("sh", StringComparison.Ordinal))
            result = baseForm + "es";
        else
            result = baseForm + "s";
        return true;
    }

    private static bool TryGetVerbBase(string form, out string baseForm)
    {
        if (IrregularVerbBase.TryGetValue(form, out baseForm!))
            return VerbBases.Contains(baseForm);
        if (VerbBases.Contains(form))
        {
            baseForm = form;
            return true;
        }
        if (form.EndsWith("ies", StringComparison.Ordinal) && form.Length > 4)
        {
            var candidate = form[..^3] + "y";
            if (VerbBases.Contains(candidate)) { baseForm = candidate; return true; }
        }
        if (form.EndsWith("es", StringComparison.Ordinal) && form.Length > 3)
        {
            var candidate = form[..^2];
            if (VerbBases.Contains(candidate) &&
                (candidate.EndsWith("s", StringComparison.Ordinal) || candidate.EndsWith("x", StringComparison.Ordinal) ||
                 candidate.EndsWith("z", StringComparison.Ordinal) || candidate.EndsWith("ch", StringComparison.Ordinal) ||
                 candidate.EndsWith("sh", StringComparison.Ordinal)))
            { baseForm = candidate; return true; }
        }
        if (form.EndsWith("s", StringComparison.Ordinal) && form.Length > 2)
        {
            var candidate = form[..^1];
            if (VerbBases.Contains(candidate)) { baseForm = candidate; return true; }
        }
        baseForm = "";
        return false;
    }

    private static string MatchCase(string original, string replacement)
    {
        if (original.Length > 0 && char.IsUpper(original[0]))
            return char.IsUpper(original[0]) && original.Skip(1).All(c => !char.IsLetter(c) || char.IsUpper(c))
                ? replacement.ToUpperInvariant()
                : char.ToUpperInvariant(replacement[0]) + replacement[1..];
        return replacement;
    }
}
