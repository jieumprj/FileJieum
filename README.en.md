# FileJieum

FileJieum is a **dual-pane file manager for macOS with a Windows Explorer–style folder tree**. Compare two folders side by side, move files between your Mac and a NAS, and preview documents or media while you work in a built-in zsh terminal.

[한국어](README.md) · [Download the latest release](https://github.com/jieumprj/FileJieum/releases/latest) · [User guide in Korean](Resources/Guide.txt) · [Changelog in Korean](CHANGELOG.md)

![FileJieum comparing Seoul and Backup, with a Markdown itinerary on the right and a zsh terminal below the file lists](docs/screenshots/overview.png)

## Install and update

FileJieum runs alongside Finder on **macOS 13 or later** on Apple Silicon and Intel Macs. The app interface is in Korean. This guide includes the Korean labels for key controls.

1. Open the [latest release](https://github.com/jieumprj/FileJieum/releases/latest) and download `FileJieum-<version>-universal.dmg` under **Assets**.
2. Open the DMG and drag **FileJieum** into **Applications**.
3. Eject the disk image and launch FileJieum from Applications.

The current build uses an ad hoc signature and has no Apple notarization. macOS may display a warning on first launch. See [Apple’s guide to opening apps on your Mac](https://support.apple.com/en-us/102445).

**Starting with 0.2**, FileJieum checks GitHub on launch and downloads new releases automatically. After verification, choose **지금 재시작** (Restart Now) or **종료할 때 설치** (Install on Quit). The FileJieum menu lets you check manually with **업데이트 확인…** or turn off **시작 시 자동 업데이트** (Automatic Updates on Launch). If you use 0.1, install a newer version manually once.

## Browse and preview files

- **Folder tree.** Click a folder to open it in the active pane. Double-click to expand or collapse its branches. Drag frequently used folders to **즐겨찾기** (Favorites) at the top of the sidebar.
- **Paths and sorting.** Click an ancestor in the path bar to go up, or click the current folder name to enter a path. Folders always appear first. Each folder remembers its sort column and direction. All lists share the same column widths.
- **Double-click a file** to preview it on the right. If the preview pane is already open, double-clicking any file opens it in its default macOS app. Press ⌘O to open the file directly in that app at any time.
- **Preview.** Press ⇧⌘P to toggle the preview pane for Markdown, PDFs, images, and video or audio formats supported by macOS. Press Space to open a separate preview window.
- **Terminal.** Click the terminal button or press <kbd>Control</kbd> + <kbd>&#96;</kbd>. Selecting a folder in the tree changes the working directory in zsh. If a command is running, the shell waits until the prompt returns. The terminal supports Korean input and copies text when you drag to select it.
- **Drag to other apps.** For example, drag an HTML file into Chrome to open it. The receiving app decides how to handle the file.

## Compare folders and transfer files

Click the **split button** at the top right, open a folder in each pane, and press ⇧⌘B. In the example below, `여행 경비.csv` (travel expenses) appears only on the left. The two copies of `여행 일정.md` (itinerary) have different sizes.

![Light mode with a blue plus for files present on one side and an orange exclamation mark for differences](docs/screenshots/compare.png)

A **blue +** marks an item found on only one side. An **orange !** marks a file and a folder with the same name, or two files with different sizes or modification dates. Comparison covers only the immediate entries in each folder. It skips nested contents and file data.

| Action | Shortcut |
| --- | --- |
| Split or merge the file panes | <kbd>⌘</kbd> + <kbd>&#92;</kbd> |
| Switch the active pane | Tab |
| Toggle folder comparison | ⇧⌘B |
| Copy the selection to the other folder | ⇧⌘C |
| Move the selection to the other folder | ⇧⌘M |
| Undo the last file operation | ⌘Z |

## Network shares and NAS

Choose **네트워크** (Network) or press ⇧⌘K to discover computers and NAS devices on the local network. Expand an SMB server in the tree to see available shares, including ones you have never opened. FileJieum mounts a share when you select it.

![The Studio NAS sample server with its shared folders in the sidebar and the main list](docs/screenshots/network.png)

- If the server is missing, focus a file pane and press ⌘K to connect directly with an address such as `smb://nas.local/share`. When the terminal has focus, ⌘K clears the terminal.
- File sizes and modification dates refresh when another app edits a file. FileJieum checks open NAS folders about every three seconds. Server latency and caching can delay updates. Edits that preserve both size and modification time may go undetected.

Screenshots show FileJieum 0.2 with sample files and simulated network devices.

## Developer guide

<details>
<summary>Build and test</summary>

Select the macOS SDK from Xcode 26 or later and run these commands from the project root. The app requires no separate runtime or package installation.

```sh
Scripts/build.sh
Scripts/package.sh
```

The build produces `dist/FileJieum.app` and `dist/FileJieum-<version>-universal.dmg`. Set `SIGN_IDENTITY` to use a distribution certificate. Apple notarization is a separate step.

- Run `Scripts/test.sh` in a logged-in macOS desktop session. The test suite uses ffmpeg to generate a video fixture, isolates the home directory and preferences, and saves screenshots in `.build`.
- `Scripts/test-update.sh /path/to/old/FileJieum.app` copies an older build to a temporary folder, applies the live GitHub update, and verifies the copy.
- File monitoring tests use a separate process to append or overwrite data, including same-size edits. Network tests simulate a remote volume, devices, and WS-Discovery responses. Check real device discovery, authentication, writes from another computer, and drops into external apps manually.

</details>

<details>
<summary>Releases and update signing</summary>

Develop on `main`. For example, use 0.2.1 for a patch to 0.2 and 0.3 for the next feature release. Keep published tags unchanged.

1. Increase the display version and build number in `Resources/Info.plist`. Put the same display version on the first line of `Resources/Guide.txt`.
2. Add a section such as `## 0.2.1` at the top of the [changelog](CHANGELOG.md) and commit the changes.
3. Run `Scripts/release.sh` on the release Mac. After testing, building, and verifying the DMG, the script pushes `main` and the new tag together.
4. [GitHub Actions](https://github.com/jieumprj/FileJieum/actions/workflows/release.yml) builds the tagged source and publishes the DMG and `SHA256.txt` to GitHub Releases.
5. The release script downloads and verifies both files, signs the [update manifest](Updates/latest.json) on the release Mac, and pushes it to `main`. If the script stops after publication or you pushed only the tag, run `Scripts/publish-update.sh` from the same source to complete this step.

Ordinary commits to `main` do not trigger releases. If a tag exists but the build never started, select it in **FileJieum Release → Run workflow** in GitHub Actions, or create a release branch with a command such as `git push origin main:refs/heads/release/v0.2.1`. Both paths build the tagged source and preserve existing releases.

The release Mac stores the signing key at `~/Library/Application Support/FileJieum Release/signing.key`. Keep it out of Git and the app bundle, and back it up securely. If you lose the key, existing installations cannot verify updates signed with a new key.

</details>

<details>
<summary>Source map and implementation notes</summary>

- [Sidebar.swift](Sources/Sidebar.swift) presents the folder tree, favorites, and mounted volumes. [Browser.swift](Sources/Browser.swift) and [Pane.swift](Sources/Pane.swift) manage split panes, history, view modes, comparison, and drag and drop.
- [Files.swift](Sources/Files.swift), [DirectoryWatch.swift](Sources/DirectoryWatch.swift), and [Actions.swift](Sources/Actions.swift) handle file operations, undo, change detection, and NetFS connections. Each pane uses directory notifications and file-level FSEvents for local folders. Remote checks compare names, directory flags, sizes, and modification times, skipping overlapping requests.
- [NetworkCatalog.swift](Sources/NetworkCatalog.swift), [NetworkDiscovery.swift](Sources/NetworkDiscovery.swift), and [WindowsDiscovery.swift](Sources/WindowsDiscovery.swift) combine Bonjour SMB and AFP services, WS-Discovery responses on the same IPv4 subnet, and mounted shares. [NetworkList.swift](Sources/NetworkList.swift) and [ServerShares.swift](Sources/ServerShares.swift) show disk shares returned by `smbutil view -N`, excluding hidden shares and printers. If enumeration fails, mounted shares remain available. Choose **연결 옵션…** (Connection Options) to open the macOS sign-in dialog.
- [Preview.swift](Sources/Preview.swift) integrates Markdown, PDFKit, ImageIO, AVKit, and system previews.
- [TerminalSession.swift](Sources/TerminalSession.swift) and [TerminalPanel.swift](Sources/TerminalPanel.swift) manage a single PTY and zsh session shared across windows and tabs. A dedicated socket carries NUL-delimited paths. A [ZLE widget](Resources/Shell/.zshrc) runs `builtin cd` only at the prompt, leaving user shell settings untouched. The terminal uses [xterm.js 6.0.0](Resources/Terminal/LICENSE), Monaco Regular at 12 pt, and a 17 pt line height.
- [Updater.swift](Sources/Updater.swift), [UpdateManifest.swift](Sources/UpdateManifest.swift), and [UpdateInstaller.swift](Sources/UpdateInstaller.swift) require both a higher version and a higher build number. They verify the Ed25519 signature, DMG SHA-256, bundle identifier, version, OS compatibility, and code signature. FileJieum stages the new app on the same volume and swaps it into place on a normal quit.

</details>
