using AIKeyboard.Core;
using Microsoft.Data.Sqlite;
using System.Text.Json;
int pass = 0, fail = 0;
void Check(string name, bool ok, string detail) { Console.WriteLine($"{(ok ? "PASS" : "FAIL")}|{name}|{detail}"); if (ok) pass++; else fail++; }
var db = Path.Combine(Path.GetTempPath(), $"wk_{Guid.NewGuid():N}", "history.sqlite");
Directory.CreateDirectory(Path.GetDirectoryName(db)!);
var store = new PersonalHistoryStore(db);
Check("comparison reply", store.SentenceMatches("", "I want to be like other people, everyone else is doing well").FirstOrDefault() == "Don't compare yourself to them", "");
foreach (var (message, firstReply) in new[] {
    ("I don't have enough money", "I'm sorry to hear that"),
    ("I need money for food", "Do you have food now?"),
    ("Thank you", "You're welcome!"),
    ("I want to be like other people", "Don't compare yourself to them"),
    ("Where are you?", "Where do you mean?"),
    ("Hello", "Hi! How are you?"),
    ("Did you eat?", "Yes, I did"),
    ("Sorry", "No worries"),
    ("What time?", "What time suits you?")
}) {
    var context = $"Them: ข้อความ\nTranslator: {message}\nMe: Ok";
    var latest = ReplyComposer.LatestIncoming(context);
    var replies = store.SentenceMatches("", context, 3);
    Check($"synthetic reply {message}", latest == message && replies.Count == 3 && replies[0] == firstReply
        && replies.Distinct(StringComparer.OrdinalIgnoreCase).Count() == 3
        && replies.All(x => x.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length <= 10 && !x.Any(char.IsDigit)
            && !new[] { "i'll send", "i will send", "i'll pay", "i will pay", "tomorrow" }.Any(x.ToLowerInvariant().Contains)), string.Join(" | ", replies));
}
Check("reply empty context", ReplyComposer.LatestIncoming("Me: Ok") == null && ReplyComposer.Suggestions("").Count == 0, "");
Check("reply grammar preserves Vietnamese and fragments", NumberAgreement.Apply("", "Cảm ơn") == "Cảm ơn" && NumberAgreement.Apply("", "Ok") == "Ok", "");
var engine = new PredictorEngine(store);
{
    var phraseDb = Path.Combine(Path.GetDirectoryName(db)!, "phrase-row.sqlite");
    using var phraseStore = new PersonalHistoryStore(phraseDb);
    using var connection = new SqliteConnection($"Data Source={phraseDb}");
    connection.Open();
    void SetSentence(string sentence, int count, double lastUsed)
    {
        using var cmd = connection.CreateCommand();
        cmd.CommandText = "INSERT OR REPLACE INTO style_sentences (sentence, count, last_used) VALUES ($s, $c, $t)";
        cmd.Parameters.AddWithValue("$s", sentence);
        cmd.Parameters.AddWithValue("$c", count);
        cmd.Parameters.AddWithValue("$t", lastUsed);
        cmd.ExecuteNonQuery();
    }

    var phraseEngine = new PredictorEngine(phraseStore);
    var emptyRow = phraseEngine.PredictPhraseRow("");
    Check("phrase row ignores untouched seeds", emptyRow.Select(x => x.Display).SequenceEqual(PersonalHistoryStore.CommonSentences.Take(5)), string.Join(" | ", emptyRow));
    SetSentence("I am heading to the office now.", 2, 50);
    Check("phrase row counts typed seeded sentence", phraseEngine.PredictPhraseRow("")[0].Display == "I am heading to the office now.", "");
    SetSentence("I am heading to the office now.", 1, 50);
    const string longSentence = "My unusually long sentence has more than six words and stays exactly as I wrote it today.";
    SetSentence(longSentence, 6, 100);
    SetSentence("older frequent sentence", 4, 10);
    SetSentence("newer frequent sentence", 4, 20);
    SetSentence("recent but less frequent", 2, 1000);
    SetSentence("I will send it tomorrow", 1, 200);
    SetSentence("i will send it tomorrow", 1, 300);
    var row = phraseEngine.PredictPhraseRow("She is ", secure: false);
    Check("phrase row ranks counts before recency and ignores grammar", row.Select(x => x.Display).SequenceEqual(
        new[] { longSentence, "newer frequent sentence", "older frequent sentence", "recent but less frequent", "i will send it tomorrow" }), string.Join(" | ", row));
    Check("phrase row is full and inserts unrelated sentence", row[0].Display == longSentence && row[0].InsertText == longSentence, row[0].ToString());
    var prefixRow = phraseEngine.PredictPhraseRow("my unusually long ");
    Check("phrase row displays completion and inserts full sentence", prefixRow[0].Display == longSentence["my unusually long ".Length..] &&
        prefixRow[0].InsertText == longSentence, prefixRow[0].ToString());
    var partialRow = phraseEngine.PredictPhraseRow("My unusu");
    Check("phrase row displays partial word completion and inserts full sentence", partialRow[0].Display == longSentence["My unusu".Length..] && partialRow[0].InsertText == longSentence, partialRow[0].ToString());
    var exactRow = phraseEngine.PredictPhraseRow(longSentence);
    Check("phrase row does not display an empty exact completion", exactRow[0].Display == longSentence && exactRow[0].InsertText == longSentence, exactRow[0].ToString());
    Check("secure phrase row suppressed", phraseEngine.PredictPhraseRow("", secure: true).Count == 0, "");
    using (var clear = connection.CreateCommand())
    {
        clear.CommandText = "DELETE FROM style_sentences WHERE sentence NOT IN ('I will send it tomorrow', 'i will send it tomorrow')";
        clear.ExecuteNonQuery();
    }
    var padded = phraseEngine.PredictPhraseRow("unrelated");
    Check("phrase row fills from common sentences without duplicates", padded.Count == 5 &&
        padded[0].Display == "i will send it tomorrow" &&
        padded.Select(x => x.Display).Distinct(StringComparer.OrdinalIgnoreCase).Count() == 5 &&
        padded.Skip(1).Select(x => x.Display).SequenceEqual(PersonalHistoryStore.CommonSentences.Skip(1).Take(4)), string.Join(" | ", padded));
    SetSentence("Thank you very much!", 1, 400);
    var punctuated = phraseEngine.PredictPhraseRow("");
    Check("phrase row deduplicates common punctuation variants", punctuated.Select(x => x.InsertText).Contains("Thank you very much!") &&
        !punctuated.Select(x => x.InsertText).Contains("Thank you very much") && punctuated.Count == 5, string.Join(" | ", punctuated));
    const string learned = "A full sentence that was actually typed here";
    for (var i = 0; i < 3; i++) phraseStore.RecordSentence(learned, learnTokens: false);
    var recorded = SpinWait.SpinUntil(() =>
    {
        using var cmd = connection.CreateCommand();
        cmd.CommandText = "SELECT count FROM style_sentences WHERE sentence = $s";
        cmd.Parameters.AddWithValue("$s", learned);
        return Convert.ToInt64(cmd.ExecuteScalar() ?? 0L) == 3;
    }, TimeSpan.FromSeconds(10));
    Check("phrase row reads recorded sentence counts", recorded && phraseEngine.PredictPhraseRow("other")[0].Display == learned, "");
}
{
    var phraseDb = Path.Combine(Path.GetDirectoryName(db)!, "learned-phrase-row.sqlite");
    using var phraseStore = new PersonalHistoryStore(phraseDb);
    using var connection = new SqliteConnection($"Data Source={phraseDb}");
    connection.Open();
    var veryLong = "Our full sentence begins with these carefully chosen words, " +
        string.Join(" ", Enumerable.Repeat("extraordinary", 42)) + " and ends intact.";
    var learned = new (string Sentence, int Count, int Recency)[]
    {
        (veryLong, 8, 10),
        ("The sapphire kite is flying", 7, 20),
        ("A copper lantern glows brightly", 6, 30),
        ("Our little garden needs water", 6, 40),
        ("The purple bus arrived early", 4, 50),
        ("Three paper boats float away", 3, 60),
        ("Those yellow flowers smell sweet", 2, 1000)
    };
    foreach (var (sentence, count, _) in learned)
        for (var i = 0; i < count; i++) phraseStore.RecordSentence(sentence, learnTokens: false);
    long Count(string sentence)
    {
        using var cmd = connection.CreateCommand();
        cmd.CommandText = "SELECT count FROM style_sentences WHERE sentence = $s";
        cmd.Parameters.AddWithValue("$s", sentence);
        return Convert.ToInt64(cmd.ExecuteScalar() ?? 0L);
    }
    var recorded = SpinWait.SpinUntil(() => learned.All(s => Count(s.Sentence) == s.Count), TimeSpan.FromSeconds(15));
    Check("seven sentences learned with exact counts", recorded, string.Join(" | ", learned.Select(s => $"{Count(s.Sentence)}/{s.Count}")));
    foreach (var (sentence, _, recency) in learned)
    {
        using var cmd = connection.CreateCommand();
        cmd.CommandText = "UPDATE style_sentences SET last_used = $t WHERE sentence = $s";
        cmd.Parameters.AddWithValue("$t", recency);
        cmd.Parameters.AddWithValue("$s", sentence);
        cmd.ExecuteNonQuery();
    }
    using (var cmd = connection.CreateCommand())
    {
        cmd.CommandText = "SELECT COUNT(*) FROM style_sentences";
        Check("long recording creates no fragment rows", Convert.ToInt64(cmd.ExecuteScalar()) == 22, "");
    }
    var phraseEngine = new PredictorEngine(phraseStore);
    var expected = new[] { learned[0].Sentence, learned[1].Sentence, learned[3].Sentence, learned[2].Sentence, learned[4].Sentence };
    foreach (var context in new[] { "", "She is ", "unrelated half", "Our full " })
    {
        var row = phraseEngine.PredictPhraseRow(context);
        Check($"learned phrase ranking in context [{context}]", row.Select(x => x.InsertText).SequenceEqual(expected), string.Join(" | ", row));
    }
    var completion = phraseEngine.PredictPhraseRow("our full ")[0];
    Check("long stored sentence displays suffix but inserts whole original", completion.Display == veryLong["our full ".Length..] &&
        completion.InsertText == veryLong && veryLong.Length > 400, completion.ToString());
    phraseStore.MarkGenerated("synthetic generated phrase");
    phraseStore.RecordSentence("synthetic generated phrase", learnTokens: false);
    Check("generated sentence is not recorded", Count("synthetic generated phrase") == 0, "");
    const string firstTie = "A freshly typed blue sentence";
    const string secondTie = "A freshly typed green sentence";
    phraseStore.RecordSentence(firstTie, learnTokens: false);
    Thread.Sleep(20);
    phraseStore.RecordSentence(secondTie, learnTokens: false);
    var tiesRecorded = SpinWait.SpinUntil(() => Count(firstTie) == 1 && Count(secondTie) == 1, TimeSpan.FromSeconds(10));
    double LastUsed(string sentence)
    {
        using var cmd = connection.CreateCommand();
        cmd.CommandText = "SELECT last_used FROM style_sentences WHERE sentence = $s";
        cmd.Parameters.AddWithValue("$s", sentence);
        return Convert.ToDouble(cmd.ExecuteScalar() ?? 0.0);
    }
    Check("recorded recency distinguishes same-second sentences",
        tiesRecorded && LastUsed(secondTie) > LastUsed(firstTie), "");
}
Check("reply pipeline ranks three", engine.Predict("", "Them: ข้อความ\nTranslator: I need money for food\nMe: Ok", "", null)
    .SequenceEqual(new[] { "Do you have food now?", "What do you need?", "How much do you need?" }), "");
