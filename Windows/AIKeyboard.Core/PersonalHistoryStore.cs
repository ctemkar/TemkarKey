using System.IO.Compression;
using System.Reflection;
using System.Text;
using System.Text.RegularExpressions;
using Microsoft.Data.Sqlite;

namespace AIKeyboard.Core;

public sealed partial class PersonalHistoryStore : IDisposable
{
    public static PersonalHistoryStore Shared { get; } = new();

    private readonly SqliteConnection _connection;
    private readonly object _dbLock = new();
    public string DatabasePath { get; }

    public PersonalHistoryStore(string? databasePath = null)
    {
        if (!string.IsNullOrWhiteSpace(databasePath))
        {
            DatabasePath = databasePath;
        }
        else
        {
            var localAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            var dir = Path.Combine(localAppData, "TemkarKeys");
            Directory.CreateDirectory(dir);
            DatabasePath = Path.Combine(dir, "history.sqlite");
        }

        _connection = new SqliteConnection($"Data Source={DatabasePath};Pooling=True");
        _connection.Open();
        InitializeDatabase();
    }

    public void Dispose()
    {
        lock (_dbLock)
        {
            _connection.Dispose();
        }
    }

    private void InitializeDatabase()
    {
        lock (_dbLock)
        {
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = """
                PRAGMA journal_mode=WAL;
                PRAGMA synchronous=NORMAL;
                CREATE TABLE IF NOT EXISTS ngrams (
                    prev_word TEXT NOT NULL,
                    word TEXT NOT NULL,
                    count INTEGER NOT NULL DEFAULT 1,
                    last_used REAL NOT NULL,
                    PRIMARY KEY (prev_word, word)
                );
                CREATE INDEX IF NOT EXISTS idx_ngrams_word ON ngrams(word);
                CREATE TABLE IF NOT EXISTS style_sentences (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    sentence TEXT NOT NULL UNIQUE,
                    count INTEGER NOT NULL DEFAULT 1,
                    last_used REAL NOT NULL
                );
                CREATE INDEX IF NOT EXISTS idx_sentences_last_used ON style_sentences(last_used DESC);
                """;
            cmd.ExecuteNonQuery();
            EnsureLearnTables();

            SeedDefaultsIfNeeded();
        }
    }

    private void SeedDefaultsIfNeeded()
    {
        var now = DateTimeOffset.UtcNow.ToUnixTimeSeconds() - 86400.0;

        long rowCount = 0;
        using (var countCmd = _connection.CreateCommand())
        {
            countCmd.CommandText = "SELECT COUNT(*) FROM ngrams;";
            rowCount = Convert.ToInt64(countCmd.ExecuteScalar() ?? 0L);
        }

        using var tx = _connection.BeginTransaction();
        if (rowCount == 0)
        {
            var starterWords = new (string Prev, string Word)[]
            {
                ("", "the"), ("", "that"), ("", "this"), ("", "there"), ("", "they"), ("", "their"),
                ("", "what"), ("", "when"), ("", "where"), ("", "which"), ("", "with"), ("", "would"),
                ("", "about"), ("", "after"), ("", "again"), ("", "already"), ("", "also"), ("", "always"),
                ("", "around"), ("", "because"), ("", "before"), ("", "being"), ("", "between"), ("", "building"),
                ("", "could"), ("", "doing"), ("", "going"), ("", "good"), ("", "great"), ("", "have"),
                ("", "having"), ("", "heading"), ("", "hello"), ("", "here"), ("", "home"), ("", "just"),
                ("", "know"), ("", "later"), ("", "like"), ("", "looking"), ("", "make"), ("", "maybe"),
                ("", "meeting"), ("", "morning"), ("", "much"), ("", "need"), ("", "never"), ("", "next"),
                ("", "night"), ("", "okay"), ("", "other"), ("", "people"), ("", "please"), ("", "probably"),
                ("", "really"), ("", "right"), ("", "should"), ("", "since"), ("", "some"), ("", "something"),
                ("", "soon"), ("", "still"), ("", "sure"), ("", "thanks"), ("", "thank"), ("", "think"),
                ("", "today"), ("", "tomorrow"), ("", "tonight"), ("", "want"), ("", "well"), ("", "will"),
                ("", "work"), ("", "working"), ("", "yeah"), ("", "yesterday"),
                ("i", "am"), ("am", "heading"), ("heading", "to"), ("going", "to"), ("want", "to"),
                ("need", "to"), ("have", "to"), ("thank", "you"), ("see", "you"), ("let", "me")
            };

            using var stmt = _connection.CreateCommand();
            stmt.Transaction = tx;
            stmt.CommandText = "INSERT OR IGNORE INTO ngrams (prev_word, word, count, last_used) VALUES ($prev, $word, 1, $now);";
            var pPrev = stmt.CreateParameter(); pPrev.ParameterName = "$prev"; stmt.Parameters.Add(pPrev);
            var pWord = stmt.CreateParameter(); pWord.ParameterName = "$word"; stmt.Parameters.Add(pWord);
            var pNow = stmt.CreateParameter(); pNow.ParameterName = "$now"; pNow.Value = now; stmt.Parameters.Add(pNow);
            foreach (var (prev, word) in starterWords)
            {
                pPrev.Value = prev;
                pWord.Value = word;
                stmt.ExecuteNonQuery();
            }
        }

        var starterBigrams = new (string Prev, string Word)[]
        {
            ("i", "am"), ("i", "will"), ("i", "think"), ("i", "need"),
            ("am", "going"), ("am", "on"), ("am", "heading"),
            ("going", "to"), ("heading", "to"), ("want", "to"), ("need", "to"), ("have", "to"),
            ("to", "the"), ("to", "be"), ("to", "see"), ("to", "get"),
            ("the", "office"), ("the", "meeting"), ("the", "details"),
            ("on", "my"), ("my", "way"), ("way", "there"), ("there", "soon"),
            ("let", "me"), ("me", "know"), ("know", "when"), ("when", "you"),
            ("you", "are"), ("are", "free"), ("are", "you"), ("how", "are"),
            ("see", "you"), ("you", "soon"), ("you", "later"),
            ("thank", "you"), ("thanks", "for"), ("for", "the"),
            ("sounds", "good"), ("good", "to"), ("to", "me"),
            ("i'll", "be"), ("be", "there"), ("can", "you"), ("could", "you"),
            ("at", "the"), ("in", "the"), ("with", "you"), ("right", "now")
        };

        using (var bStmt = _connection.CreateCommand())
        {
            bStmt.Transaction = tx;
            bStmt.CommandText = "INSERT OR IGNORE INTO ngrams (prev_word, word, count, last_used) VALUES ($prev, $word, 1, $now);";
            var pPrev = bStmt.CreateParameter(); pPrev.ParameterName = "$prev"; bStmt.Parameters.Add(pPrev);
            var pWord = bStmt.CreateParameter(); pWord.ParameterName = "$word"; bStmt.Parameters.Add(pWord);
            var pNow = bStmt.CreateParameter(); pNow.ParameterName = "$now"; pNow.Value = now; bStmt.Parameters.Add(pNow);
            foreach (var (prev, word) in starterBigrams)
            {
                pPrev.Value = prev;
                pWord.Value = word;
                bStmt.ExecuteNonQuery();
            }
        }

        var starterSentences = new[]
        {
            "I am heading to the office now.",
            "On my way there soon.",
            "Let me know when you are free.",
            "Let me know if you need anything else.",
            "Thanks, sounds good to me!",
            "I'll check and get back to you.",
            "I'm on it, give me a few minutes.",
            "Can you share the latest status?",
            "What is the current status?",
            "Everything looks good on my end.",
            "I'll take a look right now.",
            "Sounds like a good plan.",
            "Sorry for the delay, checking now.",
            "Could you send me the details?",
            "Thank you for the update!"
        };

        using (var sStmt = _connection.CreateCommand())
        {
            sStmt.Transaction = tx;
            sStmt.CommandText = "INSERT OR IGNORE INTO style_sentences (sentence, count, last_used) VALUES ($s, 1, $now);";
            var pSent = sStmt.CreateParameter(); pSent.ParameterName = "$s"; sStmt.Parameters.Add(pSent);
            var pNow = sStmt.CreateParameter(); pNow.ParameterName = "$now"; pNow.Value = now; sStmt.Parameters.Add(pNow);
            foreach (var s in starterSentences)
            {
                pSent.Value = s;
                sStmt.ExecuteNonQuery();
            }
        }

        tx.Commit();
    }

