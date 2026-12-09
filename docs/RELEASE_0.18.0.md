# 0.18.0 릴리스 — 2026-12-09

MCP 72개 API를 유지하며 투영·나선·베지어·오프셋·원호·회전체·창호의 고급 수치 계산을 Pipe Probe의 격리 worker로 옮겼습니다. SketchUp에는 API 검증·원본 해석·native 적용·Undo·DC 엔진 호출을 유지합니다. Byteword Tools에는 18개 수동 편집 진입점의 준비 자료와 최신 참조/계산 규격을 갱신했습니다. 기존 Byteword source 145개, 0.12.0과 20개 버튼은 변경하지 않았습니다.

## 수정과 한도

- 기존 Ruby 계산의 로컬 우회 경로를 제거하고 고정 `geometry/1` named pipe 프로토콜을 적용했습니다. 사용자 코드·모델 권한은 worker에 전달하지 않습니다.
- 일괄 작업과 진단의 native 작업 시간/외부 계산 대기 시간을 구분하고 전체 경과 제한도 둡니다. SketchUp 응답 45초, 바깥 MCP 응답 50초; 자동 재시도는 하지 않습니다.
- 실제 SketchUp의 `Length` 비교 허용오차 때문에 정상 컴포넌트 치수/축 편집을 실패로 판정하던 검사를 정확한 수치 비교로 수정했습니다.
- 계산 동안 SketchUp UI 호출은 동기 대기합니다. 계산 예산 5초 외 프로세스 시작/전송 시간을 포함한 대기 상한은 12초입니다. 대규모 형상은 정점·삼각형·native 적용 예산에 따라 거부할 수 있습니다.

## 검증 결과

| 검사 | 통과 |
| --- | ---: |
| Ruby 회귀 / Win32 전송 | 367개 / 2,940 assertions |
| Python 라이브러리·수치·STDIO·Windows MCP | 119개 |
| JS·C#·실제 계산 IPC 명시 검사 | 259개 |
| 전체 자동 검사 | **745개, 실패·오류·skip 0** |
| 실제 SketchUp 2020 (20.0.363) | **16개** |
| 실제 0.18.0 설치본 → MCP → Probe → SketchUp | **12개** |

실기에는 두 투영, 평면/정경사 나선, 경사로·미끄럼틀·계단·나사산, 베지어·곡면, 중첩 원본/출력 보존, 오류 시 무변경, 오프셋·native 원호·회전체, 창호, 공유 컴포넌트 치수 격리, DC 속성 저장과 실제 redraw가 포함됩니다. 설치본에서는 허가 전 거부, 별도 worker 계산, 명령 재전송, 개별·일괄 Undo/Redo와 권한 반환을 확인했습니다. 모두 별도 복사본에서 실행했습니다.

다른 SketchUp 버전과 Byteword의 신규 편집 UI는 이번 실기 대상이 아닙니다. VWorld 실서비스/사용자 키 검증은 과거 이력을 유지하며 이번 전체 자동 회귀가 실제 외부 서비스 재검증을 의미하지 않습니다.

## 배포와 설치

`dist/sketchup-codex-mcp-0.18.0.zip`에는 `dist/` 아래 실행 파일 2개·설정 2개·`su_pipe_probe-0.18.0.rbz`만 포함합니다. 5개 파일과 RBZ 내부 76개 파일을 원본 해시와 비교했습니다. ZIP SHA-256: `57e39f2b0246fee90c8bded65a283973edb2498bdcd1fa10a47ec0a693c6258a`.

기존 `Documents/SketchUp-Extensions/mcp-probe`와 SketchUp 2020 Plugins에 적용했고 새 Probe를 시작했습니다. 이전 실행 파일과 확장은 설치 폴더의 `backups/before-0.18.0`에 보관했습니다. 실행 중인 이전 MCP 클라이언트와 이미 열려 있던 SketchUp은 재시작 시 새 바이너리/확장을 읽습니다. 사용자 작업 모델은 닫거나 수정하지 않았습니다.

Byteword 이관 폴더는 `handoff/mcp-api-separation`, 전달 ZIP은 `handoff/mcp-api-separation-source.zip`입니다. 이전 인계 자료도 해당 프로젝트 `handoff/backups`에 보관했습니다.

검증 기록: [validation-0.18.0.json](validation-0.18.0.json). 재현: `scripts/windows-tests.ps1`; 실제 SketchUp 검사는 명시적으로 지정한 SKP의 복사본에서 `scripts/native-planner-acceptance.py --fixture <test.skp>`를 실행합니다. 계산 규격은 [PROBE_GEOMETRY_0.18.0.md](PROBE_GEOMETRY_0.18.0.md)를 참조하세요.
