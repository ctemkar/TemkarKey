using System.Reflection;

namespace AIKeyboard.Core;

/// <summary>
/// General typo corrector: weighted Damerau-Levenshtein distance over a 44k-word frequency list
/// (same algorithm and word list as the Mac/iOS/Android keyboards). Capitalised list entries are
/// names: valid words, never correction targets.
/// </summary>
public sealed class TypoCorrector
{
    public static TypoCorrector Shared { get; } = new();

    public readonly record struct Candidate(string Word, double Distance, int Rank, double Score);
    public readonly record struct Best(string Word, double Distance, int Rank, bool Confident);

    private readonly string[] _words;
    private readonly byte[][] _bytes;
    private readonly uint[] _masks;
    private readonly bool[] _targetable;
    private readonly Dictionary<string, int> _rank = new(StringComparer.Ordinal);
    private readonly List<int>[] _byLength;
    private readonly string[] _sorted;

    public TypoCorrector(IEnumerable<string>? wordList = null)
    {
        var list = wordList ?? LoadWordList();
        var words = new List<string>();
        var targetable = new List<bool>();
        foreach (var raw in list)
        {
            var trimmed = raw.Trim();
            var w = trimmed.ToLowerInvariant();
            if (w.Length == 0 || w.Length >= 32 || _rank.ContainsKey(w) || !w.All(c => c >= 'a' && c <= 'z')) continue;
            _rank[w] = words.Count;
            words.Add(w);
            targetable.Add(!char.IsUpper(trimmed[0]));
        }
        _words = words.ToArray();
        _targetable = targetable.ToArray();
        _bytes = _words.Select(w => w.Select(c => (byte)c).ToArray()).ToArray();
        _masks = _bytes.Select(LetterMask).ToArray();
        _byLength = Enumerable.Range(0, 33).Select(_ => new List<int>()).ToArray();
        for (int i = 0; i < _bytes.Length; i++) _byLength[_bytes[i].Length].Add(i);
        _sorted = _words.OrderBy(w => w, StringComparer.Ordinal).ToArray();
    }

    public int WordCount => _words.Length;

    public static List<string> LoadWordList()
    {
        var asm = typeof(TypoCorrector).Assembly;
        var name = asm.GetManifestResourceNames().FirstOrDefault(n => n.EndsWith("en_words_freq.txt", StringComparison.Ordinal));
        if (name != null)
        {
            using var s = asm.GetManifestResourceStream(name)!;
            using var r = new StreamReader(s);
            return r.ReadToEnd().Split('\n', StringSplitOptions.RemoveEmptyEntries).Select(l => l.TrimEnd('\r')).ToList();
        }
        return [];
    }

    public int? Rank(string word) => _rank.TryGetValue(word.ToLowerInvariant(), out var r) ? r : null;
    public bool Contains(string word) => _rank.ContainsKey(word.ToLowerInvariant());

    /// <summary>A lowercase (non-name) dictionary word among the maxRank most frequent ones.</summary>
    public bool IsCommonWord(string word, int maxRank = 20000) =>
        _rank.TryGetValue(word.ToLowerInvariant(), out var r) && r < maxRank && _targetable[r];

    /// <summary>Most frequent dictionary words that start with prefix (the guess when nothing else fits).</summary>
    public List<string> TopCompletions(string prefix, int limit = 6)
    {
        var p = prefix.ToLowerInvariant();
        if (p.Length == 0) return [];
        int lo = 0, hi = _sorted.Length;
        while (lo < hi)
        {
            int mid = (lo + hi) >> 1;
            if (string.CompareOrdinal(_sorted[mid], p) < 0) lo = mid + 1; else hi = mid;
        }
        var found = new List<(int Rank, string Word)>();
        for (int i = lo; i < _sorted.Length && _sorted[i].StartsWith(p, StringComparison.Ordinal); i++)
        {
            var w = _sorted[i];
            if (w == p) continue;
            var r = _rank[w];
            if (_targetable[r]) found.Add((r, w));
        }
        return found.OrderBy(f => f.Rank).Take(limit).Select(f => f.Word).ToList();
    }

