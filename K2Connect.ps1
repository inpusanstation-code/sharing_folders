<#
  K2 공유폴더 연결 (팀원 PC용)
  - 아이디를 고르고 비밀번호만 넣으면 공유폴더에 연결하고 탐색기로 엽니다.
  - '이 PC에 기억'을 켜면 Windows 자격 증명에 저장해서 다음부터는 바로 열립니다.
  - 비밀번호는 Windows 자격 증명 관리자에만 저장되고, 파일·로그에는 남기지 않습니다.
  - 관리자 권한 필요 없음. 공유 PC 주소는 옆의 '연결_설정.txt' 에서 읽습니다.
#>
param([string]$Snapshot)   # 시험용: 화면을 PNG 로 저장하고 닫음

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

# ── 설정 (연결_설정.txt: '이름 = 값') ──
$Conf = @{ '서버' = ''; 'IP' = ''; '공유' = 'K2-Shared'; '웹포트' = '8090' }
$cf = Join-Path $ScriptDir '연결_설정.txt'
if (Test-Path -LiteralPath $cf) {
  foreach ($ln in (Get-Content -LiteralPath $cf -Encoding UTF8)) { if ($ln -match '^\s*([^#=]+?)\s*=\s*(.*?)\s*$') { $Conf[$matches[1]] = $matches[2] } }
}
$Accounts = [ordered]@{
  'k2_read'   = '팀 전체 보기만'
  'k2_plc'    = '01_PLC 고치기'
  'k2_main'   = '02_Python_MAIN 고치기'
  'k2_hmi'    = '03_HMI 고치기'
  'k2_st1'    = '04_ST1_Robot 고치기'
  'k2_st2'    = '05_ST2 고치기'
  'k2_st3'    = '06_ST3_Gateway 고치기'
  'k2_vision' = '07_Vision 고치기'
}

