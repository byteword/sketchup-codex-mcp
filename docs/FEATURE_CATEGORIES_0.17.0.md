> 2026-12-09 역할 분리 준비: 아래 기능 목록의 현재 표시명은 **API 안내**입니다. 직접 편집 UI는 byteword Tools 담당이며, 이 창은 AI 요청용 API 안내를 유지합니다. [분리 기준](RESPONSIBILITY_BOUNDARY.md).

# 기능 카테고리·아이콘 점검 — 0.17.0

2026-12-09. 이전 버전은 기능이 MCP 도구 목록에 나열되고 SketchUp 툴바에는 연결·권한·중지·정보만 있었습니다. 이번 버전은72개 기능을11개 카테고리로 명시적으로 배정하고, 한국어 제목과 검색 가능한 기능 목록을 제공합니다.

## 카테고리 점검

| 카테고리 | 도구 수 | 범위 |
| --- | ---: | --- |
| 연결·작업 | 8 | 연결 상태와 실행 중 작업을 확인합니다. |
| 조회·선택 | 8 | 모델과 객체 구조를 읽고 필요한 대상을 찾습니다. |
| 그리기·곡면 | 10 | 기본 도형부터 투영면, 나선, 베지어 곡면을 만듭니다. |
| 편집·변환 | 11 | 객체와 내부 형상을 이동·변형·조합합니다. |
| 컴포넌트·동적 규칙 | 8 | 공유 정의와 개별 배치, 파라미터와 반복 규칙을 편집합니다. |
| 재질·속성 | 4 | 재질과 텍스처, 사용자 속성을 관리합니다. |
| 장면·보기 | 8 | 카메라, 장면, 스타일과 화면 출력을 조정합니다. |
| 주석·파일 | 3 | 치수·주석과 모델 파일 입출력을 다룹니다. |
| 기법 라이브러리 | 7 | 저장된 제작 기법을 찾고 실행·검증합니다. |
| 지도·애드온 | 3 | 외부 데이터와 지도·건물 높이를 조회합니다. |
| 시험·진단 | 2 | 명시적으로 시작하는 연결·기능 시험입니다. |

원본 분류는 `shared/ToolPresentation.json` 한 곳에서 관리합니다. `scripts/generate_tool_presentation.py`로 MCP 제목·카테고리 메타데이터, SketchUp 기능 목록, 네이티브 메뉴 카테고리를 함께 갱신합니다. 기존 MCP 도구 ID는 유지하며 새 도구3개를 추가했습니다. 미분류 도구는 MCP 목록 생성 검사에서 오류로 드러납니다.

SketchUp: 툴바의 **기능 목록** 또는 Extensions → SketchUp MCP → 기능 목록에서 전체/카테고리를 엽니다. 연결·권한 메뉴는 별도 하위 메뉴로 묶었습니다. Probe GUI에도 **기능 목록 / 검색** 버튼을 추가했습니다. 조회·실행 기능을 구분하고 한국어 제목과 도구명으로 검색하며 채팅 요청 예시를 복사합니다. 목록을 열고 닫아도 기존 연결·실행 허가는 유지됩니다. 이 창 자체에서 모델 명령을 실행하지 않습니다.

## 아이콘 점검

활성 SVG16종(툴바5종 + 카테고리11종)을24×24 viewBox,1.8px 선과 공통 도형 규칙으로 정리했습니다. 연결=고리, 권한=방패, 긴급 정지=빨간 팔각형, 기능 목록=격자, 정보=i로 구분합니다. 카테고리마다 검색·도형·변환·컴포넌트·팔레트·눈·파일·책·지구·진단 파형 등 다른 윤곽을 사용합니다. 외부 이미지/스크립트/폰트를 SVG에 포함하지 않습니다.

SketchUp2020에서 기존 SVG 상태색 교체가 갱신되지 않았던 기록을 반영했습니다. 툴바 생성 시 고정 SVG를 한 번 지정하고, 연결/권한/작업 상태는 네이티브 체크·비활성 상태와 한국어 툴팁으로 갱신합니다. 오류 상태에는 오류 툴팁도 표시합니다. 과거 상태별 SVG는 호환 파일로 남아 있지만 현재 툴바는 사용하지 않습니다.

