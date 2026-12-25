# DynPass: one-time Windows password delivered to Telegram
param([switch]$Install, [switch]$Uninstall, [switch]$Rotate, [switch]$Bot)

$ErrorActionPreference = 'Stop'
$TaskName  = 'DynPass'
$BotTask   = 'DynPassBot'
$Dir       = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'DynPass'
$StateFile = Join-Path $Dir 'state.json'
$LogFile   = Join-Path $Dir 'log.txt'
$RetryCount = 60   # delivery attempts
$RetryDelay = 30   # seconds between attempts
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# Optional settings, see config.json
$Config = @{ language = 'auto'; passwordLength = 12; digitsOnly = $false; proxy = ''; commandMaxAgeMinutes = 60 }
$ConfigFile = Join-Path $PSScriptRoot 'config.json'
if (Test-Path -LiteralPath $ConfigFile) {
    $json = [IO.File]::ReadAllText($ConfigFile) | ConvertFrom-Json
    foreach ($p in $json.PSObject.Properties) { $Config[$p.Name] = $p.Value }
}

$Strings = @{
    en = @{
        btnOff    = 'Remove password'
        btnOn     = 'Turn password on'
        offDone   = '{0}: the password is REMOVED. Anyone can open the laptop now. Rotation is paused.'
        offAlready= '{0}: the password is already removed.'
        onAlready = '{0}: the password is already on.'
        ready     = '{0} is online. The password is {1}.'
        stOn      = 'on'
        stOff     = 'removed'
        stale     = '{0}: ignored a command sent {1} min ago. Press the button again if you still need it.'
        failed    = '{0}: the command failed. {1}'
        manualLog = 'Stored password is not valid, rotation stopped'
        manualMsg = 'DynPass: the Windows password was changed manually. Rotation is off, run install.bat again.'
        nextMsg   = 'Next password ({0}):\n{1}\nIf it does not work, use the previous one.'
        tgDown    = 'Telegram is unreachable: {0}'
        notSent   = 'Not delivered, password left unchanged'
        denyLog   = 'Windows refused the change, code {0}'
        denyMsg   = 'DynPass: Windows refused the change (code {0}). The PREVIOUS password is still valid.'
        changed   = 'Password changed'
        user      = 'Windows user: {0}\n'
        msAccount = 'This is a Microsoft or work account, its password cannot be changed this way. First switch: Settings > Accounts > Your info > Sign in with a local account instead.'
        askPass   = 'Current Windows password (not the PIN)'
        emptyPass = 'Empty password. Set any password in Windows settings first.'
        wrongPass = 'Wrong password. Nothing was changed.'
        askToken  = 'Bot token from @BotFather'
        writeBot  = '\nSend any message to @{0}, waiting...'
        isYou     = 'Message from {0} @{1}. Is it you? (y/n)'
        firstFail = 'The first rotation failed, autostart is not enabled. Details: {0}'
        done      = '\nDone. The new password is in Telegram.'
        check     = 'Check it now: press Win+L and sign in with the password from Telegram.'
        nowPass   = 'Current password: {0}'
        writeDown = 'Write it down and press Enter, program data will be deleted'
        removed   = 'Removed.'
        error     = 'Error: {0}'
        close     = '\nPress Enter to close'
    }
    ru = @{
        btnOff    = 'Снять пароль'
        btnOn     = 'Включить пароль'
        offDone   = '{0}: пароль СНЯТ. Теперь ноутбук может открыть кто угодно. Автосмена на паузе.'
        offAlready= '{0}: пароль уже снят.'
        onAlready = '{0}: пароль уже включён.'
        ready     = '{0} в сети. Пароль {1}.'
        stOn      = 'включён'
        stOff     = 'снят'
        stale     = '{0}: команда отправлена {1} мин назад, пропускаю. Если ещё нужно, нажми кнопку снова.'
        failed    = '{0}: команда не выполнена. {1}'
        manualLog = 'Сохранённый пароль не подходит, смена остановлена'
        manualMsg = 'DynPass: пароль Windows был изменён вручную. Автосмена не работает, запусти install.bat заново.'
        nextMsg   = 'Следующий пароль ({0}):\n{1}\nЕсли не подошёл, введи предыдущий.'
        tgDown    = 'Telegram недоступен: {0}'
        notSent   = 'Не отправлено, пароль остался прежним'
        denyLog   = 'Windows не сменила пароль, код {0}'
        denyMsg   = 'DynPass: Windows не сменила пароль (код {0}). Действует ПРЕДЫДУЩИЙ.'
        changed   = 'Пароль сменён'
        user      = 'Пользователь Windows: {0}\n'
        msAccount = 'Это учётка Microsoft (или рабочая), её пароль так менять нельзя. Сначала: Параметры > Учётные записи > Ваши данные > Войти с локальной учётной записью.'
        askPass   = 'Текущий пароль Windows (не PIN)'
        emptyPass = 'Пустой пароль. Сначала поставь любой пароль в настройках Windows.'
        wrongPass = 'Пароль неверный. Ничего не изменено.'
        askToken  = 'Токен бота от @BotFather'
        writeBot  = '\nНапиши боту @{0} любое сообщение, жду...'
        isYou     = 'Написал(а): {0} @{1}. Это ты? (y/n)'
        firstFail = 'Первая смена не удалась, автозапуск не включён. Подробности: {0}'
        done      = '\nГотово. Новый пароль уже в Telegram.'
        check     = 'Проверь прямо сейчас: Win+L, затем войди с паролем из Telegram.'
        nowPass   = 'Сейчас действует пароль: {0}'
        writeDown = 'Запиши его и нажми Enter, данные программы будут удалены'
        removed   = 'Удалено.'
        error     = 'Ошибка: {0}'
        close     = '\nEnter, чтобы закрыть'
    }
}
$Lang = $Config.language
if ($Lang -eq 'auto') { $Lang = (Get-UICulture).TwoLetterISOLanguageName }
if (-not $Strings.ContainsKey($Lang)) { $Lang = 'en' }
function T([string]$Key, $A, $B) { ($Strings[$Lang][$Key] -f $A, $B).Replace('\n', "`n") }

