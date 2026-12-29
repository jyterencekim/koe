# macOS KakaoTalk 오픈채팅 UI/UX Accessibility Hierarchy

macOS 카카오톡(`com.kakao.KakaoTalkMac`)의 오픈채팅방에서 **참여자 목록**, **일정(`Schedule`) 목록**, **일정 상세(`Details`: 작성자·상태·참석/불참 명단·댓글)** 및 **Talk Board(게시판)**의 실제 Accessibility(`AXUIElement`) 트리 구조와 UX 동작 특성을 정리한 레퍼런스입니다.

Swift(`ApplicationServices`), Python(`pyobjc`), Hammerspoon 등 어떤 도구로 재구현하더라도 아래 계층과 주의사항을 그대로 참고할 수 있습니다.

> [!NOTE]
> - **검증 일자**: `2026-12-29`
> - **KakaoTalk 버전**: `26.11.0` (build `2014`, `com.kakao.KakaoTalkMac`)
> - **macOS 버전**: `27.3.1` (Build `26C91`, `arm64`)
> - **비고**: 본 문서의 닉네임·일정명·댓글 예시는 모두 익명화된 예시 값이며, 영문 UI에서 확인 후 한/영/일 등 타 로케일에서도 동작하는 **비의존 식별자** 중심으로 정리했습니다.

---

## 1. 개요 및 접근성 전제조건

### 필수 권한 및 속성
- **Bundle ID**: `com.kakao.KakaoTalkMac`
- **권한**: `AXIsProcessTrusted() == true` (`시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용`)
- **확장 접근성 플래그**: 앱(`AXUIElementCreateApplication(pid)`) **및** 개별 웹뷰 창(`Talk Board` 등)에 아래 두 속성을 모두 `true`로 설정해야 내부 `AXWebArea`가 열립니다.
  - `AXManualAccessibility = true`
  - `AXEnhancedUserInterface = true`
- **메시징 타임아웃**: `AXUIElementSetMessagingTimeout(axApp, 3.0)` 권장 (응답 지연 시 무한 대기 방지).

### 창(Window) 식별 기준

| 창 종류 | `AXTitle` | `AXSubrole` | `AXIdentifier` | 대략 크기 | 비고 |
|---|---|---|---|---|---|
| 메인 창 | `"KakaoTalk"` | `AXStandardWindow` | `"Main Window"` | `756x949` | 시맨틱 ID (`friends`, `chatrooms`, `more`) 사용 |
| 오픈채팅방 창 | `"<채팅방명>"` | `AXStandardWindow` | `_NS:*` | `588x949` | 헤더에 참여자 수 버튼, `≡` 메뉴 버튼 |
| 일정 목록 / 일정 상세 창 | `""` (빈 문자열) | `AXStandardWindow` | `_NS:*` | `340x812` | 목록과 상세가 **동일 창 내에서 푸시 전환**됨 |
| Talk Board(게시판) 창 | `"<채팅방명>"` | `AXStandardWindow` | `""` | `960x688` | `WKWebView` 기반, 고정 게시글만 포함 (일정 없음) |

> [!WARNING]
> `_NS:17`, `_NS:145`, `_NS:108`, `_NS:18` 같은 자동 생성 `_NS:*` `AXIdentifier` 값은 앱 버전이나 빌드/실행 시점에 따라 바뀔 수 있습니다. 반면 **`Main Window`, `friends`, `chatrooms`, `more` 같은 시맨틱 ID**와 **내부 에셋명(`AXImage desc`)**은 안정적입니다.

---

## 2. 기능별 마우스 무간섭 가능 여부 요약표