    public void RecordWord(string word, string previousWord = "", bool force = false)
    {
        RecordToken(word, previousWord);
        var trimmed = word.Trim();
        if (trimmed.Length < 2 || trimmed.Any(char.IsWhiteSpace)) return;
        var lower = trimmed.ToLowerInvariant();
        if (!force)
        {
            // Never learn typos or junk fragments ("th", "adn"): they would come back as suggestions.
            if (lower.Length == 2 && !ValidTwoLetterWords.Contains(lower) && !ProtectedWords.Contains(lower)) return;
            if (TypoCorrection(lower) != null)
            {
                var best = TypoCorrector.Shared.BestCorrection(lower);
                if (best is { } b && b.Distance <= 0.6 && b.Rank < 10000) return;
            }
        }
        var cleanWord = (lower == "i" || lower.StartsWith("i'")) ? ("I" + lower[1..]) : lower;
        var cleanPrev = previousWord.Trim().ToLowerInvariant();
        var now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();

        Task.Run(() =>
        {
            lock (_dbLock)
            {
                using var cmd = _connection.CreateCommand();
                cmd.CommandText = """
                    INSERT INTO ngrams (prev_word, word, count, last_used)
                    VALUES ($prev, $word, 1, $now)
                    ON CONFLICT(prev_word, word) DO UPDATE SET
                        count = count + 1,
                        last_used = excluded.last_used;
                    """;
                cmd.Parameters.AddWithValue("$prev", cleanPrev);
                cmd.Parameters.AddWithValue("$word", cleanWord);
                cmd.Parameters.AddWithValue("$now", now);
                cmd.ExecuteNonQuery();
            }
        });
    }

    // Learn only what he typed (round 8): accepted suggested phrases are not his words.
    private readonly List<(string Text, DateTime At)> _generated = new();

    /// <summary>Call when he accepts a multi-word suggestion; unless it is one of his own sentences, it is kept out of learning.</summary>
    public void MarkGenerated(string phrase)
    {
        var t = phrase.Trim();
        if (!t.Contains(' ') || OwnSentenceExists(t)) return;
        lock (_generated) { _generated.Add((t, DateTime.UtcNow)); while (_generated.Count > 30) _generated.RemoveAt(0); }
    }

    private int GeneratedSpanStart(string sentence)
    {
        lock (_generated)
        {
            for (int i = _generated.Count - 1; i >= 0; i--)
            {
                if (DateTime.UtcNow - _generated[i].At > TimeSpan.FromHours(1)) continue;
                var idx = sentence.IndexOf(_generated[i].Text, StringComparison.OrdinalIgnoreCase);
                if (idx >= 0) return idx;
            }
        }
        return -1;
    }

    public bool OwnSentenceExists(string s)
    {
        lock (_dbLock)
        {
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "SELECT 1 FROM style_sentences WHERE lower(sentence) = lower($s) LIMIT 1;";
            cmd.Parameters.AddWithValue("$s", s);
            return cmd.ExecuteScalar() != null;
        }
    }

    public void RecordSentence(string sentence, bool learnTokens = true)
    {
        var clean = sentence.Trim();
        var gen = GeneratedSpanStart(clean);
        if (gen >= 0)
        {
            if (learnTokens)
            {
                var p0 = "";
                foreach (var t in clean[..gen].Split(' ', StringSplitOptions.RemoveEmptyEntries)) { RecordToken(t, p0); p0 = t; }
            }
            return;
        }
        var n = clean.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length;
        if (n < 2) return;
        if (learnTokens)
        {
            // Learn once: every word and word pair in what was typed, exact casing.
            var p = "";
            foreach (var t in clean.Split(' ', StringSplitOptions.RemoveEmptyEntries)) { RecordToken(t, p); p = t; }
        }
        // Long sentences also leave short phrases behind; the whole sentence is kept verbatim up to 40 words.
        if (n > 12)
        {
            foreach (var chunk in PhraseChunks(clean)) RecordSentence(chunk, learnTokens: false);
            if (n > 40 || clean.Length > 400) return;
        }
        var now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();

        Task.Run(() =>
        {
            lock (_dbLock)
            {
                using var cmd = _connection.CreateCommand();
                cmd.CommandText = """
                    INSERT INTO style_sentences (sentence, count, last_used)
                    VALUES ($s, 1, $now)
                    ON CONFLICT(sentence) DO UPDATE SET
                        count = count + 1,
                        last_used = excluded.last_used;
                    """;
                cmd.Parameters.AddWithValue("$s", clean);
                cmd.Parameters.AddWithValue("$now", now);
                cmd.ExecuteNonQuery();
            }
        });
    }

    /// <summary>Word suggestions. After a space, uncommon personal words are only offered with
    /// sentence evidence (no "vietnam" after "I live in "); while typing, junk fragments are dropped.</summary>
            // v1.60 grammar verb frames + conditional frequency (synthetic examples).
        public static List<string> VerbFrameTokens(string text) => System.Text.RegularExpressions.Regex.Split(text.ToLowerInvariant(), "[^a-z]+").Where(x => x.Length > 0).ToList();
        public static List<string> VerbFrameNextWords(string contextBefore) {
            var t = VerbFrameTokens(contextBefore); if (t.Count == 0) return new List<string>(); var last = t[^1];
            var objects = new HashSet<string>{"people","person","him","her","them","you","us","me","everyone","someone","anyone"};
            var verbs = new HashSet<string>{"pay","help","call","give","send","tell","ask","meet","see","bring","show","let","make","take","get","come","go","do","finish","fix","check","read","write","visit","join"};
            if (t.Count >= 2 && t[^2] == "i" && last == "am") return new List<string>{"waiting","working","good","sorry","here","ready","not","going","trying"};
            if (t.Count >= 3 && last == "me" && verbs.Contains(t[^2]) && (t[^3] == "to" || t[^3] == "the")) return new List<string>{"some","the","a","more","back"};
            if (t.Count >= 2 && verbs.Contains(last)) {
                if (t[^2] == "to") return new List<string>{"me","you","him","her","them","us"};
                if (t[^2] == "the" && t.Count >= 5 && objects.Contains(t[^3]) && (t[^4] == "for" || new[]{"asking","telling","wanting","expecting"}.Contains(t[^4]))) return new List<string>{"me","you","him","her","them","us"};
            }
            if (objects.Contains(last)) {
                if (t.Count >= 3 && t[^2] == "for" && new[]{"waiting","wait","looking","hoping","asking","praying"}.Contains(t[^3])) return new List<string>{"to"};
                if (t.Count >= 2 && new[]{"asking","telling","wanting","waiting","expecting","helping","need","want","ask","tell","expect"}.Contains(t[^2])) return new List<string>{"to"};
            }
            return new List<string>();
        }
        public static List<string> VerbFramePhrases(string typed) {
            var t = VerbFrameTokens(typed); if (t.Count == 0) return new List<string>(); var last = t[^1];
            if (t.Count >= 2 && t[^2] == "i" && last == "am") return new List<string>{"waiting for","working on","good","sorry","here","ready"};
            var next = VerbFrameNextWords(typed);
            if (next.FirstOrDefault() == "to") return new List<string>{"to pay me","to help me","to call me","to come"};
            if (t.Count >= 2 && t[^2] == "the" && next.FirstOrDefault() == "me") return new List<string>{"me some money","me"}; // no phrase-replacement insertion on Windows
            if (t.Count >= 3 && last == "me" && t[^2] == "pay") return new List<string>{"some money","the money","back"};
            if (next.FirstOrDefault() == "me") return new List<string>{"me some money","me"};
            return new List<string>();
        }
        public static readonly string[] CommonSentences = {"I will send it tomorrow","Thank you very much","Please wait a little","I understand","I will see what I can do","I am waiting for people to pay me","I am working on it","I am good, thanks","Please let me know","I will call you later","See you tomorrow","Good morning","How are you?","I am sorry","No problem","I will check and let you know","Please send me the details","I need some more time","I am on my way","Talk to you later"};
        public static List<string> CommonSentenceContinuations(string typed) {
            var t = typed.Trim().ToLowerInvariant(); if (t.Length == 0) return CommonSentences.Take(5).ToList();
            return CommonSentences.Where(x => x.ToLowerInvariant().StartsWith(t)).Select(x => x[t.Length..].Trim()).Where(x => x.Length > 0).ToList();
        }

public List<string> PrefixMatches(string prefix, string? previousWord, int limit = 6, bool includeUncensoredFallback = true, string? contextBefore = null)
    {
        var own = UserWordPicks(prefix, previousWord, limit); if (prefix.Length == 0 && contextBefore != null) own = own.Where(w => PersonalNextWordAllowed(w, contextBefore)).ToList();
        var baseList = PrefixMatchesBase(prefix, previousWord, limit, includeUncensoredFallback, contextBefore);
        if (!string.IsNullOrEmpty(contextBefore)) { var ctxWords = ContextWordMatches(prefix, contextBefore, prefix.Length == 0 ? 1 : limit); if (ctxWords.Count > 0) { var ctxSet = new HashSet<string>(ctxWords.Select(w => w.ToLowerInvariant())); var rest = baseList.Where(w => !ctxSet.Contains(w.ToLowerInvariant())).ToList(); if (prefix.Length == 0) rest.InsertRange(Math.Min(2, rest.Count), ctxWords); else rest.InsertRange(0, ctxWords); baseList = rest; } }
                    var grammar = VerbFrameNextWords(contextBefore ?? previousWord ?? "").Where(w => prefix.Length == 0 || w.StartsWith(prefix.ToLowerInvariant())).ToList();
            if (grammar.Count > 0) { var gseen = new HashSet<string>(StringComparer.OrdinalIgnoreCase); return grammar.Concat(own).Concat(baseList).Where(w => gseen.Add(w)).Take(Math.Max(limit, grammar.Count)).ToList(); }
            if (own.Count == 0) return baseList;
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        return (prefix.Length == 0 ? baseList.Concat(own) : own.Concat(baseList)).Where(w => seen.Add(w)).Take(limit).ToList();
    }

