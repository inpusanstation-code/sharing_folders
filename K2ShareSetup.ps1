<#
  K2 공유폴더 설정 앱
  - 팀장 PC에서 한 번, 관리자 권한으로 실행한다 (실행.bat).
  - 미리보기_시험.bat 은 관리자 권한 없이 화면과 변경 계획만 보여주고 아무것도 바꾸지 않는다.
  - 비밀번호는 화면에서만 입력받고 파일·로그에 남기지 않는다.
  - Git 저장소·작업 폴더는 전혀 건드리지 않는다.
#>
param(
  [switch]$Preview,        # 미리보기 전용 (아무것도 바꾸지 않음)
  [switch]$PlanOnly,       # 화면 없이 기본값 계획만 출력 (시험용, 아무것도 바꾸지 않음)
  [string]$Snapshot,       # 화면 캡처를 저장할 폴더 (시험용, 아무것도 바꾸지 않음)
  [switch]$Auto,           # 한번에 적용: 기본값으로 화면 없이 적용 (한번에_적용.bat). -Preview 와 같이 주면 계획만 보여 줌
  [switch]$ResetPw,        # K2 계정 비밀번호를 모두 새로 만들어 한 번만 보여 줌 (비밀번호_새로만들기.bat)
  [switch]$BackupAgent     # 백업 도우미: 트레이에 떠서 정한 시각에 백업 (로그인 때 자동 실행, 관리자 권한 필요 없음)
)

$ErrorActionPreference = 'Stop'
trap { try { Add-Type -AssemblyName System.Windows.Forms; [void][System.Windows.Forms.MessageBox]::Show(('오류가 나서 멈췄습니다.' + "`n`n" + $_.Exception.Message + "`n" + $_.InvocationInfo.PositionMessage), 'K2 공유폴더 설정') } catch { }; break }
$AppVersion = '1.0 (2026-12-16)'
$ScriptPath = $MyInvocation.MyCommand.Path