| 추출 대상 | 진입 경로 | 주요 AX 컨테이너 | `AXPress` 지원 | 마우스/포커스 필요 | 가상화/스크롤 | 주의사항 |
|---|---|---|---|---|---|---|
| 참여자 목록 | 오픈채팅 헤더 참여자 수 버튼 | 버튼 하위 `AXPopover` → `AXTable` | **지원** | 불필요 | 전체 행 즉시 노출 (`kAXRowsAttribute`) | 하단 8px 빈 스페이서 행 1개 포함 |
| 일정 목록 | 헤더 `≡` 메뉴 → `Schedule` 항목 | 별도 `AXWindow(title="")` → `AXTable` | **지원** | 불필요 | 전체 행 즉시 노출 (상단 스크롤 시 과거 월 추가 로드) | 상단 고정 월 헤더 오버레이, `Today`/`오늘` 라벨 |
| 일정 상세 (메타데이터/댓글) | 일정 목록 행 더블클릭 | 동일 창 푸시 뷰 → `AXTable` | **미지원** (`acts=[]`) | **진입 시 필요** (이미 열린 창 읽기는 불필요) | 댓글 포함 대부분 즉시 노출 | `postToPid` 마우스/키보드 무시됨 |
| 참석 / 불참 명단 팝오버 | 상세 `Row 0`의 `arrowdown` 확장기 | `AXImage(arrowdown)` 하위 `AXPopover` → `AXTable` | **미지원** | **열기 시 필요** (닫기 `AXCancel`은 무간섭) | 행 수 적으면 즉시 노출, 많으면 `AXScrollBar` 폴백 | 상단 RSVP 버튼 오클릭 방지 필수 |
| Talk Board(게시판) | 헤더 `≡` 메뉴 → `Talk Board` 항목 | `AXWindow(960x688)` → `AXWebArea` | **지원** | 불필요 | 웹 스크롤 | 창 단위 `AXManualAccessibility=true` 필수, 일정 미포함 |

---

## 3. 로케일 비의존(Locale-Independent) 식별 전략

한국어·영어·일본어 등 **카카오톡 UI 언어가 바뀌어도 깨지지 않도록**, 번역되는 텍스트 대신 **① 절대/상대 자식 인덱스, ② 비번역 이미지 에셋명(`AXImage desc`), ③ 창 기준 상대 좌표(`x_rel`, `y_rel`) 및 요소 크기**를 우선 사용합니다.

*(참고: `x_rel = element.minX - window.minX`, `y_rel = element.minY - window.minY`)*

