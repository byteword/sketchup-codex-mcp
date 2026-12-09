> 0.18.0 갱신: 고급 계산의 Pipe Probe worker 이전과 실제 SketchUp 검증을 완료했습니다. 아래는 0.17.0 준비 당시 기록입니다. reference_ruby와 golden은 고정 비교 기준으로 보존합니다. 현재 실행 규격은 [PROBE_GEOMETRY_0.18.0.md](../../../docs/PROBE_GEOMETRY_0.18.0.md)를 참조하세요.

# Pipe Probe 고급 계산 이전 준비

이 디렉터리는 **포팅 자료**이며 아직 실행 중인 계산 서비스가 아닙니다. `reference_ruby/`는 0.17.0에서 검증한 원본 그대로이고, 현재 extension에서 사용하는 Ruby 계산도 그대로 유지됩니다. 같은 코드를 두 곳에서 개발하지 말고 이 폴더는 고정된 비교 기준으로만 사용합니다.

## 범위

- `shape_plan.rb`: 투영/클리핑/삼각분할, 평면·경사 나선, 단면 스윕, 계단·나사산, 베지어 곡선/곡면.
- `geometry_plan.rb`: 벡터·평면·오프셋·곡선·메시 보조 계산.
- `sliding_window_plan.rb`: 기존 창호 수치 계획. 추가 포팅 후보이며 이번 15개 형상 기준값에는 포함하지 않습니다.
- source path 해석, entity 생성/삭제/변환, 재질·태그 적용, Undo, DC redraw는 SketchUp native API 쪽에 남깁니다.

## 현재와 목표

현재: MCP API → SketchUp Ruby에서 원본 조회·수치 계산·native 적용.
목표: MCP API 또는 byteword 편집 UI → 원본 스냅샷 → **Pipe Probe worker 수치 계산** → SketchUp에서 원본 재검증·native 적용.

Probe의 기존 `bridge/library/LibraryWorker.cs`는 제한된 Jint worker 경로를 제공합니다. 이 경로 또는 별도 typed planner로 이전할 수 있으나, 프런트엔드가 임의 JavaScript/Ruby를 전송하게 만들지 않습니다. 고정된 planner ID와 버전으로만 요청합니다. 기존 MCP lease/owner와 직접 편집 제어는 계산 작업과 별개입니다.

## 계획 입출력 계약 (구현 전 초안)

`planner-contract.json`은 전송 endpoint 구현이 아닌 필드·범위·책임 정의입니다.
입력은 모델 축 mm 좌표·선택 옵션·원본 snapshot digest로 묶습니다. path/transform을 해석한 결과를 숫자로 만들되 모델 식별/권한은 호출 측에서 보관합니다.
출력은 유한 좌표 `points`, 인덱스 삼각형 `triangles`, `closed`, `curve`, 계단의 `parts`이며 geometry만 반환합니다. 워커가 모델을 수정하거나 Undo를 시작하지 않습니다.
예산·중단·오류 코드는 기존 native API 계약을 유지합니다. 연산 취소는 결과 폐기로 처리하며 native 적용은 별도 검증을 거쳐 한 번만 실행합니다.
원본 snapshot digest는 인증 토큰이 아닙니다. 적용 시 현재 모델과 모든 사용 원본의 좌표/변환/경로를 재비교해야 합니다.

## 포팅 검증

`fixtures/inputs.json`의 15개 사례를 `reference_runner.rb`로 실행하면 `fixtures/golden.json`을 재생성합니다. SketchUp UI나 모델 객체가 필요 없는 별도 Ruby 프로세스에서 실행하세요.
9개 성공 사례(두 투영, 평면/정경사 나선, 미끄럼틀, 계단, 나사산, 베지어 곡선/곡면)와 6개 거부 사례(미투영·중첩·방향·계단 충돌·피치/기울기 충돌·퇴화)를 포함합니다.
좌표 허용오차는 1e-6 mm를 기본으로 하며 경계·면적·닫힘·원본 보존도 검증합니다. 다른 삼각분할 순서로 구현할 때는 면적/연결성/정점 대응 비교를 추가하고 단순 JSON 문자열 동일성만으로 판정하지 않습니다.
기존 `tests/shape_tools_test.rb`, `tests/extended_commands_test.rb`, `tests/sliding_window_test.rb`도 관련 회귀 범위입니다. native 생성/Undo와 DC 엔진 검증은 별도 SketchUp 실기에서 수행합니다.

새 계산 서비스가 위 검증과 native 경로 회귀를 통과한 뒤에만 기존 extension Ruby 계산 구현을 제거합니다. 이번 준비 패키지는 런타임 계산 위치를 옮겼다고 주장하지 않습니다.