# ── Windows 네트워크 연결·자격 증명 (비밀번호가 다른 프로그램 명령줄에 드러나지 않게 직접 호출) ──
Add-Type -Namespace K2C -Name Net -MemberDefinition @'
[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
public class NETRESOURCE { public int dwScope = 0; public int dwType = 1; public int dwDisplayType = 0; public int dwUsage = 0;
  public string lpLocalName; public string lpRemoteName; public string lpComment; public string lpProvider; }
[DllImport("mpr.dll", CharSet = CharSet.Unicode)] public static extern int WNetAddConnection2(NETRESOURCE nr, string password, string user, int flags);
[DllImport("mpr.dll", CharSet = CharSet.Unicode)] public static extern int WNetCancelConnection2(string name, int flags, bool force);
[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
public struct CREDENTIAL { public int Flags; public int Type; public string TargetName; public string Comment; public long LastWritten;
  public int CredentialBlobSize; public IntPtr CredentialBlob; public int Persist; public int AttributeCount; public IntPtr Attributes; public string TargetAlias; public string UserName; }
[DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern bool CredWrite(ref CREDENTIAL c, int flags);
[DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern bool CredDelete(string target, int type, int flags);
public static bool SaveCred(string target, string user, string pw) {
  byte[] b = System.Text.Encoding.Unicode.GetBytes(pw);
  CREDENTIAL c = new CREDENTIAL(); c.Type = 2; c.TargetName = target; c.UserName = user; c.Persist = 2; c.CredentialBlobSize = b.Length;
  c.CredentialBlob = Marshal.AllocCoTaskMem(b.Length); Marshal.Copy(b, 0, c.CredentialBlob, b.Length);
  try { return CredWrite(ref c, 0); } finally { for (int i = 0; i < b.Length; i++) b[i] = 0; Marshal.Copy(b, 0, c.CredentialBlob, b.Length); Marshal.FreeCoTaskMem(c.CredentialBlob); }
}
'@

function Test-Port([string]$h, [int]$ms = 1500, [int]$port = 445) {
  try { $c = New-Object Net.Sockets.TcpClient; $t = $c.ConnectAsync($h, $port); $ok = $t.Wait($ms) -and $c.Connected; $c.Close(); return $ok } catch { return $false }
}
function Get-Addrs { @(@($Conf['서버'], $Conf['IP']) | Where-Object { $_ } | Select-Object -Unique) }
function Get-FreeDrive { foreach ($l in 'K', 'L', 'M', 'N', 'O', 'P', 'Q', 'R', 'S', 'T') { if (-not (Test-Path "${l}:\")) { return "${l}:" } }; return $null }
function Get-MyIPs { @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } | ForEach-Object { $_.IPAddress }) -join ', ' }
function Get-ErrText([int]$e, [string]$acc) {
  switch ($e) {
    { $_ -in 86, 1326 } { return "아이디 또는 비밀번호가 틀립니다. 비밀번호를 다시 확인하세요 (대소문자·끝의 ! 포함). 팀장님이 비밀번호를 새로 만들었다면 새 것을 받아야 합니다." }
    1219 { return "이 PC가 공유 PC에 다른 아이디로 이미 붙어 있습니다. [연결 끊기]를 누르고 다시 하거나, 그래도 안 되면 로그아웃했다가 다시 하세요." }
    { $_ -in 53, 67, 1203, 1231, 1232 } { return "공유 PC를 찾지 못했습니다. 그 PC가 켜져 있는지, 같은 네트워크인지 확인하세요. 이 PC 주소($(Get-MyIPs))가 공유 PC의 '접속 허용 PC'에 없으면 팀장님께 추가를 부탁하세요." }
    5 { return "이 아이디는 공유폴더에 들어갈 권한이 없습니다. 팀장님께 확인하세요." }
    1909 { return "비밀번호를 여러 번 틀려 계정이 잠겼습니다. 잠시 뒤 다시 하거나 팀장님께 풀어 달라고 하세요." }
    1331 { return "이 아이디는 꺼져 있습니다(사용 안 함). 팀장님께 확인하세요." }
    { $_ -in 1907, 1330 } { return "비밀번호를 바꿔야 하는 상태입니다. 팀장님께 확인하세요." }
    2202 { return "아이디 형식이 잘못됐습니다." }
    default { return "연결하지 못했습니다 (Windows 오류 ${e}: $((New-Object ComponentModel.Win32Exception $e).Message))" }
  }
}
function Disconnect-All {
  foreach ($a in (Get-Addrs)) {
    foreach ($m in @(Get-SmbMapping -ErrorAction SilentlyContinue | Where-Object { $_.RemotePath -like "\\$a\*" })) { [void][K2C.Net]::WNetCancelConnection2($(if ($m.LocalPath) { $m.LocalPath } else { $m.RemotePath }), 1, $true) }
    [void][K2C.Net]::WNetCancelConnection2("\\$a\$($Conf['공유'])", 1, $true)
    [void][K2C.Net]::WNetCancelConnection2("\\$a\IPC`$", 0, $true)
  }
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
$PrefKey = 'HKCU:\Software\K2-Shared-Connect'
function Get-WebUrl([string]$h) { return "http://$($h):$([int]$Conf['웹포트'])/" }

# ═════════════════════════ 화면 ═════════════════════════
try { Add-Type -Namespace K2C -Name Dpi -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();'; [void][K2C.Dpi]::SetProcessDPIAware() } catch { }
[Windows.Forms.Application]::EnableVisualStyles()
$F = 'Malgun Gothic'
$cTxt = [Drawing.Color]::FromArgb(17, 24, 39); $cSub = [Drawing.Color]::FromArgb(100, 116, 139); $cAcc = [Drawing.Color]::FromArgb(37, 99, 235)
$cOk = [Drawing.Color]::FromArgb(21, 128, 61); $cBad = [Drawing.Color]::FromArgb(185, 28, 28); $cLine = [Drawing.Color]::FromArgb(226, 232, 240)
$fBase = New-Object Drawing.Font($F, 10); $fBold = New-Object Drawing.Font($F, 10, [Drawing.FontStyle]::Bold); $fSmall = New-Object Drawing.Font($F, 8.75)

$form = New-Object Windows.Forms.Form
$form.Text = 'K2 공유폴더 연결'; $form.AutoScaleMode = 'Dpi'; $form.AutoScaleDimensions = New-Object Drawing.SizeF(96, 96)
$form.ClientSize = New-Object Drawing.Size(560, 660); $form.FormBorderStyle = 'FixedSingle'; $form.MaximizeBox = $false; $form.StartPosition = 'CenterScreen'
$form.BackColor = [Drawing.Color]::FromArgb(248, 250, 252); $form.Font = $fBase

$hdr = New-Object Windows.Forms.Panel; $hdr.Dock = 'Top'; $hdr.Height = 84; $hdr.BackColor = [Drawing.Color]::FromArgb(17, 24, 39)
$h1 = New-Object Windows.Forms.Label; $h1.Text = 'K2 공유폴더 연결'; $h1.Font = New-Object Drawing.Font($F, 15, [Drawing.FontStyle]::Bold); $h1.ForeColor = [Drawing.Color]::White; $h1.AutoSize = $true; $h1.Location = New-Object Drawing.Point(28, 16)
$h2 = New-Object Windows.Forms.Label; $h2.Text = '웹으로 열기(추천) 또는 드라이브로 연결 중에 골라 씁니다.'; $h2.Font = $fSmall; $h2.ForeColor = [Drawing.Color]::FromArgb(156, 163, 175); $h2.AutoSize = $true; $h2.Location = New-Object Drawing.Point(30, 52)
$hdr.Controls.AddRange(@($h1, $h2))

$card = New-Object Windows.Forms.Panel; $card.BackColor = [Drawing.Color]::White; $card.Location = New-Object Drawing.Point(20, 100); $card.Size = New-Object Drawing.Size(520, 540)
function L($t, $x, $y, $font = $fBase, $col = $cSub) { $l = New-Object Windows.Forms.Label; $l.Text = $t; $l.Font = $font; $l.ForeColor = $col; $l.AutoSize = $true; $l.Location = New-Object Drawing.Point($x, $y); $card.Controls.Add($l); return $l }

[void](L '공유 PC' 24 24)
$tbSrv = New-Object Windows.Forms.TextBox; $tbSrv.Location = New-Object Drawing.Point(120, 21); $tbSrv.Width = 250; $tbSrv.ReadOnly = $true; $tbSrv.BackColor = [Drawing.Color]::FromArgb(248, 250, 252)
$tbSrv.Text = "\\$(@(Get-Addrs)[0])\$($Conf['공유'])"; $card.Controls.Add($tbSrv)
$lSrv = L '확인 중…' 384 24 $fSmall

[void](L '아이디' 24 70)
$cbAcc = New-Object Windows.Forms.ComboBox; $cbAcc.DropDownStyle = 'DropDownList'; $cbAcc.Location = New-Object Drawing.Point(120, 66); $cbAcc.Width = 376; $cbAcc.Font = $fBase
foreach ($k in $Accounts.Keys) { [void]$cbAcc.Items.Add(('{0}   ·   {1}' -f $k, $Accounts[$k])) }
$cbAcc.SelectedIndex = 0; $card.Controls.Add($cbAcc)
[void](L '내가 고칠 폴더의 아이디 (다른 폴더도 볼 수 있음). 보기만 하면 k2_read.' 120 96 $fSmall)

[void](L '비밀번호' 24 136)
$tbPw = New-Object Windows.Forms.TextBox; $tbPw.Location = New-Object Drawing.Point(120, 132); $tbPw.Width = 290; $tbPw.UseSystemPasswordChar = $true; $card.Controls.Add($tbPw)
$chkShow = New-Object Windows.Forms.CheckBox; $chkShow.Text = '보기'; $chkShow.AutoSize = $true; $chkShow.Location = New-Object Drawing.Point(422, 134); $card.Controls.Add($chkShow)
$chkShow.Add_CheckedChanged({ $tbPw.UseSystemPasswordChar = -not $chkShow.Checked })
[void](L '팀장님께 받은 비밀번호. 붙여 넣기(Ctrl+V) 됩니다.' 120 160 $fSmall)

$sep = New-Object Windows.Forms.Panel; $sep.BackColor = $cLine; $sep.Location = New-Object Drawing.Point(24, 192); $sep.Size = New-Object Drawing.Size(472, 1); $card.Controls.Add($sep)
$chkSave = New-Object Windows.Forms.CheckBox; $chkSave.Text = '이 PC에 기억 (다음부터 비밀번호 없이 바로 열림)'; $chkSave.Checked = $true; $chkSave.AutoSize = $true; $chkSave.Location = New-Object Drawing.Point(24, 206)
$chkDrv = New-Object Windows.Forms.CheckBox; $chkDrv.Text = "드라이브로 붙이기 (내 PC에 $(Get-FreeDrive) 드라이브로 보임)"; $chkDrv.Checked = $true; $chkDrv.AutoSize = $true; $chkDrv.Location = New-Object Drawing.Point(24, 234)
$chkLnk = New-Object Windows.Forms.CheckBox; $chkLnk.Text = '바탕화면에 바로가기 만들기'; $chkLnk.Checked = $true; $chkLnk.AutoSize = $true; $chkLnk.Location = New-Object Drawing.Point(24, 262)
$card.Controls.AddRange(@($chkSave, $chkDrv, $chkLnk))

function New-Btn($t, [bool]$pri, $x, $y, $w) {
  $b = New-Object Windows.Forms.Button; $b.Text = $t; $b.FlatStyle = 'Flat'; $b.Font = $fBold; $b.Location = New-Object Drawing.Point($x, $y); $b.Size = New-Object Drawing.Size($w, 42); $b.Cursor = 'Hand'
  if ($pri) { $b.BackColor = $cAcc; $b.ForeColor = [Drawing.Color]::White; $b.FlatAppearance.BorderSize = 0 } else { $b.BackColor = [Drawing.Color]::White; $b.ForeColor = $cTxt; $b.FlatAppearance.BorderColor = $cLine }
  $card.Controls.Add($b); return $b
}
$btnGo = New-Btn '연결하고 열기' $true 24 304 300
$btnOff = New-Btn '연결 끊기' $false 334 304 162

$box = New-Object Windows.Forms.Panel; $box.Location = New-Object Drawing.Point(24, 362); $box.Size = New-Object Drawing.Size(472, 108); $box.BackColor = [Drawing.Color]::FromArgb(241, 245, 249)
$lMsg = New-Object Windows.Forms.Label; $lMsg.Location = New-Object Drawing.Point(12, 10); $lMsg.Size = New-Object Drawing.Size(448, 90); $lMsg.Font = $fBase; $lMsg.ForeColor = $cTxt
$box.Controls.Add($lMsg); $card.Controls.Add($box)
foreach ($c in @($card.Controls)) { $c.Top += 50 }
[void](L '방식' 24 22)
$rbWeb = New-Object Windows.Forms.RadioButton; $rbWeb.Text = '웹으로 열기 (추천)'; $rbWeb.AutoSize = $true; $rbWeb.Location = New-Object Drawing.Point(120, 20); $rbWeb.Font = $fBold
$rbSmb = New-Object Windows.Forms.RadioButton; $rbSmb.Text = '드라이브로 연결'; $rbSmb.AutoSize = $true; $rbSmb.Location = New-Object Drawing.Point(300, 20)
$card.Controls.AddRange(@($rbWeb, $rbSmb))
$sep0 = New-Object Windows.Forms.Panel; $sep0.BackColor = $cLine; $sep0.Location = New-Object Drawing.Point(24, 56); $sep0.Size = New-Object Drawing.Size(472, 1); $card.Controls.Add($sep0)
$Tip = New-Object Windows.Forms.ToolTip
$Tip.SetToolTip($rbWeb, '브라우저로 들어가 k2 아이디로 로그인. 같은 이미지로 복제한 실습실 PC끼리도 됩니다.')
$Tip.SetToolTip($rbSmb, '탐색기 드라이브(K:)로 붙입니다. 공유 PC와 다른 이미지로 설치된 PC(개인 노트북 등)에서만 됩니다.')
$lnkUpd = New-Object Windows.Forms.LinkLabel; $lnkUpd.AutoSize = $true; $lnkUpd.Font = $fSmall; $lnkUpd.Visible = $false; $lnkUpd.BackColor = [Drawing.Color]::FromArgb(17, 24, 39)
$lnkUpd.LinkColor = [Drawing.Color]::FromArgb(96, 165, 250); $lnkUpd.Location = New-Object Drawing.Point(330, 22); $hdr.Controls.Add($lnkUpd)
function Set-Mode([bool]$web) {
  foreach ($c in @($cbAcc, $tbPw, $chkShow, $chkSave, $chkDrv, $btnOff)) { $c.Enabled = -not $web }
  $btnGo.Text = $(if ($web) { '웹으로 열기' } else { '연결하고 열기' })
  $chkLnk.Text = $(if ($web) { '바탕화면에 바로가기 만들기 (웹 주소)' } else { '바탕화면에 바로가기 만들기' })
  try { if (-not (Test-Path $PrefKey)) { New-Item -Path $PrefKey -Force | Out-Null }; Set-ItemProperty -Path $PrefKey -Name Mode -Value $(if ($web) { 'web' } else { 'smb' }) } catch { }
  Update-Live
}
function Update-Live {
  if (-not (Get-Addrs).Count) { return }
  if ($rbWeb.Checked) {
    $script:WebLive = @(Get-Addrs | Where-Object { Test-Port $_ 1500 ([int]$Conf['웹포트']) })
    $tbSrv.Text = (Get-WebUrl $(if ($script:WebLive.Count) { $script:WebLive[0] } else { @(Get-Addrs)[-1] }))
    if ($script:WebLive.Count) { $lSrv.Text = '● 웹 공유 켜짐'; $lSrv.ForeColor = $cOk; Set-Msg "[웹으로 열기]를 누르면 브라우저가 열립니다. 거기서 k2 아이디와 비밀번호로 로그인하세요.`n(로그인은 브라우저가 기억할 수 있습니다)" $cSub }
    else { $lSrv.Text = '○ 웹 공유 꺼짐'; $lSrv.ForeColor = $cBad; Set-Msg "팀장 PC의 웹 공유가 꺼져 있거나 이 PC가 '접속 허용 PC'에 없습니다. 팀장님께 설정 앱 10단계 [웹 공유 켜기]를 부탁하세요. 이 PC 주소: $(Get-MyIPs)" $cBad }
  } else {
    $script:Live = @(Get-Addrs | Where-Object { Test-Port $_ })
    if ($script:Live.Count) { $lSrv.Text = '● 켜져 있음'; $lSrv.ForeColor = $cOk; $tbSrv.Text = "\\$($script:Live[0])\$($Conf['공유'])" } else { $lSrv.Text = '○ 응답 없음'; $lSrv.ForeColor = $cBad; $tbSrv.Text = "\\$(@(Get-Addrs)[0])\$($Conf['공유'])" }
    Update-State
  }
}
$rbWeb.Add_CheckedChanged({ if ($rbWeb.Checked) { Set-Mode $true } })
$rbSmb.Add_CheckedChanged({ if ($rbSmb.Checked) { Set-Mode $false } })
$lnkUpd.Add_LinkClicked({
  try {
    Install-K2Update $script:UpdM $ScriptDir $script:UpdNames | Out-Null
    [void][Windows.Forms.MessageBox]::Show($form, "업데이트했습니다 ($($script:UpdM.version)). 다시 엽니다.", 'K2 공유폴더 연결')
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$(Join-Path $ScriptDir 'K2Connect.ps1')`"" | Out-Null; $form.Close()
  } catch { [void][Windows.Forms.MessageBox]::Show($form, "업데이트하지 못했습니다: $($_.Exception.Message)", 'K2 공유폴더 연결') }
})
$form.Controls.AddRange(@($card, $hdr))
$form.AcceptButton = $btnGo

function Set-Msg($t, $col) { $lMsg.Text = $t; $lMsg.ForeColor = $col; [Windows.Forms.Application]::DoEvents() }
function Update-State {
  $con = @(Get-SmbConnection -ErrorAction SilentlyContinue | Where-Object { (Get-Addrs) -contains $_.ServerName -and $_.ShareName -eq $Conf['공유'] })
  $map = @(Get-SmbMapping -ErrorAction SilentlyContinue | Where-Object { $r = $_.RemotePath; @(Get-Addrs | Where-Object { $r -like "\\$_\*" }).Count })
  if ($con.Count) {
    $who = ($con[0].UserName -split '\\')[-1]
    $i = [Math]::Max(0, @($Accounts.Keys).IndexOf($who)); if ($Accounts.Contains($who)) { $cbAcc.SelectedIndex = $i }
    Set-Msg ("● 지금 '$who' 로 연결돼 있습니다" + $(if ($map.Count -and $map[0].LocalPath) { " ($($map[0].LocalPath) 드라이브)" } else { '' }) + ".`n다른 아이디로 바꾸려면 아이디를 고르고 비밀번호를 넣은 뒤 [연결하고 열기].") $cOk
  } else { Set-Msg "아직 연결 안 됨. 아이디를 고르고 비밀번호를 넣은 뒤 [연결하고 열기]를 누르세요." $cSub }
}

$form.Add_Shown({
  if (-not (Get-Addrs).Count) { $lSrv.Text = '설정 없음'; $lSrv.ForeColor = $cBad; Set-Msg "연결_설정.txt 가 없거나 공유 PC 이름이 비어 있습니다. 팀장님께 받은 연결 앱 폴더를 그대로 쓰세요." $cBad; $btnGo.Enabled = $false; return }
  $mode = 'web'; try { $mode = (Get-ItemProperty -Path $PrefKey -Name Mode -ErrorAction Stop).Mode } catch { }
  if ($mode -eq 'smb') { $rbSmb.Checked = $true } else { $rbWeb.Checked = $true }
  if ($rbSmb.Checked) { $tbPw.Focus() } else { $btnGo.Focus() }
  if (-not $Snapshot) { try { $m = Get-K2Manifest; $n = @(Get-K2Pending $m $ScriptDir @('K2Connect.ps1', '공유폴더_연결.bat')); if ($n.Count) { $script:UpdM = $m; $script:UpdNames = $n; $lnkUpd.Text = "▲ 새 버전 $($m.version) — 업데이트"; $lnkUpd.Visible = $true } } catch { } }
})

$btnGo.Add_Click({
  if ($rbWeb.Checked) {
    Update-Live
    if (-not $script:WebLive.Count) { return }
    $url = Get-WebUrl $script:WebLive[0]
    if ($chkLnk.Checked) { $lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'K2 공유폴더 (웹).url'; [IO.File]::WriteAllText($lnk, "[InternetShortcut]`r`nURL=$url`r`n", [Text.Encoding]::ASCII) }
    Start-Process $url
    Set-Msg ("● 브라우저로 열었습니다: $url" + $(if ($chkLnk.Checked) { "`n바탕화면 [K2 공유폴더 (웹)] 으로 다음부터 바로 열 수 있습니다." } else { '' })) $cOk; return
  }
  $acc = @($Accounts.Keys)[$cbAcc.SelectedIndex]
  $pw = $tbPw.Text
  if (-not $pw) { Set-Msg '비밀번호를 넣어 주세요.' $cBad; $tbPw.Focus(); return }
  $form.Cursor = 'WaitCursor'; $btnGo.Enabled = $false
  try {
    Set-Msg '공유 PC 찾는 중…' $cSub
    $addrs = @(Get-Addrs | Where-Object { Test-Port $_ })
    if (-not $addrs.Count) { Set-Msg (Get-ErrText 53 $acc) $cBad; return }
    Disconnect-All
    $err = 0; $ok = $null; $drv = $null
    foreach ($a in $addrs) {
      $unc = "\\$a\$($Conf['공유'])"; $user = "$($Conf['서버'])\$acc"; if (-not $Conf['서버']) { $user = "$a\$acc" }
      Set-Msg "$unc 에 $acc 로 연결하는 중…" $cSub
      $nr = New-Object K2C.Net+NETRESOURCE; $nr.lpRemoteName = $unc
      if ($chkDrv.Checked) { $drv = Get-FreeDrive; $nr.lpLocalName = $drv }
      $err = [K2C.Net]::WNetAddConnection2($nr, $pw, $user, $(if ($drv) { 1 } else { 0 }))
      if ($err -eq 85 -and $drv) { $nr.lpLocalName = $null; $drv = $null; $err = [K2C.Net]::WNetAddConnection2($nr, $pw, $user, 0) }   # 드라이브 문자가 이미 쓰이면 드라이브 없이
      if ($err -eq 0) { $ok = $unc; break }
      if ($err -notin 1219, 53, 67, 1203, 1231) { break }   # 비밀번호 틀림 같은 건 다른 주소로 해도 같음
    }
    if (-not $ok) { Set-Msg ("✖ " + (Get-ErrText $err $acc)) $cBad; return }
    if ($chkSave.Checked) { foreach ($a in (Get-Addrs)) { [void][K2C.Net]::SaveCred($a, "$(if ($Conf['서버']) { $Conf['서버'] } else { $a })\$acc", $pw) } }
    if ($chkLnk.Checked) {
      $lnk = Join-Path ([Environment]::GetFolderPath('Desktop')) 'K2 공유폴더.lnk'
      $sh = New-Object -ComObject WScript.Shell; $s = $sh.CreateShortcut($lnk); $s.TargetPath = $(if ($drv) { "$drv\" } else { $ok }); $s.Description = 'K2 팀 공유폴더'; $s.Save()
    }
    $tbPw.Clear()
    Start-Process explorer.exe $(if ($drv) { "$drv\" } else { $ok })
    Set-Msg ("● 연결했습니다: $acc" + $(if ($drv) { "  ($drv 드라이브)" } else { '' }) + "`n" +
      $(if ($chkSave.Checked) { '이 PC에 기억했습니다. 다음부터는 ' + $(if ($chkLnk.Checked) { '바탕화면 [K2 공유폴더]' } else { "탐색기에서 $ok" }) + ' 로 바로 열립니다.' } else { '기억하지 않았습니다. 다시 켜면 비밀번호를 또 넣어야 합니다.' })) $cOk
  } catch { Set-Msg ("✖ 연결하지 못했습니다: " + $_.Exception.Message) $cBad }
  finally { $form.Cursor = 'Default'; $btnGo.Enabled = $true }
})

$btnOff.Add_Click({
  Disconnect-All
  foreach ($a in (Get-Addrs)) { [void][K2C.Net]::CredDelete($a, 2, 0) }
  Set-Msg '연결을 끊고, 이 PC에 기억한 비밀번호도 지웠습니다. 다른 아이디로 다시 연결할 수 있습니다.' $cSub
})

if ($Snapshot) {
  $form.Add_Shown({
    [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 300
    $b = New-Object Drawing.Bitmap($form.Width, $form.Height); $form.DrawToBitmap($b, (New-Object Drawing.Rectangle(0, 0, $form.Width, $form.Height))); $b.Save($Snapshot); $b.Dispose(); $form.Close()
  })
}
[void]$form.ShowDialog()
$tbPw.Clear()
