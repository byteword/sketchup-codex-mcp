# 컴포넌트 및 동적 컴포넌트 편집 — 0.16.0

2026-12-09. 사용자가 지정한 OneDrive의 0.15.0 소스를 확장한 시험 버전입니다. MCP 도구는 69개입니다. 실행 중인 설치 앱을 교체하거나 사용자 모델을 변경하지 않았습니다.

## 지원 범위

| 기능 | 도구와 동작 |
| --- | --- |
| 여러 단계 내부 편집 | 기존 이동·회전·축척·복제·삭제·속성·그룹화·독립화·박스 생성의 `target_path` 지원 유지 |
| 중첩 컴포넌트 교체·생성 | `sketchup_component`: replace / instantiate / convert / explode 등 기존 작업을 지정한 부모 내부에서 실행 |
| 내부 면·선 편집 | `sketchup_edit_geometry`: 선·면·점 추가, 꼭짓점 이동, 면 반전, 재질·숨김, 지우기·정리 등 기존 작업에 중첩 부모 지정 |
| 중첩 미러·속성·동작 | `sketchup_mirror_entities`, `sketchup_entity_attributes`, `sketchup_component_behavior`에 부모 경로 지원 |
| 공유 정의 전체 편집 | `target_path`와 `edit_scope="definition"`으로 공유 조상의 모든 배치에 반영. 기본 unique는 공유 조상을 거부 |
| 선택한 복사본끼리 독립화 | 새 `sketchup_component_edit`, action=partition. 선택한 배치는 새 정의를 함께 사용하고 나머지는 기존 정의 유지 |
| 정확한 크기·기준점 | component_edit resize. size_mm=[X,Y,Z], anchor=[0..1,0..1,0..1]. anchor 0은 최소, 0.5는 중심, 1은 최대 |
| 축·원점 변경 | component_edit set_axes. 형상 좌표와 모든 관련 배치 변환을 함께 보정해 실제 위치 유지 |
| 축척 초기화·정규화 | component_edit reset_scale은 배치 축척을 1로 되돌려 크기 변경. bake_scale은 축척을 내부 형상에 반영해 실제 형상 유지 |
| DC 조회 | 새 `sketchup_get_dynamic_component`: 인스턴스/정의/유효 속성, 수식, 옵션, 엔진 상태 및 하위 계층 조회 |
| DC 값·수식 | 새 `sketchup_dynamic_component`: set_values / set_formulas. LenX/Y/Z, 위치, 회전, 숨김, 재질, 사용자 속성, Copies 및 COPY·parent 참조 수식 저장 |
| DC 옵션·작성 | configure / create. 기존 컴포넌트에 속성 종류, 표시명, 읽기 전용·텍스트 입력·목록과 규칙을 작성 |
| DC 재계산 | redraw 또는 변경 후 기본 redraw=true. 활성 Dynamic Components 확장의 내부 redraw를 호출 |

## 공통 사용

`list_instances`로 현재 session_id/model_id를 얻고, `find_entities`/`get_children`로 경로를 찾습니다. 변경에는 기존 로컬 실행 허가, 새로운 command_id와 `expected_context=[]`가 필요합니다. UI의 그룹/컴포넌트 편집을 닫은 모델 루트에서 실행합니다. `dry_run=true`는 경로·공유·잠금·입력 검사를 수행하고 모델을 바꾸지 않습니다.

`target_path`는 편집할 **부모**의 루트부터 전체 ID 배열이며, entity_ids는 그 부모의 바로 아래 객체입니다. 기존 명령에서 생략하면 현재 편집 위치 기준 동작을 유지합니다. 이동·회전·미러·raw geometry 좌표는 모델 축 기준 mm입니다. 공유 조상의 다른 배치에 잠금이 있으면 전체 편집도 거부합니다. 한 복사본만 바꾸려면 바깥 공유 조상부터 make_unique한 뒤 매번 경로를 다시 조회합니다. 일반 컴포넌트 편집은 atomic batch에 넣을 수 있지만 DC 편집은 넣을 수 없습니다.

### 크기와 축 편집

