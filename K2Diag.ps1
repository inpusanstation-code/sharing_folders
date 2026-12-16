<#
  K2 공유폴더 접속 점검 (공유폴더를 만든 PC에서 실행)
  - 아이디와 비밀번호를 한 번 넣으면, 이 PC 안에서 그 아이디로 로그인되는지, 이 PC 자신에게 공유폴더 접속이 되는지,
    인증 관련 설정과 최근 로그인 기록을 모아 바탕화면에 결과 파일로 남깁니다.
  - 아무 설정도 바꾸지 않습니다. 비밀번호는 결과 파일에 남기지 않습니다.
#>
param([switch]$Elevated)
$ErrorActionPreference = 'Continue'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$me = $MyInvocation.MyCommand.Path
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
  try { Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$me`" -Elevated" | Out-Null } catch { [void][Windows.Forms.MessageBox]::Show('관리자 권한이 필요합니다. 다시 실행하고 [예]를 눌러 주세요.', 'K2 접속 점검') }
  return
}

# ── 아이디·비밀번호 받기 ──
$f = New-Object Windows.Forms.Form; $f.Text = 'K2 접속 점검'; $f.ClientSize = New-Object Drawing.Size(440, 250); $f.FormBorderStyle = 'FixedDialog'; $f.StartPosition = 'CenterScreen'
$f.Font = New-Object Drawing.Font('Malgun Gothic', 10); $f.BackColor = [Drawing.Color]::White; $f.TopMost = $true
$l0 = New-Object Windows.Forms.Label; $l0.Text = "팀원이 접속할 때 쓰는 아이디와 비밀번호를 넣으세요.`n이 PC에서 그대로 로그인해 보고 결과를 파일로 남깁니다 (비밀번호는 남기지 않음)."; $l0.Location = New-Object Drawing.Point(20, 16); $l0.Size = New-Object Drawing.Size(410, 48)
$l1 = New-Object Windows.Forms.Label; $l1.Text = '아이디'; $l1.Location = New-Object Drawing.Point(20, 80); $l1.AutoSize = $true
$cb = New-Object Windows.Forms.ComboBox; $cb.Location = New-Object Drawing.Point(110, 76); $cb.Width = 200
foreach ($u in @(Get-LocalUser | Where-Object { $_.Name -like 'k2_*' } | Sort-Object Name)) { [void]$cb.Items.Add($u.Name) }
$cb.Text = $(if ($cb.Items.Contains('k2_st2')) { 'k2_st2' } elseif ($cb.Items.Count) { $cb.Items[0] } else { 'k2_st2' })
$l2 = New-Object Windows.Forms.Label; $l2.Text = '비밀번호'; $l2.Location = New-Object Drawing.Point(20, 122); $l2.AutoSize = $true
$tb = New-Object Windows.Forms.TextBox; $tb.Location = New-Object Drawing.Point(110, 118); $tb.Width = 200; $tb.UseSystemPasswordChar = $true
$ck = New-Object Windows.Forms.CheckBox; $ck.Text = '보기'; $ck.Location = New-Object Drawing.Point(322, 120); $ck.AutoSize = $true; $ck.Add_CheckedChanged({ $tb.UseSystemPasswordChar = -not $ck.Checked })
$ok = New-Object Windows.Forms.Button; $ok.Text = '점검 시작'; $ok.Location = New-Object Drawing.Point(110, 176); $ok.Size = New-Object Drawing.Size(140, 38); $ok.BackColor = [Drawing.Color]::FromArgb(37, 99, 235); $ok.ForeColor = [Drawing.Color]::White; $ok.FlatStyle = 'Flat'
$ok.Add_Click({ if ($tb.TextLength) { $f.DialogResult = 'OK'; $f.Close() } })
$f.Controls.AddRange(@($l0, $l1, $cb, $l2, $tb, $ck, $ok)); $f.AcceptButton = $ok
if ($f.ShowDialog() -ne 'OK') { return }
$acc = $cb.Text.Trim(); $pw = $tb.Text; $tb.Clear()

Add-Type -Namespace K2D -Name Api -MemberDefinition @'
[DllImport("advapi32.dll", SetLastError = true, CharSet = CharSet.Unicode)] public static extern bool LogonUser(string u, string d, string p, int type, int prov, out IntPtr tok);
[DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr h);
[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
public class NETRESOURCE { public int dwScope = 0; public int dwType = 1; public int dwDisplayType = 0; public int dwUsage = 0;
  public string lpLocalName; public string lpRemoteName; public string lpComment; public string lpProvider; }
[DllImport("mpr.dll", CharSet = CharSet.Unicode)] public static extern int WNetAddConnection2(NETRESOURCE nr, string password, string user, int flags);
[DllImport("mpr.dll", CharSet = CharSet.Unicode)] public static extern int WNetCancelConnection2(string name, int flags, bool force);
'@

$Lines = New-Object System.Collections.ArrayList
function W($t) { [void]$Lines.Add([string]$t) }
function ErrTxt([int]$e) { if ($e -eq 0) { '성공' } else { "실패 $e ($((New-Object ComponentModel.Win32Exception $e).Message))" } }

W "K2 공유폴더 접속 점검  $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')   (비밀번호는 기록하지 않음)"
W "점검한 아이디: $acc   / 넣은 비밀번호 길이: $($pw.Length)자"
W ''
W '■ 1. 이 PC'
$cs = Get-CimInstance Win32_ComputerSystem
$os = Get-CimInstance Win32_OperatingSystem
W "  NetBIOS 이름: $env:COMPUTERNAME   DNS 이름: $([Net.Dns]::GetHostName())   도메인/작업그룹: $($cs.Domain) (도메인 가입: $($cs.PartOfDomain))"
W "  Windows: $($os.Caption) 빌드 $($os.BuildNumber)"
try { (& dsregcmd /status) | Where-Object { $_ -match 'AzureAdJoined|DomainJoined|WorkplaceJoined|EnterpriseJoined' } | ForEach-Object { W ('  ' + $_.Trim()) } } catch { }
W ''
W "■ 2. 아이디 '$acc'"
$u = Get-LocalUser -Name $acc -ErrorAction SilentlyContinue
if (-not $u) { W '  ✖ 이 PC에 그런 아이디가 없습니다' } else {
  $wu = Get-CimInstance Win32_UserAccount -Filter "LocalAccount=True AND Name='$acc'"
  W "  사용: $($u.Enabled)   잠김: $($wu.Lockout)   비밀번호 필요: $($u.PasswordRequired)   비밀번호 바꾼 때: $($u.PasswordLastSet)   만료: $($u.PasswordExpires)"
  W "  설명: $($u.Description)   SID: $($u.SID)"
  W ("  그룹: " + ((Get-LocalGroup | Where-Object { (Get-LocalGroupMember -Group $_.Name -ErrorAction SilentlyContinue | Where-Object { $_.SID -eq $u.SID }) } | ForEach-Object { $_.Name }) -join ', '))
}
W ''
W '■ 3. 이 PC 안에서 비밀번호 확인'
try { Add-Type -AssemblyName System.DirectoryServices.AccountManagement; $pc = New-Object System.DirectoryServices.AccountManagement.PrincipalContext('Machine'); W "  ValidateCredentials: $($pc.ValidateCredentials($acc, $pw))" } catch { W "  ValidateCredentials 오류: $($_.Exception.Message)" }
foreach ($t in @(@(3, '네트워크 로그인'), @(2, '대화형 로그인'))) {
  $tok = [IntPtr]::Zero; $lr = [K2D.Api]::LogonUser($acc, $env:COMPUTERNAME, $pw, $t[0], 0, [ref]$tok); $e = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
  if ($lr) { [void][K2D.Api]::CloseHandle($tok); W "  LogonUser($($t[1])): 성공" } else { W "  LogonUser($($t[1])): $(ErrTxt $e)" }
}
W ''
W '■ 4. 이 PC 자신에게 공유폴더 접속'
foreach ($h in @('localhost', '127.0.0.1', $env:COMPUTERNAME)) {
  $unc = "\\$h\K2-Shared"
  [void][K2D.Api]::WNetCancelConnection2($unc, 0, $true); [void][K2D.Api]::WNetCancelConnection2("\\$h\IPC`$", 0, $true)
  $nr = New-Object K2D.Api+NETRESOURCE; $nr.lpRemoteName = $unc
  $e = [K2D.Api]::WNetAddConnection2($nr, $pw, "$env:COMPUTERNAME\$acc", 0)
  $ls = ''; if ($e -eq 0) { try { $ls = ' / 폴더 ' + @(Get-ChildItem -LiteralPath $unc -ErrorAction Stop).Count + '개 보임' } catch { $ls = ' / 목록 못 읽음: ' + $_.Exception.Message } }
  W "  $unc  ($env:COMPUTERNAME\$acc): $(ErrTxt $e)$ls"
  [void][K2D.Api]::WNetCancelConnection2($unc, 0, $true)
}
$pw = $null
W ''
W '■ 5. 인증 관련 설정'
$lsa = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -ErrorAction SilentlyContinue
W "  Lsa: LmCompatibilityLevel=$($lsa.LmCompatibilityLevel)  forceguest=$($lsa.forceguest)  LimitBlankPasswordUse=$($lsa.LimitBlankPasswordUse)  RestrictAnonymous=$($lsa.RestrictAnonymous)  DisableDomainCreds=$($lsa.DisableDomainCreds)"
$msv = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa\MSV1_0' -ErrorAction SilentlyContinue
W "  MSV1_0: RestrictReceivingNTLMTraffic=$($msv.RestrictReceivingNTLMTraffic)  RestrictSendingNTLMTraffic=$($msv.RestrictSendingNTLMTraffic)  NtlmMinServerSec=$($msv.NtlmMinServerSec)  AuditReceivingNTLMTraffic=$($msv.AuditReceivingNTLMTraffic)"
$ls2 = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\LanmanServer\Parameters' -ErrorAction SilentlyContinue
W "  LanmanServer: SmbServerNameHardeningLevel=$($ls2.SmbServerNameHardeningLevel)  RequireSecuritySignature=$($ls2.RequireSecuritySignature)"
try { $sc = Get-SmbServerConfiguration; W "  SMB 서버: SMB2=$($sc.EnableSMB2Protocol) 서명필수=$($sc.RequireSecuritySignature) 암호화=$($sc.EncryptData) 비암호화거부=$($sc.RejectUnencryptedAccess) 인증제한지연=$($sc.InvalidAuthenticationDelayTimeInMs)" } catch { }
$tmp = Join-Path $env:TEMP ('k2r_' + (Get-Random) + '.inf'); & secedit /export /cfg $tmp /areas USER_RIGHTS | Out-Null
foreach ($k in 'SeNetworkLogonRight', 'SeDenyNetworkLogonRight') { $v = (Get-Content -LiteralPath $tmp -ErrorAction SilentlyContinue | Where-Object { $_ -like "$k*" }) -join ''; W "  $(if ($v) { $v } else { "$k = (없음)" })" }
Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
& net accounts 2>$null | Where-Object { $_ -match '잠금|lockout|Lockout' } | ForEach-Object { W ('  ' + $_.Trim()) }
W ''
W '■ 6. 공유'
$sh = Get-SmbShare -Name 'K2-Shared' -ErrorAction SilentlyContinue
if ($sh) { W "  K2-Shared → $($sh.Path)  (열거: $($sh.FolderEnumerationMode))"; Get-SmbShareAccess -Name 'K2-Shared' | ForEach-Object { W "    $($_.AccountName)  $($_.AccessControlType) $($_.AccessRight)" } } else { W '  ✖ K2-Shared 공유 없음' }
W ''
W '■ 7. 최근 3시간 로그인 기록 (k2 아이디)'
$since = (Get-Date).AddHours(-3)
foreach ($id in 4625, 4776, 4624) {
  $ev = @(); try { $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = $id; StartTime = $since } -MaxEvents 400 -ErrorAction Stop) } catch { }
  $n = 0
  foreach ($e in $ev) {
    $d = @{}; foreach ($x in ([xml]$e.ToXml()).Event.EventData.Data) { $d[[string]$x.Name] = [string]$x.'#text' }
    $who = $(if ($d['TargetUserName']) { $d['TargetUserName'] } else { '' })
    if ($who -notlike 'k2_*') { continue }
    if ($n -ge 12) { break }; $n++
    switch ($id) {
      4625 { W ("  [실패 4625] {0} {1} status={2} sub={3} 종류={4} 패키지={5}/{6} 프로세스={7} 출발={8} {9}" -f $e.TimeCreated.ToString('HH:mm:ss'), $who, $d['Status'], $d['SubStatus'], $d['LogonType'], $d['AuthenticationPackageName'], $d['LmPackageName'], $d['LogonProcessName'], $d['WorkstationName'], $d['IpAddress']) }
      4776 { W ("  [NTLM 확인 4776] {0} {1} 결과={2} 출발PC={3}" -f $e.TimeCreated.ToString('HH:mm:ss'), $who, $d['Status'], $d['Workstation']) }
      4624 { W ("  [성공 4624] {0} {1} 종류={2} 패키지={3}/{4} 출발={5}" -f $e.TimeCreated.ToString('HH:mm:ss'), $who, $d['LogonType'], $d['AuthenticationPackageName'], $d['LmPackageName'], $d['IpAddress']) }
    }
  }
  if (-not $n) { W "  ($id 기록 없음)" }
}

$out = Join-Path ([Environment]::GetFolderPath('Desktop')) ("K2_접속점검_{0}.txt" -f (Get-Date -Format 'yyyyMMdd_HHmmss'))
$Lines | Set-Content -LiteralPath $out -Encoding UTF8
Start-Process notepad.exe $out
[void][Windows.Forms.MessageBox]::Show("점검을 마쳤습니다. 결과 파일을 바탕화면에 저장했습니다.`n$out`n`n이 파일을 그대로 보내 주세요 (비밀번호는 들어 있지 않습니다).", 'K2 접속 점검')
