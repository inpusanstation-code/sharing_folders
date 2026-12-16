# 저장소에 올리기 전에 실행: version.json (버전 + 파일별 SHA256) 을 다시 만듭니다.  예) .\make_version.ps1 1.3
param([Parameter(Mandatory)][string]$Version)
$files = 'K2ShareSetup.ps1', 'K2WebShare.ps1', 'K2Diag.ps1', '사용법.txt', '실행.bat', '한번에_적용.bat', '미리보기_시험.bat', '비밀번호_새로만들기.bat', '접속_점검.bat', 'K2Connect.ps1', '공유폴더_연결.bat'
$o = [ordered]@{ version = $Version; date = (Get-Date -Format 'yyyy-MM-dd'); files = [ordered]@{} }
foreach ($f in $files) { $o.files[$f] = (-join ([Security.Cryptography.SHA256]::Create().ComputeHash([IO.File]::ReadAllBytes((Join-Path $PSScriptRoot $f))) | ForEach-Object { $_.ToString('x2') })) }
[IO.File]::WriteAllText((Join-Path $PSScriptRoot 'version.json'), ($o | ConvertTo-Json -Depth 3), (New-Object Text.UTF8Encoding($false)))