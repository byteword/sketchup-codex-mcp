> 0.18.0 갱신: 고급 계산의 Pipe Probe worker 이전과 실제 SketchUp 검증을 완료했습니다. 아래는 0.17.0 준비 당시 기록입니다. reference_ruby와 golden은 고정 비교 기준으로 보존합니다. 현재 실행 규격은 [PROBE_GEOMETRY_0.18.0.md](PROBE_GEOMETRY_0.18.0.md)를 참조하세요.

# 이관 준비 검증 — 2026-12-09

## 실행한 검사

| 검사 | 결과 |
| --- | --- |
| MCP GUI/어댑터 .NET 빌드 | 성공, warnings-as-errors |
| MCP STDIO 계약·입력 검증 | 38개 통과 |
| MCP 툴바·컨트롤러 | 15개 / 107 assertions 통과 |
| 기존 형상 계산·적용 테스트 대역 | 20개 / 397 assertions 통과 |
| byteword 기존 버전·20버튼 등록 | 4개 / 78 assertions 통과 |
| 새 편집 입력 변환·격리 | 8개 / 126 assertions 통과 |
| API 안내 JS 최소 DOM | 6개 통과, 실제 브라우저 렌더링 아님 |

합계 **91개 통과**. Ruby 47개 / 708 assertions, 실패·오류·skip 0.

## 파일·계산 기준 확인

- 기존 MCP 규격·런타임 62개 파일 SHA-256 일치. API 72개 이름/분류 유지.
- byteword Tools 기존 source 145개 파일 SHA-256 일치. 0.12.0 등록·20개 버튼 유지.
- 준비한 18개 진입점이 기존 5개 API 스키마와 일치.
- 계산 포팅 기준값 15개 생성: 성공 9개, 기대 거부 코드 6개.
- 양쪽 계산 참조 원본이 기존 native 원본과 바이트 단위 일치.
- 4개 카테고리 SVG → 24/32px PNG 8개 생성. 별도 접촉 시트에서 모양과 잘림 확인.
- `scripts/verify_role_separation.py --byteword-root <byteword 프로젝트 경로>`로 유지·이관 무결성 재검사 가능.

## 검증하지 않은 것

신규 편집 GUI와 Pipe Probe 계산 서비스는 이번에 연결하지 않았다. 현재 형상 계산은 기존 SketchUp Ruby 경로에서 실행된다. 따라서 새 툴바 조작, native Undo/Redo, 실제 DC 재계산, 새 계산 프로토콜의 실행 성공을 주장하지 않는다. 기존 사용자 설치·프로세스·모델은 건드리지 않았다.

이번 묶음은 개발 이관 자료이며 새 런타임 릴리스가 아니다. 과거 0.17.0 설치 ZIP/RBZ를 이번 분리 준비 결과로 대체하지 않는다.
