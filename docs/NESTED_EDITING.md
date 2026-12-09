# 그룹 구조를 유지하는 중첩 편집

> 이 문서는0.15.0 초기 구현 이력입니다.0.16.0은 지원 도구를15개로 확대하고 `edit_scope="definition"`으로 공유 정의 전체 편집을 명시적으로 지원합니다. [최신 범위](COMPONENT_EDITING_0.16.0.md)를 우선 참고하세요.

0.15.0 소스의 개발 변경입니다. 실행 중인 확장에 자동 적용되지 않으며, 빌드한 GUI·MCP 어댑터·RBZ를 함께 설치한 뒤 재시작해야 합니다.

그룹 안의 그룹, 컴포넌트 안의 그룹/컴포넌트 등 여러 단계 아래의 객체를 `target_path`로 지정해 편집합니다. 부모를 해체하거나 편집 화면을 열지 않고 지정한 부모의 바로 아래 객체에 명령을 적용합니다. 기존 부모의 ID·계층·변환은 유지합니다. `make_unique`와 그룹화로 변경한 하위 경로는 다시 조회해야 합니다.

## 지원 명령

다음 기존 도구에 선택 인수 `target_path`를 추가했습니다. 도구 개수는 바뀌지 않습니다.

| 도구 | 중첩 위치에서의 동작 |
|---|---|
| `sketchup_update_entity_properties` | 이름·태그·재질·숨김·잠금 변경 |
| `sketchup_move_entities` | 이동 |
| `sketchup_rotate_entities` | 회전 |
| `sketchup_scale_entities` | 축척 변경 |
| `sketchup_duplicate_entities` | 복제 |
| `sketchup_erase_entities` | 명시한 객체 삭제 |
| `sketchup_group_entities` | 지정한 자식들을 새 하위 그룹으로 묶기 |
| `sketchup_make_unique` | 지정한 자식 그룹/컴포넌트 정의 독립화 |
| `sketchup_create_box` | 지정한 부모 내부에 박스 그룹 생성 |

`target_path`를 생략하면 기존의 현재 편집 위치 기준 동작을 유지합니다. 다른 도구에는 이 인수를 전달할 수 없습니다. `run_batch`에서는 지원되는 각 단계의 `arguments.target_path`로 서로 다른 부모를 지정할 수 있으며, 전체 묶음의 Undo는 한 번입니다.

## 경로와 실행 순서

1. SketchUp에서 현재 그룹 편집을 끝내 최상위 모델로 나옵니다. 새 경로 지정 방식은 `expected_context=[]`일 때만 실행됩니다. 열린 편집 위치에서는 네이티브 API의 좌표 해석이 달라질 수 있어 이 조건을 검사합니다.
2. `list_instances`로 현재 세션·모델을 확인합니다. `find_entities(scope="model")` 또는 `get_children`으로 대상 객체의 전체 경로를 읽습니다.
3. 대상의 `parent_path`를 `target_path`로, 대상의 `persistent_id`를 `entity_ids`로 전달합니다. 박스 생성은 부모의 `instance_path`를 사용합니다. `target_path=[]`는 모델 루트입니다.
4. 기존과 같이 SketchUp 패널의 실행 권한, 최신 `next_command_id`, `dry_run`을 사용합니다. 미리보기와 실제 실행에는 서로 다른 명령 ID가 필요합니다. 시간 초과 때에는 결과를 조회하며 자동 재전송하지 않습니다.

예를 들어 조회된 경로가 `["100", "200", "300"]`인 객체를 이동한다면, `100 → 200`은 그대로 두고 아래와 같이 `300`을 편집합니다. 아래 ID는 설명용이며 실제 조회 결과로 교체해야 합니다.

```json
{
  "session_id": "조회한 현재 세션 UUID",
  "model_id": "조회한 현재 모델 UUID",
  "command_id": "직전 get_instance의 next_command_id",
  "expected_context": [],
  "target_path": ["100", "200"],
  "entity_ids": ["300"],
  "delta_mm": [100, 0, 0],
  "dry_run": true
}
```

경로는 루트부터 순서대로 최대 32개의 영구 ID 문자열입니다. 각 단계의 실제 부모 관계·유효성·객체 종류를 검사합니다. 이동량·회전축·회전 중심·축척 중심·생성 원점은 모두 기존의 **모델 축 기준**입니다. 회전·비균일 축척·반전된 조상의 변환을 누적해 대상 부모의 로컬 좌표로 변환합니다. 역변환할 수 없는 조상은 거부합니다.

## 공유 정의와 잠금

경로에 잠긴 부모가 있으면 `locked_context`, 여러 배치가 같은 정의를 공유하는 부모가 있으면 `shared_edit_context`로 차단합니다. 미리보기에도 같은 검사를 적용합니다. 부모의 자동 독립화는 하지 않습니다.

한 배치만 편집하려면 공유된 조상을 바깥쪽부터 `make_unique`로 독립화하고, 매번 하위 경로를 다시 조회한 후 다음 단계로 진행합니다. 독립화할 객체 자체는 `entity_ids`에, 그 객체의 부모는 `target_path`에 지정합니다. 이 과정의 각 명령은 별도의 Undo입니다. 컴포넌트 복제는 기존처럼 정의를 공유하고 그룹 복제는 복제본의 상위 정의를 독립화합니다.

## 검증 — 2026-12-09

- GUI·MCP 어댑터와 검사 실행 파일 빌드 성공.
- Ruby 회귀 314개 / 2,354 assertions 통과. 이 중 새 중첩 편집 검사는 14개입니다.
- MCP STDIO 계약·입력 검사 35개 통과.
- 실제 Named Pipe를 거친 MCP → GUI 허브 → Ruby 통합 검사 15개 통과. 새 중첩 편집 검사에서 권한, 미리보기, 경로, 이동·복제, 선택/편집 위치 유지 및 명령 재실행 방지를 확인했습니다.
- 합계 364개, 실패·오류·건너뜀 0. 모델·형상·Undo는 테스트 대역을 사용했습니다. 실제 SketchUp 모델의 수동 검증 및 새 빌드 설치는 아직 하지 않았습니다. 별도 AddOn/외부 서비스 전체 검사를 재실행한 결과는 아닙니다.

실기 확인 시 작은 테스트 모델에서 그룹 → 컴포넌트 → 그룹을 만들고, 부모 회전/축척 후 내부 이동·회전·복제와 각 Undo를 확인합니다. 공유 부모 독립화 후 경로 재조회도 확인해야 합니다.

구현은 [SketchUp Group API](https://ruby.sketchup.com/Sketchup/Group.html)의 정의 공유 규칙을 따르며 `definition.entities`를 사용하기 전에 모든 조상의 공유 여부를 검사합니다.
