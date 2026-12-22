namespace AIKeyboard.Core;

// Round 7c: learn once (exact casing), never-empty guesses, full-sentence recall, loosened phrase gate.
public sealed partial class PersonalHistoryStore
{
    private static readonly string[] StarterWords = ["I", "Hi", "The", "Thanks", "Yes", "Hey", "Can", "Sure"];
    private static readonly string[] FillerWords = ["the", "a", "to", "I", "you", "and", "it", "is", "that", "of"];
    private static readonly string[] StarterPhrases = ["How are you?", "Sounds good!", "Thanks, I'll check"];
    private static readonly Dictionary<string, string> DefaultNextWord = new(StringComparer.OrdinalIgnoreCase)
    {
        ["the"] = "same", ["a"] = "lot", ["to"] = "be", ["you"] = "can", ["i"] = "think", ["and"] = "then",
        ["it"] = "is", ["that"] = "is", ["of"] = "the", ["is"] = "it", ["in"] = "the", ["my"] = "own",
    };

    private void EnsureLearnTables()
    {
        lock (_dbLock)
        {
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = """
                CREATE TABLE IF NOT EXISTS user_vocab (lower TEXT PRIMARY KEY, display TEXT NOT NULL, count INTEGER NOT NULL DEFAULT 1, last_used REAL NOT NULL);
                CREATE TABLE IF NOT EXISTS user_pairs (prev TEXT NOT NULL, lower TEXT NOT NULL, display TEXT NOT NULL, count INTEGER NOT NULL DEFAULT 1, last_used REAL NOT NULL, PRIMARY KEY (prev, lower));
                """;
            cmd.ExecuteNonQuery();
        }
    }

    /// <summary>Token as typed: surrounding punctuation trimmed, + @ . # kept, no whitespace.</summary>
    public static string? CleanToken(string raw)
    {
        var t = raw.Trim();
        const string lead = "(\"“[{<'‘";
        const string trail = ".,!?;:)\"”]}>'’‘";
        while (t.Length > 0 && lead.Contains(t[0])) t = t[1..];
        while (t.Length > 0 && trail.Contains(t[^1])) t = t[..^1];
        if (t.Length < 2 || t.Length > 64 || t.Any(char.IsWhiteSpace)) return null;
        if (!t.Any(char.IsLetterOrDigit)) return null;
        return t;
    }

    /// <summary>Learn a word after one use with its exact casing (names, WhatsApp, emails, +84...).</summary>
    public void RecordToken(string raw, string previous = "")
    {
        var tok = CleanToken(raw);
        if (tok == null) return;
        var lower = tok.ToLowerInvariant();
        if (CommonTypoCorrections.ContainsKey(lower)) return;
        var letterish = tok.All(c => char.IsLetter(c) || c == '\'' || c == '’' || c == '-');
        if (letterish)
        {
            if (lower.Length == 2 && !ValidTwoLetterWords.Contains(lower) && !ProtectedWords.Contains(lower)) return;
            if (TypoCorrection(lower) != null)
            {
                var best = TypoCorrector.Shared.BestCorrection(lower);
                if (best is { } b && b.Distance <= 0.6 && b.Rank < 10000) return;
            }
            if (!CommonWordsSet.Contains(lower) && !ProtectedWords.Contains(lower))
            {
                var rank = TypoCorrector.Shared.Rank(lower);
                if (lower.Length == 3 && (rank ?? int.MaxValue) >= 6000) return;
                var longer = TypoCorrector.Shared.BestCompletionRank(lower);
                if (rank == null && longer != null && longer < 5000) return;
            }
        }
        var display = tok;
        if (char.IsUpper(tok[0]) && !tok.Skip(1).Any(char.IsUpper) && (CommonWordsSet.Contains(lower) || TypoCorrector.Shared.Contains(lower))) display = lower;
        if (lower == "i" || lower.StartsWith("i'")) display = "I" + lower[1..];
        var prevLower = CleanToken(previous)?.ToLowerInvariant() ?? "";
        var now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        lock (_dbLock)
        {
            using (var cmd = _connection.CreateCommand())
            {
                cmd.CommandText = """
                    INSERT INTO user_vocab (lower, display, count, last_used) VALUES ($l, $d, 1, $now)
                    ON CONFLICT(lower) DO UPDATE SET
                        display = CASE WHEN excluded.display = lower(excluded.display) AND display != lower(display) THEN display ELSE excluded.display END,
                        count = count + 1, last_used = excluded.last_used;
                    """;
                cmd.Parameters.AddWithValue("$l", lower);
                cmd.Parameters.AddWithValue("$d", display);
                cmd.Parameters.AddWithValue("$now", now);
                cmd.ExecuteNonQuery();
            }
            if (prevLower.Length > 0)
            {
                using var cmd = _connection.CreateCommand();
                cmd.CommandText = """
                    INSERT INTO user_pairs (prev, lower, display, count, last_used) VALUES ($p, $l, $d, 1, $now)
                    ON CONFLICT(prev, lower) DO UPDATE SET
                        display = CASE WHEN excluded.display = lower(excluded.display) AND display != lower(display) THEN display ELSE excluded.display END,
                        count = count + 1, last_used = excluded.last_used;
                    """;
                cmd.Parameters.AddWithValue("$p", prevLower);
                cmd.Parameters.AddWithValue("$l", lower);
                cmd.Parameters.AddWithValue("$d", display);
                cmd.Parameters.AddWithValue("$now", now);
                cmd.ExecuteNonQuery();
            }
        }
    }