function Test-Admin {
  $p = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
  return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

$IsAdmin = Test-Admin
$script:DryRun = [bool]($Preview -or $PlanOnly -or $Snapshot)

if (-not $IsAdmin -and -not $script:DryRun -and -not $BackupAgent) {
  # 관리자 권한으로 다시 실행
  try {
    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList (@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA') + $(if ($Auto) { @() } else { @('-WindowStyle', 'Hidden') }) + @('-File', "`"$ScriptPath`"") + $(if ($Auto) { @('-Auto') } elseif ($ResetPw) { @('-ResetPw') } else { @() })) | Out-Null
  } catch {
    Add-Type -AssemblyName System.Windows.Forms
    [void][System.Windows.Forms.MessageBox]::Show('관리자 권한이 필요합니다. 실행.bat 을 다시 실행하고 [예]를 눌러 주세요.', 'K2 공유폴더 설정')
  }
  return
}

# ───────────────────────── 고정값 ─────────────────────────
$Root        = 'C:\K2-Shared'
$Restricted  = 'C:\K2-Restricted'
$BackupBase  = 'C:\K2-Backup'
$Folders     = @('00_공통자료', '01_PLC', '02_Python_MAIN', '03_HMI', '04_ST1_Robot', '05_ST2', '06_ST3_Gateway', '07_Vision', '08_공개용소스', '09_설치파일')
$OwnerFolders = @('01_PLC', '02_Python_MAIN', '03_HMI', '04_ST1_Robot', '05_ST2', '06_ST3_Gateway', '07_Vision')
$SharedDefaults = [ordered]@{
  '01_PLC' = 'k2_plc'; '02_Python_MAIN' = 'k2_main'; '03_HMI' = 'k2_hmi'; '04_ST1_Robot' = 'k2_st1'
  '05_ST2' = 'k2_st2'; '06_ST3_Gateway' = 'k2_st3'; '07_Vision' = 'k2_vision'
}
$FolderHint = @{
  '00_공통자료' = '팀 읽기 · 관리자 쓰기'; '08_공개용소스' = '팀 읽기 · 관리자 쓰기'; '09_설치파일' = '팀 읽기 · 관리자 쓰기'
  '05_ST2' = 'ST2 = Dan'
}
$TeamGroup   = 'K2_Team'
$FwRuleName  = 'K2-Shared-SMB-AllowList'
$FwRuleDisp  = 'K2-Shared SMB 445 (허용 IP만)'
$RunName     = 'K2-Shared 백업 도우미'     # 로그인 때 자동 실행 (HKCU Run)
$RunKey      = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$TestFile    = '_K2_자체시험.txt'
$StateDir    = Join-Path $env:ProgramData 'K2-Shared-Setup'
$AgentScript = Join-Path $StateDir 'K2ShareSetup.ps1'      # 백업 도우미가 쓰는 앱 사본 (앱 폴더를 옮겨도 백업은 계속)
$BkConfig    = Join-Path $StateDir 'backup_config.json'    # 백업 위치·시각·마지막 결과 (비밀번호 없음)
$BkLog       = Join-Path $StateDir 'backup.log'
$RecordFile  = Join-Path $Restricted 'K2_공유폴더_구축기록.txt'
# 허용 PC 기본 목록: 앱 옆 'pc_목록.txt' 에서 읽음 (줄마다 "IP | 설명 | 1=기본 체크"). 공개 저장소에는 실제 목록을 올리지 않음.
$KnownPCs = @()
$PcListFile = Join-Path (Split-Path -Parent $ScriptPath) 'pc_목록.txt'
if (Test-Path -LiteralPath $PcListFile) {
  foreach ($ln in (Get-Content -LiteralPath $PcListFile -Encoding UTF8)) {
    $ln = $ln.Trim(); if (-not $ln -or $ln.StartsWith('#')) { continue }
    $f = @($ln.Split('|') | ForEach-Object { $_.Trim() })
    if ($f[0] -match '^\d{1,3}(\.\d{1,3}){3}$') { $KnownPCs += @{ IP = $f[0]; Label = $(if ($f.Count -gt 1) { $f[1] } else { '' }); On = ($f.Count -gt 2 -and $f[2] -eq '1') } }
  }
}

$SidAdmins = New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')
$SidSystem = New-Object Security.Principal.SecurityIdentifier('S-1-5-18')
$SidMe     = [Security.Principal.WindowsIdentity]::GetCurrent().User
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
$lv = Get-K2LocalVersion $PSScriptRoot; if ($lv) { $AppVersion = $lv }
$AdminsName = $SidAdmins.Translate([Security.Principal.NTAccount]).Value
$MeName     = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$CIOI = [System.Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'

$script:Pw = @{}          # 계정 → SecureString (메모리에만)
$script:OutBox = $null
$script:LogFile = $null
$script:RB = $null
$script:RBFile = $null
$script:LastTest = $null

# ───────────────────────── 공통 도우미 ─────────────────────────
function Write-Out([string]$msg) {
  if ($script:OutBox) { $script:OutBox.AppendText($msg + "`r`n"); [System.Windows.Forms.Application]::DoEvents() }
  else { Write-Host $msg }
}
function Write-Log([string]$msg) {
  $line = '[{0}] {1}' -f (Get-Date -Format 'HH:mm:ss'), $msg
  if ($script:LogFile) { Add-Content -LiteralPath $script:LogFile -Value $line -Encoding UTF8 }
  Write-Out $line
}
function Get-PCInfo {
  $os = Get-CimInstance Win32_OperatingSystem
  $ips = @()
  try {
    $ips = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop |
      Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' } |
      ForEach-Object { $_.IPAddress })
  } catch { }
  $disp = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue).DisplayVersion
  [pscustomobject]@{
    Name = $env:COMPUTERNAME
    IPs  = $ips
    OS   = ('{0} {1} (빌드 {2})' -f $os.Caption, $disp, $os.BuildNumber).Replace('Microsoft ', '')
    User = $MeName
  }
}
function Test-AccountName([string]$n) { return ($n -match '^[A-Za-z0-9_.\-]{1,20}$') -and ($n -ne $env:COMPUTERNAME) }
function Test-IP([string]$s) {
  if ($s -notmatch '^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$') { return $false }
  foreach ($i in 1..4) { if ([int]$matches[$i] -gt 255) { return $false } }
  return ($s -ne '0.0.0.0' -and $s -ne '255.255.255.255')
}
function Get-DiskNo([string]$path) {
  try {
    $q = Split-Path -Qualifier $path -ErrorAction Stop
    return (Get-Partition -DriveLetter $q.TrimEnd(':') -ErrorAction Stop).DiskNumber
  } catch { return $null }
}
function Get-DevFolders {
  $list = New-Object System.Collections.ArrayList
  foreach ($u in (Get-ChildItem 'C:\Users' -Directory -ErrorAction SilentlyContinue)) {
    foreach ($p in @("$($u.FullName)\Desktop\K2-Smart-Factory-AGENTS", "$($u.FullName)\OneDrive\Desktop\K2-Smart-Factory-AGENTS", "$($u.FullName)\OneDrive\바탕 화면\K2-Smart-Factory-AGENTS", "$($u.FullName)\.codex")) {
      if (Test-Path -LiteralPath $p) { [void]$list.Add($p) }
    }
  }
  return $list
}
function Test-PathUnder([string]$child, [string]$parent) {
  $c = $child.TrimEnd('\') + '\'; $p = $parent.TrimEnd('\') + '\'
  return $c.StartsWith($p, [StringComparison]::OrdinalIgnoreCase)
}
function Get-Open445Rules {
  $res = @()
  try {
    $pf = Get-NetFirewallPortFilter -Protocol TCP -ErrorAction Stop | Where-Object { $_.LocalPort -contains '445' -or $_.LocalPort -contains '139' }
    $res = @($pf | Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object {
      $_.Enabled -eq 'True' -and $_.Direction -eq 'Inbound' -and $_.Action -eq 'Allow' -and $_.Name -ne $FwRuleName })
  } catch { }
  return $res
}
function Get-Guest { Get-LocalUser -ErrorAction SilentlyContinue | Where-Object { $_.SID.Value -like 'S-1-5-21-*-501' } | Select-Object -First 1 }

# ───────────────────────── 설정 → 계획 ─────────────────────────
function Get-DefaultConfig {
  $w = [ordered]@{}; foreach ($k in $SharedDefaults.Keys) { $w[$k] = $SharedDefaults[$k] }
  [pscustomobject]@{
    Mode = 'shared'; ReadAccount = 'k2_read'; People = @('dan'); Writers = $w
    ShareName = 'K2-Shared'
    IPs = @($KnownPCs | Where-Object { $_.On } | ForEach-Object { $_.IP })
    CloseOther445 = $true; DisableGuest = $true
    BackupOn = $true; BackupDest = $BackupBase; BackupFreq = '매일'; BackupDay = '금'; BackupTime = '16:50'
    AuditOn = $true
  }
}

function New-Plan($cfg) {
  $steps = New-Object System.Collections.ArrayList
  $errs  = New-Object System.Collections.ArrayList
  $warns = New-Object System.Collections.ArrayList
  $notes = New-Object System.Collections.ArrayList
  function Add-Step($kind, $desc, $a) { [void]$steps.Add([pscustomobject]@{ Kind = $kind; Desc = $desc; A = $a }) }

  # 계정 정리
  $readers = @(); $writers = @()
  if ($cfg.Mode -eq 'shared') {
    if (-not (Test-AccountName $cfg.ReadAccount)) { [void]$errs.Add("읽기 계정 이름 '$($cfg.ReadAccount)'이(가) 올바르지 않습니다 (영문·숫자·_ . - 20자 이내).") }
    $readers = @($cfg.ReadAccount)
  } else {
    $readers = @($cfg.People | Where-Object { $_ })
    foreach ($p in $readers) { if (-not (Test-AccountName $p)) { [void]$errs.Add("계정 이름 '$p'이(가) 올바르지 않습니다.") } }
    if ($readers.Count -eq 0) { [void]$errs.Add('사람별 계정을 한 개 이상 적어 주세요.') }
  }
  foreach ($f in $OwnerFolders) {
    $w = [string]$cfg.Writers[$f]
    if ([string]::IsNullOrWhiteSpace($w)) { [void]$warns.Add("$f 쓰기 담당이 비어 있어 관리자만 쓸 수 있습니다."); continue }
    if (-not (Test-AccountName $w)) { [void]$errs.Add("$f 쓰기 계정 '$w'이(가) 올바르지 않습니다.") } else { $writers += $w }
    if ($cfg.Mode -eq 'shared' -and $w -eq $cfg.ReadAccount) { [void]$errs.Add("$f 쓰기 계정이 공용 읽기 계정과 같습니다. 그러면 팀 전체가 씁니다.") }
  }
  $accounts = @($readers + $writers | Where-Object { $_ } | Sort-Object -Unique)

  if (-not ($cfg.ShareName -match '^[A-Za-z0-9_\-]{1,40}$')) { [void]$errs.Add('공유 이름은 영문·숫자·_ - 만 씁니다.') }

  # IP
  $ips = @($cfg.IPs | Where-Object { $_ } | Sort-Object -Unique)
  foreach ($ip in $ips) { if (-not (Test-IP $ip)) { [void]$errs.Add("허용 IP '$ip'이(가) 올바르지 않습니다. 대역(/24 등)은 받지 않고 PC 주소 하나씩만 받습니다.") } }
  if ($ips.Count -eq 0) { [void]$warns.Add('허용 IP가 하나도 없어 다른 PC에서는 아무도 접속하지 못합니다.') }

  # 지금 상태
  $existingShare = $null
  try { $existingShare = Get-SmbShare -Name $cfg.ShareName -ErrorAction SilentlyContinue } catch { }
  if ($existingShare) {
    if ($existingShare.Path -ne $Root) { [void]$errs.Add("같은 이름의 공유 '$($cfg.ShareName)'이(가) 이미 다른 폴더($($existingShare.Path))에 있습니다.") }
    else { [void]$errs.Add("공유 '$($cfg.ShareName)'이(가) 이미 있습니다. 이미 적용한 PC라면 다시 적용할 필요 없습니다 ([자체 시험만]·[비밀번호 새로 만들기]·5단계 백업 관리를 쓰세요). 처음부터 다시 하려면 [되돌리기] 뒤에 적용하세요.") }
  }
  $dev = Get-DevFolders
  try {
    foreach ($s in (Get-SmbShare -ErrorAction Stop | Where-Object { $_.Name -notmatch '\$$' -and $_.Path })) {
      foreach ($d in $dev) { if (Test-PathUnder $d $s.Path) { [void]$warns.Add("기존 공유 '$($s.Name)'($($s.Path))이(가) 개발 폴더 $d 를 포함합니다. 이 앱은 건드리지 않으니 직접 확인하세요.") } }
    }
  } catch { [void]$notes.Add('기존 공유 목록은 관리자 권한으로 실행해야 확인됩니다.') }
  foreach ($d in $dev) { if (Test-PathUnder $d $Root) { [void]$errs.Add("개발 폴더 $d 가 $Root 안에 있습니다.") } }

  # 1) 그룹·계정
  if (Get-LocalGroup -Name $TeamGroup -ErrorAction SilentlyContinue) { Add-Step 'Group' "그룹 $TeamGroup 이미 있음 → 그대로 씀" @{ Name = $TeamGroup } }
  else { Add-Step 'Group' "로컬 그룹 $TeamGroup 만들기 (팀 읽기 권한용)" @{ Name = $TeamGroup } }
  foreach ($acc in $accounts) {
    $role = @()
    if ($readers -contains $acc) { $role += '읽기' }
    $wf = @($OwnerFolders | Where-Object { [string]$cfg.Writers[$_] -eq $acc })
    if ($wf.Count) { $role += ('쓰기: ' + ($wf -join ', ')) }
    $exists = [bool](Get-LocalUser -Name $acc -ErrorAction SilentlyContinue)
    if ($exists) { Add-Step 'User' "계정 $acc 이미 있음 → 비밀번호 그대로 ($($role -join ' / '))" @{ Name = $acc; New = $false } }
    else { Add-Step 'User' "로컬 계정 $acc 만들기, 비밀번호는 적용할 때 입력 ($($role -join ' / '))" @{ Name = $acc; New = $true } }
    Add-Step 'Member' "  $acc → $TeamGroup 그룹에 넣기" @{ Group = $TeamGroup; User = $acc }
  }

  # 2) 폴더·권한
  foreach ($p in @($Root) + @($Folders | ForEach-Object { Join-Path $Root $_ }) + @($Restricted)) {
    if (Test-Path -LiteralPath $p) { Add-Step 'MkDir' "폴더 $p 이미 있음 (지금 권한은 되돌리기용으로 저장)" @{ Path = $p } }
    else { Add-Step 'MkDir' "폴더 $p 만들기" @{ Path = $p } }
  }
  Add-Step 'Acl' "$Root 권한: 상속 끊기, 관리자·SYSTEM 모두, $TeamGroup 읽기 (Everyone·Users 없음)" @{ Path = $Root; T = 'Root' }
  foreach ($f in $Folders) {
    $w = [string]$cfg.Writers[$f]
    if ($OwnerFolders -contains $f -and $w) { Add-Step 'Acl' "  $f : 팀 읽기 + $w 쓰기 (폴더 자체 삭제는 막음)" @{ Path = (Join-Path $Root $f); T = 'Sub'; W = $w } }
    else { Add-Step 'Acl' "  $f : 팀 읽기 + 관리자 쓰기" @{ Path = (Join-Path $Root $f); T = 'Sub'; W = '' } }
  }
  Add-Step 'Acl' "$Restricted 권한: $MeName·SYSTEM 만 (공유 안 함)" @{ Path = $Restricted; T = 'Restricted' }

  # 3) 공유
  Add-Step 'Share' ("공유 \\{0}\{1} 만들기 → {2} · 공유 권한 Administrators 모두, {3} 변경 (실제 제한은 폴더 권한) · 권한 없는 폴더는 안 보이게" -f $env:COMPUTERNAME, $cfg.ShareName, $Root, $TeamGroup) @{ Name = $cfg.ShareName }

  # 4) 방화벽
  if ($ips.Count) { Add-Step 'Fw' ("방화벽 규칙 '$FwRuleDisp' : TCP 445 를 " + ($ips -join ', ') + ' 에서만 허용') @{ IPs = $ips } }
  $open = Get-Open445Rules
  foreach ($r in $open) {
    $addr = ''
    try { $addr = (($r | Get-NetFirewallAddressFilter).RemoteAddress -join ',') } catch { }
    if ($cfg.CloseOther445) { Add-Step 'FwOff' "다른 445/139 허용 규칙 끄기: $($r.DisplayName) [$($r.Profile) / 원격 $addr]" @{ Name = $r.Name } }
    else { [void]$warns.Add("켜져 있는 445/139 허용 규칙 '$($r.DisplayName)'(원격 $addr) 때문에 IP 제한이 무력해질 수 있습니다.") }
  }
  try {
    $offProf = @(Get-NetFirewallProfile -ErrorAction Stop | Where-Object { $_.Enabled -eq 'False' } | ForEach-Object { $_.Name })
    if ($offProf.Count) { [void]$warns.Add('Windows 방화벽이 꺼진 프로필이 있습니다 (' + ($offProf -join ', ') + '). 꺼져 있으면 IP 제한이 먹지 않습니다. 켤지는 직접 판단하세요.') }
  } catch { }

  # 5) Guest
  $g = Get-Guest
  if ($g -and $g.Enabled) {
    if ($cfg.DisableGuest) { Add-Step 'Guest' "Guest 계정 끄기 (지금 켜져 있음)" @{ } } else { [void]$warns.Add('Guest 계정이 켜져 있습니다.') }
  }

  # 6) 백업
  if ($cfg.BackupOn) {
    $dest = [string]$cfg.BackupDest
    if ([string]::IsNullOrWhiteSpace($dest)) { [void]$errs.Add('백업 위치를 정해 주세요.') }
    elseif ($dest.StartsWith('\\')) { [void]$errs.Add('네트워크 경로는 아직 지원하지 않습니다. 이 PC에 꽂힌 다른 디스크를 고르세요.') }
    elseif (Test-PathUnder $dest $Root) { [void]$errs.Add('백업 위치가 공유폴더 안에 있습니다.') }
    else {
      $target = Join-Path $dest 'K2-Shared'
      $d1 = Get-DiskNo $Root; $d2 = Get-DiskNo $dest
      if ($null -ne $d1 -and $d1 -eq $d2) { [void]$warns.Add("백업 위치 $dest 가 공유폴더와 같은 디스크입니다. 디스크가 고장 나면 둘 다 잃으므로 백업이 아닙니다. 다른 디스크(외장·두 번째 SSD)를 권합니다.") }
      if (Test-Path -LiteralPath $dest) { Add-Step 'MkDir' "백업 위치 $dest 이미 있음" @{ Path = $dest } } else { Add-Step 'MkDir' "백업 위치 $dest 만들기" @{ Path = $dest } }
      Add-Step 'MkDir' "  백업 폴더 $target" @{ Path = $target }
      if ($dest.TrimEnd('\') -ieq $BackupBase) { Add-Step 'Acl' "$BackupBase 권한: 관리자·SYSTEM 만 (공유 안 함)" @{ Path = $BackupBase; T = 'Backup' } }
      Add-Step 'Acl' "  $target 권한: 관리자·SYSTEM 만" @{ Path = $target; T = 'Backup' }
      $when = if ($cfg.BackupFreq -eq '매주') { "매주 $($cfg.BackupDay)요일 $($cfg.BackupTime)" } else { "매일 $($cfg.BackupTime)" }
      Add-Step 'Agent' "앱 백업 도우미 켜기 : $when 에 $Root → $target 복사 (지운 파일은 백업에 남김) · 로그인하면 트레이에 자동으로 뜸 · 작업 스케줄러 안 씀" @{ Target = $target; Freq = $cfg.BackupFreq; Day = $cfg.BackupDay; Time = $cfg.BackupTime }
      [void]$notes.Add("백업 도우미는 $MeName 이(가) 이 PC에 로그인해 있을 때 돕니다. 그 시각에 꺼져 있었으면 다음 로그인 직후 바로 백업합니다.")
    }
  } else { [void]$warns.Add('백업을 끈 상태입니다.') }

  # 6-1) 변경 기록
  if ($cfg.AuditOn) { Add-Step 'Audit' "변경 기록 켜기 : 공유폴더에서 누가 언제 파일을 올리고·고치고·지웠는지 Windows 보안 로그에 남김 (열어 보기는 안 남김) · 보안 로그 크기 $AuditLogMB MB 이상으로 · 앱 8단계에서 봄" @{ } }

  # 7) 기록
  Add-Step 'Record' "구축 기록(10번 항목) 저장: $RecordFile (PC 이름·공유 이름만, IP·비밀번호 없음)" @{ Share = $cfg.ShareName }

  [void]$notes.Add('Git 저장소·작업 폴더는 건드리지 않습니다. 바탕화면 K2-Smart-Factory-AGENTS 와 .codex 는 공유하지 않습니다.')
  [void]$notes.Add('09_설치파일은 인수인계 문서에 권한이 따로 없어 00·08 과 같게(팀 읽기 + 관리자 쓰기) 둡니다.')

  [pscustomobject]@{ Steps = $steps; Errors = $errs; Warnings = $warns; Notes = $notes; Accounts = $accounts; Readers = $readers; Cfg = $cfg }
}

function Format-Plan($plan) {
  $sb = New-Object System.Text.StringBuilder
  [void]$sb.AppendLine('■ 바뀔 내용 (위에서부터 차례로 실행)')
  $n = 0
  foreach ($s in $plan.Steps) { if ($s.Desc -notmatch '^  ') { $n++; [void]$sb.AppendLine(('{0,2}. {1}' -f $n, $s.Desc)) } else { [void]$sb.AppendLine('    ' + $s.Desc.Trim()) } }
  if ($plan.Errors.Count)   { [void]$sb.AppendLine(); [void]$sb.AppendLine('■ 고쳐야 적용 가능'); foreach ($e in $plan.Errors) { [void]$sb.AppendLine(' ✖ ' + $e) } }
  if ($plan.Warnings.Count) { [void]$sb.AppendLine(); [void]$sb.AppendLine('■ 확인할 것'); foreach ($w in $plan.Warnings) { [void]$sb.AppendLine(' ! ' + $w) } }
  [void]$sb.AppendLine(); [void]$sb.AppendLine('■ 적용 후 자체 시험')
  $rd = if ($plan.Readers.Count) { $plan.Readers[0] } else { '?' }
  [void]$sb.AppendLine(" · 00_공통자료에 시험 파일 하나를 만들고, $rd 로 읽기 성공 / 쓰기 실패 / 삭제 실패 확인")
  [void]$sb.AppendLine(' · 임시 계정(권한 없음)을 잠깐 만들어 공유 접속이 막히는지 확인 후 지움')
  [void]$sb.AppendLine(' · 공유·폴더 권한에 Everyone·Guest 없음, Guest 꺼짐, 방화벽 규칙 확인')
  foreach ($x in $plan.Notes) { [void]$sb.AppendLine(' ※ ' + $x) }
  return $sb.ToString()
}

# ───────────────────────── 적용 ─────────────────────────
function New-FsRule($sid, $rights, $inh, $prop) {
  New-Object System.Security.AccessControl.FileSystemAccessRule($sid, [System.Security.AccessControl.FileSystemRights]$rights, [System.Security.AccessControl.InheritanceFlags]$inh, [System.Security.AccessControl.PropagationFlags]$prop, [System.Security.AccessControl.AccessControlType]::Allow)
}
function Set-K2Acl($a) {
  $p = $a.Path
  $acl = Get-Acl -LiteralPath $p
  if (-not ($script:RB.AclBefore.PSObject.Properties.Name -contains $p)) { $script:RB.AclBefore | Add-Member -NotePropertyName $p -NotePropertyValue $acl.Sddl }
  foreach ($r in @($acl.Access | Where-Object { -not $_.IsInherited })) { [void]$acl.RemoveAccessRuleSpecific($r) }
  switch ($a.T) {
    'Root' {
      $acl.SetAccessRuleProtection($true, $false)
      $team = (Get-LocalGroup -Name $TeamGroup).SID
      $acl.AddAccessRule((New-FsRule $SidAdmins 'FullControl' $CIOI 'None'))
      $acl.AddAccessRule((New-FsRule $SidSystem 'FullControl' $CIOI 'None'))
      $acl.AddAccessRule((New-FsRule $team 'ReadAndExecute' $CIOI 'None'))
      # 백업 도우미는 관리자 권한 없이 돌기 때문에 실행 계정(관리자 본인)에게 읽기를 따로 준다
      $acl.AddAccessRule((New-FsRule $SidMe 'ReadAndExecute' $CIOI 'None'))
      $acl.SetOwner($SidAdmins)
    }
    'Sub' {
      $acl.SetAccessRuleProtection($false, $true)
      if ($a.W) {
        $sid = (Get-LocalUser -Name $a.W).SID
        $acl.AddAccessRule((New-FsRule $sid 'Modify' $CIOI 'InheritOnly'))
        $acl.AddAccessRule((New-FsRule $sid 'ReadAndExecute, CreateFiles, CreateDirectories, WriteAttributes, WriteExtendedAttributes' 'None' 'None'))
      }
    }
    'Restricted' {
      $acl.SetAccessRuleProtection($true, $false)
      $acl.AddAccessRule((New-FsRule $SidMe 'FullControl' $CIOI 'None'))
      $acl.AddAccessRule((New-FsRule $SidSystem 'FullControl' $CIOI 'None'))
      $acl.SetOwner($SidMe)
    }
    'Backup' {
      $acl.SetAccessRuleProtection($true, $false)
      $acl.AddAccessRule((New-FsRule $SidAdmins 'FullControl' $CIOI 'None'))
      $acl.AddAccessRule((New-FsRule $SidSystem 'FullControl' $CIOI 'None'))
      $acl.AddAccessRule((New-FsRule $SidMe 'Modify' $CIOI 'None'))   # 백업 도우미(실행 계정)가 복사할 수 있게
      $acl.SetOwner($SidAdmins)
    }
  }
  Set-Acl -LiteralPath $p -AclObject $acl
}
function Save-RB { if ($script:RBFile) { $script:RB | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $script:RBFile -Encoding UTF8 } }

# ───────────────────────── 백업 (앱의 백업 도우미가 직접 실행, 작업 스케줄러 안 씀) ─────────────────────────
# 백업 도우미 = 이 스크립트를 -BackupAgent 로 띄운 것. 로그인하면 자동으로 트레이에 뜨고,
# 정한 시각이 지나면 robocopy 로 복사한다. PC가 꺼져 있어 놓친 백업은 다음 로그인 직후 한다.
function Get-BkConfig { if (Test-Path -LiteralPath $BkConfig) { return (Get-Content -LiteralPath $BkConfig -Raw -Encoding UTF8 | ConvertFrom-Json) } return $null }
function Save-BkConfig($c) { $c | ConvertTo-Json | Set-Content -LiteralPath $BkConfig -Encoding UTF8 }
function Get-LastDue($c, [datetime]$now) {
  $tod = [datetime]::ParseExact([string]$c.Time, 'HH:mm', $null).TimeOfDay
  $d = $now.Date.Add($tod); if ($d -gt $now) { $d = $d.AddDays(-1) }
  if ($c.Freq -eq '매주') {
    $want = @{ '일' = 0; '월' = 1; '화' = 2; '수' = 3; '목' = 4; '금' = 5; '토' = 6 }[[string]$c.Day]
    while ([int]$d.DayOfWeek -ne $want) { $d = $d.AddDays(-1) }
  }
  return $d
}
function Get-NextDue($c, [datetime]$now) { $d = Get-LastDue $c $now; return $d.AddDays($(if ($c.Freq -eq '매주') { 7 } else { 1 })) }
function Start-BackupCopy([string]$target) {
  if (-not (Test-Path -LiteralPath $target)) { New-Item -ItemType Directory -Path $target -Force | Out-Null }
  Add-Content -LiteralPath $BkLog -Encoding Default -Value ("`r`n===== 백업 시작 {0}  {1} → {2} =====" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Root, $target)
  $arg = "`"$Root`" `"$target`" /E /COPY:DAT /DCOPY:T /R:1 /W:5 /NP /NJH /XF `"$TestFile`" /LOG+:`"$BkLog`""
  $p = Start-Process -FilePath "$env:SystemRoot\System32\robocopy.exe" -ArgumentList $arg -WindowStyle Hidden -PassThru
  $null = $p.Handle   # 끝난 뒤 종료 코드를 읽으려면 필요
  return $p
}
function Complete-BackupCopy($p, $due) {
  # robocopy 종료 코드: 0~7 = 정상, 8 이상 = 일부 실패
  $code = $p.ExitCode
  $c = Get-BkConfig; if (-not $c) { return $code }
  $c.LastRun = (Get-Date -Format 's'); $c.LastResult = $(if ($code -lt 8) { '정상' } else { "실패 (코드 $code)" })
  if ($due) { $c.LastDue = ([datetime]$due).ToString('s') }
  Save-BkConfig $c
  Add-Content -LiteralPath $BkLog -Encoding Default -Value ("===== 백업 끝 {0}  결과: {1} =====" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $c.LastResult)
  return $code
}
function Get-AgentProcess { @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -like '*-BackupAgent*' }) }
function Start-Agent {
  if ((Get-AgentProcess).Count) { return }
  Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$AgentScript`" -BackupAgent" | Out-Null
}
function Stop-Agent { foreach ($x in (Get-AgentProcess)) { Stop-Process -Id $x.ProcessId -Force -ErrorAction SilentlyContinue } }
# 앱 5단계 '백업 관리'와 결과 화면에서 쓰는 상태
function Get-BackupStatus {
  $c = Get-BkConfig
  if (-not $c) { return $null }
  $now = Get-Date
  $last = if ($c.LastRun) { ([datetime]$c.LastRun).ToString('MM-dd HH:mm') } else { '아직 없음' }
  [pscustomobject]@{ On = [bool]$c.On; Agent = ((Get-AgentProcess).Count -gt 0); Last = $last; Result = [string]$c.LastResult
    Next = (Get-NextDue $c $now).ToString('MM-dd HH:mm'); Target = [string]$c.Target; Cfg = $c }
}
# ───────────────────────── 변경 기록 (누가 언제 무엇을 올리고·고치고·지웠는지) ─────────────────────────
# Windows '파일 시스템 감사'를 켜고 공유폴더에 감사 규칙을 걸면, 쓰기·삭제 때마다 보안 로그에 이벤트 4663 이 남는다.
# 앱 8단계 '변경 기록'이 그 이벤트를 읽어 시각·아이디·한 일·파일로 정리해 보여 준다. 읽기(열어 보기)는 남기지 않는다.
$AuditGuid   = '{0CCE921D-69AE-11D9-BED3-505054503030}'   # 개체 액세스 > 파일 시스템 (언어와 상관없이 GUID 로)
$SidEveryone = New-Object Security.Principal.SecurityIdentifier('S-1-1-0')   # 감사 대상(누가 하든 기록). 접근 권한과는 무관
$AuditRights = [Security.AccessControl.FileSystemRights]'WriteData, AppendData, Delete'
$AuditLogMB  = 200
function Get-AuditState {
  $pol = $false
  try { $o = @(auditpol /get /subcategory:$AuditGuid /r 2>$null | Where-Object { $_ } | ConvertFrom-Csv); if ($o) { $pol = ([string]@($o[0].PSObject.Properties)[4].Value -match 'Success|성공') } }   # 5번째 칸 = 포함 설정 (머리글이 한글일 수 있어 위치로 읽음)
  catch { }
  $sacl = $false
  try {
    $sec = (New-Object IO.DirectoryInfo $Root).GetAccessControl('Audit')
    $sacl = [bool](@($sec.GetAuditRules($true, $false, [Security.Principal.SecurityIdentifier]) | Where-Object { $_.IdentityReference.Value -eq 'S-1-1-0' -and ($_.FileSystemRights -band [Security.AccessControl.FileSystemRights]::Delete) }).Count)
  } catch { }
  [pscustomobject]@{ Policy = $pol; Folder = $sacl; On = ($pol -and $sacl) }
}
function Enable-K2Audit {
  $before = Get-AuditState
  $oldSize = (Get-WinEvent -ListLog Security).MaximumSizeInBytes
  & auditpol /set /subcategory:$AuditGuid /success:enable | Out-Null
  if ($LASTEXITCODE) { throw "auditpol 실패 (코드 $LASTEXITCODE)" }
  $di = New-Object IO.DirectoryInfo $Root
  $sec = $di.GetAccessControl('Audit')
  $sec.AddAuditRule((New-Object Security.AccessControl.FileSystemAuditRule($SidEveryone, $AuditRights, 'ContainerInherit, ObjectInherit', 'None', 'Success')))
  $di.SetAccessControl($sec)
  if ($oldSize -lt $AuditLogMB * 1MB) { & wevtutil sl Security "/ms:$($AuditLogMB * 1MB)" | Out-Null } else { $oldSize = $null }
  return [pscustomobject]@{ PolicyWasOn = $before.Policy; OldLog = $oldSize }
}
function Disable-K2Audit([bool]$policyWasOn = $false, $oldLog = $null) {
  $di = New-Object IO.DirectoryInfo $Root
  if ($di.Exists) {
    $sec = $di.GetAccessControl('Audit')
    foreach ($r in @($sec.GetAuditRules($true, $false, [Security.Principal.SecurityIdentifier]))) { if ($r.IdentityReference.Value -eq 'S-1-1-0') { [void]$sec.RemoveAuditRule($r) } }
    $di.SetAccessControl($sec)
  }
  if (-not $policyWasOn) { & auditpol /set /subcategory:$AuditGuid /success:disable | Out-Null }
  if ($oldLog) { & wevtutil sl Security "/ms:$oldLog" | Out-Null }
}
# 보안 로그 → 정리된 목록 (최신이 위). 임시 파일과 같은 파일의 연속 저장은 하나로 묶는다.
function Get-K2Changes([datetime]$since, [int]$max = 20000) {
  $ev = @()
  try { $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 4663; StartTime = $since } -MaxEvents $max -ErrorAction Stop) }
  catch { if ($_.Exception.Message -notmatch 'No events|일치하는 이벤트|찾을 수 없') { throw } }
  $rows = New-Object System.Collections.ArrayList; $seen = @{}
  $pre = $Root.TrimEnd('\') + '\'
  foreach ($e in $ev) {
    $d = @{}; foreach ($n in ([xml]$e.ToXml()).Event.EventData.Data) { $d[[string]$n.Name] = [string]$n.'#text' }
    $obj = $d['ObjectName']
    if (-not $obj -or -not $obj.StartsWith($pre, [StringComparison]::OrdinalIgnoreCase)) { continue }
    $rel = $obj.Substring($pre.Length); $leaf = Split-Path $rel -Leaf
    if ($leaf -like '~$*' -or $leaf -like '~*.tmp' -or $leaf -like '*.tmp' -or $leaf -in @($TestFile, 'desktop.ini', 'Thumbs.db')) { continue }
    $mask = [Convert]::ToInt64(($d['AccessMask'] -replace '^0x', ''), 16)
    if ($mask -band 0x10000) { $act = '지움 · 옮김' }
    elseif ($mask -band 0x6) { if (Test-Path -LiteralPath $obj -PathType Container) { continue }; $act = '올림 · 고침' }
    else { continue }
    $user = $d['SubjectUserName']; if (-not $user -or $user -like '*$') { continue }   # 컴퓨터 계정(백업 등 시스템 동작)은 뺌
    $key = "$user|$rel|$act"
    if ($seen.ContainsKey($key) -and ($seen[$key] - $e.TimeCreated).TotalSeconds -lt 120) { continue }
    $seen[$key] = $e.TimeCreated
    [void]$rows.Add([pscustomobject]@{ 시각 = $e.TimeCreated; 아이디 = $user; '한 일' = $act; 폴더 = ($rel -split '\\')[0]; 파일 = $rel })
  }
  return $rows
}

function Invoke-Step($s) {
  if ($script:DryRun) { throw '미리보기 모드에서는 바꾸지 않습니다.' }
  $a = $s.A
  switch ($s.Kind) {
    'Group' {
      if (-not (Get-LocalGroup -Name $a.Name -ErrorAction SilentlyContinue)) {
        New-LocalGroup -Name $a.Name -Description 'K2 공유폴더 팀 (읽기)' | Out-Null
        $script:RB.CreatedGroups += $a.Name
      }
    }
    'User' {
      if (-not (Get-LocalUser -Name $a.Name -ErrorAction SilentlyContinue)) {
        New-LocalUser -Name $a.Name -Password $script:Pw[$a.Name] -PasswordNeverExpires -AccountNeverExpires -Description 'K2 공유폴더 접속용' | Out-Null
        $script:RB.CreatedUsers += $a.Name
      }
    }
    'Member' {
      try { Add-LocalGroupMember -Group $a.Group -Member $a.User -ErrorAction Stop; $script:RB.AddedMembers += "$($a.Group)|$($a.User)" }
      catch { if ($_.FullyQualifiedErrorId -notlike '*MemberExists*') { throw } }
    }
    'MkDir' {
      if (-not (Test-Path -LiteralPath $a.Path)) { New-Item -ItemType Directory -Path $a.Path | Out-Null; $script:RB.CreatedFolders += $a.Path }
    }
    'Acl' { Set-K2Acl $a }
    'Share' {
      New-SmbShare -Name $a.Name -Path $Root -FullAccess $AdminsName -ChangeAccess "$env:COMPUTERNAME\$TeamGroup" -FolderEnumerationMode AccessBased -CachingMode None -Description 'K2 팀 공유폴더' | Out-Null
      $script:RB.ShareCreated = $a.Name
      foreach ($x in @(Get-SmbShareAccess -Name $a.Name | Where-Object { $_.AccountName -in @('Everyone', 'NT AUTHORITY\ANONYMOUS LOGON', "$env:COMPUTERNAME\Guest", 'BUILTIN\Guests') })) {
        Revoke-SmbShareAccess -Name $a.Name -AccountName $x.AccountName -Force | Out-Null
      }
    }
    'Fw' {
      $r = Get-NetFirewallRule -Name $FwRuleName -ErrorAction SilentlyContinue
      if ($r) {
        $script:RB.FwOldIPs = @(($r | Get-NetFirewallAddressFilter).RemoteAddress)
        Set-NetFirewallRule -Name $FwRuleName -RemoteAddress $a.IPs -Enabled True
      } else {
        New-NetFirewallRule -Name $FwRuleName -DisplayName $FwRuleDisp -Group 'K2-Shared' -Direction Inbound -Protocol TCP -LocalPort 445 -RemoteAddress $a.IPs -Action Allow -Profile Any | Out-Null
        $script:RB.FwCreated = $true
      }
    }
    'FwOff' { Disable-NetFirewallRule -Name $a.Name; $script:RB.FwDisabled += $a.Name }
    'Guest' { $g = Get-Guest; Disable-LocalUser -SID $g.SID; $script:RB.GuestOff = $g.SID.Value }
    'Agent' {
      # 앱 사본을 ProgramData 에 두고, 실행 계정이 설정·기록 파일을 쓸 수 있게 한다
      Copy-Item -LiteralPath $ScriptPath -Destination $AgentScript -Force
      if (Test-Path -LiteralPath $PcListFile) { Copy-Item -LiteralPath $PcListFile -Destination $StateDir -Force }
      $sacl = Get-Acl -LiteralPath $StateDir
      $sacl.AddAccessRule((New-FsRule $SidMe 'Modify' $CIOI 'None')); Set-Acl -LiteralPath $StateDir -AclObject $sacl
      Save-BkConfig ([pscustomobject]@{ On = $true; Target = $a.Target; Freq = $a.Freq; Day = $a.Day; Time = $a.Time; LastRun = ''; LastDue = (Get-Date -Format 's'); LastResult = '' })
      if (-not (Test-Path $RunKey)) { New-Item -Path $RunKey -Force | Out-Null }
      Set-ItemProperty -Path $RunKey -Name $RunName -Value "powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$AgentScript`" -BackupAgent"
      $script:RB.AgentInstalled = $true
      Start-Agent
    }
    'Audit' { $r = Enable-K2Audit; $script:RB.AuditOn = $true; $script:RB.AuditPolicyWasOn = $r.PolicyWasOn; $script:RB.AuditOldLog = $r.OldLog }
    'Record' { Write-Record $a.Share $null }
  }
}

function Write-Record([string]$share, [string]$testResult) {
  if (-not $share) { $share = 'K2-Shared' }
  $lines = @(
    '[10. 구축 기록]',
    ('- 구축 날짜 : {0}' -f (Get-Date -Format 'yyyy-MM-dd')),
    ('- PC 이름   : {0}' -f $env:COMPUTERNAME),
    ('- 공유 이름 : {0}  (\\{1}\{0})' -f $share, $env:COMPUTERNAME)
  )
  if ($testResult) { $lines += ('- 자체 시험 : {0}' -f $testResult) }
  $lines += '※ IP·비밀번호는 기록하지 않음'
  Set-Content -LiteralPath $RecordFile -Value $lines -Encoding UTF8
  return ($lines -join "`r`n")
}

function Start-Apply($plan) {
  if (-not (Test-Path $StateDir)) { New-Item -ItemType Directory -Path $StateDir | Out-Null }
  $stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
  $script:LogFile = Join-Path $StateDir "적용_$stamp.log"
  $script:RBFile  = Join-Path $StateDir "되돌리기_$stamp.json"
  $script:RB = [pscustomobject]@{
    Time = (Get-Date -Format 's'); Computer = $env:COMPUTERNAME; Share = $plan.Cfg.ShareName
    CreatedGroups = @(); CreatedUsers = @(); AddedMembers = @(); CreatedFolders = @(); AclBefore = [pscustomobject]@{}
    ShareCreated = $null; FwCreated = $false; FwOldIPs = $null; FwDisabled = @(); GuestOff = $null; AgentInstalled = $false; AuditOn = $false; AuditPolicyWasOn = $true; AuditOldLog = $null
  }
  Save-RB
  Write-Log "적용 시작 (되돌리기 기록: $script:RBFile)"
  $i = 0
  foreach ($s in $plan.Steps) {
    $i++
    try { Invoke-Step $s; Write-Log ("  ✔ " + $s.Desc.Trim()) }
    catch {
      Write-Log ("  ✖ " + $s.Desc.Trim() + ' → ' + $_.Exception.Message)
      Save-RB
      Write-Log '중단했습니다. 원인을 고친 뒤 [되돌리기]로 처음 상태로 돌리고 다시 적용하세요.'
      return $false
    }
    Save-RB
  }
  Write-Log '적용 끝.'
  return $true
}

# ───────────────────────── 자체 시험 ─────────────────────────
function Get-NewSecret {
  $chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!#%+=?'
  $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
  $b = New-Object byte[] 24; $rng.GetBytes($b)
  $ss = New-Object System.Security.SecureString
  foreach ($x in $b) { $ss.AppendChar($chars[$x % $chars.Length]) }
  foreach ($c in 'Aa1!'.ToCharArray()) { $ss.AppendChar($c) }
  $ss.MakeReadOnly(); return $ss
}
function Invoke-As([string]$server, [string]$share, [string]$user, [securestring]$pw, [scriptblock]$body) {
  $cred = New-Object System.Management.Automation.PSCredential("$env:COMPUTERNAME\$user", $pw)
  $unc = "\\$server\$share"
  $drv = 'K2T' + (Get-Random -Maximum 9999)
  try {
    New-PSDrive -Name $drv -PSProvider FileSystem -Root $unc -Credential $cred -ErrorAction Stop | Out-Null
    return (& $body "${drv}:")
  } finally {
    Remove-PSDrive -Name $drv -Force -ErrorAction SilentlyContinue
    & net.exe use $unc /delete /y 2>$null | Out-Null
  }
}

function Start-SelfTest([string]$share, [string]$reader, [string]$writer, [string]$writerFolder) {
  if (-not (Test-Path $StateDir)) { New-Item -ItemType Directory -Path $StateDir | Out-Null }
  if (-not $script:LogFile) { $script:LogFile = Join-Path $StateDir ('시험_{0}.log' -f (Get-Date -Format 'yyyyMMdd_HHmmss')) }
  $res = New-Object System.Collections.ArrayList
  function Add-R($ok, $what) { [void]$res.Add([pscustomobject]@{ Ok = $ok; What = $what }); Write-Log (('  {0} {1}' -f ($(if ($ok) { 'PASS' } else { 'FAIL' })), $what)) }

  Write-Log "자체 시험 시작 (\\$env:COMPUTERNAME\$share)"
  $tf = Join-Path (Join-Path $Root '00_공통자료') $TestFile
  Set-Content -LiteralPath $tf -Value "K2 공유폴더 자체 시험 파일 $(Get-Date -Format s)" -Encoding UTF8

  # 1) 설정 점검
  $sa = @(Get-SmbShareAccess -Name $share -ErrorAction SilentlyContinue)
  Add-R ($sa.Count -gt 0 -and -not ($sa | Where-Object { $_.AccountName -match 'Everyone|Guest|ANONYMOUS' })) '공유 권한에 Everyone·Guest·익명 없음'
  $bad = @((Get-Acl -LiteralPath $Root).Access | Where-Object { $_.IdentityReference.Value -match 'Everyone|\\Users$|Authenticated Users|Guest' })
  Add-R ($bad.Count -eq 0) "$Root 폴더 권한에 Everyone·Users·Guest 없음"
  $g = Get-Guest; Add-R (-not ($g -and $g.Enabled)) 'Guest 계정 꺼짐'
  $fw = Get-NetFirewallRule -Name $FwRuleName -ErrorAction SilentlyContinue
  if ($fw) { $ad = @(($fw | Get-NetFirewallAddressFilter).RemoteAddress); Add-R (-not ($ad -contains 'Any')) ('방화벽 445 허용 IP: ' + ($ad -join ', ')) }
  else { Add-R $false '방화벽 허용 규칙 없음' }
  $other = @(Get-Open445Rules)
  Add-R ($other.Count -eq 0) ('다른 445/139 허용 규칙 없음' + $(if ($other.Count) { ' → 켜진 것: ' + (($other | ForEach-Object { $_.DisplayName }) -join ', ') } else { '' }))
  $devShared = $false
  foreach ($s in @(Get-SmbShare | Where-Object { $_.Name -notmatch '\$$' -and $_.Path })) { foreach ($d in (Get-DevFolders)) { if (Test-PathUnder $d $s.Path) { $devShared = $true } } }
  Add-R (-not $devShared) '개발 폴더(K2-Smart-Factory-AGENTS, .codex)가 어떤 공유에도 들어 있지 않음'

  # 2) 읽기 계정
  $pw = $script:Pw[$reader]
  if (-not $pw -and (Get-Command Read-PasswordBox -ErrorAction SilentlyContinue)) { $pw = Read-PasswordBox $reader '자체 시험용으로 이 계정 비밀번호를 한 번 입력하세요 (저장하지 않음).' $false }
  if ($pw) {
    try {
      $r = Invoke-As '127.0.0.1' $share $reader $pw ([scriptblock]::Create(@"
param(`$d)
`$o = @{ Read = `$false; Write00 = `$false; Write08 = `$false; Del = `$false; Err = '' }
try { `$null = Get-Content -LiteralPath "`$d\00_공통자료\$TestFile" -ErrorAction Stop; `$o.Read = `$true } catch { `$o.Err = `$_.Exception.Message }
try { Set-Content -LiteralPath "`$d\00_공통자료\_k2_write_try.txt" -Value x -ErrorAction Stop; `$o.Write00 = `$true; Remove-Item -LiteralPath "`$d\00_공통자료\_k2_write_try.txt" -ErrorAction SilentlyContinue } catch { }
try { Set-Content -LiteralPath "`$d\08_공개용소스\_k2_write_try.txt" -Value x -ErrorAction Stop; `$o.Write08 = `$true; Remove-Item -LiteralPath "`$d\08_공개용소스\_k2_write_try.txt" -ErrorAction SilentlyContinue } catch { }
try { Remove-Item -LiteralPath "`$d\00_공통자료\$TestFile" -ErrorAction Stop; `$o.Del = `$true } catch { }
`$o
"@))
      Add-R $r.Read "$reader 로 시험 파일 읽기 성공$(if (-not $r.Read) { ' (' + $r.Err + ')' })"
      Add-R (-not $r.Write00) "$reader 로 00_공통자료 쓰기 막힘"
      Add-R (-not $r.Write08) "$reader 로 08_공개용소스 쓰기 막힘"
      Add-R (-not $r.Del) "$reader 로 시험 파일 삭제 막힘"
    } catch { Add-R $false ("$reader 로 접속 실패: " + $_.Exception.Message + ' (로컬 계정의 네트워크 로그온을 막는 정책이 있는지 확인)') }
  } else { Add-R $false "$reader 비밀번호를 받지 못해 읽기 계정 시험을 건너뜀" }

  # 3) 쓰기 담당 (비밀번호를 이번에 입력한 경우만)
  if ($writer -and $script:Pw[$writer]) {
    try {
      $ok = Invoke-As 'localhost' $share $writer $script:Pw[$writer] ([scriptblock]::Create(@"
param(`$d)
try { Set-Content -LiteralPath "`$d\$writerFolder\_k2_write_try.txt" -Value x -ErrorAction Stop; Remove-Item -LiteralPath "`$d\$writerFolder\_k2_write_try.txt" -ErrorAction Stop; `$true } catch { `$false }
"@))
      Add-R $ok "$writer 로 $writerFolder 쓰기·지우기 가능"
    } catch { Add-R $false ("$writer 접속 실패: " + $_.Exception.Message) }
  }

  # 4) 권한 없는 계정
  $tmp = 'k2_selftest_tmp'
  $tpw = Get-NewSecret
  try {
    if (Get-LocalUser -Name $tmp -ErrorAction SilentlyContinue) { Remove-LocalUser -Name $tmp }
    New-LocalUser -Name $tmp -Password $tpw -Description 'K2 자체 시험용 임시 (자동 삭제)' | Out-Null
    $blocked = $false; $why = '접속됨'
    try {
      $null = Invoke-As $env:COMPUTERNAME $share $tmp $tpw { param($d) @(Get-ChildItem -LiteralPath $d -ErrorAction Stop).Count }
    } catch {
      $why = $_.Exception.Message
      # 경로를 못 찾은 것은 '막힘'이 아니라 시험 실패로 본다
      $blocked = -not ($why -match '네트워크 경로|network path|찾을 수 없|not found')
    }
    Add-R $blocked ("권한 없는 임시 계정은 공유 접속이 막힘 (" + $why.Trim() + ")")
  } catch { Add-R $false ('임시 계정 시험 실패: ' + $_.Exception.Message) }
  finally { Remove-LocalUser -Name $tmp -ErrorAction SilentlyContinue }

  if (Test-Path -LiteralPath $tf) { Remove-Item -LiteralPath $tf -Force -ErrorAction SilentlyContinue }
  $fail = @($res | Where-Object { -not $_.Ok }).Count
  $sum = if ($fail -eq 0) { "통과 ($($res.Count)개 항목)" } else { "실패 $fail / $($res.Count)" }
  Write-Log "자체 시험 결과: $sum"
  Write-Log '※ 이 PC 안에서 한 시험이라 방화벽 IP 제한은 확인되지 않습니다. 허용한 PC 한 대와 허용 안 한 PC 한 대에서 \\PC이름\공유이름 을 열어 보세요.'
  try { Write-Record $share $sum | Out-Null } catch { }
  $script:LastTest = $sum
  $script:LastTestFails = @($res | Where-Object { -not $_.Ok } | ForEach-Object { $_.What })
  return $sum
}

# ───────────────────────── 되돌리기 ─────────────────────────
function Get-LatestRB { Get-ChildItem -LiteralPath $StateDir -Filter '되돌리기_*.json' -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1 }
function Format-RB($rb) {
  $l = @("기록 시각: $($rb.Time)")
  if ($rb.AuditOn) { $l += '변경 기록 끄기 (이미 남은 기록은 보안 로그에 그대로)' }
  if ($rb.AgentInstalled) { $l += '백업 도우미 끄고 자동 실행 지움 (이미 만든 백업 파일은 그대로)' }
  if ($rb.GuestOff) { $l += 'Guest 계정 다시 켬' }
  foreach ($n in @($rb.FwDisabled)) { if ($n) { $l += "방화벽 규칙 다시 켬: $n" } }
  if ($rb.FwCreated) { $l += "방화벽 규칙 '$FwRuleDisp' 지움" } elseif ($rb.FwOldIPs) { $l += '방화벽 규칙 허용 IP 예전 값으로' }
  if ($rb.ShareCreated) { $l += "공유 '$($rb.ShareCreated)' 지움 (파일은 그대로)" }
  foreach ($p in $rb.AclBefore.PSObject.Properties) { if (@($rb.CreatedFolders) -notcontains $p.Name) { $l += "폴더 권한 예전 값으로: $($p.Name)" } }
  foreach ($f in @($rb.CreatedFolders)) { if ($f) { $l += "만든 폴더 지움(비어 있을 때만): $f" } }
  foreach ($m in @($rb.AddedMembers)) { if ($m) { $l += "그룹에서 빼기: $($m.Replace('|', ' ← '))" } }
  foreach ($u in @($rb.CreatedUsers)) { if ($u) { $l += "만든 계정 지움: $u" } }
  foreach ($g in @($rb.CreatedGroups)) { if ($g) { $l += "만든 그룹 지움: $g" } }
  return $l
}
function Start-Rollback($file) {
  $rb = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
  $script:LogFile = Join-Path $StateDir ('되돌림_{0}.log' -f (Get-Date -Format 'yyyyMMdd_HHmmss'))
  Write-Log "되돌리기 시작: $($file.Name)"
  function Try-Do($what, [scriptblock]$b) { try { & $b; Write-Log "  ✔ $what" } catch { Write-Log "  ✖ $what → $($_.Exception.Message)" } }
  if ($rb.AuditOn) { Try-Do '변경 기록 끄기' { Disable-K2Audit ([bool]$rb.AuditPolicyWasOn) $rb.AuditOldLog } }
  if ($rb.AgentInstalled) {
    Try-Do '백업 도우미 끄기' { Stop-Agent }
    Try-Do '로그인 자동 실행 지움' { Remove-ItemProperty -Path $RunKey -Name $RunName -ErrorAction SilentlyContinue }
    Try-Do '백업 설정 지움' { Remove-Item -LiteralPath $BkConfig -Force -ErrorAction SilentlyContinue; Remove-Item -LiteralPath $AgentScript -Force -ErrorAction SilentlyContinue }
  }
  if ($rb.GuestOff) { Try-Do 'Guest 다시 켬' { Enable-LocalUser -SID $rb.GuestOff } }
  foreach ($n in @($rb.FwDisabled)) { if ($n) { Try-Do "방화벽 규칙 다시 켬 $n" { Enable-NetFirewallRule -Name $n } } }
  if ($rb.FwCreated) { Try-Do '방화벽 규칙 지움' { Remove-NetFirewallRule -Name $FwRuleName } }
  elseif ($rb.FwOldIPs) { Try-Do '방화벽 허용 IP 복원' { Set-NetFirewallRule -Name $FwRuleName -RemoteAddress @($rb.FwOldIPs) } }
  if ($rb.ShareCreated) { Try-Do "공유 $($rb.ShareCreated) 지움" { Remove-SmbShare -Name $rb.ShareCreated -Force } }
  $created = @($rb.CreatedFolders)
  foreach ($p in $rb.AclBefore.PSObject.Properties) {
    if ($created -notcontains $p.Name -and (Test-Path -LiteralPath $p.Name)) {
      $sd = $p.Value; $path = $p.Name
      Try-Do "권한 복원 $path" { $acl = Get-Acl -LiteralPath $path; $acl.SetSecurityDescriptorSddlForm($sd); Set-Acl -LiteralPath $path -AclObject $acl }
    }
  }
  foreach ($f in @($created | Sort-Object { $_.Length } -Descending)) {
    if (-not $f -or -not (Test-Path -LiteralPath $f)) { continue }
    $left = @(Get-ChildItem -LiteralPath $f -Force -Recurse -File | Where-Object { $_.Name -ne $TestFile })
    if ($left.Count) { Write-Log "  · 파일이 있어 남김: $f ($($left.Count)개)" }
    else { Try-Do "폴더 지움 $f" { Remove-Item -LiteralPath $f -Recurse -Force } }
  }
  foreach ($m in @($rb.AddedMembers)) { if ($m) { $gp, $us = $m.Split('|'); if (@($rb.CreatedGroups) -notcontains $gp) { Try-Do "그룹에서 빼기 $us" { Remove-LocalGroupMember -Group $gp -Member $us } } } }
  foreach ($u in @($rb.CreatedUsers)) { if ($u) { Try-Do "계정 지움 $u" { Remove-LocalUser -Name $u } } }
  foreach ($g in @($rb.CreatedGroups)) { if ($g) { Try-Do "그룹 지움 $g" { Remove-LocalGroup -Name $g } } }
  Rename-Item -LiteralPath $file.FullName -NewName ($file.BaseName + '_되돌림완료.json')
  Write-Log '되돌리기 끝.'
}

# ───────────────────────── 화면 없이 계획만 ─────────────────────────
if ($PlanOnly) {
  [Console]::OutputEncoding = [Text.Encoding]::UTF8
  $pc = Get-PCInfo
  Write-Host ("PC: {0} / IP: {1} / {2}" -f $pc.Name, ($pc.IPs -join ', '), $pc.OS)
  Write-Host (Format-Plan (New-Plan (Get-DefaultConfig)))
  return
}

# ───────────────────────── 한번에 적용 (한번에_적용.bat) ─────────────────────────
# 인수인계 기준 기본값으로 바로 적용한다. 새 아이디 비밀번호는 자동으로 만들고,
# 끝난 뒤 창에 한 번만 보여 준다 (파일·로그에는 남기지 않음).
function New-ReadablePassword {
  $sets = @('ABCDEFGHJKLMNPQRSTUVWXYZ', 'abcdefghijkmnpqrstuvwxyz', '23456789')
  $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
  $b = New-Object byte[] 12; $rng.GetBytes($b)
  $all = $sets -join ''
  $chars = @($sets[0][$b[0] % 24], $sets[1][$b[1] % 24], $sets[2][$b[2] % 8])
  for ($i = 3; $i -lt 12; $i++) { $chars += $all[$b[$i] % $all.Length] }
  return ((-join $chars) + '!')
}

if ($BackupAgent) {
  # ── 백업 도우미 (트레이) ──
  Add-Type -AssemblyName System.Windows.Forms, System.Drawing
  $mtx = New-Object System.Threading.Mutex($false, 'Local\K2SharedBackupAgent')
  if (-not $mtx.WaitOne(0)) { return }   # 이미 떠 있으면 하나만
  $ni = New-Object Windows.Forms.NotifyIcon
  $ni.Icon = [Drawing.SystemIcons]::Shield; $ni.Text = 'K2 공유폴더 백업 도우미'; $ni.Visible = $true
  $menu = New-Object Windows.Forms.ContextMenuStrip
  $miState = $menu.Items.Add('상태 확인 중…'); $miState.Enabled = $false
  [void]$menu.Items.Add('-')
  $miNow = $menu.Items.Add('지금 백업')
  $miLog = $menu.Items.Add('백업 기록 보기')
  $miApp = $menu.Items.Add('설정 앱 열기 (백업 시각·위치 바꾸기)')
  [void]$menu.Items.Add('-')
  $miQuit = $menu.Items.Add('도우미 끄기 (다음 로그인 때 다시 켜짐)')
  $ni.ContextMenuStrip = $menu
  $script:bp = $null; $script:bpDue = $null

  function Update-AgentText {
    $c = Get-BkConfig
    if (-not $c) { $miState.Text = '백업 설정 없음'; return }
    if ($script:bp) { $miState.Text = '지금 백업 중…'; $ni.Text = 'K2 백업 도우미 · 백업 중'; return }
    $last = if ($c.LastRun) { ([datetime]$c.LastRun).ToString('MM-dd HH:mm') + ' ' + $c.LastResult } else { '아직 없음' }
    $nx = (Get-NextDue $c (Get-Date)).ToString('MM-dd HH:mm')
    $miState.Text = $(if ($c.On) { "다음 백업 $nx · 마지막 $last" } else { "자동 백업 꺼짐 · 마지막 $last" })
    $ni.Text = ('K2 백업 도우미 · ' + $(if ($c.On) { "다음 $nx" } else { '꺼짐' }))
  }
  function Start-AgentBackup($due) {
    if ($script:bp) { return }
    $c = Get-BkConfig; if (-not $c) { return }
    try { $script:bp = Start-BackupCopy $c.Target; $script:bpDue = $due } catch { $ni.ShowBalloonTip(8000, 'K2 백업 실패', $_.Exception.Message, 'Error') }
    Update-AgentText
  }
  $tick = {
    try {
      if ($script:bp) {
        if ($script:bp.HasExited) {
          $code = Complete-BackupCopy $script:bp $script:bpDue; $script:bp = $null; $script:bpDue = $null
          if ($code -ge 8) { $ni.ShowBalloonTip(10000, 'K2 백업 일부 실패', "robocopy 코드 $code. 트레이 아이콘 → 백업 기록 보기", 'Warning') }
        }
      } else {
        $c = Get-BkConfig
        if ($c -and $c.On) {
          $due = Get-LastDue $c (Get-Date)
          $done = if ($c.LastDue) { [datetime]$c.LastDue } else { [datetime]::MinValue }
          if ($done -lt $due) { Start-AgentBackup $due }
        }
      }
      Update-AgentText
    } catch { }
  }
  $timer = New-Object Windows.Forms.Timer; $timer.Interval = 30000; $timer.Add_Tick($tick)
  $first = New-Object Windows.Forms.Timer; $first.Interval = 60000   # 로그인 직후 1분 기다렸다가 첫 확인 (디스크 준비)
  $first.Add_Tick({ $first.Stop(); & $tick; $timer.Start() })
  $miNow.Add_Click({ Start-AgentBackup $null })
  $miLog.Add_Click({ if (Test-Path $BkLog) { Start-Process notepad.exe $BkLog } })
  $miApp.Add_Click({ Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$AgentScript`"" })
  $miQuit.Add_Click({ $timer.Stop(); $ni.Visible = $false; [Windows.Forms.Application]::Exit() })
  $ni.Add_DoubleClick({ Update-AgentText; $ni.ShowBalloonTip(5000, 'K2 공유폴더 백업', $miState.Text, 'Info') })
  Update-AgentText
  $first.Start()
  [Windows.Forms.Application]::Run()
  $ni.Dispose(); $mtx.ReleaseMutex()
  return
}

# ───────────────────────── 비밀번호를 한 번만 보여 주는 결과 창 ─────────────────────────
# [기록 복사]는 비밀번호를 뺀 내용만 복사한다 (대화방에 통째로 붙여 넣는 사고 방지)
function Get-RoleMap {
  $m = [ordered]@{ 'k2_read' = '팀 전체 보기용' }
  foreach ($f in $SharedDefaults.Keys) { $m[$SharedDefaults[$f]] = "$f 고치기용" }
  return $m
}
function Show-SecretWindow([string]$head, $plain, $role, [string]$tail) {
  Add-Type -AssemblyName System.Windows.Forms, System.Drawing
  $nl = "`r`n"
  $pwBlock = ''
  if ($plain -and $plain.Count) {
    $pwBlock = '■ 아이디와 비밀번호 (이 창을 닫으면 다시 볼 수 없습니다)' + $nl
    foreach ($k in $plain.Keys) { $pwBlock += ('  {0,-10}  {1,-14}  {2}' -f $k, $plain[$k], $role[$k]) + $nl }
    $pwBlock += $nl
  }
  $rf = New-Object Windows.Forms.Form; $rf.Text = 'K2 공유폴더 · 결과'; $rf.Size = New-Object Drawing.Size(780, 600); $rf.StartPosition = 'CenterScreen'; $rf.TopMost = $true
  $rf.Font = New-Object Drawing.Font('Malgun Gothic', 9.5); $rf.BackColor = [Drawing.Color]::White
  $warn = New-Object Windows.Forms.Label; $warn.Dock = 'Top'; $warn.Height = 58; $warn.Padding = New-Object Windows.Forms.Padding(14, 8, 14, 8)
  $warn.BackColor = [Drawing.Color]::FromArgb(254, 226, 226); $warn.ForeColor = [Drawing.Color]::FromArgb(153, 27, 27); $warn.Font = New-Object Drawing.Font('Malgun Gothic', 10, [Drawing.FontStyle]::Bold)
  $warn.Text = $(if ($pwBlock) { "⚠ 비밀번호는 대화방·단체방·메일·공유폴더에 올리지 마세요. 담당자에게 한 명씩 따로 알려 주세요.`n   [기록 복사]는 비밀번호를 뺀 내용만 복사합니다." } else { '결과입니다. [기록 복사]로 내용을 복사할 수 있습니다.' })
  $tb = New-Object Windows.Forms.TextBox; $tb.Multiline = $true; $tb.ReadOnly = $true; $tb.ScrollBars = 'Vertical'; $tb.Dock = 'Fill'; $tb.Font = New-Object Drawing.Font('Consolas', 10.5)
  $tb.Text = ($head.TrimEnd() + $nl + $nl + $pwBlock + $tail).Replace("`r`n", "`n").Replace("`n", $nl); $tb.BackColor = [Drawing.Color]::FromArgb(248, 250, 252)
  $script:SafeText = ($head.TrimEnd() + $nl + $nl + $tail).Replace("`r`n", "`n").Replace("`n", $nl)
  $bp = New-Object Windows.Forms.FlowLayoutPanel; $bp.Dock = 'Bottom'; $bp.Height = 56; $bp.FlowDirection = 'RightToLeft'; $bp.Padding = New-Object Windows.Forms.Padding(12)
  $bClose = New-Object Windows.Forms.Button; $bClose.Text = '닫기'; $bClose.Size = New-Object Drawing.Size(100, 32); $bClose.Add_Click({ $rf.Close() })
  $bCopy = New-Object Windows.Forms.Button; $bCopy.Text = '기록 복사 (비밀번호 빼고)'; $bCopy.Size = New-Object Drawing.Size(200, 32)
  $bCopy.Add_Click({ [Windows.Forms.Clipboard]::SetText($script:SafeText); $bCopy.Text = '복사됨 (비밀번호 없음)' })
  $bp.Controls.Add($bClose); $bp.Controls.Add($bCopy)
  $rf.Controls.Add($tb); $rf.Controls.Add($warn); $rf.Controls.Add($bp)
  $script:HasPw = [bool]$pwBlock
  $rf.Add_Shown({ $tb.SelectionStart = 0; $tb.SelectionLength = 0; $bClose.Focus() })   # 전체 선택된 채로 열리지 않게 (통째 복사 방지)
  $rf.Add_FormClosing({ if ($script:HasPw -and [Windows.Forms.MessageBox]::Show($rf, '비밀번호를 담당자에게 따로 전할 수 있게 옮겨 적었나요? 닫으면 다시 볼 수 없습니다.', '닫기', 'YesNo', 'Warning') -ne 'Yes') { $_.Cancel = $true } })
  [void]$rf.ShowDialog()
  $tb.Clear(); $script:SafeText = $null
}
function Format-TestHead([string]$test) {
  $h = "자체 시험: $test"
  if (@($script:LastTestFails).Count) { $h += "`r`n■ 자체 시험에서 안 된 것 (자세한 내용: $StateDir 의 최근 로그)"; foreach ($f in $script:LastTestFails) { $h += "`r`n  ✖ $f" } }
  return $h
}

# ───────────────────────── 비밀번호 새로 만들기 ─────────────────────────
function Get-K2Accounts { @(Get-LocalUser -ErrorAction SilentlyContinue | Where-Object { $_.Description -eq 'K2 공유폴더 접속용' } | Sort-Object Name) }
function Start-PwReset($owner) {
  $acc = Get-K2Accounts
  if (-not $acc.Count) { [void][Windows.Forms.MessageBox]::Show($owner, '이 앱이 만든 K2 계정이 없습니다.', '비밀번호 새로 만들기'); return }
  $names = ($acc | ForEach-Object { $_.Name }) -join ', '
  $q = "아래 계정의 비밀번호를 모두 새로 만듭니다.`n$names`n`n예전 비밀번호는 바로 못 쓰게 됩니다. 팀원 PC에 저장해 둔 비밀번호도 다시 넣어야 합니다.`n진행할까요?"
  if ($script:DryRun) { Write-Host "[미리보기] $q"; return }
  if ([Windows.Forms.MessageBox]::Show($owner, $q, '비밀번호 새로 만들기', 'OKCancel', 'Warning') -ne 'OK') { return }
  $plain = [ordered]@{}; $failed = @()
  foreach ($a in $acc) {
    try {
      $t = New-ReadablePassword
      $ss = New-Object System.Security.SecureString; foreach ($ch in $t.ToCharArray()) { $ss.AppendChar($ch) }; $ss.MakeReadOnly()
      Set-LocalUser -Name $a.Name -Password $ss; $plain[$a.Name] = $t
    } catch { $failed += "$($a.Name): $($_.Exception.Message)" }
  }
  if (-not (Test-Path $StateDir)) { New-Item -ItemType Directory -Path $StateDir | Out-Null }
  Add-Content -LiteralPath (Join-Path $StateDir '비밀번호_변경.log') -Encoding UTF8 -Value ("{0}  새로 만든 계정: {1}{2}" -f (Get-Date -Format 's'), (@($plain.Keys) -join ', '), $(if ($failed) { '  실패: ' + ($failed -join '; ') } else { '' }))
  $head = "비밀번호를 새로 만들었습니다 ($($plain.Count)개)" + $(if ($failed) { "`r`n✖ 못 바꾼 계정: " + ($failed -join '; ') } else { '' })
  $tail = "■ 팀원 PC에 예전 비밀번호가 저장돼 있으면`r`n  제어판 → 자격 증명 관리자 → Windows 자격 증명에서 $env:COMPUTERNAME 항목을 지우고, \\$env:COMPUTERNAME\K2-Shared 를 다시 열어 새 비밀번호를 넣으세요."
  Show-SecretWindow $head $plain (Get-RoleMap) $tail
  $plain.Clear()
}

if ($ResetPw) {
  Add-Type -AssemblyName System.Windows.Forms, System.Drawing
  Start-PwReset $null
  return
}

if ($Auto) {
  Add-Type -AssemblyName System.Windows.Forms, System.Drawing
  try { $Host.UI.RawUI.WindowTitle = 'K2 공유폴더 · 한번에 적용' } catch { }
  $cfg = Get-DefaultConfig
  $plan = New-Plan $cfg
  Write-Host ''
  Write-Host '  K2 공유폴더 · 한번에 적용' -ForegroundColor Cyan
  Write-Host '  인수인계 기준 기본값으로 아래 내용을 적용합니다.' -ForegroundColor Gray
  Write-Host ''
  Write-Host (Format-Plan $plan)
  if ($plan.Errors.Count) {
    [void][Windows.Forms.MessageBox]::Show("적용할 수 없습니다.`n`n" + ($plan.Errors -join "`n") + "`n`n이미 적용된 PC라면 다시 할 필요 없습니다. 바꿀 것은 실행.bat 에서, 비밀번호는 비밀번호_새로만들기.bat 으로 하세요.", 'K2 공유폴더 · 한번에 적용', 'OK', 'Warning')
    return
  }
  $wtxt = if ($plan.Warnings.Count) { "`n`n확인할 것:`n· " + ($plan.Warnings -join "`n· ") } else { '' }
  $q = "인수인계 기준 기본값으로 공유폴더를 한 번에 설정합니다.`n`n" +
       "· 폴더: C:\K2-Shared (00~09), C:\K2-Restricted, C:\K2-Backup`n" +
       "· 아이디: 보기용 k2_read + 폴더별 고치기용 k2_plc … k2_vision (ST2 = k2_st2)`n" +
       "· 접속 허용 PC: " + ($cfg.IPs -join ', ') + "`n" +
       "· 백업: 매일 $($cfg.BackupTime), $($cfg.BackupDest) (앱 백업 도우미가 직접, 스케줄러 안 씀)`n" +
    "· 변경 기록: 켬 (누가 언제 무엇을 올리고 고쳤는지, 앱 8단계 '변경 기록'에서 봄)`n" +
       "· 새 아이디 비밀번호는 자동으로 만들어 끝에 한 번만 보여 줍니다." + $wtxt +
       "`n`n바꾸고 싶은 게 있으면 [취소]하고 실행.bat 으로 고르세요.`n진행할까요? (나중에 실행.bat → [되돌리기] 가능)"
  if ($script:DryRun) { Write-Host "[미리보기] 확인 창 내용:`n$q"; Write-Host '[미리보기] 여기서 멈춤 — 아무것도 바꾸지 않았습니다.'; return }
  if ([Windows.Forms.MessageBox]::Show($q, 'K2 공유폴더 · 한번에 적용', 'OKCancel', 'Question') -ne 'OK') { Write-Host '취소했습니다.'; return }

  $plain = [ordered]@{}
  foreach ($st in $plan.Steps) {
    if ($st.Kind -eq 'User' -and $st.A.New) {
      $pwText = New-ReadablePassword
      $ss = New-Object System.Security.SecureString; foreach ($ch in $pwText.ToCharArray()) { $ss.AppendChar($ch) }; $ss.MakeReadOnly()
      $script:Pw[$st.A.Name] = $ss; $plain[$st.A.Name] = $pwText
    }
  }
  $ok = Start-Apply $plan
  $test = '(적용이 중간에 멈춰 시험 안 함)'
  if ($ok) {
    $wf = $OwnerFolders | Where-Object { $cfg.Writers[$_] -and $script:Pw[$cfg.Writers[$_]] } | Select-Object -First 1
    $test = Start-SelfTest $cfg.ShareName $plan.Readers[0] $(if ($wf) { $cfg.Writers[$wf] } else { '' }) $wf
  }

  # 결과 창: 비밀번호는 여기서 한 번만 보여 준다 ([기록 복사]는 비밀번호 빼고)
  $head = $(if ($ok) { '적용 완료' } else { '적용이 중간에 멈췄습니다. 아래 검은 창의 ✖ 줄을 확인하세요.' }) + "`r`n" + (Format-TestHead $test) + "`r`n`r`n팀원이 여는 주소:  \\$env:COMPUTERNAME\$($cfg.ShareName)"
  $role = Get-RoleMap
  foreach ($f in $OwnerFolders) { $w = $cfg.Writers[$f]; if ($w) { $role[$w] = "$f 고치기용" } }
  $tail = ''
  if (Test-Path -LiteralPath $RecordFile) { $tail += "■ 인수인계 문서 10번 기록`r`n" + (Get-Content -LiteralPath $RecordFile -Raw -Encoding UTF8) + "`r`n" }
  $tail += "■ 백업: 화면 오른쪽 아래 트레이의 방패 아이콘이 백업 도우미입니다 (오른쪽 클릭 → 지금 백업·기록 보기)`r`n"
  $tail += "■ 변경 기록: 실행.bat → 8단계 '변경 기록'`r`n"
  $tail += "■ 남은 일: 허용한 PC와 허용 안 한 PC에서 위 주소를 열어 보기 (방화벽 확인)"
  Show-SecretWindow $head $plain $role $tail
  $plain.Clear()
  return
}

# ═════════════════════════ 화면 ═════════════════════════
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
try { Add-Type -Namespace K2 -Name Dpi -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();' -ErrorAction Stop; [void][K2.Dpi]::SetProcessDPIAware() } catch { }
[System.Windows.Forms.Application]::EnableVisualStyles()

$CL = @{
  Bg = [Drawing.Color]::FromArgb(248, 250, 252); Card = [Drawing.Color]::White; Side = [Drawing.Color]::FromArgb(17, 24, 39)
  SideTxt = [Drawing.Color]::FromArgb(156, 163, 175); SideSel = [Drawing.Color]::FromArgb(31, 41, 55)
  Accent = [Drawing.Color]::FromArgb(37, 99, 235); Txt = [Drawing.Color]::FromArgb(17, 24, 39); Sub = [Drawing.Color]::FromArgb(100, 116, 139)
  Line = [Drawing.Color]::FromArgb(226, 232, 240); Warn = [Drawing.Color]::FromArgb(180, 83, 9); WarnBg = [Drawing.Color]::FromArgb(255, 247, 237)
  Bad = [Drawing.Color]::FromArgb(185, 28, 28); Ok = [Drawing.Color]::FromArgb(21, 128, 61)
}
$FontName = 'Malgun Gothic'
$FT = @{
  Base = New-Object Drawing.Font($FontName, 9.5); Bold = New-Object Drawing.Font($FontName, 9.5, [Drawing.FontStyle]::Bold)
  H1 = New-Object Drawing.Font($FontName, 15, [Drawing.FontStyle]::Bold); Small = New-Object Drawing.Font($FontName, 8.5)
  Nav = New-Object Drawing.Font($FontName, 10); Mono = New-Object Drawing.Font('Consolas', 9.5)
}

function New-Label($text, $font = $FT.Base, $color = $CL.Txt) {
  $l = New-Object Windows.Forms.Label; $l.Text = $text; $l.Font = $font; $l.ForeColor = $color; $l.AutoSize = $true
  $l.Margin = New-Object Windows.Forms.Padding(0, 6, 12, 6); return $l
}
function New-Button($text, [bool]$primary = $false) {
  $b = New-Object Windows.Forms.Button; $b.Text = $text; $b.Font = $FT.Bold; $b.FlatStyle = 'Flat'; $b.AutoSize = $true
  $b.MinimumSize = New-Object Drawing.Size(104, 36); $b.Padding = New-Object Windows.Forms.Padding(10, 2, 10, 2); $b.Cursor = 'Hand'
  $b.Margin = New-Object Windows.Forms.Padding(0, 0, 8, 0)
  if ($primary) { $b.BackColor = $CL.Accent; $b.ForeColor = [Drawing.Color]::White; $b.FlatAppearance.BorderSize = 0 }
  else { $b.BackColor = [Drawing.Color]::White; $b.ForeColor = $CL.Txt; $b.FlatAppearance.BorderColor = $CL.Line }
  # 못 누르는 버튼은 회색으로 보이게
  $b.Tag = @{ Bg = $b.BackColor; Fg = $b.ForeColor; Border = $b.FlatAppearance.BorderSize }
  $b.Add_EnabledChanged({
    if ($this.Enabled) { $this.BackColor = $this.Tag.Bg; $this.ForeColor = $this.Tag.Fg; $this.FlatAppearance.BorderSize = $this.Tag.Border }
    else { $this.BackColor = [Drawing.Color]::FromArgb(241, 245, 249); $this.ForeColor = [Drawing.Color]::FromArgb(148, 163, 184); $this.FlatAppearance.BorderSize = 0 }
  })
  return $b
}
function New-Grid([int]$cols) {
  $t = New-Object Windows.Forms.TableLayoutPanel; $t.ColumnCount = $cols; $t.AutoSize = $true; $t.AutoSizeMode = 'GrowAndShrink'
  $t.Dock = 'Top'; $t.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 12); return $t
}
function New-Note($text, [bool]$warn = $false) {
  $p = New-Object Windows.Forms.FlowLayoutPanel; $p.Dock = 'Top'; $p.AutoSize = $true; $p.AutoSizeMode = 'GrowAndShrink'; $p.WrapContents = $false; $p.Padding = New-Object Windows.Forms.Padding(12, 10, 12, 10)
  $p.BackColor = $(if ($warn) { $CL.WarnBg } else { [Drawing.Color]::FromArgb(239, 246, 255) }); $p.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 12)
  $l = New-Label $text $FT.Base $(if ($warn) { $CL.Warn } else { [Drawing.Color]::FromArgb(30, 64, 175) }); $l.MaximumSize = New-Object Drawing.Size(730, 0); $l.Margin = New-Object Windows.Forms.Padding(0)
  $p.Controls.Add($l); $p.Tag = $l; return $p
}
# 화면 맨 위 '이 단계에서 하는 일' 안내 상자
function New-Help([string]$text) {
  $p = New-Object Windows.Forms.FlowLayoutPanel; $p.Dock = 'Top'; $p.AutoSize = $true; $p.AutoSizeMode = 'GrowAndShrink'; $p.WrapContents = $false; $p.FlowDirection = 'TopDown'
  $p.Padding = New-Object Windows.Forms.Padding(14, 10, 14, 10); $p.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 16); $p.BackColor = [Drawing.Color]::FromArgb(241, 245, 249)
  $t = New-Label '이 단계에서 하는 일' $FT.Bold $CL.Accent; $t.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 4)
  $l = New-Label $text $FT.Base $CL.Txt; $l.MaximumSize = New-Object Drawing.Size(730, 0); $l.Margin = New-Object Windows.Forms.Padding(0)
  $p.Controls.Add($t); $p.Controls.Add($l); return $p
}
# 항목 아래 작은 설명
function New-Desc([string]$text, [int]$left = 24) {
  $l = New-Label $text $FT.Small $CL.Sub; $l.MaximumSize = New-Object Drawing.Size(700, 0); $l.Margin = New-Object Windows.Forms.Padding($left, 0, 0, 10); return $l
}
$Tip = New-Object Windows.Forms.ToolTip; $Tip.AutoPopDelay = 15000; $Tip.InitialDelay = 300

$form = New-Object Windows.Forms.Form
$form.Text = "K2 공유폴더 설정  ·  $AppVersion" + $(if ($script:DryRun) { '  ·  미리보기 모드 (아무것도 바꾸지 않음)' } else { '' })
$form.AutoScaleMode = 'Dpi'; $form.AutoScaleDimensions = New-Object Drawing.SizeF(96, 96)
$wa = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea; $form.Size = New-Object Drawing.Size([Math]::Min(1120, $wa.Width - 20), [Math]::Min(900, $wa.Height - 20)); $form.MinimumSize = New-Object Drawing.Size(960, 640)
$form.StartPosition = 'CenterScreen'; $form.BackColor = $CL.Bg; $form.Font = $FT.Base

# 왼쪽 단계 목록
$side = New-Object Windows.Forms.Panel; $side.Dock = 'Left'; $side.Width = 230; $side.BackColor = $CL.Side; $side.Padding = New-Object Windows.Forms.Padding(0, 20, 0, 0)
$brand = New-Object Windows.Forms.Label; $brand.Text = "K2 공유폴더`n설정"; $brand.Font = New-Object Drawing.Font($FontName, 13, [Drawing.FontStyle]::Bold)
$brand.ForeColor = [Drawing.Color]::White; $brand.Dock = 'Top'; $brand.Height = 74; $brand.Padding = New-Object Windows.Forms.Padding(22, 0, 0, 0)
$modeTag = New-Object Windows.Forms.Label; $modeTag.Dock = 'Bottom'; $modeTag.Height = 54; $modeTag.Padding = New-Object Windows.Forms.Padding(22, 0, 10, 14); $modeTag.Font = $FT.Small
$modeTag.TextAlign = 'BottomLeft'
if ($script:DryRun) { $modeTag.Text = "● 미리보기 모드`n바꾸는 기능은 꺼져 있음"; $modeTag.ForeColor = [Drawing.Color]::FromArgb(251, 191, 36) }
else { $modeTag.Text = "● 관리자 권한으로 실행 중`n$MeName"; $modeTag.ForeColor = [Drawing.Color]::FromArgb(74, 222, 128) }
$navHost = New-Object Windows.Forms.FlowLayoutPanel; $navHost.Dock = 'Fill'; $navHost.FlowDirection = 'TopDown'; $navHost.WrapContents = $false; $navHost.BackColor = $CL.Side

# 본문
$main = New-Object Windows.Forms.Panel; $main.Dock = 'Fill'; $main.BackColor = $CL.Bg
$header = New-Object Windows.Forms.Panel; $header.Dock = 'Top'; $header.Height = 86; $header.Padding = New-Object Windows.Forms.Padding(32, 22, 32, 0); $header.BackColor = $CL.Bg
$hTitle = New-Object Windows.Forms.Label; $hTitle.Font = $FT.H1; $hTitle.ForeColor = $CL.Txt; $hTitle.Dock = 'Top'; $hTitle.Height = 34
$hSub = New-Object Windows.Forms.Label; $hSub.Font = $FT.Base; $hSub.ForeColor = $CL.Sub; $hSub.Dock = 'Top'; $hSub.Height = 24
$header.Controls.Add($hSub); $header.Controls.Add($hTitle)

$footer = New-Object Windows.Forms.Panel; $footer.Dock = 'Bottom'; $footer.Height = 64; $footer.BackColor = [Drawing.Color]::White; $footer.Padding = New-Object Windows.Forms.Padding(32, 14, 32, 14)
$footLine = New-Object Windows.Forms.Panel; $footLine.Dock = 'Top'; $footLine.Height = 1; $footLine.BackColor = $CL.Line
$btnPrev = New-Button '← 이전'; $btnNext = New-Button '다음 →' $true
$footBtns = New-Object Windows.Forms.FlowLayoutPanel; $footBtns.Dock = 'Right'; $footBtns.AutoSize = $true; $footBtns.WrapContents = $false
$footBtns.Controls.Add($btnPrev); $footBtns.Controls.Add($btnNext)
$footInfo = New-Label '' $FT.Small $CL.Sub; $footInfo.Dock = 'Left'; $footInfo.AutoSize = $false; $footInfo.Width = 520; $footInfo.TextAlign = 'MiddleLeft'
$footer.Controls.Add($footInfo); $footer.Controls.Add($footBtns); $footer.Controls.Add($footLine)

$body = New-Object Windows.Forms.Panel; $body.Dock = 'Fill'; $body.Padding = New-Object Windows.Forms.Padding(32, 4, 32, 16); $body.BackColor = $CL.Bg
$main.Controls.Add($body); $main.Controls.Add($footer); $main.Controls.Add($header)

$pages = New-Object System.Collections.ArrayList
function New-Page($title, $sub, $nav) {
  $card = New-Object Windows.Forms.Panel; $card.Dock = 'Fill'; $card.BackColor = $CL.Card; $card.Padding = New-Object Windows.Forms.Padding(24, 20, 24, 16); $card.AutoScroll = $true; $card.Visible = $false
  $card.Tag = @{ Title = $title; Sub = $sub; Nav = $nav }
  $body.Controls.Add($card); [void]$pages.Add($card); return $card
}
# 위에서부터 쌓도록 역순 추가 도우미
function Add-Top($parent, [object[]]$ctrls) {
  $st = $parent.Tag.Stack
  if (-not $st) {
    $st = New-Object Windows.Forms.TableLayoutPanel; $st.ColumnCount = 1; $st.Dock = 'Top'; $st.AutoSize = $true; $st.AutoSizeMode = 'GrowAndShrink'
    [void]$st.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))
    $parent.Controls.Add($st); $parent.Tag.Stack = $st
  }
  foreach ($c in $ctrls) { $st.Controls.Add($c) }
}

$pc = Get-PCInfo

# ── 1. 이 PC ──
$p1 = New-Page '이 PC' '공유폴더를 만들 PC 정보입니다. 자동으로 읽었으니 확인만 하세요.' 'PC 정보 확인'
$h1 = New-Help ("이 앱은 이 PC에 팀 공유폴더를 만들어 줍니다. 다 만들면 팀원들은 자기 PC의 파일 탐색기 주소창에 \\$($pc.Name)\K2-Shared 를 쳐서 파일을 보고 올립니다.`n" +
  "왼쪽 1~5단계에서 '누가 들어올지, 누가 고칠지, 어느 PC를 받을지, 백업을 어디에 할지'를 고르고, 6단계에서 실제로 설정합니다. 6단계 [적용] 전까지는 아무것도 바뀌지 않습니다.")
$g1 = New-Grid 2; [void]$g1.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute', 150))); [void]$g1.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))
$rows1 = @(
  @('PC 이름', $pc.Name), @('IP 주소', $(if ($pc.IPs.Count) { $pc.IPs -join ',  ' } else { '(찾지 못함)' })), @('Windows', $pc.OS), @('실행 계정', $pc.User),
  @('공유 경로', ("\\{0}\K2-Shared  →  {1}" -f $pc.Name, $Root)), @('공유 안 함', "$Restricted (본인만),  $BackupBase (관리자만)")
)
$g1.ColumnCount = 3; [void]$g1.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('AutoSize')))
$g1.ColumnStyles[1].SizeType = 'Absolute'; $g1.ColumnStyles[1].Width = 380
$desc1 = @{ '공유 경로' = '팀원이 여는 주소 → 실제 폴더'; '공유 안 함' = '팀원에게 안 보이는 폴더'; 'IP 주소' = '이 PC의 네트워크 주소'; '실행 계정' = '지금 이 앱을 켠 계정' }
$r = 0; foreach ($row in $rows1) {
  $g1.Controls.Add((New-Label $row[0] $FT.Base $CL.Sub), 0, $r); $g1.Controls.Add((New-Label $row[1] $FT.Bold), 1, $r)
  if ($desc1.ContainsKey($row[0])) { $g1.Controls.Add((New-Label $desc1[$row[0]] $FT.Small $CL.Sub), 2, $r) }; $r++ }
$n1 = New-Note "개발 폴더(바탕화면 K2-Smart-Factory-AGENTS)와 .codex 는 공유하지 않고, Git 은 전혀 건드리지 않습니다."
Add-Top $p1 @($h1, $g1, $n1)
if (-not $IsAdmin) { Add-Top $p1 @((New-Note '관리자 권한이 아니라서 화면과 미리보기만 됩니다. 실제 적용은 실행.bat 으로 여세요.' $true)) }

# ── 2. 계정 방식 ──
$p2 = New-Page '계정 방식' '팀원이 공유폴더를 열 때 넣을 아이디를 어떻게 나눌지 고릅니다.' '누가 어떤 아이디로 들어올지'
$h2 = New-Help ("팀원이 공유폴더를 처음 열면 Windows가 아이디와 비밀번호를 묻습니다. 그 아이디(계정)를 이 PC에 만들어 두는 단계입니다.`n" +
  "잘 모르겠으면 위쪽 '공용 읽기 계정'을 그대로 두세요. 비밀번호는 6단계 [적용] 때 묻습니다.")
$rbShared = New-Object Windows.Forms.RadioButton; $rbShared.Text = '공용 읽기 계정 1개 + 폴더별 쓰기 계정'; $rbShared.Font = $FT.Bold; $rbShared.AutoSize = $true; $rbShared.Checked = $true
$rbShared.Margin = New-Object Windows.Forms.Padding(0, 4, 0, 0)
$lbShared = New-Label ("팀 전체가 '보기용 아이디' 하나를 같이 쓰고, 폴더 담당자만 '고치기용 아이디'를 따로 받습니다. 아이디 수가 적어 관리가 쉽습니다.`n" +
  "예) 모두 k2_read 로 열어 보기만 하고, PLC 담당은 k2_plc 로 들어와 01_PLC 에 파일을 올림") $FT.Base $CL.Sub
$lbShared.MaximumSize = New-Object Drawing.Size(760, 0)
$lbShared.Margin = New-Object Windows.Forms.Padding(20, 2, 0, 6)
$gShared = New-Grid 2; $gShared.Margin = New-Object Windows.Forms.Padding(20, 0, 0, 18)
[void]$gShared.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute', 130))); [void]$gShared.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute', 240)))
$tbRead = New-Object Windows.Forms.TextBox; $tbRead.Text = 'k2_read'; $tbRead.Width = 220; $tbRead.Margin = New-Object Windows.Forms.Padding(0, 3, 0, 3)
$gShared.ColumnCount = 3; [void]$gShared.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('AutoSize')))
$gShared.Controls.Add((New-Label '보기용 아이디' $FT.Base $CL.Sub), 0, 0); $gShared.Controls.Add($tbRead, 1, 0)
$gShared.Controls.Add((New-Label '팀 전체가 같이 쓰는 아이디 (영문·숫자)' $FT.Small $CL.Sub), 2, 0)

