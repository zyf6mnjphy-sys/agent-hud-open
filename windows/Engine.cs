using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;

// The bundled Rust runtime is the sole source of usage, quotas and provider
// settings. Keep a single collector and serialize JSON-line request/reply pairs.
internal sealed class Engine : IDisposable
{
    readonly SemaphoreSlim queue = new SemaphoreSlim(1, 1);
    readonly object lifecycle = new object();
    readonly static UTF8Encoding Utf8 = new UTF8Encoding(false);
    Process child;
    int nextId;
    bool disposed;
    volatile int pid;
    readonly bool demo;
    readonly string isolatedHome;
    public int Pid { get { return pid; } }

    public Engine(bool demo = false, string isolatedHome = null)
    {
        this.demo = demo;
        this.isolatedHome = isolatedHome == null ? null : Path.GetFullPath(isolatedHome);
    }

    void ConfigureEnvironment(ProcessStartInfo info)
    {
        if (demo) info.Arguments = "--demo";
        if (isolatedHome == null)
        {
            // Let the Rust collector create its own IPC folder with its owner
            // and ACL. Elevated processes may otherwise inherit Administrators.
            if (!demo) info.EnvironmentVariables["AGENTHUD_DATA_DIR"] = DataDirectory;
            return;
        }
        // Keep integration fixtures independent of client environment overrides.
        // Rust discovery on Windows uses USERPROFILE, LOCALAPPDATA and APPDATA.
        if (!demo) info.Arguments = "--no-accounts";
        info.EnvironmentVariables.Clear();
        info.EnvironmentVariables["SystemRoot"] = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
        info.EnvironmentVariables["PATH"] = Environment.SystemDirectory;
        info.EnvironmentVariables["USERPROFILE"] = info.EnvironmentVariables["HOME"] = isolatedHome;
        info.EnvironmentVariables["APPDATA"] = Path.Combine(isolatedHome, "AppData", "Roaming");
        info.EnvironmentVariables["LOCALAPPDATA"] = Path.Combine(isolatedHome, "AppData", "Local");
        info.EnvironmentVariables["TEMP"] = info.EnvironmentVariables["TMP"] = Path.Combine(isolatedHome, "Temp");
        info.EnvironmentVariables["AGENTHUD_DATA_DIR"] = Path.Combine(isolatedHome, "data");
        foreach (var key in new[] { "LOCALAPPDATA", "APPDATA", "TMP" })
            Directory.CreateDirectory(info.EnvironmentVariables[key]);
        info.WorkingDirectory = isolatedHome;
    }

    public static string DataDirectory
    {
        get
        {
            string local = Environment.GetEnvironmentVariable("LOCALAPPDATA");
            if (String.IsNullOrEmpty(local)) local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            return Path.Combine(local, "local.personal.agentquota");
        }
    }

    Process Start()
    {
        lock (lifecycle)
        {
            if (disposed) throw new ObjectDisposedException("Engine");
            if (child != null && !child.HasExited) return child;
            Stop();
            string path = Path.Combine(Application.StartupPath, "agent-hud-engine.exe");
            if (!File.Exists(path)) throw new FileNotFoundException("未找到内置引擎 agent-hud-engine.exe");
            var info = new ProcessStartInfo
            {
                FileName = path,
                WorkingDirectory = Application.StartupPath,
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardInput = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                StandardOutputEncoding = Utf8,
                StandardErrorEncoding = Utf8
            };
            ConfigureEnvironment(info);
            child = Process.Start(info);
            pid = child.Id;
            // Do not retain potentially sensitive diagnostic text or let stderr
            // fill its pipe and block the engine.
            child.BeginErrorReadLine();
            return child;
        }
    }

    void Stop()
    {
        lock (lifecycle)
        {
            pid = 0;
            if (child == null) return;
            try
            {
                try { child.StandardInput.Close(); } catch (IOException) { }
                if (!child.WaitForExit(1500))
                {
                    child.Kill();
                    child.WaitForExit(1000);
                }
            }
            catch (InvalidOperationException) { }
            finally
            {
                child.Dispose();
                child = null;
            }
        }
    }

    public void Dispose()
    {
        lock (lifecycle) { disposed = true; Stop(); }
    }

