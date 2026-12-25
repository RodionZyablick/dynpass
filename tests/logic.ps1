# Rotation logic with simulated Windows and Telegram. Runs on any OS.
. "$PSScriptRoot/../dynpass.ps1"
$Dir = Join-Path ([IO.Path]::GetTempPath()) "dynpass-$([guid]::NewGuid())"
[void](New-Item -ItemType Directory $Dir)
$StateFile = Join-Path $Dir 'state.json'; $LogFile = Join-Path $Dir 'log.txt'
$RetryCount = 3; $RetryDelay = 0
$env:COMPUTERNAME = 'PC'
$real = 'old1'; $last = ''; $calls = ''; $id = 0; $offline = 0; $failed = 0
$crashBefore = $crashAfter = $deny = $false

function Test-WinPassword($p) { $p -ceq $script:real }
function Set-WinPassword($old, $new) {
    if ($script:crashBefore) { throw 'crash' }
    if ($script:deny) { return 2245 }
    if ($old -cne $script:real) { return 86 }
    $script:real = $new
    if ($script:crashAfter) { throw 'crash' }
    0
}
function Invoke-Tg($Token, $Method, $Body) {
    if ($script:offline -gt 0) { $script:offline--; throw 'offline' }
    if ($Method -eq 'sendMessage') { $script:note = $Body.text }
    $script:id++; $script:calls += "$Method "
    if ($Body.text -match '<code>(.+)</code>') { $script:last = $Matches[1] }
    [pscustomobject]@{ message_id = $script:id }
}
function Check($Name, $Ok) {
    if ($Ok) { "PASS $Name" } else { "FAIL $Name"; $script:failed++ }
}

Save-State ([pscustomobject]@{ token = 't'; chat = 1; current = 'old1'; msgId = 0; pending = ''; pendingMsgId = 0; off = $false })
Check 'rotates to the delivered password' ((Invoke-Rotate) -and $real -ceq $last)
$old = $real
Check 'rotates again and deletes the old message' ((Invoke-Rotate) -and $real -cne $old -and $calls -match 'deleteMessage')
$old = $real; $offline = 3
Check 'offline: password is kept' (-not (Invoke-Rotate) -and $real -ceq $old)
$offline = 2
Check 'retries until delivered' ((Invoke-Rotate) -and $real -ceq $last)
$old = $real; $crashBefore = $true; try { Invoke-Rotate } catch {}; $crashBefore = $false
Check 'crash before change: old password valid' ($real -ceq $old)
Check 'recovers' ((Invoke-Rotate) -and $real -ceq $last)
$crashAfter = $true; try { Invoke-Rotate } catch {}; $crashAfter = $false
Check 'crash after change: delivered password valid' ($real -ceq $last)
Check 'recovers' ((Invoke-Rotate) -and $real -ceq $last)
$old = $real; $deny = $true
Check 'Windows refuses: old password valid' (-not (Invoke-Rotate) -and $real -ceq $old)
$deny = $false
Check 'works after refusal' ((Invoke-Rotate) -and $real -ceq $last)
$now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
function Msg($Text, $Chat = 1, $Date = $now, $Type = 'private') {
    Invoke-BotMessage ([pscustomobject]@{ text = $Text; date = $Date; chat = [pscustomobject]@{ id = $Chat; type = $Type } })
}
$old = $real
Msg 'Remove password' 2;  Check 'stranger is ignored' ($real -ceq $old)
Msg 'Remove password' 1 $now 'group'; Check 'group chat is ignored' ($real -ceq $old)
Msg 'Remove password' 1 ($now - 7200); Check 'stale command is ignored' ($real -ceq $old)
Msg 'hello'; Check 'other text changes nothing' ($real -ceq $old)
$deny = $true; Msg '/off'; $deny = $false
Check 'refused removal keeps password and state' ($real -ceq $old -and -not (Get-State).off)
Msg 'Снять пароль'; Check 'button removes the password' ($real -ceq '' -and (Get-State).off)
Check 'unlock does not rotate while removed' ((Invoke-Rotate) -and $real -ceq '')
Msg '/off'; Check 'second press is harmless' ($real -ceq '')
$offline = 3; Msg '/on'; Check 'turning on offline changes nothing' ($real -ceq '')
Msg 'Turn password on'; Check 'button turns it on' ($real -cne '' -and $real -ceq $last -and -not (Get-State).off)
$old = $real; Msg '/on'; Check 'second press does not rotate' ($real -ceq $old)
$crashAfter = $true; Msg '/off'; $crashAfter = $false
Check 'crash after removal' ($real -ceq '')
Msg '/on'; Check 'recovers' ($real -ceq $last -and $real -cne '')
$real = 'manual'
Check 'manual change is never overwritten' (-not (Invoke-Rotate) -and $real -ceq 'manual')

$many = 1..300 | ForEach-Object { New-Password }
Check 'password format' (-not ($many | Where-Object { $_ -cnotmatch '^[a-hjkmnp-z2-9]{4}(-[a-hjkmnp-z2-9]{4}){2}$' -or $_ -notmatch '[a-z]' -or $_ -notmatch '\d' }))
Check 'passwords are unique' (@($many | Select-Object -Unique).Count -eq 300)
$Config.digitsOnly = $true
Check 'digits only' ((New-Password) -match '^\d{4}-\d{4}-\d{4}$')
Check 'languages have the same keys' (-not (Compare-Object @($Strings.en.Keys) @($Strings.ru.Keys)))

Remove-Item $Dir -Recurse -Force
if ($failed) { exit 1 }