$rbPerson = New-Object Windows.Forms.RadioButton; $rbPerson.Text = '사람별 계정'; $rbPerson.Font = $FT.Bold; $rbPerson.AutoSize = $true
$lbPerson = New-Label ("사람마다 자기 아이디가 하나씩 있습니다. 모두 볼 수 있고, 자기가 맡은 폴더만 고칩니다. 누가 무엇을 바꿨는지 구분됩니다.`n" +
  "예) dan, minsu … 를 한 줄씩 적고, 3단계에서 폴더마다 누구인지 고름") $FT.Base $CL.Sub
$lbPerson.MaximumSize = New-Object Drawing.Size(760, 0)
$lbPerson.Margin = New-Object Windows.Forms.Padding(20, 2, 0, 6)
$gPerson = New-Grid 2; $gPerson.Margin = New-Object Windows.Forms.Padding(20, 0, 0, 12)
[void]$gPerson.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute', 130))); [void]$gPerson.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute', 240)))
$tbPeople = New-Object Windows.Forms.TextBox; $tbPeople.Multiline = $true; $tbPeople.Width = 220; $tbPeople.Height = 80; $tbPeople.ScrollBars = 'Vertical'; $tbPeople.Text = "dan"
$tbPeople.Margin = New-Object Windows.Forms.Padding(0, 3, 0, 3)
$lPeople = New-Label "아이디 목록`n(한 줄에 하나)" $FT.Base $CL.Sub
$gPerson.Controls.Add($lPeople, 0, 0); $gPerson.Controls.Add($tbPeople, 1, 0)
$n2 = New-Note '비밀번호는 6단계 [적용] 때 새 아이디마다 한 번씩 묻습니다. 정한 비밀번호는 그 사람에게 따로 알려 주세요. 파일·로그에는 남지 않고, 이미 있는 아이디의 비밀번호는 바꾸지 않습니다.'
Add-Top $p2 @($h2, $rbShared, $lbShared, $gShared, $rbPerson, $lbPerson, $gPerson, $n2)

