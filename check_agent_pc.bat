<# :
@echo off
rem Read-only check of a company PC for dialer bots. Writes a report to the Desktop, changes nothing else.
set "SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "iex (Get-Content -Raw -LiteralPath $env:SELF)"
pause
exit /b
#>
$ErrorActionPreference = 'SilentlyContinue'
$report = Join-Path ([Environment]::GetFolderPath('Desktop')) "pc_check_$($env:COMPUTERNAME)_$($env:USERNAME).txt"
$tools  = 'autohotkey|autoit|autoclick|auto ?dial|macro|selenium|playwright|puppeteer|chromedriver|edgedriver|geckodriver|python|node\.exe|anydesk|teamviewer|rustdesk|ultraviewer'
$traces = 'readymode|auto ?dial|autoclick'
# A number to search for is passed in, so it is not written in this file.
if ($env:PCCHECK_NUMBER) { $traces += "|$env:PCCHECK_NUMBER" }

function Section($title, $items) {
    "`r`n===== $title =====" | Add-Content $report
    $text = ($items | Out-String -Width 300).Trim()
    if (-not $text) { $text = 'nothing found' }
    $text | Add-Content $report
}

"PC check: $env:COMPUTERNAME / $env:USERNAME / $(Get-Date)" | Set-Content $report
Write-Host 'Checking this PC, this can take a few minutes...'

$procs = Get-CimInstance Win32_Process
Section 'Running bot or remote-control programs' ($procs | Where-Object { "$($_.Name) $($_.CommandLine)" -match $tools -and $_.ProcessId -ne $PID } |
    ForEach-Object { "$($_.Name) | started $($_.CreationDate) | $($_.CommandLine)" })
Section 'Browser being driven by a program' ($procs | Where-Object { $_.Name -match 'chrome|msedge' -and $_.CommandLine -match 'remote-debugging|enable-automation|load-extension|headless' } |
    ForEach-Object { "$($_.Name) | $($_.CommandLine)" } | Select-Object -Unique)

Section 'Installed bot or remote-control programs' (Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*' |
    Where-Object { $_.DisplayName -match $tools } | ForEach-Object { "$($_.DisplayName) | installed $($_.InstallDate)" })

Section 'Scheduled tasks (not from Microsoft)' (Get-ScheduledTask | Where-Object { $_.TaskPath -notlike '\Microsoft\*' } |
    ForEach-Object { "$($_.TaskName) | $($_.Actions.Execute) $($_.Actions.Arguments)" })
Section 'Programs that start with Windows' (Get-CimInstance Win32_StartupCommand | ForEach-Object { "$($_.Name) | $($_.Command)" })

$browsers = "$env:LOCALAPPDATA\Google\Chrome\User Data", "$env:LOCALAPPDATA\Microsoft\Edge\User Data", "$env:LOCALAPPDATA\BraveSoftware\Brave-Browser\User Data", "$env:LOCALAPPDATA\AVAST Software\Browser\User Data", "$env:APPDATA\Opera Software\Opera Stable", "$env:APPDATA\Opera Software\Opera GX Stable"
$profiles = @($browsers | ForEach-Object { Get-ChildItem $_ -Directory | Where-Object { $_.Name -match '^(Default|Profile \d+)$' } })
# Opera can also keep its profile in the top folder itself.
$profiles += @(Get-Item ($browsers -match 'Opera'))

Section 'Browser extensions' ($profiles | ForEach-Object {
    $p = $_
    Get-ChildItem "$($p.FullName)\Extensions\*\*\manifest.json" | ForEach-Object {
        $m = Get-Content -Raw -LiteralPath $_.FullName | ConvertFrom-Json
        "$($p.Name) | $($m.name) | id $($_.Directory.Parent.Name) | added $($_.Directory.Parent.CreationTime)"
    }
})

# Browser history and extension storage (where userscripts live). Text search only, so no dates.
Section 'Dialer or bot traces in browser history and extension storage' ($profiles | ForEach-Object {
    $files = @(Get-Item "$($_.FullName)\History") + @(Get-ChildItem "$($_.FullName)\Local Extension Settings" -Recurse -File)
    foreach ($f in $files) {
        $copy = Join-Path $env:TEMP 'pc_check_copy.tmp'
        Remove-Item $copy
        Copy-Item -LiteralPath $f.FullName $copy   # the browser keeps the original locked
        $raw = Get-Content -Raw -LiteralPath $copy -Encoding UTF8
        # Query strings are cut off so no session tokens end up in the report.
        [regex]::Matches("$raw", 'https?://[\w\.\-/%]+') | ForEach-Object { $_.Value } |
            Where-Object { $_ -match $traces } | Select-Object -Unique -First 60 | ForEach-Object { "$($f.FullName) | $_" }
        if ($f.Name -ne 'History' -and "$raw" -match $traces) { "MENTIONS dialer/bot: $($f.FullName)" }
    }
    Remove-Item (Join-Path $env:TEMP 'pc_check_copy.tmp')
})

$folders = "$env:USERPROFILE\Desktop", "$env:USERPROFILE\Downloads", "$env:USERPROFILE\Documents"
Section 'Script files that mention the dialer' ($folders | ForEach-Object {
    Get-ChildItem $_ -Recurse -File -Include *.py, *.js, *.ahk, *.au3, *.ps1, *.bat, *.vbs, *.json, *.txt |
        Where-Object { $_.Length -lt 2MB -and $_.FullName -ne $env:SELF -and $_.FullName -ne $report } |
        Where-Object { Select-String -LiteralPath $_.FullName -Pattern $traces -Quiet } |
        ForEach-Object { "$($_.FullName) | created $($_.CreationTime) | changed $($_.LastWriteTime)" }
})

Section 'Typed PowerShell commands that mention bot tools' (Get-Content (Get-PSReadLineOption).HistorySavePath |
    Where-Object { $_ -match "$tools|$traces" })

# BlueStacks (Android emulator) can record clicks and replay them.
Section 'BlueStacks macros (recorded clicks)' (Get-ChildItem "$env:ProgramData\BlueStacks*\Engine\UserData\InputMapper\UserScripts" -Recurse -File |
    ForEach-Object { "$($_.Name) | created $($_.CreationTime) | changed $($_.LastWriteTime)" })

# Who connected to this PC with AnyDesk, and when. Your own sessions show here too.
$logs = @(Get-Item "$env:ProgramData\AnyDesk\connection_trace.txt", "$env:APPDATA\AnyDesk\connection_trace.txt")
$incoming = if (-not $logs) { 'AnyDesk connection log not found' } else {
    # The log is two-byte text; dropping the empty bytes makes it searchable.
    (Get-Content -LiteralPath $logs.FullName) -replace "`0", '' | Where-Object { $_ -match 'Incoming' }
}
Section 'Incoming AnyDesk connections' $incoming

Write-Host "Done. Report saved to: $report"