    static JavaScriptSerializer Json()
    {
        return new JavaScriptSerializer { MaxJsonLength = 64 * 1024 * 1024 };
    }

    static T Decode<T>(string line, int expectedId) where T : class
    {
        if (String.IsNullOrEmpty(line)) throw new EndOfStreamException("引擎已断开，请重试。");
        var serializer = Json();
        var reply = serializer.Deserialize<Dictionary<string,object>>(line);
        object value;
        if (reply == null || !reply.TryGetValue("id", out value) || !Object.Equals(value, expectedId))
            throw new InvalidDataException("引擎返回的请求编号不匹配。");
        if (reply.TryGetValue("error", out value) && value != null)
        {
            var error = value as Dictionary<string,object>;
            throw new InvalidOperationException(error != null && error.ContainsKey("message")
                ? Convert.ToString(error["message"]) : "引擎无法完成请求。");
        }
        if (!reply.TryGetValue("result", out value) || value == null)
            throw new InvalidDataException("引擎响应缺少结果。");
        return serializer.ConvertToType<T>(value);
    }

    async Task<T> Request<T>(string method, object parameters) where T : class
    {
        await queue.WaitAsync().ConfigureAwait(false);
        try
        {
            return await Task.Run(() =>
            {
                int id = ++nextId;
                string line;
                try
                {
                    Process p = Start();
                    byte[] data = Utf8.GetBytes(Json().Serialize(new { id, method, @params = parameters }) + "\n");
                    var pipe = p.StandardInput.BaseStream;
                    pipe.Write(data, 0, data.Length);
                    pipe.Flush();
                    var read = p.StandardOutput.ReadLineAsync();
                    if (!read.Wait(60000)) throw new TimeoutException("引擎响应超时，下次请求将重新连接。");
                    line = read.GetAwaiter().GetResult();
                    if (line == null) throw new EndOfStreamException("引擎已断开，请重试。");
                }
                catch
                {
                    Stop();
                    throw;
                }
                return Decode<T>(line, id);
            }).ConfigureAwait(false);
        }
        finally { queue.Release(); }
    }

    public Task<SnapshotResponse> Snapshot(bool changesOnly)
    {
        return Request<SnapshotResponse>("snapshot", new { changesOnly });
    }
    public Task Refresh()
    {
        return Request<SnapshotResponse>("refresh", new Dictionary<string,object>());
    }
    public async Task SetProvider(string id, bool enabled)
    {
        var snapshot = await Request<SnapshotResponse>("set_provider", new { id, enabled }).ConfigureAwait(false);
        // The HUD has one toggle per provider. The engine's set_provider RPC
        // addresses a single client and preserves its desktop/CLI siblings.
        foreach (var client in snapshot.clients)
            if (client.agent == id && client.id != id && client.enabled != enabled)
                await Request<SnapshotResponse>("set_provider", new { id = client.id, enabled }).ConfigureAwait(false);
    }
    public Task<QuotaHistoryResponse> History(int hours)
    {
        if (hours < 1 || hours > 24 * 372) throw new ArgumentOutOfRangeException("hours");
        DateTime end = DateTime.UtcNow;
        return Request<QuotaHistoryResponse>("quota_history", new { from = Iso(end.AddHours(-hours)), to = Iso(end) });
    }
    public Task<StatisticsResponse> Statistics(int days, string provider, bool includeCache)
    {
        return Request<StatisticsResponse>("statistics", StatsQuery(days,provider,includeCache,DateTime.Now));
    }

    static string Iso(DateTime time)
    {
        return time.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", CultureInfo.InvariantCulture);
    }

    static Dictionary<string,object> StatsQuery(int days, string provider, bool includeCache, DateTime now)
    {
        if (days < 1 || days > 372) throw new ArgumentOutOfRangeException("days");
        var kinds = new List<string> { "input", "output", "reasoning", "cacheWrite" };
        if (includeCache) kinds.Add("cacheRead");
        DateTime start = days == 1 ? now.Date : now.AddDays(-days);
        if (now - start < TimeSpan.FromMilliseconds(1)) now = start.AddMilliseconds(1);
        var query = new Dictionary<string,object>
        {
            {"from", Iso(start)}, {"to", Iso(now)}, {"bucketMinutes", days == 1 ? 60 : 1440},
            {"timeZone", LocalZone()}, {"tokenKinds", kinds}, {"costKinds", "all"}
        };
        if (!String.IsNullOrWhiteSpace(provider)) query["providers"] = new[] { provider };
        return query;
    }

