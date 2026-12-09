# 투영·나선·베지어 도구 — 0.17.0

2026-12-09. 최신 OneDrive0.16.0 소스에 추가한 시험 버전입니다. 새 MCP 도구3개로 총72개이며, [카테고리·아이콘 점검](FEATURE_CATEGORIES_0.17.0.md)도 반영했습니다. 설치 앱과 사용자 모델은 변경하지 않았습니다.

## 공통

모든 입력 좌표는 **모델 축 mm**입니다. SketchUp의 그룹/컴포넌트 편집을 닫은 모델 루트에서 사용합니다. `target_path`로 중첩 부모 안에 결과를 만들 수 있습니다. 공유 부모는 기본 거부하며 `edit_scope="definition"`이면 모든 공유 배치에 반영합니다. 잠긴 조상은 거부합니다.

기존 `list_instances`로 session_id/model_id를 확인하고, 로컬 실행 허가와 현재 next_command_id, `expected_context=[]`를 사용합니다. 조회 도구로 원본 면/선의 전체 instance_path를 얻습니다. 원본 도안·가이드·제어선은 지우거나 변형하지 않으며 결과를 새 그룹에 만듭니다. 미리보기 `dry_run=true`는 생성하지 않고 경계·점/면 수를 반환합니다. 한 명령은 한 Undo이며 기존 atomic batch에도 넣을 수 있습니다. 시간 초과 시 get_command_result로 확인하고 같은 변경을 자동 재실행하지 않습니다.

아래 JSON은 도구별 인수입니다. 공통 session_id, model_id, command_id, expected_context를 추가해야 합니다. 기존 선택만으로 원본을 추정하지 않으며, 정확한 원본 경로를 전달합니다.

## 1. 평면 도안과 높이 또는 입체면 결합

`sketchup_project_surface`는 두 방식을 지원합니다.

- `mode="profile"`: XY 평면의 닫힌 윤곽과 XZ/YZ 높이 단면을 결합합니다. 단면이 꺾이는 위치마다 면을 나눠 지붕의 용마루·경사 변화가 보존됩니다. 수직 면을 가이드로 지정하면 위쪽 외곽선을 높이 단면으로 사용합니다.
- `mode="surface"`: 평면 윤곽을 Z방향으로 기존 면들에 투영합니다. 원본 면의 경계에서 클리핑하고 높이를 계산해 새 삼각형 면들을 생성합니다.

윤곽은 `outline_mm` 좌표, `outline_path` 단일 면, `outline_paths` 닫힌 연결선 중 하나입니다. profile은 `profile_mm` 좌표, `profile_paths` 열린 연결선, `profile_path` 수직 면 중 하나를 사용합니다. `profile_axis`는 X(기본)/Y입니다. surface는 `surface_paths` 면 경로 목록 또는 `surface_triangles_mm` 삼각형 좌표를 사용합니다. 경로는 모두 루트부터의 전체 ID 배열입니다.

```json
{
  "name": "박공지붕",
  "options": {
    "mode": "profile",
    "outline_mm": [[0,0,0],[4000,0,0],[4000,3000,0],[0,3000,0]],
    "profile_axis": "X",
    "profile_mm": [[0,0,2400],[2000,0,3600],[4000,0,2400]]
  }
}
```

기존 면으로 투영할 때는 options를 예를 들어 `{"mode":"surface","outline_path":["100","101"],"surface_paths":[["200","201"],["200","202"]],"direction":"up"}`로 전달합니다. ID는 실제 조회값으로 바꿉니다. direction은 both(기본)/up/down입니다.

한계: 윤곽은 수평 XY 평면, 단일 단순 다각형, 최대64꼭짓점입니다. 구멍 있는 원본 면은 거부합니다. 높이 단면은 수평축 방향으로 되돌아가지 않는 단일 높이 함수여야 합니다. 표면 투영은 최대64개 면/256개 대상 삼각형이며 수직면, Z방향으로 겹친 여러 층, 덮이지 않는 영역을 거부합니다. 여러 층 중 가까운 면을 자동 선택하지 않습니다. 출력은 열린 입체 표면이며 바닥/측벽을 자동 생성하는 솔리드가 아닙니다.

## 2. 평면 나선·일정 경사·계단·나사산

`sketchup_create_spiral`의 kind는 curve/ribbon/stairs/thread입니다. 중심은 origin_mm, 축은 모델 Z, radius_start_mm/radius_end_mm으로 회전에 따라 반지름이 변하는 나선도 만듭니다. handedness는 +Z에서 본 ccw(기본)/cw입니다.

- `pitch_mm`: 한 바퀴당 높이 변화.0이면 평평한 나선, 양수는 상승, 음수는 하강입니다.
- `slope_degrees`: pitch 대신 사용. 반지름이 변해도 수평 경로의 호 길이를 계산하여 일정한 경사각을 유지합니다.
- curve: 분할된 네이티브 Curve 객체. 기본 radius1000,turns1,분할48/바퀴.
- ribbon: 방사 방향 width_mm(기본300)의 띠. cross_slope_degrees로 가로 경사를 주거나 section_mm의 `[방사 오프셋, 높이]` 단면으로 U형 미끄럼틀 표면 등을 만듭니다. thickness_mm>0이면 단면을 Z방향으로 두껍게 하여 닫습니다. 곡면 법선 방향 두께와는 다릅니다.
- stairs: steps(기본16)개의 **수평** 디딤판. 디딤판별 그룹으로 분리하며 tread_segments(기본4)로 원호 분할, thickness_mm(기본40)로 두께를 정합니다. 두께는 각 단 높이보다 작고 각 디딤판의 회전각은180° 미만이어야 합니다.
- thread: 삼각형 또는 사용자 폐단면을 나선 이동한 닫힌 리브. thread_depth_mm(기본20), thread_height_mm(기본 pitch의60%)를 사용합니다. 나사의 중심 원통이나 기존 물체와의 Boolean 결합은 별도입니다. 규격 나사 공차·강도를 자동 인증하지 않습니다.

