# Magic Mouse Silence Click

[![Latest Release](https://img.shields.io/github/v/release/sanghyun1128/magic-mouse-silence-click?label=Release&color=blue)](https://github.com/sanghyun1128/magic-mouse-silence-click/releases/latest)
[![CI](https://github.com/sanghyun1128/magic-mouse-silence-click/actions/workflows/ci.yml/badge.svg)](https://github.com/sanghyun1128/magic-mouse-silence-click/actions/workflows/ci.yml)
[![Platform](https://img.shields.io/badge/macOS-14.0%2B-black?logo=apple)](https://github.com/sanghyun1128/magic-mouse-silence-click)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](./LICENSE)

매직트랙패드(Magic Trackpad)의 **탭하여 클릭하기(Tap to click)** 옵션처럼, **Apple Magic Mouse**에서도 물리 버튼을 딸깍 누르지 않고 표면을 가볍게 터치(탭)하는 것만으로 클릭되게 해 주는 초경량 무소음 macOS 메뉴바 프로그램입니다.

복잡한 설정 창 없이 **설치 후 바로 작동**하며, macOS 기본 마우스 설정(보조 클릭 좌/우)과 가운데 스크롤·순정 제스처가 그대로 유지됩니다.

---

## 배포 및 다운로드 링크

- **최신 앱 바로 다운로드 (`.zip`)**: [**MagicMouseSilenceClick-macos.zip 다운로드**](https://github.com/sanghyun1128/magic-mouse-silence-click/releases/latest/download/MagicMouseSilenceClick-macos.zip)
- **릴리즈 노트 & 버전별 다운로드**: [https://github.com/sanghyun1128/magic-mouse-silence-click/releases](https://github.com/sanghyun1128/magic-mouse-silence-click/releases)
- **GitHub 저장소**: [https://github.com/sanghyun1128/magic-mouse-silence-click](https://github.com/sanghyun1128/magic-mouse-silence-click)

---

## 설치 방법

### 방법 1. Homebrew로 설치 (권장)

터미널에서 아래 명령어를 실행하면 `/Applications/MagicMouseSilenceClick.app` 설치와 실행이 한 번에 완료됩니다.

```bash
brew tap sanghyun1128/magic-mouse-silence-click https://github.com/sanghyun1128/magic-mouse-silence-click.git
brew trust sanghyun1128/magic-mouse-silence-click
brew install --cask magic-mouse-silence-click
open -a MagicMouseSilenceClick
```

> **💡 `Refusing to load cask ... from untrusted tap` 오류가 뜰 경우**
> 최신 Homebrew(7.x 이상)는 공식 저장소 외 외부 Tap을 처음 사용할 때 신뢰 확인을 요구합니다.
> 위의 `brew trust sanghyun1128/magic-mouse-silence-click` (또는 `brew trust --cask sanghyun1128/magic-mouse-silence-click/magic-mouse-silence-click`) 명령을 먼저 실행해 신뢰 등록을 해 주면 정상 설치됩니다. (`brew trust` 명령이 없는 구버전 Homebrew에서는 해당 줄을 생략하면 됩니다.)

업데이트 및 제거도 표준 `brew` 명령으로 관리할 수 있습니다:

```bash
# 최신 버전으로 업데이트
brew update && brew upgrade --cask magic-mouse-silence-click

# 삭제
brew uninstall --cask --zap magic-mouse-silence-click
```

> **참고 (CLI / `brew services` 방식)**: 소스 빌드 Formula로 설치하고 싶다면 `brew install sanghyun1128/magic-mouse-silence-click/magic-mouse-silence-click && brew services start magic-mouse-silence-click` 도 지원합니다.

### 방법 2. 직접 다운로드(`.zip`)로 설치

1. [**최신 MagicMouseSilenceClick-macos.zip**](https://github.com/sanghyun1128/magic-mouse-silence-click/releases/latest/download/MagicMouseSilenceClick-macos.zip) 파일을 다운로드하여 압축을 풉니다.
2. `MagicMouseSilenceClick.app`을 **응용 프로그램(`/Applications`)** 폴더로 옮깁니다.
3. 오픈소스 무료 배포 앱이므로 최초 실행 시 macOS 보안 확인 창이 뜨면 아래 명령을 한 번 실행하거나(또는 `시스템 설정 > 개인정보 보호 및 보안 > 확인 없이 열기`), 앱을 실행합니다:
   ```bash
   xattr -dr com.apple.quarantine /Applications/MagicMouseSilenceClick.app
   open -a MagicMouseSilenceClick
   ```
   *(Homebrew Cask로 설치하면 위 과정이 자동으로 처리됩니다.)*

---

## 손쉬운 사용(Accessibility) 권한 허용 방법 (최초 1회)

macOS 보안 정책상 가상의 마우스 클릭 이벤트를 전달하려면 **손쉬운 사용(Accessibility)** 권한 허용이 반드시 필요합니다.

### 1. 권한 허용 순서

1. **설정 창 열기** (아래 3가지 중 편한 방법 사용)
   - 앱 첫 실행 시 뜨는 권한 안내 팝업에서 **`시스템 설정 열기`** 버튼 클릭
   - 또는 화면 우측 상단 메뉴바의 **`⚠️` 아이콘 클릭 → `⚠️ 손쉬운 사용 권한 허용하기...`** 클릭
   - 또는 직접 **`(애플 메뉴) > 시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용`** 으로 이동 (터미널에서 아래 명령으로 바로 열 수도 있습니다):
     ```bash
     open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
     ```
2. **스위치 켜기**
   - 목록에서 **`Magic Mouse Silence Click`** (또는 `MagicMouseSilenceClick`) 오른쪽의 **토글 스위치를 켭니다(ON)**.
   - Touch ID(지문) 또는 Mac 로그인 암호를 입력해 승인합니다.
3. **활성화 확인**
   - 스위치를 켜는 **즉시 앱을 재시작할 필요 없이** 상단 메뉴바 아이콘이 마우스 모양(`🖱️`)으로 바뀌며 `● 매직마우스 연결됨 (터치 클릭 활성)` 상태가 됩니다.
   - **로그인 시 자동 실행**도 첫 실행 시 기본 활성화됩니다.

### 2. 목록에 앱이 보이지 않거나 업데이트 후 작동하지 않을 때

- **목록에 `Magic Mouse Silence Click`이 없을 때**
  - `손쉬운 사용` 목록 아래쪽의 **`+` 버튼** 클릭 → **`응용 프로그램(Applications)`** 폴더 이동 → **`MagicMouseSilenceClick.app`** 선택 후 **`열기`** 를 누르면 추가됩니다.
- **업데이트(`brew upgrade`) 또는 재설치 후 스위치는 켜져 있는데 터치 클릭이 안 될 때**
  - 무료 배포(Ad-hoc 서명) 특성상 앱이 새 버전으로 교체되면 macOS가 이전 버전의 권한 기록과 다른 앱으로 판단할 수 있습니다.
  - `손쉬운 사용` 목록에서 `Magic Mouse Silence Click`을 선택하고 아래 **`-` 버튼으로 제거한 뒤 다시 추가**하거나, 터미널에서 아래 두 줄을 실행해 권한을 초기화한 뒤 다시 스위치를 켜 주세요:
    ```bash
    tccutil reset Accessibility io.github.sanghyun1128.magic-mouse-silence-click
    open -a MagicMouseSilenceClick
    ```

---

## 주요 특징 및 오작동 방지 설계

매직마우스는 트랙패드와 달리 손가락을 표면에 얹어 두고 책상 위에서 본체를 움직이기 때문에 정교한 오클릭 방지가 필수입니다. 본 프로그램은 아래 8가지 보호 로직을 기본 내장하고 있습니다.

| 상황 / 제스처 | 동작 방식 |
| :--- | :--- |
| **보조 클릭 (우클릭 / 좌클릭)** | `시스템 설정 > 마우스 > 보조 클릭`(`오른쪽 클릭` / `왼쪽 클릭` / `끔`)을 실시간 감지하여 좌·우 탭 영역을 자동으로 구분합니다. |
| **가운데 스크롤 & 좌우 스와이프** | 터치 프레임을 가로채지 않고 패시브로 관찰하므로 순정 120Hz 스크롤·한 손가락 페이지 쓸어넘기기가 지연 없이 작동하며, 표면 이동이 `2.2mm`를 넘거나 스크롤 이벤트가 발생하면 클릭하지 않습니다. |
| **관성 스크롤 멈추기 터치** | 화면이 관성 스크롤로 내려가는 도중 스크롤을 멈추려고 마우스를 톡 건드릴 때 커서 아래 링크가 잘못 클릭되지 않습니다. |
| **손가락 올려놓기 (Resting)** | `220ms` 이상 머무른 손가락을 뗄 때는 클릭되지 않습니다. 또한 한 손가락을 가만히 올려둔 채 반대쪽 손가락만 가볍게 탭해 좌/우 클릭하는 동작도 지원합니다. |
| **옆면 그립 & 손바닥(Palm) 무시** | 마우스를 쥐는 좌우 모서리(`x < 0.06`, `x > 0.94`), 뒤쪽 손바닥 영역(`y < 0.20`), 표면 위 `1~2mm` 호버링(Hover) 손가락은 무시합니다. |
| **마우스 본체 이동** | 마우스를 책상 위에서 움직이거나 들어 옮기는 동안(`커서 이동 > 8px`) 닿은 터치는 클릭으로 처리하지 않습니다. |
| **물리 버튼 클릭 & 드래그** | 실제로 마우스를 딸깍 눌러 클릭하거나 드래그할 때 가상 탭 클릭이 중복 발생하지 않습니다. |
| **멀티핑거 제스처 & 매직트랙패드** | 두 손가락 이중 탭(Mission Control)·전체 화면 앱 전환 스와이프 시 클릭을 억제하며, 내장 트랙패드나 외장 **매직트랙패드**에는 전혀 간섭하지 않고 오직 **매직마우스**만 감지합니다. |

또한 **더블 탭·트리플 탭**(Finder 폴더 열기, 텍스트 단어/문단 선택)과 **`⌘`·`⇧`·`⌥`·`⌃` + 탭**(새 탭에서 링크 열기 등), **블루투스 재연결 및 잠자기 복귀 시 자동 재연결**을 모두 지원합니다.

---

## 로컬에서 직접 빌드 및 개발

- 요구 사항: macOS 14.0 (Sonoma) 이상, Xcode 또는 Command Line Tools (`Swift 5.10+`)

```bash
# 단위 테스트 실행
make test

# 서명된 .app 번들 및 배포용 .zip 생성 (dist/)
make app

# 로컬 Homebrew Tap을 통해 현재 Mac에 즉시 설치
make brew-install

# 연결된 매직마우스 대수·보조 클릭 모드·권한 상태 확인
make status
```

## 라이선스

[MIT License](./LICENSE) © 이상현 ([sanghyun1128](https://github.com/sanghyun1128))
