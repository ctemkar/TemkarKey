namespace AIKeyboard.Core;

/// <param name="Display">A completion for a matching typed prefix, otherwise the complete sentence.</param>
/// <param name="InsertText">The complete sentence to insert.</param>
public sealed record PhraseRowItem(string Display, string InsertText);

public sealed class PredictorEngine
{
    public static PredictorEngine Shared { get; } = new();
    private readonly PersonalHistoryStore _store;
    private CancellationTokenSource? _pendingCts;

    public PredictorEngine(PersonalHistoryStore? store = null)
    {
        _store = store ?? PersonalHistoryStore.Shared;
    }

    public void CancelPending()
    {
        _pendingCts?.Cancel();
    }

    public void PredictAsync(
        string sentence,
        string previousContext,
        string prefix,
        string? previousWord,
        Action<IReadOnlyList<string>> onResults,
        bool secure = false)
    {
        _pendingCts?.Cancel();
        if (secure) { onResults([]); return; }
        var trimmed = sentence.Trim();
        if (trimmed.Length > 0 && !(previousWord != null && sentence.EndsWith(" ")) && trimmed.Length < 5 && prefix.Length < 1)
        {
            // Never empty: guess common starters / completions instead of showing nothing.
            onResults(_store.GuessWords(prefix, previousWord ?? "", trimmed.Length == 0, [], 3));
            return;
        }

        var cts = new CancellationTokenSource();
        _pendingCts = cts;

        Task.Run(async () =>
        {
            try
            {
                await Task.Delay(55, cts.Token);
                if (cts.Token.IsCancellationRequested) return;

                var predictions = Predict(sentence, previousContext, prefix, previousWord);
                if (!cts.Token.IsCancellationRequested)
                {
                    onResults(predictions);
                }
            }
            catch (OperationCanceledException)
            {
            }
        }, cts.Token);
    }

    /// <summary>Synchronous prediction (used by PredictAsync and tests). Finished typos are
    /// corrected before they are used as context; valid words are never treated as typos.</summary>
    public static List<string> GreetingStarters(int hour, bool hasContext, bool secure)
    {
        if (hasContext || secure) return [];
        var greeting = hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening";
        return [greeting, "Hello", "Hi", "How are you?", "Hey"];
    }

    /// <summary>Independent PHRASE row; it does not affect word predictions or replies.</summary>
    public List<PhraseRowItem> PredictPhraseRow(string sentence, bool secure = false)
    {
        if (secure) return [];
        return _store.PhraseRowSentences().Select(s =>
        {
            var suffix = sentence.Length > 0 && s.StartsWith(sentence, StringComparison.OrdinalIgnoreCase)
                ? s[sentence.Length..].TrimStart() : "";
            return new PhraseRowItem(suffix.Length > 0 ? suffix : s, s);
        }).ToList();
    }