    /// <summary>Frequent longer words whose beginning differs from the typed prefix by one edit.</summary>
    public List<string> TypoPrefixCompletions(string prefix, int limit = 6)
    {
        var p = prefix.ToLowerInvariant();
        if (p.Length < 4 || p.Length >= 30 || !p.All(c => c is >= 'a' and <= 'z') || limit <= 0)
            return [];

        var variants = new HashSet<string>(StringComparer.Ordinal);
        for (var i = 0; i < p.Length; i++)
        {
            variants.Add(p.Remove(i, 1));
            for (var c = 'a'; c <= 'z'; c++)
                if (p[i] != c) variants.Add(p[..i] + c + p[(i + 1)..]);
            if (i + 1 < p.Length && p[i] != p[i + 1])
                variants.Add(p[..i] + p[i + 1] + p[i] + p[(i + 2)..]);
        }
        for (var i = 0; i <= p.Length; i++)
            for (var c = 'a'; c <= 'z'; c++)
                variants.Add(p[..i] + c + p[i..]);

        var found = new Dictionary<string, int>(StringComparer.Ordinal);
        foreach (var variant in variants)
        {
            int lo = 0, hi = _sorted.Length;
            while (lo < hi)
            {
                var mid = (lo + hi) >> 1;
                if (string.CompareOrdinal(_sorted[mid], variant) < 0) lo = mid + 1;
                else hi = mid;
            }
            for (var i = lo; i < _sorted.Length && _sorted[i].StartsWith(variant, StringComparison.Ordinal); i++)
            {
                var word = _sorted[i];
                var rank = _rank[word];
                if (word.Length > p.Length && rank < 20000 && _targetable[rank])
                    found[word] = rank;
            }
        }
        return found.OrderBy(x => x.Value).Take(limit).Select(x => x.Key).ToList();
    }

    /// <summary>Best (lowest) rank among longer words starting with prefix, or null.</summary>
    public int? BestCompletionRank(string prefix)
    {
        var p = prefix.ToLowerInvariant();
        if (p.Length == 0) return null;
        int lo = 0, hi = _sorted.Length;
        while (lo < hi)
        {
            int mid = (lo + hi) >> 1;
            if (string.CompareOrdinal(_sorted[mid], p) < 0) lo = mid + 1; else hi = mid;
        }
        int? best = null;
        for (int i = lo; i < _sorted.Length && _sorted[i].StartsWith(p, StringComparison.Ordinal); i++)
        {
            if (_sorted[i] != p)
            {
                var r = _rank[_sorted[i]];
                if (best == null || r < best) best = r;
            }
        }
        return best;
    }

    public List<Candidate> Candidates(string raw, int limit = 5)
    {
        var a = raw.ToLowerInvariant().Select(c => (byte)c).ToArray();
        if (a.Length < 2 || a.Length >= 30 || !a.All(b => b >= 97 && b <= 122)) return [];
        double maxCost = a.Length <= 4 ? 1.0 : 2.0;
        int maxBits = a.Length <= 4 ? 2 : 4;
        var aMask = LetterMask(a);
        var found = new List<Candidate>();
        int lo = Math.Max(1, a.Length - 2), hi = Math.Min(32, a.Length + 2);
        for (int len = lo; len <= hi; len++)
        {
            foreach (var idx in _byLength[len])
            {
                if (!_targetable[idx] || System.Numerics.BitOperations.PopCount(aMask ^ _masks[idx]) > maxBits) continue;
                var b = _bytes[idx];
                if (b.AsSpan().SequenceEqual(a)) continue;
                var d = WeightedDistance(a, b);
                if (d > maxCost) continue;
                found.Add(new Candidate(_words[idx], d, idx, d + 0.12 * Math.Log(idx + 1)));
            }
        }
        found.Sort((x, y) => x.Score.CompareTo(y.Score));
        return found.Take(limit).ToList();
    }