| 대상 요소 | 로케일 의존 텍스트 (깨질 수 있음) | 로케일 비의존 식별자 (권장) | 신뢰도 및 예외 참고 |
|---|---|---|---|
| **메인 창 / 탭** | `"Chats"`, `"Friends"`, `"More"` | `AXIdentifier == "Main Window"`, 탭 버튼 `id="friends"`, `"chatrooms"`, `"more"` | 매우 높음 (시맨틱 ID) |
| **오픈채팅 참여자 수 버튼** | `"Friends 104"` / `"대화상대 104"` | 채팅창 직계 `AXButton` 중 **`AXDescription`이 순수 숫자(`^\d+$`)**이고 헤더 영역(`y_rel ≈ 60`, `h ≈ 17`)에 있는 버튼 | 매우 높음 (숫자만 들어 있음) |
| **오픈채팅 `≡` 메뉴 버튼** | `desc="Menu"` / `"메뉴"` | 헤더 행(`y_rel ≈ 43`, `32x32`)의 **가장 오른쪽 `AXButton` (`maxX`)** | 매우 높음 (검색·보이스·스레드·메뉴 중 맨 우측 고정) |
| **`AXMenu` 내 `Schedule` / `Talk Board`** | `"Schedule"`/`"일정"`, `"Talk Board"`/`"게시판"` | `AXMenu` 안에서 **유일하게 서브메뉴(`children.count == 1`, `AXMenu`)를 가진 `AXMenuItem`**(= Chatroom Archives)의 인덱스 `k` 기준:<br>• `k + 1` = Notice(공지)<br>• `k + 2` = Poll(투표)<br>• **`k + 3` = Schedule(일정)** *(오픈채팅 전체 메뉴 절대 인덱스 `[5]`)*<br>• **`k + 4` = Talk Board(게시판)** *(절대 인덱스 `[6]`)* | 높음 (`1:1`·일반 단톡·오픈채팅별로 앞쪽 항목이 달라질 수 있으므로 절대 `[5]`보다 **상대 앵커 `k + 3` / `k + 4`**가 안전) |
| **참여자 팝오버 행 / 스페이서** | — | `AXTable` rows `[0 ..< N]` (`h ≈ 52`), 마지막 row `[N]` (`h ≈ 8`, 빈 셀) | 매우 높음 |
| **참여자 배지 (방장/부방장/본인)** | — | 비번역 에셋명 `AXImage desc`:<br>• `badge openchat king` = 방장<br>• `badge openchat staff` = 부방장<br>• `badge openchat profile` = 오픈프로필<br>• 접두사 `badge me` (`badge me en`, `badge me ko` 등) = 본인 | 매우 높음 (`badge me *`만 로케일 접미사가 붙으므로 **접두사 매칭**) |
| **일정 창 모드 판별 (목록 vs 상세)** | `"Details"` / `"상세"` | **동일한 `title=""`, `340x812` 창 기준**:<br>• **목록 뷰**: 직계 `AXScrollArea` **`1개`**, `children[0]` = `28x28` 프로필 버튼, `children[1]` = 방 제목 `AXStaticText`<br>• **상세 뷰**: 직계 `AXScrollArea` **`2개`**(본문 테이블 + 하단 댓글 입력창), `children[0]` = `24x24` 뒤로가기 `AXButton`(`AXPress`) | 매우 높음 (언어 무관) |
| **일정 목록: 하단 보관 안내 행** | `"Expiry Date for Posts"` | `AXImage(desc="common icon alert dark")` 포함 행 | 매우 높음 (비번역 에셋) |
| **일정 목록: 여백 행 / 월 헤더 행** | `"December 2026"` / `"2026년 12월"` | • 여백 행: `AXCell.children.count == 0` (`h ≈ 21`)<br>• 월 헤더 행: `AXCell.children.count == 1` (`h ≈ 32`, `x_rel ≈ 19`) | 매우 높음 |
| **일정 목록: 날짜 열 vs 내용 열** | `"Monday"`, `"Today"`, `"오늘"`, `"今日"` | **`x_rel` 컬럼 좌표로 분리 (요일 사전 불필요!)**:<br>• **좌측 날짜 열 (`x_rel < 70`)**: 일 숫자(`^\d{1,2}$`, `h ≈ 29`) + 요일/상대일 텍스트(`h ≈ 16`, 어떤 언어든 허용)<br>• **우측 내용 열 (`x_rel >= 70`, 실측 `x_rel ≈ 99`)**: `y` 오름차순 `[0]` 제목(`h ≈ 18`), `[1]` 시간(`h ≈ 17`, 끝이 `~`/`-`이면 `[2]`까지 다일 종료 일시), `[마지막]` 선택 장소(`h ≈ 17`) | 매우 높음 (`Today`/`오늘`/일본어 `今日` 모두 자동 통과) |
| **상세 `Row 0`: 작성자 / 작성 시각** | — | `Row 0` `AXCell`의 `AXStaticText` 중 상단 `36x36` 프로필 우측 `[0]`=작성자, `[1]`=작성 시각 | 매우 높음 |
| **상세 `Row 0`: 상태 / 리마인더 줄** | `"Reminder: ..."` / `"The event has ended."` | 비번역 에셋 **`AXImage(desc="moim bubble icon votetime dark")`**와 **같은 `y` 대역**(`|midY - icon.midY| <= 6`)에 있는 `AXStaticText` | 매우 높음 (비번역 에셋) |
| **상세 `Row 0`: 제목·날짜·시간·장소** | — | `votetime.maxY` 아래 ~ RSVP 버튼(또는 `arrowdown.minY`) 사이의 `AXStaticText`를 `y` 오름차순으로 정렬:<br>`[0]` 제목(`h ≈ 19`), `[1]` 전체 날짜(`h ≈ 17`), `[2]` 시간(`h ≈ 17`), `[3]`(선택) 장소(`h ≈ 17`) | 매우 높음 |
| **상세 `Row 0`: RSVP 버튼 (클릭 금지)** | `"Attending"` / `"Not Attending"` | `Row 0` 내부 `AXButton` 중 **`h ≈ 34`, `w >= 70`**이며 나란히 배치된 2개 버튼(좌=참석, 우=불참) | 매우 높음 (오클릭 방지 가드를 **언어 무관 크기·위치**로 걸 수 있음) |
| **상세 `Row 0`: 참석/불참 확장기** | `"10 Attending"` / `"1 Not Attending"` | 비번역 에셋 **`AXImage(desc contains "moim view ico arrowdown")`**의 바로 왼쪽 같은 `y` 대역(`|midY| <= 12`, `xGap ∈ [-6, 36]`) `AXStaticText`에서 정수(`\d+`) 추출.<br>• 아이콘 **2개**: 좌(`minX` 작음)=참석, 우(`minX` 큼)=불참<br>• 아이콘 **1개**: 예외적으로 참석 0명·불참 ≥1명인 경우만 텍스트 키워드 보조 판별 | 매우 높음 (2개일 때 100% 언어 무관, 1개일 때만 보조 매칭 권장) |
| **상세 `Row 1` (좋아요 행 제외)** | — | `AXList(subrole=AXCollectionList)` 포함 && `AXTextArea` 없음 && `36x36` 프로필 버튼 없음 | 매우 높음 |
| **상세 `Rows 2+` (댓글 본문·첨부)** | — | `36x36` 프로필 `AXButton` + `AXStaticText[0]`(작성자) + `AXStaticText[1]`(시각) + `AXTextArea`(본문, 자식 `AXLink`가 URL) + 첨부 `AXImage`(`w > 20 && h > 20`; `h ≈ 2` 구분선 및 `17x17` `openchatProfileBadge*` 아이콘 제외) | 매우 높음 |

