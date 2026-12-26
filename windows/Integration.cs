using System;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

// Run with --engine-test from a directory containing the matching Rust engine.
// Both children have disposable home directories and independent databases.
internal static class Integration
{
    static void Check(bool success, string operation)
    {
        if (!success) throw new InvalidDataException("SwiftHUD integration: " + operation);
    }

    static async Task Toggle(Engine engine, string id)
    {
        foreach (bool enabled in new[] { false, true })
        {
            await engine.SetProvider(id, enabled);
            var snapshot = await engine.Snapshot(false);
            Check(snapshot.providers.Any(x => x.id == id && x.enabled == enabled), "provider toggle");
            var clients = snapshot.clients.Where(c => c.agent == id).ToArray();
            Check(clients.Length >= 2 && clients.All(c => c.enabled == enabled), "CLI and desktop switches");
        }
    }

    static async Task Demo(string home)
    {
        using (var engine = new Engine(true, home))
        {
            var snapshot = await engine.Snapshot(false);
            Check(engine.Pid > 0 && snapshot.mode == "demo" && snapshot.sessions.Length > 0, "demo snapshot");
            Check(snapshot.quotas.Any(q => q.usedPercent.HasValue) && snapshot.accounts.Length > 0, "demo accounts");
            var stats = engine.Statistics(30, null, true);
            var history = engine.History(24);
            await Task.WhenAll(stats,history);
            Check(stats.Result.kind == "statistics" && stats.Result.totals.selectedTokens > 0 &&
                  stats.Result.buckets.Length > 0 && stats.Result.models.Length > 0 &&
                  stats.Result.providers.Length > 0 && stats.Result.heatmap.tokens.Length == 7, "demo statistics");
            Check(history.Result.kind == "quota_history" && history.Result.windows.Length > 0, "demo history");
            await Toggle(engine, "codex");
            await engine.Refresh();
            Check((await engine.Snapshot(false)).mode == "demo", "demo refresh");
        }
    }

    static async Task Fixture(string home)
    {
        const string id = "77777777-1111-4111-8111-111111111111";
        string dir = Path.Combine(home, ".claude", "projects", "test");
        Directory.CreateDirectory(dir);
        var row = new
        {
            type = "assistant",
            entrypoint = "cli",
            sessionId = id,
            timestamp = DateTime.UtcNow.AddMinutes(-2).ToString("o", CultureInfo.InvariantCulture),
            message = new
            {
                id = "swift-hud-usage",
                role = "assistant",
                model = "claude-sonnet-4-5",
                content = "测试",
                usage = new { input_tokens = 120, output_tokens = 13, cache_read_input_tokens = 64, cache_creation_input_tokens = 7 }
            }
        };
        File.WriteAllText(Path.Combine(dir, id + ".jsonl"), new JavaScriptSerializer().Serialize(row) + "\n", new UTF8Encoding(false));
        using (var engine = new Engine(false, home))
        {
            var snapshot = await engine.Snapshot(false);
            for (int attempt = 0; attempt < 20 && snapshot.indexing != null && !snapshot.indexing.complete; ++attempt)
            {
                await Task.Delay(150);
                snapshot = await engine.Snapshot(false);
            }
            Check(snapshot.mode == "live" && snapshot.sessions.Any(x => x.id == id), "read fixture session");
            Check(snapshot.sessions.All(x => x.id == id), "only isolated fixture is present");
            var cached = await engine.Statistics(7, "claude", true);
            var direct = await engine.Statistics(7, "claude", false);
            Check(cached.totals.selectedTokens == 204 && cached.totals.tokens.cacheRead == 64 &&
                cached.totals.tokens.cacheWrite == 7, "token counts");
            Check(direct.totals.selectedTokens == 140, "exclude cache reads");
            Check((await engine.Statistics(7, "codex", true)).totals.selectedTokens == 0, "provider filter");
            await Toggle(engine, "claude");
            await engine.Refresh();
            Check((await engine.Statistics(7, "claude", true)).totals.selectedTokens == 204, "no double counting after refresh");
            var incremental = await engine.Snapshot(true);
            Check(incremental.unchanged == true || incremental.mode == "live", "incremental snapshot");
        }
    }

    public static int Test()
    {
        string root = Path.Combine(Path.GetTempPath(), "SwiftHUD-test-" + Guid.NewGuid().ToString("N"));
        try
        {
            Directory.CreateDirectory(root);
            try
            {
                // No WinForms message loop is needed for RPC integration tests.
                Task.Run(() => Demo(Path.Combine(root,"demo"))).GetAwaiter().GetResult();
                Task.Run(() => Fixture(Path.Combine(root,"fixture"))).GetAwaiter().GetResult();
            }
            finally { Directory.Delete(root, true); }
            return 0;
        }
        catch (Exception ex) { Console.Error.WriteLine(ex); return 1; }
    }
}