    public Best? BestCorrection(string raw)
    {
        var c = Candidates(raw, 2);
        if (c.Count == 0) return null;
        var top = c[0];
        bool confident = true;
        if (c.Count > 1 && c[1].Score - top.Score < 0.2) confident = false;
        if (raw.Length <= 3 && !(top.Distance <= 0.6 && top.Rank < 3000)) confident = false;
        if (top.Rank > 20000 && top.Distance > 0.6) confident = false;
        return new Best(top.Word, top.Distance, top.Rank, confident);
    }

    private static uint LetterMask(byte[] b)
    {
        uint m = 0;
        foreach (var x in b) if (x >= 97 && x <= 122) m |= 1u << (x - 97);
        return m;
    }

    private static readonly Dictionary<char, (double X, double Y)> Coords = BuildCoords();
    private static Dictionary<char, (double, double)> BuildCoords()
    {
        var d = new Dictionary<char, (double, double)>();
        string[] rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"];
        double[] offs = [0, 0.4, 1.0];
        for (int r = 0; r < 3; r++)
            for (int i = 0; i < rows[r].Length; i++) d[rows[r][i]] = (offs[r] + i, r);
        return d;
    }

    private static double SubstitutionCost(byte x, byte y)
    {
        if (Coords.TryGetValue((char)x, out var p) && Coords.TryGetValue((char)y, out var q))
        {
            var dist = Math.Sqrt((p.X - q.X) * (p.X - q.X) + (p.Y - q.Y) * (p.Y - q.Y));
            if (dist <= 1.25) return 0.7;
        }
        return 1.0;
    }

    /// <summary>Weighted OSA distance: swap 0.6, letter moved two places 0.9, doubled letter 0.5,
    /// adjacent key 0.7, other edits 1.0, +0.3 if the first letter changes (except a first-two swap).</summary>
    public static double WeightedDistance(byte[] a, byte[] b)
    {
        int n = a.Length, m = b.Length;
        if (n == 0) return m;
        if (m == 0) return n;
        var d = new double[n + 1, m + 1];
        for (int i = 0; i <= n; i++) d[i, 0] = i;
        for (int j = 0; j <= m; j++) d[0, j] = j;
        for (int i = 1; i <= n; i++)
        {
            for (int j = 1; j <= m; j++)
            {
                double sub = a[i - 1] == b[j - 1] ? 0 : SubstitutionCost(a[i - 1], b[j - 1]);
                double del = (i >= 2 && a[i - 1] == a[i - 2]) ? 0.5 : 1.0;
                double ins = (j >= 2 && b[j - 1] == b[j - 2]) ? 0.5 : 1.0;
                double v = Math.Min(Math.Min(d[i - 1, j] + del, d[i, j - 1] + ins), d[i - 1, j - 1] + sub);
                if (i >= 2 && j >= 2 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] && a[i - 1] != a[i - 2])
                    v = Math.Min(v, d[i - 2, j - 2] + 0.6);
                if (i >= 3 && j >= 3)
                {
                    byte x = a[i - 3], y = a[i - 2], z = a[i - 1];
                    bool movedRight = b[j - 3] == y && b[j - 2] == z && b[j - 1] == x;
                    bool movedLeft = b[j - 3] == z && b[j - 2] == x && b[j - 1] == y;
                    if ((movedRight || movedLeft) && !(x == y && y == z))
                        v = Math.Min(v, d[i - 3, j - 3] + 0.9);
                }
                d[i, j] = v;
            }
        }
        double dist = d[n, m];
        if (n > 0 && m > 0 && a[0] != b[0] && !(n >= 2 && m >= 2 && a[0] == b[1] && a[1] == b[0])) dist += 0.3;
        return dist;
    }
}
