# Shyniamp iOS Changelog

## v1.0.7m-ios (Initial Full Port)
- Android `Shyniamp-1.0.7m.apk` 전체 기능·API·디자인 1:1 네이티브 Swift/SwiftUI 포팅
- 6개 탭(`홈`, `라이브러리`, `검색`, `좋아요`, `다운로드`, `설정`) + 플로팅 글래스 미니플레이어
- 다이내믹 앨범 아트 그라데이션 & 스와이프 다운 닫기 Now Playing 시트
- 5종 오디오 비주얼라이저(`막대`, `오로라`, `갤럭시`, `원형`, `반딧불`) & Accelerate vDSP 40밴드 로그 FFT
- 9밴드 파라메트릭 EQ(`63Hz~16kHz`, `Q=1.41`, `±12dB`, 프리셋 8종 + 사용자 슬롯 2개)
- LRC 싱크 가사 파서(탭하여 시킹) & 일반 가사 뷰어
- 128구간 RMS 파형 분석·캐시 & 듀얼 모드 시크바 + 설정 실시간 파형 미리보기
- 하이브리드 오디오 엔진(`AVAudioEngine` 로컬 실시간 EQ/FFT + `AVPlayer` 스트리밍/AirPlay/트랜스코드 시킹)
- 오프라인 다운로드 매니저(`_shared` SHA-1 중복 제거 풀, 매니페스트, 가사·커버 저장, 동기화/이어받기)
- 실시간 재생 세션 WebSocket(`/ws/playback`), 라디오 자동 확장, 연합 서버(Federation), 2단계 인증(TOTP) 지원
- 잠금화면 / 제어센터(`MPNowPlayingInfoCenter`, `MPRemoteCommandCenter`) 및 AirPlay(`AVRoutePickerView`)
