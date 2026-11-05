# telebat
🔐 Obscura Cyber – Windows Batch Tool
A lightweight Windows batch scripting project designed to operate using the permissions of the currently logged-in Windows user.
✨ Features
No administrator account required.
Runs with current user privileges.
Uses only permissions available to the current user.
Lightweight Windows .bat execution.
Telegram bot integration for authorized notifications.
📋 Requirements
Windows 10 / Windows 11
Internet connection
Telegram Bot Token
Telegram Chat ID
Windows Batch (.bat) support
⚙️ Configuration
Before using the tool, configure:
Telegram Bot Token – Create a bot using @BotFather.
Telegram Chat ID – Obtain your Telegram chat ID.
Add the required configuration to the appropriate settings in the script.
🚀 Usage
Download or clone this repository.
Open the .bat file and review its contents.
Configure your Telegram Bot Token and Chat ID.
Run the batch file as the current user.
The tool operates within the permissions available to that account.
🔒 Permissions
This tool does not require administrator privileges.
It cannot legitimately perform actions beyond the permissions granted to the currently logged-in Windows account.
❤️ Support & Follow
Instagram: @obscura_cyber
youtube: obscura-cyber
Follow and subscribe to support future projects!
⚠️ Disclaimer
This project is intended for educational purposes and authorized system administration only.
Use it only on devices you own or have explicit permission to manage.
The author is not responsible for misuse.
👨‍💻 Author
Obscura Cyber

/help                    this list
/id                      your chat id and user id
/status                  host, cwd, admin, uptime

/smb help                full SMB command reference
/smb on                  enable SMB, firewall, share, auto-scan
/smb devices             list connected devices
/smb bsod all            BSOD every connected device
/smb td all <name>       destroy a process tree on every device

/pwd                     show current directory
/cd <path>               change directory
/ls [path]               list directory
/tree [path]             shallow tree view

/read <path> [start] [count]   read lines
/tail <path> [n]               last n lines
/dl <path>                     download whole file
/ul <path>                     upload a file, caption it /ul <target>
/write <path> <text>           overwrite file
/append <path> <text>          append to file
/edit <path> "<old>" "<new>"   replace in file
/find <pattern> [path]         search file contents
/stat <path>                   size, times, hash

/mkdir <path>            create directory
/cp <src> <dst>          copy
/mv <src> <dst>          move
/rm <path>               delete

/td <name|pid>           destroy process and every child
/procs                   top 25 processes
/kill <name|pid>         flat taskkill
/ps <code>               run PowerShell
/ip                      ipconfig /all
/whoami                  whoami /all
/log                     recent log

/shot                    screenshot
/wall <path>             set wallpaper
/msg <text>              popup box
/clip                    read clipboard

/lock                    lock workstation
/sleep                   suspend
/abort                   cancel pending shutdown
/exit                    stop the agent

Anything that is not a slash command runs in cmd.
Follow obscura_cyber