function Write-Log($Text) {
    "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  $Text" | Add-Content -LiteralPath $LogFile -Encoding UTF8
}

# Secrets are encrypted by Windows (DPAPI) for the current user
function Protect-Text([string]$Text) {
    ConvertTo-SecureString $Text -AsPlainText -Force | ConvertFrom-SecureString
}
function Unprotect-Text([string]$Data) {
    (New-Object Net.NetworkCredential('', (ConvertTo-SecureString $Data))).Password
}

function Save-State($State) {
    $tmp = "$StateFile.tmp"
    [IO.File]::WriteAllText($tmp, (Protect-Text ($State | ConvertTo-Json -Compress)))
    if (Test-Path -LiteralPath $StateFile) {
        [IO.File]::Replace($tmp, $StateFile, [NullString]::Value)
    } else {
        [IO.File]::Move($tmp, $StateFile)
    }
}
function Get-State {
    Unprotect-Text ([IO.File]::ReadAllText($StateFile)) | ConvertFrom-Json
}

# Rotation and bot commands run in separate processes and must not change the password at once
function Use-Lock([scriptblock]$Action) {
    $lock = $null
    while (-not $lock) {
        try { $lock = [IO.File]::Open((Join-Path $Dir 'lock'), 'OpenOrCreate', 'ReadWrite', 'None') }
        catch [IO.IOException] { Start-Sleep -Milliseconds 500 }
    }
    try { & $Action } finally { $lock.Dispose() }
}

function New-Password {
    # No look-alikes: i/l/1 and o/0 are left out
    $abc = if ($Config.digitsOnly) { '0123456789' } else { 'abcdefghjkmnpqrstuvwxyz23456789' }
    $length = [Math]::Max(12, [int]$Config.passwordLength)
    $limit = 256 - 256 % $abc.Length   # rejection sampling, no modulo bias
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    $buf = New-Object byte[] 1
    do {
        $raw = ''
        while ($raw.Length -lt $length) {
            $rng.GetBytes($buf)
            if ($buf[0] -lt $limit) { $raw += $abc[$buf[0] % $abc.Length] }
        }
        # Letters + digits + hyphens satisfy the Windows complexity policy
    } until ($Config.digitsOnly -or ($raw -match '[a-z]' -and $raw -match '[0-9]'))
    $rng.Dispose()
    $raw -replace '(.{4})(?=.)', '$1-'
}