component_edit의 scope는 instance(기본), selected, definition입니다. instance는 축/형상 편집 전에 각 대상을 독립화하고, selected는 같은 정의의 선택 객체끼리만 독립화합니다. definition은 모든 배치에 반영합니다. resize/reset_scale은 scope=instance와 명시한 entity_ids에만 적용하며 정의를 복사하지 않습니다.

크기는 회전된 객체의 **자체 축 방향을 월드 변환한 길이**이며 모델축 정렬 bounding box 크기가 아닙니다. 비균일 부모 축척으로 전단이 생긴 경우 거부합니다. 평평한 0두께 축은 resize할 수 없습니다. set_axes의 origin_mm, xaxis, yaxis는 변경 전 정의 좌표이며 두 축은 직교해야 합니다. bake_scale의 definition 범위는 첫 기준 배치의 로컬 축척을 사용해 정의와 모든 배치를 보정합니다. 다른 배치의 상대적인 축척은 남을 수 있습니다. 반전 방향은 보존합니다.

```json
{
  "action": "resize", "target_path": ["100"], "entity_ids": ["200"],
  "scope": "instance", "options": {"size_mm": [1200, 100, 900], "anchor": [0.5, 0.5, 0]}
}
```

예시는 도구별 인수만 표시합니다. session_id, model_id, command_id, expected_context는 공통으로 추가해야 합니다. 축/축척 정규화는 직접 자식 최대 5,000개와 정의의 직접 배치 최대 1,000개를 지원하며 면·선·기준점·그룹·컴포넌트 이외의 형상은 거부합니다. Live Components는 지원하지 않습니다.

## 동적 컴포넌트

instance_path는 변경할 DC 루트까지의 전체 경로입니다. updates[].path는 그 루트부터의 **상대** 경로입니다. 루트는 ComponentInstance여야 하며 하위 그룹에도 속성을 설정할 수 있습니다. 저장 위치는 instance(개별 배치 값) 또는 definition(기본값·작성 메타데이터)입니다. 하위 그룹의 DC 속성은 그룹 인스턴스에 저장합니다.

- set_values: 리터럴 값. 기존 수식을 몰래 지우지 않으며 수식 속성에 리터럴을 쓰면 거부합니다.
- set_formulas: formula 문자열, 선택적 formula_units. formula=null은 지정 저장 위치의 수식을 삭제합니다. 인스턴스의 수식을 지워도 정의의 수식은 남을 수 있습니다.
- create/configure: storage=definition 필수. 기존 컴포넌트에 속성과 규칙을 작성하며 새 형상 자체를 만들지는 않습니다. access는 NONE/VIEW/TEXTBOX/LIST입니다. options가 있으면 LIST를 설정합니다.
- redraw: updates 생략. 자체 수식 평가기를 구현하지 않고 설치된 DC 엔진을 호출합니다.

값 종류 kind는 length/number/string/boolean입니다. LenX/Y/Z 및 X/Y/Z는 기본 length이며, 그 외 값은 리터럴 종류에서 추론합니다. length_unit은 mm(기본)/cm/m/in이며 입력 값과 목록 값을 네이티브 inch로 변환합니다. boolean은 1/0으로 저장합니다. 수식 문자열은 단위 변환 없이 전달하며 formula_units는 INCHES/CENTIMETERS/FLOAT/STRING을 지정합니다. 회전의 리터럴 값은 number로 전달합니다. 한글·이모지 옵션은 DC 창의 escape/unescape 형식으로 인코딩합니다.

```json
{
  "instance_path": ["100", "200"], "action": "create", "storage": "definition",
  "updates": [
    {"name": "width", "kind": "length", "value": 1200, "label": "폭", "access": "TEXTBOX"},
    {"name": "LenX", "formula": "width", "formula_units": "INCHES"},
    {"name": "finish", "kind": "string", "value": "oak", "label": "마감", "options": [
      {"label": "목재", "value": "oak"}, {"label": "흰색", "value": "white"}
    ]}
  ]
}
```

하위 반복 부재에는 예를 들어 `path=["300"]`, name=Copies, value=4와 name=X, formula=`COPY*parent!spacing`을 설정할 수 있습니다. spacing 속성과 부재 형상은 먼저 준비해야 합니다. 목록 사용자 속성을 재질에 연결하려면 Material 수식도 별도로 작성합니다.