# ── 3. 폴더 담당 ──
$p3 = New-Page '폴더별 담당' '폴더마다 파일을 올리고 고칠 수 있는 아이디를 고릅니다.' '폴더마다 고칠 수 있는 사람'
$h3 = New-Help ("팀원은 모든 폴더를 열어 볼 수 있습니다. 여기서는 폴더마다 '파일을 올리고, 고치고, 지울 수 있는 아이디' 하나를 고릅니다.`n" +
  "예) 05_ST2 에 Dan 아이디를 고르면, Dan만 그 폴더를 고치고 나머지는 보기만 합니다. 00·08·09 는 관리자만 올립니다.")
$FolderUse = @{
  '00_공통자료' = '팀 공통 문서·회의 자료'; '01_PLC' = 'PLC 래더·설정'; '02_Python_MAIN' = 'MAIN Python 프로그램'; '03_HMI' = 'HMI 화면·설정'
  '04_ST1_Robot' = 'ST1 로봇 프로그램'; '05_ST2' = 'ST2 자료 (Dan)'; '06_ST3_Gateway' = 'ST3 Gateway 자료'; '07_Vision' = '비전 모델·설정'
  '08_공개용소스' = '공개용 소스 ZIP만'; '09_설치파일' = '설치 프로그램'
}
$g3 = New-Grid 4
foreach ($w in @(170, 190, 245)) { [void]$g3.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute', $w))) }; [void]$g3.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))
$g3.Controls.Add((New-Label '폴더' $FT.Bold $CL.Sub), 0, 0); $g3.Controls.Add((New-Label '넣는 것' $FT.Bold $CL.Sub), 1, 0)
$g3.Controls.Add((New-Label '고칠 수 있는 아이디' $FT.Bold $CL.Sub), 2, 0); $g3.Controls.Add((New-Label '다른 팀원' $FT.Bold $CL.Sub), 3, 0)
$Combos = @{}
$r = 1
foreach ($f in $Folders) {
  $g3.Controls.Add((New-Label $f $FT.Bold), 0, $r)
  $g3.Controls.Add((New-Label $FolderUse[$f] $FT.Base $CL.Sub), 1, $r)
  if ($OwnerFolders -contains $f) {
    $cb = New-Object Windows.Forms.ComboBox; $cb.DropDownStyle = 'DropDown'; $cb.Width = 220; $cb.Margin = New-Object Windows.Forms.Padding(0, 3, 0, 3)
    $Tip.SetToolTip($cb, "$f 폴더를 고칠 수 있는 아이디. 목록에서 고르거나 직접 입력. 비우면 관리자만.")
    $Combos[$f] = $cb; $g3.Controls.Add($cb, 2, $r)
  } else { $g3.Controls.Add((New-Label '관리자만' $FT.Base $CL.Sub), 2, $r) }
  $g3.Controls.Add((New-Label '보기만' $FT.Base $CL.Sub), 3, $r); $r++
}
$n3 = New-Note '칸을 비우면 그 폴더는 관리자만 고칩니다. 한 아이디가 여러 폴더를 맡아도 됩니다. 목록에 없는 이름은 칸에 직접 쓰면 됩니다.'
Add-Top $p3 @($h3, $g3, $n3)

function Update-Combos([bool]$reset) {
  $people = @($tbPeople.Lines | ForEach-Object { $_.Trim() } | Where-Object { $_ })
  foreach ($f in $OwnerFolders) {
    $cb = $Combos[$f]; $cur = $cb.Text; $cb.Items.Clear()
    if ($rbShared.Checked) { [void]$cb.Items.AddRange(@($SharedDefaults.Values | Sort-Object -Unique)) } else { [void]$cb.Items.AddRange($people) }
    if ($reset) {
      if ($rbShared.Checked) { $cb.Text = $SharedDefaults[$f] }
      else { $cb.Text = $(if ($f -eq '05_ST2' -and $people -contains 'dan') { 'dan' } else { '' }) }
    } else { $cb.Text = $cur }
  }
  $gShared.Enabled = $rbShared.Checked; $gPerson.Enabled = $rbPerson.Checked
}
$rbShared.Add_CheckedChanged({ Update-Combos $true })
$tbPeople.Add_Leave({ Update-Combos $false })
Update-Combos $true

# ── 4. 접속 허용 PC ──
$p4 = New-Page '접속 허용 PC' '공유폴더에 들어올 수 있는 PC를 고릅니다.' '들어올 수 있는 PC'
$h4 = New-Help ("체크한 PC에서만 공유폴더에 접속할 수 있게 방화벽(외부 접속을 막는 Windows 기능)에 적어 둡니다. [켜진 PC 찾기]로 지금 네트워크에 켜진 PC를 찾아 고를 수 있습니다.`n" +
  "체크 안 한 PC는 아이디·비밀번호를 알아도 못 들어옵니다. 팀원이 쓰는 PC만 체크하세요.")
# 허용 PC 목록: 체크 | 설명 | 지금 상태 (켜진 PC 찾기 결과)
$clb = New-Grid 3; $clb.Margin = New-Object Windows.Forms.Padding(0)
[void]$clb.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute', 160))); [void]$clb.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100))); [void]$clb.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute', 210)))
$clbBox = New-Object Windows.Forms.Panel; $clbBox.Height = 176; $clbBox.Dock = 'Top'; $clbBox.AutoScroll = $true; $clbBox.BorderStyle = 'FixedSingle'
$clbBox.Padding = New-Object Windows.Forms.Padding(8, 6, 8, 6); $clbBox.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 12); $clbBox.Controls.Add($clb)
$IpChecks = New-Object System.Collections.ArrayList; $IpRows = @{}; $script:IpRowNo = 0
function Add-IpRow([string]$ip, [string]$label, [bool]$on) {
  $ck = New-Object Windows.Forms.CheckBox; $ck.Text = $ip; $ck.Checked = $on; $ck.AutoSize = $true; $ck.Font = $FT.Bold; $ck.Cursor = 'Hand'
  $ck.Margin = New-Object Windows.Forms.Padding(3, 1, 0, 1)
  $lb = New-Label $label $FT.Base $CL.Sub; $lb.Margin = New-Object Windows.Forms.Padding(0, 3, 0, 1)
  $stl = New-Label '' $FT.Small $CL.Sub; $stl.Margin = New-Object Windows.Forms.Padding(0, 4, 0, 1)
  $clb.Controls.Add($ck, 0, $script:IpRowNo); $clb.Controls.Add($lb, 1, $script:IpRowNo); $clb.Controls.Add($stl, 2, $script:IpRowNo); $script:IpRowNo++
  [void]$IpChecks.Add($ck); $IpRows[$ip] = @{ Ck = $ck; Lb = $lb; St = $stl }
}
foreach ($k in $KnownPCs) { if ($pc.IPs -notcontains $k.IP) { Add-IpRow $k.IP $k.Label ([bool]$k.On) } }

