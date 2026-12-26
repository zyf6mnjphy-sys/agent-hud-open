using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

// Keep dates local, including week boundaries. The RPC buckets carry an offset
// while quota history uses milliseconds since the Unix epoch.
internal sealed partial class StatisticsWindow
{
    static bool Parse(string timestamp, out DateTime local)
    {
        DateTimeOffset value;
        bool ok = DateTimeOffset.TryParse(timestamp, CultureInfo.InvariantCulture,
            DateTimeStyles.AllowWhiteSpaces | DateTimeStyles.AssumeLocal, out value);
        local = ok ? value.LocalDateTime : DateTime.MinValue;
        return ok;
    }

    static string Tokens(long n) { return Ui.Tokens(n); }

    static string Amount(string currency, double amount)
    {
        string prefix = currency == "USD" ? "$" : currency == "CNY" ? "¥" : currency + " ";
        if (amount > 0 && amount < .0001) return "<" + prefix + "0.0001";
        return prefix + amount.ToString(amount > 0 && amount < 0.01 ? "F4" : "F2", CultureInfo.InvariantCulture);
    }

    internal static string Price(StatisticsCost cost, bool compact = false)
    {
        if (cost == null) return "—";
        if (cost.amounts == null || cost.amounts.Count == 0) return cost.unpricedTokens > 0 ? "未计价" : "—";
        string result = String.Join(" + ", cost.amounts.OrderByDescending(p => p.Key == "USD")
            .ThenBy(p => p.Key).Select(p => Amount(p.Key, p.Value)));
        if (compact && cost.amounts.Count > 1) result = cost.amounts.Count + " 种货币";
        return result + (cost.unpricedTokens > 0 ? " *" : "");
    }

    static string PriceInfo(StatisticsCost cost)
    {
        return Price(cost) + (cost != null && cost.unpricedTokens > 0 ?
            "   未计价 " + cost.unpricedTokens.ToString("N0") + " Token" : "");
    }

    // Rust's per-bucket costUSD is a subtotal. It excludes other currencies
    // and unpriced calls, for which the bucket also returns numeric zero.
    static string BucketPrice(double? usd)
    {
        return usd > 0 ? "已计价美元小计 " + Amount("USD", usd.Value) : "美元小计 —";
    }

    static bool NeedsRefresh(DateTime fetchedUtc, DateTime nowUtc)
    {
        const long interval = TimeSpan.TicksPerMinute * 15;
        return fetchedUtc.Ticks / interval != nowUtc.Ticks / interval;
    }

    static string HitRate(StatisticsTokens tokens)
    {
        if (tokens == null || tokens.input + tokens.cacheRead == 0) return "—";
        return Math.Round(tokens.cacheRead * 100.0 / (tokens.input + tokens.cacheRead)) + "%";
    }

    sealed class Day
    {
        public DateTime Date;
        public long Count;
        public int Sessions;
        public double Price;
        public int Level;
    }

    sealed class CalendarData
    {
        public readonly Day[] Days;
        public readonly int Active, Streak;
        public readonly long Average;
        public readonly Day Peak;

        public CalendarData(IEnumerable<StatisticsBucket> buckets, DateTime today)
        {
            today = today.Date;
            var first = today.AddDays(-((int)today.DayOfWeek + 6) % 7 - 23 * 7);
            Days = Enumerable.Range(0, (today - first).Days + 1)
                .Select(i => new Day { Date = first.AddDays(i) }).ToArray();
            foreach (var bucket in buckets)
            {
                DateTime date;
                if (!Parse(bucket.timestamp, out date)) continue;
                int index = (date.Date - first).Days;
                if (index < 0 || index >= Days.Length) continue;
                Days[index].Count += bucket.selectedTokens;
                Days[index].Sessions += bucket.sessions ?? 0;
                Days[index].Price += bucket.costUSD ?? 0;
            }

            var active = Days.Where(d => d.Count > 0).OrderBy(d => d.Count).ToArray();
            Active = active.Length;
            if (Active == 0) return;
            Peak = active[Active - 1];
            Average = active.Sum(d => d.Count) / Active;
            for (int i = Days.Length - 1; i >= 0; --i)
            {
                if (Days[i].Count != 0) ++Streak;
                else if (i != Days.Length - 1) break;
            }
            foreach (var day in active)
            {
                day.Level = 1;
                for (int quartile = 1; quartile <= 3; quartile++)
                    if (day.Count > active[quartile * Active / 4].Count) day.Level++;
            }
        }
    }

    static int Intensity(double n)
    {
        return n <= 0.001 ? 0 : n < .25 ? 1 : n < .5 ? 2 : n < .75 ? 3 : 4;
    }

    static T GridValue<T>(T[][] data, int row, int col)
    {
        return data != null && data.Length > row && data[row] != null && data[row].Length > col
            ? data[row][col] : default(T);
    }

    static double Percent(double n, bool remaining) { return Provider.Value(n, remaining); }
    static string LabelOf(QuotaItem q) { return Provider.Label(q); }

    static string TagOf(QuotaItem q)
    {
        string label = Provider.Short(q);
        return label.Substring(0, Math.Min(label.Length, 6));
    }

    static string Countdown(string timestamp)
    {
        DateTime date;
        if (!Parse(timestamp, out date) || date.Year < 1971) return "—";
        TimeSpan d = date - DateTime.Now;
        if (d.TotalSeconds <= 0) return "待更新";
        if (d.Days > 0) return d.Days + "d " + d.Hours + "h";
        if (d.Hours > 0) return d.Hours + "h " + d.Minutes + "m";
        return Math.Max(1, d.Minutes) + "m";
    }

    static readonly string[] Order = { "claude", "codex", "antigravity", "cursor", "deepseek", "copilot" };

    static int Rank(string vendor)
    {
        int i = Array.IndexOf(Order, vendor);
        return i < 0 ? 99 : i;
    }

    static string Short(string vendor)
    {
        switch (vendor)
        {
            case "claude": return "CL";
            case "codex": return "CX";
            case "antigravity": return "AG";
            case "cursor": return "CR";
            case "deepseek": return "DS";
            default: return String.IsNullOrEmpty(vendor) ? "—" : vendor.Substring(0, Math.Min(vendor.Length, 2)).ToUpperInvariant();
        }
    }

}