공유된 조상 또는 공유 정의에 쓰는 경우 `affect_all_instances=true`가 필요합니다. 여러 조립체가 변경한 하위 정의를 공유하면 그 조립체들의 상위 컴포넌트도 재계산 대상에 포함합니다. 한 배치만 바꾸려면 먼저 필요한 조상을 독립화합니다. 재계산은 최대 25개 포함 컴포넌트, 업데이트는 최대 64개, 리터럴 Copies는 0..1000입니다. 수식으로 계산되는 Copies의 크기와 수식 자체의 올바름은 DC 엔진의 책임입니다. 변경 결과의 redraw_root_count를 미리보기에서 확인할 수 있습니다.

DC 확장이 없거나 지원되는 redraw 서명이 없으면 변경 전에 오류를 반환합니다. `redraw=false`로 속성만 저장할 수 있지만 형상은 재계산되지 않습니다. 재계산 후 하위 객체 ID가 바뀔 수 있으므로 다시 조회해야 합니다. 읽기는 기본 깊이 4, 최대 8, 최대 100항목 및 응답 크기 한도가 있습니다. 전체 공유/잠금 탐색은 32단계, 20,000엔티티 이내입니다.

## 검증 및 실기 제한

모델 형상과 Undo 검사는 테스트 대역이며, Named Pipe 자체와 .NET/Ruby/MCP 통신은 실제 Windows 구현으로 검증합니다.

이번 환경에서 격리된 빈 SketchUp 2020 모델을 별도 프로세스로 시작했으나 RubyStartup 결과가 생성되지 않았습니다. 해당 시험 프로세스만 종료했습니다. **실제 SketchUp에서 축 변경/형상 보존/Undo, DC 수식 평가·Copies 생성·옵션 창 표시·재계산 Undo는 아직 검증하지 못했습니다.** 내부 redraw는 공식 안정 API가 아니므로 시험 배포입니다. 엔진 호출 성공은 수식 결과가 맞다는 보장이 아니며 결과의 속성·형상을 다시 확인해야 합니다.

동적 컴포넌트의 수식 기능은 [SketchUp 공식 함수 목록](https://help.sketchup.com/en/sketchup/dynamic-component-supported-functions)을 따릅니다. 내부 redraw 호출 방식은 [개발자 커뮤니티의 설명](https://community.sketchucation.com/topic/139329/force-a-redraw-after-a-value-is-entered-in-the-vcb)과 설치된 DC 1.7.0의 공개 JavaScript 옵션/단위 처리 코드를 확인했습니다. 엔진 Ruby 소스를 해독하거나 변경하지 않았습니다.

## 배포

`dist/sketchup-codex-mcp-0.16.0-test.zip`은 실행파일 2개, config 2개, RBZ 1개만 담습니다. GUI·MCP 어댑터·RBZ를 같은 버전으로 교체하고 재시작해야 새 도구를 사용할 수 있습니다. 설치 앱 자동 교체는 하지 않았습니다. 먼저 별도 시험 모델에서 중첩 변환, 공유 정의의 다른 배치, 잠금, 단일 Undo, DC 수식과 반복 부재를 확인해야 합니다.

## 최종 자동 검사 — 2026-12-09

- Ruby 회귀 339개 / 2,470 assertions 통과. 컴포넌트 12개, DC 13개 포함. 추가 중첩 교체/회전·축척 부모의 raw geometry 검사도 통과.
- MCP STDIO 계약·입력·응답 37개 통과.
- 실제 Windows Named Pipe 통합 16개 통과. 새 DC 조회/쓰기, 권한, 미리보기, 결과 재전송 및 모델 격리를 포함.
- 합계 392개, 실패·오류·건너뜀 0. 전체 Ruby 실행 이후 검사 3개를 추가해 컴포넌트 12개와 DC 13개를 다시 통과시켰음.
- 형상/Undo/DC 엔진은 테스트 대역. 실제 SketchUp/DC 재계산 검증은 미완료. 별도 애드온/외부 서비스 전체 회귀를 재실행한 결과는 아님.