```json
{
  "name": "나선 계단",
  "options": {
    "kind": "stairs", "radius_start_mm": 1000,
    "turns": 1, "pitch_mm": 3200, "steps": 16,
    "width_mm": 900, "thickness_mm": 50, "tread_segments": 4
  }
}
```

평면 나선은 예를 들어 `kind="curve", radius_start_mm=200, radius_end_mm=1200, turns=3, pitch_mm=0`입니다. 미끄럼틀 표면은 `kind="ribbon", pitch_mm=-1600, section_mm=[[-450,200],[-350,0],[350,0],[450,200]]`처럼 단면을 지정합니다. 인접 회전이 겹치면 높이·반지름 변화나 단면을 조정해야 합니다.

## 3. 직선 제어점으로 베지어 곡선·곡면

`sketchup_create_bezier`는 기존 기본 Bezier 기능을 확장합니다.

- curve: `control_points_mm`2..16개 또는 `control_paths`의 열린 연결선에서 제어점을 읽습니다. segments는2..2048, 기본48.
- surface: `control_grid_mm`의2..8행 ×2..8열 제어망 또는 `control_rows`의 행별 열린 제어선 목록을 사용합니다. 각 행의 제어점 수가 같아야 합니다. segments_u/v는1..64, 기본16.

기존 선들은 연결 순서로 정렬합니다. 첫 선의 시작점이 끝점이면 그쪽에서 시작하며, 아니면 끝점 좌표의 사전순으로 시작합니다. 행별 제어선은 같은 방향으로 준비하거나 숫자 제어망으로 방향을 명확히 지정하세요. reverse는 곡선 순서 또는 곡면의 행 순서를 반대로 바꿉니다. 가지가 갈라진 선이나 떨어진 선은 거부합니다.

```json
{
  "name": "베지어 곡면",
  "options": {
    "kind": "surface",
    "control_grid_mm": [
      [[0,0,0],[500,0,600],[1000,0,0]],
      [[0,500,700],[500,500,1200],[1000,500,700]],
      [[0,1000,0],[500,1000,600],[1000,1000,0]]
    ],
    "segments_u": 16, "segments_v": 16
  }
}
```

제어점은 곡선을 당기는 손잡이이며 모든 제어점을 통과하는 보간 곡선이 아닙니다. 곡선은 직선 세그먼트로 이루어진 SketchUp Curve, 곡면은 삼각형 메시입니다. 해석적 NURBS나 편집 가능한 전문 CAD 곡면으로 저장하지 않습니다. 원본 제어선은 남으므로 다른 정밀도로 다시 생성할 수 있습니다.

## 정밀도·형상 검증

좌표는 유한한 mm값, 절댓값1e9 이내입니다. 출력은 최대8192점/8192삼각형, 나선 진행 분할2048 이내, 계단512개 이내이며 한 명령 계산·생성 예산은6초입니다. 과도한 분할, 매우 작은 삼각형, 축을 넘는 나선 단면, 자기 교차하는 단면/윤곽과 중복 면은 거부합니다. 모든 가능한 자유곡면 자기 교차를 완전 판정하는 CAD 커널은 아닙니다.

smooth=true(기본)는 인접 면 법선각30° 미만의 내부 간선만 부드럽게 표시하여 계단 모서리와 단면의 날카로운 부분을 유지합니다. material에는 기존 재질 이름을 지정할 수 있습니다. 생성 실패 또는 계획과 다른 네이티브 형상이 나오면 작업을 abort합니다. 닫힌 형상은 네이티브 manifold? 검사를 추가로 거칩니다.

## 검증 결과와 남은 실기

- Ruby361개 /2,883 assertions 통과. 신규 형상20개, 툴바/컨트롤러15개 포함.
- MCP STDIO38개, 실제 Windows Named Pipe 통합17개 통과.
- 기능 목록 JS 로컬 DOM 동작6개 통과. 합계422개 자동 검사, 실패·오류·건너뜀0.
- 활성 SVG16종을16/24/32px로 래스터화해 시각 점검. 생성기에서 직접 계산한6종 형상 미리보기도 확인.
- 모델·형상·Undo에는 테스트 대역을 사용했습니다. 실제 SketchUp에서 새 면의 병합/노멀/솔리드·Undo, 툴바 DPI, 기능 창의 CEF 렌더링은 아직 검증하지 못했습니다. 브라우저 file: 미리보기가 보안 정책으로 차단되어 우회하지 않았습니다.

새 설치 파일을 적용한 뒤 별도 시험 모델에서 투영 두 방식, 한 바퀴/여러 바퀴 나선, 수평 디딤판, 나사산, 곡면과 각 Undo를 확인해야 합니다. 시험 배포 ZIP은 실행파일2개/config2개/RBZ1개만 포함합니다. GUI·MCP 어댑터·RBZ를 함께0.17.0으로 교체하고 재시작합니다.

네이티브 구현 근거: [SketchUp Entities API](https://ruby.sketchup.com/Sketchup/Entities.html), [Face API](https://ruby.sketchup.com/Sketchup/Face.html), [UI Command API](https://ruby.sketchup.com/UI/Command.html). 기능 목록의 점검 범위는 [별도 기록](FEATURE_CATEGORIES_0.17.0.md)을 참고하세요.

[생성기 형상 미리보기](../dist/shape-tools-0.17.0-examples.png)
