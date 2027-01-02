# FileJieum

FileJieum은 **폴더 트리와 분할 화면을 갖춘 macOS 파일 탐색기**입니다. 윈도우 파일 탐색기처럼 왼쪽에서 폴더를 펼치고, Mac과 NAS의 폴더를 나란히 비교하며 파일을 복사하거나 이동할 수 있습니다. 문서와 미디어 미리보기, zsh 터미널도 한 창에서 사용할 수 있습니다.

[English](README.en.md) · [최신 버전 다운로드](https://github.com/jieumprj/FileJieum/releases/latest) · [사용 안내와 단축키](Resources/Guide.txt) · [변경 내역](CHANGELOG.md)

![FileJieum에서 Seoul과 Backup 폴더를 비교하며 오른쪽에서 여행 일정 Markdown을 미리 보고 아래쪽에서 zsh를 실행하는 화면](docs/screenshots/overview.png)

## 설치와 업데이트

**macOS 13 이상**에서 Apple Silicon과 Intel Mac을 모두 지원합니다. Finder와 함께 사용할 수 있습니다.

1. [최신 릴리스](https://github.com/jieumprj/FileJieum/releases/latest)의 **Assets**에서 `FileJieum-<버전>-universal.dmg`를 내려받습니다.
2. DMG를 열고 **FileJieum**을 **응용 프로그램** 폴더로 드래그합니다.
3. 설치 디스크를 추출하고 응용 프로그램 폴더에서 FileJieum을 실행합니다.

현재 배포본은 로컬 서명(ad hoc)을 사용하며 Apple 공증을 받지 않았습니다. 처음 실행할 때 경고가 나오면 [설치 안내](Resources/Guide.txt)를 확인하세요.

**0.2부터** 실행할 때 GitHub에서 새 버전을 확인하고 자동으로 내려받습니다. 검증이 끝나면 **지금 재시작** 또는 **종료할 때 설치**를 선택할 수 있습니다. FileJieum 메뉴에서 **업데이트 확인…**을 누르거나 **시작 시 자동 업데이트**를 끌 수 있습니다. 0.1 사용자는 한 번 직접 설치해야 합니다.

## 폴더 탐색과 미리보기

- **폴더 트리**에서 폴더를 한 번 클릭하면 활성 목록에 열립니다. 더블클릭하면 하위 폴더가 펼쳐지거나 접힙니다. 자주 쓰는 폴더는 트리 상단의 **즐겨찾기**로 드래그하세요.
- 상단 **경로**에서 상위 폴더를 클릭하면 그곳으로 이동하고, 마지막 폴더를 클릭하면 경로를 입력할 수 있습니다.
- **정렬**할 때 폴더는 항상 파일 위에 표시됩니다. 정렬 기준과 방향은 폴더별로, 열 너비는 모든 목록에 공통으로 저장합니다.
- **파일을 더블클릭**하면 오른쪽에 미리보기가 열립니다. 미리보기가 이미 열려 있을 때는 더블클릭한 파일을 macOS 기본 연결 앱으로 엽니다. ⌘O로 언제든 연결 앱에서 바로 열 수 있습니다.
- **미리보기**는 ⇧⌘P로 켜거나 끕니다. Markdown, PDF, 이미지와 macOS가 지원하는 동영상·오디오를 볼 수 있습니다. 스페이스 바를 누르면 별도 미리보기 창이 열립니다.
- **내장 터미널**은 도구 막대의 터미널 버튼이나 <kbd>Control</kbd> + <kbd>&#96;</kbd>로 엽니다. 왼쪽 트리에서 폴더를 선택하면 zsh가 해당 위치로 이동합니다. 명령이 실행 중이면 프롬프트가 돌아올 때까지 기다립니다. 한글 입력을 지원하고 마우스로 선택한 텍스트는 자동으로 복사됩니다.
- **다른 앱으로 드래그**할 수도 있습니다. 예를 들어 HTML 파일을 Chrome 창에 놓으면 브라우저에서 열립니다. 파일을 어떻게 처리할지는 받는 앱이 결정합니다.

## 두 폴더 비교와 파일 전송

오른쪽 위 **분할** 버튼을 누르고 각 목록에서 폴더를 선택한 뒤 ⇧⌘B로 비교를 켜세요. 아래 예시에서 `여행 경비.csv`는 왼쪽에만 있고, `여행 일정.md`는 양쪽의 크기가 다릅니다.

![밝은 화면에서 두 폴더의 차이를 파란색 더하기와 주황색 느낌표로 표시한 비교 결과](docs/screenshots/compare.png)

**파란색 +**는 한쪽에만 있는 항목입니다. **주황색 !**는 이름은 같지만 한쪽이 파일이고 다른 쪽이 폴더이거나, 두 파일의 크기 또는 수정일이 다르다는 뜻입니다. 현재 폴더의 바로 아래 항목만 비교하며 하위 폴더 내부와 파일 내용은 검사하지 않습니다.

| 작업 | 단축키 |
| --- | --- |
| 파일 목록 분할 또는 합치기 | <kbd>⌘</kbd> + <kbd>&#92;</kbd> |
| 작업할 목록 전환 | Tab |
| 폴더 비교 켜기 또는 끄기 | ⇧⌘B |
| 선택한 항목을 반대쪽 폴더로 복사 | ⇧⌘C |
| 선택한 항목을 반대쪽 폴더로 이동 | ⇧⌘M |
| 최근 파일 작업 실행 취소 | ⌘Z |

## 네트워크와 NAS

**네트워크**를 선택하거나 ⇧⌘K를 누르면 같은 네트워크의 컴퓨터와 NAS를 찾습니다. 트리에서 SMB 서버를 펼치면 아직 열어 보지 않은 공유 폴더도 확인할 수 있습니다. 목록에서 선택한 공유 폴더만 연결합니다.

![예제 서버 Studio NAS에서 제공하는 공유 폴더를 트리와 목록에 표시한 화면](docs/screenshots/network.png)

- 목록에 없는 서버는 파일 목록에 포커스를 두고 ⌘K를 눌러 `smb://nas.local/share`처럼 주소로 연결하세요. 터미널에서 ⌘K는 화면을 지웁니다.
- 다른 앱에서 파일을 수정하면 목록의 크기와 수정일이 갱신됩니다. NAS는 열린 폴더를 약 3초마다 확인합니다. 서버 응답과 캐시 상태에 따라 반영이 늦어질 수 있고, 크기와 수정일이 모두 그대로인 변경은 감지하지 못할 수 있습니다.

스크린샷은 FileJieum 0.2에서 예제 파일과 가상 네트워크 기기로 촬영했습니다.

## 개발자 안내

<details>
<summary>빌드와 테스트</summary>

Xcode 26 이상의 macOS SDK를 선택하고 프로젝트 루트에서 실행합니다. 별도 런타임이나 패키지 설치는 필요 없습니다.

```sh
Scripts/build.sh
Scripts/package.sh
```

결과물은 `dist/FileJieum.app`과 `dist/FileJieum-<버전>-universal.dmg`입니다. 배포용 인증서는 `SIGN_IDENTITY` 환경 변수로 지정할 수 있습니다. Apple 공증은 별도 단계입니다.

- 로그인한 데스크탑 세션에서 `Scripts/test.sh`를 실행합니다. 테스트 동영상 생성에 ffmpeg가 필요합니다. 테스트는 임시 홈 폴더와 독립된 설정을 사용하며 캡처는 `.build`에 저장합니다.
- `Scripts/test-update.sh /path/to/old/FileJieum.app`은 임시 폴더에 이전 버전을 복사하고 실제 GitHub 업데이트를 적용한 뒤 복사본을 확인합니다.
- 파일 변경 테스트는 별도 프로세스에서 내용을 추가하거나 같은 크기로 덮어씁니다. 네트워크 테스트는 임시 폴더를 원격 볼륨으로 취급하고 가상 기기와 WS-Discovery 응답을 사용합니다. 실제 기기 검색과 로그인, 다른 컴퓨터에서의 NAS 쓰기, 외부 앱으로 드래그하는 동작은 수동으로 확인합니다.

</details>

<details>
<summary>릴리스와 업데이트 서명</summary>

일반 변경은 `main`에서 관리합니다. 예를 들어 0.2의 수정판은 0.2.1, 다음 기능 버전은 0.3으로 표기합니다. 공개한 태그는 유지합니다.

1. `Resources/Info.plist`의 표시 버전과 빌드 번호를 올리고 `Resources/Guide.txt` 첫 줄에 같은 표시 버전을 적습니다.
2. [변경 내역](CHANGELOG.md) 상단에 `## 0.2.1`처럼 버전별 변경 사항을 기록하고 커밋합니다.
3. 배포 Mac에서 `Scripts/release.sh`를 실행합니다. 테스트, 빌드, DMG 검증이 끝나면 스크립트가 `main`과 새 버전 태그를 함께 전송합니다.
4. [GitHub Actions](https://github.com/jieumprj/FileJieum/actions/workflows/release.yml)가 태그의 소스를 빌드하고 DMG와 `SHA256.txt`를 GitHub Releases에 게시합니다.
5. 릴리스 스크립트가 두 파일을 다시 내려받아 검증하고 배포 Mac에서 서명한 [최신 버전 정보](Updates/latest.json)를 `main`에 푸시합니다. 게시 후 중단되었거나 태그만 직접 푸시했다면 같은 소스에서 `Scripts/publish-update.sh`로 이 단계를 실행합니다.

일반 커밋은 릴리스를 생성하지 않습니다. 태그만 있고 배포가 시작되지 않았다면 GitHub Actions의 **FileJieum Release → Run workflow**에서 기존 태그를 지정하거나 `git push origin main:refs/heads/release/v0.2.1`처럼 해당 버전의 배포 브랜치를 만드세요. 두 방식 모두 태그의 소스를 빌드하며 기존 릴리스를 덮어쓰지 않습니다.

서명 키는 배포 Mac의 `~/Library/Application Support/FileJieum Release/signing.key`에 있습니다. Git과 앱에 포함하지 말고 안전한 곳에 별도로 백업하세요. 키를 분실하면 기존 앱이 새 키로 서명한 업데이트를 받지 못합니다.

</details>

<details>
<summary>주요 구성과 동작 원리</summary>

- [Sidebar.swift](Sources/Sidebar.swift)는 폴더 트리와 즐겨찾기, 마운트한 볼륨을 표시합니다. [Browser.swift](Sources/Browser.swift)와 [Pane.swift](Sources/Pane.swift)는 분할, 탐색 이력, 표시 모드, 비교와 드래그를 관리합니다.
- [Files.swift](Sources/Files.swift), [DirectoryWatch.swift](Sources/DirectoryWatch.swift), [Actions.swift](Sources/Actions.swift)는 파일 작업과 실행 취소, 변경 감지 및 NetFS 연결을 처리합니다. 각 목록은 로컬 디렉터리 알림과 파일 단위 FSEvents를 사용합니다. 원격 폴더는 이름, 폴더 여부, 크기, 수정일을 대조하고 중복 조회를 건너뜁니다.
- [NetworkCatalog.swift](Sources/NetworkCatalog.swift), [NetworkDiscovery.swift](Sources/NetworkDiscovery.swift), [WindowsDiscovery.swift](Sources/WindowsDiscovery.swift)는 Bonjour의 SMB·AFP 서비스, 같은 IPv4 서브넷의 WS-Discovery 응답과 연결된 공유 폴더를 합칩니다. [NetworkList.swift](Sources/NetworkList.swift)와 [ServerShares.swift](Sources/ServerShares.swift)는 `smbutil view -N`으로 조회한 디스크 공유를 표시합니다. 숨겨진 공유와 프린터는 제외합니다. 조회가 실패하면 연결된 폴더를 유지하고 **연결 옵션…**에서 macOS 인증 창을 엽니다.
- [Preview.swift](Sources/Preview.swift)는 Markdown, PDFKit, ImageIO, AVKit 및 시스템 미리보기를 연결합니다.
- [TerminalSession.swift](Sources/TerminalSession.swift)와 [TerminalPanel.swift](Sources/TerminalPanel.swift)는 모든 창과 탭이 공유하는 하나의 PTY와 zsh 세션을 관리합니다. 경로는 별도 소켓에 NUL로 구분해 전달하며 [ZLE 위젯](Resources/Shell/.zshrc)이 프롬프트에서만 `builtin cd`를 실행합니다. 사용자 셸 설정은 수정하지 않습니다. 터미널은 [xterm.js 6.0.0](Resources/Terminal/LICENSE)과 Monaco Regular 12pt, 17포인트 줄 높이를 사용합니다.
- [Updater.swift](Sources/Updater.swift), [UpdateManifest.swift](Sources/UpdateManifest.swift), [UpdateInstaller.swift](Sources/UpdateInstaller.swift)는 버전과 빌드 번호가 모두 높은 업데이트의 Ed25519 서명, DMG의 SHA-256, 앱 식별자, 버전, 지원 OS와 코드 서명을 검증합니다. 같은 볼륨에 새 앱을 준비한 뒤 정상 종료 시 기존 앱과 교체합니다.

</details>