로컬 SVG 래스터화로16/24/32px 접촉 시트를 생성해 모양과 잘림을 시각 확인했습니다. SketchUp 툴바에서의 실제 픽셀 표시와 고DPI/밝은·어두운 테마 확인은 남아 있습니다.

## 검증

- MCP72개 모두 제목과11개 중 하나의 카테고리를 갖는지 계약 검사 통과.
- 툴바/컨트롤러15개 검사: 메뉴·기능 목록 열기/닫기, 상태 유지, 고정 아이콘, 권한·작업 상태 갱신 통과.
- 기능 목록 JavaScript의 검색/분류/빈 결과/복사/잘못된 카테고리 복구6개 로컬 DOM 검사 통과. 실제 브라우저 렌더링 검사는 아님.
- 브라우저 미리보기는 file: 프로토콜 보안 정책으로 차단되어 중단했습니다. 우회 접근하지 않았으며 기능 목록의 실제 브라우저 배치는 미확인입니다.

## 기능별 배정

| 기능 | 카테고리 | MCP 도구 |
| --- | --- | --- |
| 브리지 상태 | 연결·작업 | `sketchup_bridge_status` |
| 연결된 SketchUp 목록 | 연결·작업 | `sketchup_list_instances` |
| 모델 연결·권한 상태 | 연결·작업 | `sketchup_get_instance` |
| 연결 응답 확인 | 연결·작업 | `sketchup_ping` |
| 작업 진행 확인 | 연결·작업 | `sketchup_get_job` |
| 진행 중 작업 취소 | 연결·작업 | `sketchup_cancel_job` |
| 명령 결과 확인 | 연결·작업 | `sketchup_get_command_result` |
| 여러 편집을 한 번에 실행 | 연결·작업 | `sketchup_run_batch` |
| 모델 요약 | 조회·선택 | `sketchup_get_model_summary` |
| 선택 객체 조회 | 조회·선택 | `sketchup_get_selection_info` |
| 객체 선택 | 조회·선택 | `sketchup_set_selection` |
| 객체 검색 | 조회·선택 | `sketchup_find_entities` |
| 그룹·컴포넌트 내부 조회 | 조회·선택 | `sketchup_get_children` |
| 객체 상세 조회 | 조회·선택 | `sketchup_get_entity_info` |
| 치수·거리·형상 조회 | 조회·선택 | `sketchup_model_query` |
| 재질·태그·정의·장면 조회 | 조회·선택 | `sketchup_get_resources` |
| 입체 박스 | 그리기·곡면 | `sketchup_create_box` |
| 직사각형 | 그리기·곡면 | `sketchup_create_rectangle` |
| 원 | 그리기·곡면 | `sketchup_create_circle` |
| 연속 직선 | 그리기·곡면 | `sketchup_create_polyline` |
| 호·다각형·회전·경로 입체 | 그리기·곡면 | `sketchup_create_geometry` |
| 면 밀기·끌기 | 그리기·곡면 | `sketchup_push_pull` |
| 면·선·메시 그리기 | 그리기·곡면 | `sketchup_draw_geometry` |
| 평면·단면 결합 / Z 투영면 | 그리기·곡면 | `sketchup_project_surface` |
| 나선·계단·미끄럼틀·나사산 | 그리기·곡면 | `sketchup_create_spiral` |
| 직선 제어점으로 베지어 곡선·곡면 | 그리기·곡면 | `sketchup_create_bezier` |
| 이름·태그·재질·잠금 변경 | 편집·변환 | `sketchup_update_entity_properties` |
| 이동 | 편집·변환 | `sketchup_move_entities` |
| 회전 | 편집·변환 | `sketchup_rotate_entities` |
| 축척 | 편집·변환 | `sketchup_scale_entities` |
| 복제 | 편집·변환 | `sketchup_duplicate_entities` |
| 삭제 | 편집·변환 | `sketchup_erase_entities` |
| 그룹 만들기 | 편집·변환 | `sketchup_group_entities` |
| 내부 면·선·점 편집 | 편집·변환 | `sketchup_edit_geometry` |
| 대칭 변환 | 편집·변환 | `sketchup_mirror_entities` |
| 솔리드 합치기·빼기·교집합 | 편집·변환 | `sketchup_solid_operation` |
| 면 교차선 | 편집·변환 | `sketchup_intersect_faces` |
| 그룹·컴포넌트 독립화 | 컴포넌트·동적 규칙 | `sketchup_make_unique` |
| 컴포넌트 생성·교체·해체 | 컴포넌트·동적 규칙 | `sketchup_component` |
| 치수·기준점·축·공유 범위 편집 | 컴포넌트·동적 규칙 | `sketchup_component_edit` |
| 컴포넌트 부착·방향 동작 | 컴포넌트·동적 규칙 | `sketchup_component_behavior` |
| 동적 속성·수식·옵션 조회 | 컴포넌트·동적 규칙 | `sketchup_get_dynamic_component` |
| 동적 속성·수식·반복·재계산 | 컴포넌트·동적 규칙 | `sketchup_dynamic_component` |
| 두 짝 미닫이 창 | 컴포넌트·동적 규칙 | `sketchup_create_sliding_window` |
| 컴포넌트 분류·속성 | 컴포넌트·동적 규칙 | `sketchup_classification` |
| 재질·태그·정의 관리 | 재질·속성 | `sketchup_manage_resource` |
| 텍스처 관리 | 재질·속성 | `sketchup_texture_resource` |
| 면별 텍스처 위치·방향 | 재질·속성 | `sketchup_face_texture` |
| 사용자 속성 읽기·쓰기 | 재질·속성 | `sketchup_entity_attributes` |
| 기본 방향 보기 | 장면·보기 | `sketchup_set_view` |
| 모델·객체에 화면 맞추기 | 장면·보기 | `sketchup_zoom` |
| 카메라 위치·화각 | 장면·보기 | `sketchup_configure_camera` |
| 장면 관리 | 장면·보기 | `sketchup_scene` |
| 화면 표시 설정 | 장면·보기 | `sketchup_configure_display` |
| 화면 이미지 내보내기 | 장면·보기 | `sketchup_export_view` |
| 보기 프리셋 | 장면·보기 | `sketchup_view_preset` |
| 스타일 관리 | 장면·보기 | `sketchup_style` |
| 치수·주석 생성 | 주석·파일 | `sketchup_annotation` |
| 치수·주석 편집 | 주석·파일 | `sketchup_edit_annotation` |
| 모델·CAD 파일 입출력 | 주석·파일 | `sketchup_model_file` |
| 제작 기법 목록 | 기법 라이브러리 | `sketchup_library_list` |
| 제작 기법 상세 | 기법 라이브러리 | `sketchup_library_get` |
| 제작 기법 저장 | 기법 라이브러리 | `sketchup_library_save` |
| 제작 기법 관리 | 기법 라이브러리 | `sketchup_library_manage` |
| 제작 기법 실행·검증 | 기법 라이브러리 | `sketchup_library_run` |
| 기법 작업 상태 | 기법 라이브러리 | `sketchup_library_job` |
| 기법 패키지 가져오기·내보내기 | 기법 라이브러리 | `sketchup_library_transfer` |
| 건물 높이 근거 조회 | 지도·애드온 | `sketchup_addon_height` |
| 애드온 목록 | 지도·애드온 | `sketchup_addon_list` |
| 애드온 데이터 조회 | 지도·애드온 | `sketchup_addon_query` |
| 연결용 데모 작업 | 시험·진단 | `sketchup_start_demo` |
| 시험 모델 기능 검사 | 시험·진단 | `sketchup_run_self_test` |

[16/24/32px 아이콘 점검 이미지](../dist/shape-tools-0.17.0-icons.png)