    public List<string> Predict(string sentence, string previousContext, string prefix, string? previousWord, bool secure = false)
    {
                if (secure) return [];
                if (string.IsNullOrWhiteSpace(sentence) && string.IsNullOrWhiteSpace(previousContext))
                    return GreetingStarters(DateTime.Now.Hour, hasContext: false, secure: false);
                if (string.IsNullOrWhiteSpace(sentence) && string.IsNullOrEmpty(prefix))
                {
                    var incoming = ReplyComposer.LatestIncoming(previousContext);
                    return incoming != null ? ReplyComposer.Suggestions(incoming)
                        : GreetingStarters(DateTime.Now.Hour, hasContext: false, secure: false);
                }
                var ctxSentence = _store.CorrectedContext(sentence);
                var effectivePrev = previousWord;
                if (string.IsNullOrEmpty(prefix) && !string.IsNullOrEmpty(previousWord))
                    effectivePrev = _store.TypoCorrection(previousWord) ?? previousWord;
                var typoFix = !string.IsNullOrEmpty(prefix) ? _store.TypoCorrection(prefix, isPartial: true) : null;
                var isKnown = !string.IsNullOrEmpty(prefix) && typoFix == null && _store.IsKnownWord(prefix);
                var typoCompletions = !isKnown && !_store.IsOverrideCorrection(prefix) && prefix.Length >= 4 &&
                    (TypoCorrector.Shared.BestCompletionRank(prefix) ?? int.MaxValue) >= 20000 &&
                    (typoFix == null || (TypoCorrector.Shared.Rank(typoFix) ?? int.MaxValue) >= 3000)
                    ? TypoCorrector.Shared.TypoPrefixCompletions(prefix, 5) : [];
                var lead = new List<string>();
                if (typoFix != null) lead.Add(typoFix);
                // Echo the typed letters only when they are a finished real word, not a fragment ("th").
                if (isKnown && _store.ShouldEchoTypedWord(prefix)) lead.Add(prefix);
                var multiWordNext = string.IsNullOrEmpty(prefix) ? PersonalHistoryStore.ContextualNextWords(ctxSentence) : [];
                var contextWords = PersonalHistoryStore.ContextWordMatches(prefix, previousContext, limit: 3);
                var sqliteWords = _store.PrefixMatches(prefix, effectivePrev, limit: 6, includeUncensoredFallback: false, contextBefore: ctxSentence);
                var primaryWords = Deduplicate(lead.Concat(multiWordNext).Concat(contextWords).Concat(sqliteWords));
                if (!isKnown && primaryWords.Count < 3 && !string.IsNullOrEmpty(prefix))
                {
                    var fuzzy = _store.FuzzyWordMatches(prefix, limit: 4);
                    primaryWords = Deduplicate(primaryWords.Concat(fuzzy));
                }
                if (!isKnown && primaryWords.Count < 3 && prefix.Length >= 3)
                {
                    primaryWords = Deduplicate(primaryWords.Concat(PersonalHistoryStore.UncensoredPrefixMatches(prefix, limit: 3)));
                }
                var wordMatches = RankWordsForSentence(primaryWords, ctxSentence, prefix);
                var prevTok = ctxSentence.TrimEnd().Split(' ', StringSplitOptions.RemoveEmptyEntries).LastOrDefault() ?? "";
                var hasConversation = previousContext.Contains("Visible:") || (!string.IsNullOrWhiteSpace(previousContext) && !previousContext.StartsWith("App:"));
                var rawHistory = _store.SentenceMatches(ctxSentence, previousContext, limit: 8).Select(ClipLine).Where(s => !string.IsNullOrEmpty(s)).ToList();
                var sentenceMatches = _store.RelevantPhrases(
                    rawHistory, sentence, sentence.EndsWith(' '), prefix, string.IsNullOrEmpty(prefix) ? prevTok : "",
                    wordMatches.Take(6).ToList(), hasConversation, contextText: previousContext);
                // Never empty: something is better than nothing.
                var atStart = sentence.Trim().Length == 0 || ".!?".Contains(sentence.Trim()[^1]);
                var guessPrev = string.IsNullOrEmpty(prefix) ? prevTok : (sentence.Trim().Split(' ', StringSplitOptions.RemoveEmptyEntries).SkipLast(1).LastOrDefault() ?? "");
                var wordPills = _store.GuessWords(prefix, guessPrev, atStart, wordMatches.Take(3).ToList(), 3).Take(3).ToList();
                // Round 9: phrases built from the top word pills; his own sentences stay first.
                var ext = _store.ExtendWordsToPhrases(wordPills.Take(3).ToList(), prefix, sentenceMatches, 3);
                if (sentenceMatches.Count == 0 && ext.Count == 0)
                {
                    var g = _store.GuessPhrase(rawHistory, sentence, sentence.EndsWith(' '), prefix, string.IsNullOrEmpty(prefix) ? prevTok : "", wordPills);
                    if (g != null) sentenceMatches = [g];
                }
                // Full-sentence recall first; leave the typed portion untouched.
                var recalled = _store.RecalledSentence(sentence);
                var phraseList = sentenceMatches.Take(2).Concat(ext).Take(3).ToList(); if (prefix.Length > 0) phraseList = phraseList.Where(p => !p.Contains(' ')).ToList();
                var combined = (recalled != null ? new List<string> { recalled } : new List<string>()).Concat(string.IsNullOrEmpty(prefix)
                    && sentenceMatches.Count > 0 ? phraseList.Concat(wordPills)
                    : wordPills.Concat(phraseList));

                if (prefix.Length > 0) combined = PersonalHistoryStore.PinContextPick(combined.ToList(), prefix, previousContext, atStart);
            if (typoCompletions.Count > 0)
                combined = typoCompletions.Concat(combined.Where(c => c.Equals(recalled, StringComparison.Ordinal) ||
                    c.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)));
            var agreementContext = sentence;
            if (!string.IsNullOrEmpty(prefix) && agreementContext.EndsWith(prefix, StringComparison.OrdinalIgnoreCase))
                agreementContext = agreementContext[..^prefix.Length];
            var shown = Deduplicate(combined.Where(c => (recalled != null && c == recalled) || _store.IsShowablePill(c, prefix))
                .Select(c => recalled != null && c == recalled
                    ? AgreeRecalledSentence(sentence, c)
                    : OwnCase(AgreeCandidate(agreementContext, prefix, c))))
                .Take(6).ToList();
                if (prefix.Length > 0) shown = PersonalHistoryStore.PinContextPick(shown, prefix, previousContext, atStart).Take(6).ToList();
                return shown.Count > 0 ? shown : ["the", "a", "to"];
    }

    private static string AgreeCandidate(string context, string prefix, string candidate)
    {
        var agreed = NumberAgreement.Apply(context, candidate);
        return prefix.Length > 0 && candidate.StartsWith(prefix, StringComparison.OrdinalIgnoreCase) &&
            !agreed.StartsWith(prefix, StringComparison.OrdinalIgnoreCase) ? candidate : agreed;
    }

    private static List<string> RankWordsForSentence(List<string> candidates, string sentence, string prefix)
    {
        if (candidates.Count <= 1) return candidates;
        var lowerPrefix = prefix.ToLowerInvariant();
        var trimmed = sentence.Trim();
        var beforePrefix = (!string.IsNullOrEmpty(lowerPrefix) && trimmed.EndsWith(lowerPrefix, StringComparison.OrdinalIgnoreCase))
            ? trimmed[..^lowerPrefix.Length].Trim()
            : trimmed;
        var prev1 = beforePrefix.Split(' ', StringSplitOptions.RemoveEmptyEntries)
            .LastOrDefault()?.Trim('.', ',', '!', '?', ':', ';', '"').ToLowerInvariant() ?? "";

        var haveSet = new HashSet<string> { "have", "has", "had", "haven't", "hasn't", "hadn't", "i've", "you've", "we've", "they've" };
        var beSet = new HashSet<string> { "am", "is", "are", "was", "were", "be", "been", "being", "i'm", "you're", "we're", "they're", "he's", "she's", "it's" };
        var modalSet = new HashSet<string> { "to", "will", "would", "can", "could", "shall", "should", "may", "might", "must", "don't", "doesn't", "didn't", "won't", "can't" };

        return candidates
            .Select((word, idx) =>
            {
                var w = word.ToLowerInvariant();
                int score = Math.Max(0, 30 - idx * 3);
                if (!string.IsNullOrEmpty(lowerPrefix) && w == lowerPrefix) score += 24;
                if (haveSet.Contains(prev1) && (w.EndsWith("ed") || w == "been" || w == "done" || w == "gone" || w == "seen" || w == "forgotten")) score += 35;
                else if (beSet.Contains(prev1) && (w.EndsWith("ing") || w.EndsWith("ed"))) score += 22;
                else if (modalSet.Contains(prev1) && (w.EndsWith("ed") || w.EndsWith("ing"))) score -= 18;
                return (word, score, idx);
            })
            .OrderByDescending(x => x.score)
            .ThenBy(x => x.idx)
            .Select(x => x.word)
            .ToList();
    }

    private static List<string> Deduplicate(IEnumerable<string> items)
    {
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var result = new List<string>();
        foreach (var item in items)
        {
            if (seen.Add(item)) result.Add(item);
        }
        return result;
    }

    private static string AgreeRecalledSentence(string sentence, string recalled)
    {
        var typed = sentence.Trim();
        if (!recalled.StartsWith(typed, StringComparison.OrdinalIgnoreCase)) return recalled;
        var suffix = recalled[typed.Length..];
        if (sentence.Length > 0 && char.IsWhiteSpace(sentence[^1]))
            suffix = suffix.TrimStart();
        else
        {
            // A partially typed word is already user input, so leave its completion intact too.
            var length = 0;
            while (length < suffix.Length && (char.IsLetterOrDigit(suffix[length]) || suffix[length] is '\'' or '’'))
                length++;
            sentence += suffix[..length];
            suffix = suffix[length..];
        }
        return sentence + NumberAgreement.Apply(sentence, suffix);
    }

    /// <summary>A single word he has typed before keeps his exact casing (WhatsApp, Maple, emails).</summary>
    private string OwnCase(string item) => item.Contains(' ') ? item : (_store.UserDisplay(item) ?? item);

    private static string ClipLine(string line)
    {
        var trimmed = line.Trim();
        if (trimmed.Length <= 64) return trimmed;
        var clipped = trimmed[..64];
        var lastSpace = clipped.LastIndexOf(' ');
        return lastSpace > 0 ? clipped[..lastSpace] : clipped;
    }
}
