# KAT-TODO

A to-do list with a pixel cat. Every so often the cat runs across your screen. Catch it and it shows you what's left to do. Tick things off and they move out of your way on its next visit.

![The cat](docs/cat.png)

## Download

Get **KAT-TODO 2.0** from [Releases](../../releases/latest).

- **Mac:** `KAT-TODO-Mac.zip`. Unzip it and drag **KAT-TODO** into Applications. **Universal** build for both Apple Silicon (M1 or newer) and Intel Macs (macOS 13+).
- **Windows:** `KAT-TODO-Setup.exe`. Run it; KAT-TODO installs for your user (no admin rights) and opens.

The apps aren't signed with a paid developer certificate, so the first launch shows a warning:

- **Mac:** right-click **KAT-TODO**, choose **Open**, then **Open** again. If it still won't open, go to System Settings → Privacy & Security and click **Open Anyway**.
- **Windows:** on the "Windows protected your PC" screen, click **More info**, then **Run anyway**.

### Verify your download (SHA-256)

Each release includes `SHA256SUMS.txt`. You can check your download matches before opening it:

```sh
# macOS / Linux
shasum -a 256 KAT-TODO-Mac.zip
```

```powershell
# Windows PowerShell
Get-FileHash KAT-TODO-Setup.exe -Algorithm SHA256
```

## What's in v2.0

- **4-tab layout** with a dedicated **Archive** for finished tasks (restore or clear any time).
- **Priorities, due dates, and filters** so long lists stay easy to scan.
- **Cat visits every 15 minutes to 3 hours** (you choose). It walks, dashes, naps, grooms, and hops around.
- **Snooze**, **Quiet Hours**, and automatic **fullscreen pause** so the cat waits when you're busy or presenting.
- **Daily check-in:** once a day, after 30 minutes of use, the cat asks what you want to be reminded about.
- **12 cat colours**, or pick your own fur and chest colours.
- **Dark, Light, or System** themes, plus your own image background for pop-ups.
- **Global hotkey** (`Cmd+Shift+K` on Mac, `Ctrl+Shift+K` on Windows) to open KAT-TODO from anywhere.
- **JSON export and import** to back up your tasks or move them between computers.
- **Start at login** if you want the cat waiting when you turn your computer on.

![Settings](docs/app.png)

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| `Cmd+Shift+K` (Mac) / `Ctrl+Shift+K` (Windows) | Open Quick Add from anywhere |
| `Cmd+N` / `Ctrl+N` | Focus the new task input |
| `Cmd+F` / `Ctrl+F` | Focus task search |
| `Cmd+Z` / `Ctrl+Z` | Undo last delete or archive action |
| `Alt+↑` / `Alt+↓` (Windows) | Reorder the focused task |
| `1`–`4` | Switch tabs (Tasks, Archive, Cat Studio, Settings) |
| `Enter` | Add or save inline task edit |
| `Esc` | Dismiss pop-up, cancel edit, or close Quick Add |

## Your data stays on your computer

KAT-TODO has no account, no server, and no tracking. It never connects to the internet. Clicking **Open Releases page** simply opens GitHub Releases in your browser.

Your data is saved locally on your own computer:

- **Mac (v2.0, sandboxed):** `~/Library/Containers/com.logesh.kattodo/Data/Library/Application Support/KAT-TODO/`
  *(Upgrading from v1.0.0? Use **Settings → Import JSON** to import your existing `~/Library/Application Support/KAT-TODO/todos.json`.)*
- **Windows:** `%APPDATA%\KAT-TODO\`

Uninstalling KAT-TODO on Windows keeps `%APPDATA%\KAT-TODO\` intact so reinstalling brings your list back.

## Build it yourself

**Shared assets** (keeps sprites, font, and JSON specs byte-identical across Mac and Windows):

```sh
node scripts/sync-assets.mjs            # sync assets
node scripts/sync-assets.mjs --verify   # verify no drift
```

**Mac** (Xcode 16 or newer, macOS 13+ target):

Open `mac/KAT-TODO.xcodeproj` and press Run, or build from the terminal:

```sh
swift test --package-path mac
xcodebuild build \
  -project mac/KAT-TODO.xcodeproj \
  -target KatTodo \
  -configuration Release \
  ARCHS="arm64 x86_64" \
  ONLY_ACTIVE_ARCH=NO
```

**Windows** (Node 22 or newer):

```sh
cd windows
npm ci
npm start             # run it
npm run dist          # build dist/KAT-TODO-Setup.exe (NSIS + icon + Electron fuses)
npm run lint          # ESLint + Prettier check
npm test              # unit tests
npm run test:ui       # Playwright UI tests
```

## Credits

Cat sprite drawn for this project. Font: [Pixelify Sans](https://github.com/eifetx/Pixelify-Sans) (SIL Open Font License 1.1).

Code: MIT licence, see [LICENSE](LICENSE).
