# DynPass

One-time Windows password delivered to your Telegram. [Русская версия](README.ru.md)

Every time you unlock your laptop, the password you just typed stops working and the next one arrives from your own Telegram bot. Someone who watched you type it gains nothing.

## How it works

1. You sign in or unlock Windows.
2. DynPass generates a new random password and sends it to you.
3. Only after Telegram confirms delivery does it change the Windows password.
4. The previous message is deleted.

Task Scheduler starts the rotation on logon and unlock. If you are offline, the password stays the same and delivery is retried for about 30 minutes.

## Remove the password from your phone

The bot has two buttons: **Remove password** and **Turn password on**. Taking the laptop home? One tap and it opens without a password until you turn it back on.

The laptop asks Telegram for new messages over HTTPS (long polling), so there are no open ports and no server. Only your own chat is obeyed. A sleeping laptop runs the command after it wakes up and gets online. Commands older than an hour are ignored, so a forgotten tap does not unlock it somewhere else.

If Windows enforces password complexity, it refuses an empty password: the bot tells you and the old one stays.

After a full restart, sign in once: the bot starts with your Windows session.

## Install

Needs Windows 10 or 11 and a **local** account. Microsoft accounts are not supported.

1. Create a bot with [@BotFather](https://t.me/BotFather) and copy its token.
2. Download this repository and run `install.bat`.
3. Enter your current password and the token, then send your bot any message.
4. Press Win+L and sign in with the password from Telegram.

To skip typing the token, put it in `token.txt` next to `install.bat`. Git ignores that file. Delete it after installing.

`uninstall.bat` shows the current password and removes everything.

## Settings

Edit `config.json` before installing.

| Key | Default | Meaning |
|---|---|---|
| `language` | `auto` | `en`, `ru` or `auto` |
| `passwordLength` | `12` | Characters without hyphens, at least 12 |
| `digitsOnly` | `false` | Digits only, handy with several keyboard layouts, but weaker |
| `proxy` | empty | HTTP proxy for Telegram, such as `http://127.0.0.1:8080` |
| `commandMaxAgeMinutes` | `60` | Ignore bot commands older than this |

## Security

- **A PIN, fingerprint or face still unlocks the laptop.** Keep one as a backup while testing, then decide whether to remove it.
- **Losing Telegram can lock you out.** Have a recovery option, such as a second administrator account.
- **This does not protect the disk.** Use BitLocker or Device Encryption against theft and booting from USB.
- **Guard the bot token.** Whoever has it may be able to get at the bot's messages. Revoke a leaked token in @BotFather.
- Telegram bot chats are not end-to-end encrypted.
- The token and password are stored encrypted with Windows DPAPI, so programs running under your account could still read them.
- **Whoever controls your Telegram account can remove the password.** Turn on two-step verification there.

## Tests

```powershell
./tests/logic.ps1     # simulated, any OS
./tests/windows.ps1   # real Windows API, CI only: changes the password policy
```

## License

MIT
