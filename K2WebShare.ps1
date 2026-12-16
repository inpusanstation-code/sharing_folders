<#
  K2 웹 공유 서버 (공유폴더를 만든 PC에서 관리자 권한으로 실행)
  - 같은 이미지로 복제된 PC끼리는 Windows 공유 로그인이 막히므로(SID 중복), 브라우저로 쓰는 파일 서버를 대신 엽니다.
  - 로그인: 이 PC의 K2_Team 아이디·비밀번호 (관리자 계정은 거부). 비밀번호는 저장하지 않습니다.
  - 권한: 로그인한 아이디로 '대신 실행'(impersonation)해서 파일을 다루므로, 폴더마다 정한 NTFS 권한이 그대로 적용됩니다.
  - 허용 IP만 방화벽으로 열어야 합니다(설정 앱이 규칙을 만듭니다).
  실행:  powershell -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File K2WebShare.ps1 [-Port 8090] [-Root C:\K2-Shared]
#>
param([int]$Port = 8090, [string]$Root = 'C:\K2-Shared', [string]$Group = 'K2_Team', [switch]$NoTray, [int]$RunSeconds = 0, [switch]$NoUpdate)
$ErrorActionPreference = 'Stop'
$StateDir = Join-Path $env:ProgramData 'K2-Shared-Setup'
$LogPath = Join-Path $StateDir '웹공유_접속.log'
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
if (-not $isAdmin) {
  if ($NoTray) { Write-Error '관리자 권한이 필요합니다.'; return }
  try { Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$($MyInvocation.MyCommand.Path)`" -Port $Port -Root `"$Root`"" | Out-Null } catch { }
  return
}
# ── 저장소에서 업데이트 (공개 저장소 raw 파일 + version.json 의 SHA256 확인) ──
$K2RepoRaw = 'https://raw.githubusercontent.com/inpusanstation-code/sharing_folders/main/'
function Get-K2Bytes([string]$url, [int]$timeout = 8000) {
  try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
  $rq = [Net.HttpWebRequest]::Create($url + '?t=' + [DateTime]::UtcNow.Ticks); $rq.Timeout = $timeout; $rq.ReadWriteTimeout = 60000; $rq.Headers['Cache-Control'] = 'no-cache'; $rq.UserAgent = 'K2-Updater'
  $rs = $rq.GetResponse(); try { $ms = New-Object IO.MemoryStream; $rs.GetResponseStream().CopyTo($ms); return $ms.ToArray() } finally { $rs.Close() }
}
function Get-K2Manifest { return ([Text.Encoding]::UTF8.GetString((Get-K2Bytes ($K2RepoRaw + 'version.json') 5000)).TrimStart([char]0xFEFF) | ConvertFrom-Json) }
function Get-K2Sha([byte[]]$b) { return (-join ([Security.Cryptography.SHA256]::Create().ComputeHash($b) | ForEach-Object { $_.ToString('x2') })) }
function Get-K2FileSha([string]$p) { if (-not (Test-Path -LiteralPath $p)) { return '' }; return (Get-K2Sha ([IO.File]::ReadAllBytes($p))) }
function Get-K2LocalVersion([string]$dir) { $f = Join-Path $dir 'version.txt'; if (Test-Path -LiteralPath $f) { return ([string](Get-Content -LiteralPath $f -TotalCount 1)).Trim() }; return '' }
function Get-K2Pending($m, [string]$dir, [string[]]$only) {
  return @($m.files.PSObject.Properties | Where-Object { (-not $only -or $only -contains $_.Name) -and (Get-K2FileSha (Join-Path $dir $_.Name)) -ne $_.Value } | ForEach-Object { $_.Name })
}
function Install-K2Update($m, [string]$dir, [string[]]$names) {
  $got = @{}
  foreach ($n in $names) {   # 전부 받아서 확인한 뒤에만 바꿈
    $b = Get-K2Bytes ($K2RepoRaw + [Uri]::EscapeDataString($n)) 15000
    if ((Get-K2Sha $b) -ne $m.files.$n) { throw "$n 받은 내용이 목록과 다릅니다 (저장소가 막 바뀌었을 수 있으니 몇 분 뒤 다시 하세요)" }
    $got[$n] = $b
  }
  foreach ($n in $names) { $t = Join-Path $dir ($n + '.new'); [IO.File]::WriteAllBytes($t, $got[$n]); Move-Item -LiteralPath $t -Destination (Join-Path $dir $n) -Force }
  [IO.File]::WriteAllText((Join-Path $dir 'version.txt'), [string]$m.version)
  return $names
}
$Me = $MyInvocation.MyCommand.Path
$RelaunchArgs = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$Me`" -Port $Port -Root `"$Root`" -Group $Group"
function Update-Self([bool]$restart) {
  $m = Get-K2Manifest; $dir = Split-Path -Parent $Me
  if (-not @(Get-K2Pending $m $dir @('K2WebShare.ps1')).Count) { return $null }
  Install-K2Update $m $dir @('K2WebShare.ps1') | Out-Null; return [string]$m.version
}if (-not $NoUpdate -and -not $NoTray) { try { if (Update-Self $false) { Start-Process powershell.exe -ArgumentList ($RelaunchArgs + ' -NoUpdate') -WindowStyle Hidden | Out-Null; return } } catch { } }
$mtx = New-Object Threading.Mutex($false, 'Global\K2WebShareServer')
if (-not $mtx.WaitOne(0)) { if (-not $NoTray) { [void][Windows.Forms.MessageBox]::Show('웹 공유 서버가 이미 켜져 있습니다.', 'K2 웹 공유') }; return }
if (-not (Test-Path -LiteralPath $StateDir)) { New-Item -ItemType Directory -Path $StateDir -Force | Out-Null }

$cs = @'
using System;
using System.Collections.Generic;
using System.Collections.Concurrent;
using System.IO;
using System.Net;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;

namespace K2Web {
  public class Sess { public string User; public IntPtr Token; public DateTime Last; public string Ip; public bool Write; }
  public class Server {
    [DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool LogonUser(string u, string d, string p, int type, int prov, out IntPtr tok);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);

    HttpListener L; string Root; string LogPath; string Html; SecurityIdentifier TeamSid;
    ConcurrentDictionary<string, Sess> S = new ConcurrentDictionary<string, Sess>();
    ConcurrentDictionary<string, int> Fails = new ConcurrentDictionary<string, int>();
    object LogLock = new object();
    JavaScriptSerializer J = new JavaScriptSerializer();
    static readonly SecurityIdentifier Admins = new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null);
    public int Port; public volatile bool Running;

    public Server(int port, string root, string logPath, string html, string teamSid) {
      Port = port; Root = Path.GetFullPath(root).TrimEnd('\\'); LogPath = logPath; Html = html; TeamSid = new SecurityIdentifier(teamSid);
      J.MaxJsonLength = 64 * 1024 * 1024;
    }
    public void Start() {
      L = new HttpListener(); L.Prefixes.Add("http://+:" + Port + "/"); L.Start(); Running = true;
      Log("-", "-", "서버 시작", "포트 " + Port);
      for (int i = 0; i < 6; i++) { Thread t = new Thread(Loop); t.IsBackground = true; t.Start(); }
      Thread c = new Thread(Cleanup); c.IsBackground = true; c.Start();
    }
    public void Stop() { Running = false; try { L.Stop(); L.Close(); } catch { } foreach (var k in S.Keys) { Sess s; if (S.TryRemove(k, out s)) CloseHandle(s.Token); } Log("-", "-", "서버 끔", ""); }
    public int SessionCount { get { return S.Count; } }
    public string[] Users { get { var l = new List<string>(); foreach (var s in S.Values) l.Add(s.User + " (" + s.Ip + ")"); return l.ToArray(); } }

    void Cleanup() {
      while (Running) {
        Thread.Sleep(60000);
        foreach (var kv in S) if ((DateTime.Now - kv.Value.Last).TotalHours > 10) { Sess s; if (S.TryRemove(kv.Key, out s)) CloseHandle(s.Token); }
        Fails.Clear();
      }
    }
    void Loop() {
      while (Running) {
        HttpListenerContext c = null;
        try { c = L.GetContext(); } catch { if (!Running) return; continue; }
        try { Handle(c); } catch (Exception ex) { try { Json(c, Err(Msg(ex))); } catch { } }
        finally { try { c.Response.Close(); } catch { } }
      }
    }
    public void Log(string user, string ip, string act, string path) {
      try { lock (LogLock) File.AppendAllText(LogPath, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "\t" + user + "\t" + ip + "\t" + act + "\t" + path + "\r\n", Encoding.UTF8); } catch { }
    }
    static Dictionary<string, object> Ok() { var d = new Dictionary<string, object>(); d["ok"] = true; return d; }
    static Dictionary<string, object> Err(string m) { var d = new Dictionary<string, object>(); d["ok"] = false; d["err"] = m; return d; }
    static string Msg(Exception ex) {
      if (ex is UnauthorizedAccessException) return "권한이 없습니다. 이 폴더는 담당 아이디만 고칠 수 있습니다.";
      if (ex is FileNotFoundException || ex is DirectoryNotFoundException) return "없는 파일이나 폴더입니다.";
      if (ex is IOException) return "다른 곳에서 쓰는 중이거나 같은 이름이 있습니다: " + ex.Message;
      return ex.Message;
    }
    void Json(HttpListenerContext c, object o) {
      byte[] b = Encoding.UTF8.GetBytes(J.Serialize(o));
      c.Response.ContentType = "application/json; charset=utf-8"; c.Response.AddHeader("Cache-Control", "no-store");
      c.Response.ContentLength64 = b.Length; c.Response.OutputStream.Write(b, 0, b.Length);
    }
    static Dictionary<string, string> Query(HttpListenerRequest r) {
      var d = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
      string q = r.Url.Query; if (q.StartsWith("?")) q = q.Substring(1);
      foreach (string part in q.Split('&')) {
        if (part.Length == 0) continue; int i = part.IndexOf('=');
        string k = Uri.UnescapeDataString((i < 0 ? part : part.Substring(0, i)).Replace('+', ' '));
        string v = i < 0 ? "" : Uri.UnescapeDataString(part.Substring(i + 1).Replace('+', ' '));
        d[k] = v;
      }
      return d;
    }
    static string Q(Dictionary<string, string> q, string k) { string v; return q.TryGetValue(k, out v) ? v : ""; }
    string Resolve(string rel) {
      rel = (rel ?? "").Replace('/', '\\').Trim('\\');
      if (rel.IndexOf(':') >= 0 || rel.StartsWith("\\")) throw new UnauthorizedAccessException();
      foreach (string seg in rel.Split('\\')) if (seg == ".." || seg == ".") throw new UnauthorizedAccessException();
      string full = Path.GetFullPath(rel.Length == 0 ? Root : Path.Combine(Root, rel)).TrimEnd('\\');
      if (!(full.Equals(Root, StringComparison.OrdinalIgnoreCase) || full.StartsWith(Root + "\\", StringComparison.OrdinalIgnoreCase))) throw new UnauthorizedAccessException();
      return full;
    }
    static bool BadName(string n) { return string.IsNullOrWhiteSpace(n) || n.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0 || n == "." || n == ".." || n.EndsWith(".") || n.EndsWith(" ") || n.Length > 200; }
    string RelOf(string full) { return full.Length <= Root.Length ? "" : full.Substring(Root.Length + 1).Replace('\\', '/'); }

    Sess Auth(HttpListenerContext c) {
      Cookie k = c.Request.Cookies["k2s"]; Sess s;
      if (k == null || !S.TryGetValue(k.Value, out s)) return null;
      s.Last = DateTime.Now; return s;
    }
    bool CanWrite(string dir, WindowsIdentity wi) {
      try {
        var sids = new HashSet<string>(); sids.Add(wi.User.Value); foreach (var g in wi.Groups) sids.Add(g.Value);
        var rules = new DirectoryInfo(dir).GetAccessControl(AccessControlSections.Access).GetAccessRules(true, true, typeof(SecurityIdentifier));
        bool allow = false, deny = false;
        foreach (FileSystemAccessRule r in rules) {
          if (!sids.Contains(r.IdentityReference.Value) || (r.PropagationFlags & PropagationFlags.InheritOnly) != 0) continue;
          if ((r.FileSystemRights & FileSystemRights.CreateFiles) == 0) continue;
          if (r.AccessControlType == AccessControlType.Deny) deny = true; else allow = true;
        }
        return allow && !deny;
      } catch { return false; }
    }

    void Handle(HttpListenerContext c) {
      var rq = c.Request; string path = rq.Url.AbsolutePath; string ip = rq.RemoteEndPoint.Address.ToString(); var q = Query(rq);
      c.Response.AddHeader("X-Frame-Options", "DENY"); c.Response.AddHeader("X-Content-Type-Options", "nosniff");
      if (path == "/" || path == "/index.html") {
        byte[] b = Encoding.UTF8.GetBytes(Html); c.Response.ContentType = "text/html; charset=utf-8"; c.Response.AddHeader("Cache-Control", "no-store");
        c.Response.ContentLength64 = b.Length; c.Response.OutputStream.Write(b, 0, b.Length); return;
      }
      bool mutating = rq.HttpMethod == "POST" || rq.HttpMethod == "PUT";
      if (mutating && rq.Headers["X-K2"] != "1") { c.Response.StatusCode = 403; return; }
      if (path == "/api/login" && rq.HttpMethod == "POST") { Login(c, ip); return; }
      Sess s = Auth(c);
      if (s == null) { c.Response.StatusCode = path.StartsWith("/api/") ? 200 : 401; if (path.StartsWith("/api/")) Json(c, Err("login")); return; }
      if (path == "/api/logout") { Sess o; if (S.TryRemove(c.Request.Cookies["k2s"].Value, out o)) CloseHandle(o.Token); Log(s.User, ip, "로그아웃", ""); Json(c, Ok()); return; }
      if (path == "/api/me") { var d = Ok(); d["user"] = s.User; Json(c, d); return; }

      string act = null, logPath = null; object result = null;
      using (var wi = new WindowsIdentity(s.Token)) {
        using (wi.Impersonate()) {
          try {
            if (path == "/api/list") {
              string full = Resolve(Q(q, "p")); var di = new DirectoryInfo(full); var items = new List<object>();
              foreach (var d in di.GetDirectories()) { if ((d.Attributes & (FileAttributes.Hidden | FileAttributes.System)) != 0) continue; var x = new Dictionary<string, object>(); x["n"] = d.Name; x["d"] = true; x["t"] = d.LastWriteTime.ToString("yyyy-MM-dd HH:mm"); items.Add(x); }
              foreach (var f in di.GetFiles()) { if ((f.Attributes & (FileAttributes.Hidden | FileAttributes.System)) != 0 || f.Name.StartsWith("~$") || f.Name.EndsWith(".k2part")) continue; var x = new Dictionary<string, object>(); x["n"] = f.Name; x["d"] = false; x["s"] = f.Length; x["t"] = f.LastWriteTime.ToString("yyyy-MM-dd HH:mm"); items.Add(x); }
              var r = Ok(); r["items"] = items; r["p"] = RelOf(full); r["w"] = CanWrite(full, wi); result = r;
            } else if (path == "/dl") {
              string full = Resolve(Q(q, "p"));
              using (var fs = new FileStream(full, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) {
                c.Response.ContentType = "application/octet-stream"; c.Response.ContentLength64 = fs.Length;
                c.Response.AddHeader("Content-Disposition", "attachment; filename*=UTF-8''" + Uri.EscapeDataString(Path.GetFileName(full)));
                fs.CopyTo(c.Response.OutputStream, 1 << 20);
              }
              act = "받기"; logPath = RelOf(full);
            } else if (path == "/api/upload" && rq.HttpMethod == "PUT") {
              string dir = Resolve(Q(q, "p")); string[] segs = Q(q, "name").Replace('\\', '/').Trim('/').Split('/');
              foreach (string sg in segs) if (BadName(sg)) throw new Exception("이름에 쓸 수 없는 글자가 있습니다: " + sg);
              string name = segs[segs.Length - 1];
              for (int k = 0; k < segs.Length - 1; k++) { dir = Path.Combine(dir, segs[k]); if (File.Exists(dir)) throw new Exception("같은 이름의 파일이 있어 폴더를 만들 수 없습니다: " + segs[k]); if (!Directory.Exists(dir)) Directory.CreateDirectory(dir); }
              string dest = Path.Combine(dir, name); bool ow = Q(q, "ow") == "1";
              if (File.Exists(dest) && !ow) { result = Err("exists"); }
              else if (Directory.Exists(dest)) { result = Err("같은 이름의 폴더가 있습니다."); }
              else {
                string tmp = Path.Combine(dir, "." + Guid.NewGuid().ToString("N").Substring(0, 8) + "_" + name + ".k2part");
                try {
                  using (var fs = new FileStream(tmp, FileMode.CreateNew, FileAccess.Write)) { File.SetAttributes(tmp, FileAttributes.Hidden); rq.InputStream.CopyTo(fs, 1 << 20); }
                  File.SetAttributes(tmp, FileAttributes.Normal);
                  if (File.Exists(dest)) File.Delete(dest);
                  File.Move(tmp, dest);
                } catch { try { if (File.Exists(tmp)) File.Delete(tmp); } catch { } throw; }
                result = Ok(); act = ow ? "덮어쓰기" : "올리기"; logPath = RelOf(dest);
              }
            } else if (path == "/api/mkdir" && rq.HttpMethod == "POST") {
              string dir = Resolve(Q(q, "p")); string name = Q(q, "name"); if (BadName(name)) throw new Exception("폴더 이름에 쓸 수 없는 글자가 있습니다.");
              string dest = Path.Combine(dir, name); if (Directory.Exists(dest) || File.Exists(dest)) throw new Exception("같은 이름이 이미 있습니다.");
              Directory.CreateDirectory(dest); result = Ok(); act = "새 폴더"; logPath = RelOf(dest);
            } else if (path == "/api/delete" && rq.HttpMethod == "POST") {
              string full = Resolve(Q(q, "p")); if (full.Equals(Root, StringComparison.OrdinalIgnoreCase) || Path.GetDirectoryName(full).Equals(Root, StringComparison.OrdinalIgnoreCase)) throw new UnauthorizedAccessException();
              if (Directory.Exists(full)) Directory.Delete(full, true); else File.Delete(full);
              result = Ok(); act = "지우기"; logPath = RelOf(full);
            } else if (path == "/api/rename" && rq.HttpMethod == "POST") {
              string full = Resolve(Q(q, "p")); string to = Q(q, "to"); if (BadName(to)) throw new Exception("이름에 쓸 수 없는 글자가 있습니다.");
              if (Path.GetDirectoryName(full).Equals(Root, StringComparison.OrdinalIgnoreCase)) throw new UnauthorizedAccessException();
              string dest = Path.Combine(Path.GetDirectoryName(full), to);
              if (Directory.Exists(full)) Directory.Move(full, dest); else File.Move(full, dest);
              result = Ok(); act = "이름 바꾸기"; logPath = RelOf(full) + " -> " + to;
            } else { c.Response.StatusCode = 404; return; }
          } catch (Exception ex) { result = Err(Msg(ex)); if (ex is UnauthorizedAccessException) { act = "거부"; logPath = Q(q, "p") + " " + path; } }
        }
      }
      if (act != null) Log(s.User, ip, act, logPath);
      if (result != null) Json(c, result);
    }

    void Login(HttpListenerContext c, string ip) {
      int f; Fails.TryGetValue(ip, out f);
      if (f >= 5) { Thread.Sleep(3000); Json(c, Err("잠시 뒤 다시 해 보세요 (여러 번 틀림).")); return; }
      string body; using (var sr = new StreamReader(c.Request.InputStream, Encoding.UTF8)) body = sr.ReadToEnd();
      var d = J.Deserialize<Dictionary<string, object>>(body);
      string u = d.ContainsKey("u") ? Convert.ToString(d["u"]).Trim() : ""; string p = d.ContainsKey("p") ? Convert.ToString(d["p"]) : "";
      if (u.Contains("\\")) u = u.Substring(u.LastIndexOf('\\') + 1);
      IntPtr tok;
      if (u.Length == 0 || !LogonUser(u, ".", p, 3, 0, out tok)) {
        int e = Marshal.GetLastWin32Error(); Fails.AddOrUpdate(ip, 1, (k, v) => v + 1); Thread.Sleep(800);
        Log(u, ip, "로그인 실패", "오류 " + e);
        Json(c, Err(e == 1909 ? "아이디가 잠겼습니다. 10분 뒤 다시 하거나 팀장님께 잠금 풀기를 부탁하세요." : e == 1331 ? "꺼진 아이디입니다." : "아이디 또는 비밀번호가 틀립니다.")); return;
      }
      bool team = false, admin = false;
      using (var wi = new WindowsIdentity(tok)) { foreach (var g in wi.Groups) { if (g.Equals(TeamSid)) team = true; if (g.Equals(Admins)) admin = true; } }
      if (!team || admin) { CloseHandle(tok); Log(u, ip, "로그인 거부", admin ? "관리자 계정" : "팀 아님"); Json(c, Err("이 아이디로는 들어올 수 없습니다 (공유폴더용 k2 아이디만).")); return; }
      byte[] rb = new byte[24]; using (var rng = RandomNumberGenerator.Create()) rng.GetBytes(rb);
      string key = Convert.ToBase64String(rb).Replace('+', '-').Replace('/', '_').TrimEnd('=');
      S[key] = new Sess { User = u, Token = tok, Last = DateTime.Now, Ip = ip };
      c.Response.AddHeader("Set-Cookie", "k2s=" + key + "; Path=/; HttpOnly; SameSite=Strict");
      Fails[ip] = 0; Log(u, ip, "로그인", "");
      var r = Ok(); r["user"] = u; Json(c, r);
    }
  }
}
'@
Add-Type -TypeDefinition $cs -ReferencedAssemblies System.Web.Extensions -Language CSharp

$html = @'
<!doctype html><html lang="ko"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>K2 공유폴더</title>
<style>
*{box-sizing:border-box}body{margin:0;font-family:"Malgun Gothic","Segoe UI",sans-serif;background:#f1f5f9;color:#0f172a}
header{background:#0f172a;color:#fff;padding:14px 24px;display:flex;align-items:center;gap:16px}header b{font-size:18px}header span{color:#94a3b8;font-size:13px}
header .sp{flex:1}button{font:inherit;border:1px solid #cbd5e1;background:#fff;border-radius:6px;padding:7px 14px;cursor:pointer}button:hover{background:#f8fafc}
button.pri{background:#2563eb;border-color:#2563eb;color:#fff}button.pri:hover{background:#1d4ed8}button.lnk{border:0;background:none;color:#2563eb;padding:2px 6px}
button.del{color:#dc2626}main{max-width:1100px;margin:20px auto;padding:0 16px}
.card{background:#fff;border:1px solid #e2e8f0;border-radius:10px;padding:16px}
#login{max-width:380px;margin:80px auto}#login h2{margin:0 0 6px}#login p{color:#64748b;font-size:13px;margin:0 0 18px}
#login input{width:100%;padding:9px 10px;border:1px solid #cbd5e1;border-radius:6px;font:inherit;margin:4px 0 12px}
.msg{color:#dc2626;font-size:13px;min-height:18px}.bar{display:flex;gap:8px;align-items:center;flex-wrap:wrap;margin-bottom:12px}
.crumb a{color:#2563eb;text-decoration:none;cursor:pointer}.crumb{font-size:15px;flex:1}
.badge{font-size:12px;padding:3px 8px;border-radius:10px;background:#e2e8f0;color:#475569}.badge.w{background:#dcfce7;color:#166534}
table{width:100%;border-collapse:collapse}th{text-align:left;font-size:13px;color:#64748b;font-weight:600;padding:8px;border-bottom:1px solid #e2e8f0}
td{padding:8px;border-bottom:1px solid #f1f5f9;font-size:14px}tr:hover td{background:#f8fafc}td.n a{color:#0f172a;text-decoration:none;cursor:pointer}td.n a:hover{color:#2563eb}
td.s,td.t{color:#64748b;white-space:nowrap}td.a{text-align:right;white-space:nowrap}
#drop{border:2px dashed #93c5fd;background:#eff6ff;color:#1d4ed8;border-radius:10px;padding:14px;text-align:center;margin-bottom:12px;display:none}
#drop.on{background:#dbeafe}.up{font-size:13px;color:#475569;margin:4px 0}.up progress{width:200px;vertical-align:middle}
.empty{color:#94a3b8;text-align:center;padding:30px}
</style></head><body>
<header><b>K2 공유폴더</b><span id="who"></span><div class="sp"></div><button id="out" style="display:none">로그아웃</button></header>
<main>
<div id="login" class="card"><h2>로그인</h2><p>팀장님께 받은 공유폴더 아이디(k2_…)와 비밀번호를 넣으세요.</p>
<label>아이디</label><input id="u" autocomplete="username" placeholder="k2_st2"><label>비밀번호</label><input id="p" type="password" autocomplete="current-password">
<div class="msg" id="lm"></div><button class="pri" id="go" style="width:100%">들어가기</button></div>
<div id="app" style="display:none">
<div class="bar"><div class="crumb" id="crumb"></div><span class="badge" id="wb"></span>
<button id="bUp" class="pri">파일 올리기</button><button id="bUpD">폴더 올리기</button><button id="bMk">새 폴더</button><button id="bRe">새로 고침</button>
<input type="file" id="fi" multiple style="display:none"><input type="file" id="fd" webkitdirectory multiple style="display:none"></div>
<div id="drop">여기에 파일이나 폴더를 끌어다 놓으면 이 폴더에 올라갑니다 (여러 개 가능)</div><div id="ups"></div>
<div class="card"><table><thead><tr><th>이름</th><th>크기</th><th>바꾼 때</th><th></th></tr></thead><tbody id="tb"></tbody></table></div>
</div></main>
<script>
var cur='',canW=false;function $(i){return document.getElementById(i)}
function api(m,u,body){return fetch(u,{method:m,headers:{'X-K2':'1','Content-Type':'application/json'},body:body,credentials:'same-origin'}).then(function(r){return r.json()})}
function enc(s){return encodeURIComponent(s)}function esc(s){return String(s).replace(/[&<>"']/g,function(c){return'&#'+c.charCodeAt(0)+';'})}
function sz(n){if(n==null)return'';if(n<1024)return n+' B';if(n<1048576)return(n/1024).toFixed(1)+' KB';if(n<1073741824)return(n/1048576).toFixed(1)+' MB';return(n/1073741824).toFixed(2)+' GB'}
function showLogin(m){$('login').style.display='';$('app').style.display='none';$('out').style.display='none';$('who').textContent='';$('lm').textContent=m||'';$('u').focus()}
function login(){$('lm').textContent='확인 중…';api('POST','/api/login',JSON.stringify({u:$('u').value,p:$('p').value})).then(function(r){$('p').value='';if(!r.ok){$('lm').textContent=r.err;return}start(r.user)})}
function start(u){$('login').style.display='none';$('app').style.display='';$('out').style.display='';$('who').textContent=u+' 로 들어옴';go(location.hash.slice(1)?decodeURIComponent(location.hash.slice(1)):'')}
function go(p){api('GET','/api/list?p='+enc(p)).then(function(r){if(!r.ok){if(r.err=='login')return showLogin();alert(r.err);if(p)go('');return}
cur=r.p;canW=r.w;location.hash=enc(cur);var segs=cur?cur.split('/'):[];var h='<a data-p="">K2-Shared</a>',acc='';
segs.forEach(function(s){acc=acc?acc+'/'+s:s;h+=' / <a data-p="'+esc(acc)+'">'+esc(s)+'</a>'});$('crumb').innerHTML=h;
$('wb').textContent=canW?'올리기·고치기 가능':'보기만';$('wb').className='badge'+(canW?' w':'');['bUp','bUpD','bMk'].forEach(function(b){$(b).style.display=canW?'':'none'});$('drop').style.display=canW?'block':'none';
var rows='';if(cur)rows+='<tr><td class="n" colspan="4"><a data-p="'+esc(segs.slice(0,-1).join('/'))+'">↑ 위 폴더로</a></td></tr>';
r.items.forEach(function(it){var fp=cur?cur+'/'+it.n:it.n;var act=canW&&cur?'<button class="lnk" data-r="'+esc(fp)+'">이름 바꾸기</button><button class="lnk del" data-x="'+esc(fp)+'" data-d="'+(it.d?1:0)+'">지우기</button>':'';
rows+='<tr><td class="n">'+(it.d?'<a data-p="'+esc(fp)+'">📁 '+esc(it.n)+'</a>':'<a href="/dl?p='+enc(fp)+'">📄 '+esc(it.n)+'</a>')+'</td><td class="s">'+(it.d?'':sz(it.s))+'</td><td class="t">'+it.t+'</td><td class="a">'+act+'</td></tr>'});
if(!r.items.length)rows+='<tr><td colspan="4" class="empty">비어 있습니다</td></tr>';$('tb').innerHTML=rows})}
document.addEventListener('click',function(e){var t=e.target.closest('[data-p],[data-r],[data-x]');if(!t)return;
if(t.hasAttribute('data-p')){e.preventDefault();go(t.getAttribute('data-p'))}
else if(t.hasAttribute('data-r')){var p=t.getAttribute('data-r'),old=p.split('/').pop(),n=prompt('새 이름',old);if(!n||n==old)return;api('POST','/api/rename?p='+enc(p)+'&to='+enc(n)).then(function(r){if(!r.ok)alert(r.err);go(cur)})}
else if(t.hasAttribute('data-x')){var p=t.getAttribute('data-x');if(!confirm((t.getAttribute('data-d')=='1'?'폴더와 그 안의 모든 파일':'이 파일')+'을 지웁니다. 되돌릴 수 없습니다.\n\n'+p))return;api('POST','/api/delete?p='+enc(p)).then(function(r){if(!r.ok)alert(r.err);go(cur)})}});
function upload(items){var list=items.slice(),dir=cur,total=list.length,done=0,fail=0,owAll=null;if(!total)return;
var st=document.createElement('div');st.className='up';$('ups').appendChild(st);
function upd(){st.textContent='올리는 중 '+done+' / '+total+(fail?'  (실패 '+fail+')':'')}upd();
(function next(){var it=list.shift();if(!it){st.textContent='끝: '+(done-fail)+'개 올림'+(fail?', '+fail+'개 실패 (아래 빨간 줄)':'');setTimeout(function(){st.remove()},6000);go(cur);return}
send(it.f,it.p,dir,owAll?'1':'0',function(r){if(r=='exists'){if(owAll===null)owAll=confirm('이미 있는 파일이 있습니다: '+it.p+'\n\n[확인] 이번에 올리는 것 중 같은 이름은 모두 덮어쓰기\n[취소] 같은 이름은 건너뛰기');
if(owAll){list.unshift(it);next();return}done++;upd();next();return}done++;if(!r)fail++;upd();next()})})()}
function send(f,path,dir,ow,cb){var row=document.createElement('div');row.className='up';row.innerHTML=esc(path)+' <progress max="100" value="0"></progress> <span></span>';$('ups').appendChild(row);
var x=new XMLHttpRequest();x.open('PUT','/api/upload?p='+enc(dir)+'&name='+enc(path)+'&ow='+ow);x.setRequestHeader('X-K2','1');
x.upload.onprogress=function(e){if(e.lengthComputable)row.querySelector('progress').value=e.loaded*100/e.total};
x.onload=function(){var r={};try{r=JSON.parse(x.responseText)}catch(e){}
if(r.ok){row.remove();cb(true)}else if(r.err=='exists'){row.remove();cb('exists')}
else{row.style.color='#dc2626';row.querySelector('span').textContent='실패: '+(r.err||x.status);cb(false)}};
x.onerror=function(){row.style.color='#dc2626';row.querySelector('span').textContent='실패: 연결 끊김';cb(false)};x.send(f)}
function fromInput(fl){var a=[];for(var i=0;i<fl.length;i++){a.push({f:fl[i],p:fl[i].webkitRelativePath||fl[i].name})}return a}
function readEntry(en,pre,out){return new Promise(function(res){if(en.isFile){en.file(function(f){out.push({f:f,p:pre+f.name});res()},function(){res()})}
else if(en.isDirectory){var rd=en.createReader(),all=[];(function more(){rd.readEntries(function(es){if(!es.length){Promise.all(all.map(function(e){return readEntry(e,pre+en.name+'/',out)})).then(res);return}all=all.concat(Array.prototype.slice.call(es));more()},function(){res()})})()}else res()})}
function fromDrop(dt){var out=[],ps=[];if(dt.items&&dt.items.length&&dt.items[0].webkitGetAsEntry){for(var i=0;i<dt.items.length;i++){var en=dt.items[i].webkitGetAsEntry();if(en)ps.push(readEntry(en,'',out))}return Promise.all(ps).then(function(){return out})}
return Promise.resolve(fromInput(dt.files))}$('go').onclick=login;$('p').onkeydown=function(e){if(e.key=='Enter')login()};$('u').onkeydown=function(e){if(e.key=='Enter')$('p').focus()};
$('out').onclick=function(){api('POST','/api/logout').then(function(){showLogin()})};$('bRe').onclick=function(){go(cur)};
$('bUp').onclick=function(){$('fi').click()};$('fi').onchange=function(){upload(fromInput(this.files));this.value=''};$('bUpD').onclick=function(){$('fd').click()};$('fd').onchange=function(){upload(fromInput(this.files));this.value=''};
$('bMk').onclick=function(){var n=prompt('새 폴더 이름');if(!n)return;api('POST','/api/mkdir?p='+enc(cur)+'&name='+enc(n)).then(function(r){if(!r.ok)alert(r.err);go(cur)})};
var dz=$('drop');['dragenter','dragover'].forEach(function(ev){document.addEventListener(ev,function(e){e.preventDefault();if(canW)dz.classList.add('on')})});
['dragleave','drop'].forEach(function(ev){document.addEventListener(ev,function(e){e.preventDefault();dz.classList.remove('on')})});
document.addEventListener('drop',function(e){if(canW&&e.dataTransfer&&e.dataTransfer.items.length)fromDrop(e.dataTransfer).then(upload)});
api('GET','/api/me').then(function(r){if(r.ok)start(r.user);else showLogin()});
</script></body></html>
'@

$teamSid = (New-Object Security.Principal.NTAccount($Group)).Translate([Security.Principal.SecurityIdentifier]).Value
$srv = New-Object K2Web.Server($Port, $Root, $LogPath, $html, $teamSid)
try { $srv.Start() } catch {
  $m = "웹 공유 서버를 켜지 못했습니다: $($_.Exception.Message)`n(포트 $Port 를 다른 프로그램이 쓰고 있을 수 있습니다)"
  if ($NoTray) { Write-Error $m } else { [void][Windows.Forms.MessageBox]::Show($m, 'K2 웹 공유') }; $mtx.ReleaseMutex(); return
}

if ($NoTray) {
  "K2 웹 공유 서버 켜짐: http://localhost:$Port/"
  $end = if ($RunSeconds -gt 0) { (Get-Date).AddSeconds($RunSeconds) } else { [DateTime]::MaxValue }
  while ((Get-Date) -lt $end) { Start-Sleep -Milliseconds 500 }
  $srv.Stop(); $mtx.ReleaseMutex(); return
}

$ip = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -like '192.168.*' } | Select-Object -ExpandProperty IPAddress)[0]
$url = "http://$(if ($ip) { $ip } else { 'localhost' }):$Port/"
$ni = New-Object Windows.Forms.NotifyIcon
$ni.Icon = [Drawing.SystemIcons]::Shield; $ni.Text = "K2 웹 공유 켜짐 ($Port)"; $ni.Visible = $true
$cm = New-Object Windows.Forms.ContextMenuStrip
[void]$cm.Items.Add("주소: $url", $null, { [Windows.Forms.Clipboard]::SetText($url); $ni.ShowBalloonTip(2000, 'K2 웹 공유', "주소를 복사했습니다: $url", 'Info') })
[void]$cm.Items.Add('브라우저로 열기', $null, { Start-Process "http://localhost:$Port/" })
[void]$cm.Items.Add('지금 들어온 사람', $null, { $u = $srv.Users; [void][Windows.Forms.MessageBox]::Show($(if ($u.Count) { $u -join "`n" } else { '지금 로그인한 사람이 없습니다.' }), 'K2 웹 공유') })
[void]$cm.Items.Add('접속 기록 열기', $null, { if (Test-Path -LiteralPath $LogPath) { Start-Process notepad.exe $LogPath } })
[void]$cm.Items.Add('업데이트 확인', $null, {
  try {
    $v = Update-Self $true
    if (-not $v) { [void][Windows.Forms.MessageBox]::Show('최신 버전입니다.', 'K2 웹 공유'); return }
    if ([Windows.Forms.MessageBox]::Show("새 버전($v)을 받았습니다. 지금 다시 켤까요? (올리는 중인 파일이 있으면 끊깁니다)", 'K2 웹 공유', 'YesNo') -ne 'Yes') { return }
    $srv.Stop(); $ni.Visible = $false; $mtx.ReleaseMutex(); Start-Process powershell.exe -ArgumentList ($RelaunchArgs + ' -NoUpdate') -WindowStyle Hidden | Out-Null; [Windows.Forms.Application]::Exit()
  } catch { [void][Windows.Forms.MessageBox]::Show("업데이트 확인 실패: $($_.Exception.Message)", 'K2 웹 공유') }
})
[void]$cm.Items.Add('-')
[void]$cm.Items.Add('웹 공유 끄기', $null, { if ([Windows.Forms.MessageBox]::Show('웹 공유를 끄면 팀원이 접속할 수 없습니다. 끌까요?', 'K2 웹 공유', 'YesNo') -eq 'Yes') { $srv.Stop(); $ni.Visible = $false; [Windows.Forms.Application]::Exit() } })
$ni.ContextMenuStrip = $cm
$ni.add_DoubleClick({ Start-Process "http://localhost:$Port/" })
$ni.ShowBalloonTip(3000, 'K2 웹 공유 켜짐', "팀원은 브라우저로 $url", 'Info')
[Windows.Forms.Application]::Run()
$ni.Dispose(); try { $mtx.ReleaseMutex() } catch { }
