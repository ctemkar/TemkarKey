using AIKeyboard.Core;
var db = Path.Combine(Path.GetTempPath(), "win_r7d_" + Guid.NewGuid().ToString("N") + ".db");
int fails = 0;
void Check(string name, bool ok, string detail) { if (!ok) fails++; Console.WriteLine((ok ? "PASS " : "FAIL ") + name + " :: " + detail); }
List<string> Pills(PersonalHistoryStore store, string s)
{
    var eng = new PredictorEngine(store);
    var ts = s.EndsWith(' ');
    var words = s.Split(' ', StringSplitOptions.RemoveEmptyEntries);
    var p = ts ? "" : (words.LastOrDefault() ?? "");
    string? pw = ts ? words.LastOrDefault() : (words.Length >= 2 ? words[^2] : null);
    return eng.Predict(s, "", p, pw).Take(6).ToList();
}
void Run(string label, PersonalHistoryStore store, params string[] cases)
{
    foreach (var s in cases) Console.WriteLine($"[{label}] [{s}] -> [{string.Join(" | ", Pills(store, s))}]");
}
void PhraseCheck(PersonalHistoryStore store, string s, bool expectRecall = false)
{
    var pills = Pills(store, s);
    var words = pills.Where(x => !x.Contains(' ')).ToList();
    var phrases = pills.Where(x => x.Contains(' ')).ToList();
    var lastTok = s.EndsWith(' ') ? "" : (s.Split(' ', StringSplitOptions.RemoveEmptyEntries).LastOrDefault() ?? "");
    var ext = phrases.Where(ph => words.Any(w => string.Equals(w, ph.Split(' ')[0], StringComparison.OrdinalIgnoreCase))).ToList();
    var lower = pills.Select(x => x.ToLowerInvariant()).ToList();
    Check("r9-pills-[" + s + "]", pills.Count > 0 && lower.Count == lower.Distinct().Count() && phrases.All(ph => store.IsShowablePill(ph, lastTok)), string.Join(" | ", pills));
    if (expectRecall) Check("r9-recall-first-[" + s + "]", phrases.Count > 0 && phrases[0].StartsWith("my WhatsApp number", StringComparison.OrdinalIgnoreCase), string.Join(" | ", phrases));
    else Check("r9-ext-phrase-[" + s + "]", ext.Count >= 1, string.Join(" | ", ext));
    // inserted text: the typed word is replaced by the phrase, one trailing space, no doubled fragment
    foreach (var ph in ext.Concat(expectRecall && phrases.Count > 0 ? new[] { phrases[0] } : Array.Empty<string>()))
    {
        var baseText = s.Substring(0, s.Length - lastTok.Length);
        var inserted = ph.StartsWith(s, StringComparison.OrdinalIgnoreCase) ? ph + " " : baseText + ph + " ";
        Check("r9-insert-[" + s + "]->" + ph, inserted.EndsWith(' ') && !inserted.EndsWith("  ") && !inserted.ToLowerInvariant().Contains(lastTok.ToLowerInvariant() + lastTok.ToLowerInvariant()) && inserted.StartsWith(s.Substring(0, Math.Max(0, s.Length - lastTok.Length)), StringComparison.Ordinal), "[" + inserted + "]");
    }
}
Console.WriteLine("Build stamp: " + BuildInfo.Stamp);
Check("version-stamp", BuildInfo.Stamp.Length == 12 && BuildInfo.Stamp.All(char.IsDigit), BuildInfo.Stamp);
{
    using var store = new PersonalHistoryStore(db);
    Run("fresh", store, "", "th", "wh", "Can you se", "I live in ", "let me ", "then ", "colour ", "quiet ", "xyzq", "the qu");
    foreach (var s in new[] { "to do it qui", "qui", "quicly", "th", "wh", "xyzq", "" })
    {
        var p = Pills(store, s);
        var last = s.Split(' ', StringSplitOptions.RemoveEmptyEntries).LastOrDefault() ?? "";
        var lower = p.Select(x => x.ToLowerInvariant()).ToList();
        var dupes = lower.Count != lower.Distinct().Count();
        var frag = last.Length > 0 && lower.Contains(last.ToLowerInvariant()) && !store.ShouldEchoTypedWord(last);
        var bad = p.Any(x => x.ToLowerInvariant().Split(' ').Any(t => t == "quicly" || t == "qui"));
        var allReal = p.All(x => store.IsShowablePill(x, last));
        Check("pills-[" + s + "]", p.Count > 0 && !dupes && !frag && !bad && allReal, string.Join(" | ", p));
    }
    foreach (var c9 in new[] { "quic", "tha", "beca" }) PhraseCheck(store, c9);
    foreach (var line in new[] { "Chetan's Nirun condo", "my WhatsApp number is +84 900 000 000", "email me at chetan@example.com" })
    {
        var prev = "";
        foreach (var w in line.Split(' ')) { store.RecordWord(w.Trim('.', ',', '!', '?'), prev); prev = w; }
        store.RecordSentence(line);
    }
    Thread.Sleep(500);
    Run("learned", store, "Nir", "Whats", "whatsapp", "Chetan's ", "Chetan's N", "my WhatsApp", "my WhatsApp number is ", "chet", "+8", "Nirun ", "thier", "teh");
    PhraseCheck(store, "Nir"); PhraseCheck(store, "my Whats", true);
    Check("learn-Nir", Pills(store, "Nir").FirstOrDefault() == "Nirun", string.Join(" | ", Pills(store, "Nir")));
    Check("recall-my-WhatsApp", Pills(store, "my WhatsApp").FirstOrDefault() == "my WhatsApp number is +84 900 000 000", string.Join(" | ", Pills(store, "my WhatsApp")));
    Check("autocorrect-thier", store.Autocorrection("thier") == "their", store.Autocorrection("thier") ?? "null");
    Check("autocorrect-becasue", store.Autocorrection("becasue") == "because", store.Autocorrection("becasue") ?? "null");
    Check("autocorrect-quicly", store.Autocorrection("quicly") == "quickly", store.Autocorrection("quicly") ?? "null");
    Console.WriteLine("autocorrect Nirun=" + (store.Autocorrection("Nirun") ?? "null") + " WhatsApp=" + (store.Autocorrection("WhatsApp") ?? "null"));
}
{
    using var store2 = new PersonalHistoryStore(db);
    Run("restart", store2, "Nir", "Whats", "Chetan's ", "my WhatsApp");
}
{
    // Round 10: going back to fix a word unlearns the wrong one
    var cdb = Path.Combine(Path.GetTempPath(), "win_r10_" + Guid.NewGuid().ToString("N") + ".db");
    using var cs = new PersonalHistoryStore(cdb);
    var pv = ""; foreach (var w in new[] { "zorbix", "cat", "sat" }) { cs.RecordWord(w, pv); pv = w; }
    cs.RecordSentence("zorbix cat sat on the mat"); Thread.Sleep(300);
    Check("r10-learned-before", cs.UserVocabHas("zorbix"), string.Join(" | ", Pills(cs, "zor")));
    cs.ObserveFieldText("zorbix cat sat on the mat"); var rr = cs.ObserveFieldText("zorbex cat sat on the mat");
    cs.RecordWord("zorbex", ""); cs.RecordWord("cat", "zorbex"); Thread.Sleep(300);
    var pz = Pills(cs, "zor");
    Check("r10-unlearned", rr?.Wrong == "zorbix" && !cs.UserVocabHas("zorbix"), rr?.ToString() ?? "null");
    Check("r10-never-suggested", !pz.Any(x => x.ToLowerInvariant().Split(' ').Contains("zorbix")) && pz.Any(x => x.Equals("zorbex", StringComparison.OrdinalIgnoreCase)), string.Join(" | ", pz));
    var pc = Pills(cs, "zorbex ");
    Check("r10-fix-pair", pc.Any(x => x.StartsWith("cat")), string.Join(" | ", pc));
    for (var k = 0; k < 5; k++) cs.RecordWord("Nirun", "");
    cs.ObserveFieldText("at Nirun now"); Check("r10-established-kept", cs.ObserveFieldText("at Niruns now") == null && cs.UserVocabHas("nirun"), "");
    cs.RecordWord("blorp", ""); cs.ObserveFieldText("a blorp here"); Check("r10-delete-only-kept", cs.ObserveFieldText("a here") == null && cs.UserVocabHas("blorp"), "");
}
Console.WriteLine("WIN-SUMMARY fails=" + fails);
