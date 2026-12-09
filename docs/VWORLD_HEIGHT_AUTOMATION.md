# 객체 지정형 높이 조회 — Probe 0.15.0 / VWorld 0.3.0

2026-10-31. 건물의 정확한 복원보다 주변 배치·규모를 확인하는 매스 작업용이다. 기본 순서는 **대응 건물의 hg → 같은 윤곽 내부의 시설물 상대높이 → 사유와 후보값을 남긴 미확정**이다. 층수로 임의 높이를 만들지 않는다. 이 조회는 SketchUp 형상을 변경하지 않는다.

## 한 번 준비할 것

1. Probe/MCP 0.15.0과 `AddOns/vworld/`의 다섯 소스 파일을 설치한다. 구형 MCP에서도 새 Probe에 `sketchup_addon_query`의 `operation: height_workflow`로 접근할 수 있다. 연결 복구 기능은 새 MCP 실행파일까지 재시작해야 적용된다.
2. Probe → AddOns에서 바뀐 소스를 확인하고 활성 체크·설정 저장. 빈 키는 기존 DPAPI 키를 유지한다. 해시가 달라진 소스를 MCP가 대신 활성화할 수 없다.
3. 모델마다 기준점·위치 변환을 `configure`로 등록한다. +Y 정북, mm 좌표, 회전 없는 지역 평면 근사이며 `lon0`, `lat0`, `origin_mm:[x,y]`, `mm_per_lon_degree`, `mm_per_lat_degree`를 사용한다. 지리 위치가 없는 모델에서 객체만으로 실제 위치를 추측하지 않는다. SITE 같은 기준 그룹의 전체 경로와 현재 session/model ID를 사용한다.
4. `viewer` 또는 AddOns의 자동 높이 조회 버튼으로 로컬 지도를 열고 3D API 키와 필요한 등록 URL을 직접 입력해 시작한다. 지도 준비 후 창을 열어 두면 표본 조회는 자동이다. Probe의 DPAPI 키를 브라우저로 복호화·전달하지 않는다. 브라우저 키는 지도 세션에서만 쓰며 중지하면 지운다.

지리 기준의 한 번 등록은 현재 연결된 모델 식별자에 적용된다. SketchUp에서 문서를 다시 열어 session/model ID가 달라지거나 기준점이 변경되면 기존 좌표 변환을 확인해 재등록한다. 오래된 모델 경로만으로 다른 문서에 지리 기준을 자동 적용하지 않는다.

## AI가 반복할 최소 절차

`sketchup_list_instances`로 현재 session/model을 확인하고, 대상의 **전체 instance_path**를 조회한다. 이후 아래 도구 한 번으로 객체의 하위 수평 면을 모두 처리한다. 모델 ID·요청 UUID는 기술적 식별자이며 매번 사용자에게 질문할 필요가 없다.

```javascript
sketchup_addon_height({action:"query", addon_id:"vworld",
  session_id:currentSession, model_id:currentModel,
  targets:[objectInstancePath], request_id:newUuid, mode:"hg_first"})
// 반환 job_id로 get. 각 페이지 next_offset을 따라간다.
sketchup_addon_height({action:"get",job_id:jobId,offset:0,limit:25})
```

`mode: facility_only`면 hg 조회를 생략하고 동일한 자동 표본·판정을 사용한다. MCP 목록에 새 도구가 아직 없으면 같은 인자를 `sketchup_addon_query({addon_id:"vworld",inputs:{operation:"height_workflow",...args}})`에 넣는다. 이 경우 inputs 안의 addon_id는 생략한다.

`state=completed`와 `usable=true`일 때만 모델 생성에 사용한다. 개별 `status=resolved`의 `height_m`/`height_mm`, `method`, `confidence`, 원본 `path`를 함께 읽는다. 미확정에는 `reason`, `relative_status`, `candidate_hg`, `relative_candidate_m`, 표본 수·편차·각 측정값을 남긴다. 실패한 job의 일부 행은 진단용이며 적용하지 않는다. `cancel`은 조회 작업만 중단한다.

## 사람이 개입하지 않는 처리와 규칙

| 단계 | 자동 처리 | 남기는 근거 |
|---|---|---|
| 원본 수집 | 그룹/컴포넌트 하위 수평 면, 큰 그룹 분할 조회, 동일 XY 중복 제거 | 전체 경로, 중복 source_paths, 원본 지문 |
| 건물 조회 | 약 100m 격자 캐시, 응답 잘림/크기 초과 시 범위 이분할 | 대응 후보 3개, hg 원값, 겹침·거리 |
| hg 선택 | 덮임45%·IoU25%, 완화20%·10%, 또는 중심5m·면적비0.5~2 | overlap / relaxed_overlap / nearby_5m |
| 불확실 대응 | 차순위 점수가 최상위의90% 이상이면 보완으로 이동 | ambiguous_candidates |
| 표본 배치 | 삼각분할 내부점, 중정 제외, 중복10mm 제거, 최초5점+추가최대4점 | 요청한 위경도만 접수 |
| 3D 조회 | 근접 타일 묶음, 카메라 이동, 지형/모델 로딩 대기, 최초 표본 부족·불안정 시 추가점 | 표면고도−동일 지점 지형고도 |
| 상대높이 선택 | 유효1.5~150m, 최소3점, 중앙값, 편차≤max(5m, 중앙값의50%) | sampled_approximation / 부족·불안정 사유 |
| 결과 안전성 | 기준점/원본 지문 재검사, 큰 부모의 자식 목록도 재검사 | 변경 시 usable=false |
| 재조회·복구 | 요청 UUID 중복 접수 방지, job 영수증, 모델 변경 없이 취소 | job_id, 최종 상태, UTC 조회시각 |