---

## 4. 오픈채팅방 창 (`AXWindow title="<채팅방명>"`)

```text
AXWindow (sub=AXStandardWindow, title="<채팅방명>")
├── AXScrollArea                        # 채팅 메시지 스크롤 영역
│   ├── AXTable                         # 채팅 메시지 행 목록
│   └── AXScrollBar
├── [공지 배너 영역]
│   ├── AXImage (desc="chatview banner Important")   # [비번역 에셋]
│   ├── AXStaticText (val="<공지 제목>")
│   └── AXStaticText (val="+4")
├── [헤더 영역]
│   ├── AXButton (desc="Profile")       # 방 프로필 (좌측, 40x40)
│   ├── AXStaticText (val="<채팅방명>") # 방 제목
│   ├── AXButton (desc="<N>", y_rel≈60, h≈17)  # [로케일 비의존: 순수 숫자 desc] 참여자 수 버튼
│   │   └── [열렸을 때] AXPopover ...
│   ├── AXButton (32x32)                # 검색 (좌→우 1번째)
│   ├── AXButton (32x32)                # 보이스룸 (좌→우 2번째)
│   ├── AXButton (32x32)                # 스레드 답장 (좌→우 3번째)
│   └── AXButton (32x32, maxX)          # [로케일 비의존: 헤더 최우측] ≡ 메뉴 버튼
│       └── AXMenu
│           ├── [0] AXMenuItem (Copy shared URL)
│           ├── [1] AXMenuItem (구분선, h≈11)
│           ├── [k=2] AXMenuItem (ch=1) → AXMenu     # [앵커: 유일한 서브메뉴 보유 항목]
│           ├── [k+1=3] AXMenuItem (Notice / 공지)
│           ├── [k+2=4] AXMenuItem (Poll / 투표)
│           ├── [k+3=5] AXMenuItem (Schedule / 일정)     # ✅ 일정 창 열기
│           ├── [k+4=6] AXMenuItem (Talk Board / 게시판) # 게시판 웹뷰 창 열기
│           └── ... (Leave chatroom, Report & Leave 등)
└── [하단 입력 영역 - 절대 클릭 금지]
    ├── AXScrollArea → AXTextArea
    ├── AXButton (전송)
    └── AXButton (전송 메뉴)
```

### `Menu` → `Schedule` 호출 특이사항
- `AXButton(최우측 Menu)`에 `AXPress`를 호출하면 반환 코드가 **`-25204`(`cannotComplete`)**로 올 수 있지만, 하위 `AXMenu`가 활성화(또는 갱신)되는 것은 정상 동작입니다.
- `AXMenu`가 이미 버튼 자식으로 붙어 있다면 `k+3` 항목(`Schedule` / `일정`)에 바로 **`AXPress`**만 호출해도 일정 창이 열립니다(마우스 미사용, 반환 코드 `0`).
- 만약 `AXMenuItem`이 아직 트리에 없다면 `Menu` 버튼에 `AXPress` 1회 후 ~200ms 대기 뒤 다시 찾으면 됩니다.

---

## 5. 참여자 목록 (`Friends <N>` → `AXPopover`)

별도 `AXWindow`가 아니라 **참여자 수 `AXButton`의 직접 자식 `AXPopover`**로 생성됩니다.

