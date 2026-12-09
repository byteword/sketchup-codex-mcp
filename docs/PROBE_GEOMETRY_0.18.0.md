# Pipe Probe 수치 계산 런타임 — 0.18.0

MCP 72개 API의 이름과 입력 스키마는 유지합니다. 투영·나선·베지어, 오프셋·원호·회전체·창호의 수치 계획은 Pipe Probe가 실행하는 별도 Jint worker 프로세스로 이전했습니다. SketchUp에는 원본 경로/좌표 해석, 입력과 결과 검증, native API 적용, Undo와 동적 컴포넌트 엔진 호출을 남겼습니다.

## 실행 경로

AI → MCP 어댑터 → SketchUp 명령 검증 → 고정 수치 RPC → Pipe Probe worker → 수치 계획 검증 → SketchUp API 적용.

계산 파이프는 `\\.\pipe\SketchUpCodexMcp.Geometry.v1`입니다. 로컬 동일 Windows 사용자 ACL과 OS 클라이언트 PID를 검사합니다. 모델/권한 토큰/파일 경로/사용자 스크립트는 받지 않습니다. 기존 MCP 제어 파이프와 별개입니다.

요청은 한 연결에 한 줄 JSON: `{"v":1,"id":"32자리 hex UUID","planner_version":"geometry/1","method":"shape_spiral","arguments":[{"kind":"stairs","steps":16}]}`.

성공 응답은 `ok`, `plan`, `v`, `id`, `planner_version`, `backend: pipe_probe`, `host_pid`, `worker_pid`, `cache_hit`를 포함합니다. 오류는 `ok:false`, `code`, `message`입니다. 지원 method는 `shape_project`, `shape_spiral`, `shape_bezier`, `shape_profile`, `shape_triangulate`, `bezier_points`, `offset_polygon`, `arc_curve`, `arc_three`, `curve_points`, `revolution`, `sliding_window`입니다. 필드/인수 형태의 기준 구현은 `GeometryEngine.cs`, `geometry.js`, `geometry-extra.js`입니다.

## 한도와 원본 일관성

- 입력 프레임 1 MiB, worker 결과 900,000 bytes, 수치 깊이/유한값/개수 제한.
- 동시 worker 2개, 연결 8개. 계산 5초/128 MiB/500만 statements, 프로세스 기동 포함 응답 상한 11초, Ruby 대기 12초.
- 성공 수치 결과만 최대 32건/8 MiB 캐시. 매 호출의 원본 경로와 좌표는 SketchUp에서 다시 읽습니다. 반환된 worker PID는 캐시 생성 당시 PID일 수 있습니다.
- RPC는 동기식이며 UI 이벤트·타이머를 재진입시키지 않습니다. 원본 읽기부터 적용까지 동일 SketchUp UI 호출 스택을 유지합니다. 독립 수치 계산의 대기 중 UI는 응답하지 않을 수 있습니다.
- 일괄 실행·내장 진단은 native 작업 4초 + 전체 경과 30초의 두 예산을 검사합니다. 개별 형상 적용은 계산 후 최대 6초입니다. 계산을 쓰는 SketchUp 응답은 45초, 바깥 MCP 어댑터는 50초까지 기다리되 요청 접수 유효기간 7초와 재실행 금지 원칙은 유지합니다.
- 호스트 부재·버전 불일치·잘못된 결과에는 오류를 반환하고 모델을 적용하지 않습니다. Ruby 로컬 계산으로 우회하지 않습니다. 일괄 작업 도중 실패하면 전체 native operation을 되돌립니다.

## Byteword Tools 연결

편집 UI 구현은 해당 프로젝트의 `handoff/mcp-api-separation`에 준비되어 있습니다. 기존 18개 입력 변환과 API 스키마를 사용하고, 수치 계산은 이 고정 프로토콜 또는 별도 공개 어댑터를 통해 재사용합니다. private MCP CommandExecutor를 UI에서 직접 호출하지 않습니다. UI 비동기 미리보기는 이 동기식 MCP 경로와 달리 적용 직전 원본 재검증을 별도로 구현해야 합니다.

DC 수식 저장·native redraw는 SketchUp Dynamic Components 엔진이 담당합니다. Pipe Probe에서 DC 수식을 임의 평가하지 않습니다. Byteword Tools의 버튼 등록은 이 릴리스 범위에 포함되지 않습니다.

## 검증

31개 고정 Ruby 원본 사례를 JavaScript 및 실제 .NET Jint worker와 비교합니다. 프로토콜 거부·캐시·프로세스 격리·native 적용 전 오류 거부를 검사합니다. `scripts/windows-tests.ps1`은 테스트 전용 파이프를 시작한 뒤 전체 회귀 검사를 실행합니다. 실제 SketchUp 2020에서 두 투영, 나선 6종, 베지어/곡면, 중첩 경로, 오류 무변경, 원호/회전체, 창호, 컴포넌트 치수, DC 재생성과 Undo/Redo를 검증했습니다. 상세 결과는 릴리스 검증 문서를 참조합니다.