hg 유효 범위는0.5~300m이다. API 오류도 시설물 조회로 보완하지만 원인은 `api_query_failed`로 남긴다. 상대높이는 지붕 형상·LOD·지형 보간·수목 등에 영향을 받는 근삿값이다. 양수 hg가 확실히 대응하면 상대높이로 덮어쓰지 않는다. 중정은 표본에서 제외하되 현재 대응 점수의 원본 면적은 외곽 링 기준이다.

하나의 요청은 대상25개, 수평 윤곽2,000개, 동시 작업2개, 30분 제한이다. 과도한 범위는 나눈다. 직접 지정한 Face는 128점 이상 또는 구멍이 있으면 컨테이너 지정을 안내한다. 세션당64개 작업 한도 이후에는 진행 작업 종료 후 Probe를 재시작한다. 저장 결과의 중복 경로는 MCP 응답에서32개까지만 표시하며 전체는 job 파일에 있다.

## 기법 원본·등록·이동

순수 계산 규칙은 `AddOns/vworld/height.js`. `scripts/generate-height-techniques.py`가 동일 코드로 다음 세 기법을 만든다. 현재 사용자 라이브러리에 각각 검증·활성화했다.

- `geo.vworld-height-samples`: 면·좌표 변환 → 내부 표본.
- `geo.vworld-height-select`: API 후보·원본 면 → hg 또는 보완 사유.
- `geo.vworld-height-fallback`: 표본 → 중앙값 또는 미확정 사유.

원본은 `techniques/vworld-height-*/`, 기법 입력은 JSON 문자열을 최대4096자씩 나눈 `payload_chunks`다. 이 세 기법은 오프라인 계산만 한다. 네트워크·원본 수집·작업 수명은 Probe의 `sketchup_addon_height`가 연결한다. AI가 세 기법 사이에서 데이터를 수동으로 옮길 필요가 없다. 규칙 수정 시 생성기를 실행하고 검증 후 새 revision을 등록한다.

프로젝트 프로필과 결과는 `%LOCALAPPDATA%/SketchUpCodexMcp/AddOns/HeightWorkflows/`의 `profile-*.json`, `job-*.json`이다. 실제 경로는 configure의 profile_path가 기준이다. 결과는 빌드 정리로 지워지지 않으며 API 키는 포함하지 않는다. 기법 등록본은 `%LOCALAPPDATA%/SketchUpCodexMcp/Library`. 다른 PC에는 소스/techpack과 필요한 결과만 옮기고, 키·모델 session/model ID·지리 기준은 다시 설정한다.

## 연결 끊김을 다루는 원칙

기존 사고는 Python 후처리 오류가 자신이 연 MCP adapter를 종료하면서 소유 권한을 반환한 경우였다. 작업마다 별도 adapter를 만들지 않고 지속 MCP 연결을 사용한다. 조회는 제어 소유권이 필요하지 않으며, 새 높이 job은 Probe 소유로 실행되어 요청한 adapter가 끊겨도 계속된다.

0.15.0은 OS가 확인한 동일 PID와 프로세스 수명 동안의 resume token이5초 안에 재연결하면 기존 owner를 유지한다. 전송 장애 후 명령을 재전송하지 않는다. adapter 실제 종료, 유예 만료, Probe 종료, 사용자 중지에는 기존 권한 회수를 유지한다. 완료 여부 불명인 모델 변경은 명령 영수증으로 확인하고 중복 실행하지 않는다. Probe 자체가 재시작되면 미완료 높이 job은 interrupted로 읽히며 새 읽기 전용 조회로 시작한다.

## 검증 범위

새 순수 규칙20검사, 브라우저 큐·결과 전송 코디네이터11검사, 실제 DPAPI/worker/loopback을 사용하는 모의 모델·API 통합69검사, 생산 연결 코드를 사용하는 격리 named-pipe 복구9검사, MCP stdio33검사, 기존 애드온60검사 통과. 세 기법의 설치 라이브러리 verify도 통과했다. 전체 과거 테스트 통과 수를 이번 재실행으로 합산하지 않는다.

이전 수유동 작업에서는 실제 WFS·3D API로1,329개 매스를 검증했지만, **새 0.15.0 객체 자동화 전체 경로의 실모델/실서비스 검증은 별도**다. 현재 설치·브라우저 초기화 후 확인해야 한다. 이 기능은 자동 압출을 포함하지 않는다. 기존 매스 기법에 검증된 높이값을 전달하고 명시적인 모델 작업으로 실행한다.

배포 마무리: 사용자 설치 폴더의 실행파일·소스 교체 및 새 RBZ 배치 완료. 사용자가 기존 확장을 제거했으므로 RBZ 재설치가 필요하며, MCP 재시작과 VWorld 소스 재활성화 후 사용할 수 있다. 이 단계에서 SketchUp은 종료 상태이고 실모델은 변경하지 않았다.