    public bool UserVocabHas(string lower)
    {
        lock (_dbLock)
        {
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "SELECT 1 FROM user_vocab WHERE lower = $l LIMIT 1;";
            cmd.Parameters.AddWithValue("$l", lower);
            return cmd.ExecuteScalar() != null;
        }
    }

    /// <summary>Exact casing of a word he has typed (null if never typed).</summary>
    public string? UserDisplay(string word)
    {
        lock (_dbLock)
        {
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "SELECT display FROM user_vocab WHERE lower = $l LIMIT 1;";
            cmd.Parameters.AddWithValue("$l", word.ToLowerInvariant());
            return cmd.ExecuteScalar() as string;
        }
    }

    /// <summary>Words he typed before come first: completions of the prefix, or the word he used after the previous word last time.</summary>
    public List<string> UserWordPicks(string prefix, string? previousWord, int limit = 3)
    {
        var prev = CleanToken(previousWord ?? "")?.ToLowerInvariant() ?? "";
        var rows = new List<string>();
        lock (_dbLock)
        {
            using var cmd = _connection.CreateCommand();
            if (string.IsNullOrEmpty(prefix))
            {
                if (prev.Length == 0) return rows;
                cmd.CommandText = "SELECT display FROM user_pairs WHERE prev = $p ORDER BY last_used DESC, count DESC LIMIT $lim;";
                cmd.Parameters.AddWithValue("$p", prev);
            }
            else
            {
                var esc = prefix.ToLowerInvariant().Replace("\\", "\\\\").Replace("%", "\\%").Replace("_", "\\_");
                cmd.CommandText = "SELECT v.display, v.count FROM user_vocab v WHERE v.lower LIKE $pat ESCAPE '\\' AND v.display != $typed " +
                    "ORDER BY (SELECT COUNT(*) FROM user_pairs p WHERE p.prev = $p AND p.lower = v.lower) DESC, (v.count + CASE WHEN v.last_used > strftime('%s','now') - 86400 THEN 12 WHEN v.last_used > strftime('%s','now') - 259200 THEN 8 WHEN v.last_used > strftime('%s','now') - 604800 THEN 4 ELSE 0 END) DESC, v.last_used DESC LIMIT $lim;";
                cmd.Parameters.AddWithValue("$pat", esc + "%");
                cmd.Parameters.AddWithValue("$typed", prefix);
                cmd.Parameters.AddWithValue("$p", prev);
            }
            cmd.Parameters.AddWithValue("$lim", string.IsNullOrEmpty(prefix) ? limit : limit * 12);
            using var r = cmd.ExecuteReader();
            while (r.Read())
            {
                var w = r.GetString(0);
                if (!string.IsNullOrEmpty(prefix))
                {
                    // A common dictionary word typed only once or twice is not "his" word yet.
                    var lw = w.ToLowerInvariant();
                    if (r.GetInt64(1) < 3 && (CommonWordsSet.Contains(lw) || (TypoCorrector.Shared.Rank(lw) ?? int.MaxValue) < 1500)) continue;
                }
                rows.Add(w);
            }
        }
        return rows.Take(limit).ToList();
    }

