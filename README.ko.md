# PacePup (페이스펍)

**시스템 상태와 네트워크 속도에 맞춰 달리고, 과부하 시 볼과 몸이 발그레해지는 macOS 메뉴바 러너 & 멀티 데스크톱(Spaces) 동반자**

[English](README.md) | **한국어** | [아키텍처](ARCHITECTURE.md) | [REA 바이너리 분석 리포트](docs/REA_RECONSTRUCTION.md) | [오픈소스 고지](THIRD_PARTY.md)

`PacePup`은 Windows 데스크톱 마스코트 바이너리에 대한 **REA 정적 리버스 엔지니어링**, **ChatGPT/Codex 플로팅 봇의 macOS Space 추적 정책 검증**, 그리고 **RunCatNeo(`runcat-dev`)의 저부하 메뉴바 애니메이션 및 메트릭 UI 구조**를 결합해 Swift 6 기반으로 새롭게 설계한 macOS 네이티브 앱입니다.

## 핵심 특징

1. **모든 macOS 데스크톱(Spaces) 및 전체 화면 동반 추적**
   - 비활성 플로팅 패널(`NSPanel` + `.nonactivatingPanel`, `hidesOnDeactivate = false`, `.canJoinAllSpaces`, `.fullScreenAuxiliary`, `level = .floating`)과 `.accessory` 앱 정책을 결합해 Mission Control 데스크톱을 전환하거나 전체 화면 앱으로 이동해도 포커스를 빼앗지 않고 자연스럽게 따라옵니다.
   - 캐릭터 우클릭 네이티브 메뉴(`NSMenu`), 마우스 클릭 통과(Click-through), 진자 흔들림 드래그·탄성 스쿼시 착지·던지기·쓰다듬기 상호작용을 지원합니다.
2. **정신사납지 않은 유기적·변칙 행동 AI (`PupBehaviorPlanner`)**
   - 화면 끝에서 끝까지 단조롭게 왕복하지 않고, **편안히 앉아 쉬기(기본 상태)**, **두리번거리며 주변 살피기**, **짧은 목적지 산책 후 착석**, **화면 양옆 벽 타고 올라가 빼꼼 구경 후 미끄러져 내려오기**, **열려 있는 앱 창 타이틀바 위에 폴짝 올라타 쉬기**, **마우스 커서 쳐다보기 / 살짝 피하기 / 커서 빙글빙글 돌리면 어지러워하기**, **자리 비움(AFK) 시 낮잠**, **여러 캐릭터가 마주치면 코 박치기 인사** 등 다채로운 변칙 행동을 보여줍니다.
   - **부하/네트워크 상승 시**: 계속 뛰어다니지 않고 짧고 경쾌한 전력 질주 후 자리에 앉아 숨을 고릅니다.
   - **과부하 / 발열 (아프면 붉어짐)**: CPU·메모리·발열 단계가 높아지면 지쳐서 자리에 앉아 어지러워하며 붉게 달아오른 발열 포즈로 숨을 고릅니다.
3. **RunCat 스타일 상단 메뉴바 러너 & 고정 크기 시스템 팝오버**
   - `NSStatusBarButton` 아이콘을 매 프레임 교체하지 않고 `CAKeyframeAnimation` 레이어 속도를 제어하여 메뉴바 애니메이션 CPU 점유율을 약 0.1% 수준으로 유지합니다.
   - 상단 메뉴바 클릭 시 스크롤 없는 고정 크기(`fixedSize`) 컴팩트 모니터 팝오버가 열리며, 세부 설정은 별도의 macOS 기본 환경설정 창(`NSToolbar` `.preference` 스타일)으로 분리되어 있습니다.
4. **외부 공개 가능한 오리지널 캐릭터 4종 (`pacepup-characters` & `pacepup-forge`)**
   - **복실이 (Boksili)**: 네잎클로버 스카프를 두른 성실한 크림색 복실 강아지
   - **레오 (Leo)**: 하늘색 별 스카프를 매고 묵묵히 달리는 골든 여우곰
   - **피포 (Pipo)**: 노란 우비 망토를 입은 민트색 아기 공룡물범
   - **모모 (Momo)**: 새싹을 머리에 단 발랄한 코랄 사막여우 시바

## Froloth 멀티 레포지토리 구조

- **`PacePup`**: macOS 메인 Swift 6 애플리케이션(`PacePup.app`) 및 `pacepup` CLI
- **`pacepup-characters`**: 오리지널 캐릭터 팩 갤러리, `character.json` 스키마 v1 및 카탈로그
- **`pacepup-forge`**: 원화 3x3 시트 외곽 플러드필 배경 분리, 알파 헤일로 제거, 발끝 기준선 정렬, 발열 틴트 합성 및 메뉴바 프레임 생성을 수행하는 Swift 6 이미지 가공 툴킷

## 빌드 및 실행

```bash
swift test
./Scripts/build_app.sh
open dist/PacePup.app
```
