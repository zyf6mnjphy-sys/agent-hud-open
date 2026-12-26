using System;
using System.Collections.Generic;
using System.Drawing;
using System.Linq;

internal sealed partial class StatisticsWindow
{
    // Deterministic fixtures only. No provider, credentials, or live ledger needed.
    static StatisticsWindow Fixture()
    {
        var today = DateTime.Today;
        var ids = new[] { "claude", "codex", "antigravity", "cursor", "deepseek" };
        var names = new[] { "Claude", "Codex", "Antigravity", "Cursor", "DeepSeek" };
        var quotas = new List<QuotaItem>();
        var providers = new List<StatisticsProvider>();
        var models = new List<StatisticsModel>();
        var accounts = new List<AccountItem>();
        var histories = new List<QuotaHistoryWindow>();
        var tokens = new StatisticsTokens { input = 3560007, output = 1618188, cacheRead = 12000000, reasoning = 334100 };
        var price = new StatisticsCost { amounts = new Dictionary<string, double> { { "USD", 145.82 } } };
        double ms = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        for (int i = 0; i < ids.Length; ++i)
        {
            for (int j = 0; j < (i == 2 ? 4 : 2); ++j)
            {
                string key = ids[i] + j;
                quotas.Add(new QuotaItem { id = key, vendor = ids[i], name = new[] { "5h", "7d", "3rd 5h", "3rd week" }[j],
                    usedPercent = 20 + i * 18 - j * 3, resetAt = today.AddDays(j == 0 ? 1 : 7).ToString("o"),
                    windowDurationSeconds = j % 2 == 0 ? 18000 : 604800 });
                histories.Add(new QuotaHistoryWindow { id = key, vendor = ids[i], resets = new[] { ms - 36000000 },
                    segments = new[] {
                        new[] { new[] { ms - 86000000, 5 + i * 6.0 }, new[] { ms - 37000000, 45 + i * 12.0 } },
                        new[] { new[] { ms - 35000000, 2.0 }, new[] { ms - 15000000, 10 + i * 11.0 } } } });
            }
            accounts.Add(new AccountItem { provider = ids[i], planLabel = "Pro",
                resetCredits = new ResetCredits { availableCount = i == 1 ? 2 : 0 } });
            var cost = new StatisticsCost { amounts = new Dictionary<string, double> { { "USD", 45.42 / (i + 1) } } };
            providers.Add(new StatisticsProvider { id = ids[i], name = names[i], tokens = tokens, cost = cost, selectedTokens = 1300000 / (i + 1) });
            models.Add(new StatisticsModel { provider = ids[i], name = "Model " + i, tokens = tokens, cost = cost, selectedTokens = 1300000 / (i + 1) });
        }
        var snapshot = new SnapshotResponse { quotas = quotas.ToArray(), accounts = accounts.ToArray(),
            providers = ids.Select((s, i) => new ProviderItem { enabled = true, id = s, name = names[i] }).ToArray() };
        var form = new StatisticsWindow(null, snapshot, true);
        var buckets = Enumerable.Range(0, 90).Select(i => new StatisticsBucket {
            timestamp = today.AddDays(i - 89).ToString("o"), selectedTokens = 100000 * ((i * 3) % 17) }).ToArray();
        form.stats = new StatisticsResponse {
            sessionCount = 20, totals = new StatisticsTotal { tokens = tokens, cost = price },
            providers = providers.ToArray(), models = models.ToArray(), buckets = buckets,
            heatmap = new StatisticsHeatmap { intensity = Enumerable.Range(0, 7).Select(j =>
                Enumerable.Range(0, 24).Select(h => h < 6 ? 0 : (h + 3 * j) % 13 / 13.0).ToArray()).ToArray() }
        };
        form.calendar = new CalendarData(buckets, today);
        form.history = new QuotaHistoryResponse { windows = histories.ToArray() };
        return form;
    }