```text
AXButton (desc="<N>")
└── AXPopover
    ├── AXTextField (sub=AXSearchField)
    │   └── AXButton (search)
    ├── AXScrollArea
    │   ├── AXTable                     # rows = N + 1 (마지막은 8px 빈 스페이서 행)
    │   │   ├── AXRow [0..<N] (sub=AXTableRow, h≈52)
    │   │   │   └── AXCell
    │   │   │       ├── [0] AXButton (40x40, Profile)
    │   │   │       ├── [1] AXStaticText (val="<닉네임>")
    │   │   │       ├── [2] AXImage (desc="badge openchat king | staff | profile")  # [비번역 에셋, 선택]
    │   │   │       └── [3] AXImage (desc="badge me <locale>")                       # [접두사 "badge me"]
    │   │   └── AXRow [N] (sub=AXTableRow, h≈8)   # 빈 스페이서 행 (AXCell ch=0) → 제외
    │   └── AXScrollBar (settable=true)
    └── AXButton (Invite Friends)
```

### 배지(`AXImage desc`) → 역할/본인 매핑

| `AXImage` `desc` 패턴 | 의미 |
|---|---|
| `badge openchat king` / `host` / `owner` / `방장` | **방장** |
| `badge openchat staff` / `subhost` / `manager` / `부방장` | **부방장** |
| `badge openchat profile` | 일반 오픈채팅 프로필 (`멤버`) |
| 접두사 `badge me` (`badge me en`, `badge me ko` 등) / `나` | **`isMe = true`** (본인) |
| (배지 없음 또는 빈 `desc`) | 일반 `멤버` |

### 가상화 및 최적화 팁
- `kAXVisibleRowsAttribute`는 화면에 보이는 ~6행만 반환하지만, **`kAXRowsAttribute`는 104명 전체 행과 `AXStaticText`를 스크롤 없이 즉시 반환**합니다.
- 다른 버전에서 행이 비어 있을 때만 `AXScrollBar`(`kAXValueAttribute`, `0.0 → 1.0`)로 단계별 스크롤하며 **행 인덱스(`rowIndex`) 기준**으로 누적하면 동명이인(중복 닉네임)을 잘못 합치지 않습니다.
- 추출 후 참여자 수 버튼에 다시 `AXPress`를 보내면 팝오버가 깔끔하게 닫힙니다.

---

## 6. 일정 목록 창 (`Menu → Schedule`, `AXWindow title=""`)

```text
AXWindow (sub=AXStandardWindow, title="", size=340x812)
├── [0] AXButton (28x28, Profile)
├── [1] AXStaticText (val="<채팅방명>")      # 목록 뷰 헤더
├── [2] AXButton (34x34)                     # 우측 상단 버튼 (클릭 금지)
└── [3] AXScrollArea (창 내 유일한 ScrollArea → 목록 뷰 판별!)
    ├── AXTable                              # 월 헤더·여백·일정·하단 안내가 섞인 단일 컬럼 테이블
    │   ├── [행 유형 1] 월 헤더 행 (AXCell ch=1, h≈32, x_rel≈19)
    │   ├── [행 유형 2] 구분 여백 행 (AXCell ch=0, h≈21)
    │   ├── [행 유형 3] 날짜 첫 일정 행 (좌측 열 x_rel<70 + 우측 열 x_rel≈99)
    │   ├── [행 유형 4] 같은 날 추가 일정 행 (우측 열 x_rel≈99만 존재)
    │   └── [행 유형 5] 하단 보관 안내 행 (AXImage desc="common icon alert dark")
    ├── AXScrollBar (settable=true)          # 초기값은 오늘 날짜 근처 (예: ~0.70~0.79)
    └── AXStaticText (x_rel≈19)              # ⚠️ 상단 고정(sticky) 월 헤더 오버레이!
```

### `AXTable`의 5가지 행(Row) 구조

| 유형 | `AXCell` 자식 수 | 로케일 비의존 판별 / `x_rel` 구조 | 예시 |
|---|---|---|---|
| **1. 월 헤더** | `1` | `h ≈ 32`, `x_rel ≈ 19` | `"December 2026"`, `"2026년 12월"` |
| **2. 구분 여백** | `0` | 빈 행 (`h ≈ 21`) | 무시 |
| **3. 날짜 첫 일정** | `4~6` | **좌측(`x_rel < 70`)**: 일(`^\d{1,2}$`, `h ≈ 29`) + 요일/상대일(`h ≈ 16`)<br>**우측(`x_rel ≈ 99`)**: `[0]` 제목, `[1]` 시간(다일 시 `[2]`까지), `[마지막]` 장소(선택) | `["29", "Today", "저녁 모임", "19:00 ~ 20:00", "강남"]` |
| **4. 같은 날 추가 일정** | `2~4` | **우측(`x_rel ≈ 99`)만 존재** → 직전 행의 월/일/요일 상속 | `["유기견 봉사", "14:00 ~ 17:00", "파주"]` |
| **5. 하단 보관 안내** | `3` | `AXImage(desc="common icon alert dark")` 포함 | 무시 |