foreach (var (hour, greeting) in new[] { (0, "Good morning"), (11, "Good morning"), (12, "Good afternoon"), (16, "Good afternoon"), (17, "Good evening"), (23, "Good evening") })
    Check($"greeting hour {hour}", PredictorEngine.GreetingStarters(hour, false, false).SequenceEqual(new[] { greeting, "Hello", "Hi", "How are you?", "Hey" }), "");
Check("greeting suppressed for context", PredictorEngine.GreetingStarters(9, true, false).Count == 0, "");
Check("greeting suppressed for secure field", engine.Predict("", "", "", null, secure: true).Count == 0, "");
var contextualReply = engine.Predict("", "I do not have any money", "", null);
Check("context reply not replaced by greeting", contextualReply.Contains("I'm sorry to hear that"), string.Join(",", contextualReply));
for (int i = 0; i < 10; i++) store.RecordWord("done", "");
Thread.Sleep(800);
var donePrefixRow = engine.Predict("d", "", "d", null);
Check("frequent done in d top three", donePrefixRow.Take(3).Any(w => w.Equals("done", StringComparison.OrdinalIgnoreCase)), string.Join(",", donePrefixRow));
var doneExactRow = engine.Predict("done", "", "done", null);
Check("frequent done beats donna", doneExactRow.FindIndex(w => w.Equals("done", StringComparison.OrdinalIgnoreCase)) is var di && di >= 0 &&
    (doneExactRow.FindIndex(w => w.Equals("donna", StringComparison.OrdinalIgnoreCase)) is var ni && (ni < 0 || di < ni)), string.Join(",", doneExactRow));