    // The Rust statistics query accepts IANA zones, never Windows zone IDs.
    [DllImport("icu.dll", CharSet = CharSet.Unicode, ExactSpelling = true, CallingConvention = CallingConvention.Cdecl)]
    static extern int ucal_getTimeZoneIDForWindowsID(string windowsId, int length, IntPtr region,
                                                     StringBuilder output, int capacity, ref int error);
    internal static string LocalZone()
    {
        var zone = TimeZoneInfo.Local;
        try
        {
            int error = 0;
            var result = new StringBuilder(128);
            int size = ucal_getTimeZoneIDForWindowsID(zone.Id, -1, IntPtr.Zero, result, result.Capacity, ref error);
            if (error <= 0 && size > 0 && size < result.Capacity) return result.ToString();
        }
        catch (DllNotFoundException) { }
        catch (EntryPointNotFoundException) { }
        switch (zone.Id)
        {
            case "China Standard Time": return "Asia/Shanghai";
            case "Singapore Standard Time": return "Asia/Singapore";
            case "Taipei Standard Time": return "Asia/Taipei";
            case "Tokyo Standard Time": return "Asia/Tokyo";
            case "Eastern Standard Time": return "America/New_York";
            case "Pacific Standard Time": return "America/Los_Angeles";
            default: return "UTC";
        }
    }

    // No child process, file access or account discovery is needed for this test.
    public static bool SelfTest()
    {
        const string snap = @"{""id"":4,""result"":{""quotas"":[
            {""id"":""a"",""usedPercent"":12.5,""windowDurationSeconds"":604800.0},
            {""id"":""b"",""windowDurationSeconds"":18000},{""id"":""c"",""windowDurationSeconds"":null}],
            ""providers"":[{""enabled"":true,""recent"":{""costs"":{""USD"":0.5}}}],
            ""totals"":{""input"":32412341234},""indexing"":{""pending"":3}}}";
        const string stats = @"{""id"":5,""result"":{""heatmap"":{""tokens"":[[123]],""intensity"":[[0.5]]},
            ""buckets"":[{""timestamp"":""2026-01-02T00:00:00Z"",""selectedTokens"":123}]}}";
        const string history = @"{""id"":6,""result"":{""windows"":[{""windowDurationSeconds"":604800.0,
            ""segments"":[[[1700000000000,14.4]]]}]}}";
        var s = Decode<SnapshotResponse>(snap,4);
        var t = Decode<StatisticsResponse>(stats,5);
        var h = Decode<QuotaHistoryResponse>(history,6);
        var q = StatsQuery(1,null,false,DateTime.Today);
        var q2 = StatsQuery(7,"codex",true,DateTime.Now);
        try { Decode<SnapshotResponse>(snap,5); return false; }
        catch (InvalidDataException) { }
        try { Decode<SnapshotResponse>(@"{""id"":2,""error"":{""message"":""failure""}}",2); return false; }
        catch (InvalidOperationException e) { if (e.Message != "failure") return false; }
        return s.quotas[0].usedPercent == 12.5 && s.sessions.Length == 0 && s.totals.input == 32412341234 &&
            s.quotas[0].windowDurationSeconds == 604800 && s.quotas[1].windowDurationSeconds == 18000 &&
            !s.quotas[2].windowDurationSeconds.HasValue && h.windows[0].windowDurationSeconds == 604800 &&
            s.providers[0].recent.costs["USD"] == 0.5 && s.indexing.pending == 3 &&
            t.buckets[0].selectedTokens == 123 && t.heatmap.tokens[0][0] == 123 &&
            t.heatmap.intensity[0][0] == 0.5 && h.windows[0].segments[0][0][1] == 14.4 &&
            !q.ContainsKey("providers") && (string)q["from"] != (string)q["to"] &&
            ((List<string>)q["tokenKinds"]).Count == 4 && ((List<string>)q2["tokenKinds"]).Count == 5 &&
            ((string[])q2["providers"])[0] == "codex";
    }
}