    private List<string> PrefixMatchesBase(string prefix, string? previousWord, int limit, bool includeUncensoredFallback, string? contextBefore)
    {
        if (string.IsNullOrEmpty(prefix))
        {
            var ctx = contextBefore ?? previousWord ?? "";
            return PrefixMatchesRaw(prefix, previousWord, limit * 4, includeUncensoredFallback)
                .Where(w => PersonalNextWordAllowed(w, ctx))
                .Take(limit).ToList();
        }
        return PrefixMatchesRaw(prefix, previousWord, limit * 2, includeUncensoredFallback)
            .Where(w =>
            {
                var lw = w.ToLowerInvariant();
                if (!lw.All(c => char.IsLetter(c) || c == '\'')) return false;
                if (lw.Length <= 2 && !ValidTwoLetterWords.Contains(lw)) return false;
                if (lw.Contains('\'') || IsDictionaryOrProtected(lw)) return true;
                return UserWordCount(lw) >= 3 && TypoCorrection(lw) == null;
            })
            .Take(limit).ToList();
    }

    private List<string> PrefixMatchesRaw(string prefix, string? previousWord, int limit, bool includeUncensoredFallback)
    {
        var prev = (previousWord ?? "").Trim().ToLowerInvariant();
        if (string.IsNullOrEmpty(prefix))
        {
            if (string.IsNullOrEmpty(prev)) return [];
            var nextResults = new List<string>();
            lock (_dbLock)
            {
                using var cmd = _connection.CreateCommand();
                cmd.CommandText = """
                    SELECT word FROM ngrams
                    WHERE prev_word = $prev AND count >= 2
                    ORDER BY count DESC, last_used DESC
                    LIMIT $lim;
                    """;
                cmd.Parameters.AddWithValue("$prev", prev);
                cmd.Parameters.AddWithValue("$lim", limit);
                using var reader = cmd.ExecuteReader();
                while (reader.Read())
                {
                    nextResults.Add(reader.GetString(0));
                }
            }

            if (nextResults.Count < limit && CommonNextWordBigrams.TryGetValue(prev, out var fallbackNext))
            {
                var seenNext = new HashSet<string>(nextResults, StringComparer.OrdinalIgnoreCase);
                foreach (var w in fallbackNext)
                {
                    if (seenNext.Add(w))
                    {
                        nextResults.Add(w);
                        if (nextResults.Count >= limit) break;
                    }
                }
            }
            return nextResults.Take(limit).ToList();
        }

        var results = new List<string>();
        lock (_dbLock)
        {
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = """
                SELECT word FROM ngrams
                WHERE word LIKE $pat COLLATE NOCASE
                  AND lower(word) != lower($prefix)
                GROUP BY lower(word)
                ORDER BY
                    MAX(CASE WHEN prev_word = $prev THEN 1 ELSE 0 END) DESC,
                    SUM(count) DESC,
                    MAX(last_used) DESC
                LIMIT $lim;
                """;
            cmd.Parameters.AddWithValue("$pat", prefix + "%");
            cmd.Parameters.AddWithValue("$prefix", prefix);
            cmd.Parameters.AddWithValue("$prev", prev);
            cmd.Parameters.AddWithValue("$lim", limit);
            using var reader = cmd.ExecuteReader();
            while (reader.Read())
            {
                results.Add(reader.GetString(0));
            }
        }

        var lowerPrefix = prefix.ToLowerInvariant();
        var seen = new HashSet<string>(results, StringComparer.OrdinalIgnoreCase);

        if (results.Count < limit)
        {
            foreach (var w in CommonEnglishWords)
            {
                var lw = w.ToLowerInvariant();
                if (lw.StartsWith(lowerPrefix, StringComparison.Ordinal) && lw != lowerPrefix && seen.Add(lw))
                {
                    results.Add(w);
                    if (results.Count >= limit * 2) break;
                }
            }
        }

        if (includeUncensoredFallback && results.Count < limit && lowerPrefix.Length >= 3)
        {
            foreach (var w in UncensoredPrefixMatches(lowerPrefix, limit * 2))
            {
                if (w != lowerPrefix && seen.Add(w))
                {
                    results.Add(w);
                    if (results.Count >= limit * 2) break;
                }
            }
        }

        if (PastParticipleAuxiliaries.Contains(prev) || prev.EndsWith("'ve") || prev.EndsWith("'d"))
        {
            return results
                .OrderByDescending(LooksLikePastParticiple)
                .Take(limit)
                .ToList();
        }

        return results.Take(limit).ToList();
    }

    /// <summary>Phrase suggestions, using the corrected words as context and never offering
    /// phrases with junk fragments or typos.</summary>
    public List<string> SentenceMatches(string startingWith, string conversationContext = "", int limit = 6)
    {
        var fixedText = CorrectedContext(startingWith);
        return SentenceMatchesRaw(fixedText, conversationContext, limit * 2)
            .Where(p => !IsJunkPhrase(p))
            .Take(limit).ToList();
    }