    /// <summary>Full-sentence recall: the whole sentence typed before, verbatim, when the typed start (2+ words) matches. Device-only.</summary>
    public string? RecalledSentence(string typed)
    {
        var t = typed.Trim();
        if (t.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length < 2) return null;
        var esc = t.Replace("\\", "\\\\").Replace("%", "\\%").Replace("_", "\\_");
        lock (_dbLock)
        {
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "SELECT sentence FROM style_sentences WHERE sentence LIKE $pat ESCAPE '\\' AND length(sentence) > $len ORDER BY count DESC, last_used DESC LIMIT 1;";
            cmd.Parameters.AddWithValue("$pat", esc + "%");
            cmd.Parameters.AddWithValue("$len", t.Length);
            return cmd.ExecuteScalar() as string;
        }
    }

    /// <summary>Pads the word pills to at least count: starters, next-word n-grams, frequent completions, closest matches. Never empty.</summary>
    /// <summary>Next words after a content word nothing else knows ("quiet ", "colour "), by word shape; null when known.</summary>
    public List<string>? ContentWordFallback(string previousWord)
    {
        var p = new string(previousWord.ToLowerInvariant().Trim().Where(c => !char.IsPunctuation(c)).ToArray());
        if (p.Length < 3 || !p.All(char.IsLetter)) return null;
        if (CommonNextWordBigrams.ContainsKey(p) || ContextualNextWords(p).Count > 0) return null;
        if (FunctionWordsR8.Contains(p)) return null;
        if (UserWordPicks("", p, 1).Count > 0) return null;
        if (p.EndsWith("ly")) return ["and", "to", "the"];
        string[] adj = ["ful", "ous", "ive", "able", "ible", "less", "ic", "al", "ish", "est", "er"];
        if (AdjectiveWordsR8.Contains(p) || adj.Any(a => p.EndsWith(a))) return ["and", "enough", "for"];
        if (p.EndsWith("ing")) return ["the", "to", "a"];
        if (p.EndsWith("ed")) return ["to", "the", "by"];
        return ["and", "is", "of"];
    }
    private static readonly HashSet<string> FunctionWordsR8 = new() { "the", "and", "but", "for", "nor", "yet", "with", "from", "into", "onto", "upon", "about", "over", "under", "after", "before", "than", "then", "that", "this", "these", "those", "there", "their", "they", "them", "your", "yours", "ours", "his", "her", "hers", "its", "our", "who", "whom", "whose", "which", "what", "when", "where", "why", "how", "are", "was", "were", "been", "being", "has", "had", "having", "does", "did", "doing", "can", "could", "will", "would", "shall", "should", "may", "might", "must", "not", "also", "very", "just", "only" };
    private static readonly HashSet<string> AdjectiveWordsR8 = new() { "quiet", "nice", "good", "bad", "big", "small", "happy", "sad", "busy", "free", "cool", "warm", "cold", "hot", "new", "old", "great", "fine", "late", "early", "safe", "clean", "cheap", "expensive", "beautiful", "pretty", "quick", "slow", "fast", "easy", "hard", "close", "far", "full", "empty", "tired", "sick", "ready", "sure", "glad", "sorry", "calm", "loud", "soft", "dark", "bright", "huge", "tiny", "rich", "poor", "young", "true", "real", "perfect", "amazing", "awesome", "lovely", "strange", "weird", "funny", "serious", "simple" };


    // ---- Round 10: corrections unlearn the wrong word ("teh cat" fixed to "the cat") ----
    private string _lastFieldText = "";