$scanRow = New-Object Windows.Forms.FlowLayoutPanel; $scanRow.AutoSize = $true; $scanRow.WrapContents = $false; $scanRow.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 6)
$btnScan = New-Button '같은 네트워크에서 켜진 PC 찾기' $true
$scanState = New-Label '버튼을 누르면 이 PC와 같은 네트워크(같은 앞 세 자리 주소)에서 지금 켜진 PC를 찾아 목록에 보여 줍니다. 10초쯤 걸립니다.' $FT.Small $CL.Sub
$scanState.Margin = New-Object Windows.Forms.Padding(4, 10, 0, 0); $scanState.MaximumSize = New-Object Drawing.Size(500, 0)
$scanRow.Controls.Add($btnScan); $scanRow.Controls.Add($scanState)
$Tip.SetToolTip($btnScan, '같은 네트워크의 주소 254개에 응답을 요청하고, 최근에 통신한 PC 목록도 함께 봅니다. 아무것도 바꾸지 않습니다.')

function ConvertTo-IpNum([string]$ip) { $o = $ip.Split('.'); return ([int64]$o[0] * 16777216 + [int64]$o[1] * 65536 + [int64]$o[2] * 256 + [int64]$o[3]) }
$btnScan.Add_Click({
  $btnScan.Enabled = $false; $form.Cursor = 'WaitCursor'
  try {
    $prefixes = @($pc.IPs | Where-Object { $_ -match '^\d+\.\d+\.\d+\.\d+$' } | ForEach-Object { ($_ -replace '\.\d+$', '.') } | Sort-Object -Unique)
    $found = @{}
    foreach ($pre in $prefixes) {
      $jobs = New-Object System.Collections.ArrayList
      foreach ($i in 1..254) {
        $ip = "$pre$i"; if ($pc.IPs -contains $ip) { continue }
        $pg = New-Object System.Net.NetworkInformation.Ping
        [void]$jobs.Add([pscustomobject]@{ Ip = $ip; T = $pg.SendPingAsync($ip, 800) })
      }
      $t0 = Get-Date
      do {
        [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100
        $left = @($jobs | Where-Object { -not $_.T.IsCompleted }).Count
        $scanState.Text = "${pre}1 ~ ${pre}254 찾는 중… ($(254 - $left)/254)"
      } while ($left -gt 0 -and ((Get-Date) - $t0).TotalSeconds -lt 8)
      foreach ($j in $jobs) { if ($j.T.IsCompleted -and -not $j.T.IsFaulted -and $j.T.Result.Status -eq 'Success') { $found[$j.Ip] = '응답' } }
    }
    # 핑을 막아 둔 PC도 찾기: 이 PC가 최근에 통신한 장비 목록(ARP)
    foreach ($n in @(Get-NetNeighbor -AddressFamily IPv4 -ErrorAction SilentlyContinue)) {
      $ip = $n.IPAddress
      if ($found.ContainsKey($ip) -or $pc.IPs -contains $ip) { continue }
      if ([string]$n.State -notin @('Reachable', 'Stale', 'Delay', 'Probe')) { continue }
      if (-not $n.LinkLayerAddress -or $n.LinkLayerAddress -match '^(00-00-00-00-00-00|FF-FF-FF-FF-FF-FF|01-00-5E)') { continue }
      if (-not ($prefixes | Where-Object { $ip.StartsWith($_) }) -or $ip -match '\.(0|255)$') { continue }
      $found[$ip] = '최근 통신'
    }
    # 이름 찾기 (되는 PC만)
    $scanState.Text = "켜진 PC $($found.Count)대 찾음 · 이름 확인 중…"
    $dns = @{}; foreach ($ip in $found.Keys) { $dns[$ip] = [System.Net.Dns]::GetHostEntryAsync($ip) }
    $t0 = Get-Date
    while (@($dns.Values | Where-Object { -not $_.IsCompleted }).Count -and ((Get-Date) - $t0).TotalSeconds -lt 4) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100 }
    $added = 0
    foreach ($ip in @($found.Keys | Sort-Object { ConvertTo-IpNum $_ })) {
      $name = ''
      $t = $dns[$ip]; if ($t.IsCompleted -and -not $t.IsFaulted -and $t.Result.HostName -and $t.Result.HostName -ne $ip) { $name = $t.Result.HostName.Split('.')[0] }
      if (-not $IpRows.ContainsKey($ip)) {
        $lab = '새로 찾은 PC' + $(if ($name) { " · $name" } else { '' }) + $(if ($ip -match '\.1$') { ' (공유기일 수 있음)' } else { '' })
        Add-IpRow $ip $lab $false; $added++
      }
      $IpRows[$ip].St.Text = '● 켜짐' + $(if ($name) { " · $name" } else { '' }); $IpRows[$ip].St.ForeColor = $CL.Ok
    }
    foreach ($ip in @($IpRows.Keys)) { if (-not $found.ContainsKey($ip)) { $IpRows[$ip].St.Text = '○ 지금 응답 없음'; $IpRows[$ip].St.ForeColor = [Drawing.Color]::FromArgb(148, 163, 184) } }
    $scanState.Text = "켜진 PC $($found.Count)대 찾음 (목록에 새로 ${added}대 추가). 공유폴더를 쓸 PC에 체크하세요. 꺼져 있던 PC는 안 보일 수 있습니다."
  } catch { $scanState.Text = '찾기 실패: ' + $_.Exception.Message }
  finally { $btnScan.Enabled = $true; $form.Cursor = 'Default' }
})

$lExtra = New-Label '목록에 없는 PC 직접 추가' $FT.Bold $CL.Sub; $lExtra.Margin = New-Object Windows.Forms.Padding(0, 4, 0, 4)
$tbExtra = New-Object Windows.Forms.TextBox; $tbExtra.Width = 520; $tbExtra.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 2)
$dExtra = New-Desc '예) 192.168.0.50, 192.168.0.51  · 여러 개는 쉼표로 · 주소 하나씩만 (대역은 안 받음)' 0
$lOpt = New-Label '보안 설정' $FT.Bold $CL.Sub; $lOpt.Margin = New-Object Windows.Forms.Padding(0, 6, 0, 4)
$chkOther = New-Object Windows.Forms.CheckBox; $chkOther.Text = "Windows 기본 '파일 공유 전부 허용' 규칙이 켜져 있으면 끄기 (권장)"; $chkOther.Checked = $true; $chkOther.AutoSize = $true
$dOther = New-Desc '이 규칙이 켜져 있으면 위에서 고른 PC 제한이 소용없어집니다. [되돌리기] 하면 다시 켜집니다.'
$chkGuest = New-Object Windows.Forms.CheckBox; $chkGuest.Text = '손님(Guest) 계정이 켜져 있으면 끄기'; $chkGuest.Checked = $true; $chkGuest.AutoSize = $true
$dGuest = New-Desc 'Guest 는 비밀번호 없이 들어오는 계정입니다. 켜져 있으면 누구나 들어올 수 있어 끕니다.'
$n4 = New-Note ("이 PC 자신의 주소($($pc.IPs -join ', '))는 목록에서 뺐습니다. Studio PC는 주소가 자동 배정(DHCP)이라 바뀔 수 있으니, 바뀌면 이 앱을 다시 열어 주소를 고치세요.")
$lAllow = New-Label '허용할 PC (체크)' $FT.Bold $CL.Sub; $lAllow.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 4)
Add-Top $p4 @($h4, $scanRow, $lAllow, $clbBox, $lExtra, $tbExtra, $dExtra, $lOpt, $chkOther, $dOther, $chkGuest, $dGuest, $n4)

# ── 5. 백업 ──
$p5 = New-Page '백업' '복사본을 둘 곳과 시각을 고르고, 적용한 뒤에는 여기서 백업을 관리합니다.' '자동 복사본 만들기'
$h5 = New-Help ("정한 시각마다 공유폴더 전체를 다른 곳에 복사해 둡니다. 누가 실수로 지우거나 PC 디스크가 고장 났을 때 여기서 되살립니다.`n" +
  "공유폴더에서 지운 파일도 백업에는 남습니다. 앱의 백업 도우미가 직접 하며, 꺼져 있던 동안 놓친 백업은 다음 로그인 직후에 합니다.")
$chkBk = New-Object Windows.Forms.CheckBox; $chkBk.Text = '자동 백업 사용'; $chkBk.Checked = $true; $chkBk.AutoSize = $true; $chkBk.Font = $FT.Bold
$chkBk.Margin = New-Object Windows.Forms.Padding(3, 0, 0, 12)
$g5 = New-Grid 3
[void]$g5.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute', 110))); [void]$g5.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute', 420))); [void]$g5.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))
$tbDest = New-Object Windows.Forms.TextBox; $tbDest.Text = $BackupBase; $tbDest.Width = 400; $tbDest.Margin = New-Object Windows.Forms.Padding(0, 4, 0, 4)
$btnBrowse = New-Button '찾아보기…'; $btnBrowse.MinimumSize = New-Object Drawing.Size(90, 30)
$g5.Controls.Add((New-Label '백업 위치' $FT.Base $CL.Sub), 0, 0); $g5.Controls.Add($tbDest, 1, 0); $g5.Controls.Add($btnBrowse, 2, 0)
$schedRow = New-Object Windows.Forms.FlowLayoutPanel; $schedRow.AutoSize = $true; $schedRow.WrapContents = $false; $schedRow.Margin = New-Object Windows.Forms.Padding(0)
$cbFreq = New-Object Windows.Forms.ComboBox; $cbFreq.DropDownStyle = 'DropDownList'; [void]$cbFreq.Items.AddRange(@('매일', '매주')); $cbFreq.SelectedIndex = 0; $cbFreq.Width = 80
$cbDay = New-Object Windows.Forms.ComboBox; $cbDay.DropDownStyle = 'DropDownList'; [void]$cbDay.Items.AddRange(@('월', '화', '수', '목', '금', '토', '일')); $cbDay.SelectedIndex = 4; $cbDay.Width = 60; $cbDay.Enabled = $false
$dtTime = New-Object Windows.Forms.DateTimePicker; $dtTime.Format = 'Custom'; $dtTime.CustomFormat = 'HH:mm'; $dtTime.ShowUpDown = $true; $dtTime.Width = 80
$dtTime.Value = [datetime]::Today.AddHours(16).AddMinutes(50)
foreach ($c in @($cbFreq, $cbDay, $dtTime)) { $c.Margin = New-Object Windows.Forms.Padding(0, 4, 8, 4); $schedRow.Controls.Add($c) }
$g5.Controls.Add((New-Label '언제' $FT.Base $CL.Sub), 0, 1); $g5.Controls.Add($schedRow, 1, 1)
$g5.Controls.Add((New-Label '매일 또는 매주(요일) · 시각' $FT.Small $CL.Sub), 2, 1)
$dDest = New-Desc '백업 위치: 복사본을 둘 폴더. 외장 디스크나 이 PC의 다른 디스크가 좋습니다. [찾아보기]로 고르세요.' 0
$Tip.SetToolTip($btnBrowse, '복사본을 둘 폴더를 고릅니다'); $Tip.SetToolTip($tbDest, '복사본을 둘 폴더. 공유폴더와 다른 디스크 권장')
$n5 = New-Note '' $true
Add-Top $p5 @($h5, $chkBk, $g5, $dDest, $n5)
function Update-BackupWarn {
  $d = $tbDest.Text.Trim(); $msg = ''; $warn = $true
  if (-not $chkBk.Checked) { $msg = '백업을 끄면 공유폴더가 지워지거나 디스크가 고장 났을 때 되살릴 수 없습니다.' }
  elseif ($d.StartsWith('\\')) { $msg = '네트워크 경로는 아직 지원하지 않습니다. 이 PC에 연결된 디스크를 고르세요.' }
  else {
    $a = Get-DiskNo $Root; $b = Get-DiskNo $d
    if ($null -ne $a -and $a -eq $b) { $msg = "같은 디스크에 두는 복사본은 백업이 아닙니다. 디스크가 고장 나면 원본과 함께 사라집니다. 외장 디스크나 두 번째 디스크(D: 등이 다른 물리 디스크인지 확인)를 고르세요.  (지금: 공유폴더와 같은 디스크 $a)" }
    elseif ($null -eq $b) { $msg = '이 위치의 디스크를 확인하지 못했습니다. 드라이브가 연결돼 있는지 보세요.' }
    else { $msg = "공유폴더와 다른 디스크입니다 (디스크 $a → $b). 좋습니다."; $warn = $false }
  }
  $n5.Tag.Text = $msg
  $n5.BackColor = $(if ($warn) { $CL.WarnBg } else { [Drawing.Color]::FromArgb(240, 253, 244) }); $n5.Tag.ForeColor = $(if ($warn) { $CL.Warn } else { $CL.Ok })
  $g5.Enabled = $chkBk.Checked
}
$tbDest.Add_TextChanged({ Update-BackupWarn }); $chkBk.Add_CheckedChanged({ Update-BackupWarn })
$cbFreq.Add_SelectedIndexChanged({ $cbDay.Enabled = ($cbFreq.Text -eq '매주') })
$btnBrowse.Add_Click({ $d = New-Object Windows.Forms.FolderBrowserDialog; $d.Description = '백업 위치 (다른 디스크 권장)'; if ($d.ShowDialog() -eq 'OK') { $tbDest.Text = $d.SelectedPath } })
Update-BackupWarn

# 백업 관리: 이미 적용한 뒤 이 화면에서 바로 상태 보기·시간 바꾸기·지금 백업·끄기/켜기
$lMng = New-Label '백업 관리 (적용한 뒤 여기서 바로 바꿉니다)' $FT.Bold $CL.Txt; $lMng.Margin = New-Object Windows.Forms.Padding(0, 10, 0, 6)
$bkState = New-Label '' $FT.Base $CL.Sub; $bkState.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 8); $bkState.MaximumSize = New-Object Drawing.Size(740, 0)
$bkRow = New-Object Windows.Forms.FlowLayoutPanel; $bkRow.AutoSize = $true; $bkRow.WrapContents = $false; $bkRow.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 6)
$btnBkSave = New-Button '위 설정으로 저장'; $btnBkNow = New-Button '지금 백업' $true; $btnBkOnOff = New-Button '백업 끄기'; $btnBkLog = New-Button '백업 기록 보기'
foreach ($b in @($btnBkNow, $btnBkSave, $btnBkOnOff, $btnBkLog)) { $bkRow.Controls.Add($b) }
$dMng = New-Desc ("지금 백업: 바로 한 번 복사합니다.   위 설정으로 저장: 위에서 바꾼 위치·시각을 백업 도우미에 반영합니다.`n" +
  "백업 끄기/켜기: 자동 백업을 멈추거나 다시 켭니다.   백업 기록 보기: 언제 무엇을 복사했는지 기록 파일을 엽니다.`n" +
  "백업은 이 앱의 '백업 도우미'(화면 오른쪽 아래 트레이 아이콘)가 직접 합니다. 로그인하면 자동으로 켜지고, 꺼져 있던 동안 놓친 백업은 켜지자마자 합니다.") 0
$Tip.SetToolTip($btnBkNow, '공유폴더를 지금 바로 백업 위치로 복사합니다'); $Tip.SetToolTip($btnBkSave, '위에서 고른 위치·시각으로 백업 도우미 설정을 바꿉니다')
$Tip.SetToolTip($btnBkOnOff, '자동 백업을 멈추거나 다시 켭니다'); $Tip.SetToolTip($btnBkLog, '백업 기록 파일(backup.log)을 메모장으로 엽니다')
Add-Top $p5 @($lMng, $bkState, $bkRow, $dMng)