    private List<string> SentenceMatchesRaw(string startingWith, string conversationContext, int limit)
    {
        var hasTrailingSpace = startingWith.Length > 0 && char.IsWhiteSpace(startingWith[^1]);
        var trimmed = startingWith.Trim();
        var contextKeywords = ExtractKeywords(conversationContext);

        var allSaved = new List<string>();
        lock (_dbLock)
        {
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "SELECT sentence FROM style_sentences ORDER BY last_used DESC, count DESC LIMIT 80;";
            using var reader = cmd.ExecuteReader();
            while (reader.Read())
            {
                allSaved.Add(reader.GetString(0));
            }
        }

        if (string.IsNullOrEmpty(trimmed))
        {
            if (string.IsNullOrWhiteSpace(conversationContext))
            {
                return allSaved.Take(limit).ToList();
            }
            var incoming = ReplyComposer.LatestIncoming(conversationContext);
            if (incoming != null) return ReplyComposer.Suggestions(incoming).Take(limit).ToList();

            var lowerCtx = conversationContext.ToLowerInvariant();
            // Reply triggers come from the other person's text, never from the user's own "Me:" lines.
            var othersCtx = string.Join("\n", lowerCtx.Split('\n').Where(l => !l.TrimStart().StartsWith("me:")));
            var recentCtx = othersCtx.Length > 240 ? othersCtx[^240..] : othersCtx;
            (string Trigger, string[] Replies)[] reciprocalPairs =
            [
                    ("have any money", ["I'm sorry to hear that", "What do you need?", "How can I help?"]),
                    ("no money", ["I'm sorry to hear that", "What do you need?", "How can I help?"]),
                ("good morning", ["Good morning!", "Good morning! How are you?"]),
                ("good afternoon", ["Good afternoon!"]),
                ("good evening", ["Good evening!"]),
                ("good night", ["Good night!", "Sleep well!"]),
                ("goodnight", ["Good night!", "Sleep well!"]),
                ("like other people", ["Don't compare yourself to them", "You're doing well in your own way", "What do you wish was different?"]), ("everyone else is doing", ["Don't compare yourself to them", "What do you wish was different?"]),
                ("happy birthday", ["Happy birthday!", "Thank you!"]),
                ("how are you", ["I'm doing well, thanks! How about you?", "Good, thanks! You?"]),
                ("thank you", ["You're welcome!", "No problem!"]),
                ("thanks", ["You're welcome!", "No problem!"]),
                // Replies to the other person's message (screen/clipboard context).
                ("are you free", ["Yes, I'm free!", "Sorry, I'm busy then.", "What time?"]),
                ("want to", ["Sounds good!", "Sure, what time?", "I'd love to!"]),
                ("where are you", ["Where do you mean?", "I'm not sure yet", "Can I tell you later?"]),
                ("what time", ["What time suits you?", "Let me check", "Can we decide later?"]),
                ("are you coming", ["Yes, on my way!", "Running a bit late."]),
                ("can you", ["Sure, no problem!", "Sorry, I can't right now."]),
                ("did you", ["Yes, I did!", "Not yet."]),
                ("call me", ["Calling you now.", "Will call you in a bit."]),
                ("sorry", ["No worries!", "It's okay!"]),
                ("congrat", ["Thank you so much!"])
            ];
            var isQuestion = conversationContext.Contains('?');
            var synthesized = new List<string>();
            foreach (var (trigger, replies) in reciprocalPairs)
            {
                if (recentCtx.Contains(trigger)) synthesized.AddRange(replies);
            }

            var isEmail = lowerCtx.Contains("app: outlook") || lowerCtx.Contains("app: thunderbird") || lowerCtx.Contains("mail");
            var isChat = lowerCtx.Contains("app: telegram") || lowerCtx.Contains("app: whatsapp")
                || lowerCtx.Contains("app: slack") || lowerCtx.Contains("app: discord") || lowerCtx.Contains("app: teams");
            var isCode = lowerCtx.Contains("app: code") || lowerCtx.Contains("app: cursor")
                || lowerCtx.Contains("app: windowsterminal") || lowerCtx.Contains("app: devenv");

            if (contextKeywords.Count > 0)
            {
                var kw1 = contextKeywords[0];
                var kw2 = contextKeywords.Count > 1 ? contextKeywords[1] : null;
                if (isQuestion)
                {
                    synthesized.Add($"Yes, {kw1} looks good.");
                    synthesized.Add($"Let me check on {kw1} and get back to you.");
                    synthesized.Add($"I'll handle {kw1} shortly.");
                    synthesized.Add($"Can you share more about {kw1}?");
                }
                else if (isEmail)
                {
                    synthesized.Add($"Hi, following up on {kw1}.");
                    synthesized.Add($"Please find the {kw1} details below.");
                    synthesized.Add($"Let me know if you have questions on {kw1}.");
                }
                else if (isCode)
                {
                    synthesized.Add($"Fix {kw1}");
                    synthesized.Add($"Update {kw1}");
                    if (kw2 != null) synthesized.Add($"Check {kw1} {kw2}");
                }
                else
                {
                    synthesized.Add($"Let me check on {kw1} now.");
                    synthesized.Add($"Sounds good on {kw1}!");
                    synthesized.Add($"I'll follow up on {kw1} shortly.");
                    if (kw2 != null) synthesized.Add($"Checking {kw1} and {kw2} right now.");
                }
            }
            else if (isEmail)
            {
                synthesized.AddRange(["Hi, following up on this.", "Thanks for reaching out!", "Please find the details below.", "Let me know if you have any questions."]);
            }
            else if (isChat)
            {
                synthesized.AddRange(["On my way there soon.", "Sounds good to me!", "I'll check and get back to you.", "Let me know when you are free."]);
            }

            var scoredEmpty = allSaved.Select(s =>
            {
                var tokens = new HashSet<string>(ExtractKeywords(s), StringComparer.OrdinalIgnoreCase);
                var overlap = contextKeywords.Count(tokens.Contains);
                var score = overlap * 30;
                var lower = s.ToLowerInvariant();
                if (isQuestion && (lower.StartsWith("yes") || lower.StartsWith("i") || lower.StartsWith("sure") || lower.StartsWith("on my") || lower.StartsWith("let me")))
                {
                    score += 10;
                }
                return (Sentence: s, Score: score);
            }).OrderByDescending(x => x.Score).ToList();

            var ordered = contextKeywords.Count == 0
                ? scoredEmpty.Select(x => x.Sentence).Concat(synthesized)
                : scoredEmpty.Where(x => x.Score >= 30).Select(x => x.Sentence)
                    .Concat(synthesized)
                    .Concat(scoredEmpty.Where(x => x.Score < 30).Select(x => x.Sentence));

            var res = new List<string>();
            var seenEmpty = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var item in ordered)
            {
                if (seenEmpty.Add(item))
                {
                    res.Add(item);
                    if (res.Count >= limit) break;
                }
            }
            return res;
        }

        var typedWords = trimmed.Split(' ', StringSplitOptions.RemoveEmptyEntries).ToList();
        var trimmedLower = trimmed.ToLowerInvariant();
        var sentenceHead = hasTrailingSpace
            ? string.Join(' ', typedWords)
            : string.Join(' ', typedWords.Take(typedWords.Count - 1));
        var lastTypedLower = typedWords.LastOrDefault()?.ToLowerInvariant().Trim('.', ',', '!', '?', ';', ':') ?? "";

        // Round 5/6: no live n-gram chains (they stitched personal history into odd phrases).
        var liveCompletions = new List<string>();

        var contextCompletions = new List<string>();
        var isUserQuestion = new[] { "what", "where", "when", "who", "why", "how", "is", "are", "do", "did", "can", "could", "would" }
            .Any(q => trimmedLower.StartsWith(q + " ", StringComparison.Ordinal));

        if (!hasTrailingSpace && lastTypedLower.Length >= 2)
        {
            foreach (var phrase in ContextPhraseMatches(lastTypedLower, conversationContext, limit: 3))
            {
                contextCompletions.Add(isUserQuestion ? $"{phrase}?" : phrase);
            }
        }
        else if (hasTrailingSpace && contextKeywords.Count > 0 &&
                 new[] { "on", "about", "for", "with", "the", "a", "an", "this", "that", "my", "your", "checking", "regarding" }.Contains(lastTypedLower))
        {
            var kw1 = contextKeywords[0];
            var kw2 = contextKeywords.Count > 1 ? contextKeywords[1] : null;
            if (kw2 != null) contextCompletions.Add(isUserQuestion ? $"{kw1} {kw2}?" : $"{kw1} {kw2}");
            contextCompletions.Add($"{kw1} right now.");
            contextCompletions.Add($"{kw1} and update you.");
        }

        var commonContinuations = new List<string>();
        if (hasTrailingSpace)
        {
            if (typedWords.Count >= 2)
            {
                var twoKey = $"{typedWords[^2].ToLowerInvariant()} {lastTypedLower}";
                if (CommonTwoWordContinuations.TryGetValue(twoKey, out var twoList))
                    commonContinuations.AddRange(twoList);
            }
            // One-word continuations only for a one-word message; otherwise "see you " got "are free".
            if (commonContinuations.Count == 0 && typedWords.Count == 1 && CommonContinuationPhrases.TryGetValue(lastTypedLower, out var oneList))
                commonContinuations.AddRange(oneList);
        }
        else if (!string.IsNullOrEmpty(lastTypedLower))
        {
            var pool = new List<string>();
            if (typedWords.Count >= 3)
            {
                var prevTwo = $"{typedWords[^3].ToLowerInvariant()} {typedWords[^2].ToLowerInvariant()}";
                if (CommonTwoWordContinuations.TryGetValue(prevTwo, out var twoList))
                    pool.AddRange(twoList);
            }
            if (typedWords.Count >= 2)
            {
                var prevOne = typedWords[^2].ToLowerInvariant();
                if (CommonContinuationPhrases.TryGetValue(prevOne, out var oneList))
                    pool.AddRange(oneList);
            }
            commonContinuations.AddRange(pool.Where(p => p.StartsWith(lastTypedLower, StringComparison.OrdinalIgnoreCase)));
        }