var pinnedDoneRow = engine.Predict("D", "install it, type D, tell me done", "D", null);
Check("context done pinned first in final row", pinnedDoneRow.FirstOrDefault() == "Done", string.Join(",", pinnedDoneRow));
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
Check("singular determiner autocorrects plural noun", store.Autocorrection("days", "a ") == "day", store.Autocorrection("days", "a ") ?? "nil");
Check("one takes a singular noun", store.Autocorrection("days", "one ") == "day", store.Autocorrection("days", "one ") ?? "nil");
Check("plural determiner pluralizes noun", store.Autocorrection("day", "these ") == "days", store.Autocorrection("day", "these ") ?? "nil");
Check("numeric quantifier pluralizes noun", store.Autocorrection("day", "3 ") == "days", store.Autocorrection("day", "3 ") ?? "nil");
Check("numeric 21 pluralizes noun", store.Autocorrection("day", "21 ") == "days", store.Autocorrection("day", "21 ") ?? "nil");
Check("written twenty pluralizes noun", store.Autocorrection("day", "twenty ") == "days", store.Autocorrection("day", "twenty ") ?? "nil");
Check("hyphenated twenty-one pluralizes noun", NumberAgreement.Apply("twenty-one ", "day") == "days", NumberAgreement.Apply("twenty-one ", "day"));
Check("numeric phrase is not mangled", NumberAgreement.Apply("in ", "five and then") == "five and then", NumberAgreement.Apply("in ", "five and then"));
Check("singular subject takes is", store.Autocorrection("are", "she ") == "is", store.Autocorrection("are", "she ") ?? "nil");
Check("plural subject takes are", store.Autocorrection("is", "these ") == "are", store.Autocorrection("is", "these ") ?? "nil");
Check("singular subject takes has", store.Autocorrection("have", "he ") == "has", store.Autocorrection("have", "he ") ?? "nil");
Check("plural subject takes have", store.Autocorrection("has", "they ") == "have", store.Autocorrection("has", "they ") ?? "nil");
Check("singular subject takes does", store.Autocorrection("do", "she ") == "does", store.Autocorrection("do", "she ") ?? "nil");
Check("plural subject takes do", store.Autocorrection("does", "they ") == "do", store.Autocorrection("does", "they ") ?? "nil");
Check("third-person verb takes -s", store.Autocorrection("walk", "he ") == "walks", store.Autocorrection("walk", "he ") ?? "nil");
Check("plural subject removes verb -s", store.Autocorrection("walks", "they ") == "walk", store.Autocorrection("walks", "they ") ?? "nil");
Check("phrase noun and verb both agree", NumberAgreement.Apply("a ", "days are here") == "day is here", NumberAgreement.Apply("a ", "days are here"));
Check("plural phrase noun and verb both agree", NumberAgreement.Apply("these ", "day is ready") == "days are ready", NumberAgreement.Apply("these ", "day is ready"));
Check("adjective remains singular before plural noun", NumberAgreement.Apply("these ", "good ideas") == "good ideas", NumberAgreement.Apply("these ", "good ideas"));
Check("standalone adjective remains unchanged", NumberAgreement.Apply("these ", "great") == "great", NumberAgreement.Apply("these ", "great"));
Check("preposition ends noun phrase agreement", NumberAgreement.Apply("a ", "day on weekends") == "day on weekends", NumberAgreement.Apply("a ", "day on weekends"));
Check("adjective and noun do not affect prepositional phrase", NumberAgreement.Apply("a ", "good day on weekends") == "good day on weekends", NumberAgreement.Apply("a ", "good day on weekends"));
Check("correct head and verb but not later noun", NumberAgreement.Apply("a ", "good days are on weekends") == "good day is on weekends", NumberAgreement.Apply("a ", "good days are on weekends"));
Check("conjunction ends agreement", NumberAgreement.Apply("a ", "day and weekends") == "day and weekends", NumberAgreement.Apply("a ", "day and weekends"));
Check("punctuation ends agreement", NumberAgreement.Apply("a ", "day, weekends") == "day, weekends", NumberAgreement.Apply("a ", "day, weekends"));
Check("noun object is not inflected after verb", NumberAgreement.Apply("a ", "day has weekends") == "day has weekends", NumberAgreement.Apply("a ", "day has weekends"));
Check("plural numeral phrase takes plural verb", NumberAgreement.Apply("twenty-one days ", "is ready") == "are ready", NumberAgreement.Apply("twenty-one days ", "are ready"));
Check("one day does not become one days", NumberAgreement.Apply("one ", "days") == "day", NumberAgreement.Apply("one ", "days"));
Check("adjective is not pluralized", NumberAgreement.Apply("these ", "famous") == "famous", NumberAgreement.Apply("these ", "famous"));
Check("invariant noun is not stripped", NumberAgreement.Apply("a ", "news") == "news", NumberAgreement.Apply("a ", "news"));
Check("ambiguous verb form is not rewritten as a noun", NumberAgreement.Apply("a ", "walks") == "walks", NumberAgreement.Apply("a ", "walks"));
Check("modal verb is not changed", NumberAgreement.Apply("she will ", "walk") == "walk", NumberAgreement.Apply("she will ", "walk"));
Check("modal question keeps base verb", NumberAgreement.Apply("Can she ", "go") == "go", NumberAgreement.Apply("Can she ", "go"));
Check("modal question removes third-person suffix", NumberAgreement.Apply("Could he ", "goes") == "go", NumberAgreement.Apply("Could he ", "goes"));
Check("this is remains singular", NumberAgreement.Apply("this ", "is") == "is", NumberAgreement.Apply("this ", "is"));
List<string> P(string s, string p, string? pw) => engine.Predict(s, "", p, pw);
var typoPrefix = P("You are difi", "difi", "are");
Check("typo-aware prefix completes multiple words", typoPrefix.Take(5).Contains("difficult") && typoPrefix.Take(5).Contains("different") &&
    !typoPrefix.Take(5).Any(w => w is "during" or "did" or "die"), string.Join(",", typoPrefix));
