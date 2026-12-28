<p align="center">
  <img src="assets/app-icon.png" alt="Magic Mouse Silence Click" width="128" height="128" />
</p>

<h1 align="center">Magic Mouse Silence Click</h1>

<p align="center">
  <a href="https://github.com/sanghyun1128/magic-mouse-silence-click/releases/latest"><img src="https://img.shields.io/github/v/release/sanghyun1128/magic-mouse-silence-click?label=Release&color=blue" alt="Latest Release" /></a>
  <a href="https://github.com/sanghyun1128/magic-mouse-silence-click/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/sanghyun1128/magic-mouse-silence-click/ci.yml?branch=main&label=CI" alt="CI" /></a>
  <a href="https://github.com/sanghyun1128/magic-mouse-silence-click"><img src="https://img.shields.io/badge/macOS-14.0%2B-black?logo=apple" alt="Platform" /></a>
  <a href="./LICENSE"><img src="https://img.shields.io/badge/License-MIT-green.svg" alt="License: MIT" /></a>
</p>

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
3. 응용 프로그램에서 앱을 실행합니다. v0.1.4부터 공식 ZIP과 Homebrew Cask는 Developer ID 서명과 Apple 공증을 거친 앱을 제공합니다.

---

## 권한 허용 방법 (최초 1회 — 손쉬운 사용 / 시스템 및 앱 보호 기능 오버라이드)

macOS 보안 정책상 마우스 클릭 이벤트를 모든 화면에 전달하려면 최초 1회 시스템 제어 권한 허용이 필요합니다.
*(최신 macOS 27 이상에서는 기존 **손쉬운 사용** 권한 메뉴 이름이 **`시스템 및 앱 보호 기능 오버라이드`** 로 변경되어 열리며 정상입니다.)*

### A. 최신 macOS (`시스템 및 앱 보호 기능 오버라이드` 창이 열릴 때)

마우스 클릭은 Finder·바탕화면·브라우저 등 모든 앱 위에서 작동해야 하므로 특정 앱만 지정하는 `앱 선택`이 아니라 **전체 제어(오버라이드)** 로 허용해야 합니다.

1. 열린 **`시스템 설정 > 개인정보 보호 및 보안 > 시스템 및 앱 보호 기능 오버라이드`** 화면에서:
   - 목록에 `Magic Mouse Silence Click`이 이미 있으면 클릭해 들어가 **`Mac 전체 및 모든 앱 제어`** 스위치를 켭니다.
   - 목록에 없으면 아래 **`+`** 버튼 → **`최근 요청`** 의 `Magic Mouse Silence Click`(또는 `앱 선택…` → `/Applications/MagicMouseSilenceClick.app`) 선택 → **`시스템 보호 기능 오버라이드`** 를 누릅니다.
2. **"계속하려면 이 앱이 수행할 수 있는 작업을 검토하십시오"** 확인 창이 뜨면, 표시되는 경고 검토 항목들 오른쪽의 **`확인` 버튼을 전부 다 눌러** 모두 `허용됨` 상태로 바꿉니다:
   - `Mac, 앱 및 설정 제어` → **`확인`**
   - `모든 활동 읽기 및 모니터링` → **`확인`**
   - `사용자의 모든 데이터 읽기, 변경, 삭제 및 내보내기` → **`확인`**
   - `방문 기록 보기 및 사용자 본인처럼 웹사이트 브라우징` → **`확인`**
   - `‘가려진 항목’ 및 ‘최근 삭제된 항목’ 사진 보기` → **`확인`**
   > *(위 항목들은 개별 선택 권한이 아니라 macOS 27이 마우스 클릭 제어 유틸리티에 공통으로 요구하는 필수 경고 확인 체크리스트입니다. 항목을 **모두 `확인`** 해야 하단 허용 버튼이 활성화되며, 본 앱은 마우스 터치 좌표와 클릭 이벤트 외의 개인 데이터에 일절 접근하지 않습니다.)*
3. 모든 항목을 확인해 하단의 **`‘시스템 및 앱 보호 기능 오버라이드’ 허용`** 버튼이 활성화되면 클릭하고 Touch ID(지문) 또는 암호로 승인합니다.
4. 목록의 상태가 **`전체 Mac 및 모든 앱 제어`** 로 표시되면 즉시 메뉴바 아이콘이 마우스 모양(`🖱️`)으로 활성화되며 앱 재시작 없이 바로 작동합니다.

### B. 이전 macOS (`손쉬운 사용` 창이 열릴 때 — macOS 14 ~ 26)

1. **`시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용`** 화면에서 **`Magic Mouse Silence Click`** 오른쪽 **토글 스위치를 켭니다(ON)** (목록에 없으면 `+` 버튼으로 `/Applications/MagicMouseSilenceClick.app` 추가).
2. Touch ID 또는 Mac 암호로 승인하면 즉시 활성화됩니다.

### C. 업데이트(`brew upgrade`) 또는 재설치 후 작동하지 않을 때

