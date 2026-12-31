# FileJieum

Swift와 AppKit으로 만든 독립형 macOS 파일 탐색기입니다. macOS 13 이상에서 기본 앱과 함께 사용할 수 있습니다.

[최신 설치 파일](https://github.com/jieumprj/FileJieum/releases/latest) · [설치 및 단축키 안내](Resources/Guide.txt) · [변경 내역](CHANGELOG.md)

왼쪽 트리에서 폴더를 펼치고 두 폴더를 나란히 비교할 수 있습니다. Markdown, PDF, 이미지, 동영상은 오른쪽에서 미리 봅니다. 하단 터미널을 열어도 미리보기는 창 아래까지 이어집니다.

## 앱 업데이트

0.2부터 앱을 실행하면 GitHub의 [서명된 최신 버전 정보](Updates/latest.json)를 읽습니다. 버전과 빌드 번호가 모두 높으면 해당 GitHub 릴리스의 DMG를 내려받습니다. 앱에 내장한 공개 키로 Ed25519 서명을 검증하고, DMG의 SHA-256, 앱 식별자, 버전, 지원 OS와 코드 서명을 확인합니다. 새 앱은 쓰기 가능한 동일 볼륨에 준비하며 정상 종료 시 기존 앱과 한 번에 교체합니다.

FileJieum 메뉴에서 직접 확인하거나 시작 시 자동 업데이트를 끌 수 있습니다. 연결이 끊겨도 파일 탐색은 계속할 수 있습니다. 0.1 사용자는 0.2 이상을 한 번 직접 설치하세요.

## 빌드

Xcode 26 이상의 macOS SDK를 선택한 뒤 프로젝트 루트에서 다음 명령을 실행합니다. 앱 자체에는 별도 런타임이나 패키지가 필요하지 않습니다.

```sh
Scripts/build.sh
Scripts/package.sh
```

결과는 `dist/FileJieum.app`와 `dist/FileJieum-<버전>-universal.dmg`에 생성됩니다. 기본 서명은 ad hoc입니다. 배포용 인증서가 있으면 `SIGN_IDENTITY` 환경 변수로 지정할 수 있습니다. Apple 공증은 별도 단계입니다.

## 릴리스

일반 변경은 `main`에서 관리합니다. 첫 공개 버전은 `0.1`이며 수정판은 `0.1.1`, 다음 기능 버전은 `0.2`처럼 표기합니다.

1. `Resources/Info.plist`의 표시 버전을 바꾸고 빌드 번호를 올립니다. `Resources/Guide.txt` 첫 줄에도 같은 표시 버전을 적습니다.
2. `CHANGELOG.md` 상단에 `## 0.1.1`처럼 해당 버전의 변경 내역을 작성하고 커밋합니다.
3. Mac의 로그인된 데스크탑에서 `Scripts/release.sh`를 실행합니다. 테스트, 빌드와 DMG 검증이 끝나면 스크립트가 `main`과 새 버전 태그를 함께 전송합니다.
4. [GitHub Actions](https://github.com/jieumprj/FileJieum/actions/workflows/release.yml)가 태그의 소스로 다시 빌드한 DMG와 SHA256.txt를 GitHub Releases에 게시합니다.
5. 릴리스 스크립트는 GitHub에 게시된 두 파일을 내려받아 검증하고, 배포 Mac에서 서명한 `Updates/latest.json`을 main에 푸시합니다. GitHub 게시 후 중단되면 같은 소스에서 `Scripts/publish-update.sh`를 실행해 이 단계만 재개할 수 있습니다. 태그만 직접 푸시한 경우에도 이 단계가 필요합니다.

서명 키는 배포 Mac의 `~/Library/Application Support/FileJieum Release/signing.key`에 있습니다. 이 파일은 Git이나 앱에 포함하지 않고 별도의 안전한 장소에 백업하세요. 분실하면 기존 앱이 새 키로 서명한 업데이트를 받지 못합니다.

일반 커밋을 `main`에 푸시해도 릴리스는 생성되지 않습니다. 이미 공개한 태그는 유지하고 변경이 필요하면 새 버전을 발행합니다.

태그만 있고 배포가 시작되지 않았다면 GitHub Actions의 **FileJieum Release → Run workflow**에서 기존 태그를 지정하세요. Git으로 재요청할 때는 `git push origin main:refs/heads/release/v0.1`처럼 해당 버전의 배포 브랜치를 만듭니다. 두 방식 모두 지정한 태그의 소스를 빌드하며 기존 릴리스를 덮어쓰지 않습니다.

## 테스트

`Scripts/test-update.sh /path/to/old/FileJieum.app`은 이전 버전을 임시 폴더에 복사하고 실제 GitHub 업데이트를 적용한 뒤 복사본을 검사합니다.

로그인한 데스크탑 세션에서 `Scripts/test.sh`를 실행합니다. 테스트용 동영상 생성에만 ffmpeg가 필요합니다. 임시 홈 폴더와 독립된 설정 도메인을 사용합니다. 테스트 창과 각 보기의 캡처는 `.build`에 기록합니다. 별도 프로세스에서 내용을 추가하거나 같은 크기로 덮어쓰면서 크기 및 수정일 갱신을 확인합니다. NAS는 임시 폴더를 원격 볼륨으로 분류해 변경 알림 없이 생성, 수정, 이름 변경, 삭제를 확인합니다. 실제 서버 로그인, 다른 컴퓨터에서의 NAS 쓰기 및 외부 앱의 드롭 동작은 수동 검증 대상입니다.

## 내장 터미널

상단 터미널 버튼을 누르면 파일 목록 아래에 zsh가 열립니다. 가로 경계선을 위아래로 드래그해 터미널 높이를 조절할 수 있습니다. 앱 안의 모든 창과 탭이 같은 세션을 씁니다. 터미널을 열어 둔 채 오른쪽 위 분할 버튼으로 파일 목록을 나누거나 합칠 수 있습니다. 아래쪽 터미널 세션과 입력 중인 명령은 그대로 유지됩니다. 폴더 경로는 별도 소켓을 통해 NUL로 구분해 전달합니다. `Resources/Shell/.zshrc`에 등록한 ZLE 위젯이 프롬프트에서만 경로를 읽고 `builtin cd`를 실행합니다. 시스템 사용자 설정 파일은 수정하지 않습니다.

`TerminalSession.swift`에서 PTY와 프로세스를, `TerminalPanel.swift`에서 화면을 관리합니다. 터미널 표시는 앱에 포함한 xterm.js 6.0.0을 사용합니다. [MIT 라이선스](Resources/Terminal/LICENSE)가 배포본에 포함됩니다. 표준 프로필은 Monaco Regular 12pt, 17포인트 줄 높이입니다. 테스트는 별도 홈과 클립보드에서 진행하며 WebKit 조합 입력과 마우스 드래그 이벤트를 재현합니다.

## 목록과 경로

폴더는 모든 정렬 기준과 방향에서 파일 위에 표시됩니다. 폴더별 정렬 열과 방향, 전체 목록에 적용되는 각 열의 너비는 macOS 사용자 설정에 기록합니다. 원본 폴더에는 설정 파일을 만들지 않습니다. 상단의 텍스트 경로에서 상위 폴더를 누르면 이동하고 현재 폴더를 누르면 경로 입력 창이 열립니다.

## 자동 갱신

각 목록은 현재 폴더를 독립적으로 관찰합니다. 로컬 볼륨은 디렉터리 변경 알림과 파일 단위 FSEvents를 함께 사용합니다. 네트워크 볼륨은 약 3초마다 백그라운드에서 바로 아래 항목의 이름, 폴더 여부, 크기, 수정일을 대조합니다. 서버와 macOS 캐시, 네트워크 상태에 따라 표시 시점은 달라집니다. 검사 중에 다음 검사 시간이 오면 중복 요청을 건너뜁니다.

## 네트워크 검색

왼쪽 네트워크 또는 ⇧⌘K로 네트워크 보기를 엽니다. Bonjour의 SMB·AFP 서비스와 같은 IPv4 서브넷에서 WS-Discovery에 응답하는 Windows 컴퓨터, 현재 연결된 공유 폴더를 합쳐 표시합니다. 컴퓨터 이름을 확인하지 못하면 IP 주소를 표시합니다. 공유 폴더를 열 때는 macOS의 NetFS 연결 창을 사용합니다. 자동 검색을 지원하지 않거나 멀티캐스트가 차단된 환경에서는 ⌘K로 직접 연결할 수 있습니다.

왼쪽 네트워크를 펼치면 연결된 SMB 서버의 전체 공유 폴더가 트리에 나타납니다. 다른 서버는 해당 서버를 펼칠 때 조회합니다. 한 창의 트리와 양쪽 목록은 같은 검색 결과와 진행 중인 요청을 공유합니다.

SMB 서버를 더블클릭하면 macOS의 `smbutil view -N`으로 해당 서버의 디스크 공유를 읽어 전용 화면에 표시합니다. 숨겨진 공유와 프린터는 제외합니다. 이미 연결된 폴더는 마운트 경로로 열고, 새로 선택한 공유 폴더만 NetFS로 연결합니다. 조회가 실패해도 연결된 폴더는 유지되며 ‘연결 옵션…’에서 macOS 인증 창을 열 수 있습니다.

테스트는 예시 WS-Discovery 응답과 가상 기기 목록으로 검색 결과 처리, 중복 제거, 필터, 공유 폴더 이동과 탐색 이력을 검증합니다. 실제 네트워크의 기기 검색과 로그인은 별도로 확인해야 합니다.

## 주요 구성

- `NetworkCatalog.swift`, `NetworkDiscovery.swift`, `WindowsDiscovery.swift`, `NetworkList.swift`, `ServerShares.swift`에서 컴퓨터 검색과 공유 폴더 목록을 관리합니다.
- `Sidebar.swift`에서 폴더 계층, 즐겨찾기, 마운트된 볼륨을 표시합니다.
- `Browser.swift`와 `Pane.swift`에서 분할, 탐색 이력, 표시 모드, 정렬, 비교와 드래그를 관리합니다.
- `Files.swift`, `DirectoryWatch.swift`, `Actions.swift`에서 파일 작업, 변경 감지, 실행 취소와 NetFS 연결을 처리합니다.
- `Preview.swift`에서 Markdown, PDFKit, ImageIO, AVKit 및 시스템 미리보기를 연결합니다.