var prefixDict = new TypoCorrector(new[] { "planetary", "planetarium", "banana", "Planeland" });
foreach (var typo in new[] { "plxne", "plnet", "planett", "plna", "xlan" })
{
    var completions = prefixDict.TypoPrefixCompletions(typo);
    Check($"one-edit prefix completion: {typo}", completions.Contains("planetary"), string.Join(",", completions));
}
Check("typo completion rejects distant words and names", prefixDict.TypoPrefixCompletions("plxne").SequenceEqual(new[] { "planetary", "planetarium" }),
    string.Join(",", prefixDict.TypoPrefixCompletions("plxne")));
var preservedTypo = P("becasue", "becasue", null);
Check("explicit typo correction stays first", preservedTypo.FirstOrDefault() == "because", string.Join(",", preservedTypo));
var preservedPrefix = P("one days", "days", "one");
Check("agreement preserves typed word prefix", !preservedPrefix.Contains("day"), string.Join(",", preservedPrefix));
store.RecordWord("have", "she"); Thread.Sleep(800);
var agreementPredictions = P("she ", "", "she");
Check("predictor applies agreement to emitted candidates", agreementPredictions.Contains("has") && !agreementPredictions.Contains("have"), string.Join(",", agreementPredictions));
store.RecordSentence("We need a days are ready"); Thread.Sleep(800);
var recalledAgreement = P("we need a ", "", "a");
Check("recall agrees without changing typed casing", recalledAgreement.Contains("we need a day is ready"), string.Join(" | ", recalledAgreement));
var recalledPartial = P("we need a da", "da", "a");
Check("recall preserves partially typed word and casing", recalledPartial.Contains("we need a days is ready"), string.Join(" | ", recalledPartial));
var q = P("quite", "quite", null); Check("Typing quite -> quite first, not quiet", q.FirstOrDefault() == "quite", string.Join(",", q));
var there = P("I'll be there in ", "", "in"); Check("I'll be there in -> five first", there.FirstOrDefault() == "five", string.Join(",", there));
var bec = P("becasue ", "", "becasue"); Check("Corrected-word context (becasue -> because's next words)", bec.Take(3).SequenceEqual(new[] { "I", "of", "it" }) || bec.Contains("I"), string.Join(",", bec));
var thier = P("thier ", "", "thier"); Check("Corrected-word context (thier -> own/new)", thier.Contains("own"), string.Join(",", thier));
store.RejectAutocorrection("tounge"); Check("Backspace undo makes word stick", store.Autocorrection("tounge") == null, store.Autocorrection("tounge") ?? "nil");
store.RejectAutocorrection("days"); Check("Backspace undo preserves agreement correction", store.Autocorrection("days", "one ") == null, store.Autocorrection("days", "one ") ?? "nil");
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
for (int i = 0; i < 10; i++) store.RecordWord("done", "me"); Thread.Sleep(800); var dGuess = store.GuessWords("D", "", false, new List<string> { "do", "did", "don't", "doctor", "doctor's" }, 6); Check("done x10 in D top5", dGuess.Take(5).Any(w => w.Equals("done", StringComparison.OrdinalIgnoreCase)), string.Join(",", dGuess)); Check("done x10 in D top3", dGuess.Take(3).Any(w => w.Equals("done", StringComparison.OrdinalIgnoreCase)), string.Join(",", dGuess)); var tellGuess = store.GuessWords("d", "me", false, new List<string> { "done", "do", "did" }, 6); Check("Tell me done first", tellGuess.FirstOrDefault()?.Equals("done", StringComparison.OrdinalIgnoreCase) == true, string.Join(",", tellGuess)); // Shared cross-platform vectors (Tests/shared_vectors.json). C# asserts prefix_matches and
var ctxDone = PersonalHistoryStore.PinContextPick(new List<string> { "Do", "did", "done" }, "D", "install v1.50, type D, tell me done", true); Check("Context done pinned first (D, sentence start)", ctxDone.FirstOrDefault() == "Done", string.Join(",", ctxDone));
// relevant_phrases; llm_valid/normalize_casing/tidy_casing are Swift-only and reported skipped.
{
    string? FindVectors() {
        var env = Environment.GetEnvironmentVariable("SHARED_VECTORS");
        if (!string.IsNullOrEmpty(env) && File.Exists(env)) return env;
        var dir = new DirectoryInfo(Directory.GetCurrentDirectory());
        while (dir != null) {
            var p = Path.Combine(dir.FullName, "Tests", "shared_vectors.json");
            if (File.Exists(p)) return p;
            var p2 = Path.Combine(dir.FullName, "shared_vectors.json");
            if (File.Exists(p2)) return p2;
            dir = dir.Parent;
        }
        return null;
    }
    var vectorsPath = FindVectors();
    if (vectorsPath == null) {
        Check("shared-vectors-load", false, "shared_vectors.json not found; set SHARED_VECTORS or run from repo");
    } else {
        using var doc = JsonDocument.Parse(File.ReadAllText(vectorsPath));
        var asserted = 0; var skipped = 0;
        string S(JsonElement c, string k) => c.TryGetProperty(k, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() ?? "" : "";
        List<string> Arr(JsonElement c, string k) => c.TryGetProperty(k, out var v) && v.ValueKind == JsonValueKind.Array ? v.EnumerateArray().Select(x => x.GetString() ?? "").ToList() : new List<string>();
        bool B(JsonElement c, string k) => c.TryGetProperty(k, out var v) && v.ValueKind == JsonValueKind.True;
        foreach (var c in doc.RootElement.GetProperty("cases").EnumerateArray()) {
            var kind = S(c, "kind"); var name = "shared:" + S(c, "name");
            if (kind != "prefix_matches" && kind != "relevant_phrases") { skipped++; Console.WriteLine("SKIP|" + name + "|kind " + kind + " not implemented in C#"); continue; }
            var cdb = Path.Combine(Path.GetTempPath(), "wk_vec_" + Guid.NewGuid().ToString("N"), "history.sqlite");
            Directory.CreateDirectory(Path.GetDirectoryName(cdb)!);
            var st = new PersonalHistoryStore(cdb);
            List<string> got;
            if (kind == "prefix_matches") {
                foreach (var sent in Arr(c, "recordSentences")) st.RecordSentence(sent);
                foreach (var w in Arr(c, "recordWords")) st.RecordWord(w, "");
                Thread.Sleep(800);
                got = st.PrefixMatches(S(c, "prefix"), S(c, "previousWord"), 8, false, S(c, "contextBefore"));
            } else {
                got = st.RelevantPhrases(Arr(c, "phrases"), S(c, "sentence"), B(c, "hasTrailingSpace"), S(c, "prefix"), S(c, "previousWord"), Arr(c, "topWords"), B(c, "hasConversation"));
            }
            var ok = true;
            if (c.TryGetProperty("expectFirst", out var ef)) ok = ok && got.FirstOrDefault() == ef.GetString();
            if (c.TryGetProperty("expectMinCount", out var em)) ok = ok && got.Count >= em.GetInt32();
            if (B(c, "expectEmpty")) ok = ok && got.Count == 0;
            foreach (var w in Arr(c, "expectContains")) ok = ok && got.Contains(w);
            foreach (var w in Arr(c, "expectExcludes")) ok = ok && !got.Contains(w);
            Check(name, ok, string.Join(",", got));
            asserted++;
        }
        Check("shared-vectors-asserted", asserted > 0, asserted + " asserted, " + skipped + " skipped");
    }
}
Console.WriteLine($"SUMMARY {pass} passed, {fail} failed");
Environment.Exit(fail == 0 ? 0 : 1);