    public static bool SelfTest()
    {
        var usd = new StatisticsCost { amounts = new Dictionary<string, double> { { "USD", 0 } } };
        var cny = new StatisticsCost { amounts = new Dictionary<string, double> { { "CNY", 3.25 } } };
        var mixed = new StatisticsCost { amounts = new Dictionary<string, double> { { "USD", 2 }, { "CNY", 4 } }, unpricedTokens = 9 };
        var unknown = new StatisticsCost { unpricedTokens = 123 };
        if (Price(null) != "—" || Price(unknown) != "未计价" || Price(usd) != "$0.00" ||
            Price(cny) != "¥3.25" || Price(mixed) != "$2.00 + ¥4.00 *" ||
            Price(mixed, true) != "2 种货币 *" || BucketPrice(0).Contains("$0.00")) return false;
        var china = new Detail { Cost = cny };
        if (UseTokenShares(new[] { china }) || !UseTokenShares(new[] { china, new Detail { Cost = usd } }) ||
            !UseTokenShares(new[] { new Detail() }) || !UseTokenShares(new[] { new Detail { Cost = unknown } })) return false;
        var before = new DateTime(2026, 5, 24, 12, 14, 58, DateTimeKind.Utc);
        if (NeedsRefresh(before, before.AddSeconds(1)) || !NeedsRefresh(before, before.AddSeconds(2))) return false;
        var sample = new[] { 1000000.0, 10.0 };
        var quota = new QuotaItem { usedPercent = 11, windowDurationSeconds = 604800 };
        if (!JoinLive(sample, null, 1000100, quota) || JoinLive(sample, null, 2500000, quota) ||
            JoinLive(sample, new[] { 1000050.0 }, 1000100, quota)) return false;
        quota.status = "stale";
        if (JoinLive(sample, null, 1000100, quota)) return false;
        quota.status = "normal";
        quota.usedPercent = 5;
        if (JoinLive(sample, null, 1000100, quota)) return false;
        quota.usedPercent = 10;
        if (JoinLive(sample, null, 2200001, quota)) return false;
        DateTime sunday = new DateTime(2026, 5, 24);
        var days = new CalendarData(new[] {
            new StatisticsBucket { timestamp = sunday.AddDays(-1).ToString("o"), selectedTokens = 3 },
            new StatisticsBucket { timestamp = sunday.AddDays(-1).AddHours(12).ToString("o"), selectedTokens = 7 },
            new StatisticsBucket { timestamp = sunday.AddDays(-2).ToString("o"), selectedTokens = 14 },
            new StatisticsBucket { timestamp = sunday.AddDays(1).ToString("o"), selectedTokens = 9999 },
            new StatisticsBucket { timestamp = "invalid", selectedTokens = 9999 }
        }, sunday);
        if (days.Days.Length != 168 || days.Active != 2 || days.Average != 12 || days.Streak != 2 ||
            days.Peak.Count != 14 || Intensity(.75) != 4 || Percent(110, true) != 0 ||
            HitRate(new StatisticsTokens { input = 5, cacheRead = 15 }) != "75%") return false;

        using (var form = Fixture())
        using (var bitmap = new Bitmap(1152, 808))
        using (var g = Graphics.FromImage(bitmap))
        {
            form.DrawOverview(g, 1152, 808, 1);
            if (form.hits.Count < 410 || form.groups.Length != 5 || form.groups[0].Primary.usedPercent != 20) return false;
            var markers = new HashSet<float>();
            double ms = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
            var curves = form.Curves(ms - 86400000, ms, markers);
            if (curves.Count != 5 || curves[0].Segments.Count != 3 || markers.Count != 1) return false;
            form.vendor = "antigravity";
            form.remaining = true;
            form.DrawOverview(g, 1000, 732, .9f);
            curves = form.Curves(ms - 86400000, ms, markers);
            if (curves.Count != 4 || !curves.Any(c => c.Last.Y == 44)) return false;
            form.stats.totals.cost = mixed;
            form.stats.providers[0].cost = cny;
            form.stats.models[0].cost = unknown;
            form.DrawOverview(g, 1000, 732, .9f);
            if (!form.hits.Any(h => h.Tip != null && h.Tip.Contains("¥4.00") && h.Tip.Contains("未计价"))) return false;
            form.stats = new StatisticsResponse();
            form.groups = new Provider[0];
            form.DrawOverview(g, 1152, 808, 1);
        }
        return true;
    }
}
