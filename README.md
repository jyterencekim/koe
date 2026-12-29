# koe (KakaoTalk OpenChat Extractor)

macOS Accessibility API(`AXUIElement`)를 사용해 실행 중인 카카오톡(`com.kakao.KakaoTalkMac`) 오픈채팅방의 **참여자 목록**과 **일정(`Schedule`: 제목·일시·장소·참석/불참 명단·댓글)**을 빠르게 추출하는 읽기 전용 Swift CLI 도구입니다.

- 로컬 DB 복호화, 패킷 후킹, 바이너리 인젝션, 메시지 전송, RSVP 버튼 클릭을 전혀 수행하지 않습니다.
- 실제 추출 결과 JSON(`output.json`, `roster.json` 등)은 `.gitignore`에 포함되어 저장소에 커밋되지 않으며, 저장 시 `0600` 권한으로 기록됩니다.
- 상세 UI/UX 접근성 계층과 로케일 비의존 식별자는 [UI_HIERARCHY.md](UI_HIERARCHY.md)에 정리되어 있습니다.

## 요구 사항

- macOS (Apple Silicon / Intel) + 실행 중인 KakaoTalk
- 최신 macOS SDK가 포함된 **Xcode Command Line Tools** (`./run`은 `/Library/Developer/CommandLineTools/usr/bin/swift`를 명시적으로 사용)
- **손쉬운 사용(Accessibility)** 권한: `시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용`에서 실행 앱/터미널 허용

## 사용법

```zsh
# 권한 및 실행 중인 카카오톡 창 확인
./run doctor
./run windows

# 기본 (100% 마우스·포커스 무간섭): 참여자 목록 + Schedule 일정 목록
./run extract --room "<채팅방명>" --out output.json --roster-out roster.json --no-stdout

# 마우스 무간섭: 지금 열어둔 Schedule 상세 창 1건만 즉시 읽기
./run extract --room "<채팅방명>" --current-detail --out detail.json

# 상세 추출 (opt-in 마우스 사용, 완료 후 커서 원위치 복원): 참석·불참 명단 + 댓글까지
./run extract --room "<채팅방명>" --with-details --upcoming-only --out output.json
```

### 주요 옵션

| 옵션 | 설명 |
|---|---|
| `--room <title>` | 대상 오픈채팅 창 제목 (일치 또는 부분 일치) |
| `--window-index <n>` | `windows` 출력의 창 인덱스 직접 지정 |
| `--out <path>` | 전체 추출 결과 JSON 저장 경로 (`0600`) |
| `--roster-out <path>` | `[[순번, 닉네임, 역할, 본인여부]]` 명단 JSON 저장 경로 (`0600`) |
| `--with-details` | 마우스 더블클릭/팝오버 열기를 허용해 각 일정의 참석·불참 명단과 댓글까지 추출 |
| `--upcoming-only` | `--with-details`와 함께 오늘 이후 예정된 일정만 상세 진입 |
| `--schedule-filter <str>` | `--with-details`와 함께 제목/날짜/장소에 문자열이 포함된 일정만 상세 진입 |
| `--schedule-limit <n>` | 상세 진입할 최대 일정 개수 제한 |
| `--current-detail` | 마우스 없이 현재 열려 있는 Schedule `Details` 창 1건만 읽기 |
| `--timeout <seconds>` | 전체 타임아웃 가드 (기본 45초, `--with-details` 시 90초) |

## 개발 및 테스트

```zsh
DEVELOPER_DIR=/Library/Developer/CommandLineTools \
  /Library/Developer/CommandLineTools/usr/bin/swift test
```