function Update-BackupMgr {
  $st = $null; try { $st = Get-BackupStatus } catch { }
  $has = [bool]$st
  foreach ($b in @($btnBkSave, $btnBkNow, $btnBkOnOff)) { $b.Enabled = ($has -and -not $script:DryRun) }
  $btnBkLog.Enabled = (Test-Path $BkLog)
  if (-not $has) { $bkState.Text = '아직 백업 설정이 없습니다. 6단계 [적용] 때 백업 도우미가 켜지고, 그 뒤 여기서 관리합니다.'; $bkState.ForeColor = $CL.Sub; return }
  $btnBkOnOff.Text = $(if ($st.On) { '백업 끄기' } else { '백업 켜기' })
  $bkState.Text = ('상태: {0}  ·  도우미: {1}  ·  다음 백업: {2}  ·  마지막 백업: {3} {4}  ·  위치: {5}' -f
    $(if ($st.On) { '켜짐' } else { '꺼짐' }), $(if ($st.Agent) { '실행 중' } else { '꺼져 있음 (다음 로그인 때 켜짐)' }), $(if ($st.On) { $st.Next } else { '-' }), $st.Last, $st.Result, $st.Target)
  $bkState.ForeColor = $(if ($st.Result -like '실패*') { $CL.Bad } elseif ($st.On -and $st.Agent) { $CL.Ok } else { $CL.Warn })
}
$btnBkNow.Add_Click({
  $st = Get-BackupStatus; if (-not $st) { return }
  $form.Cursor = 'WaitCursor'; $btnBkNow.Enabled = $false
  try {
    $t0 = Get-Date; $bp = Start-BackupCopy $st.Target
    while (-not $bp.HasExited) { Start-Sleep -Milliseconds 500; [Windows.Forms.Application]::DoEvents(); $bkState.Text = '지금 복사 중… ' + [int]((Get-Date) - $t0).TotalSeconds + '초' }
    $code = Complete-BackupCopy $bp $null
    Update-BackupMgr
    [void][Windows.Forms.MessageBox]::Show($form, $(if ($code -lt 8) { "백업을 마쳤습니다.`n위치: $($st.Target)" } else { "백업 중 일부 파일을 복사하지 못했습니다 (코드 $code). [백업 기록 보기]로 확인하세요." }), '백업')
  } catch { [void][Windows.Forms.MessageBox]::Show($form, '백업하지 못했습니다: ' + $_.Exception.Message, '백업', 'OK', 'Warning') }
  finally { $form.Cursor = 'Default'; Update-BackupMgr }
})
$btnBkSave.Add_Click({
  $d = $tbDest.Text.Trim()
  if (-not $chkBk.Checked) { [void][Windows.Forms.MessageBox]::Show($form, "자동 백업을 멈추려면 [백업 끄기]를 누르세요.", '백업'); return }
  if (-not $d -or $d.StartsWith('\\') -or (Test-PathUnder $d $Root)) { [void][Windows.Forms.MessageBox]::Show($form, '백업 위치를 확인하세요 (네트워크 경로·공유폴더 안은 안 됨).', '백업'); return }
  try {
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d | Out-Null }
    $target = Join-Path $d 'K2-Shared'
    if (-not (Test-Path -LiteralPath $target)) { New-Item -ItemType Directory -Path $target | Out-Null }
    $script:RB = [pscustomobject]@{ AclBefore = [pscustomobject]@{} }   # 권한 함수용 임시 (되돌리기 기록과 무관)
    Set-K2Acl @{ Path = $target; T = 'Backup' }
    $c = Get-BkConfig
    $c.Target = $target; $c.Freq = $cbFreq.Text; $c.Day = $cbDay.Text; $c.Time = $dtTime.Value.ToString('HH:mm')
    $c.LastDue = (Get-Date -Format 's')   # 바꾼 시각부터 새로 셈 (저장하자마자 백업이 돌지 않게)
    Save-BkConfig $c
    Copy-Item -LiteralPath $ScriptPath -Destination $AgentScript -Force -ErrorAction SilentlyContinue
    Start-Agent; Update-BackupMgr
    [void][Windows.Forms.MessageBox]::Show($form, "백업 설정을 바꿨습니다.`n위치: $target`n시각: $(if ($c.Freq -eq '매주') { "매주 $($c.Day)요일 " } else { '매일 ' })$($c.Time)", '백업')
  } catch { [void][Windows.Forms.MessageBox]::Show($form, '바꾸지 못했습니다: ' + $_.Exception.Message, '백업', 'OK', 'Warning') }
})
$btnBkOnOff.Add_Click({
  $c = Get-BkConfig; if (-not $c) { return }
  $c.On = -not [bool]$c.On
  if ($c.On) { $c.LastDue = (Get-Date -Format 's') }
  Save-BkConfig $c
  if ($c.On) { Start-Agent }
  Update-BackupMgr
})
$btnBkLog.Add_Click({ Start-Process notepad.exe $BkLog })
# 이미 백업 설정이 있으면 지금 값을 위 칸에 채워 둔다 (모르고 저장해도 그대로 유지되게)
try {
  $bc = Get-BkConfig
  if ($bc) {
    if ($bc.Target) { $tbDest.Text = Split-Path $bc.Target -Parent }
    $dtTime.Value = [datetime]::Today.Add([datetime]::ParseExact([string]$bc.Time, 'HH:mm', $null).TimeOfDay)
    $cbFreq.Text = [string]$bc.Freq; if ($bc.Day) { $cbDay.Text = [string]$bc.Day }
  }
} catch { }
Update-BackupMgr

# ── 6. 검토·적용 ──
$p6 = New-Page '검토 · 적용' '앞에서 고른 대로 실제로 설정하는 단계입니다.' '확인하고 실행'
$g6 = New-Grid 2
[void]$g6.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute', 110))); [void]$g6.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))
$tbShare = New-Object Windows.Forms.TextBox; $tbShare.Text = 'K2-Shared'; $tbShare.Width = 220; $tbShare.Margin = New-Object Windows.Forms.Padding(0, 4, 0, 4)
$g6.ColumnCount = 3; $g6.ColumnStyles[1].SizeType = 'Absolute'; $g6.ColumnStyles[1].Width = 240; [void]$g6.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))
$g6.Controls.Add((New-Label '공유 이름' $FT.Base $CL.Sub), 0, 0); $g6.Controls.Add($tbShare, 1, 0)
$g6.Controls.Add((New-Label "팀원이 여는 주소 \\$($pc.Name)\<공유 이름> 의 끝부분. 보통 그대로 두세요." $FT.Small $CL.Sub), 2, 0)
$act = New-Object Windows.Forms.FlowLayoutPanel; $act.Dock = 'Top'; $act.AutoSize = $true; $act.WrapContents = $false; $act.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 10)
$act.Padding = New-Object Windows.Forms.Padding(0, 0, 0, 10)
$btnPlan = New-Button '미리보기'; $btnApply = New-Button '적용' $true; $btnTest = New-Button '자체 시험만'; $btnUndo = New-Button '되돌리기'; $btnRec = New-Button '구축 기록 복사'; $btnPw = New-Button '비밀번호 새로 만들기'
foreach ($b in @($btnPlan, $btnApply, $btnTest, $btnPw, $btnUndo, $btnRec)) { $act.Controls.Add($b) }
$act.Padding = New-Object Windows.Forms.Padding(0, 0, 0, 6)
$BtnHelp = [ordered]@{
  '미리보기'       = @($btnPlan,  '아무것도 바꾸지 않고, 바뀔 내용 목록만 아래에 보여 줍니다. 먼저 이것부터 보세요.')
  '적용'           = @($btnApply, '목록대로 실제로 설정합니다. 새 아이디 비밀번호를 묻고, 끝나면 자체 시험까지 자동으로 합니다.')
  '자체 시험만'    = @($btnTest,  '이미 만든 공유폴더가 제대로 막혀 있는지 다시 검사만 합니다. 바꾸는 것 없음.')
  '비밀번호 새로'  = @($btnPw,    'K2 계정 비밀번호를 모두 새로 만들어 한 번만 보여 줍니다. 비밀번호가 새어 나갔을 때 씁니다.')
  '되돌리기'       = @($btnUndo,  '마지막 [적용] 전 상태로 돌려놓습니다. 공유폴더 안 파일은 지우지 않습니다.')
  '구축 기록 복사' = @($btnRec,   '인수인계 문서 10번 칸에 붙일 내용(PC 이름·공유 이름)을 복사합니다.')
}
$g6b = New-Grid 2; $g6b.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 10)
[void]$g6b.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute', 120))); [void]$g6b.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent', 100)))
$r = 0
foreach ($k in $BtnHelp.Keys) {
  $a1 = New-Label $k $FT.Small $CL.Txt; $a1.Font = New-Object Drawing.Font($FontName, 8.5, [Drawing.FontStyle]::Bold); $a1.Margin = New-Object Windows.Forms.Padding(0, 2, 0, 2)
  $a2 = New-Label $BtnHelp[$k][1] $FT.Small $CL.Sub; $a2.Margin = New-Object Windows.Forms.Padding(0, 2, 0, 2)
  $g6b.Controls.Add($a1, 0, $r); $g6b.Controls.Add($a2, 1, $r); $Tip.SetToolTip($BtnHelp[$k][0], $BtnHelp[$k][1]); $r++
}
$lOut = New-Label '결과 · 바뀔 내용' $FT.Bold $CL.Sub; $lOut.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 4)
$out = New-Object Windows.Forms.TextBox; $out.Multiline = $true; $out.ReadOnly = $true; $out.ScrollBars = 'Vertical'; $out.Font = $FT.Mono; $out.Dock = 'Fill'
$out.BackColor = [Drawing.Color]::FromArgb(248, 250, 252); $out.BorderStyle = 'FixedSingle'; $out.WordWrap = $true
$p6.Controls.Add($out); Add-Top $p6 @($g6, $act, $g6b, $lOut)
$script:OutBox = $out
if ($script:DryRun) { foreach ($b in @($btnApply, $btnTest, $btnPw, $btnUndo)) { $b.Enabled = $false } }

# ── 7. 규칙 안내 ──
$p7 = New-Page '운영 규칙' '이 앱이 해 주는 것과, 앞으로 사람이 지켜야 할 약속입니다. 읽기만 하는 화면입니다.' '지켜야 할 약속'
$rulesText = @"
이 앱이 하는 것
  · C:\K2-Shared 와 하위 폴더 00~09 를 만들고 권한을 정합니다. Everyone·Guest 는 넣지 않습니다.
  · C:\K2-Restricted(본인만), C:\K2-Backup(관리자만)은 공유 밖에 둡니다.
  · 방화벽은 고른 PC 주소에서만 SMB(445)를 받습니다. 전체 개방은 하지 않습니다.
  · 적용한 내용은 C:\ProgramData\K2-Shared-Setup 에 되돌리기 기록으로 남고, [되돌리기]로 원래대로 돌립니다.
  · 비밀번호·IP 는 기록 파일에 남기지 않습니다.

이 앱이 하지 않는 것
  · Git 은 전혀 건드리지 않습니다 (push·저장소 변경 없음).
  · 바탕화면 K2-Smart-Factory-AGENTS(개발 폴더)와 .codex 폴더는 공유하지 않습니다.

사람이 지킬 것
  · .git 폴더, .env, 서명 키, 토큰은 공유폴더에 넣지 않습니다.
  · 08_공개용소스 에는 공개 후보 저장소를 git archive 로 만든 ZIP 만 넣고, SHA-256 값을 같이 적어 확인합니다.
      예) git archive --format=zip -o K2_public_YYYYMMDD.zip HEAD
          certutil -hashfile K2_public_YYYYMMDD.zip SHA256
  · Git 작업 폴더와 공유폴더 사이에 자동 동기화를 걸지 않습니다. 필요한 파일만 손으로 올립니다.
  · ST2 HMI 설정 파일 stations/st2/hmi/app/st2_hmi.ini 는 인수인계 문서에 '없음'으로 적혀 있습니다. 담당(ST2 = Dan)이 05_ST2 에 따로 올립니다.

적용 뒤 할 일
  · 허용한 PC 한 대와 허용 안 한 PC 한 대에서 \\PC이름\K2-Shared 를 열어 봅니다 (자체 시험은 이 PC 안에서만 해서 방화벽 제한은 확인 못 함).
  · 인수인계 문서 10번 기록에는 [구축 기록 복사] 내용(PC 이름·공유 이름)만 붙여 넣습니다.
"@
$rl = @()
foreach ($ln in ($rulesText -split "`r?`n")) {
  if (-not $ln.Trim()) { continue }
  if ($ln -notmatch '^\s') { $x = New-Label $ln $FT.Bold $CL.Txt; $x.Margin = New-Object Windows.Forms.Padding(0, $(if ($rl.Count) { 14 } else { 0 }), 0, 4) }
  elseif ($ln -match '^\s{5,}') { $x = New-Label $ln.Trim() $FT.Mono $CL.Sub; $x.Margin = New-Object Windows.Forms.Padding(28, 1, 0, 1) }
  else { $x = New-Label ($ln.Trim()) $FT.Base $CL.Txt; $x.Margin = New-Object Windows.Forms.Padding(10, 3, 0, 3) }
  $x.MaximumSize = New-Object Drawing.Size(720, 0); $rl += $x
}
Add-Top $p7 $rl

# ── 8. 변경 기록 ──
$p8 = New-Page '변경 기록' '공유폴더에서 누가 언제 어떤 파일을 올리고·고치고·지웠는지 봅니다.' '누가 언제 무엇을'
$h8 = New-Help ("팀원이 공유폴더에 파일을 올리거나 고치거나 지우면 Windows 가 아이디·시각·파일을 기록해 둡니다. 그 기록을 여기서 정리해 보여 줍니다.`n" +
  "파일을 열어 보기만 한 것은 남기지 않습니다. 기록은 Windows 보안 로그에 쌓이고, 가득 차면 오래된 것부터 지워집니다 ($AuditLogMB MB, 보통 몇 달 치).")
$auState = New-Label '' $FT.Base $CL.Sub; $auState.MaximumSize = New-Object Drawing.Size(740, 0); $auState.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 6)
$auRow = New-Object Windows.Forms.FlowLayoutPanel; $auRow.AutoSize = $true; $auRow.WrapContents = $false; $auRow.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 10)
$btnAuOn = New-Button '변경 기록 켜기'
$chkAudit = New-Object Windows.Forms.CheckBox; $chkAudit.Text = '6단계 [적용] 할 때 변경 기록도 같이 켜기'; $chkAudit.Checked = $true; $chkAudit.AutoSize = $true; $chkAudit.Margin = New-Object Windows.Forms.Padding(8, 9, 0, 0)
$auRow.Controls.Add($btnAuOn); $auRow.Controls.Add($chkAudit)
$Tip.SetToolTip($btnAuOn, '이미 적용한 PC에서 변경 기록만 켜거나 끕니다')

$flt = New-Object Windows.Forms.FlowLayoutPanel; $flt.AutoSize = $true; $flt.WrapContents = $false; $flt.Margin = New-Object Windows.Forms.Padding(0, 4, 0, 8)
function New-FltLabel($t) { $x = New-Label $t $FT.Small $CL.Sub; $x.Margin = New-Object Windows.Forms.Padding(0, 9, 4, 0); return $x }
$cbPeriod = New-Object Windows.Forms.ComboBox; $cbPeriod.DropDownStyle = 'DropDownList'; $cbPeriod.Width = 100; [void]$cbPeriod.Items.AddRange(@('오늘', '최근 7일', '최근 30일', '최근 90일')); $cbPeriod.SelectedIndex = 1
$cbUser = New-Object Windows.Forms.ComboBox; $cbUser.DropDownStyle = 'DropDownList'; $cbUser.Width = 110; [void]$cbUser.Items.Add('전체'); $cbUser.SelectedIndex = 0
$cbFolder = New-Object Windows.Forms.ComboBox; $cbFolder.DropDownStyle = 'DropDownList'; $cbFolder.Width = 150; [void]$cbFolder.Items.Add('전체'); foreach ($f in $Folders) { [void]$cbFolder.Items.Add($f) }; $cbFolder.SelectedIndex = 0
$tbFind = New-Object Windows.Forms.TextBox; $tbFind.Width = 160
foreach ($c in @($cbPeriod, $cbUser, $cbFolder, $tbFind)) { $c.Margin = New-Object Windows.Forms.Padding(0, 5, 12, 0) }
$btnAuLoad = New-Button '불러오기' $true; $btnAuCsv = New-Button 'CSV로 저장'
$flt.Controls.AddRange(@((New-FltLabel '기간'), $cbPeriod, (New-FltLabel '아이디'), $cbUser, (New-FltLabel '폴더'), $cbFolder, (New-FltLabel '파일 이름'), $tbFind))
$auBtns = New-Object Windows.Forms.FlowLayoutPanel; $auBtns.AutoSize = $true; $auBtns.WrapContents = $false; $auBtns.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 8)
$Tip.SetToolTip($tbFind, '파일 경로에 이 글자가 들어간 것만 봅니다'); $Tip.SetToolTip($btnAuCsv, '지금 보이는 목록을 엑셀에서 열 수 있는 CSV 파일로 저장합니다')

$grid = New-Object Windows.Forms.DataGridView
$grid.Dock = 'Top'; $grid.Height = 330; $grid.ReadOnly = $true; $grid.AllowUserToAddRows = $false; $grid.AllowUserToDeleteRows = $false; $grid.AllowUserToResizeRows = $false
$grid.RowHeadersVisible = $false; $grid.SelectionMode = 'FullRowSelect'; $grid.MultiSelect = $false; $grid.BackgroundColor = [Drawing.Color]::White; $grid.BorderStyle = 'FixedSingle'
$grid.AutoSizeColumnsMode = 'Fill'; $grid.EnableHeadersVisualStyles = $false; $grid.ColumnHeadersHeight = 32; $grid.ColumnHeadersHeightSizeMode = 'DisableResizing'; $grid.RowTemplate.Height = 26
$grid.ColumnHeadersDefaultCellStyle.BackColor = [Drawing.Color]::FromArgb(241, 245, 249); $grid.ColumnHeadersDefaultCellStyle.Font = $FT.Bold; $grid.ColumnHeadersDefaultCellStyle.ForeColor = $CL.Txt
$grid.DefaultCellStyle.Font = $FT.Base; $grid.DefaultCellStyle.SelectionBackColor = [Drawing.Color]::FromArgb(219, 234, 254); $grid.DefaultCellStyle.SelectionForeColor = $CL.Txt
$grid.GridColor = $CL.Line; $grid.CellBorderStyle = 'SingleHorizontal'; $grid.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 6)
foreach ($col in @(@('시각', 18), @('아이디', 12), @('한 일', 11), @('폴더', 16), @('파일', 43))) {
  $gc = New-Object Windows.Forms.DataGridViewTextBoxColumn; $gc.HeaderText = $col[0]; $gc.Name = $col[0]; $gc.FillWeight = $col[1]; $gc.SortMode = 'Automatic'; [void]$grid.Columns.Add($gc)
}
$auCount = New-Label '[불러오기]를 누르면 고른 기간의 기록을 보여 줍니다.' $FT.Small $CL.Sub; $auCount.Margin = New-Object Windows.Forms.Padding(6, 10, 0, 0)
$auBtns.Controls.AddRange(@($btnAuLoad, $btnAuCsv, $auCount))
$d8 = New-Desc "아이디는 팀원이 공유폴더에 들어올 때 쓴 아이디입니다. 같은 파일을 2분 안에 여러 번 저장하면 한 줄로 묶고, 임시 파일(~`$, .tmp)은 뺍니다. 이름 바꾸기와 옮기기는 '지움 · 옮김'으로 보입니다." 0
Add-Top $p8 @($h8, $auState, $auRow, $flt, $auBtns, $grid, $d8)

$script:AuRows = @()
function Update-AuditUi {
  if ($script:DryRun -or -not $IsAdmin) {
    $auState.Text = '변경 기록은 관리자 권한으로 연 앱에서만 볼 수 있습니다 (Windows 보안 로그라서). 실행.bat 으로 여세요.'; $auState.ForeColor = $CL.Warn
    foreach ($b in @($btnAuOn, $btnAuLoad, $btnAuCsv)) { $b.Enabled = $false }; return
  }
  if (-not (Test-Path -LiteralPath $Root)) { $auState.Text = '아직 공유폴더가 없습니다. 6단계 [적용] 때 변경 기록도 같이 켜집니다.'; $auState.ForeColor = $CL.Sub; $btnAuOn.Enabled = $false; return }
  $st = Get-AuditState
  $btnAuOn.Enabled = $true; $btnAuOn.Text = $(if ($st.On) { '변경 기록 끄기' } else { '변경 기록 켜기' })
  if ($st.On) { $auState.Text = '● 변경 기록 켜짐 — 공유폴더에서 파일을 올리고·고치고·지운 것이 기록되고 있습니다.'; $auState.ForeColor = $CL.Ok }
  else { $auState.Text = '○ 변경 기록 꺼짐 — 지금은 누가 무엇을 바꿨는지 남지 않습니다. [변경 기록 켜기]를 누르세요.'; $auState.ForeColor = $CL.Warn }
}
function Show-AuRows {
  $grid.Rows.Clear()
  $q = $tbFind.Text.Trim()
  $vis = @($script:AuRows | Where-Object {
    ($cbUser.Text -eq '전체' -or $_.아이디 -eq $cbUser.Text) -and ($cbFolder.Text -eq '전체' -or $_.폴더 -eq $cbFolder.Text) -and (-not $q -or $_.파일 -like "*$q*") })
  foreach ($r in $vis) {
    $i = $grid.Rows.Add($r.시각.ToString('yyyy-MM-dd HH:mm:ss'), $r.아이디, $r.'한 일', $r.폴더, $r.파일)
    if ($r.'한 일' -like '지움*') { $grid.Rows[$i].Cells[2].Style.ForeColor = $CL.Bad }
  }
  $script:AuVisible = $vis
  $auCount.Text = "$($vis.Count)건 표시 (불러온 기록 $(@($script:AuRows).Count)건)"
}
$btnAuLoad.Add_Click({
  $days = @{ '오늘' = 0; '최근 7일' = 7; '최근 30일' = 30; '최근 90일' = 90 }[$cbPeriod.Text]
  $since = (Get-Date).Date.AddDays(-$days)
  $form.Cursor = 'WaitCursor'; $auCount.Text = '보안 로그 읽는 중…'; [Windows.Forms.Application]::DoEvents()
  try {
    $script:AuRows = @(Get-K2Changes $since)
    $keep = $cbUser.Text; $cbUser.Items.Clear(); [void]$cbUser.Items.Add('전체')
    foreach ($u in @($script:AuRows | ForEach-Object { $_.아이디 } | Sort-Object -Unique)) { [void]$cbUser.Items.Add($u) }
    $cbUser.SelectedIndex = [Math]::Max(0, $cbUser.Items.IndexOf($keep))
    Show-AuRows
    if (-not $script:AuRows.Count) { $auCount.Text = '이 기간에 바뀐 파일이 없습니다' + $(if (-not (Get-AuditState).On) { ' (변경 기록이 꺼져 있습니다)' } else { '' }) + '.' }
  } catch { $auCount.Text = '읽지 못했습니다: ' + $_.Exception.Message }
  finally { $form.Cursor = 'Default' }
})
foreach ($c in @($cbUser, $cbFolder)) { $c.Add_SelectedIndexChanged({ if (@($script:AuRows).Count) { Show-AuRows } }) }
$tbFind.Add_TextChanged({ if (@($script:AuRows).Count) { Show-AuRows } })
$btnAuCsv.Add_Click({
  if (-not @($script:AuVisible).Count) { [void][Windows.Forms.MessageBox]::Show($form, '먼저 [불러오기]로 기록을 불러오세요.', '변경 기록'); return }
  $d = New-Object Windows.Forms.SaveFileDialog; $d.Filter = 'CSV (*.csv)|*.csv'; $d.FileName = "K2_변경기록_$(Get-Date -Format 'yyyyMMdd').csv"
  if ($d.ShowDialog($form) -eq 'OK') {
    $script:AuVisible | Select-Object @{ n = '시각'; e = { $_.시각.ToString('yyyy-MM-dd HH:mm:ss') } }, 아이디, '한 일', 폴더, 파일 | Export-Csv -LiteralPath $d.FileName -NoTypeInformation -Encoding UTF8
    [void][Windows.Forms.MessageBox]::Show($form, "저장했습니다.`n$($d.FileName)", '변경 기록')
  }
})
$btnAuOn.Add_Click({
  $st = Get-AuditState
  try {
    if ($st.On) {
      if (-not (Ask "변경 기록을 끕니다. 이미 남은 기록은 지우지 않습니다. 끌까요?" '변경 기록')) { return }
      Disable-K2Audit $true $null
    } else { [void](Enable-K2Audit) }
  } catch { [void][Windows.Forms.MessageBox]::Show($form, '바꾸지 못했습니다: ' + $_.Exception.Message, '변경 기록', 'OK', 'Warning') }
  Update-AuditUi
})
Update-AuditUi

# ── 9. 계정·권한 관리 ──
$p9 = New-Page '계정 · 권한 관리' '이미 적용한 뒤에 아이디 비밀번호를 바꾸고, 폴더마다 고칠 수 있는 아이디를 바꿉니다.' '비밀번호·권한 바꾸기'
$h9 = New-Help ("위 표에서 아이디를 고르고 아래 버튼을 누르면 그 아이디만 바뀝니다. 바꾼 비밀번호는 저장하지 않으니 담당자에게 따로 알려 주세요.`n" +
  "폴더 담당을 바꾸면 그 폴더 권한만 다시 정합니다 (파일은 그대로). 팀원이 접속이 안 된다고 하면 [로그인 점검]부터 누르세요.")
