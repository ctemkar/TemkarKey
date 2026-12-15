using AIKeyboard.Core;
int pass = 0, fail = 0;
void Check(string name, bool ok, string detail) { Console.WriteLine($"{(ok ? "PASS" : "FAIL")}|{name}|{detail}"); if (ok) pass++; else fail++; }
var db = Path.Combine(Path.GetTempPath(), $"wk_{Guid.NewGuid():N}", "history.sqlite");
Directory.CreateDirectory(Path.GetDirectoryName(db)!);
var store = new PersonalHistoryStore(db);
var engine = new PredictorEngine(store);
Console.WriteLine($"dict words: {TypoCorrector.Shared.WordCount}");
var typos = new Dictionary<string, string> {
  ["acheive"]="achieve",["calender"]="calendar",["wierd"]="weird",["neccessary"]="necessary",["goverment"]="government",
  ["enviroment"]="environment",["tounge"]="tongue",["truely"]="truly",["finaly"]="finally",["adn"]="and",["waht"]="what",
  ["jsut"]="just",["knwo"]="know",["becasue"]="because",["thier"]="their",["teh"]="the",["hte"]="the",["wiht"]="with",
  ["accomodate"]="accommodate",["occassion"]="occasion",["tommorow"]="tomorrow",["recieve"]="receive",["seperate"]="separate",
  ["definately"]="definitely",["alot"]="a lot",["dont"]="don't",["becuase"]="because",["untill"]="until",["beleive"]="believe",["freind"]="friend"};
var wrong = typos.Where(kv => store.Autocorrection(kv.Key) != kv.Value).Select(kv => $"{kv.Key}->{store.Autocorrection(kv.Key) ?? "nil"}").ToList();
Check($"Typo correction ({typos.Count - wrong.Count}/{typos.Count})", wrong.Count == 0, wrong.Count == 0 ? "all" : string.Join(",", wrong));
var valid = new[] { "the","hello","quite","quiet","then","than","colour","realise","danny","danang","lol","kya","keyboard","desert","dessert","trial","loose","lose","is","me" };
var changed = valid.Where(w => store.Autocorrection(w) != null).ToList();
Check("Valid words untouched", changed.Count == 0, changed.Count == 0 ? $"{valid.Length} words" : string.Join(",", changed));
var partial = new[] { "hel","pro","tom","beau","comf","importa" }.Where(p => store.TypoCorrection(p, true) != null).ToList();
Check("Half-typed words not corrected", partial.Count == 0, string.Join(",", partial));
Check("adn corrected while typing", store.TypoCorrection("adn", true) == "and", store.TypoCorrection("adn", true) ?? "nil");
Check("quite is a known word", store.IsKnownWord("quite"), "");
List<string> P(string s, string p, string? pw) => engine.Predict(s, "", p, pw);
var q = P("quite", "quite", null); Check("Typing quite -> quite first, not quiet", q.FirstOrDefault() == "quite", string.Join(",", q));
var there = P("I'll be there in ", "", "in"); Check("I'll be there in -> five first", there.FirstOrDefault() == "five", string.Join(",", there));
var bec = P("becasue ", "", "becasue"); Check("Corrected-word context (becasue -> because's next words)", bec.Take(3).SequenceEqual(new[] { "I", "of", "it" }) || bec.Contains("I"), string.Join(",", bec));
var thier = P("thier ", "", "thier"); Check("Corrected-word context (thier -> own/new)", thier.Contains("own"), string.Join(",", thier));
store.RejectAutocorrection("tounge"); Check("Backspace undo makes word stick", store.Autocorrection("tounge") == null, store.Autocorrection("tounge") ?? "nil");
// personal-history leak
for (int i = 0; i < 4; i++) store.RecordWord("vietnam", "in");
store.RecordSentence("come visit me in Vietnam");
store.RecordWord("th at", ""); store.RecordWord("th", ""); store.RecordWord("adn", "");
Thread.Sleep(800);
var live = store.PrefixMatches("", "in", 6, false, "I live in ");
var visit = store.PrefixMatches("", "in", 6, false, "come visit me in ");
Check("No personal leak (I live in)", !live.Any(w => w.Equals("vietnam", StringComparison.OrdinalIgnoreCase)), string.Join(",", live));
Check("Personal word kept with evidence (visit me in)", visit.Any(w => w.Equals("vietnam", StringComparison.OrdinalIgnoreCase)), string.Join(",", visit));
var th = store.PrefixMatches("th", null, 8);
Check("No junk fragments (th / th at)", !th.Any(w => w == "th" || w.Contains(' ')), string.Join(",", th));
Check("Typos never learned (adn)", store.UserWordCount("adn") == 0, store.UserWordCount("adn").ToString());
var see = store.SentenceMatches("see you ", "", 6); Check("Phrases have no junk/irrelevant 'are free' (see you)", !see.Any(s => s.StartsWith("are free")), string.Join(" | ", see));
var phr = P("see you ", "", "you"); Check("Phrase pills appear (see you)", phr.Any(s => s.Contains(' ')) || see.Count > 0, string.Join(" | ", phr));
var ctxOther = "App: WhatsApp | Window: Chat with Nittaya | Visible: Hi! | Are you free tonight? Want to grab dinner?";
var replyCtx = store.SentenceMatches("", ctxOther, 6);
var replyNone = store.SentenceMatches("", "", 6);
Check("Other person's screen text feeds replies (are you free / dinner)", replyCtx.Contains("Yes, I'm free!") && !replyNone.Contains("Yes, I'm free!"), string.Join(" | ", replyCtx.Take(5)));
var predCtx = engine.Predict("", ctxOther, "", null);
Check("Predict() passes window context through", predCtx.Any(s => s.Contains("free") || s.Contains("Sounds good")), string.Join(" | ", predCtx.Take(6)));
foreach (var frag in new[] { "th", "wh", "hel", "pro", "bec", "com" })
{
    var r = engine.Predict(frag, "", frag, null);
    Check($"Fragment '{frag}' not echoed first", r.Count > 0 && !r[0].Equals(frag, StringComparison.OrdinalIgnoreCase), string.Join(",", r.Take(4)));
}
var beR = engine.Predict("be", "", "be", null);
Check("Real word 'be' still offered", beR.Any(w => w.Equals("be", StringComparison.OrdinalIgnoreCase)), string.Join(",", beR.Take(4)));
var midWord = engine.Predict("Can you se", "", "se", "you");
Check("No phrases while a word is half typed (Can you se)", !midWord.Any(s => s.Contains(' ')), string.Join(",", midWord));
store.RecordSentence("The pills still don't show up on the ios for the phrases and I need this fixed today please");
var thR = engine.Predict("th", "", "th", null);
Check("Long history sentence never shown as a suggestion (th)", !thR.Any(s => s.Split(' ').Length > 6), string.Join(",", thR));
Console.WriteLine($"SUMMARY {pass} passed, {fail} failed");
Environment.Exit(fail == 0 ? 0 : 1);
