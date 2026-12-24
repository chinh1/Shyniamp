# 샤이니amp (Shyniamp) iOS

Android `Shyniamp-1.0.7m.apk`를 기반으로 **100% 네이티브 Swift / SwiftUI (iOS 17+)** 로 포팅한 음악 플레이어입니다.

## 주요 기능
- **전체 샤이니 REST API & 연합 서버(Federation)** 지원, Bearer 토큰 자동 갱신 및 2단계 인증(TOTP) 지원
- **홈 / 라이브러리 / 검색 / 좋아요 / 다운로드 / 설정** 6개 탭 구조 및 홈 섹션 순서 편집
- **플로팅 글래스 미니플레이어** (스와이프 업 열기, 좌/우 스와이프 곡 전환, 상단 앰버 진행 바)
- **Now Playing**: 앨범 아트 추출 3단 다이내믹 그라데이션, 스와이프 다운 닫기, AirPlay(`AVRoutePickerView`), 잠금화면 컨트롤
- **5종 실시간 비주얼라이저**: `막대`, `오로라`, `갤럭시`, `원형`, `반딧불` (40밴드 로그 FFT, Accelerate `vDSP`)
- **9밴드 파라메트릭 EQ**: `63Hz ~ 16kHz`, `Q=1.41`, `±12dB`, 프리셋 8종 + 사용자 슬롯 2개 (로컬/다운로드 곡 실시간 적용)
- **LRC 싱크 가사**: 타임스탬프 자동 스크롤 & 탭 시킹, 일반 가사 팝업
- **128구간 RMS 파형 시크바**: 오프라인 `AVAudioFile` 분석 및 캐시, 설정 내 배율(`0.7x~2.0x`) 실시간 미리보기
- **오프라인 다운로드**: `_shared` SHA-1 중복 제거 풀, 원자적 `manifest.json`, 가사/커버 저장, 동기화/이어받기/자동 재시도
- **연관곡 라디오 자동 확장** 및 `/ws/playback` 실시간 세션 WebSocket 동기화

## 빌드 방법
- GitHub Actions (`macos-15-intel`)에서 푸시 시 자동으로 무서명 IPA (`Shyniamp-unsigned.ipa`) 및 SideStore 소스 (`apps.json`)가 릴리즈에 업로드됩니다.
- 로컬 Xcode 빌드 시:
  ```bash
  cd Shyniamp-iOS
  xcodegen generate
  open Shyniamp.xcodeproj
  ```

## 참고
- SideStore / 무료 Apple 개발자 계정 서명 호환성을 위해 단일 앱 타겟으로 구성되어 있습니다.
