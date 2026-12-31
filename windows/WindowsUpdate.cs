using System;
using System.IO;
using System.Net.Http;
using System.Diagnostics;
using System.Linq;
using System.Windows.Forms;
using System.Web.Script.Serialization;
using System.Security.Cryptography;
using System.IO.Compression;
using System.Threading.Tasks;

internal static class WindowsUpdate
{
    const string Repo = "zyf6mnjphy-sys/agent-hud-open";
    const string App = "SwiftHUD";
    static readonly long Current = 0L;
    static readonly string Stamp = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), App, "last-windows-check");
    public class Asset { public string name; public string digest; public long size; public string browser_download_url; }
    public class Release { public string tag_name; public bool draft; public Asset[] assets; }
    static bool busy;
    static Timer timer;
    internal static void Attach(Form main)
    {
        main.KeyPreview = true;
        main.KeyDown += (s,e) => { if(e.KeyData == (Keys.Control | Keys.Shift | Keys.U)) { e.SuppressKeyPress=true; Check(true); } };
        timer = new Timer { Interval=15000 };
        timer.Tick += (s,e) => { timer.Interval=3600000; Check(false); };
        timer.Start();
        main.FormClosed += (s,e) => timer.Dispose();
    }
    internal static long Select(Release[] rows, out Asset result)
    {
        long best=0;
        result=null;
        foreach(var r in rows)
        {
            long id;
            if(r.draft || r.tag_name==null || !r.tag_name.StartsWith("windows-",StringComparison.Ordinal)
                || !long.TryParse(r.tag_name.Substring(8),out id) || id<=best || r.tag_name!="windows-"+id) continue;
            best=id;
            result=r.assets.Single(a=>a.name==App+"-windows-x64.zip");
            if(result.size<=0 || result.size>268435456 || result.browser_download_url!="https://github.com/"+Repo+"/releases/download/"+r.tag_name+"/"+result.name
               || !System.Text.RegularExpressions.Regex.IsMatch(result.digest??"", @"\Asha256:[0-9a-f]{64}\z"))
                throw new InvalidDataException("发布包信息无效");
        }
        return best;
    }
    internal static async Task<Release[]> Discover(HttpClient client)
    {
        using(var response=await client.GetAsync("https://api.github.com/repos/"+Repo+"/releases?per_page=100"))
        {
            if((int)response.StatusCode!=403 && (int)response.StatusCode!=429)
            {
                response.EnsureSuccessStatusCode();
                var json=await response.Content.ReadAsStringAsync();
                return new JavaScriptSerializer {MaxJsonLength=16000000}.Deserialize<Release[]>(json);
            }
        }
        return await PublicPage(client);
    }
    internal static async Task<Release[]> PublicPage(HttpClient client)
    {
        string root="https://github.com/"+Repo+"/releases/";
        string page=await client.GetStringAsync(root.TrimEnd('/')+"?q=windows-");
        var ids=System.Text.RegularExpressions.Regex.Matches(page,
            "href=\"/"+System.Text.RegularExpressions.Regex.Escape(Repo)+"/releases/tag/windows-([0-9]{1,18})\"")
            .Cast<System.Text.RegularExpressions.Match>().Select(m=>long.Parse(m.Groups[1].Value));
        if(!ids.Any()) throw new InvalidDataException("未找到公开的 Windows 发布记录，请稍后重试。");
        string tag="windows-"+ids.Max();
        string name=App+"-windows-x64.zip";
        string html=await client.GetStringAsync(root+"expanded_assets/"+tag);
        var match=System.Text.RegularExpressions.Regex.Match(html,
            "aria-label=\"Copy to clipboard digest for "+System.Text.RegularExpressions.Regex.Escape(name)+"\"[^>]+value=\"(sha256:[a-f0-9]{64})\"");
        if(!match.Success) throw new InvalidDataException("无法核对公开发布页中的 SHA-256。");
        var asset=new Asset { name=name, digest=match.Groups[1].Value, browser_download_url=root+"download/"+tag+"/"+name };
        using(var request=new HttpRequestMessage(HttpMethod.Head,asset.browser_download_url))
        using(var response=await client.SendAsync(request))
        {
            response.EnsureSuccessStatusCode();
            asset.size=response.Content.Headers.ContentLength??0;
        }
        return new[]{new Release {tag_name=tag,assets=new[]{asset}}};
    }
    internal static async void Check(bool manual)
    {
        if(busy) return;
        busy=true;
        try
        {
            if(!manual && File.Exists(Stamp) && File.GetLastWriteTimeUtc(Stamp)>DateTime.UtcNow.AddDays(-1)) return;
            using(var client=new HttpClient { Timeout=TimeSpan.FromMinutes(3) })
            {
                client.DefaultRequestHeaders.UserAgent.ParseAdd(App+"/Windows");
                var releases=await Discover(client);
                Asset asset;
                long latest=Select(releases,out asset);
                Directory.CreateDirectory(Path.GetDirectoryName(Stamp));
                File.WriteAllText(Stamp,latest.ToString());
                if(latest<=Current)
                {
                    if(manual) MessageBox.Show(latest==0?"尚无 Windows 发布包":"已是最新版本",App);
                    return;
                }
                if(MessageBox.Show("发现 Windows 构建 "+latest+"。请保存工作并等待任务结束。下载、安装并重启 "+App+" 吗？",App,MessageBoxButtons.YesNo,MessageBoxIcon.Question,MessageBoxDefaultButton.Button2)!=DialogResult.Yes) return;
                var bytes=await client.GetByteArrayAsync(asset.browser_download_url);
                var dir=Path.Combine(Path.GetTempPath(),App+"-"+Guid.NewGuid().ToString("N"));
                Stage(bytes,asset,dir);
                var shell=Path.Combine(Environment.SystemDirectory,@"WindowsPowerShell\v1.0\powershell.exe");
                Process.Start(new ProcessStartInfo(shell,"-NoProfile -ExecutionPolicy RemoteSigned -File \""+Path.Combine(dir,"install.ps1")+"\" -WaitFor "+Process.GetCurrentProcess().Id+" -Launch") {UseShellExecute=false,CreateNoWindow=true,WorkingDirectory=dir});
                ToolBridge.Quit();
            }
        }
        catch(Exception ex) { if(manual) MessageBox.Show(ex.Message,App+" 更新失败"); }
        finally { busy=false; }
    }
    internal static void Stage(byte[] bytes,Asset asset,string dir)
    {
        using(var sha=SHA256.Create())
            if(bytes.Length!=asset.size || "sha256:"+BitConverter.ToString(sha.ComputeHash(bytes)).Replace("-","").ToLowerInvariant()!=asset.digest)
                throw new InvalidDataException("SHA-256 校验失败");
        Directory.CreateDirectory(dir);
        using(var zip=new ZipArchive(new MemoryStream(bytes),ZipArchiveMode.Read))
        foreach(string name in new string[]{App+".exe","install.ps1","uninstall.ps1","agent-hud-engine.exe"})
        {
            var entry=zip.Entries.Single(e=>e.FullName==name);
            if(entry.Length<1 || entry.Length>268435456) throw new InvalidDataException(name);
            using(var source=entry.Open())
            using(var dest=new FileStream(Path.Combine(dir,name),FileMode.CreateNew)) source.CopyTo(dest);
        }
    }
}
