# HomeLhub

*[Leggi in italiano](README.it.md)*

An app to see and control your own devices (Android, Windows and Linux) on any network where they can be reached: the one at home, a VPN such as [Tailscale](https://tailscale.com) or WireGuard, a server with a public IP.

![The home on a PC: four devices, each with its own color and face](images/en/home.png)

<p>
<img src="images/en/phone.png" width="24%" alt="The home on a phone">
<img src="images/en/status.png" width="24%" alt="The readings of a device and the cores of its CPU">
<img src="images/en/files.png" width="24%" alt="The files of a shared folder">
<img src="images/en/media.png" width="24%" alt="The music controls">
</p>

- **Status:** CPU, RAM, GPU, disks, temperature and battery, with a face that tells how the device is doing
- **Files:** browse, search, preview, upload and download, by dragging too; rename, move, copy (between devices too) and delete with a trash, only in the folders where you allow it
- **Media:** what is playing, play/pause, next, previous and volume
- **Notifications:** the ones arriving on phones and PCs
- **Commands and terminal:** shut down, restart, start your own commands, open a terminal over SSH
- **Modules:** features are added and removed from a marketplace, and you can write your own
- **Look:** ten ready-made palettes, every color can be changed
- **Language:** English and Italian

## How it works

Every device runs a Python **agent** (`agent/`), which answers only on the addresses you choose, over an encrypted connection protected by a token. The **app** (`app/`, Flutter) connects to the agents. No server in between, no account.

The agent is already inside the app: the same installation can be the screen, a shared device or both.

## Install

| System | How |
|---|---|
| Android 10 or later | `HomeLhub.apk` from the Releases page |
| Windows | `HomeLhub-Setup.exe` from the Releases page |
| Linux | `HomeLhub-x86_64.AppImage` from the Releases page: make it executable and open it |
| Arch Linux, to build it yourself | `cd app/linux/arch && makepkg -si` (needs [Flutter](https://docs.flutter.dev/get-started/install)) |
| Linux servers | `homelhub-agent.pyz` from the Releases page: a single file, with a menu in the terminal |

1. Make sure the device can be reached: same network, VPN or public IP.
2. When you first open the app choose **Full** or **Agent only**, then turn on **Share** in **This device**. The folders are chosen there too.
3. On the other devices open **Settings** > **Edit list** > **Add a device** and scan the QR code, or type the details by hand.

**The token and the QR code give access to the files and notifications of the device:** do not share them, do not take pictures of them, do not put them on Git.

The whole home folder, the whole disk and the folders with keys and passwords (`.ssh`, `.gnupg`, the configuration of HomeLhub) cannot be shared: choose smaller folders, such as Documents.

## Guide

<details>
<summary><b>Windows and Linux</b></summary>

1. Install the app: `HomeLhub-Setup.exe` on Windows, `cd app/linux/arch && makepkg -si` on Arch. On every other Linux download `HomeLhub-x86_64.AppImage`, then `chmod +x HomeLhub-x86_64.AppImage` and open it.
2. When you first open it choose **Full** or **Agent only**. If you already have the app, it is in **Settings** > **This device**.
3. Turn on **Share**. It stays on even with the window closed.
4. In **Folders** choose what to share and what can be modified.
5. In **Connection** you find the QR code, address, port, token and fingerprint for the other devices.

- **Windows, device offline:** open the firewall in **Permissions**. If notifications are denied: Settings > Privacy & security > Notifications.
- **Windows, CPU temperature:** it needs LibreHardwareMonitor running as administrator, with the Remote Web Server on.
- **Linux:** controlling the music needs `playerctl`. With **Even before login** it starts together with the computer.
- **AppImage, which systems:** 64-bit Intel/AMD, from about 2022 on (Debian 12, Ubuntu 22.04, Mint 21, Fedora 36). It uses GTK 3, OpenGL ES (`libgles2` on Debian and Ubuntu), `fuse3` and, to share the device, Python 3.10 or later: desktops usually have them already. If it does not open, try `./HomeLhub-x86_64.AppImage --appimage-extract-and-run`.
- **AppImage, menu and updates:** to find it among the applications turn on **This device** > **In the applications menu**. To update, replace the file with the new one and open it.
- **AppImage, removing it:** turn off **Share** and the menu entry, then delete the file and `~/.local/share/homelhub`, where the agent is copied so that it stays on when the app is closed.
- **Configuration:** `~/.config/homelhub-agent` on Linux, `%APPDATA%\homelhub-agent` on Windows.

</details>

<details>
<summary><b>Android</b></summary>

1. Install `HomeLhub.apk` and when you first open it choose **Full** or **Agent only**. If you already have the app, it is in **Settings** > **This device**.
2. Turn on **Share** and grant the entries under **Permissions**.
3. In **Folders** add the ones to share and choose which can be modified.
4. Open **Connection** and scan the QR code from the other device.

- If Android denies access to notifications with "restricted setting": Settings > Apps > HomeLhub > menu at the top > **Allow restricted settings**.
- On some phones (Xiaomi, Oppo and similar) also allow the app to start automatically, in the battery settings.
- Log: **Log**.

</details>

<details>
<summary><b>Linux servers</b></summary>

A single file, `homelhub-agent.pyz`, with the menu in the terminal. It needs Python 3.10 or later and, for the automatic start, systemd.

```sh
curl -fLO https://github.com/Salvo6516/homeLhub/releases/latest/download/homelhub-agent.pyz && python3 homelhub-agent.pyz
```

Or from the code: `python3 agent/package.py` creates `app/build/dist/homelhub-agent.pyz`, to copy to the server.

- Use a normal user, not root. The agent sees only what that user can read.
- The menu opens again with `homelhub-agent`. If the command is not found, log out and back in, or use `~/.local/bin/homelhub-agent`.
- **Updating:** the **Update** entry, or copy the new file and run it like the first time.
- **It does not connect?** The menu shows the command to open the port if it finds `ufw` or `firewalld`. On rented servers also check the firewall of the provider.
- **32-bit ARM:** the status needs `python3-psutil`, from the package manager.
- **Without systemd** (for example Alpine): start `homelhub-agent run` from the service manager.
- **Language:** the one of the terminal, or the one you ask for: `homelhub-agent --lang en`.

**Commands, without the menu**

```sh
homelhub-agent service status              # is it on? does it start by itself?
homelhub-agent service start               # also: stop, auto on|off, linger on|off
homelhub-agent qr                          # address, token, fingerprint and QR code
homelhub-agent config                      # shows the configuration
homelhub-agent config listen 192.168.1.10 127.0.0.1
homelhub-agent config tls required         # refuses unencrypted connections
homelhub-agent config new-token            # changes the token
homelhub-agent modules                     # modules installed and available
homelhub-agent install wake                # installs a module; remove takes it away, with --data its data too
homelhub-agent disable media               # turns it off without removing it; enable turns it on again
homelhub-agent add FOLDER|FILE.zip         # adds a module of yours; new creates an example one
homelhub-agent settings commands           # your own commands; to add one: add name=Backup run=/path/to/script
homelhub-agent config remote-install on    # lets the app install modules remotely
homelhub-agent update [FILE]
homelhub-agent uninstall                   # with --purge also removes configuration and token
```

After `config`, `enable` and `disable` apply with `homelhub-agent service resume`.

</details>

<details>
<summary><b>Adding a device to the app</b></summary>

1. Open **Settings** > **Edit list** > **Add a device**.
2. On Android tap **Scan the QR code**. On a PC type address, port (8000) and token by hand, then compare the fingerprint shown by the app with the one in **Connection** (or from the `qr` command). The token is in **Connection** on the device to add, or in **Connect a device** in the menu of a server.
3. Save. The device should show up as online.

</details>

<details>
<summary><b>Encrypted connection</b></summary>

On its first start the agent creates a certificate (`cert.pem` and `key.pem`, next to the configuration) and the app recognises it by its **fingerprint**. If the fingerprint changes, the app stops before sending the token.

| `tls` in the configuration | Meaning |
|---|---|
| `required` | Encrypted connections only. It is the value of new configurations. |
| `optional` | Unencrypted too, for apps not updated yet. It is what applies to older configurations, where the entry is missing. |
| `off` | Never encrypted: only behind a proxy that encrypts. |

**Devices already installed:** update the agent and restart it, then open the device in the app and press **Encrypt now**. Once every app has switched, close unencrypted access.

</details>

<details>
<summary><b>Shared folders and write permission</b></summary>

They are chosen in **Folders**, in the app or in the menu of the server. In the configuration file they are:

```json
"shared_dirs": {"Downloads": "/home/name/Downloads", "Photos": "/home/name/Pictures"},
"writable_dirs": ["Downloads"]
```

- **`shared_dirs`:** the folders the app can see.
- **`writable_dirs`:** the names of the ones that can be modified. The others are read-only: no uploads, new folders, renaming, moving or deleting. If the entry is missing, they are all read-only.
- The permission applies to everything inside, including any separately shared folder found in there.
- Deleted files end up in `.homelhub-trash`, inside the shared folder, and take up space until you empty the trash from the app.

</details>

<details>
<summary><b>Controlling system services</b></summary>

The **Services** module controls the services of your user right away. The system ones are always shown, but controlling them needs permission. With polkit, for example for `nginx` only, create `/etc/polkit-1/rules.d/50-homelhub.rules` (with your user in place of `USER`):

```js
polkit.addRule(function (action, subject) {
  if (action.id == "org.freedesktop.systemd1.manage-units" && subject.user == "USER" &&
      action.lookup("unit") == "nginx.service") return polkit.Result.YES;
});
```

Whoever has the token of the agent can use these buttons: allow only the services you need.

</details>

<details>
<summary><b>Shutting down and restarting from the app</b></summary>

The **Commands** module shows only the buttons the system allows. On a PC with an open session they are usually there already. A server may need the permission, in `/etc/polkit-1/rules.d/51-homelhub-power.rules` (with your user in place of `USER`):

```js
polkit.addRule(function (action, subject) {
  if (subject.user == "USER" && ["org.freedesktop.login1.power-off", "org.freedesktop.login1.reboot",
      "org.freedesktop.login1.power-off-multiple-sessions", "org.freedesktop.login1.reboot-multiple-sessions",
      "org.freedesktop.login1.suspend", "org.freedesktop.login1.suspend-multiple-sessions"].indexOf(action.id) >= 0)
    return polkit.Result.YES;
});
```

</details>

<details>
<summary><b>Terminal</b></summary>

The **Terminal** module uses the SSH server of the device, which has to be turned on separately:

- **Linux:** `sudo systemctl enable --now sshd`. On Debian and Ubuntu: `sudo apt install openssh-server`, and the service is then called `ssh`.
- **Windows:** add **OpenSSH Server** from the optional features. Then, in PowerShell as administrator: `Start-Service sshd; Set-Service sshd -StartupType Automatic`.

An SSH server can be reached from the whole network, not only from the app. Use a strong password or, better, a key, and do not open the port to the Internet.

</details>

<details>
<summary><b>Creating a module</b></summary>

A module adds a page to a device: you write in Python what to show and what to do, the app draws it. Status, Files, Media and Notifications are made this way too. Your own can be added on Linux and Windows.

**A module is a program:** it can do everything the user of the agent can do, and whoever has the token can use its buttons. That is why it is added and turned on only from the device.

#### The first one in a minute

```sh
homelhub-agent new my_module           # creates a working example and tells where
homelhub-agent enable my_module
homelhub-agent service resume          # restarts the agent: needed after every change
```

The page shows up in the app within a minute. If it does not start, the reason is in **Modules** and in the **Log**.

The `homelhub-agent` command is there on servers and with the Arch package. On Windows and with the AppImage create the folder by hand and add it from **This device** > **Modules**.

#### The two files

`module.json`:

```json
{
  "id": "my_module",
  "name": "My module",
  "version": "1.0.0",
  "description": "What it does, in one line",
  "systems": ["linux", "windows"]
}
```

`id` has only lowercase letters, numbers and `_`, and gives its name to the folder.

Optional, for the card of the module in the app:

| Entry | What it is for |
|---|---|
| `author`, `category`, `details` | Author, category (System, Files, Media, Network) and explanation |
| `can` | What it can do, a list of sentences |
| `needs` | What it needs: `[{"program": "docker", "name": "Docker"}]` or `[{"library": "psutil"}]` |
| `provides` | What it gives to the home page: `stats`, `media`, `notifications` |
| `translations` | The same texts in other languages: `{"it": {"name": "Il mio modulo", "description": "…"}}` |

If the system is not in `systems`, or something in `needs` is missing, the module is marked as not suitable and the app says why.

`module.py`:

```python
from homelhub_agent import ui

lights = {"living room": False}


def page():
    return [
        ui.value("On", sum(lights.values())),
        *(ui.switch(name, "light_" + name, on) for name, on in lights.items()),
        ui.button("Turn everything off", "off", confirm="Turn off all the lights?"),
    ]


def off(value, fields):
    for name in lights:
        lights[name] = False
    return "Everything is off"          # the app shows it


def setup(ctx):
    ctx.page(page, refresh=5)           # seconds between one reading and the next
    ctx.action("off", off)
    for name in lights:
        ctx.action("light_" + name, lambda value, fields, name=name: lights.update({name: value}))
```

#### The blocks

| Block | What it shows |
|---|---|
| `ui.title(text)`, `ui.text(text, mono)` | A title, a paragraph; `mono=True` keeps the columns |
| `ui.value(label, value, unit, detail, level)` | A large number or word |
| `ui.bar(label, percent, detail, level)` | A bar from 0 to 100 |
| `ui.items([ui.item(title, detail, level, buttons)], empty)` | A list, with buttons on every row |
| `ui.button(label, action, value, confirm)` | A button; `confirm` is the question to ask first |
| `ui.field(id, label, value, hint, secret)` | A text field |
| `ui.switch(label, action, on, detail)` | A switch |
| `ui.choice(label, action, value, options)` | A choice between several values |

Five richer blocks ask for their data at the paths of the module, which are under `/m/<id>`:

| Block | Paths to offer with `ctx.get` and `ctx.post` |
|---|---|
| `ui.stats()` | `GET /stats` |
| `ui.media()` | `GET /status`, `GET /art`, `POST /command` |
| `ui.notifications()` | `GET /list`, and `POST /dismiss` to delete them |
| `ui.terminal()` | `GET /ssh` |
| `ui.files()` | The same as the Files module |

The format of the answers can be seen in the modules of the catalog. If the page never changes, `ctx.page` can be given the list of blocks directly.

`level` can be `"warn"` or `"bad"`. Blocks the app does not know are ignored.

#### The actions

An action is `function(value, fields)`:

- **`value`:** the one of the button, `True`/`False` for a switch, the chosen value for a choice.
- **`fields`:** the text of the fields of the page, by id.
- **Result:** a text to show, or nothing. Then the page refreshes by itself.
- **Error:** `raise ui.Problem("What is wrong")`.

`value` and `fields` come from the network: check them before using them, and never pass them to a shell.

#### Settings only from the device

What those who connect must not be able to change goes in a separate page:

```python
def setup(ctx):
    ctx.page(page)
    ctx.settings(settings, add=add, remove=remove)    # a page like the other, with its own actions
```

`module.json` needs `"settings": true`. It opens with **Set up**, in **This device** > **Modules**, from the menu of servers or with `homelhub-agent settings my_module`. It cannot be reached from the network.

It runs in a separate process: save the choices in `ctx.data` and read them again from the normal page. The example is the `commands` module.

#### More

- **Files:** `ctx.data` is a folder of your own, which stays when the module is updated.
- **Continuous work:** `ctx.background(function)` keeps it running as long as the agent is on.
- **More files:** `from . import other` imports `other.py` from the same folder.
- **Times:** the page must answer within 10 seconds, an action within 30. Several requests can arrive together.
- **Libraries:** the agent uses only the ones already there. If one is missing, the module is marked as failed and the others go on.
- **Languages:** `language()` from `homelhub_agent.i18n` tells the one of whoever is asking, for example `"it"`.

The complete examples are the modules of the [catalog](agent/homelhub_agent/catalog): `wake` is the simplest, `services` and `processes` have lists with buttons.

#### Giving it to others

Compress the folder into a zip. Whoever receives it adds it from **This device** > **Modules** > **From a zip file**, or with `homelhub-agent add file.zip`. Adding it again updates it.

#### Putting it in the marketplace

Copy the folder to `agent/homelhub_agent/catalog/` and fill in the optional entries too. To recommend it for phones, PCs or servers add its id to `profiles.json`. It arrives with the next version of the app; whoever installed it from the marketplace also gets its updates automatically.

</details>

## Development

```sh
cd app && flutter run -d linux                               # try the app
cd app && flutter analyze && flutter test                    # checks of the app
python3 -m venv agent/.venv && agent/.venv/bin/pip install -r agent/requirements.txt
agent/.venv/bin/python -m unittest discover -s agent         # tests of the agent
cd app && flutter test tool/readme_images.dart               # makes the images of this page again
WIN=user@address bash build.sh                               # APK, AppImage, installer and package for servers
```

The Windows installer is built on a Windows PC reached over SSH: see the comments in `build.sh`. The AppImage is built in Docker, also on its own: `bash app/linux/appimage/build.sh`.

Texts are written in English in the code, inside `tr('...')` in the app and `t("...")` in the agent. The Italian ones are in `app/lib/l10n_it.dart`, `agent/homelhub_agent/lang_it.py` and in the `translations` of every `module.json`. The tests fail if one is missing.

## License

Copyright (C) 2026-2027 Salvo6516

HomeLhub is free software, under the [GNU GPL](LICENSE) version 3 or, at your option, any later version. You can use it, modify it and redistribute it; if you distribute a modified version, you must also provide its code under the same license. It comes without any warranty.

Additional permission (section 7 of the GPL): you may combine HomeLhub with Google's ML Kit, used on Android to read QR codes, and distribute the result.

The fonts in `app/fonts/` have their own license, the SIL Open Font License. Those of the libraries of the app are in **Settings** > **Licenses**.