        var scoredCompletions = new List<(string Completion, int Score)>();
        foreach (var sentence in allSaved)
        {
            var sLower = sentence.ToLowerInvariant();
            if (sLower == trimmedLower) continue;

            var sTokens = new HashSet<string>(ExtractKeywords(sentence), StringComparer.OrdinalIgnoreCase);
            var ctxBoost = contextKeywords.Count(sTokens.Contains) * 15;

            if (sLower.StartsWith(trimmedLower, StringComparison.Ordinal) && sentence.Length > trimmed.Length)
            {
                var comp = CompletionSuffix(sentence, sentenceHead);
                if (comp != null) scoredCompletions.Add((comp, 120 + ctxBoost));
                continue;
            }

            // Mid-sentence anchor: the last two typed words must appear together in the saved
            // sentence and include a content word, so "in " alone never pulls in "in Vietnam".
            var prevTypedLower = hasTrailingSpace
                ? (typedWords.Count >= 2 ? typedWords[^2].ToLowerInvariant().Trim('.', ',', '!', '?', ';', ':') : "")
                : (typedWords.Count >= 2 ? typedWords[^2].ToLowerInvariant().Trim('.', ',', '!', '?', ';', ':') : "");
            var hasContentWord = new[] { prevTypedLower, lastTypedLower }.Any(w => w.Length >= 3 && !StopWords.Contains(w));
            if (lastTypedLower.Length >= 2 && prevTypedLower.Length > 0 && hasContentWord)
            {
                var anchor = hasTrailingSpace ? $" {prevTypedLower} {lastTypedLower} " : $" {prevTypedLower} {lastTypedLower}";
                sLower = " " + sLower;
                var idx = sLower.IndexOf(anchor, StringComparison.Ordinal);
                if (idx >= 0)
                {
                    var startIdx = hasTrailingSpace ? idx + anchor.Length - 1 : idx + prevTypedLower.Length + 1;
                    var tail = (" " + sentence)[startIdx..].Trim();
                    if (tail.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length >= 2)
                    {
                        scoredCompletions.Add((tail, 60 + ctxBoost));
                    }
                }
            }
        }

        var rankedSaved = scoredCompletions.OrderByDescending(x => x.Score).Select(x => x.Completion);
        var combined = new List<string>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

