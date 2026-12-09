# 건물 높이 API와 시설물 상대고도 검토 — 2026-10-31

## 사용 기준

사용자는 **양수인 `hg`를 우선하고, 시설물 상대높이를 보완으로 사용**하도록 지정했다. 이번 전체 매스 작업에서는 층수×층고 또는 이웃 건물 평균 추정을 적용하지 않는다. 원본 윤곽의 XY와 기준 Z를 유지한 기둥형 매스가 목적이다.

## 확인한 API와 원응답

- [GIS건물통합 WFS 공식 설명](https://www.vworld.kr/dtna/dtna_apiSvcFc_s001.do?apiNum=76)은 `/ned/wfs/getBldgisSpceWFS`, `dt_d010`의 `hg`를 높이(m)로 정의한다. 공식 출력 예시 자체에도 0이 있다. 단위나 필드 선택 오류는 확인되지 않았다.
- 지난 50m 범위를 다시 조회한 실제 원응답은 79건 중 54건의 `hg`가 0이었다. 파서가 양수를 0으로 바꾼 것이 아니다. 그중 32건에 지상층수가 있지만, 최신 사용자 기준에 따라 층수 추정은 쓰지 않는다.
- `hg=0`은 건축물 속성의 값이며 VWorld 3D 모형의 표면 높이가 없다는 뜻은 아니다. 원자료가 0으로 등록된 행별 원인은 이 조회만으로 확정할 수 없다.
- 응답에는 `ground_floor_co`, `undgrnd_floor_co`, `buld_nm`, `data_creat_change_de` 등 기존 정규화 결과에 포함되지 않던 속성도 있다. 진단 helper는 기존 승인 소스와 동일한 고정 endpoint를 통해 조회하고, 인증 문자열을 제거한 GeoJSON만 별도 저장한다. 키 승인·복호화는 기존 AddOnService가 처리한다.

## 사용자가 확인한 시설물 상대높이

사용자 제공 지도: [VWorld 3D 지도](https://map.vworld.kr/map/dtkmap.do?mode=MAPW201). 건물 클릭 정보창이 아니라 **높이 측정 도구**였다. 실제 화면에서 시설물 상대고도 9.83m, 시설물 절대고도 47.50m, 지형 절대고도 37.67m 표시를 확인했다.

공개 지도 스크립트와 SDK에서 확인한 호출 경로:

1. `mapController.toggleMeasureHeight()` → `vw.MeasureHeight.start()`.
2. `ws3d.viewer.map.startMeasureHeight()`가 3D 표면 선택 모드를 시작한다.
3. SDK가 선택한 표면 위치의 고도와 같은 좌표의 지형 높이(`scene.globe.getHeight`)를 취득한다. 지형 수정 객체가 있으면 그 바닥 고도를 고려한다.
4. 표면 고도 − 지형 고도를 계산하고 `measureHeightModeMessageFunction` / `onMeasureHeightChange`로 전달한다.

따라서 이 값은 한 건물에 고정된 대장 속성 API가 아니라 **3D 엔진의 지점 측정값**이다. 지붕/옥탑/처마/벽면, 지형, 로딩된 모형 상세도에 따라 달라질 수 있다. `hg`의 결측과 모순되는 현상이 아니다. 수직 기준이 확인되지 않은 절대고도를 그대로 건물 높이로 쓰지 않는다.

확인한 공식 공개 구현: [지도 이벤트](https://map.vworld.kr/js/dtkmap/map.event.js?ver=2026061901), [지도 기능](https://map.vworld.kr/js/dtkmap/map.function.js?ver=2026081101), [VWorld SDK](https://map.vworld.kr/js/ws3dmap/WS3DRelease3/VWViewerStartup.v30.min.js?ver=2026102802), [WS3D 엔진](https://map.vworld.kr/js/ws3dmap/WS3DRelease3/WSViewerStartup.js). 특정 SDK 버전의 구현 확인이며 독립적인 일괄 REST 높이 API가 확인된 것은 아니다.

## 전체 조회와 반복 처리

`3D block`은 현재 최상위 `192913`, 67개 하위 그룹, 1,452개 면이다. 이전 `141691/192913` 경로를 재사용하지 않는다. 전체 약 586×547m를 100m 타일 및 한도 초과 시 추가 분할로 조회했다.

타일 응답의 `feature.id`는 요청마다 달라질 수 있었다. 서로 다른 ID를 다른 건물로 취급하면 같은 후보가 중복되어 매칭이 잘못 보류된다. 따라서 속성과 도형이 동일한 응답을 중복 제거한다. PNU만으로 중복 제거하면 한 필지의 여러 건물을 잃으므로 그렇게 하지 않는다. 이번 수집 2,231행은 중복 제거 후 1,819건이다.

대략 매칭은 기존 면적 겹침 판정에 완화 단계(원본 덮임 20%, IoU 10%)와 제한된 근접 단계(중심 5m 이내, 면적비 0.5~2)를 추가한다. 서로 다른 두 후보의 점수가 거의 같은 경우는 계속 보류한다. 동일 API 건물의 분할된 원본 윤곽은 각각 원형대로 유지할 수 있다.

전체 계획의 큰 원본 스냅샷을 네 번 반복하면 JS 메모리 한도 64MiB에 도달했다. 새 `geo.vworld-massing-full` 기법은 한 번에 원본 하위 그룹 하나를 읽고 작은 묶음으로 생성한다. 기존 보수적 기법은 보존한다. 큰 작업은 여러 Undo 작업이며, 최종 매스 그룹을 별도로 묶는다.

## 상대고도 보완 수집기

`scripts/serve_vworld_relative.py --output <수집 폴더>`가 127.0.0.1에만 측정 창을 제공한다. `workflows/vworld-relative-height.html`은 사용자가 브라우저에 직접 넣은 키로 공식 3D SDK를 로드한다. 키는 서버/결과 파일에 저장하지 않고 Probe DPAPI 키를 브라우저로 전달하지 않는다.

원본 윤곽 내부의 삼각형 표본을 최대 5개 만들고, 지도를 해당 타일로 이동해 모형을 로드한 뒤 `scene.sampleHeightMostDetailed`와 `scene.globe.getHeight`의 차이를 기록한다. 이는 같은 지형 차감 개념의 일괄 표면 샘플링이며, 특정 픽셀을 클릭하는 UI 측정과 완전히 동일한 표본은 아니다. 실제 SDK/권한/로드 상태에서 실행 결과를 별도 확인해야 한다.

`supplement_relative`는 양수 `hg`가 이미 채택된 건물을 바꾸지 않는다. 상대고도 1.5~150m 범위의 유효 표본이 3개 이상이어야 하며, 편차가 `max(5m, 중앙값×0.5)`보다 크면 보류한다. 채택 시 중앙값을 사용하고 모든 원표본/편차/조회시각을 남긴다. 지면만 잡히거나 표본이 부족한 경우 0m 건물로 만들지 않는다. 보류 위치에는 원인과 확인된 후보 높이를 텍스트로 표시한다.

작업 파일: `scripts/vworld_full_block.py`(전체 수집), `scripts/vworld_approximate.py`(대응/높이 선택), `scripts/vworld_full_apply.py`(계획/적용), `techniques/vworld-massing-full`(고정 기법). `--output` 폴더에 입력·원응답·판정·계획·명령 결과를 남긴다. 적용 기록이 있으면 자동 재실행을 거부하므로 불확정 제출은 job/command 조회로 먼저 확인한다.

## 저장 위치와 재사용 순서

- 편집 가능한 원본: 저장소의 `techniques/vworld-massing-full/` 및 `scripts/vworld_*`, `workflows/vworld-relative-height.html`.
- Probe 등록본: `%LOCALAPPDATA%/SketchUpCodexMcp/Library/` 아래 revision/commit 저장소. 직접 파일을 바꾸지 않고 `library_save` → verify/activate로 등록한다. 다른 PC는 소스 또는 techpack으로 다시 등록한다.
- 이번 원응답·윤곽·판정·명령 영수증·CSV: 저장소의 `dist/vworld-full-20261031/`. Git 제외 폴더이므로 다른 PC에서 증거를 이어 보려면 이 폴더를 별도로 복사한다. **이전 모델 세션의 적용 계획은 재사용하지 않는다.**
- 키: Probe 서버 조회는 기존 사용자 DPAPI/소스 승인 계약을 사용하고, 3D 조회 창은 사용자가 키를 직접 입력한다. 다른 PC에서는 키를 재등록한다.

현재 전체 수집기는 이번 수유동 모델(`261023_대지`, 최상위 `SITE`/`3D block`, 두 PNU)에 맞춘 작업 스크립트다. 일반 임의 대지를 자동 식별하는 도구는 아니다. 다른 대지는 대상 식별·정합 설정부터 바꿔야 한다.

같은 대지의 새 작업은 **새 출력 폴더**, SketchUp 최상위 편집 상태, 로컬 MCP 허가 상태에서 진행한다. `$probeRoot`는 설치 폴더, `$python`은 Python 실행 경로, `$helper`는 현재 Probe 라이브러리에 맞춰 빌드한 `VWorldQuery.exe`의 절대 경로다. helper 빌드는 `Invoke-VWorldMassing.ps1`의 C# 컴파일 부분과 동일하며 `System.Web.dll` 참조가 필요하다.

간편 진입점은 `scripts/Invoke-VWorldFullBlock.ps1 -Probe <SketchUpPipeProbe.exe 경로> -Output <새 폴더> -Stage <단계>`다. `Collect → Plan → Measure → Plan → Apply → Verify` 순서로 실행한다. Collect가 helper를 자동 컴파일한다. Measure는 서버를 실행하고 기다리므로 창의 측정/저장 완료 뒤 Ctrl+C로 종료한다. 이후 새 실행은 재질·그룹명에 실행 시각을 붙여 같은 날 재사용 시 이름 충돌을 피한다.

```powershell
# 1. 원본 전체 스캔 + 승인된 API 타일 조회
& $python scripts/vworld_full_block.py --probe $probeRoot --helper $helper --output $out
# 2. hg 판정과 계획만 생성 (모델 변경 없음)
& $python scripts/vworld_full_apply.py --probe $probeRoot --output $out
# 3. 창에 키 입력 → 지도 시작 → 상대높이 전체 조회
& $python scripts/serve_vworld_relative.py --output $out --port 8775
# 조회 완료·결과 저장 확인 후 창에서 중지/키 지우기, 서버 Ctrl+C
# 4. 저장된 상대높이를 포함한 최종 계획 확인
& $python scripts/vworld_full_apply.py --probe $probeRoot --output $out
# 5. 확인한 판정으로 새 매스와 미생성 Text 생성
& $python scripts/vworld_full_apply.py --probe $probeRoot --output $out --apply
# 6. native 결과/원본 보존 확인, 표본 부족 후보값도 Text에 보존, CSV 출력
& $python scripts/vworld_full_verify.py --probe $probeRoot --output $out
```

`--apply --wait-relative`는 hg 매스를 먼저 만들고 별도 실행 중인 측정 창의 결과를 기다리는 옵션이다. 이번에는 이 방식으로 병행했다. 적용 도중 실패하면 명령/작업 결과부터 확인하며 같은 적용을 처음부터 재실행하지 않는다. verify의 Text 수정도 영수증이 있으면 재전송을 거부한다.

매스는 하나의 최상위 그룹 안에 API/상대높이 출처별로 분류한다. 미생성 Text는 원래 XY 위치의 지시선 주석이며, 현재 bridge가 Text를 그룹 대상으로 지원하지 않아 모델 최상위에 둔다. 기존 18동 시험 그룹은 삭제하지 않고 숨긴다. 모델 파일 저장은 별도 사용자 작업이다.

## 실제 적용 결과 — 2026-10-31

- 원본1,452개 = 생성1,329개 + 미생성 Text123개. 생성은 `hg`684개(2.90~71.27m), 시설물 상대고도645개(1.63~82.57m)다. 원본 면 분할을 유지하므로 건축물 대장상 고유 건물 수와 같다는 뜻은 아니다.
- 루트그룹 `250580`, 이름 `VWorld_3Dblock전체_1329동_20261031`. 회색 API 매스와 연한 노란색 상대고도 보완 매스를 하위 분류했다. 기존18동 그룹200562는 숨김.
- 미생성123개는 상대고도 유효 표본 부족110, 편차 과다11, 원본 형상 오류2다. API 대응 사유는 hg 미확보66, 윤곽 불일치32, 대응 건물 없음22, 후보 불확실1, 형상 오류2로 별도 보존한다.
- native 생성 영수증156개 묶음의 모든1,329개 section이 솔리드이며 기법의 원본 XY/높이 경계 assertion을 통과했다. 최종 그룹 전체 경계와 원본3D block의 경계/하위67개그룹을 재조회해 확인했다. 실제 조감도 PNG를 내보내 화면도 확인했다. 모델 파일 저장은 아직 별도다.
- `building-results.csv`에 각 원본경로, 생성 매스/주석ID, 높이·출처·보류 사유·상대고도 후보값을 저장했다. `verified.json`은 현재 기하 검증 기록이다.
- Text123개 생성 후 기존 Codex MCP 연결의 명령177/178로59개에 추가 후보값/상대 표본 부족 사유를 보완 완료했다. 명령179~181로 조감도/그룹 맞춤/PNG를 완료했다. `direct-label-*-result.json`과 `model-overview.png`가 증거다. 보조 adapter 종료에 따른 모드 해제의 상세 원인과 개선 과제는 [후속 과제4](VWORLD_MASSING_NEXT.md).
- 검사: Python 높이/대응15개, 기존 기하8개, 새 등록 기법 verify 통과. 이번에 전체 제품 회귀검사를 다시 돌렸다는 뜻은 아니다.