function Invoke-Tg([string]$Token, [string]$Method, $Body = @{}, [int]$Timeout = 20) {
    $req = @{
        Uri         = "https://api.telegram.org/bot$Token/$Method"
        Method      = 'Post'
        ContentType = 'application/json; charset=utf-8'
        Body        = [Text.Encoding]::UTF8.GetBytes(($Body | ConvertTo-Json -Compress -Depth 5))
        TimeoutSec  = $Timeout
    }
    if ($Config.proxy) { $req.Proxy = $Config.proxy }
    try { (Invoke-RestMethod @req).result }
    catch { throw $_.Exception.Message.Replace($Token, '<token>') }   # keep the token out of logs
}

function Import-WinApi {
    if ('DynPass.Api' -as [type]) { return }
    Add-Type -Namespace DynPass -Name Api -MemberDefinition @'
[DllImport("netapi32.dll", CharSet = CharSet.Unicode)]
public static extern int NetUserChangePassword(string domain, string user, string oldPass, string newPass);
[DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
public static extern bool LogonUserW(string user, string domain, string pass, int type, int provider, out IntPtr token);
[DllImport("kernel32.dll")]
public static extern bool CloseHandle(IntPtr h);
'@
}
function Test-WinPassword([string]$Password) {
    Import-WinApi
    $h = [IntPtr]::Zero
    $ok = [DynPass.Api]::LogonUserW($env:USERNAME, $env:COMPUTERNAME, $Password, 2, 0, [ref]$h)
    $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
    if ($ok) { [void][DynPass.Api]::CloseHandle($h) }
    # 1327: the empty password is right, but Windows allows it only at the physical keyboard
    $ok -or (-not $Password -and $err -eq 1327)
}
# A CHANGE (with the old password), not a reset: a reset would break DPAPI data such as saved browser passwords
function Set-WinPassword([string]$Old, [string]$New) {
    Import-WinApi
    [DynPass.Api]::NetUserChangePassword($env:COMPUTERNAME, $env:USERNAME, $Old, $New)
}

function Get-Keyboard {
    @{ keyboard = @(, @(@{ text = (T btnOff) }, @{ text = (T btnOn) })); resize_keyboard = $true; is_persistent = $true }
}
function Send-Note($State, [string]$Text) {
    try { [void](Invoke-Tg $State.token 'sendMessage' @{ chat_id = $State.chat; text = $Text; reply_markup = (Get-Keyboard) }) } catch {}
}

# The last run may have died halfway: find out which password is valid now
function Resolve-State($s) {
    if ($s.pending -and (Test-WinPassword $s.pending)) {
        $s.current = $s.pending; $s.msgId = $s.pendingMsgId; $s.off = $false
        $s.pending = ''; $s.pendingMsgId = 0
    } elseif ($s.off -and (Test-WinPassword '')) {
        $s.current = ''
    } elseif ($s.current -and (Test-WinPassword $s.current)) {
        $s.off = $false
    } else {
        Write-Log (T manualLog)
        Send-Note $s (T manualMsg)
        return $false
    }
    Save-State $s
    $true
}

function Invoke-Off {
    $s = Get-State
    if (-not (Resolve-State $s)) { return $false }
    if ($s.off) { Send-Note $s (T offAlready $env:COMPUTERNAME); return $true }
    $s.off = $true; Save-State $s
    $code = Set-WinPassword $s.current ''
    if ($code -ne 0) {
        $s.off = $false; Save-State $s
        Write-Log (T denyLog $code)
        Send-Note $s (T denyMsg $code)
        return $false
    }
    $oldMsg = $s.msgId
    $s.current = ''; $s.msgId = 0; $s.pending = ''; $s.pendingMsgId = 0
    Save-State $s
    Write-Log (T offDone $env:COMPUTERNAME)
    Send-Note $s (T offDone $env:COMPUTERNAME)
    if ($oldMsg) {
        try { [void](Invoke-Tg $s.token 'deleteMessage' @{ chat_id = $s.chat; message_id = $oldMsg }) } catch {}
    }
    $true
}

function Invoke-Rotate([switch]$TurnOn) {
    $s = Get-State
    if (-not (Resolve-State $s)) { return $false }
    if ($TurnOn -and -not $s.off) { Send-Note $s (T onAlready $env:COMPUTERNAME); return $true }
    if ($s.off -and -not $TurnOn) { return $true }

    if (-not $s.pending) { $s.pending = New-Password; $s.pendingMsgId = 0; Save-State $s }

    # Deliver to Telegram first, change the password only after that
    $text = T nextMsg $env:COMPUTERNAME "<tg-spoiler><code>$($s.pending)</code></tg-spoiler>"
    $sent = $null
    for ($i = 1; $i -le $RetryCount -and -not $sent; $i++) {
        try {
            $sent = Invoke-Tg $s.token 'sendMessage' @{ chat_id = $s.chat; text = $text; parse_mode = 'HTML'; reply_markup = (Get-Keyboard) }
        } catch {
            if ($i -eq 1) { Write-Log (T tgDown $_.Exception.Message) }
            if ($i -lt $RetryCount) { Start-Sleep -Seconds $RetryDelay }
        }
    }
    if (-not $sent) { Write-Log (T notSent); return $false }

    $s.pendingMsgId = $sent.message_id
    Save-State $s

    $code = Set-WinPassword $s.current $s.pending
    if ($code -ne 0) {
        Write-Log (T denyLog $code)
        try { [void](Invoke-Tg $s.token 'sendMessage' @{ chat_id = $s.chat
            text = (T denyMsg $code) }) } catch {}
        return $false
    }

    $oldMsg = $s.msgId
    $s.current = $s.pending; $s.msgId = $s.pendingMsgId; $s.off = $false
    $s.pending = ''; $s.pendingMsgId = 0
    Save-State $s
    Write-Log (T changed)
    if ($oldMsg) {
        try { [void](Invoke-Tg $s.token 'deleteMessage' @{ chat_id = $s.chat; message_id = $oldMsg }) } catch {}
    }
    return $true
}

# One Telegram message. Only the owner's private chat is obeyed
function Invoke-BotMessage($Message) {
    $s = Get-State
    if (-not $Message -or $Message.chat.type -ne 'private' -or "$($Message.chat.id)" -ne "$($s.chat)") { return }
    $text = "$($Message.text)".Trim()
    $isOff = $text -eq '/off' -or $text -in $Strings.en.btnOff, $Strings.ru.btnOff
    $isOn  = $text -eq '/on'  -or $text -in $Strings.en.btnOn, $Strings.ru.btnOn
    if ($isOff -or $isOn) {
        # A forgotten command must not fire when the laptop wakes up somewhere else
        $age = [int](([DateTimeOffset]::UtcNow.ToUnixTimeSeconds() - $Message.date) / 60)
        if ($age -gt $Config.commandMaxAgeMinutes) { Send-Note $s (T stale $env:COMPUTERNAME $age); return }
        try { Use-Lock { if ($isOff) { [void](Invoke-Off) } else { [void](Invoke-Rotate -TurnOn) } } }
        catch { Write-Log (T error $_.Exception.Message); Send-Note $s (T failed $env:COMPUTERNAME $_.Exception.Message) }
        return
    }
    Send-Note $s (T ready $env:COMPUTERNAME (T $(if ($s.off) { 'stOff' } else { 'stOn' })))
}

# Long polling: the laptop asks Telegram, so no open ports and no server are needed
function Start-Bot {
    $token = (Get-State).token
    $offset = 0
    while ($true) {
        try {
            $updates = @(Invoke-Tg $token 'getUpdates' @{ timeout = 45; offset = $offset } 60)
        } catch { Start-Sleep -Seconds 15; continue }
        foreach ($u in $updates) {
            if (-not $u) { continue }
            $offset = $u.update_id + 1
            try { Invoke-BotMessage $u.message } catch { Write-Log (T error $_.Exception.Message) }
        }
    }
}

function Register-DynPassTask([string]$ScriptPath, [string]$Name = $TaskName, [string]$Mode = '-Rotate', [string]$Limit = 'PT2H') {
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $arg = [Security.SecurityElement]::Escape("-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$ScriptPath`" $Mode")
    $xml = @"
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <Triggers>
    <LogonTrigger><UserId>$sid</UserId></LogonTrigger>
    <SessionStateChangeTrigger><StateChange>SessionUnlock</StateChange><UserId>$sid</UserId></SessionStateChangeTrigger>
  </Triggers>
  <Principals><Principal id="Author"><UserId>$sid</UserId><LogonType>InteractiveToken</LogonType><RunLevel>LeastPrivilege</RunLevel></Principal></Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <ExecutionTimeLimit>$Limit</ExecutionTimeLimit>
  </Settings>
  <Actions Context="Author"><Exec><Command>powershell.exe</Command><Arguments>$arg</Arguments></Exec></Actions>
</Task>
"@
    [void](Register-ScheduledTask -TaskName $Name -Xml $xml -Force)
}

function Install-DynPass {
    Write-Host (T user $env:USERNAME)
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
    $u = Get-LocalUser -SID $sid
    if ("$($u.PrincipalSource)" -ne 'Local') {
        throw (T msAccount)
    }

    $pass = (New-Object Net.NetworkCredential('', (Read-Host (T askPass) -AsSecureString))).Password
    if (-not $pass) { throw (T emptyPass) }
    if (-not (Test-WinPassword $pass)) { throw (T wrongPass) }

    # token.txt is optional and is never copied to the program folder
    $tokenFile = Join-Path $PSScriptRoot 'token.txt'
    if (Test-Path -LiteralPath $tokenFile) { $token = [IO.File]::ReadAllText($tokenFile).Trim() }
    else { $token = (Read-Host (T askToken)).Trim() }
    $bot = Invoke-Tg $token 'getMe'
    Write-Host (T writeBot $bot.username)
    $chat = $null; $offset = 0
    while (-not $chat) {
        foreach ($upd in @(Invoke-Tg $token 'getUpdates' @{ timeout = 10; offset = $offset })) {
            if (-not $upd) { continue }
            $offset = $upd.update_id + 1
            if (-not $upd.message -or $upd.message.chat.type -ne 'private') { continue }
            $f = $upd.message.from
            if ((Read-Host (T isYou $f.first_name $f.username)) -match '^[yYдД]') {
                $chat = $upd.message.chat.id; break
            }
        }
    }

    foreach ($t in $TaskName, $BotTask) { Stop-ScheduledTask -TaskName $t -ErrorAction SilentlyContinue }
    [void](New-Item -ItemType Directory -Force -Path $Dir)
    $target = Join-Path $Dir 'dynpass.ps1'
    if ($PSCommandPath -ne $target) { Copy-Item -LiteralPath $PSCommandPath -Destination $target -Force }
    Unblock-File -LiteralPath $target
    $cfgTarget = Join-Path $Dir 'config.json'
    if ((Test-Path -LiteralPath $ConfigFile) -and $ConfigFile -ne $cfgTarget) {
        Copy-Item -LiteralPath $ConfigFile -Destination $cfgTarget -Force
    }
    Save-State ([pscustomobject]@{ token = $token; chat = $chat; current = $pass; msgId = 0; pending = ''; pendingMsgId = 0; off = $false })

    $script:RetryCount = 3; $script:RetryDelay = 3
    if (-not (Invoke-Rotate)) { throw (T firstFail $LogFile) }
    Register-DynPassTask $target
    Register-DynPassTask $target $BotTask '-Bot' 'PT0S'
    Start-ScheduledTask -TaskName $BotTask
    Write-Host (T done) -ForegroundColor Green
    Write-Host (T check)
}

function Uninstall-DynPass {
    foreach ($t in $TaskName, $BotTask) {
        Stop-ScheduledTask -TaskName $t -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $t -Confirm:$false -ErrorAction SilentlyContinue
    }
    if (Test-Path -LiteralPath $StateFile) {
        $s = Get-State
        $now = @($s.pending, $s.current) | Where-Object { $_ -and (Test-WinPassword $_) } | Select-Object -First 1
        if ($now) { Write-Host (T nowPass $now) -ForegroundColor Yellow }
        elseif ($s.off -and (Test-WinPassword '')) { Write-Host (T offAlready $env:COMPUTERNAME) -ForegroundColor Yellow }
        Read-Host (T writeDown) | Out-Null
    }
    if (Test-Path -LiteralPath $Dir) { Remove-Item -LiteralPath $Dir -Recurse -Force }
    Write-Host (T removed)
}

if ($Rotate) {
    try { Use-Lock { [void](Invoke-Rotate) } } catch { Write-Log (T error $_.Exception.Message); exit 1 }
} elseif ($Bot) {
    Start-Bot
} elseif ($Install -or $Uninstall) {
    try { if ($Install) { Install-DynPass } else { Uninstall-DynPass } }
    catch { Write-Host ("`n" + (T error $_.Exception.Message)) -ForegroundColor Red }
    Read-Host (T close) | Out-Null
}