$acGrid = New-Object Windows.Forms.DataGridView
$acGrid.Dock = 'Top'; $acGrid.Height = 196; $acGrid.ReadOnly = $true; $acGrid.AllowUserToAddRows = $false; $acGrid.AllowUserToDeleteRows = $false; $acGrid.AllowUserToResizeRows = $false
$acGrid.RowHeadersVisible = $false; $acGrid.SelectionMode = 'FullRowSelect'; $acGrid.MultiSelect = $false; $acGrid.BackgroundColor = [Drawing.Color]::White; $acGrid.BorderStyle = 'FixedSingle'
$acGrid.AutoSizeColumnsMode = 'Fill'; $acGrid.EnableHeadersVisualStyles = $false; $acGrid.ColumnHeadersHeight = 30; $acGrid.ColumnHeadersHeightSizeMode = 'DisableResizing'; $acGrid.RowTemplate.Height = 24
$acGrid.ColumnHeadersDefaultCellStyle.BackColor = [Drawing.Color]::FromArgb(241, 245, 249); $acGrid.ColumnHeadersDefaultCellStyle.Font = $FT.Bold
$acGrid.DefaultCellStyle.SelectionBackColor = [Drawing.Color]::FromArgb(219, 234, 254); $acGrid.DefaultCellStyle.SelectionForeColor = $CL.Txt
$acGrid.GridColor = $CL.Line; $acGrid.CellBorderStyle = 'SingleHorizontal'; $acGrid.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 8)
foreach ($col in @(@('아이디', 16), @('고칠 수 있는 폴더', 34), @('상태', 18), @('비밀번호 바꾼 날', 32))) {
  $gc = New-Object Windows.Forms.DataGridViewTextBoxColumn; $gc.HeaderText = $col[0]; $gc.Name = $col[0]; $gc.FillWeight = $col[1]; $gc.SortMode = 'NotSortable'; [void]$acGrid.Columns.Add($gc)
}
$acRow = New-Object Windows.Forms.FlowLayoutPanel; $acRow.AutoSize = $true; $acRow.WrapContents = $false; $acRow.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 4)
$btnPwSet = New-Button '비밀번호 직접 정하기'; $btnPwGen = New-Button '자동으로 새로 만들기'; $btnUnlock = New-Button '잠금 풀기'; $btnOnOff = New-Button '사용 끄기'; $btnNewAcc = New-Button '새 아이디'
$acRow.Controls.AddRange(@($btnPwSet, $btnPwGen, $btnUnlock, $btnOnOff, $btnNewAcc))
$Tip.SetToolTip($btnPwSet, '고른 아이디의 비밀번호를 내가 정한 것으로 바꿉니다'); $Tip.SetToolTip($btnPwGen, '고른 아이디의 비밀번호를 자동으로 만들어 한 번만 보여 줍니다')
$Tip.SetToolTip($btnUnlock, '비밀번호를 여러 번 틀려 잠긴 아이디를 풉니다'); $Tip.SetToolTip($btnOnOff, '고른 아이디를 못 쓰게 끄거나 다시 켭니다 (지우지는 않음)'); $Tip.SetToolTip($btnNewAcc, '새 아이디를 만들어 팀(K2_Team)에 넣습니다')

$lOwn = New-Label '폴더별로 고칠 수 있는 아이디' $FT.Bold $CL.Txt; $lOwn.Margin = New-Object Windows.Forms.Padding(0, 10, 0, 4)
$ownGrid = New-Grid 4; $ownGrid.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 6)
foreach ($w in 130, 150, 130, 150) { [void]$ownGrid.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute', $w))) }
$OwnCombos = [ordered]@{}; $i = 0
foreach ($f in $OwnerFolders) {
  $lf = New-Label $f $FT.Base $CL.Sub; $lf.Margin = New-Object Windows.Forms.Padding(0, 6, 4, 2)
  $cb = New-Object Windows.Forms.ComboBox; $cb.DropDownStyle = 'DropDownList'; $cb.Width = 140; $cb.Margin = New-Object Windows.Forms.Padding(0, 2, 14, 2)
  $ownGrid.Controls.Add($lf, ($i % 2) * 2, [int][Math]::Floor($i / 2)); $ownGrid.Controls.Add($cb, ($i % 2) * 2 + 1, [int][Math]::Floor($i / 2)); $OwnCombos[$f] = $cb; $i++
}
$own2 = New-Object Windows.Forms.FlowLayoutPanel; $own2.AutoSize = $true; $own2.WrapContents = $false; $own2.Margin = New-Object Windows.Forms.Padding(0, 0, 0, 4)
$btnOwnApply = New-Button '폴더 담당 바꾸기' $true; $btnDiag = New-Button '로그인 점검'
$own2.Controls.AddRange(@($btnOwnApply, $btnDiag))
$Tip.SetToolTip($btnOwnApply, '위에서 바꾼 폴더만 권한을 다시 정합니다. (없음) = 관리자만 고침'); $Tip.SetToolTip($btnDiag, '팀원 로그인이 왜 안 되는지 Windows 기록과 설정을 봅니다 (바꾸는 것 없음)')
$acOut = New-Object Windows.Forms.TextBox; $acOut.Multiline = $true; $acOut.ReadOnly = $true; $acOut.ScrollBars = 'Vertical'; $acOut.Font = $FT.Mono; $acOut.Dock = 'Top'; $acOut.Height = 118
$acOut.BackColor = [Drawing.Color]::FromArgb(248, 250, 252); $acOut.BorderStyle = 'FixedSingle'
Add-Top $p9 @($h9, $acGrid, $acRow, $lOwn, $ownGrid, $own2, $acOut)

function Get-FolderWriter([string]$f) {
  $p = Join-Path $Root $f; if (-not (Test-Path -LiteralPath $p)) { return '' }
  foreach ($r in (Get-Acl -LiteralPath $p).Access) {
    if (-not $r.IsInherited -and $r.PropagationFlags -eq 'InheritOnly' -and ($r.FileSystemRights -band [Security.AccessControl.FileSystemRights]::Modify) -eq [Security.AccessControl.FileSystemRights]::Modify) {
      return ($r.IdentityReference.Value -split '\\')[-1]
    }
  }
  return ''
}
function Get-AccLock([string]$n) { try { return [bool](Get-CimInstance Win32_UserAccount -Filter "LocalAccount=True AND Name='$n'").Lockout } catch { return $false } }
function Update-AccUi {
  $acGrid.Rows.Clear()
  if ($script:DryRun -or -not $IsAdmin) {
    $acOut.Text = '계정·권한 관리는 관리자 권한으로 연 앱에서만 됩니다. 실행.bat 으로 여세요.'
    foreach ($b in @($btnPwSet, $btnPwGen, $btnUnlock, $btnOnOff, $btnNewAcc, $btnOwnApply, $btnDiag)) { $b.Enabled = $false }; return
  }
  $writers = @{}; foreach ($f in $OwnerFolders) { $w = Get-FolderWriter $f; if ($w) { if (-not $writers.ContainsKey($w)) { $writers[$w] = @() }; $writers[$w] += $f } }
  $script:AccList = @(Get-K2Accounts)
  foreach ($a in $script:AccList) {
    $st = if (-not $a.Enabled) { '꺼짐' } elseif (Get-AccLock $a.Name) { '잠김 (비밀번호 여러 번 틀림)' } else { '사용 중' }
    $role = if ($writers[$a.Name]) { ($writers[$a.Name] -join ', ') } else { '(보기만)' }
    $i = $acGrid.Rows.Add($a.Name, $role, $st, $(if ($a.PasswordLastSet) { $a.PasswordLastSet.ToString('yyyy-MM-dd HH:mm') } else { '-' }))
    if ($st -ne '사용 중') { $acGrid.Rows[$i].Cells[2].Style.ForeColor = $CL.Bad }
  }
  $names = @('(없음)') + @($script:AccList | ForEach-Object { $_.Name })
  foreach ($f in $OwnerFolders) {
    $cb = $OwnCombos[$f]; $cb.Items.Clear(); [void]$cb.Items.AddRange($names)
    $cur = Get-FolderWriter $f; $cb.SelectedIndex = [Math]::Max(0, $cb.Items.IndexOf($(if ($cur) { $cur } else { '(없음)' }))); $cb.Tag = $cb.Text
  }
  if (-not $script:AccList.Count) { $acOut.Text = '아직 K2 아이디가 없습니다. 6단계 [적용]을 먼저 하세요.' }
}
function Get-SelAcc {
  if ($acGrid.SelectedRows.Count -eq 0) { [void][Windows.Forms.MessageBox]::Show($form, '위 표에서 아이디를 먼저 고르세요.', '계정 관리'); return $null }
  return [string]$acGrid.SelectedRows[0].Cells[0].Value
}
function Set-AccPw([string]$n, [securestring]$ss) {
  Set-LocalUser -Name $n -Password $ss
  try { $u = [ADSI]"WinNT://$env:COMPUTERNAME/$n,user"; if ($u.IsAccountLocked) { $u.IsAccountLocked = $false; $u.SetInfo() } } catch { }
  Add-Content -LiteralPath (Join-Path $StateDir '비밀번호_변경.log') -Encoding UTF8 -Value ("{0}  {1} 비밀번호 바꿈 (값은 남기지 않음)" -f (Get-Date -Format 's'), $n)
}
$btnPwSet.Add_Click({
  $n = Get-SelAcc; if (-not $n) { return }
  $ss = Read-PasswordBox $n "'$n' 의 새 비밀번호를 정하세요 (8자 이상). 바꾸면 예전 비밀번호는 바로 못 씁니다."
  if (-not $ss) { return }
  try { Set-AccPw $n $ss; $acOut.Text = "'$n' 비밀번호를 바꿨습니다. 담당자에게 따로 알려 주세요.`r`n그 팀원 PC에 예전 비밀번호가 기억돼 있으면, 연결 앱에서 [연결 끊기] 후 새 비밀번호로 다시 연결하면 됩니다."; Update-AccUi }
  catch { $acOut.Text = "바꾸지 못했습니다: $($_.Exception.Message)  (비밀번호 규칙: 길이·복잡도를 확인하세요)" }
})
$btnPwGen.Add_Click({
  $n = Get-SelAcc; if (-not $n) { return }
  if (-not (Ask "'$n' 의 비밀번호를 자동으로 새로 만들까요? 예전 비밀번호는 바로 못 씁니다." '비밀번호')) { return }
  try {
    $t = New-ReadablePassword; $ss = New-Object System.Security.SecureString; foreach ($ch in $t.ToCharArray()) { $ss.AppendChar($ch) }; $ss.MakeReadOnly()
    Set-AccPw $n $ss; $pl = [ordered]@{ $n = $t }
    Show-SecretWindow "'$n' 비밀번호를 새로 만들었습니다" $pl (Get-RoleMap) "■ 그 팀원 PC에서는 연결 앱 [연결 끊기] 후 새 비밀번호로 다시 연결하세요."
    $pl.Clear(); $t = $null; Update-AccUi; $acOut.Text = "'$n' 비밀번호를 새로 만들었습니다."
  } catch { $acOut.Text = "바꾸지 못했습니다: $($_.Exception.Message)" }
})
$btnUnlock.Add_Click({
  $n = Get-SelAcc; if (-not $n) { return }
  try { $u = [ADSI]"WinNT://$env:COMPUTERNAME/$n,user"; $u.IsAccountLocked = $false; $u.SetInfo(); $acOut.Text = "'$n' 잠금을 풀었습니다."; Update-AccUi }
  catch { $acOut.Text = "잠금을 풀지 못했습니다: $($_.Exception.Message)" }
})
$btnOnOff.Add_Click({
  $n = Get-SelAcc; if (-not $n) { return }
  $u = Get-LocalUser -Name $n
  if ($u.Enabled) { if (-not (Ask "'$n' 을(를) 못 쓰게 끕니다 (지우지는 않음). 끌까요?" '사용 끄기')) { return }; Disable-LocalUser -Name $n; $acOut.Text = "'$n' 을(를) 껐습니다." }
  else { Enable-LocalUser -Name $n; $acOut.Text = "'$n' 을(를) 다시 켰습니다." }
  Update-AccUi
})
$acGrid.Add_SelectionChanged({ if ($acGrid.SelectedRows.Count) { $btnOnOff.Text = $(if ([string]$acGrid.SelectedRows[0].Cells[2].Value -eq '꺼짐') { '사용 켜기' } else { '사용 끄기' }) } })
$btnNewAcc.Add_Click({
  $n = [Microsoft.VisualBasic.Interaction]::InputBox('새 아이디 (영문·숫자·_ , 20자 이내). 예) k2_st2b', '새 아이디', 'k2_')
  if (-not $n) { return }
  if (-not (Test-AccountName $n)) { $acOut.Text = '아이디는 영문·숫자·_ . - 만, 20자 이내로 정하세요.'; return }
  if (Get-LocalUser -Name $n -ErrorAction SilentlyContinue) { $acOut.Text = "'$n' 은(는) 이미 있습니다."; return }
  $ss = Read-PasswordBox $n "새 아이디 '$n' 의 비밀번호를 정하세요."
  if (-not $ss) { return }
  try {
    New-LocalUser -Name $n -Password $ss -PasswordNeverExpires -AccountNeverExpires -Description 'K2 공유폴더 접속용' | Out-Null
    Add-LocalGroupMember -Group $TeamGroup -Member $n
    $acOut.Text = "'$n' 을(를) 만들고 팀에 넣었습니다 (모든 폴더 보기 가능). 고칠 폴더를 주려면 아래에서 담당으로 고르고 [폴더 담당 바꾸기]."; Update-AccUi
  } catch { $acOut.Text = "만들지 못했습니다: $($_.Exception.Message)" }
})
$btnOwnApply.Add_Click({
  $chg = @($OwnerFolders | Where-Object { $OwnCombos[$_].Text -ne $OwnCombos[$_].Tag })
  if (-not $chg.Count) { $acOut.Text = '바뀐 폴더가 없습니다. 폴더 옆 칸에서 담당 아이디를 바꾼 뒤 누르세요.'; return }
  $desc = ($chg | ForEach-Object { "$_ : $($OwnCombos[$_].Tag) → $($OwnCombos[$_].Text)" }) -join "`n"
  if (-not (Ask "아래 폴더의 고치기 권한을 바꿉니다 (파일은 그대로).`n`n$desc" '폴더 담당 바꾸기')) { return }
  $script:RB = [pscustomobject]@{ AclBefore = [pscustomobject]@{} }   # 권한 함수용 임시
  $log = @()
  foreach ($f in $chg) {
    $w = $OwnCombos[$f].Text; if ($w -eq '(없음)') { $w = '' }
    try { Set-K2Acl @{ Path = (Join-Path $Root $f); T = 'Sub'; W = $w }; $log += "✔ $f : $(if ($w) { "$w 가 고침" } else { '관리자만 고침' })" }
    catch { $log += "✖ $f : $($_.Exception.Message)" }
  }
  Add-Content -LiteralPath (Join-Path $StateDir '권한_변경.log') -Encoding UTF8 -Value ("{0}`r`n{1}" -f (Get-Date -Format 's'), ($log -join "`r`n"))
  $acOut.Text = ($log -join "`r`n"); Update-AccUi
})
$btnDiag.Add_Click({
  $form.Cursor = 'WaitCursor'; $o = New-Object System.Collections.ArrayList
  try {
    [void]$o.Add('■ 팀원 로그인 점검 (바꾸는 것 없음)')
    $fg = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa' -ErrorAction SilentlyContinue).forceguest
    [void]$o.Add($(if ($fg -eq 1) { '✖ 로컬 계정을 모두 손님으로 처리하는 설정이 켜져 있습니다 (forceguest=1). 이러면 k2 아이디로 들어올 수 없습니다.' } else { '✔ 로컬 계정 로그인 방식: 정상 (forceguest 꺼짐)' }))
    $tmp = Join-Path $env:TEMP ('k2_rights_' + (Get-Random) + '.inf')
    & secedit /export /cfg $tmp /areas USER_RIGHTS | Out-Null
    $deny = (Get-Content -LiteralPath $tmp -ErrorAction SilentlyContinue | Where-Object { $_ -like 'SeDenyNetworkLogonRight*' }) -join ''
    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    if ($deny -match 'S-1-5-113|S-1-5-114|K2_Team|k2_') { [void]$o.Add("✖ '네트워크에서 이 컴퓨터 액세스 거부' 정책에 로컬 계정이 들어 있습니다: $($deny -replace '^SeDenyNetworkLogonRight\s*=\s*','')") }
    else { [void]$o.Add('✔ 네트워크 로그인 거부 정책: k2 계정·로컬 계정 없음') }
    $sh = Get-SmbShare -Name 'K2-Shared' -ErrorAction SilentlyContinue
    [void]$o.Add($(if ($sh) { '✔ 공유 K2-Shared 있음' } else { '✖ 공유 K2-Shared 없음' }))
    foreach ($a in @(Get-K2Accounts)) { if (-not $a.Enabled) { [void]$o.Add("✖ $($a.Name) 꺼져 있음") } elseif (Get-AccLock $a.Name) { [void]$o.Add("✖ $($a.Name) 잠김 → [잠금 풀기]") } }
    $why = @{ '0xc000006a' = '비밀번호 틀림'; '0xc0000064' = '없는 아이디'; '0xc000015b' = '네트워크 로그인 금지 정책'; '0xc0000072' = '계정 꺼짐'; '0xc0000234' = '계정 잠김'
      '0xc0000071' = '비밀번호 만료'; '0xc0000224' = '비밀번호 바꿔야 함'; '0xc0000413' = '인증 방화벽'; '0xc000006e' = '계정 제한(빈 비밀번호 등)'; '0xc0000070' = 'PC 제한' }
    $ev = @(); try { $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 4625; StartTime = (Get-Date).AddHours(-6) } -MaxEvents 200 -ErrorAction Stop) } catch { }
    $rows = @(foreach ($e in $ev) { $d = @{}; foreach ($x in ([xml]$e.ToXml()).Event.EventData.Data) { $d[[string]$x.Name] = [string]$x.'#text' }
      if ($d['TargetUserName'] -like 'k2_*') { $sub = $d['SubStatus'].ToLower(); if ($sub -eq '0x0') { $sub = $d['Status'].ToLower() }
        '  {0}  {1,-10} {2,-15} ← {3}' -f $e.TimeCreated.ToString('MM-dd HH:mm:ss'), $d['TargetUserName'], $(if ($why[$sub]) { $why[$sub] } else { $sub }), $d['IpAddress'] } })
    [void]$o.Add('')
    if ($rows.Count) { [void]$o.Add("■ 최근 6시간 k2 로그인 실패 $($rows.Count)건 (최신이 위)"); $rows | Select-Object -First 15 | ForEach-Object { [void]$o.Add($_) } }
    else { [void]$o.Add('■ 최근 6시간 k2 로그인 실패 기록 없음 (기록이 꺼져 있을 수도 있음)') }
    [void]$o.Add('')
    [void]$o.Add('※ 비밀번호 틀림 → [비밀번호 직접 정하기]로 다시 정하고 담당자에게 알려 주세요. 정책·손님 설정이 원인이면 PC 보안 설정이라 팀장님이 직접 판단해 바꿔야 합니다.')
  } catch { [void]$o.Add('점검 중 오류: ' + $_.Exception.Message) }
  finally { $form.Cursor = 'Default' }
  $acOut.Text = ($o -join "`r`n")
})
Add-Type -AssemblyName Microsoft.VisualBasic
Update-AccUi

# ── 10. 웹 공유 ──
$WebTask = 'K2-Shared 웹 공유'; $WebFw = 'K2-Shared-Web-AllowList'; $WebSrc = Join-Path $PSScriptRoot 'K2WebShare.ps1'; $WebDst = Join-Path $StateDir 'K2WebShare.ps1'
$p10 = New-Page '웹 공유' '팀원이 브라우저로 들어와 파일을 보고 올립니다. 같은 이미지로 복제된 PC끼리도 됩니다.' '브라우저로 접속'
$h10 = New-Help ("같은 이미지로 복제한 PC(고유번호 SID가 같은 PC)끼리는 Windows 공유 폴더 로그인이 막힙니다. 웹 공유는 이 PC에서 작은 파일 서버를 돌려 그 문제를 피합니다.`n" +
  "로그인은 지금의 k2 아이디·비밀번호 그대로, 폴더 권한도 지금 정한 그대로 적용됩니다. 4단계 '접속 허용 PC'만 들어올 수 있습니다.")
$webGrid = New-Grid 2; foreach ($w in 150, 520) { [void]$webGrid.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Absolute', $w))) }
$lWs = New-Label '상태' $FT.Base $CL.Sub; $vWs = New-Label '-' $FT.Bold $CL.Txt
$lWu = New-Label '팀원 접속 주소' $FT.Base $CL.Sub; $vWu = New-Label '-' $FT.Bold $CL.Txt
$lWp = New-Label '포트' $FT.Base $CL.Sub; $nWp = New-Object Windows.Forms.NumericUpDown; $nWp.Minimum = 1025; $nWp.Maximum = 65000; $nWp.Value = 8090; $nWp.Width = 90
$lWa = New-Label '자동 시작' $FT.Base $CL.Sub; $cWa = New-Object Windows.Forms.CheckBox; $cWa.Text = '이 PC에 로그인하면 자동으로 켜기 (관리자 권한 작업으로 등록, 확인 창 없음)'; $cWa.AutoSize = $true
$r = 0; foreach ($pair in @(@($lWs, $vWs), @($lWu, $vWu), @($lWp, $nWp), @($lWa, $cWa))) { $pair[0].Margin = New-Object Windows.Forms.Padding(0, 7, 4, 3); $webGrid.Controls.Add($pair[0], 0, $r); $webGrid.Controls.Add($pair[1], 1, $r); $r++ }
$webRow = New-Object Windows.Forms.FlowLayoutPanel; $webRow.AutoSize = $true; $webRow.WrapContents = $false; $webRow.Margin = New-Object Windows.Forms.Padding(0, 10, 0, 4)
$btnWebOn = New-Button '웹 공유 켜기' $true; $btnWebOff = New-Button '끄기'; $btnWebOpen = New-Button '브라우저로 열어 보기'; $btnWebLog = New-Button '접속 기록'; $btnWebDel = New-Button '웹 공유 지우기'
$webRow.Controls.AddRange(@($btnWebOn, $btnWebOff, $btnWebOpen, $btnWebLog, $btnWebDel))
$Tip.SetToolTip($btnWebDel, '자동 시작 작업과 방화벽 규칙을 지우고 서버를 끕니다 (파일은 그대로)')
$webOut = New-Object Windows.Forms.TextBox; $webOut.Multiline = $true; $webOut.ReadOnly = $true; $webOut.ScrollBars = 'Vertical'; $webOut.Font = $FT.Mono; $webOut.Dock = 'Top'; $webOut.Height = 130
$webOut.BackColor = [Drawing.Color]::FromArgb(248, 250, 252); $webOut.BorderStyle = 'FixedSingle'
Add-Top $p10 @($h10, $webGrid, $webRow, $webOut)

function Get-WebProc { @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -like '*K2WebShare.ps1*' }) }
function Get-LanIP { @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -like '192.168.*' } | Select-Object -ExpandProperty IPAddress)[0] }
function Update-WebUi {
  $port = [int]$nWp.Value; $run = @(Get-WebProc).Count -gt 0
  $listen = [bool](Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue)
  $vWs.Text = $(if ($run -and $listen) { '켜져 있음' } elseif ($run) { '켜는 중이거나 포트가 다름' } else { '꺼져 있음' }); $vWs.ForeColor = $(if ($run) { $CL.Ok } else { $CL.Sub })
  $ip = Get-LanIP; $vWu.Text = "http://$(if ($ip) { $ip } else { $env:COMPUTERNAME }):$port"
  $cWa.Checked = [bool](Get-ScheduledTask -TaskName $WebTask -ErrorAction SilentlyContinue)
  $dis = ($script:DryRun -or -not $IsAdmin); foreach ($b in @($btnWebOn, $btnWebOff, $btnWebDel, $cWa)) { $b.Enabled = -not $dis }
  if ($dis -and -not $webOut.Text) { $webOut.Text = '켜고 끄기는 관리자 권한으로 연 앱(실행.bat)에서만 됩니다.' }
}
function Set-WebFirewall([int]$port) {
  $ips = @(); $smb = Get-NetFirewallRule -Name $FwRuleName -ErrorAction SilentlyContinue
  if ($smb) { $ips = @(($smb | Get-NetFirewallAddressFilter).RemoteAddress | Where-Object { $_ -and $_ -ne 'Any' }) }
  if (-not $ips.Count) { throw "허용 IP가 없습니다. 4단계에서 접속 허용 PC를 고르고 6단계 [적용]을 먼저 하세요." }
  if (Get-NetFirewallRule -Name $WebFw -ErrorAction SilentlyContinue) { Set-NetFirewallRule -Name $WebFw -RemoteAddress $ips -Enabled True; Set-NetFirewallRule -Name $WebFw -LocalPort $port }
  else { New-NetFirewallRule -Name $WebFw -DisplayName "K2-Shared 웹 공유 $port (허용 IP만)" -Group 'K2-Shared' -Direction Inbound -Protocol TCP -LocalPort $port -RemoteAddress $ips -Action Allow -Profile Any | Out-Null }
  return $ips
}
function Start-Web {
  $port = [int]$nWp.Value
  if (-not (Test-Path -LiteralPath $WebSrc)) { throw "K2WebShare.ps1 이 앱 폴더에 없습니다. zip을 다시 풀어 주세요." }
  if (-not (Test-Path -LiteralPath $StateDir)) { New-Item -ItemType Directory -Path $StateDir -Force | Out-Null }
  Copy-Item -LiteralPath $WebSrc -Destination $WebDst -Force
  $ips = Set-WebFirewall $port
  $arg = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$WebDst`" -Port $port -Root `"$Root`" -Group $TeamGroup"
  if ($cWa.Checked) {
    $act = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arg
    $trg = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
    $pri = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Highest
    $set = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew
    Register-ScheduledTask -TaskName $WebTask -Action $act -Trigger $trg -Principal $pri -Settings $set -Force | Out-Null
  } else { Unregister-ScheduledTask -TaskName $WebTask -Confirm:$false -ErrorAction SilentlyContinue }
  if (-not @(Get-WebProc).Count) { Start-Process powershell.exe -ArgumentList $arg -WindowStyle Hidden | Out-Null }
  for ($i = 0; $i -lt 20 -and -not (Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue); $i++) { Start-Sleep -Milliseconds 300 }
  return $ips
}
$btnWebOn.Add_Click({
  $form.Cursor = 'WaitCursor'
  try {
    $ips = Start-Web; Update-WebUi
    $webOut.Text = "웹 공유를 켰습니다.`r`n팀원은 브라우저 주소창에  $($vWu.Text)  를 넣고 k2 아이디로 로그인하면 됩니다.`r`n들어올 수 있는 PC: $($ips -join ', ')`r`n" +
      $(if ($cWa.Checked) { "이 PC에 로그인하면 자동으로 켜집니다 (작업 스케줄러 '$WebTask')." } else { '자동 시작은 꺼져 있습니다. PC를 다시 켜면 여기서 [웹 공유 켜기]를 눌러야 합니다.' }) +
      "`r`n※ 이 주소는 암호화되지 않은 http 입니다. 회사 내부망에서만 쓰세요."
  } catch { $webOut.Text = "켜지 못했습니다: $($_.Exception.Message)" } finally { $form.Cursor = 'Default' }
})
$btnWebOff.Add_Click({ $n = 0; foreach ($pr in Get-WebProc) { Stop-Process -Id $pr.ProcessId -Force -ErrorAction SilentlyContinue; $n++ }; Start-Sleep -Milliseconds 400; Update-WebUi; $webOut.Text = $(if ($n) { '웹 공유를 껐습니다. (자동 시작이 켜져 있으면 다음 로그인 때 다시 켜집니다)' } else { '켜져 있지 않습니다.' }) })
$btnWebOpen.Add_Click({ Start-Process "http://localhost:$([int]$nWp.Value)/" })
$btnWebLog.Add_Click({ $lp = Join-Path $StateDir '웹공유_접속.log'; if (Test-Path -LiteralPath $lp) { Start-Process notepad.exe $lp } else { $webOut.Text = '아직 접속 기록이 없습니다.' } })
$btnWebDel.Add_Click({
  if (-not (Ask "웹 공유를 끄고, 자동 시작 작업과 방화벽 규칙을 지웁니다. 파일과 폴더 권한은 그대로입니다." '웹 공유 지우기')) { return }
  foreach ($pr in Get-WebProc) { Stop-Process -Id $pr.ProcessId -Force -ErrorAction SilentlyContinue }
  Unregister-ScheduledTask -TaskName $WebTask -Confirm:$false -ErrorAction SilentlyContinue
  Remove-NetFirewallRule -Name $WebFw -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath $WebDst -Force -ErrorAction SilentlyContinue
  Update-WebUi; $webOut.Text = '웹 공유를 지웠습니다.'
})
Update-WebUi

