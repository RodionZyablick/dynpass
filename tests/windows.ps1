# Real Windows API check for CI. Needs admin rights, creates a temporary user
# and CHANGES THE PASSWORD POLICY of the machine, so do not run it on your own computer.
. "$PSScriptRoot/../dynpass.ps1"
$Dir = Join-Path $env:TEMP "dynpass-$([guid]::NewGuid())"
[void](New-Item -ItemType Directory $Dir)
$StateFile = Join-Path $Dir 'state.json'; $LogFile = Join-Path $Dir 'log.txt'
$RetryCount = 1; $TaskName = 'DynPassTest'; $failed = 0; $last = ''
$realUser = $env:USERNAME; $user = 'dynpasstest'; $first = New-Password
function Invoke-Tg($Token, $Method, $Body) {
    if ($Body.text -match '<code>(.+)</code>') { $script:last = $Matches[1] }
    [pscustomobject]@{ message_id = 1 }
}
function Set-Policy([int]$Complexity) {
    $inf = Join-Path $Dir 'policy.inf'
    "[Unicode]`r`nUnicode=yes`r`n[System Access]`r`nMinimumPasswordLength = 0`r`nPasswordComplexity = $Complexity`r`n[Version]`r`nsignature=`"`$CHICAGO`$`"`r`nRevision=1" |
        Set-Content -LiteralPath $inf -Encoding Unicode
    secedit /configure /db (Join-Path $Dir 'policy.sdb') /cfg $inf /areas SECURITYPOLICY /quiet
    "secedit exit code $LASTEXITCODE, complexity $Complexity"
}
function Check($Name, $Ok) {
    if ($Ok) { "PASS $Name" } else { "FAIL $Name"; $script:failed++ }
}
try {
    [void](New-LocalUser -Name $user -Password (ConvertTo-SecureString $first -AsPlainText -Force))
    Add-LocalGroupMember -SID 'S-1-5-32-545' -Member $user
    $env:USERNAME = $user
    Check 'valid password accepted' (Test-WinPassword $first)
    Check 'wrong password rejected' (-not (Test-WinPassword 'wrong-pass-1'))
    Save-State ([pscustomobject]@{ token = 't'; chat = 1; current = $first; msgId = 0; pending = ''; pendingMsgId = 0; off = $false })
    Check 'state is encrypted' ([IO.File]::ReadAllText($StateFile) -notmatch [regex]::Escape($first))
    Check 'first rotation' (Invoke-Rotate)
    Check 'delivered password works' (Test-WinPassword $last)
    Check 'old password does not' (-not (Test-WinPassword $first))
    Check 'second rotation' ((Invoke-Rotate) -and (Test-WinPassword $last))
    Check 'empty password is not accepted while one is set' (-not (Test-WinPassword ''))
    # Windows Server demands complex passwords by default, Windows 10 and 11 do not
    Set-Policy 1
    Check 'strict policy: removal refused, password kept' (-not (Invoke-Off) -and (Test-WinPassword $last) -and -not (Get-State).off)
    Set-Policy 0
    Check 'password removed' ((Invoke-Off) -and (Test-WinPassword ''))
    Check 'removed password no longer works' (-not (Test-WinPassword $last))
    Check 'password turned back on' ((Invoke-Rotate -TurnOn) -and (Test-WinPassword $last) -and -not (Test-WinPassword ''))
    if (Test-Path $LogFile) { Get-Content $LogFile -Encoding UTF8 }
    $env:USERNAME = $realUser
    Register-DynPassTask 'C:\some path\dynpass.ps1'
    Check 'task has logon and unlock triggers' (@((Get-ScheduledTask $TaskName).Triggers).Count -eq 2)
} finally {
    $env:USERNAME = $realUser
    Unregister-ScheduledTask $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Remove-LocalUser $user -ErrorAction SilentlyContinue
    Remove-Item $Dir -Recurse -Force
}
if ($failed) { exit 1 }