### 다일(Multi-day) 일정 판별 규칙
- 시간 텍스트가 `"~"` 또는 `"-"`로 끝나면(예: `"January 15, 2027 (Fri) 14:00 ~"`) 바로 다음 `AXStaticText`(`"January 17, 2027 (Sun) 15:00"`)까지 이어 붙여 하나의 시간 범위로 결합하고, 그 다음 텍스트부터 장소로 처리합니다.
- 종일 일정은 `"All-day"` / `"종일"` 등 숫자·`~`가 없는 짧은 1줄 텍스트로 노출됩니다.

### 일정 목록 UX/인터랙션 함정
1. **비-액션 행**: `AXTable`, `AXRow`, `AXCell`, `AXStaticText` 모두 `acts=[]`(액션 없음)입니다. `AXSelected = true`만으로는 상세가 열리지 않고, **더블클릭(`mouseEventClickState = 1 → 2`)**이 필요합니다.
2. **백그라운드 이벤트 무시**: `CGEvent.postToPid(pid)` 마우스/키보드(`Return`, `Space`)는 비활성 `NSTableView`에서 무시되며, `AXTable`의 `kAXFocusedAttribute`도 백그라운드에서 `false`로 유지됩니다.
3. **고정 월 헤더 오버레이**: `AXScrollArea` 최상단 `~32px` 위에 고정 월 헤더가 떠 있습니다. 행을 스크롤해 더블클릭할 때는 반드시 **`safeTop = scrollArea.minY + 46` ~ `safeBottom = scrollArea.maxY - 14`** 범위로 클램프하고, 직전에 `mouseMoved`를 보내야 두 클릭이 안정적으로 인식됩니다.
4. **상단 Lazy-Load로 인한 인덱스 밀림**: 스크롤을 맨 위(`ratio=0`) 근처로 올리면 이전 달 일정이 테이블 상단에 동적으로 추가되어 기존 `rowIndex`가 밀립니다.
   - **해결책**: 최신/하단 → 과거/상단 **역순으로 순회**하고, 행을 다시 찾을 때는 `targetRowIndex + (currentCount - initialCount)` 위치부터 바깥쪽으로 탐색하며 유니코드 정규화(NFC, `.precomposedStringWithCanonicalMapping`)로 제목을 비교합니다.

---

## 7. 일정 상세 창 (`Details`, 동일 `340x812` 창 푸시 뷰)

일정 목록 행을 더블클릭하면 **새 창이 열리지 않고 동일한 `340x812` 창이 `Details` 화면으로 전환**됩니다.

```text
AXWindow (sub=AXStandardWindow, title="", size=340x812)
├── [0] AXButton (24x24)                 # ✅ 좌상단 뒤로가기 버튼 (AXPress 지원 → 목록 복귀)
├── [1] AXStaticText (val="Details" 등)  # 상세 뷰 헤더
├── [2] AXButton (34x34)                 # 우측 상단 더보기/메뉴
├── [3] AXScrollArea                     # 본문 스크롤 영역 (하단 입력창과 합쳐 ScrollArea 2개)
│   ├── AXTable                          # 로딩 직후엔 AXColumn만(ch=1) → 로딩 완료 시 ch>=2
│   │   ├── [Row 0] 일정 헤더 카드 (작성자·일시·장소·RSVP 버튼·참석/불참 팝오버)
│   │   ├── [Row 1] 좋아요/리액션 행 (AXCollectionList 포함 → 제외)
│   │   └── [Rows 2+] 댓글 행 (필요 시 상단에 "이전 댓글 보기")
│   └── AXScrollBar
└── [하단 댓글 입력 영역 - 절대 클릭 금지]
    ├── AXButton (추가/첨부)
    ├── AXScrollArea → AXTextArea        # 창 내 2번째 AXScrollArea
    └── AXButton (Add / 등록)
```