    public static int EditDistance(string a, string b)
    {
        if (a.Length == 0) return b.Length; if (b.Length == 0) return a.Length;
        var d = new int[a.Length + 1, b.Length + 1];
        for (var i = 0; i <= a.Length; i++) d[i, 0] = i; for (var j = 0; j <= b.Length; j++) d[0, j] = j;
        for (var i = 1; i <= a.Length; i++) for (var j = 1; j <= b.Length; j++)
        {
            var c = a[i - 1] == b[j - 1] ? 0 : 1;
            d[i, j] = Math.Min(Math.Min(d[i - 1, j] + 1, d[i, j - 1] + 1), d[i - 1, j - 1] + c);
            if (i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1]) d[i, j] = Math.Min(d[i, j], d[i - 2, j - 2] + 1);
        }
        return d[a.Length, b.Length];
    }

    /// <summary>A word he typed earlier was replaced by a close variant: (wrong, corrected, previous word).</summary>
    public static (string Wrong, string Corrected, string Previous)? CorrectionPair(string oldText, string newText)
    {
        static List<string> Toks(string s) => s.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries)
            .Select(t => t.Trim().Trim(t.Where(ch => !char.IsLetterOrDigit(ch) && ch != '\'').Distinct().ToArray())).Where(t => t.Length > 0).ToList();
        var o = Toks(oldText); var n = Toks(newText);
        var i = 0;
        while (i < o.Count && i < n.Count && string.Equals(o[i], n[i], StringComparison.OrdinalIgnoreCase)) i++;
        if (i >= o.Count || i >= n.Count) return null;
        var lw = o[i].ToLowerInvariant(); var lc = n[i].ToLowerInvariant();
        if (lw == lc || !lw.All(ch => char.IsLetter(ch) || ch == '\'') || !lc.All(ch => char.IsLetter(ch) || ch == '\'')) return null;
        if (EditDistance(lw, lc) > (Math.Max(lw.Length, lc.Length) <= 4 ? 1 : 2)) return null;
        return (o[i], n[i], i > 0 ? n[i - 1] : "");
    }

    /// <summary>Call with the current paragraph text when a word is committed; unlearns a word he went back and corrected.</summary>
    public (string Wrong, string Corrected)? ObserveFieldText(string text)
    {
        var old = _lastFieldText; _lastFieldText = text;
        if (old.Length == 0) return null;
        var p = CorrectionPair(old, text);
        if (p == null) return null;
        return UnlearnCorrection(p.Value.Wrong, p.Value.Corrected) ? (p.Value.Wrong, p.Value.Corrected) : null;
    }
    public void ResetFieldText() => _lastFieldText = "";

    /// <summary>Removes a mistyped word he corrected (only if learned from his typing: count &lt;= 3); fixes remembered sentences.</summary>
    public bool UnlearnCorrection(string wrong, string corrected)
    {
        var lw = wrong.ToLowerInvariant(); var lc = corrected.ToLowerInvariant();
        if (lw == lc || lw.Length == 0 || lc.Length == 0) return false;
        lock (_dbLock)
        {
            long count;
            using (var q = _connection.CreateCommand())
            {
                q.CommandText = "SELECT count FROM user_vocab WHERE lower = $l;"; q.Parameters.AddWithValue("$l", lw);
                var v = q.ExecuteScalar(); count = v == null ? -1 : Convert.ToInt64(v);
            }
            if (count < 1 || count > 3) return false;
            void Run(string sql, params (string, object)[] ps) { using var c = _connection.CreateCommand(); c.CommandText = sql; foreach (var (k, v) in ps) c.Parameters.AddWithValue(k, v); c.ExecuteNonQuery(); }
            Run("DELETE FROM user_vocab WHERE lower = $l;", ("$l", lw));
            Run("DELETE FROM user_pairs WHERE prev = $l OR lower = $l;", ("$l", lw));
            Run("DELETE FROM ngrams WHERE (lower(word) = $l OR prev_word = $l) AND count <= 3;", ("$l", lw));
            var rows = new List<(long, string)>();
            using (var q = _connection.CreateCommand())
            {
                q.CommandText = "SELECT id, sentence FROM style_sentences WHERE instr(' ' || lower(sentence) || ' ', $a) > 0 OR instr(' ' || lower(sentence) || ' ', $b) > 0;";
                q.Parameters.AddWithValue("$a", " " + lw + " "); q.Parameters.AddWithValue("$b", " " + lw + ".");
                using var r = q.ExecuteReader(); while (r.Read()) rows.Add((r.GetInt64(0), r.GetString(1)));
            }
            foreach (var (id, s) in rows)
            {
                var fixedS = string.Join(" ", s.Split(' ').Select(t =>
                {
                    var core = new string(t.SkipWhile(ch => !char.IsLetterOrDigit(ch)).Reverse().SkipWhile(ch => !char.IsLetterOrDigit(ch) && ch != '\'').Reverse().ToArray());
                    if (core.Length == 0 || core.ToLowerInvariant() != lw) return t;
                    var idx = t.IndexOf(core, StringComparison.Ordinal); return t.Substring(0, idx) + corrected + t.Substring(idx + core.Length);
                }));
                Run("UPDATE OR REPLACE style_sentences SET sentence = $s WHERE id = $i;", ("$s", fixedS), ("$i", id));
            }
        }
        return true;
    }

    // ---- Round 9: phrases built from the word pills ("quickly" -> "quickly as possible") ----
    private static readonly HashSet<string> PhraseTailStopR9 = new() { "the", "a", "an", "to", "of", "and", "for", "with", "in", "on", "at", "is", "are", "but", "or", "by", "as", "if", "so", "my", "your", "i" };

    private List<string> StringsR9(string sql, string? arg = null)
    {
        var o = new List<string>();
        lock (_dbLock)
        {
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = sql;
            if (arg != null) cmd.Parameters.AddWithValue("$a", arg);
            using var r = cmd.ExecuteReader();
            while (r.Read()) o.Add(r.GetString(0));
        }
        return o;
    }

    private List<string> OwnContinuation(string word, int maxExtra)
    {
        var lw = word.ToLowerInvariant();
        var sentences = StringsR9("SELECT sentence FROM style_sentences WHERE instr(' ' || lower(sentence) || ' ', $a) > 0 ORDER BY count DESC, last_used DESC LIMIT 6;", " " + lw + " ");
        const string enders = ".,!?;:";
        foreach (var s in sentences)
        {
            var toks = s.Trim().Split(' ', StringSplitOptions.RemoveEmptyEntries);
            var i = Array.FindIndex(toks, t => t.ToLowerInvariant() == lw);
            if (i < 0 || i >= toks.Length - 1) continue;
            var o = new List<string>();
            foreach (var t in toks.Skip(i + 1)) { o.Add(t); if (enders.Contains(t[^1]) || o.Count >= maxExtra) break; }
            var last = o[^1].Trim(enders.ToCharArray());
            if (last.Length == 0) continue;
            o[^1] = last;
            return o;
        }
        return new List<string>();
    }

    /// <summary>Likely next words after a word: his own pairs, n-grams, curated continuations, then word-shape guesses.</summary>
    public List<string> NextWordsAfter(string word)
    {
        var w = new string(word.ToLowerInvariant().Trim().Where(c => char.IsLetter(c) || c == '\'').ToArray());
        if (w.Length == 0) return new List<string>();
        var all = new List<string>();
        all.AddRange(UserWordPicks("", w, 3));
        all.AddRange(StringsR9("SELECT word FROM ngrams WHERE prev_word = $a AND word != '' ORDER BY count DESC LIMIT 4;", w));
        all.AddRange(ContextualNextWords(w));
        if (CommonNextWordBigrams.TryGetValue(w, out var cn)) all.AddRange(cn);
        var cf = ContentWordFallback(w); if (cf != null) all.AddRange(cf);
        var seen = new HashSet<string>();
        return all.Select(x => x.ToLowerInvariant() == "i" ? "I" : x)
            .Where(x => x.ToLowerInvariant() != w && !x.Any(char.IsDigit) && seen.Add(x.ToLowerInvariant()) && IsShowablePill(x, "")).ToList();
    }

    private string? BuildPhrase(string lead, int variant, int maxWords)
    {
        var lw = lead.ToLowerInvariant();
        var tokens = new List<string> { lead };
        var commonLead = CommonWordsSet.Contains(lw) || (TypoCorrector.Shared.Rank(lw) ?? int.MaxValue) < 1500;
        if (variant == 0 && !commonLead)
        {
            var own = OwnContinuation(lw, maxWords - 1);
            if (own.Count > 0 && own.All(t => IsShowablePill(t, "") && !t.Any(char.IsDigit))) tokens.AddRange(own);
        }
        if (tokens.Count == 1)
        {
            var cur = lw;
            var used = new HashSet<string> { lw };
            while (tokens.Count < 3)
            {
                var cands = NextWordsAfter(cur).Where(x => !used.Contains(x.ToLowerInvariant())).ToList();
                var c = tokens.Count == 1 ? (cands.Count > variant ? cands[variant] : cands.FirstOrDefault()) : cands.FirstOrDefault();
                if (c == null) break;
                tokens.Add(c); used.Add(c.ToLowerInvariant()); cur = c.ToLowerInvariant();
            }
        }
        while (tokens.Count > 2 && PhraseTailStopR9.Contains(tokens[^1].ToLowerInvariant())) tokens.RemoveAt(tokens.Count - 1);
        return tokens.Count >= 2 ? string.Join(" ", tokens) : null;
    }

    /// <summary>2-4 word phrases extending the top word pills; own sentences first, then n-grams, then common continuations.</summary>
    public List<string> ExtendWordsToPhrases(IEnumerable<string> words, string prefix, IEnumerable<string> exclude, int limit = 3, int maxWords = 4)
    {
        var wl = words.ToList();
        var seen = new HashSet<string>(exclude.Concat(wl).Select(x => x.ToLowerInvariant().Trim()));
        var leads = wl.Select(x => x.Trim()).Where(x => x.Length > 0 && !x.Contains(' ') && !x.StartsWith("ⓘ") && IsShowablePill(x, prefix)).Take(3).ToList();
        var o = new List<string>();
        for (var variant = 0; variant <= 1; variant++)
            foreach (var lead in leads)
            {
                if (o.Count >= limit) return o;
                var p = BuildPhrase(lead, variant, maxWords);
                if (p != null && seen.Add(p.ToLowerInvariant())) o.Add(p);
            }
        return o;
    }

    public List<string> GuessWords(string prefix, string previousWord, bool atStart, IReadOnlyList<string> have, int count = 3)
    {
        if (prefix.Length == 0 && !atStart && ContentWordFallback(previousWord) is { } cf)
            return cf.Concat(have).Distinct(StringComparer.OrdinalIgnoreCase).Take(Math.Max(count, have.Count)).ToList();
        var outList = new List<string>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        void Add(string w) { var t = w.Trim(); if (t.Length > 0 && seen.Add(t)) outList.Add(t); }
        var lp = prefix.ToLowerInvariant();
        var fix0 = prefix.Length == 0 ? null : (TypoCorrection(prefix) ?? TypoCorrection(prefix, isPartial: true))?.ToLowerInvariant();
        foreach (var h in have)
        {
            var lw = h.ToLowerInvariant();
            if (prefix.Length == 0 || lw == lp || (fix0 != null && lw == fix0) || (lw.StartsWith(lp) && IsPresentableWord(lw))) Add(h);
        }
        if (fix0 != null && fix0 != lp && outList.Count < count) Add(fix0);         // v1.50: frequent/recent personal completions take slots 2-3, not buried         // under dictionary frequency ("D" -> Do/Did/Don't/Doctor, no "done").         if (prefix.Length > 0)         {             var slot = Math.Min(1, outList.Count);             foreach (var w in UserWordPicks(prefix, previousWord, 3))             {                 if (slot >= 3) break;                 if (seen.Add(w.ToLowerInvariant())) { outList.Insert(slot, w); slot++; }             }         }
        bool Completes() => outList.Any(w => w.StartsWith(prefix, StringComparison.OrdinalIgnoreCase) && w.Length > prefix.Length);
        if (outList.Count >= count && (prefix.Length == 0 || IsKnownWord(prefix) || Completes())) return outList;
        var prev = previousWord.ToLowerInvariant().Trim('.', ',', '!', '?', ';', ':', '"');
        if (prefix.Length == 0)
        {
            if (atStart || prev.Length == 0) foreach (var w in StarterWords) Add(w);
            if (prev.Length > 0)
            {
                foreach (var w in ContextualNextWords(prev)) Add(w);
                if (CommonNextWordBigrams.TryGetValue(prev, out var nx)) foreach (var w in nx) Add(w);
                foreach (var w in PrefixMatches("", prev, limit: 6, includeUncensoredFallback: false)) Add(w);
            }
            foreach (var w in FillerWords) Add(w);
        }
        else
        {
            foreach (var w in TypoCorrector.Shared.TopCompletions(prefix, 6)) Add(w);
            if (outList.Count < count) foreach (var w in FuzzyWordMatches(prefix, limit: 6).Where(w => w.StartsWith(lp.Length >= 2 ? lp[..2] : lp, StringComparison.OrdinalIgnoreCase))) Add(w);
            if (outList.Count < count) foreach (var w in FillerWords) Add(w);
            // Only complete real words (or ones he learned): never the typed fragment or a misspelling.
            outList.RemoveAll(w => w.ToLowerInvariant() == lp && !(IsPresentableWord(lp) && ShouldEchoTypedWord(lp)));
        }
        return outList.Take(Math.Max(count, have.Count)).ToList();
    }

    /// <summary>True when a pill is made only of complete real words (dictionary or learned): never a typed
    /// fragment ("qui", "th") or a misspelling ("quicly"). Digits and contractions are fine.</summary>
    public bool IsShowablePill(string item, string typedPrefix)
    {
        var t = item.Trim();
        if (t.Length == 0) return false;
        var typed = typedPrefix.ToLowerInvariant();
        var tokens = t.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        static string Clean(string s) => s.ToLowerInvariant().Trim(s.Where(c => !char.IsLetterOrDigit(c) && c != '\'' && c != '\u2019').Distinct().ToArray());
        if (tokens.Length == 1)
        {
            var lw = Clean(t);
            if (lw.Length == 0) return false;
            if (UserVocabHas(lw)) return true;
            if (lw.Any(char.IsDigit)) return false;
            if (lw.Contains('\'') || lw.Contains('\u2019')) return true;
            if (typed.Length > 0 && lw == typed) return IsPresentableWord(lw) && ShouldEchoTypedWord(lw);
            return IsPresentableWord(lw);
        }
        foreach (var tok in tokens)
        {
            var lw = Clean(tok);
            if (lw.Length == 1 && lw != "a" && lw != "i") return false;
            if (lw.Length <= 1 || lw.Any(char.IsDigit) || lw.Contains('\'') || lw.Contains('\u2019') || tok.Contains('@')) continue;
            if (UserVocabHas(lw)) continue;
            if (!IsPresentableWord(lw)) return false;
        }
        return true;
    }

    public bool IsPresentableWord(string word)
    {
        var lw = word.ToLowerInvariant();
        if (lw.Length == 0) return false;
        if (UserVocabHas(lw)) return true;
        return TypoCorrection(lw) == null && (IsKnownWord(lw) || lw.Length <= 2);
    }

    /// <summary>One low-confidence phrase so the phrase row is never empty.</summary>
    public string? GuessPhrase(IEnumerable<string> candidates, string sentence, bool hasTrailingSpace, string prefix,
        string previousWord, IReadOnlyList<string> topWords, int maxWords = 6)
    {
        var atStart = string.IsNullOrWhiteSpace(sentence);
        var typed = prefix.ToLowerInvariant();
        var prev = previousWord.ToLowerInvariant();
        foreach (var raw in candidates)
        {
            var phrase = raw.Trim();
            var tokens = phrase.Split(' ', StringSplitOptions.RemoveEmptyEntries).Select(t => t.ToLowerInvariant().Trim('.', ',', '!', '?', ';', ':', '"')).Where(t => t.Length > 0).ToList();
            if (tokens.Count == 0 || tokens.Count > Math.Min(maxWords, 6)) continue;
            if (!atStart && tokens.Count < 2) continue;
            if (typed.Length > 0 && !tokens[0].StartsWith(typed)) continue;
            if (prev.Length > 0 && typed.Length == 0 && tokens.Contains(prev)) continue;
            var clean = tokens.All(t => { var letters = new string(t.Where(char.IsLetter).ToArray()); return letters.Length == 0 || TypoCorrection(letters) == null; });
            if (clean) return phrase;
        }
        if (atStart) return StarterPhrases[0];
        string? lead = topWords.FirstOrDefault(w => IsPresentableWord(w) && (typed.Length == 0 || w.StartsWith(typed, StringComparison.OrdinalIgnoreCase)));
        if (lead == null && typed.Length > 0)
        {
            var fix = TypoCorrection(typed) ?? TypoCorrection(typed, isPartial: true);
            if (fix != null && !fix.Equals(typed, StringComparison.OrdinalIgnoreCase)) lead = fix;
        }
        if (lead == null && typed.Length > 0 && TypoCorrection(typed) == null && IsKnownWord(typed)) lead = prefix;
        if (lead == null) return null;
        var l = lead.ToLowerInvariant();
        string? next = ContextualNextWords(l).FirstOrDefault() ?? (CommonNextWordBigrams.TryGetValue(l, out var nn) ? nn.FirstOrDefault() : null);
        if (next != null && next.ToLowerInvariant() != l) return lead + " " + next;
        return lead + " " + (DefaultNextWord.TryGetValue(l, out var d) ? d : "and");
    }

    private bool IsStrongBigram(string prev, string word)
    {
        if (prev.Length == 0) return false;
        if (CommonNextWordBigrams.TryGetValue(prev, out var nx) && nx.Any(w => w.Equals(word, StringComparison.OrdinalIgnoreCase))) return true;
        if (ContextualNextWords(prev).Any(w => w.Equals(word, StringComparison.OrdinalIgnoreCase))) return true;
        lock (_dbLock)
        {
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "SELECT COALESCE(SUM(count), 0) FROM ngrams WHERE prev_word = $p AND lower(word) = $w;";
            cmd.Parameters.AddWithValue("$p", prev);
            cmd.Parameters.AddWithValue("$w", word);
            return Convert.ToInt32(cmd.ExecuteScalar()) >= 2;
        }
    }

    /// <summary>Phrase gate (round 7b): mid-word the first word completes the typed letters; after a space it is a top-6 next word
    /// or a strong bigram; no off-topic tails ("see the pen"), typos or repeats.</summary>
    public List<string> RelevantPhrases(IEnumerable<string> phrases, string sentence, bool hasTrailingSpace, string prefix,
        string previousWord, IReadOnlyList<string> topWords, bool hasConversation, int maxWords = 6, int limit = 3, string contextText = "")
    {
        var atStart = string.IsNullOrWhiteSpace(sentence);
        var midWord = !atStart && !hasTrailingSpace && !string.IsNullOrEmpty(prefix);
        var agree = new HashSet<string>(topWords.Take(6).Select(w => w.ToLowerInvariant()));
        var prev = previousWord.ToLowerInvariant();
        var typed = prefix.ToLowerInvariant().Trim('.', ',', '!', '?', ';', ':', '"');
        var ctxTokens = new HashSet<string>(System.Text.RegularExpressions.Regex.Split(contextText.ToLowerInvariant(), "[^\\p{L}']+").Where(t => t.Length > 0));
        var seen = new HashSet<string>();
        var outList = new List<string>();
        foreach (var raw in phrases)
        {
            var phrase = raw.Trim();
            var tokens = phrase.Split(' ', StringSplitOptions.RemoveEmptyEntries)
                .Select(t => t.ToLowerInvariant().Trim(t.Where(c => !char.IsLetterOrDigit(c) && c != '\'' && c != '’').Distinct().ToArray()))
                .Where(t => t.Length > 0).ToList();
            if (tokens.Count == 0 || tokens.Count > Math.Min(maxWords, 6) || !seen.Add(phrase.ToLowerInvariant())) continue;
            var first = tokens[0];
            if (midWord)
            {
                if (tokens.Count < 2 || !first.StartsWith(typed) || first == typed) continue;
                if (!agree.Contains(first) && (TypoCorrector.Shared.Rank(first) ?? int.MaxValue) >= 3000) continue;
            }
            else if (!atStart)
            {
                if (tokens.Count < 2) continue;
                if (!agree.Contains(first) && !IsStrongBigram(prev, first)) continue;
                if (prev.Length > 0 && tokens.Contains(prev)) continue;
            }
            if (!(atStart && hasConversation))
            {
                var checkedTokens = atStart ? tokens : tokens.Skip(1).ToList();
                var supported = checkedTokens.All(t =>
                {
                    var letters = new string(t.Where(c => char.IsLetter(c) || c == '\'' || c == '’').ToArray());
                    if (letters.Length == 0 || t.Any(char.IsDigit)) return true;
                    if ((TypoCorrector.Shared.Rank(letters) ?? int.MaxValue) < 1500) return true;
                    if (ctxTokens.Contains(letters)) return true;
                    return UserWordCount(letters) >= 1 || UserVocabHas(letters);
                });
                if (!supported) continue;
            }
            var clean = tokens.All(t =>
            {
                var letters = new string(t.Where(c => char.IsLetter(c) || c == '\'' || c == '’').ToArray());
                if (letters.Length == 0 || t.Any(char.IsDigit)) return true;
                if (letters.Contains('\'') || letters.Contains('’')) return true;
                if (TypoCorrection(letters) != null) return false;
                return letters.Length == 1 || IsValidWord(letters);
            });
            if (!clean) continue;
            outList.Add(phrase);
            if (outList.Count == limit) break;
        }
        return outList;
    }

    private static List<string> PhraseChunks(string sentence)
    {
        var outList = new List<string>();
        foreach (var clause in sentence.Split(new[] { ',', ';', ':', '.', '!', '?' }, StringSplitOptions.RemoveEmptyEntries).Select(c => c.Trim()))
        {
            var w = clause.Split(' ', StringSplitOptions.RemoveEmptyEntries);
            if (w.Length < 2) continue;
            if (w.Length <= 6) { outList.Add(string.Join(' ', w)); continue; }
            for (int i = 0; i < w.Length - 1; i += 3) outList.Add(string.Join(' ', w.Skip(i).Take(6)));
        }
        return outList.Distinct().Take(12).ToList();
    }
}
