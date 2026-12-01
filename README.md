# KAT-TODO

A to-do list with a pixel cat. Every so often the cat runs across your screen. Catch it and it shows you what's left to do. Tick things off and they're gone on its next visit.

![The cat](docs/cat.png)

## Download

Get the latest version from [Releases](../../releases/latest).

- **Mac:** `KAT-TODO-Mac.zip`. Unzip it and drag **KAT-TODO** into Applications. Macs with an Apple chip (M1 or newer) only.
- **Windows:** `KAT-TODO-Setup.exe`. Run it; KAT-TODO installs for your user and opens.

The apps aren't signed with a paid developer certificate, so the first launch shows a warning:

- **Mac:** right-click KAT-TODO, choose **Open**, then **Open** again. If it still won't open, go to System Settings → Privacy & Security and click **Open Anyway**.
- **Windows:** on the "Windows protected your PC" screen, click **More info**, then **Run anyway**.

## What it does

- Add tasks, tick them, delete them.
- The cat visits every 15 minutes to 3 hours (you choose). It walks, dashes, naps, grooms and hops around.
- Once a day, after 30 minutes of use, it asks what you want to be reminded about.
- 12 cat colours, or pick your own fur and chest colours.
- Pop-up background: dark, light, match your system, or your own picture.
- Can start when your computer starts.

![Settings](docs/app.png)

## Your data stays on your computer

KAT-TODO has no account, no server and no tracking. It never connects to the internet. Your tasks and settings are saved only on your own computer:

- Mac: `~/Library/Application Support/KAT-TODO/`
- Windows: `%APPDATA%\KAT-TODO\`

## Build it yourself

**Mac** (Xcode 16 or newer): open `mac/KAT-TODO.xcodeproj` and press Run. The app is written in Swift with SwiftUI and AppKit.

**Windows** (Node 20 or newer):

```
cd windows
npm install
npm start                                   # run it
npx electron-builder --win dir --x64        # build the app folder
makensis installer.nsi                      # build the installer (NSIS 3)
```

## Credits

Cat sprite drawn for this project. Font: [Pixelify Sans](https://github.com/eifetx/Pixelify-Sans) (SIL Open Font License 1.1).

Code: MIT licence, see [LICENSE](LICENSE).