### 비동기 로딩 주의
- 상세 뷰로 전환된 직후에는 `AXTable` 자식이 **`AXColumn` 1개뿐**일 수 있습니다. 반드시 **`AXTable` `children.count >= 2`**가 될 때까지 폴링(`25~30ms`)한 뒤 파싱하세요.

### `Row 0` (일정 헤더 카드) 구조

```text
AXRow [0] → AXCell
├── AXButton (36x36, Profile)
├── AXImage (desc="openchatProfileBadgecard")          # [비번역 에셋, 선택]
├── AXStaticText (val="<작성자>")                       # [0]
├── AXStaticText (val="12/20/26 22:50")                # [1] 작성 시각
├── AXButton (acts=[AXShowMenu])                       # 카드 더보기
├── AXImage (desc="moim bubble icon votetime dark")    # [비번역 에셋] 상태 줄 앵커!
├── AXStaticText (상태/리마인더 줄)                      # votetime과 동일 y 대역
├── AXStaticText (h≈19, "<일정 제목>")                  # votetime 아래 y순 [0]
├── AXStaticText (h≈17, "December 29, 2026 (Tue)")     # y순 [1]
├── AXStaticText (h≈17, "19:00 ~ 20:00")               # y순 [2]
├── AXStaticText (h≈17, "<장소>")                       # y순 [3], 선택
│
├── [진행 중인 일정에만 존재 - ⚠️ 절대 클릭 금지! h≈34, w>=70]
│   ├── AXButton (좌측: 참석)
│   └── AXButton (우측: 불참)
│
└── [참석/불참 명단 확장기 (해당 인원이 1명 이상일 때만 표시)]
    ├── AXStaticText (val="10 Attending")               # 좌측 확장기 (정수 추출)
    ├── AXImage (desc="moim view ico arrowdown normal") # [비번역 에셋] 좌측 앵커
    │   └── [클릭 시 생성] AXPopover (acts=[AXCancel])
    │       └── AXScrollArea → AXTable
    │           └── AXRow → AXCell
    │               ├── AXButton (40x40, Profile)
    │               ├── AXStaticText (val="<참석자 닉네임>")
    │               └── AXImage (배지)
    ├── AXStaticText (val="1 Not Attending")            # 우측 확장기 (불참자가 있을 때만)
    └── AXImage (desc="moim view ico arrowdown normal") # [비번역 에셋] 우측 앵커
        └── [클릭 시 생성] AXPopover (acts=[AXCancel])
            └── AXScrollArea → AXTable ...
```

### `Attending` / `Not Attending` 팝오버 처리 포인트
- 참석자와 불참자가 모두 있으면 **`arrowdown` 아이콘 2쌍이 같은 `y` 선상에 나란히** 배치됩니다(좌 = 참석, 우 = 불참 — 로케일 무관).
- 각 `moim view ico arrowdown` `AXImage`의 바로 왼쪽(`y` 오차 `<= 12px`, `x` 간격 `-6 ~ +36px`)에 있는 `AXStaticText`를 쌍으로 매칭하세요.
- `AXPopover` 탐색 범위는 전체 테이블이 아니라 **`Row 0` 내부**로 제한하면 빠르고 오탐이 없습니다.
- 첫 번째 팝오버(참석)는 **`AXCancel` 액션**으로 즉시 닫고(ESC 키 불필요), **팝오버가 사라진 것을 확인한 뒤 약 `100ms` 대기**하고 두 번째(불참)를 여는 것이 안정적입니다.
- 라벨 텍스트 클릭으로 팝오버가 안 열리면 짝지어진 `arrowdown` `AXImage`를 1회 재시도하세요.

### `Row 1` (좋아요/리액션) 판별 및 제외
- `AXList(subrole=AXCollectionList)` (프로필 아바타 가로 스크롤)와 숫자 `AXStaticText`(좋아요 수)만 있고 **`AXButton(36x36)` 및 `AXTextArea`가 모두 없습니다.** 이를 기준으로 댓글 목록에서 제외합니다.

### `Rows 2+` (댓글) 구조

