# MCP / byteword Tools / Pipe Probe 경계 — 2026-12-09

사용자 확정 기준은 기능 이름이 아니라 **호출 주체와 실행 책임**이다.

| 계층 | 담당 |
| --- | --- |
| MCP | AI가 SketchUp을 조작하는 API 변환·검증·전달·결과 조회와 native API 어댑터 |
| byteword Tools | 사용자가 직접 누르는 편집 버튼·메뉴·아이콘·선택·미리보기·확정 |
| Pipe Probe | 고급 수치 계산·기법 실행·계산 예산·작업 취소 |

기존 72개 MCP 도구의 이름·스키마·명령 ID·권한·중첩 경로·공유 정의·DC 계약을 유지한다. 생성/이동/재질/카메라 등도 AI 제어 API이므로 제거하지 않는다.
MCP의 현재 5버튼은 연결·권한·정지·API 안내·정보이다. API 안내는 요청 예시를 복사하는 읽기 전용 창이며 직접 편집 UI가 아니다. 표시를 '기능 목록'에서 'API 안내'로 바꾸어 구분했다.

byteword Tools 경로 `C:/Users/bytew/Documents/ChatGPT/스케치업 byteword tools/handoff/mcp-api-separation`에 18개 수동 편집 동작의 입력 변환 모듈, 4개 분류/아이콘, API 스키마·예제, native 참조 코드, 계산 포팅 기준값과 테스트를 준비했다. 기존 byteword 소스/등록/버전은 수정하지 않는다.

0.18.0에서 Pipe Probe 격리 worker로 고급 계산의 실제 이전을 완료했습니다. [런타임·프로토콜·예산](PROBE_GEOMETRY_0.18.0.md)을 참조하세요. `bridge/planning/handoff/reference_ruby`는 0.17.0의 고정 회귀 기준이며 런타임에서 로드하지 않습니다. DC 수식 저장/native 재생성은 SketchUp 엔진 API로 유지합니다.

`role-separation-baseline.json`은 준비 당시 원본 해시입니다. 현재 검증기는 공개 API 스키마·도구 목록과 Byteword 기존 source 145개 파일을 이 기준과 비교하고, 변경이 필요한 native 계산 구현 전체를 불변으로 취급하지 않습니다. Byteword의 native 참조와 계산 안내는 0.18.0에 맞춰 갱신합니다.