# 단계 버튼
$navBtns = @()
for ($i = 0; $i -lt $pages.Count; $i++) {
  # 단계 이름 + 그 단계가 무엇을 하는지 한 줄
  $nb = New-Object Windows.Forms.Panel; $nb.Width = 230; $nb.Height = 56; $nb.Margin = New-Object Windows.Forms.Padding(0); $nb.Cursor = 'Hand'; $nb.Tag = $i
  $t1 = New-Object Windows.Forms.Label; $t1.Text = ('{0}   {1}' -f ($i + 1), $pages[$i].Tag.Title); $t1.Font = $FT.Nav; $t1.AutoSize = $true; $t1.Location = New-Object Drawing.Point(20, 9); $t1.Tag = $i
  $t2 = New-Object Windows.Forms.Label; $t2.Text = $pages[$i].Tag.Nav; $t2.Font = $FT.Small; $t2.AutoSize = $true; $t2.Location = New-Object Drawing.Point(40, 31); $t2.Tag = $i
  $t2.ForeColor = [Drawing.Color]::FromArgb(107, 114, 128)
  foreach ($x in @($t1, $t2)) { $x.Add_Click({ Show-Page $this.Tag }); $x.Cursor = 'Hand' }
  $nb.Controls.Add($t1); $nb.Controls.Add($t2); $nb.Tag = @{ I = $i; T = $t1; S = $t2 }
  $nb.Add_Click({ Show-Page $this.Tag.I })
  $Tip.SetToolTip($nb, $pages[$i].Tag.Sub); $Tip.SetToolTip($t1, $pages[$i].Tag.Sub); $Tip.SetToolTip($t2, $pages[$i].Tag.Sub)
  $navHost.Controls.Add($nb); $navBtns += $nb
}
# X 눌러도 트레이로 남기기 (사용자별 설정, HKCU 에 저장 · 비밀번호 같은 건 없음)
$PrefKey = 'HKCU:\Software\K2-Shared-Setup'
$chkTray = New-Object Windows.Forms.CheckBox; $chkTray.Text = 'X 눌러도 트레이에 남기기'; $chkTray.Dock = 'Bottom'; $chkTray.Height = 30
$chkTray.ForeColor = [Drawing.Color]::FromArgb(203, 213, 225); $chkTray.BackColor = $CL.Side; $chkTray.Font = $FT.Small; $chkTray.Padding = New-Object Windows.Forms.Padding(22, 0, 0, 0); $chkTray.Cursor = 'Hand'
try { $chkTray.Checked = ((Get-ItemProperty -Path $PrefKey -Name CloseToTray -ErrorAction Stop).CloseToTray -eq 1) } catch { }
$Tip.SetToolTip($chkTray, "켜 두면 창의 X 를 눌러도 앱이 꺼지지 않고 화면 오른쪽 아래 트레이로 들어갑니다.`n트레이 아이콘을 두 번 누르면 다시 열리고, 완전히 끄려면 아이콘 오른쪽 클릭 → 완전히 종료.")
$chkTray.Add_CheckedChanged({
  try { if (-not (Test-Path $PrefKey)) { New-Item -Path $PrefKey -Force | Out-Null }; Set-ItemProperty -Path $PrefKey -Name CloseToTray -Value ([int]$chkTray.Checked) -Type DWord } catch { }
})
$appTray = New-Object Windows.Forms.NotifyIcon; $appTray.Icon = [Drawing.SystemIcons]::Application; $appTray.Text = 'K2 공유폴더 설정'
$appMenu = New-Object Windows.Forms.ContextMenuStrip
$miOpen = $appMenu.Items.Add('열기'); $miExit = $appMenu.Items.Add('완전히 종료'); $appTray.ContextMenuStrip = $appMenu
$script:ReallyClose = $false; $script:TrayTold = $false
function Show-AppWindow { $form.Show(); $form.WindowState = 'Normal'; $form.Activate(); $appTray.Visible = $false }
$appTray.Add_DoubleClick({ Show-AppWindow }); $miOpen.Add_Click({ Show-AppWindow })
$miExit.Add_Click({ $script:ReallyClose = $true; $appTray.Visible = $false; $form.Close() })
$form.Add_FormClosing({
  if ($chkTray.Checked -and -not $script:ReallyClose -and -not $Snapshot -and $_.CloseReason -eq 'UserClosing') {
    $_.Cancel = $true; $form.Hide(); $appTray.Visible = $true
    if (-not $script:TrayTold) { $appTray.ShowBalloonTip(4000, 'K2 공유폴더 설정', '트레이에서 계속 실행 중입니다. 두 번 누르면 다시 열리고, 오른쪽 클릭 → 완전히 종료로 끕니다.', 'Info'); $script:TrayTold = $true }
  }
})
$form.Add_FormClosed({ $appTray.Visible = $false; $appTray.Dispose() })
$lnkUpd = New-Object Windows.Forms.LinkLabel; $lnkUpd.Dock = 'Bottom'; $lnkUpd.Height = 26; $lnkUpd.Visible = $false; $lnkUpd.Font = $FT.Small
$lnkUpd.LinkColor = [Drawing.Color]::FromArgb(96, 165, 250); $lnkUpd.ActiveLinkColor = [Drawing.Color]::White; $lnkUpd.BackColor = $CL.Side; $lnkUpd.Padding = New-Object Windows.Forms.Padding(22, 4, 0, 0)
$script:UpdM = $null; $script:UpdNames = @()
function Test-K2Update([bool]$tell) {
  try {
    $m = Get-K2Manifest; $n = @(Get-K2Pending $m $PSScriptRoot $null)
    if ($n.Count) { $script:UpdM = $m; $script:UpdNames = $n; $lnkUpd.Text = "▲ 새 버전 $($m.version) 있음 — 눌러서 업데이트"; $lnkUpd.Visible = $true }
    elseif ($tell) { [void][Windows.Forms.MessageBox]::Show($form, "최신 버전입니다 ($($m.version)).", '업데이트') }
  } catch { if ($tell) { [void][Windows.Forms.MessageBox]::Show($form, "업데이트 확인을 못 했습니다 (인터넷 연결 확인): $($_.Exception.Message)", '업데이트') } }
}
$lnkUpd.Add_LinkClicked({
  if ($script:DryRun) { [void][Windows.Forms.MessageBox]::Show($form, '미리보기 모드에서는 업데이트하지 않습니다.', '업데이트'); return }
  $m = $script:UpdM; $names = $script:UpdNames
  if (-not (Ask ("새 버전 $($m.version) 으로 업데이트합니다.`n바뀌는 파일: " + ($names -join ', ') + "`n`n아이디·권한·설정은 그대로이고, 앱이 다시 열립니다. 웹 공유와 백업 도우미도 새 버전으로 다시 켜집니다.") '업데이트')) { return }
  $form.Cursor = 'WaitCursor'
  try {
    Install-K2Update $m $PSScriptRoot $names | Out-Null
    $note = @()
    if (Test-Path -LiteralPath $AgentScript) { Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'K2ShareSetup.ps1') -Destination $AgentScript -Force; if (@(Get-AgentProcess).Count) { Stop-Agent; Start-Sleep -Milliseconds 500; Start-Agent; $note += '백업 도우미 다시 켬' } }
    $wsrc = Join-Path $PSScriptRoot 'K2WebShare.ps1'; $wdst = Join-Path $StateDir 'K2WebShare.ps1'
    if ((Test-Path -LiteralPath $wdst) -and (Test-Path -LiteralPath $wsrc)) {
      Copy-Item -LiteralPath $wsrc -Destination $wdst -Force
      foreach ($pr in @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like '*K2WebShare.ps1*' })) {
        $args0 = ($pr.CommandLine -replace '^\s*"?[^"]*powershell\.exe"?\s*', '')
        Stop-Process -Id $pr.ProcessId -Force; Start-Sleep -Milliseconds 800
        Start-Process powershell.exe -ArgumentList ($args0 + ' -NoUpdate') -WindowStyle Hidden | Out-Null; $note += '웹 공유 다시 켬'
      }
    }
    [void][Windows.Forms.MessageBox]::Show($form, "업데이트했습니다 ($($m.version)). " + ($note -join ', ') + "`n앱을 다시 엽니다.", '업데이트')
    Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$(Join-Path $PSScriptRoot 'K2ShareSetup.ps1')`"" | Out-Null
    $script:ReallyClose = $true; $form.Close()
  } catch { [void][Windows.Forms.MessageBox]::Show($form, "업데이트하지 못했습니다 (앱은 그대로): $($_.Exception.Message)", '업데이트') } finally { $form.Cursor = 'Default' }
})
$side.Controls.Add($navHost); $side.Controls.Add($lnkUpd); $side.Controls.Add($chkTray); $side.Controls.Add($modeTag); $side.Controls.Add($brand)
$form.Controls.Add($main); $form.Controls.Add($side)

$script:Cur = 0
function Show-Page([int]$i) {
  for ($k = 0; $k -lt $pages.Count; $k++) {
    $pages[$k].Visible = ($k -eq $i)
    $on = ($k -eq $i)
    $navBtns[$k].BackColor = $(if ($on) { $CL.SideSel } else { $CL.Side })
    $navBtns[$k].Tag.T.ForeColor = $(if ($on) { [Drawing.Color]::White } else { $CL.SideTxt })
    $navBtns[$k].Tag.T.Font = $(if ($on) { New-Object Drawing.Font($FontName, 10, [Drawing.FontStyle]::Bold) } else { $FT.Nav })
    $navBtns[$k].Tag.S.ForeColor = $(if ($on) { [Drawing.Color]::FromArgb(147, 197, 253) } else { [Drawing.Color]::FromArgb(107, 114, 128) })
  }
  $hTitle.Text = $pages[$i].Tag.Title; $hSub.Text = $pages[$i].Tag.Sub
  $btnPrev.Visible = ($i -gt 0); $btnNext.Visible = ($i -lt $pages.Count - 1)
  $btnNext.Text = $(if ($i -eq 4) { '검토로 →' } else { '다음 →' })
  $footInfo.Text = ('{0} / {1} 단계' -f ($i + 1), $pages.Count)
  $script:Cur = $i
  if ($i -eq 5 -and $out.TextLength -eq 0) { Show-Plan | Out-Null }
  if ($i -eq 4) { Update-BackupMgr }
  if ($i -eq 7) { Update-AuditUi }
  if ($i -eq 8) { Update-AccUi }
  if ($i -eq 9) { Update-WebUi }
}
$btnPrev.Add_Click({ Show-Page ($script:Cur - 1) }); $btnNext.Add_Click({ Show-Page ($script:Cur + 1) })

function Get-ConfigFromGui {
  $cfg = Get-DefaultConfig
  $cfg.Mode = $(if ($rbShared.Checked) { 'shared' } else { 'person' })
  $cfg.ReadAccount = $tbRead.Text.Trim()
  $cfg.People = @($tbPeople.Lines | ForEach-Object { $_.Trim() } | Where-Object { $_ })
  foreach ($f in $OwnerFolders) { $cfg.Writers[$f] = $Combos[$f].Text.Trim() }
  $cfg.ShareName = $tbShare.Text.Trim()
  $ips = @($IpChecks | Where-Object { $_.Checked } | ForEach-Object { $_.Text })
  $ips += @($tbExtra.Text -split '[,\s;]+' | Where-Object { $_ })
  $cfg.IPs = @($ips | Where-Object { $pc.IPs -notcontains $_ })
  $cfg.CloseOther445 = $chkOther.Checked; $cfg.DisableGuest = $chkGuest.Checked
  $cfg.AuditOn = $chkAudit.Checked
  $cfg.BackupOn = $chkBk.Checked; $cfg.BackupDest = $tbDest.Text.Trim(); $cfg.BackupFreq = $cbFreq.Text; $cfg.BackupDay = $cbDay.Text; $cfg.BackupTime = $dtTime.Value.ToString('HH:mm')
  return $cfg
}
function Show-Plan {
  $out.Clear()
  $form.Cursor = 'WaitCursor'
  try { $plan = New-Plan (Get-ConfigFromGui) } finally { $form.Cursor = 'Default' }
  $out.AppendText((Format-Plan $plan).Replace("`n", "`r`n").Replace("`r`r", "`r"))
  $out.SelectionStart = 0; $out.ScrollToCaret()
  return $plan
}

function Read-PasswordBox([string]$acc, [string]$msg, [bool]$twice = $true) {
  $d = New-Object Windows.Forms.Form; $d.Text = "비밀번호 · $acc"; $d.FormBorderStyle = 'FixedDialog'; $d.MaximizeBox = $false; $d.MinimizeBox = $false
  $d.StartPosition = 'CenterParent'; $d.AutoScaleMode = 'Dpi'; $d.AutoSize = $true; $d.AutoSizeMode = 'GrowAndShrink'; $d.BackColor = [Drawing.Color]::White; $d.Font = $FT.Base
  $t = New-Object Windows.Forms.TableLayoutPanel; $t.ColumnCount = 2; $t.AutoSize = $true; $t.Padding = New-Object Windows.Forms.Padding(20)
  $hd = New-Label $msg $FT.Base $CL.Sub; $hd.MaximumSize = New-Object Drawing.Size(380, 0); $t.Controls.Add($hd, 0, 0); $t.SetColumnSpan($hd, 2)
  $a = New-Object Windows.Forms.TextBox; $a.UseSystemPasswordChar = $true; $a.Width = 230
  $b = New-Object Windows.Forms.TextBox; $b.UseSystemPasswordChar = $true; $b.Width = 230
  $t.Controls.Add((New-Label '비밀번호' $FT.Base $CL.Sub), 0, 1); $t.Controls.Add($a, 1, 1)
  if ($twice) { $t.Controls.Add((New-Label '한 번 더' $FT.Base $CL.Sub), 0, 2); $t.Controls.Add($b, 1, 2) }
  $err = New-Label '' $FT.Small $CL.Bad; $t.Controls.Add($err, 0, 3); $t.SetColumnSpan($err, 2)
  $fl = New-Object Windows.Forms.FlowLayoutPanel; $fl.AutoSize = $true; $fl.FlowDirection = 'RightToLeft'; $fl.Dock = 'Fill'
  $ok = New-Button '확인' $true; $cn = New-Button '취소'; $fl.Controls.Add($ok); $fl.Controls.Add($cn); $t.Controls.Add($fl, 0, 4); $t.SetColumnSpan($fl, 2)
  $d.Controls.Add($t); $d.AcceptButton = $ok; $d.CancelButton = $cn
  $script:pwRes = $null
  $ok.Add_Click({
    if ($a.TextLength -lt 8) { $err.Text = '8자 이상으로 정해 주세요.'; return }
    if ($twice -and $a.Text -ne $b.Text) { $err.Text = '두 칸이 다릅니다.'; return }
    $ss = New-Object System.Security.SecureString; foreach ($ch in $a.Text.ToCharArray()) { $ss.AppendChar($ch) }; $ss.MakeReadOnly()
    $script:pwRes = $ss; $a.Clear(); $b.Clear(); $d.DialogResult = 'OK'; $d.Close()
  })
  [void]$d.ShowDialog($form); $a.Clear(); $b.Clear()
  return $script:pwRes
}
function Ask([string]$text, [string]$title = '확인') { return ([Windows.Forms.MessageBox]::Show($form, $text, $title, 'OKCancel', 'Question') -eq 'OK') }

$btnPlan.Add_Click({ Show-Plan | Out-Null })
$btnApply.Add_Click({
  $plan = Show-Plan
  if ($plan.Errors.Count) { [void][Windows.Forms.MessageBox]::Show($form, "고쳐야 할 것이 있어 적용하지 않았습니다.`n`n" + ($plan.Errors -join "`n"), '적용 불가', 'OK', 'Warning'); return }
  $wtxt = if ($plan.Warnings.Count) { "`n`n확인할 것:`n· " + ($plan.Warnings -join "`n· ") } else { '' }
  if (-not (Ask ("위 미리보기 내용대로 적용할까요? (나중에 [되돌리기] 가능)" + $wtxt) '적용')) { return }
  foreach ($s in $plan.Steps) {
    if ($s.Kind -eq 'User' -and $s.A.New -and -not $script:Pw[$s.A.Name]) {
      $pw = Read-PasswordBox $s.A.Name "새 계정 '$($s.A.Name)' 의 비밀번호를 정하세요. 이 계정을 쓸 사람에게 따로 알려 주세요."
      if (-not $pw) { Write-Out '비밀번호 입력을 취소해서 적용하지 않았습니다.'; return }
      $script:Pw[$s.A.Name] = $pw
    }
  }
  $out.AppendText("`r`n")
  $form.Cursor = 'WaitCursor'
  try {
    $ok = Start-Apply $plan
    if ($ok) {
      $cfg = $plan.Cfg; $wf = $OwnerFolders | Where-Object { $cfg.Writers[$_] -and $script:Pw[$cfg.Writers[$_]] } | Select-Object -First 1
      $out.AppendText("`r`n")
      Start-SelfTest $cfg.ShareName $plan.Readers[0] $(if ($wf) { $cfg.Writers[$wf] } else { '' }) $wf | Out-Null
    }
  } finally { $form.Cursor = 'Default' }
})
$btnTest.Add_Click({
  $cfg = Get-ConfigFromGui
  if (-not (Get-SmbShare -Name $cfg.ShareName -ErrorAction SilentlyContinue)) { Write-Out "공유 '$($cfg.ShareName)'이(가) 없습니다. 먼저 적용하세요."; return }
  $reader = $(if ($cfg.Mode -eq 'shared') { $cfg.ReadAccount } else { $cfg.People[0] })
  $out.Clear(); $form.Cursor = 'WaitCursor'
  try { Start-SelfTest $cfg.ShareName $reader '' '' | Out-Null } finally { $form.Cursor = 'Default' }
})
$btnPw.Add_Click({ Start-PwReset $form; Write-Out '비밀번호 새로 만들기를 했습니다 (기록: 비밀번호_변경.log, 비밀번호는 남기지 않음).' })
$btnUndo.Add_Click({
  $f = Get-LatestRB
  if (-not $f) { Write-Out '되돌릴 적용 기록이 없습니다.'; return }
  $rb = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
  if (-not (Ask ("가장 최근 적용을 되돌립니다.`n`n· " + ((Format-RB $rb) -join "`n· ") + "`n`n공유폴더 안 파일은 지우지 않습니다. 진행할까요?") '되돌리기')) { return }
  $out.Clear(); $form.Cursor = 'WaitCursor'
  try { Start-Rollback $f } finally { $form.Cursor = 'Default' }
})
$btnRec.Add_Click({
  $txt = if (Test-Path -LiteralPath $RecordFile) { Get-Content -LiteralPath $RecordFile -Raw -Encoding UTF8 } else {
    "[10. 구축 기록]`r`n- PC 이름   : $env:COMPUTERNAME`r`n- 공유 이름 : $($tbShare.Text.Trim())  (\\$env:COMPUTERNAME\$($tbShare.Text.Trim()))" }
  [Windows.Forms.Clipboard]::SetText($txt); Write-Out "`r`n구축 기록을 복사했습니다 (문서 10번에 붙여 넣기):`r`n$txt"
})

Show-Page 0

if ($Snapshot) {
  # 시험용: 각 화면을 PNG 로 저장하고 닫음 (아무것도 바꾸지 않음)
  if (-not (Test-Path $Snapshot)) { New-Item -ItemType Directory -Path $Snapshot | Out-Null }
  $form.Add_Shown({
    $form.Refresh()
    for ($i = 0; $i -lt $pages.Count; $i++) {
      Show-Page $i; if ($i -eq 5) { Show-Plan | Out-Null }; if ($i -eq 3 -and $env:K2_SNAP_SCAN) { $btnScan.PerformClick() }
      [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 300; [Windows.Forms.Application]::DoEvents()
      $bmp = New-Object Drawing.Bitmap($form.Width, $form.Height)
      $form.DrawToBitmap($bmp, (New-Object Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
      $bmp.Save((Join-Path $Snapshot ('page{0}.png' -f ($i + 1))), [Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
    }
    $form.Close()
  })
}
$form.Add_Shown({ $form.Activate(); if (-not $Auto) { $ut = New-Object Windows.Forms.Timer; $ut.Interval = 1500; $ut.Add_Tick({ $this.Stop(); Test-K2Update $false }); $ut.Start() } }); [Windows.Forms.Application]::Run($form)