                    var grammarBase = hasTrailingSpace ? startingWith : string.Join(" ", VerbFrameTokens(startingWith).SkipLast(1));
            var grammarPhrases = VerbFramePhrases(grammarBase);
            if (!hasTrailingSpace) grammarPhrases = grammarPhrases.Where(x => x.ToLowerInvariant().StartsWith(lastTypedLower)).ToList();
            var restAll = rankedSaved.Concat(contextCompletions).Concat(CommonSentenceContinuations(grammarBase)).Concat(commonContinuations).Concat(liveCompletions).ToList();
            var restPhrases = grammarPhrases.Count == 0 ? restAll : restAll.Where(x => VerbFrameTokens(x).Intersect(VerbFrameTokens(startingWith).TakeLast(3)).Any()).ToList();
            foreach (var candidate in grammarPhrases.Concat(restPhrases))
        {
            var clean = candidate.Trim();
            if (clean.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length < 2) continue;
            if (seen.Add(clean))
            {
                combined.Add(clean);
                if (combined.Count >= limit) break;
            }
        }
        return combined;
    }

    public List<string> FuzzyWordMatches(string input, int limit = 3)
    {
        var target = input.Trim().ToLowerInvariant();
        if (string.IsNullOrEmpty(target)) return [];

        var userPool = new List<string>();
        lock (_dbLock)
        {
            using var cmd = _connection.CreateCommand();
            cmd.CommandText = "SELECT word FROM ngrams GROUP BY lower(word) ORDER BY SUM(count) DESC, MAX(last_used) DESC LIMIT 250;";
            using var reader = cmd.ExecuteReader();
            while (reader.Read()) userPool.Add(reader.GetString(0));
        }

        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var rankedPool = new List<string>();
        foreach (var w in CommonEnglishWords.Concat(userPool))
        {
            if (seen.Add(w)) rankedPool.Add(w);
        }

        return rankedPool
            .Select((candidate, idx) =>
            {
                var lower = candidate.ToLowerInvariant();
                if (lower == target) return (Word: candidate, Score: double.MaxValue);
                var dist = QwertyEditDistance(target, lower);
                var prefixBonus = lower.StartsWith(target, StringComparison.Ordinal) ? -0.9 : (lower.FirstOrDefault() == target.FirstOrDefault() ? -0.2 : 0.0);
                return (Word: candidate, Score: dist + prefixBonus + idx * 0.0025);
            })
            .Where(x => x.Score < double.MaxValue)
            .OrderBy(x => x.Score)
            .Take(limit)
            .Select(x => x.Word)
            .ToList();
    }

    // Captured-context words ranked by salience, not dictionary frequency:
    // recent, quoted/copy lines, imperatives, questions and names score
    // highest. Common words ("done", "thanks") are not filtered out.
    public static List<(string Word, double Score)> SalientContextScores(string context)
    {
        var text = StripMetadata(context ?? "");
        if (string.IsNullOrWhiteSpace(text)) return new();
        var quoted = new HashSet<string>();
        foreach (var (open, close) in new[] { ('"', '"'), ('\u201c', '\u201d'), ('`', '`') })
        {
            var i = 0;
            while (true)
            {
                var a = text.IndexOf(open, i); if (a < 0) break;
                var b = text.IndexOf(close, a + 1); if (b < 0) break;
                foreach (var w in text.Substring(a + 1, b - a - 1).ToLowerInvariant().Split(new[] { ' ', '\t', '\n', '\r', '.', ',', '!', '?', ';', ':', '(', ')', '[', ']' }, StringSplitOptions.RemoveEmptyEntries)) quoted.Add(w.Trim('\''));
                i = b + 1;
            }
        }
        var stop = new HashSet<string> { "the","a","an","and","or","but","if","then","of","at","by","for","with","about","into","after","over","between","out","before","under","is","are","was","were","be","been","have","has","had","will","would","should","can","could","may","might","must","i","you","he","she","it","we","they","me","him","her","us","them","my","your","his","its","our","their","this","that","these","those","am","as","in","on","to","from","so","than","too","very","just","not" };
        var imperatives = new HashSet<string> { "tell","say","write","type","send","reply","answer","confirm","check","please","ask","call","text","email","share","copy","paste","quote","note","remember","try","make","give","show","read","look","keep","add","remove","update","fix","run","open","close","start","stop","wait","let","use","take","put","set","get","bring","find","help" };
        var toks = new List<(string Raw, string Word, int Sentence, bool First)>();
        var sentence = 0; var first = true; var terminators = new Dictionary<int, char>(); var cur = "";
        void Flush() { if (cur.Length > 0) { toks.Add((cur, cur.ToLowerInvariant(), sentence, first)); first = false; cur = ""; } }
        foreach (var ch in text)
        {
            if (char.IsLetter(ch) || (ch == '\'' && cur.Length > 0)) cur += ch;
            else { Flush(); if (ch == '.' || ch == '!' || ch == '?' || ch == '\n' || ch == '|') { terminators[sentence] = ch; sentence++; first = true; } }
        }
        Flush();
        if (toks.Count == 0) return new();
        var lastSentence = toks.Max(t => t.Sentence);
        var firstWord = new Dictionary<int, string>();
        foreach (var t in toks) firstWord.TryAdd(t.Sentence, t.Word);
        var best = new Dictionary<string, double>(); var lastPos = new Dictionary<string, int>(); var counts = new Dictionary<string, int>();
        for (var idx = 0; idx < toks.Count; idx++)
        {
            var t = toks[idx]; var w = t.Word.Trim('\'');
            if (w.Length < 2 || stop.Contains(w)) continue;
            var score = 2.0 * (idx + 1) / toks.Count;
            var segDist = lastSentence - t.Sentence; if (segDist >= 0 && segDist < 5) score += new[] {1.5,0.9,0.55,0.35,0.2}[segDist];
            if (terminators.TryGetValue(t.Sentence, out var term) && term == '?') score += 1.0;
            if (firstWord.TryGetValue(t.Sentence, out var fw) && imperatives.Contains(fw)) score += t.First ? 0.5 : 2.0;
            if (quoted.Contains(w)) score += 3.0;
            var directiveVerbs = new HashSet<string> {"tell","say","reply","respond","answer","send","type","write"}; if (idx > 0 && toks.Skip(Math.Max(0,idx-4)).Take(Math.Min(4,idx)).Any(p => p.Sentence == t.Sentence && directiveVerbs.Contains(p.Word))) score = Math.Max(score, 4.8);
                if (!t.First && char.IsUpper(t.Raw[0])) score += 1.5;
            if (t.Raw.Length > 2 && t.Raw == t.Raw.ToUpperInvariant()) score += 0.5;
            counts[w] = counts.GetValueOrDefault(w) + 1; lastPos[w] = idx;
            if (score > best.GetValueOrDefault(w, -1)) best[w] = score;
        }
        return best.Select(kv => (kv.Key, kv.Value + Math.Min(0.9, 0.3 * Math.Max(0, counts.GetValueOrDefault(kv.Key, 1) - 1))))
            .OrderByDescending(x => x.Item2).ThenByDescending(x => lastPos.GetValueOrDefault(x.Key)).ToList();
    }

    // v1.51: salient imperative/recent context pick is slot 1, beating personal/dictionary.
    public static List<string> PinContextPick(List<string> row, string prefix, string context, bool atStart)
    {
        var lower = (prefix ?? "").ToLowerInvariant();
        var top = SalientContextScores(context ?? "").FirstOrDefault(x => x.Word.StartsWith(lower) && x.Word != lower);
        if (top.Word == null || top.Score < 3.5) return row;
        var pick = top.Word;
        var cased = (atStart || (prefix != null && prefix.Length > 0 && char.IsUpper(prefix[0]))) ? char.ToUpperInvariant(pick[0]) + pick.Substring(1) : pick;
        var outRow = new List<string> { cased };
        outRow.AddRange(row.Where(w => w.ToLowerInvariant() != pick));
        return outRow;
    }

    public static List<string> ContextWordMatches(string prefix, string conversationContext, int limit = 4)
    {
        var lower = (prefix ?? "").ToLowerInvariant();
        if (string.IsNullOrEmpty(conversationContext)) return new();
        if (lower.Length == 0) return SalientContextScores(conversationContext).Take(limit).Select(x => x.Word).ToList();
        return SalientContextScores(conversationContext)
            .Where(x => x.Word.StartsWith(lower) && x.Word != lower)
            .Take(limit).Select(x => x.Word).ToList();
    }

    public static List<string> ContextPhraseMatches(string prefix, string conversationContext, int limit = 4)
    {
        var lowerPrefix = prefix.Trim().ToLowerInvariant();
        if (lowerPrefix.Length < 2 || string.IsNullOrEmpty(conversationContext)) return [];
        var stripped = StripMetadata(conversationContext);
        var words = Regex.Split(stripped, @"[^A-Za-z0-9]+")
            .Where(w => !string.IsNullOrEmpty(w))
            .ToArray();
        if (words.Length < 2) return [];

        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var phrases = new List<string>();
        for (int i = words.Length - 2; i >= 0; i--)
        {
            var w0 = words[i].ToLowerInvariant();
            if (w0.StartsWith(lowerPrefix, StringComparison.Ordinal) && w0 != lowerPrefix && !StopWords.Contains(w0))
            {
                var w1 = words[i + 1];
                var phrase = (i + 2 < words.Length && !StopWords.Contains(w1.ToLowerInvariant()) && words[i + 2].Length >= 3 && !StopWords.Contains(words[i + 2].ToLowerInvariant()))
                    ? $"{words[i]} {w1} {words[i + 2]}"
                    : $"{words[i]} {w1}";
                if (seen.Add(phrase))
                {
                    phrases.Add(phrase);
                    if (phrases.Count >= limit) break;
                }
            }
        }
        return phrases;
    }

    public static List<string> UncensoredPrefixMatches(string prefix, int limit)
    {
        var lower = prefix.ToLowerInvariant();
        var dict = UncensoredDictionary.Value;
        if (string.IsNullOrEmpty(lower) || dict.Count == 0) return [];

        int lo = 0, hi = dict.Count;
        while (lo < hi)
        {
            int mid = lo + (hi - lo) / 2;
            if (string.CompareOrdinal(dict[mid], lower) < 0) lo = mid + 1;
            else hi = mid;
        }

        var matches = new List<string>();
        for (int idx = lo; idx < dict.Count && dict[idx].StartsWith(lower, StringComparison.Ordinal); idx++)
        {
            if (dict[idx] != lower)
            {
                matches.Add(dict[idx]);
                if (matches.Count >= limit) break;
            }
        }
        return matches;
    }

    private List<string> BuildLivePhrases(List<string> typedWords, bool hasTrailingSpace, int maxCount)
    {
        if (typedWords.Count == 0) return [];
        var lastRaw = typedWords[^1];
        var prevRaw = typedWords.Count >= 2 ? typedWords[^2] : "";

        var startingChains = new List<List<string>>();
        if (hasTrailingSpace)
        {
            foreach (var next in PrefixMatches("", lastRaw, maxCount))
            {
                startingChains.Add([.. typedWords, next]);
            }
        }
        else
        {
            foreach (var comp in PrefixMatches(lastRaw, prevRaw, maxCount))
            {
                var baseList = typedWords.Take(typedWords.Count - 1).ToList();
                var normalized = (char.IsUpper(lastRaw[0]) && comp.Length > 0)
                    ? char.ToUpperInvariant(comp[0]) + comp[1..]
                    : comp;
                baseList.Add(normalized);
                startingChains.Add(baseList);
            }
            if (startingChains.Count == 0) startingChains.Add([.. typedWords]);
        }

        var phrases = new List<string>();
        foreach (var chain in startingChains)
        {
            var words = new List<string>(chain);
            var used = new HashSet<string>(words, StringComparer.OrdinalIgnoreCase);
            for (int step = 0; step < 3; step++)
            {
                var tail = words[^1];
                var next = PrefixMatches("", tail, 3).FirstOrDefault(w => used.Add(w));
                if (next == null) break;
                words.Add(next);
                if (words.Count >= 6) break;
            }
            if (words.Count >= 3 && words.Count > typedWords.Count)
            {
                phrases.Add(string.Join(' ', words));
            }
        }
        return phrases.Take(maxCount).ToList();
    }

    private static string? CompletionSuffix(string fullSentence, string head)
    {
        if (string.IsNullOrEmpty(head)) return fullSentence;
        if (!fullSentence.StartsWith(head, StringComparison.OrdinalIgnoreCase)) return null;
        var tail = fullSentence[head.Length..].Trim();
        return string.IsNullOrEmpty(tail) ? null : tail;
    }

    private static string StripMetadata(string text)
    {
        var cleaned = text;
        foreach (var pattern in new[] { @"App:\s*[^|\]\n]+", @"Window:\s*[^|\]\n]+", @"Field:\s*[^|\]\n]+", @"Timezone:\s*[^|\]\n]+", @"Time:\s*[^|\]\n]+" })
        {
            cleaned = Regex.Replace(cleaned, pattern, " ");
        }
        return cleaned;
    }

    private static List<string> ExtractKeywords(string text)
    {
        if (string.IsNullOrEmpty(text)) return [];
        var cleaned = StripMetadata(text);
        var rawTokens = Regex.Split(cleaned, @"[^A-Za-z0-9]+")
            .Where(t => t.Length is >= 3 and <= 24 && !StopWords.Contains(t.ToLowerInvariant()))
            .ToArray();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var unique = new List<string>();
        for (int i = rawTokens.Length - 1; i >= 0; i--)
        {
            if (seen.Add(rawTokens[i])) unique.Add(rawTokens[i]);
        }
        return unique;
    }

    private static bool LooksLikePastParticiple(string word)
    {
        var lower = word.ToLowerInvariant();
        return lower.EndsWith("ed") || lower.EndsWith("en") || IrregularParticiples.Contains(lower);
    }

    private static double QwertyEditDistance(string a, string b)
    {
        if (a.Length == 0) return b.Length;
        if (b.Length == 0) return a.Length;
        var dp = new double[b.Length + 1];
        for (int j = 0; j <= b.Length; j++) dp[j] = j;
        for (int i = 1; i <= a.Length; i++)
        {
            double prev = dp[0];
            dp[0] = i;
            for (int j = 1; j <= b.Length; j++)
            {
                double temp = dp[j];
                if (a[i - 1] == b[j - 1])
                {
                    dp[j] = prev;
                }
                else
                {
                    double subCost = 1.0;
                    if (QwertyCoords.TryGetValue(a[i - 1], out var c1) && QwertyCoords.TryGetValue(b[j - 1], out var c2))
                    {
                        var d = Math.Sqrt((c1.X - c2.X) * (c1.X - c2.X) + (c1.Y - c2.Y) * (c1.Y - c2.Y));
                        if (d <= 1.5) subCost = 0.45;
                    }
                    dp[j] = Math.Min(prev + subCost, Math.Min(dp[j] + 1.0, dp[j - 1] + 1.0));
                }
                prev = temp;
            }
        }
        return dp[b.Length];
    }

    private static readonly Lazy<List<string>> UncensoredDictionary = new(() =>
    {
        try
        {
            var asm = Assembly.GetExecutingAssembly();
            using var stream = asm.GetManifestResourceStream("AIKeyboard.Core.Resources.uncensored_words.zlib");
            if (stream == null) return [];
            using var deflate = new DeflateStream(stream, CompressionMode.Decompress);
            using var reader = new StreamReader(deflate, Encoding.UTF8);
            return reader.ReadToEnd()
                .Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
                .ToList();
        }
        catch
        {
            return [];
        }
    });

    private static readonly HashSet<string> StopWords = new(StringComparer.OrdinalIgnoreCase)
    {
        "the", "and", "for", "that", "this", "with", "you", "are", "was", "were",
        "have", "has", "had", "not", "but", "what", "when", "where", "how", "who",
        "from", "your", "just", "now", "can", "will", "would", "could", "should",
        "timezone", "time", "app", "window", "selected", "visible", "untitled",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "http", "https", "www", "com", "org", "net"
    };

    private static readonly HashSet<string> PastParticipleAuxiliaries = new(StringComparer.OrdinalIgnoreCase)
    {
        "have", "has", "had", "haven't", "hasn't", "hadn't", "been", "was", "were", "being", "get", "got"
    };

    private static readonly HashSet<string> IrregularParticiples = new(StringComparer.OrdinalIgnoreCase)
    {
        "been", "done", "gone", "seen", "sent", "taken", "given", "written", "spoken", "broken",
        "chosen", "known", "shown", "told", "said", "made", "found", "heard", "left", "kept",
        "felt", "paid", "met", "built", "bought", "brought", "thought", "caught", "taught", "read", "run"
    };

    private static readonly Dictionary<char, (double X, double Y)> QwertyCoords = new()
    {
        ['q'] = (0, 0), ['w'] = (1, 0), ['e'] = (2, 0), ['r'] = (3, 0), ['t'] = (4, 0),
        ['y'] = (5, 0), ['u'] = (6, 0), ['i'] = (7, 0), ['o'] = (8, 0), ['p'] = (9, 0),
        ['a'] = (0.4, 1), ['s'] = (1.4, 1), ['d'] = (2.4, 1), ['f'] = (3.4, 1), ['g'] = (4.4, 1),
        ['h'] = (5.4, 1), ['j'] = (6.4, 1), ['k'] = (7.4, 1), ['l'] = (8.4, 1),
        ['z'] = (1.0, 2), ['x'] = (2.0, 2), ['c'] = (3.0, 2), ['v'] = (4.0, 2),
        ['b'] = (5.0, 2), ['n'] = (6.0, 2), ['m'] = (7.0, 2)
    };

    private static readonly Dictionary<string, string[]> CommonNextWordBigrams = new(StringComparer.OrdinalIgnoreCase)
    {
        ["quickly"] = ["as", "and", "enough", "to"],
        ["as"] = ["possible", "soon", "well", "much", "long"],
        ["possible"] = ["to", "for", "and", "after"],
        ["soon"] = ["as", "after", "enough", "then"],
        ["quite"] = ["a", "well", "good", "sure"],
        ["quick"] = ["question", "call", "reply", "look"],
        ["than"] = ["i", "the", "ever", "you"],
        ["whatever"] = ["you", "happens", "is"],
        ["hope"] = ["you", "to", "that", "this"],
        ["sounds"] = ["good", "great", "like"],
        ["looking"] = ["forward", "for", "at"],
        ["slept"] = ["a lot", "very well", "well", "late", "early"],
        ["woke"] = ["up late", "up early", "up", "up feeling"],
        ["forgot"] = ["to", "where", "what", "about", "that", "my"],
        ["forget"] = ["to", "about", "what", "where", "that", "it"],
        ["remember"] = ["where", "what", "when", "that", "how", "if"],
        ["where"] = ["you", "we", "they", "it", "is", "are"],
        ["what"] = ["you", "happened", "time", "is", "are", "do"],
        ["when"] = ["you", "we", "it", "is", "are", "did"],
        ["how"] = ["you", "are", "much", "long", "many", "about"],
        ["why"] = ["you", "are", "did", "not", "is", "do"],
        ["you"] = ["were", "are", "want", "need", "have", "can"],
        ["were"] = ["you", "there", "going", "at", "in", "on"],
        ["are"] = ["you", "we", "they", "still", "free", "going"],
        ["to"] = ["tell", "go", "be", "see", "get", "check"],
        ["about"] = ["it", "that", "the", "you", "this", "what"],
        ["just"] = ["forgot", "got", "wanted", "checked", "saw", "woke"],
        ["want"] = ["to", "you", "it", "some", "more", "this"],
        ["need"] = ["to", "you", "it", "some", "more", "help"],
        ["going"] = ["to", "home", "out", "now", "back", "there"],
        ["have"] = ["to", "you", "a", "some", "time", "it"],
        ["did"] = ["you", "not", "it", "we", "they", "that"],
        ["do"] = ["you", "not", "it", "we", "they", "that"],
        ["think"] = ["about", "so", "it", "we", "you", "that"],
        ["know"] = ["where", "what", "when", "if", "how", "that"],
        ["I"] = ["am", "was", "will", "just", "think", "forgot"],
        ["i'm"] = ["in", "on", "at", "going", "not", "sorry"],
        ["sorry"] = ["for", "about", "I", "to", "that", "we"],
        ["thanks"] = ["for", "so", "a", "again", "everyone"],
        ["thank"] = ["you", "so", "god", "everyone"],
        ["time"] = ["is", "to", "for", "you", "do", "will"],
        ["please"] = ["let", "send", "call", "tell", "check", "do"],
        ["its"] = ["a", "not", "the", "going", "been", "just"],
        ["it's"] = ["a", "not", "the", "going", "been", "just"],
        ["gonna"] = ["be", "have", "go", "get", "need", "do"],
        ["wanna"] = ["go", "be", "see", "get", "know", "do"],
        ["ready"] = ["to", "for", "when", "now", "soon"],
        ["able"] = ["to"],
        ["will"] = ["be", "you", "do", "have", "see", "get"],
        ["would"] = ["be", "you", "like", "have", "love", "not"],
        ["could"] = ["you", "be", "not", "have", "we", "I"],
        ["should"] = ["be", "we", "I", "you", "have", "not"],
        ["can"] = ["you", "I", "we", "be", "do", "get"],
        ["see"] = ["you", "if", "what", "the", "it", "how"],
        ["talk"] = ["to", "about", "soon", "later", "with"],
        ["call"] = ["me", "you", "him", "her", "back", "later"],
        ["send"] = ["me", "it", "the", "you", "them", "a"],
        ["let"] = ["me", "us", "you", "him", "it", "her"],
        ["get"] = ["it", "the", "a", "back", "to", "some"],
        ["got"] = ["it", "a", "the", "to", "my", "your"],
        ["feel"] = ["like", "better", "good", "bad", "free", "the"],
        ["love"] = ["you", "it", "this", "that", "to", "the"],
        ["like"] = ["to", "a", "the", "this", "that", "it"],
        ["good"] = ["morning", "night", "luck", "to", "idea", "evening"],
        ["nice"] = ["to", "one", "work", "day", "meeting", "idea"],
        ["great"] = ["to", "idea", "job", "news", "day", "work"],
        ["really"] = ["want", "need", "like", "good", "appreciate", "sorry"],
        ["very"] = ["much", "good", "well", "nice", "happy", "sorry"],
        ["hello"] = ["there", "everyone", "sir", "again", "how"],
        ["hey"] = ["there", "how", "man", "are", "what", "can"],
        ["okay"] = ["let", "I", "so", "thanks", "sure", "great"],
        ["ok"] = ["let", "I", "so", "thanks", "sure", "great"],
        ["yes"] = ["I", "please", "we", "that", "of", "sure"],
        ["yeah"] = ["I", "that", "sure", "it", "we", "me"],
        ["sure"] = ["thing", "I", "let", "will", "no", "that"],
        ["maybe"] = ["we", "I", "later", "tomorrow", "you", "not"],
        ["tomorrow"] = ["morning", "at", "I", "is", "we", "afternoon"],
        ["today"] = ["I", "is", "we", "at", "was", "it"],
        ["tonight"] = ["I", "at", "we", "is", "after", "maybe"],
        ["this"] = ["is", "one", "time", "week", "morning", "weekend"],
        ["that"] = ["is", "was", "you", "I", "we", "would"],
        ["for"] = ["the", "a", "you", "your", "me", "this"],
        ["at"] = ["the", "home", "work", "least", "a", "my"],
        ["on"] = ["the", "my", "it", "a", "monday", "time"],
        ["they"] = ["are", "were", "have", "will", "said", "can"],
        ["we"] = ["are", "can", "will", "have", "should", "need"],
        ["he"] = ["is", "was", "has", "said", "will", "would"],
        ["she"] = ["is", "was", "has", "said", "will", "would"],
        ["there"] = ["is", "are", "was", "will", "you", "were"],
        ["here"] = ["is", "you", "we", "are", "it", "to"],
        ["so"] = ["I", "we", "it", "much", "you", "what"],
        ["but"] = ["I", "it", "we", "you", "if", "then"],
        ["because"] = ["I", "of", "it", "we", "you", "the"],
        ["if"] = ["you", "I", "we", "it", "there", "they"],
        ["then"] = ["we", "I", "you", "it", "what", "the"],
        ["also"] = ["I", "we", "you", "the", "a", "can"],
        ["not"] = ["sure", "a", "the", "going", "yet", "really"],
        ["im"] = ["not", "going", "sorry", "so", "at", "a"],
        ["i'll"] = ["be", "let", "do", "send", "call", "check"],
        ["i've"] = ["been", "got", "a", "just", "never", "had"],
        ["don't"] = ["know", "worry", "forget", "have", "think", "want"],
        ["can't"] = ["wait", "believe", "find", "make", "do", "see"],
        ["live"] = ["in", "with", "on", "at", "near", "there"],
        ["in"] = ["the", "a", "my", "this", "about", "case"],
        ["the"] = ["same", "best", "other", "first", "next", "one"],
        ["a"] = ["lot", "few", "little", "bit", "good", "great"],
        ["and"] = ["then", "I", "the", "a", "we", "you"],
        ["my"] = ["own", "name", "friend", "phone", "number", "email"],
        ["your"] = ["name", "email", "phone", "number", "message", "help"],
        ["me"] = ["know", "a", "the", "to", "your", "about"],
        ["us"] = ["know", "to", "a", "the", "some", "your"],
        ["be"] = ["a", "able", "there", "back", "sure", "in"],
        ["been"] = ["a", "there", "to", "thinking", "working", "busy"],
        ["am"] = ["I", "not", "going", "so", "at", "here"],
        ["was"] = ["a", "not", "the", "going", "just", "there"],
        ["is"] = ["a", "the", "it", "not", "there", "this"],
        ["who"] = ["is", "are", "was", "will", "can", "do"],
        ["which"] = ["one", "is", "are", "of", "was", "means"],
        ["come"] = ["to", "back", "on", "here", "over", "with"],
        ["go"] = ["to", "back", "home", "out", "ahead", "for"],
        ["make"] = ["sure", "a", "it", "the", "me", "some"],
        ["take"] = ["a", "it", "the", "care", "me", "your"],
        ["give"] = ["me", "it", "you", "a", "the", "them"],
        ["tell"] = ["me", "you", "him", "her", "them", "us"],
        ["ask"] = ["him", "her", "them", "me", "if", "for"],
        ["use"] = ["the", "a", "this", "your", "it", "my"],
        ["work"] = ["on", "with", "at", "for", "out", "from"],
        ["meet"] = ["you", "me", "at", "up", "him", "her"],
        ["buy"] = ["a", "it", "the", "some", "me", "this"],
        ["wait"] = ["for", "a", "until", "I", "let", "here"],
        ["help"] = ["me", "you", "with", "us", "out", "them"],
        ["free"] = ["to", "for", "tonight", "tomorrow", "now", "today"],
        ["home"] = ["now", "soon", "later", "by", "at", "tomorrow"],
    };

    private static readonly Dictionary<string, string[]> CommonTwoWordContinuations = new(StringComparer.OrdinalIgnoreCase)
    {
        ["i am"] = ["on my way", "not sure yet", "going to check", "sorry for the delay"],
        ["i just"] = ["got home", "woke up", "forgot about that", "wanted to check"],
        ["are you"] = ["free today?", "free later?", "on your way?", "available right now?"],
        ["do you"] = ["want to go?", "have time today?", "know where it is?"],
        ["can you"] = ["send me that?", "let me know?", "check on that?"],
        ["could you"] = ["send me the details?", "let me know?", "check on that?"],
        ["want to"] = ["go out later?", "meet up today?", "check it out?"],
        ["need to"] = ["check on that", "get back to you", "head out soon"],
        ["what is"] = ["the address?", "the plan for today?", "going on?"],
        ["where are"] = ["you right now?", "you going?", "we meeting?"],
        ["where were"] = ["you earlier?", "you going?", "we supposed to meet?"],
        ["how are"] = ["you doing today?", "things going?", "you feeling?"],
        ["let me"] = ["know when you're free", "check on that", "get back to you"],
        ["thank you"] = ["so much!", "for the update!", "for letting me know!"],
        ["see you"] = ["later today!", "in a bit!", "tomorrow!"],
        ["i'll be"] = ["there soon", "right back", "home soon", "in touch"],
        ["i love"] = ["it!", "this so much!", "that idea!"],
        ["i think"] = ["so too", "we should go", "that works"],
        ["on my"] = ["way there now", "way home"],
        ["what are"] = ["you doing?", "you up to?"]
    };

    private static readonly Dictionary<string, string[]> CommonContinuationPhrases = new(StringComparer.OrdinalIgnoreCase)
    {
        ["forgot"] = ["where you were", "what you said", "to tell you", "about that"],
        ["forget"] = ["about it", "to tell you", "where you were", "what I said"],
        ["remember"] = ["where you were", "what you said", "when we met"],
        ["where"] = ["you were", "you are", "are you going", "is it"],
        ["what"] = ["you said", "happened there", "time are you free", "do you think"],
        ["when"] = ["you are free", "are you coming", "did you get back"],
        ["know"] = ["where you are", "what you mean", "if you are free"],
        ["want"] = ["to go out", "to see you", "to check on"],
        ["need"] = ["to check that", "to go now", "to talk to you"],
        ["just"] = ["got home", "woke up", "checking in", "forgot about that"],
        ["sorry"] = ["for the delay", "I missed that", "about that"]
    };

    private static readonly string[] CommonEnglishWords =
    [
        "the", "be", "to", "of", "and", "a", "in", "that", "have", "I",
        "it", "for", "not", "on", "with", "he", "as", "you", "do", "at",
        "this", "but", "his", "by", "from", "they", "we", "say", "her", "she",
        "or", "an", "will", "my", "one", "all", "would", "there", "their", "what",
        "so", "up", "out", "if", "about", "who", "get", "which", "go", "me",
        "when", "make", "can", "like", "time", "no", "just", "him", "know", "take",
        "people", "into", "year", "your", "good", "some", "could", "them", "see", "other",
        "than", "then", "now", "look", "only", "come", "its", "over", "think", "also",
        "back", "after", "use", "two", "how", "our", "work", "first", "well", "way",
        "even", "new", "want", "because", "any", "these", "give", "day", "most", "us",
        "hello", "hi", "hey", "thanks", "thank", "please", "sorry", "okay", "yes", "yeah",
        "today", "tomorrow", "tonight", "yesterday", "morning", "afternoon", "evening", "night",
        "forgot", "forget", "forgetting", "forgets", "forgotten", "forgive", "forgave", "forgiven",
        "replied", "replies", "replying", "reply", "received", "responded", "returned", "reached",
        "special", "arrangement", "available", "booking", "hotel", "offer", "stay",
        "everything", "something", "anything", "nothing", "everyone", "someone", "anyone",
        "probably", "definitely", "actually", "honestly", "seriously", "especially", "basically",
        "problem", "question", "answer", "reason", "decision", "detail", "details",
        "schedule", "scheduled", "appointment", "reservation", "reserved", "confirm", "confirmed",
        "restaurant", "hospital", "airport", "flight", "ticket", "tickets", "address", "location",
        "happy", "excited", "worried", "tired", "busy", "ready", "done", "late", "early", "fine"
    ];
}