```text
AXRow [2+] → AXCell
├── AXButton (36x36, Profile)
├── AXStaticText (val="<댓글 작성자>")                  # [0]
├── AXStaticText (val="12/21/26 15:04")                # [1]
├── AXImage (desc="openchatProfileBadgecard" | "openchatProfileBadgelevel")  # [비번역 에셋, 선택]
├── AXButton (acts=[AXShowMenu])                       # 댓글 더보기
├── AXTextArea (val="<댓글 본문>")                      # 줄바꿈(\n) 원문 유지
│   └── AXLink (sub=AXTextLink, title="https://...")   # 링크가 있을 때 자식 노드로 노출
└── AXImage                                            # 하단 구분선(h≈2) 또는 이모티콘/사진 첨부(w>20, h>20)
```
- **첨부 전용 댓글**: `AXTextArea`가 비어 있거나 없어도 `AXImage`의 `desc`가 `emoticon`/`sticker`/`photo`/`image`이거나 크기가 `20x20` 초과이면 첨부 댓글로 보존하세요.
- **이전 댓글 불러오기**: 댓글이 많으면 `rows[1...2]` 위치에 이전 댓글 더보기 버튼이 나타날 수 있으므로 상단 2행만 가볍게 검사하면 됩니다.
- **목록 복귀**: 좌상단 뒤로가기 `AXButton`(`children[0]`, `24x24`)에 `AXPress`를 호출하면 이전 스크롤 위치가 유지된 채 목록 뷰(`AXScrollArea` 1개)로 복귀합니다.

---

## 8. 참고: `Talk Board` 창 (`Menu → Talk Board`, `960x688`)

```text
AXWindow (title="<채팅방명>", id="", size=960x688)
├── AXStaticText (val="<채팅방명>")
└── AXGroup → AXGroup → AXScrollArea
    └── AXWebArea (desc="Talk Board")                  # 창 단위 AXManualAccessibility=true 필수!
        ├── AXGroup (sub=AXLandmarkComplementary)
        │   └── AXButton (acts=[AXPress]) ...
        ├── AXGroup (sub=AXLandmarkMain)
        │   ├── AXHeading (val=1)
        │   └── AXGroup (sub=AXApplicationGroup)
        │       └── AXGroup → AXLink (acts=[AXPress])  # 고정 게시글/공지 문서만 표시
        └── AXGroup (sub=AXLandmarkRegion)
```
- 카카오톡 최신 macOS의 `Talk Board`는 **고정 게시글/문서용 웹뷰**이며, **`Schedule`(캘린더 일정·참석/불참·일정 댓글)은 여기에 포함되지 않습니다.**
- 반대로 오픈채팅 **고정 게시글/방칙**을 마우스 없이 읽고 싶다면 이 `AXWebArea` 경로가 모든 링크에 `AXPress`를 지원하므로 매우 유리합니다.

---

## 9. 안전 가드 및 구현 체크리스트

- **절대 클릭/액션 금지 요소**:
  - RSVP 버튼: `Row 0` 내부 `AXButton` 중 `h ≈ 34 && w >= 70` (영문 `"Attending"`/`"Not Attending"`, 국문 `"참석"`/`"불참"`/`"미정"` 등 언어 무관 차단)
  - 쓰기/파괴 버튼: 하단 입력창 전송(`Send`), 댓글 등록(`Add`), 좋아요 버튼, 메뉴 하단 방 나가기/신고
  - 좌표 클릭(`CGEvent`) 전 반드시 `Row 0` 내 모든 RSVP 버튼의 bounding box(`insetBy(-3, -3)`)와 겹치는지 검사하고 차단하세요.
- **다중 모니터 좌표**: 보조 디스플레이에서는 `x`가 크거나(`1681..2614`) 화면 밖 가상화 행의 `y`가 음수일 수 있습니다. 모든 클릭/스크롤 좌표는 매번 `AXFrame`에서 동적으로 계산하세요.
- **사용자 커서 보호**: 마우스 클릭이 필요한 `--with-details` 같은 모드에서는 실행 전 `CGEvent(source: nil)?.location`을 저장하고 종료 시(`defer`) `CGWarpMouseCursorPosition`으로 복원하세요.
- **로케일 우선순위**: ① **비번역 에셋명(`AXImage desc`) / 구조·인덱스 / `x_rel`·`y_rel` 좌표 규칙**을 1순위로 사용하고, ② 예외 모호 구간(예: `arrowdown`이 1개뿐일 때 참석/불참 구분)에만 다국어 키워드 사전을 보조로 두세요.
- **개인정보 보호**: 추출된 참여자/댓글 JSON은 `0600`(`-rw-------`) 권한으로 저장하고 저장소 `.gitignore`에 포함하세요.
