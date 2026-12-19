<div align="center">

<img src="website/assets/icon-512.png" width="108" height="108" alt="Peek Icon" />

# Peek

**A lightweight, native macOS menu bar app for real-time system telemetry, visual storage analysis, and clean app uninstallation, plus optional annotated screenshots, a first-letter app switcher and a find-my-cursor highlight.**

[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-111827?style=flat-square&logo=apple)](https://peek.yuntianyou.cc)
[![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org)
[![Arch](https://img.shields.io/badge/arch-arm64%20%7C%20x86__64-0f766e?style=flat-square)](https://github.com/athlan20/peek/releases)
[![Website](https://img.shields.io/badge/website-peek.yuntianyou.cc-2563eb?style=flat-square)](https://peek.yuntianyou.cc)

**English** · [简体中文](README.zh-CN.md)

</div>

---

## Overview

**Peek** lives quietly in your macOS menu bar and gives you an instant, high-density Bento dashboard of what your Mac is doing—along with interactive squarified treemaps to inspect disk usage, audit AI Agent footprints, and uninstall apps together with their leftover files. Three optional modules, off by default, add **annotated screenshots**, a **first-letter app switcher** (with Pinyin matching) and **Find Cursor**, which highlights the pointer when you lose it.

Built with **100% native Swift & SwiftUI** (`MenuBarExtra`) and direct Darwin / IOKit system calls. **Zero external CLI dependencies, zero background daemons, and zero root privileges required.**

---

## Screenshots

### Bento Menu Bar Panel
A 6-card dark Bento grid presenting live hardware telemetry at a glance:

<div align="center">
  <img src="screenshots/main.png" width="420" alt="Peek Menu Bar Bento Panel" />
</div>

### Interactive Storage & AI Agent Analyzer
Real-time streaming squarified treemap for folders, 19+ AI coding agents, and stale downloads:

<div align="center">
  <img src="screenshots/storage.png" width="820" alt="Peek Storage Analyzer Treemap" />
</div>

### Visual App Uninstaller
Treemap & list view of installed applications color-coded by last-used recency, with deep leftover detection:

<div align="center">
  <img src="screenshots/app.png" width="820" alt="Peek App Uninstaller Treemap" />
</div>

### Screenshots & Annotation
Select a region or click a window, annotate in place, then copy or save:

<div align="center">
  <img src="screenshots/screenshot.jpg" width="820" alt="Peek screenshot and annotation" />
</div>

### App Switcher
Replaces ⌘-Tab: jump by first letter (with Pinyin), see window counts at the bottom-left, and pick a window with number keys:

<div align="center">
  <img src="screenshots/switcher.jpg" width="820" alt="Peek app switcher with window list" />
</div>

### Find Cursor
Double-press ⌘ or shake the mouse to light up the pointer. Five effects to choose from:

<table align="center">
  <tr>
    <td align="center"><img src="website/assets/find-cursor-aurora-v2.gif" width="160" alt="Aurora" /><br /><sub>Aurora</sub></td>
    <td align="center"><img src="website/assets/find-cursor-spotlight-v2.gif" width="160" alt="Spotlight" /><br /><sub>Spotlight</sub></td>
    <td align="center"><img src="website/assets/find-cursor-radar-v2.gif" width="160" alt="Radar" /><br /><sub>Radar</sub></td>
    <td align="center"><img src="website/assets/find-cursor-crosshair-v2.gif" width="160" alt="Crosshair" /><br /><sub>Crosshair</sub></td>
    <td align="center"><img src="website/assets/find-cursor-focus-v3.gif" width="160" alt="Focus" /><br /><sub>Focus</sub></td>
  </tr>
</table>

---

## Key Features

### 1. 6-Card Bento Telemetry Panel
- **CPU** — Total usage, P-core / E-core breakdown & visual core matrix, and mini treemap of top CPU processes.
- **Memory** — Activity Monitor-aligned used/total RAM, memory pressure & swap indicator, and top memory consumers.
- **Storage** — Free & total capacity, live disk Read/Write throughput (`R/W MB/s`), and a pixel matrix showing categorized usage (`system`, `Apps`, `user`, `cache`, `free`).
- **Network & Listening Ports** — Live download/upload speeds on the primary interface plus an automatic port table identifying active local services (`Web`, `AI`, `DB`, `Proxy`, e.g., `node`, `ollama`).
- **Battery & Live Power** — Charge percentage, power state, cycle count, 4-cell health matrix, USB-C PD adapter wattage, and real-time system power draw (`W`).
- **Thermal & Fan** — Live CPU, GPU, and SSD temperature gauges (`°C`), thermal state badge, fan speed (`RPM`), and peak temperature tracking.
- **Zero-Overhead Background Mode** — High-frequency sampling runs only while the popover is open; drops to near-zero CPU when closed.

### 2. Visual Disk & AI Agent Analyzer (`Analyze`)
- **Live Streaming Squarified Treemap** — Blocks grow and rearrange smoothly (`0.2s` snapshots) as scanning progresses. Drill down into subfolders even before a scan finishes.
- **Dedicated AI Agent Footprint Tab** — Automatically detects and aggregates cache, model, and session directories across **19+ AI tools & agents**, including:
  - *Claude Code / Claude*, *Codex*, *Gemini CLI*, *Cursor*, *Windsurf*, *Ollama*, *LM Studio*, *Hugging Face*, *GitHub Copilot*, *Kiro*, *Trae*, *Aider*, *Continue*, *opencode*, *Qwen Code*, *T3 Code*, *pi*, *WorkBuddy*, and *CodeBuddy*.
- **Stale Downloads Tab** — Surfaces items in `~/Downloads` untouched for over 90 days.
- **Pause, Resume & Persistent Cache** — Scans checkpoint automatically to `~/Library/Caches/Peek/analyze-cache.json`. Close the window or quit Peek anytime and resume right where you left off.
- **Color-Coded Categories** — Semantic coloring for `Apps`, `Dev` (`node_modules`, `DerivedData`, `.cargo`, etc.), `Agents`, `Media`, `Docs`, `System`, and `Other`.

### 3. Smart App Uninstaller (`Uninstall`)
- **Recency-Colored App Treemap** — Visualizes `/Applications` and `~/Applications` by size and colors each block by Spotlight `kMDItemLastUsedDate` (*≤7d*, *≤30d*, *≤90d*, *≤1y*, *>1y*, or *No record*).
- **Leftover & Residual Scanner** — Matches associated data across `~/Library` (`Application Support`, `Caches`, `Preferences`, `Containers`, `Saved Application State`, `HTTPStorages`, `Logs`) by Bundle ID and app name.
- **Safety Guards** — Protects system apps, running apps (indicated with a play badge), and Peek itself. Every removal previews all matched paths first and moves files to the **Trash** rather than permanently deleting them.

### 4. Optional Modules: Screenshots, App Switcher & Find Cursor
All three modules are **off by default**. Turn them on in Settings → Features or with the small icons at the bottom of the panel. When off, they register no shortcuts, request no permissions, and use no background resources.

**Screenshots** (needs Screen Recording)
- Press `⌘⇧2` (customizable), then drag to select any area or click to capture the window under the pointer. Works across multiple displays at native Retina resolution.
- Annotate in place with rectangles, arrows, text, mosaic, numbered markers and a pen, in several colors and line widths, with undo and redo.
- Press Return or double-click to copy to the clipboard, or `⌘S` to save as JPG / PNG. The save dialog remembers your last folder.

**App Switcher** (needs Accessibility)
- Replaces the system `⌘-Tab` (or use `⌥-Tab`). Type an app's **first letter** to jump to it; Chinese names match by **Pinyin initial** without switching input sources. Press the same letter again to cycle through matches.
- Each icon shows its jump letter at the bottom-right and its window count at the bottom-left. Pause on an app or press `↓` to list its windows, then press `1–9` to pick one. Native tabs in Ghostty, Terminal and Finder are listed too.
- Press `⌫` on an app to quit it, or on a window in the list to close that window. The switcher stays open so you can keep going.
- Uses only public macOS APIs. No Screen Recording permission, and no keystrokes are logged or uploaded.

**Find Cursor** (double-press needs Accessibility)
- Double-press `⌘` (or `⌥` / `⌃` / `⇧`, chosen in Settings) on its own, or shake the mouse left and right quickly, and a highlight lights up around the pointer.
- Five effects: **Aurora**, **Spotlight**, **Radar**, **Crosshair** and **Focus**. Pick one in Settings and it previews right away.
- Shows over full-screen apps and on every desktop, and follows the pointer. With Reduce Motion on, it only fades in and out.
- Shaking works without any permission. Keys are only checked for the double-press, never logged or uploaded.

### 5. Native Experience & Built-in Updater
- **Instant Bilingual Switch** — Switch between **English**, **Simplified Chinese (简体中文)**, or **System Default** on the fly without restarting.
- **Graceful Permission Degradation** — Runs as a standard user without admin rights. **Full Disk Access** is completely optional (enables accurate sizing of protected containers and Safari/sandboxed folders).
- **Verified In-App Updater** — Checks GitHub Releases, matches your Mac's architecture (`arm64` / `x86_64`), and verifies both **SHA-256 checksums** and **code-signing certificate fingerprints** before atomic replacement.

---

## Installation

### Homebrew (Recommended)
```bash
brew install --cask athlan20/tap/peek
```

### Download Release
1. Download the latest `.dmg` for your Mac (`arm64` for Apple Silicon, `x86_64` for Intel) from [GitHub Releases](https://github.com/athlan20/peek/releases) or [peek.yuntianyou.cc](https://peek.yuntianyou.cc).
2. Open the `.dmg` and drag **Peek** into `Applications`.
3. Launch **Peek** from `Applications`.

### First-Launch Gatekeeper Note
Peek is signed with a persistent self-signed certificate (so your macOS privacy permissions are preserved across updates) rather than Apple Developer ID notarization. On first launch, macOS will show a security prompt:

1. Click **Done** on the prompt (do **not** click *Move to Trash*).
2. Open **System Settings → Privacy & Security**, scroll down to the **Security** section, and click **Open Anyway** next to Peek.
3. Confirm with Touch ID or your password, then open Peek again.

> **Tip:** If you don't see the *Open Anyway* button, clear the quarantine attribute in Terminal and launch Peek:
> ```bash
> xattr -dr com.apple.quarantine /Applications/Peek.app
> ```

---

## Building from Source

### Requirements
- **macOS 14.0 (Sonoma)** or later
- **Xcode 16+** (`xcode-select -p` must point to `/Applications/Xcode.app/Contents/Developer`)
- **XcodeGen**:
  ```bash
  brew install xcodegen
  ```

### Generate & Run
`Peek.xcodeproj` is generated from `project.yml` and is not tracked in Git:

```bash
# 1. Generate Xcode project (re-run after editing project.yml or adding/moving files)
xcodegen generate

# 2. Open in Xcode and run the "Peek" scheme
open Peek.xcodeproj

# 3. Or run the CLI Debug build & unit test verification script
tools/verify.sh
```

> **Note:** Debug builds use the display name **"Peek Dev"** and Bundle ID `cc.yuntianyou.peek.dev`, so they can run side-by-side with your installed release build of Peek without interfering with user data or permissions.

### Packaging Release Builds
```bash
# Package single-architecture Release DMG & ZIP archives into dist/
tools/package.sh --adhoc            # Ad-hoc signature for local testing
tools/package.sh                    # Official build (requires "Peek Self-Signed" certificate)
tools/package.sh --arch arm64       # Build Apple Silicon package only
```

---

## Architecture & Directory Layout

| Directory | Description |
| :--- | :--- |
| `Peek/App` | App entry point (`MenuBarExtra`) & menu bar status item |
| `Peek/Panel` | 6-card dark Bento popover panel, theme palette, and telemetry cards |
| `Peek/System` | Native Darwin / IOKit samplers (CPU, Memory, Disk, Network, Ports, Battery, Power, Thermal, Processes) |
| `Peek/Analyze` | Disk scanner, checkpoint cache, AI Agent footprint classifier, and Analyze window |
| `Peek/Uninstall` | App catalog, `~/Library` residual finder, and Uninstall window |
| `Peek/Treemap` | Pure-Swift squarified treemap layout engine and reusable interactive `TreemapView` |
| `Peek/Clean` | Safe path guard, measurement, and deletion rules |
| `Peek/History` | Local operation history store |
| `Peek/Screenshot` | Screenshot module: overlay & selection, window detection, annotation editor, and the feature-module toggle framework |
| `Peek/Switcher` | App switcher module: key listener, first-letter & Pinyin matching, window list, and switcher panel |
| `Peek/FindCursor` | Find Cursor module: double-press & shake detection, overlay window, and the five Core Animation effects |
| `Peek/Settings` | Bilingual language manager, refresh interval, Login Item, Full Disk Access & update UI |
| `Peek/Update` | Native GitHub Releases updater with SHA-256 & certificate fingerprint verification |
| `Peek/Resources` | App icon, assets, and String Catalog (`Localizable.xcstrings` for EN & zh-Hans) |
| `PeekTests` | Unit test suite covering treemap layout, samplers, classifiers, cache, and rules |
| `Config` | Debug / Release `.xcconfig` signing configurations |
| `tools` | Build verification (`verify.sh`), packaging (`package.sh`), and worktree workflow scripts |
| `docs` | Detailed product & engineering specifications |

---

## Documentation

Detailed specifications and guides live in [`docs/`](docs/):
- [Installation Guide (EN / 中文)](docs/install.md)
- [Analyze & AI Agent Treemap Spec](docs/analyze-treemap.md)
- [Uninstall Treemap & Recency Spec](docs/uninstall-treemap.md)
- [Uninstall Residual Rules](docs/uninstall-rules.md)
- [Screenshot Module Spec](docs/screenshot.md)
- [App Switcher Spec](docs/app-switcher.md) · [Windows & Terminal Tabs](docs/app-switcher-windows.md)
- [Find Cursor Spec](docs/find-cursor.md)
- [Code Signing Guide](docs/signing.md)
- [Development & Worktree Workflow](docs/dev-test-workflow.md)

---

## License

Peek is licensed under the [MIT License](LICENSE).

---

## Support

Enjoying Peek? [Buy the author a coffee ☕](https://peek.yuntianyou.cc/#sponsor)

---

Originally launched on the [Linux.do Community](https://linux.do/).
