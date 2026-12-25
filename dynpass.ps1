# DynPass: one-time Windows password delivered to Telegram
param([switch]$Install, [switch]$Uninstall, [switch]$Rotate)

$ErrorActionPreference = 'Stop'
$TaskName  = 'DynPass'
$Dir       = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'DynPass'
$StateFile = Join-Path $Dir 'state.json'
$LogFile   = Join-Path $Dir 'log.txt'
$RetryCount = 60   # delivery attempts
$RetryDelay = 30   # seconds between attempts
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# Optional settings, see config.json
$Config = @{ language = 'auto'; passwordLength = 12; digitsOnly = $false; proxy = '' }
$ConfigFile = Join-Path $PSScriptRoot 'config.json'
if (Test-Path -LiteralPath $ConfigFile) {
    $json = [IO.File]::ReadAllText($ConfigFile) | ConvertFrom-Json
    foreach ($p in $json.PSObject.Properties) { $Config[$p.Name] = $p.Value }
}

$Strings = @{
    en = @{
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

function Invoke-Tg([string]$Token, [string]$Method, $Body = @{}) {
    $req = @{
        Uri         = "https://api.telegram.org/bot$Token/$Method"
        Method      = 'Post'
        ContentType = 'application/json; charset=utf-8'
        Body        = [Text.Encoding]::UTF8.GetBytes(($Body | ConvertTo-Json -Compress))
        TimeoutSec  = 20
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
    if ($ok) { [void][DynPass.Api]::CloseHandle($h) }
    $ok
}
# A CHANGE (with the old password), not a reset: a reset would break DPAPI data such as saved browser passwords
function Set-WinPassword([string]$Old, [string]$New) {
    Import-WinApi
    [DynPass.Api]::NetUserChangePassword($env:COMPUTERNAME, $env:USERNAME, $Old, $New)
}

function Invoke-Rotate {
    $s = Get-State

    # The last run may have died between delivery and change: find out which password is valid
    if ($s.pending -and (Test-WinPassword $s.pending)) {
        $s.current = $s.pending; $s.msgId = $s.pendingMsgId
        $s.pending = ''; $s.pendingMsgId = 0
        Save-State $s
    }
    if (-not (Test-WinPassword $s.current)) {
        Write-Log (T manualLog)
        try { [void](Invoke-Tg $s.token 'sendMessage' @{ chat_id = $s.chat
            text = (T manualMsg) }) } catch {}
        return $false
    }

    if (-not $s.pending) { $s.pending = New-Password; $s.pendingMsgId = 0; Save-State $s }

    # Deliver to Telegram first, change the password only after that
    $text = T nextMsg $env:COMPUTERNAME "<tg-spoiler><code>$($s.pending)</code></tg-spoiler>"
    $sent = $null
    for ($i = 1; $i -le $RetryCount -and -not $sent; $i++) {
        try {
            $sent = Invoke-Tg $s.token 'sendMessage' @{ chat_id = $s.chat; text = $text; parse_mode = 'HTML' }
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
    $s.current = $s.pending; $s.msgId = $s.pendingMsgId
    $s.pending = ''; $s.pendingMsgId = 0
    Save-State $s
    Write-Log (T changed)
    if ($oldMsg) {
        try { [void](Invoke-Tg $s.token 'deleteMessage' @{ chat_id = $s.chat; message_id = $oldMsg }) } catch {}
    }
    return $true
}

function Register-DynPassTask([string]$ScriptPath) {
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $arg = [Security.SecurityElement]::Escape("-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$ScriptPath`" -Rotate")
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
    <ExecutionTimeLimit>PT2H</ExecutionTimeLimit>
  </Settings>
  <Actions Context="Author"><Exec><Command>powershell.exe</Command><Arguments>$arg</Arguments></Exec></Actions>
</Task>
"@
    [void](Register-ScheduledTask -TaskName $TaskName -Xml $xml -Force)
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

    [void](New-Item -ItemType Directory -Force -Path $Dir)
    $target = Join-Path $Dir 'dynpass.ps1'
    if ($PSCommandPath -ne $target) { Copy-Item -LiteralPath $PSCommandPath -Destination $target -Force }
    Unblock-File -LiteralPath $target
    $cfgTarget = Join-Path $Dir 'config.json'
    if ((Test-Path -LiteralPath $ConfigFile) -and $ConfigFile -ne $cfgTarget) {
        Copy-Item -LiteralPath $ConfigFile -Destination $cfgTarget -Force
    }
    Save-State ([pscustomobject]@{ token = $token; chat = $chat; current = $pass; msgId = 0; pending = ''; pendingMsgId = 0 })

    $script:RetryCount = 3; $script:RetryDelay = 3
    if (-not (Invoke-Rotate)) { throw (T firstFail $LogFile) }
    Register-DynPassTask $target
    Write-Host (T done) -ForegroundColor Green
    Write-Host (T check)
}

function Uninstall-DynPass {
    Stop-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $StateFile) {
        $s = Get-State
        $now = @($s.pending, $s.current) | Where-Object { $_ -and (Test-WinPassword $_) } | Select-Object -First 1
        if ($now) { Write-Host (T nowPass $now) -ForegroundColor Yellow }
        Read-Host (T writeDown) | Out-Null
    }
    if (Test-Path -LiteralPath $Dir) { Remove-Item -LiteralPath $Dir -Recurse -Force }
    Write-Host (T removed)
}

if ($Rotate) {
    try { [void](Invoke-Rotate) } catch { Write-Log (T error $_.Exception.Message); exit 1 }
} elseif ($Install -or $Uninstall) {
    try { if ($Install) { Install-DynPass } else { Uninstall-DynPass } }
    catch { Write-Host ("`n" + (T error $_.Exception.Message)) -ForegroundColor Red }
    Read-Host (T close) | Out-Null
}