- v0.1.2 이하에서 정식 서명 버전으로 처음 전환할 때 권한을 다시 승인해야 할 수 있습니다. 직접 빌드하거나 Homebrew Formula로 설치한 앱은 임시 서명을 사용합니다.
- 설정 목록에서 `Magic Mouse Silence Click`의 접근 권한을 제거(`-` 버튼 또는 `접근 권한 제거`)한 뒤 다시 추가하거나, 터미널에서 아래 두 줄로 권한을 초기화한 뒤 다시 허용해 주세요:
  ```bash
  tccutil reset Accessibility io.github.sanghyun1128.magic-mouse-silence-click
  open -a MagicMouseSilenceClick
  ```

---

## 메뉴 막대 아이콘 숨기기와 설정 다시 열기

앱 메뉴에서 **메뉴 막대에 아이콘 표시**를 해제하고 **숨기기**를 누르세요. 터치 클릭은 계속 작동하며 다음 실행에도 표시 설정이 유지됩니다.

아이콘이 숨겨진 상태에서 Spotlight나 Finder로 실행 중인 **MagicMouseSilenceClick**을 다시 열면 마우스 포인터 위치에 설정 메뉴가 뜹니다. 앱이 종료된 상태라면 먼저 실행한 뒤 한 번 더 여세요. **메뉴 막대에 아이콘 표시**를 다시 선택하면 아이콘이 돌아옵니다.

## 최근 24시간 터치 로그

기본으로 켜져 있는 **터치 로그 기록 (앱 이름 포함)**을 해제하면 새 기록이 중지됩니다. 앱 메뉴에서 **최근 24시간 터치 로그 열기…**를 선택하면 `~/Library/Logs/MagicMouseSilenceClick/`이 열립니다. 터치 클릭이 켜져 있는 동안 접촉마다 한 줄씩 기록합니다. 시각은 접촉 종료를 처리한 현지 시각이며 앱 이름은 접촉 시작 시점의 활성 앱입니다. 다른 앱의 창을 클릭해 전환한 경우에는 이전 앱 이름으로 남을 수 있습니다.

- `leftClick#1`, `rightClick#2`는 인식한 버튼과 연속 클릭 횟수입니다. 해당 앱이 실제로 클릭을 처리했는지는 알 수 없습니다. 클릭 전 커서 이동, 물리 입력, 권한 부족이나 이벤트 생성 실패는 `clickFailed`로 따로 기록합니다.
- `gripOrPalm`, `rest`, `anchorDrift`, `jointLift`, `contactSwap`은 각각 그립·손바닥, 오래 올려둔 손가락, 받친 손가락의 이동, 동시 이탈, 접촉 교체로 판단한 경우입니다.
- `durationMs`는 접촉 시간, `surface`는 마우스 표면의 접촉 시작점, `travelMM`은 시작점에서 가장 멀리 이동한 거리, `cursorDelta`는 커서의 최대 이동량입니다.

로그는 Mac에만 보관하며 창 제목, 키 입력, 화면 좌표는 기록하지 않습니다. 앱 실행 중 5분마다 24시간이 지난 기록을 정리하며, 종료 중에 만료된 기록은 다음 실행 때 정리합니다.

## 주요 특징 및 오작동 방지 설계

매직마우스는 트랙패드와 달리 손가락을 표면에 얹어 두고 책상 위에서 본체를 움직이기 때문에 정교한 오클릭 방지가 필수입니다. 본 프로그램은 아래 8가지 보호 로직을 기본 내장하고 있습니다.

| 상황 / 제스처 | 동작 방식 |
| :--- | :--- |
| **보조 클릭 (우클릭 / 좌클릭)** | `시스템 설정 > 마우스 > 보조 클릭`(`오른쪽 클릭` / `왼쪽 클릭` / `끔`)을 실시간 감지하여 좌·우 탭 영역을 자동으로 구분합니다. |
| **가운데 스크롤 & 좌우 스와이프** | 터치 프레임을 가로채지 않고 패시브로 관찰하므로 순정 120Hz 스크롤·한 손가락 페이지 쓸어넘기기가 지연 없이 작동하며, 표면 이동이 `2.2mm`를 넘거나 스크롤 이벤트가 발생하면 클릭하지 않습니다. |
| **관성 스크롤 멈추기 터치** | 화면이 관성 스크롤로 내려가는 도중 스크롤을 멈추려고 마우스를 톡 건드릴 때 커서 아래 링크가 잘못 클릭되지 않습니다. |
| **손가락 올려놓기 (Resting)** | `220ms`보다 오래 머무른 손가락을 뗄 때는 클릭되지 않습니다. 또한 한 손가락을 가만히 올려둔 채 반대쪽 손가락만 가볍게 탭해 좌/우 클릭하는 동작도 지원합니다. |
| **옆면 그립 & 손바닥(Palm) 무시** | 마우스를 쥐는 좌우 가장자리(양쪽 6%씩, 앞쪽으로 갈수록 3%까지 축소), 뒤쪽 손바닥 영역(`y < 0.20`), 표면 위 `1~2mm` 호버링(Hover) 손가락은 무시합니다. |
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

# 로컬 테스트용 임시 서명 .app 번들 및 .zip 생성 (dist/)
make app

# 로컬 Homebrew Tap을 통해 현재 Mac에 즉시 설치
make brew-install

# 연결된 매직마우스 대수·보조 클릭 모드·권한 상태 확인
make status
```

## 라이선스

[MIT License](./LICENSE) © 이상현 ([sanghyun1128](https://github.com/sanghyun1128))
